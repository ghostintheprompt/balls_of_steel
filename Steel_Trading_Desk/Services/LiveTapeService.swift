import Foundation
import Combine

// MARK: - LiveTapeService
//
// Bridges `MarketDataRegistry` (the active provider) to `MarketDataEntry`
// (the gate evaluator's input). Polls VXX + VIX every `pollInterval` seconds
// while enabled, composes a `MarketDataEntry`, and writes it to the same
// `lastMarketDataEntry` UserDefaults key the manual tape view uses. The desk
// re-renders automatically because `TradingDashboard` observes that key via
// `@AppStorage`.
//
// Live mode is opt-in via Settings -> Systems after Schwab OAuth. When off, the manual tape
// remains the only source of truth.

@MainActor
final class LiveTapeService: ObservableObject {
    static let shared = LiveTapeService()

    @Published private(set) var isLive: Bool = false
    @Published private(set) var lastTickAt: Date?
    @Published private(set) var lastError: String?
    @Published private(set) var lastSnapshot: LiveSnapshot?

    /// Captures the live divergence read between VXX and VIX. The ratio gate
    /// looks at absolute ratio; this snapshot adds the *direction* of the move
    /// — VXX outpacing VIX is the fade-worthy expansion the strategy is built
    /// around.
    struct LiveSnapshot {
        let vxxPrice: Double
        let vxxPctChange: Double      // vs previous close, %
        let vixPrice: Double
        let vixPctChange: Double      // vs previous close, %
        let ratio: Double
        let vxxVwap: Double
        let vxxBid: Double
        let vxxAsk: Double
        let vxxCandles: [Candle]      // today's 1m bars from the provider
        let vixCandles: [Candle]      // today's $VIX 1m bars for intraday ratio & divergence chart
        let detectedPatternSummary: String? // e.g. "Shooting Star · 5m" when Gate 5 fires
        // Live SPY tape (polled in parallel so VXX | SPY switching is instant)
        let spyPrice: Double
        let spyPctChange: Double
        let spyVwap: Double
        let spyBid: Double
        let spyAsk: Double
        let spyCandles: [Candle]
        let spyPatternSummary: String?
        let spyPatternBias: CandlestickPattern.TradingBias?
        let timestamp: Date

        // Bid/ask moves on essentially every real quote tick, unlike the
        // volume aggregate -- the clearest tell that the feed is genuinely
        // live versus just re-showing the last print.
        var vxxSpread: Double { max(vxxAsk - vxxBid, 0) }

        /// VXX moving more than VIX = divergence. Positive = VXX outpacing
        /// (fade-worthy on stretched ratio). Negative = VIX outpacing
        /// (regime move; wait for a cleaner read).
        var divergencePoints: Double { vxxPctChange - vixPctChange }

        var isDiverging: Bool { abs(divergencePoints) >= 0.5 }
    }

    private static let enabledKey = "liveTape.enabled"
    private static let entryKey = "lastMarketDataEntry"
    private static let pollInterval: TimeInterval = 10
    private static let liveAlertCooldown: TimeInterval = 15 * 60
    // One bad tick is noise (a dropped packet, a momentary Schwab hiccup);
    // two in a row (~60s) is a real outage worth waking someone up for.
    private static let disconnectFailureThreshold = 2


    private var pollTask: Task<Void, Never>?
    private var lastLiveAlertSignature: String?
    private var lastLiveAlertAt: Date?
    private var lastWatchAlertSignature: String?
    private var lastWatchAlertAt: Date?
    private var consecutiveFailureCount = 0
    private var isDisconnectAlertActive = false
    private var sleepPreventionActivity: NSObjectProtocol?

    var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.enabledKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledKey)
            if newValue { start() } else { stop() }
        }
    }

    private init() {
        if isEnabled, AppConfig.Schwab.hasOAuthTokens {
            start()
        }
    }

    func start() {
        stop()
        // Hold the Mac awake for as long as live tape is on. Without this,
        // a screen lock or idle sleep during market hours silently pauses
        // the poll loop -- exactly the failure mode alerts exist to catch --
        // with no error, no disconnect notification, nothing.
        sleepPreventionActivity = ProcessInfo.processInfo.beginActivity(
            options: [.idleSystemSleepDisabled, .userInitiated],
            reason: "Steel Trading Desk: live Schwab quote feed"
        )
        pollTask = Task { [weak self] in
            await self?.pollLoop()
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        isLive = false
        consecutiveFailureCount = 0
        isDisconnectAlertActive = false
        if let sleepPreventionActivity {
            ProcessInfo.processInfo.endActivity(sleepPreventionActivity)
        }
        sleepPreventionActivity = nil
    }

    /// Force a single tick; useful for the "Refresh now" button in Settings.
    func tickNow() async {
        await fetchAndPersist()
    }

    private func pollLoop() async {
        while !Task.isCancelled {
            await fetchAndPersist()
            try? await Task.sleep(nanoseconds: UInt64(Self.pollInterval * 1_000_000_000))
        }
    }

    private func fetchAndPersist() async {
        let provider = MarketDataRegistry.shared.active
        do {
            async let vxxQuote = provider.quote("VXX")
            async let vixQuote = provider.quote("^VIX")
            async let spyQuoteTask: Quote? = try? provider.quote("SPY")

            let vxx = try await vxxQuote
            let vix = try await vixQuote
            let spy = await spyQuoteTask

            MarketDataService.shared.updateQuoteCache(vxx)
            MarketDataService.shared.updateQuoteCache(vix)
            if let spy {
                MarketDataService.shared.updateQuoteCache(spy)
            }

            let now = Date()
            let (entry, detectedPatternSummary) = composeEntry(vxx: vxx, vix: vix)
            persist(entry)

            let spyReadout: LiveGateReadout? = spy.map {
                Self.liveGateReadout(
                    candles: $0.recentCandles,
                    price: $0.price,
                    sessionVWAP: $0.vwap,
                    now: now,
                    allowBullishPatterns: true
                )
            }

            lastSnapshot = LiveSnapshot(
                vxxPrice: vxx.price,
                vxxPctChange: pctChange(price: vxx.price, prevClose: vxx.previousClose),
                vixPrice: vix.price,
                vixPctChange: pctChange(price: vix.price, prevClose: vix.previousClose),
                ratio: vix.price > 0 ? vxx.price / vix.price : 0,
                vxxVwap: vxx.vwap,
                vxxBid: vxx.bid,
                vxxAsk: vxx.ask,
                vxxCandles: vxx.recentCandles,
                vixCandles: vix.recentCandles,
                detectedPatternSummary: detectedPatternSummary,
                spyPrice: spy?.price ?? 0,
                spyPctChange: spy.map { pctChange(price: $0.price, prevClose: $0.previousClose) } ?? 0,
                spyVwap: spy?.vwap ?? 0,
                spyBid: spy?.bid ?? 0,
                spyAsk: spy?.ask ?? 0,
                spyCandles: spy?.recentCandles ?? [],
                spyPatternSummary: spyReadout?.detectedPatternSummary,
                spyPatternBias: spyReadout?.detectedPatternBias,
                timestamp: now
            )
            lastTickAt = Date()
            lastError = nil
            isLive = true
            consecutiveFailureCount = 0
            if isDisconnectAlertActive {
                isDisconnectAlertActive = false
                SignalNotification.shared.feedRestored()
            }
            handleClearedAlertIfNeeded(entry)
        } catch {
            lastError = error.localizedDescription
            isLive = false
            consecutiveFailureCount += 1
            if consecutiveFailureCount >= Self.disconnectFailureThreshold, !isDisconnectAlertActive {
                isDisconnectAlertActive = true
                SignalNotification.shared.feedDisconnected(reason: error.localizedDescription)
            }
        }
    }

    private func pctChange(price: Double, prevClose: Double) -> Double {
        guard prevClose > 0 else { return 0 }
        return ((price - prevClose) / prevClose) * 100
    }

    // Matches the audited ThinkOrSwim setup exactly (docs/trading docs/
    // thinkorswim_complete_setup_2026.md): volPercent = (volume /
    // Average(volume, 30)) * 100 on 5-minute bars. This app's whole reason
    // to exist is to fire the same strategy without ThinkOrSwim open --
    // the volume gate previously compared today's cumulative volume against
    // a 20-DAY average, a different measurement that could clear or fail
    // independently of what the real, documented strategy says. Rebuilt
    // from the same live 1-minute candles already fetched for the chart,
    // bucketed into 5-minute bars to match.
    /// Computes 5-minute `volPercent = (volume / Average(volume, 30)) * 100`.
    /// Eliminates the `:00/:05/:10` bucket-rollover blind spot where `bars.last`
    /// has only 10-60 seconds of volume (`~10-20%` of a full 5m bar) and wiped
    /// out a completed 300% surge bar the instant the clock crossed a 5-minute
    /// boundary. During the first 150 seconds of a new 5m bucket, holds the
    /// max of the forming 5m bar and the just-completed 5m bar — zero extrapolated
    /// volume, zero rollover amnesia.
    static func volumePercent(from oneMinuteCandles: [Candle], lookback: Int = 30, now: Date = Date()) -> Double {
        let bars = oneMinuteCandles.aggregated(bucketSeconds: 300)
        guard let forming = bars.last else { return 0 }
        let priorBars = Array(bars.dropLast())
        guard !priorBars.isEmpty else { return 0 }

        let baselinePool = Array(priorBars.suffix(lookback))
        let averageVolume = Double(baselinePool.reduce(0) { $0 + $1.volume }) / Double(baselinePool.count)
        guard averageVolume > 0 else { return 0 }

        let formingPct = (Double(forming.volume) / averageVolume) * 100
        let ageIntoFormingBucket = now.timeIntervalSince(forming.timestamp)

        // If we are inside the first 2.5 minutes of a brand-new 5m bucket (or
        // evaluating right at bar close), preserve the just-completed 5m bar's
        // confirmed surge so a 30s poll never misses a bar-close trigger.
        if ageIntoFormingBucket >= 0, ageIntoFormingBucket <= 150, let justClosed = priorBars.last {
            let baselineBeforeClosed = Array(priorBars.dropLast().suffix(lookback))
            let closedAvg: Double
            if baselineBeforeClosed.isEmpty {
                closedAvg = averageVolume
            } else {
                closedAvg = Double(baselineBeforeClosed.reduce(0) { $0 + $1.volume }) / Double(baselineBeforeClosed.count)
            }
            if closedAvg > 0 {
                let closedPct = (Double(justClosed.volume) / closedAvg) * 100
                return max(formingPct, closedPct)
            }
        }
        return formingPct
    }

    private func composeEntry(vxx: Quote, vix: Quote) -> (MarketDataEntry, String?) {
        let previous: MarketDataEntry? = loadPrevious()
        let now = Date()

        let vwapPosition: VWAPPosition = {
            let epsilon = max(vxx.price * 0.0005, 0.01)
            if vxx.price > vxx.vwap + epsilon { return .above }
            if vxx.price < vxx.vwap - epsilon { return .below }
            return .at
        }()

        let timeWindow = Self.currentTimeWindow(
            at: now,
            extendedWatchEnabled: AppConfig.ExtendedHours.isWatchEnabled
        )
        let volumePercent = Self.volumePercent(from: vxx.recentCandles, now: now)
        let live = Self.liveGateReadout(candles: vxx.recentCandles, price: vxx.price, sessionVWAP: vxx.vwap, now: now)

        let entry = MarketDataEntry(
            instrument: .vxx,
            price: vxx.price,
            vixLevel: vix.price,
            volumePercent: volumePercent,
            vwapPosition: vwapPosition,
            vwapValue: vxx.vwap,
            arrowSignal: live.arrowSignal,
            keyLevelConfirmed: live.keyLevelConfirmed,
            patternConfirmed: live.patternConfirmed,
            timeWindow: timeWindow,
            newsRisk: previous?.newsRisk ?? .none,
            timestamp: Date()
        )
        return (entry, live.detectedPatternSummary)
    }

    /// Composes a live `MarketDataEntry` for SPY from the latest snapshot so
    /// switching the desk to SPY drives the full Order of Attack, chart,
    /// Prompt Desk, and Options Chain with real Schwab data without disturbing
    /// the persisted VXX feed.
    static func spyEntry(from snap: LiveSnapshot, newsRisk: NewsRiskInput = .none) -> MarketDataEntry? {
        guard snap.spyPrice > 0 else { return nil }
        let now = snap.timestamp
        let vwapPosition: VWAPPosition = {
            let epsilon = max(snap.spyPrice * 0.0005, 0.01)
            if snap.spyPrice > snap.spyVwap + epsilon { return .above }
            if snap.spyPrice < snap.spyVwap - epsilon { return .below }
            return .at
        }()
        let timeWindow = Self.currentTimeWindow(
            at: now,
            extendedWatchEnabled: AppConfig.ExtendedHours.isWatchEnabled
        )
        let volumePercent = Self.volumePercent(from: snap.spyCandles, now: now)
        let live = Self.liveGateReadout(
            candles: snap.spyCandles,
            price: snap.spyPrice,
            sessionVWAP: snap.spyVwap,
            now: now,
            allowBullishPatterns: true
        )
        return MarketDataEntry(
            instrument: .spy,
            price: snap.spyPrice,
            vixLevel: snap.vixPrice,
            volumePercent: volumePercent,
            vwapPosition: vwapPosition,
            vwapValue: snap.spyVwap,
            arrowSignal: live.arrowSignal,
            keyLevelConfirmed: live.keyLevelConfirmed,
            patternConfirmed: live.patternConfirmed,
            timeWindow: timeWindow,
            newsRisk: newsRisk,
            timestamp: now
        )
    }

    struct LiveGateReadout {
        let patternConfirmed: Bool
        let keyLevelConfirmed: Bool
        let arrowSignal: ArrowSignalInput
        let detectedPatternSummary: String?
        let detectedPatternBias: CandlestickPattern.TradingBias?

        init(
            patternConfirmed: Bool,
            keyLevelConfirmed: Bool,
            arrowSignal: ArrowSignalInput,
            detectedPatternSummary: String? = nil,
            detectedPatternBias: CandlestickPattern.TradingBias? = nil
        ) {
            self.patternConfirmed = patternConfirmed
            self.keyLevelConfirmed = keyLevelConfirmed
            self.arrowSignal = arrowSignal
            self.detectedPatternSummary = detectedPatternSummary
            self.detectedPatternBias = detectedPatternBias
        }
    }

    // Real pattern/key-level/arrow detection off the same live candles
    // already used for the chart -- no fabricated data, and no dependency
    // on the options/earnings/SPY fields the old MarketData-based
    // ArrowSignalDetector call would have needed to fake.
    /// Evaluates key-level, rejection pattern, and arrow confluence across BOTH:
    ///   1. 5-minute aggregated bars (the ThinkOrSwim primary chart timeframe), and
    ///   2. 1-minute precision bars (the ThinkOrSwim Panel 2 entry timeframe),
    /// checking both the just-completed bar (`count - 2`) and forming bar (`count - 1`)
    /// within an active recency window so a valid closed rejection candle isn't
    /// erased 1 second into the next minute. Filters out purely bullish `Hammer`
    /// bottom patterns on VXX put fades unless `allowBullishPatterns` is true (SPY).
    static func liveGateReadout(
        candles: [Candle],
        price: Double,
        sessionVWAP: Double = 0,
        now: Date = Date(),
        allowBullishPatterns: Bool = false
    ) -> LiveGateReadout {
        guard candles.count >= 15 else {
            return LiveGateReadout(patternConfirmed: false, keyLevelConfirmed: false, arrowSignal: .none)
        }

        let fiveMinBars = candles.aggregated(bucketSeconds: 300)
        let recognizer = PatternRecognizer()

        // 1. Pattern confirmation (5m primary + 1m precision, completed + forming bar within recency window).
        let latest5mHit: CandlestickPattern? = {
            guard fiveMinBars.count >= 4 else { return nil }
            let avg5mVol = Int(IndicatorCalculator.calculateVolumeAverage(candles: Array(fiveMinBars.dropLast()), period: 30))
            guard avg5mVol > 0 else { return nil }
            let recentCutoff = now.addingTimeInterval(-450) // covers forming 5m bar + just-closed 5m bar (2.5m grace)
            return recognizer.detectPatternsAcrossSeries(candles: fiveMinBars, averageVolume: avg5mVol)
                .filter { (allowBullishPatterns || $0.pattern.type.tradingBias != .bullish) && $0.candle.timestamp >= recentCutoff }
                .last?.pattern
        }()

        let latest1mHit: CandlestickPattern? = {
            guard candles.count >= 6 else { return nil }
            let avg1mVol = Int(IndicatorCalculator.calculateVolumeAverage(candles: Array(candles.dropLast()), period: 30))
            guard avg1mVol > 0 else { return nil }
            let recentCutoff = now.addingTimeInterval(-150) // covers forming 1m bar + prior closed 1m bar
            return recognizer.detectPatternsAcrossSeries(candles: candles, averageVolume: avg1mVol)
                .filter { (allowBullishPatterns || $0.pattern.type.tradingBias != .bullish) && $0.candle.timestamp >= recentCutoff }
                .last?.pattern
        }()

        let hasPattern = (latest5mHit != nil) || (latest1mHit != nil)
        let winningHit = latest5mHit ?? latest1mHit
        let detectedPatternSummary: String? = {
            if let hit5m = latest5mHit { return "\(hit5m.type.rawValue) · 5m" }
            if let hit1m = latest1mHit { return "\(hit1m.type.rawValue) · 1m" }
            return nil
        }()
        let detectedPatternBias = winningHit?.type.tradingBias

        // 2. Key-level confirmation (honors every level stated in the ToS setup doc & UI copy:
        //    pivot S/R, 50 SMA / 20 SMA, VWAP or >=0.75% over-VWAP extension, session spike high,
        //    or whole-dollar option strike magnet).
        let sr1m = SupportResistance.calculate(candles: candles)
        let sr5m = SupportResistance.calculate(candles: fiveMinBars)
        let effectiveVWAP = sessionVWAP > 0 ? sessionVWAP : IndicatorCalculator.calculateVWAP(candles: candles)
        let nearOrExtendedAboveVWAP = effectiveVWAP > 0 && (
            abs(price - effectiveVWAP) / effectiveVWAP <= 0.004 ||
            (price - effectiveVWAP) / effectiveVWAP >= 0.0075
        )
        let sessionHigh = candles.map(\.high).max() ?? 0
        let testingSessionHigh = sessionHigh > 0 && price >= sessionHigh * 0.996
        let nearWholeDollarStrike = price >= 10 && abs(price - price.rounded()) <= 0.08

        let ind5m = IndicatorCalculator.calculateAll(candles: fiveMinBars)
        let ind1m = IndicatorCalculator.calculateAll(candles: candles)
        let activeIndicators = ind5m ?? ind1m

        let nearMovingAverage: Bool = {
            var hit = false
            for ind in [ind5m, ind1m].compactMap({ $0 }) {
                if ind.sma50 > 0 && abs(price - ind.sma50) / ind.sma50 <= 0.004 { hit = true }
                if ind.sma20 > 0 && abs(price - ind.sma20) / ind.sma20 <= 0.004 { hit = true }
            }
            return hit
        }()

        let keyLevel = sr1m.isNearSupport(price)
            || sr1m.isNearResistance(price)
            || sr5m.isNearSupport(price)
            || sr5m.isNearResistance(price)
            || nearMovingAverage
            || nearOrExtendedAboveVWAP
            || testingSessionHigh
            || nearWholeDollarStrike

        guard let indicators = activeIndicators else {
            return LiveGateReadout(
                patternConfirmed: hasPattern,
                keyLevelConfirmed: keyLevel,
                arrowSignal: .none,
                detectedPatternSummary: detectedPatternSummary,
                detectedPatternBias: detectedPatternBias
            )
        }

        let seriesForPrev = ind5m != nil ? fiveMinBars : candles
        let previousCandle = seriesForPrev.count >= 2 ? seriesForPrev[seriesForPrev.count - 2] : nil
        let arrow = ArrowSignalDetector.detectArrowSignal(
            technicalIndicators: indicators,
            timestamp: now,
            hasPattern: hasPattern,
            previousCandle: previousCandle,
            supportResistance: ind5m != nil ? sr5m : sr1m
        )

        let arrowInput: ArrowSignalInput
        switch arrow?.direction {
        case .bullish: arrowInput = .bullish
        case .bearish: arrowInput = .bearish
        case nil: arrowInput = .none
        }

        return LiveGateReadout(
            patternConfirmed: hasPattern,
            keyLevelConfirmed: keyLevel,
            arrowSignal: arrowInput,
            detectedPatternSummary: detectedPatternSummary,
            detectedPatternBias: detectedPatternBias
        )
    }

    private func loadPrevious() -> MarketDataEntry? {
        guard let data = UserDefaults.standard.data(forKey: Self.entryKey) else { return nil }
        return try? JSONDecoder().decode(MarketDataEntry.self, from: data)
    }

    private func persist(_ entry: MarketDataEntry) {
        guard let data = try? JSONEncoder().encode(entry) else { return }
        UserDefaults.standard.set(data, forKey: Self.entryKey)
    }

    private func handleClearedAlertIfNeeded(_ entry: MarketDataEntry) {
        let now = Date()
        if liveEntryIsCleared(entry) {
            let signature = liveAlertSignature(for: entry, now: now)
            if signature == lastLiveAlertSignature,
               let lastLiveAlertAt,
               now.timeIntervalSince(lastLiveAlertAt) < Self.liveAlertCooldown {
                return
            }
            lastLiveAlertSignature = signature
            lastLiveAlertAt = now
            SignalMonitor.shared.handleLiveTapeSignal(liveSignal(for: entry, kind: .entry, now: now))
            return
        }

        // 4-of-5 Gate Stalking Pre-Alert: Volume + Window + Ratio + Key Level
        // are all live and only the rejection candle is forming. Fires a distinct
        // `.watch` alert so ThinkOrSwim and the option chain are already staged
        // before Gate 5 closes, without suppressing the `.entry` alert once it hits.
        if liveEntryIsStalkingPattern(entry) {
            let signature = "WATCH|" + liveAlertSignature(for: entry, now: now)
            if signature == lastWatchAlertSignature,
               let lastWatchAlertAt,
               now.timeIntervalSince(lastWatchAlertAt) < Self.liveAlertCooldown {
                return
            }
            lastWatchAlertSignature = signature
            lastWatchAlertAt = now
            SignalMonitor.shared.handleLiveTapeSignal(liveSignal(for: entry, kind: .watch, now: now))
        }
    }

    private func liveEntryIsCleared(_ entry: MarketDataEntry) -> Bool {
        entry.instrument == .vxx &&
        entry.volumePercent >= entry.timeWindow.requiredVolumePercent &&
        entry.timeWindow.isVXXEntryWindow &&
        entry.ratio >= StrategySpec.minimumRatioForEntry &&
        entry.keyLevelConfirmed &&
        entry.patternConfirmed
    }

    private func liveEntryIsStalkingPattern(_ entry: MarketDataEntry) -> Bool {
        entry.instrument == .vxx &&
        entry.volumePercent >= entry.timeWindow.requiredVolumePercent &&
        entry.timeWindow.isVXXEntryWindow &&
        entry.ratio >= StrategySpec.minimumRatioForEntry &&
        entry.keyLevelConfirmed &&
        !entry.patternConfirmed
    }

    private func liveSignal(for entry: MarketDataEntry, kind: SignalKind = .entry, now: Date) -> Signal {
        let entryPrice = entry.price
        return Signal(
            symbol: entry.instrument.symbol,
            strategy: liveStrategy(for: entry.timeWindow),
            direction: .bearish,
            entry: entryPrice,
            stop: entryPrice * 1.01,
            target: entryPrice * 0.98,
            timestamp: now,
            confidence: liveConfidence(for: entry),
            setupQuality: liveSetupQuality(for: entry),
            positionSizePercent: livePositionSize(for: entry),
            kind: kind,
            vix: entry.vixLevel,
            vxxVixRatio: entry.ratio
        )
    }

    private func liveStrategy(for window: TimeWindowInput) -> Strategy {
        switch window {
        case .morning:
            return .vxxMorningWindow
        case .powerHour:
            return .vxxPowerHour
        case .institutional:
            return .vxxInstitutionalFlow
        default:
            return .vxxFadeSetup
        }
    }

    private func liveConfidence(for entry: MarketDataEntry) -> Double {
        let volumeScore = min(entry.volumePercent / max(entry.timeWindow.requiredVolumePercent, 1), 1.0)
        let ratioScore = min(entry.ratio / StrategySpec.minimumRatioForEntry, 1.0)
        return min((volumeScore + ratioScore + 1.0) / 3.0, 0.98)
    }

    private func liveSetupQuality(for entry: MarketDataEntry) -> Strategy.SetupQuality {
        if entry.ratio >= 1.60,
           entry.volumePercent >= entry.timeWindow.requiredVolumePercent * 1.25 {
            return .perfect
        }
        return .good
    }

    private func livePositionSize(for entry: MarketDataEntry) -> Double {
        liveStrategy(for: entry.timeWindow).getPositionSize(
            vix: entry.vixLevel,
            setupQuality: liveSetupQuality(for: entry)
        )
    }

    private func liveAlertSignature(for entry: MarketDataEntry, now: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "America/New_York")
        formatter.dateFormat = "yyyy-MM-dd"
        return [
            formatter.string(from: now),
            entry.timeWindow.rawValue,
            entry.ratioTier
        ].joined(separator: "|")
    }

    /// Map the current ET clock to the closest `TimeWindowInput` case.
    ///
    /// IMPORTANT: cases are ordered so the doc's three high-conviction entry
    /// windows (Morning 9:50-10:15, Power 15:10-15:25, Institutional 15:45-16:10
    /// per StrategySpec) WIN over the surrounding bookend cases. Earlier
    /// drift had `.open` (9:30-10:05) matching first and silently shadowing
    /// the first 15 minutes of `.morning`. Fixed 2026-05-14.
    static func currentTimeWindow(
        at date: Date,
        extendedWatchEnabled: Bool
    ) -> TimeWindowInput {
        let comps = StrategySpec.easternCalendar.dateComponents(in: StrategySpec.easternTimeZone, from: date)
        let h = comps.hour ?? 0
        let m = comps.minute ?? 0
        let t = h * 60 + m
        let regime = StrategySpec.sessionRegime(at: date)

        if regime == .weekendClosed {
            return .afterHours
        }

        // Entry windows checked first so they take precedence over `.open` /
        // `.close` / `.afternoonFlex` bookends.
        if t >= StrategySpec.morningWindow.startMinutes && t < StrategySpec.morningWindow.endMinutes {
            return .morning
        }
        if t >= StrategySpec.powerHourWindow.startMinutes && t < StrategySpec.powerHourWindow.endMinutes {
            return .powerHour
        }
        if t >= StrategySpec.institutionalWindow.startMinutes && t < StrategySpec.institutionalWindow.endMinutes {
            return .institutional
        }

        if extendedWatchEnabled {
            switch regime {
            case .earlyMorningGTH:
                return .morningGTH
            case .overnightEXTOAndIndexGTH:
                return .overnightGTH
            default:
                break
            }
        }

        switch t {
        case ..<StrategySpec.preMarketCutoffMinutes:        return .preMarket
        case StrategySpec.preMarketCutoffMinutes..<(9 * 60 + 50):
            return .open                                    // 9:30 -> 9:50
        case (10 * 60 + 15)..<(12 * 60 + 20):
            return .afternoonFlex                           // 10:15 -> 12:20
        case (12 * 60 + 20)..<(12 * 60 + 40):
            return .lunch                                   // 12:20-12:40
        case (12 * 60 + 40)..<(15 * 60 + 10):
            return .afternoonFlex                           // 12:40 -> 15:10
        case (15 * 60 + 25)..<(15 * 60 + 45):
            return .close                                   // 15:25 -> 15:45
        case StrategySpec.afterHoursMinutes...:
            return .afterHours
        default:
            return .afternoonFlex
        }
    }
}
