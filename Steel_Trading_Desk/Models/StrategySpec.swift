import Foundation

// MARK: - StrategySpec
//
// Single source of truth for every threshold, time bound, and rule in the VXX
// strategy. Mirrors `docs/trading docs/` (thinkorswim_complete_setup_2026.md +
// vxx_trading_prompts_2026.md + vxx_trading_philosophy_discipline.md). The
// code references these constants; the in-app Strategy Audit (Settings →
// Strategy Audit) verifies runtime behavior matches them.
//
// When the docs change, update this file FIRST, then run the audit to see
// what code needs to follow. Never edit a magic number elsewhere in the code
// without updating the spec.
//
// Rule from user (2026-05-14): catch drift always. See
// memory/feedback_catch_drift_always.md.

enum StrategySpec {

    // MARK: - Canonical Market Clock (ET)
    //
    // Every trading day, DTE calculation, candle session filter, and window
    // boundary MUST evaluate against `easternCalendar`, never the host Mac/iPhone
    // local timezone (e.g. `Europe/Paris` shifts `startOfDay` by +6 hours and
    // corrupts DTE / same-day checks between 18:00 and 23:59 ET).
    static let easternTimeZone = TimeZone(identifier: "America/New_York")!

    static var easternCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = easternTimeZone
        return cal
    }

    // MARK: - VXX/VIX Ratio Tiers
    //
    // From the strategy prompts doc:
    //   >1.60 = PREMIUM FADE   (max position $500)
    //   1.55-1.60 = STRONG     ($400-500)
    //   1.45-1.55 = NORMAL     ($300-400)
    //   1.35-1.45 = WEAK       ($150-250 or skip)
    //   <1.35 = NO FADE        (skip puts entirely)
    enum RatioTier: String, CaseIterable {
        case noFade, weakFade, normalFade, strongFade, premiumFade

        var lowerBound: Double {
            switch self {
            case .noFade:      return -.infinity
            case .weakFade:    return 1.35
            case .normalFade:  return 1.45
            case .strongFade:  return 1.55
            case .premiumFade: return 1.60
            }
        }

        var label: String {
            switch self {
            case .noFade:      return "NO FADE"
            case .weakFade:    return "WEAK FADE"
            case .normalFade:  return "NORMAL FADE"
            case .strongFade:  return "STRONG FADE"
            case .premiumFade: return "PREMIUM FADE"
            }
        }

        /// Max dollar risk per the doc's position-sizing table.
        var maxPositionDollars: Int {
            switch self {
            case .noFade:      return 0
            case .weakFade:    return 250
            case .normalFade:  return 400
            case .strongFade:  return 500
            case .premiumFade: return 500
            }
        }
    }

    static let minimumRatioForEntry: Double = 1.45
    static let noFadeBelowRatio: Double = 1.35
    static let absoluteMaxPositionDollars: Int = 500
    static let absoluteMaxContracts: Int = 8

    static func tier(forRatio ratio: Double) -> RatioTier {
        if ratio >= 1.60 { return .premiumFade }
        if ratio >= 1.55 { return .strongFade }
        if ratio >= 1.45 { return .normalFade }
        if ratio >= 1.35 { return .weakFade }
        return .noFade
    }

    // MARK: - Trading Windows (ET clock)
    //
    // From the prompts doc:
    //   Morning Fade        9:50-10:15 AM
    //   Power Hour          3:10-3:25 PM
    //   Institutional Flow  3:45-4:10 PM
    // The Institutional window is the high-conviction late-flow swing. The
    // quote/alert session remains active until the 4:15 PM ET extended close.
    struct TradingWindow {
        let id: String
        let label: String
        let shortLabel: String
        let startMinutes: Int        // since midnight ET
        let endMinutes: Int          // since midnight ET (exclusive)
        let volumeThresholdPercent: Double
        let publishedReliabilityPercent: Int?   // nil = doc doesn't quantify
        let isEntryWindow: Bool

        /// Latest minute (since midnight ET) for the quote/alert session close
        /// tied to this window. Nil = no special session extension.
        let hardExitMinutes: Int?

        /// Fraction of the ratio tier's `maxPositionDollars` this window is
        /// allowed to size up to. 1.0 = full size (the three proven anchor
        /// windows). Anything less than 1.0 is a real cap, not a suggestion --
        /// see the 2026-09-09 hardening note below.
        let positionSizeMultiplier: Double
    }

    static let morningWindow = TradingWindow(
        id: "morning",
        label: "Morning Fade (9:50-10:15)",
        shortLabel: "MORN",
        startMinutes: 9 * 60 + 50,     // 9:50 AM ET
        endMinutes: 10 * 60 + 15,      // 10:15 AM ET
        volumeThresholdPercent: 200,
        publishedReliabilityPercent: 85,
        isEntryWindow: true,
        hardExitMinutes: 16 * 60 + 15, // 4:15 PM ET extended-session close
        positionSizeMultiplier: 1.0
    )

    static let powerHourWindow = TradingWindow(
        id: "powerHour",
        label: "Power Hour (3:10-3:25)",
        shortLabel: "POWER",
        startMinutes: 15 * 60 + 10,    // 3:10 PM ET
        endMinutes: 15 * 60 + 25,      // 3:25 PM ET
        volumeThresholdPercent: 200,
        publishedReliabilityPercent: 80,
        isEntryWindow: true,
        hardExitMinutes: 16 * 60 + 15, // 4:15 PM ET extended-session close
        positionSizeMultiplier: 1.0
    )

    static let institutionalWindow = TradingWindow(
        id: "institutional",
        label: "Institutional Flow (3:45-4:10)",
        shortLabel: "INST",
        startMinutes: 15 * 60 + 45,    // 3:45 PM ET
        endMinutes: 16 * 60 + 10,      // 4:10 PM ET
        volumeThresholdPercent: 300,   // doc: ≥300% for Institutional
        publishedReliabilityPercent: 90,
        isEntryWindow: true,
        hardExitMinutes: 16 * 60 + 15, // 4:15 PM ET extended-session close
        positionSizeMultiplier: 1.0
    )

    /// Added 2026-09-09 alongside `offAnchorWindow` (below) -- these two are
    /// what makes the 2026-09-08 "off-anchor windows are alertable, not
    /// blocked" call actually hold a real position-sizing line, not just a
    /// harder volume bar. Reliability numbers are `vxx_trading_philosophy_
    /// discipline.md`'s own published table (lines 282-320) -- Lunch Drift
    /// 70%, previously not mirrored in code at all. Multiplier is Michael's
    /// call, not a doc number: half size for a documented-but-choppy window.
    static let lunchWindow = TradingWindow(
        id: "lunch",
        label: "Lunch Drift (12:20-12:40)",
        shortLabel: "LUNCH",
        startMinutes: 12 * 60 + 20,    // 12:20 PM ET
        endMinutes: 12 * 60 + 40,      // 12:40 PM ET
        volumeThresholdPercent: 300,   // off-anchor bar, same as Institutional
        publishedReliabilityPercent: 70,
        isEntryWindow: true,
        hardExitMinutes: 16 * 60 + 15,
        positionSizeMultiplier: 0.5
    )

    /// Catch-all for every other open-market minute (`.open`, `.afternoonFlex`,
    /// `.close` in `TimeWindowInput`) -- the doc's own "All Other Times: 50%
    /// reliability, don't trade" bucket. The 2026-09-08 call made this
    /// alertable instead of hard-blocked (a real ~2% move got missed for
    /// being 20 minutes outside Power Hour); this multiplier is the other
    /// half of that tradeoff -- alertable, but capped well under full size.
    /// Sanity-check 0.35 against how it actually trades; it's a judgment
    /// call, not a doc number.
    static let offAnchorWindow = TradingWindow(
        id: "offAnchor",
        label: "Outside Optimal Window",
        shortLabel: "OFF-PEAK",
        startMinutes: 0,
        endMinutes: 0,                 // not a contiguous range -- see LiveTapeService.currentTimeWindow()
        volumeThresholdPercent: 300,
        publishedReliabilityPercent: 50,
        isEntryWindow: true,
        hardExitMinutes: 16 * 60 + 15,
        positionSizeMultiplier: 0.35
    )

    /// Cboe / Schwab Early Morning Global Trading Hours (07:30-09:25 ET).
    /// Multi-listed ETF options (VXX, SPY) and Cboe index options (VIX, SPX)
    /// trade limit-order-only with wider spreads; alertable only when 24x5
    /// Extended Watch is explicitly enabled, at a stricter 350% volume bar and
    /// 25% size cap.
    static let morningGTHWindow = TradingWindow(
        id: "morningGTH",
        label: "Early GTH (7:30-9:25)",
        shortLabel: "GTH-AM",
        startMinutes: 7 * 60 + 30,
        endMinutes: 9 * 60 + 25,
        volumeThresholdPercent: 350,
        publishedReliabilityPercent: nil,
        isEntryWindow: true,
        hardExitMinutes: 16 * 60 + 15,
        positionSizeMultiplier: 0.25
    )

    /// Overnight EXTO + Cboe Index GTH Watch (20:15-07:30 ET, Sun-Fri).
    /// VXX underlying shares trade 24/5 on Schwab EXTO and Cboe VIX/SPX index
    /// options trade Overnight GTH (20:15-09:25 ET), while multi-listed VXX
    /// ETF options are CLOSED (Schwab /chains returns frozen 16:15 ET quotes).
    /// Alertable for tape/proxy watch only when 24x5 Extended Watch is enabled;
    /// OptionSelector hard-blocks frozen VXX option chain suggestions here.
    static let overnightWatchWindow = TradingWindow(
        id: "overnightGTH",
        label: "Overnight EXTO/GTH (8:15p-7:30a)",
        shortLabel: "24x5",
        startMinutes: 20 * 60 + 15,
        endMinutes: 7 * 60 + 30,
        volumeThresholdPercent: 350,
        publishedReliabilityPercent: nil,
        isEntryWindow: true,
        hardExitMinutes: nil,
        positionSizeMultiplier: 0.25
    )

    static let allEntryWindows: [TradingWindow] = [
        morningWindow,
        powerHourWindow,
        institutionalWindow,
        lunchWindow,
        offAnchorWindow,
        morningGTHWindow,
        overnightWatchWindow
    ]

    /// Volume bar required to clear the criteria-1 (volume) gate, expressed as
    /// a percent of the 30-period average. Window-dependent per the doc:
    /// Morning + Power → 200%, Institutional → 300%.
    static func volumeThresholdPercent(forTimeWindowID id: String) -> Double {
        allEntryWindows.first(where: { $0.id == id })?.volumeThresholdPercent
            ?? morningWindow.volumeThresholdPercent
    }

    // MARK: - Session close times
    //
    // Quotes/alerts remain active through the extended 4:15 PM ET close.
    // Legacy cutoff names remain internal for older call sites, but the
    // user-facing language should describe session close, not a strategy stop.

    static let extendedSessionCloseMinutes: Int = 16 * 60 + 15 // 4:15 PM
    static let sessionCloseWarningMinutes: Int = extendedSessionCloseMinutes - 5
    static let defaultHardExitMinutes: Int = extendedSessionCloseMinutes
    static let institutionalHardExitMinutes: Int = extendedSessionCloseMinutes
    static let afterHoursMinutes: Int = extendedSessionCloseMinutes
    static let preMarketCutoffMinutes: Int = 9 * 60 + 30    // 9:30 AM
    static let earlyMorningGTHStartMinutes: Int = 7 * 60 + 30 // 7:30 AM ET
    static let earlyMorningGTHEndMinutes: Int = 9 * 60 + 25   // 9:25 AM ET
    static let curbSessionEndMinutes: Int = 17 * 60           // 5:00 PM ET
    static let extoWeekBoundaryMinutes: Int = 20 * 60         // 8:00 PM ET (Sun open / Fri close)
    static let overnightGTHStartMinutes: Int = 20 * 60 + 15   // 8:15 PM ET (Cboe GTH open)

    // MARK: - 24x5 Market Microstructure & Options Session Regimes
    //
    // Honest 2026 venue split:
    //   - VXX shares: 24/5 Schwab EXTO (Sun 20:00 ET - Fri 20:00 ET).
    //   - VXX / SPY multi-listed ETF options: RTH (09:30-16:15 ET) + Early
    //     Morning GTH (07:30-09:25 ET, limit orders only). CLOSED 16:15-07:30 ET.
    //   - Cboe proprietary index options (VIX, SPX, XSP): Overnight GTH
    //     (20:15-09:25 ET) + RTH (09:30-16:15 ET) + Curb (16:15-17:00 ET).
    enum OptionsSessionRegime: String, CaseIterable, Equatable {
        case regularHours
        case earlyMorningGTH
        case preOpenAuction
        case curbSession
        case eveningEXTOOnly
        case overnightEXTOAndIndexGTH
        case weekendClosed

        var shortLabel: String {
            switch self {
            case .regularHours:             return "RTH LIVE"
            case .earlyMorningGTH:          return "EARLY GTH"
            case .preOpenAuction:           return "PRE-OPEN"
            case .curbSession:              return "CURB (IDX)"
            case .eveningEXTOOnly:          return "EXTO SHARES"
            case .overnightEXTOAndIndexGTH: return "EXTO + IDX GTH"
            case .weekendClosed:            return "WEEKEND CLOSED"
            }
        }

        var detailNote: String {
            switch self {
            case .regularHours:
                return "VXX + VIX/SPX options live (09:30-16:15 ET)."
            case .earlyMorningGTH:
                return "Early Morning GTH (07:30-09:25 ET): VXX + VIX/SPX options open — limit orders only, wider spreads."
            case .preOpenAuction:
                return "09:25-09:30 ET auction transition: wait for 09:30 RTH open."
            case .curbSession:
                return "16:15-17:00 ET Curb: VXX options closed (frozen 16:15 chain); VXX EXTO shares + Cboe VIX/SPX Curb active."
            case .eveningEXTOOnly:
                return "Evening maintenance: VXX EXTO shares active; options markets closed until 20:15 ET Cboe GTH."
            case .overnightEXTOAndIndexGTH:
                return "Overnight 24x5: VXX EXTO shares + Cboe VIX/SPX GTH (20:15-09:25 ET) active; VXX options CLOSED (chain frozen at 16:15 ET)."
            case .weekendClosed:
                return "Weekend closed (Fri 20:00 - Sun 20:00 ET)."
            }
        }
    }

    static func sessionRegime(at date: Date) -> OptionsSessionRegime {
        let comps = easternCalendar.dateComponents([.weekday, .hour, .minute], from: date)
        let weekday = comps.weekday ?? 2 // 1 = Sun ... 7 = Sat
        let t = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)

        switch weekday {
        case 7: // Saturday
            return .weekendClosed
        case 1: // Sunday
            if t < extoWeekBoundaryMinutes { return .weekendClosed }
            if t < overnightGTHStartMinutes { return .eveningEXTOOnly }
            return .overnightEXTOAndIndexGTH
        case 6: // Friday
            if t < earlyMorningGTHStartMinutes { return .overnightEXTOAndIndexGTH }
            if t < earlyMorningGTHEndMinutes { return .earlyMorningGTH }
            if t < preMarketCutoffMinutes { return .preOpenAuction }
            if t < extendedSessionCloseMinutes { return .regularHours }
            if t < curbSessionEndMinutes { return .curbSession }
            if t < extoWeekBoundaryMinutes { return .eveningEXTOOnly }
            return .weekendClosed
        default: // Monday (2) through Thursday (5)
            if t < earlyMorningGTHStartMinutes { return .overnightEXTOAndIndexGTH }
            if t < earlyMorningGTHEndMinutes { return .earlyMorningGTH }
            if t < preMarketCutoffMinutes { return .preOpenAuction }
            if t < extendedSessionCloseMinutes { return .regularHours }
            if t < curbSessionEndMinutes { return .curbSession }
            if t < overnightGTHStartMinutes { return .eveningEXTOOnly }
            return .overnightEXTOAndIndexGTH
        }
    }

    static func isCboeProprietaryIndexSymbol(_ symbol: String) -> Bool {
        let normalized = symbol.uppercased()
            .replacingOccurrences(of: "^", with: "")
            .replacingOccurrences(of: "$", with: "")
        return ["VIX", "SPX", "SPXW", "XSP"].contains(normalized)
    }

    /// True ONLY when live option quotes for `symbol` are actively trading at
    /// `date`. Multi-listed ETF/ETN options (`VXX`, `SPY`) are closed overnight
    /// (`16:15-07:30 ET`), where Schwab's `/chains` returns frozen 16:15 quotes.
    static func areOptionsLive(forSymbol symbol: String, at date: Date) -> Bool {
        let regime = sessionRegime(at: date)
        if isCboeProprietaryIndexSymbol(symbol) {
            switch regime {
            case .regularHours, .earlyMorningGTH, .curbSession, .overnightEXTOAndIndexGTH:
                return true
            case .preOpenAuction, .eveningEXTOOnly, .weekendClosed:
                return false
            }
        } else {
            switch regime {
            case .regularHours, .earlyMorningGTH:
                return true
            case .preOpenAuction, .curbSession, .eveningEXTOOnly, .overnightEXTOAndIndexGTH, .weekendClosed:
                return false
            }
        }
    }

    /// Was a trade opened in (or after the start of) the Institutional window?
    static func wasOpenedInInstitutionalWindow(_ openedAt: Date) -> Bool {
        let comps = easternCalendar.dateComponents(in: easternTimeZone, from: openedAt)
        let h = comps.hour ?? 0
        let m = comps.minute ?? 0
        return (h * 60 + m) >= institutionalWindow.startMinutes
    }

    /// Effective session close (in ET minutes) given tracked timestamps.
    /// Older call sites still use the legacy cutoff method name, but all paths now
    /// resolve to the 4:15 PM ET extended close.
    static func hardExitMinutes(forOpenedAt timestamps: [Date]) -> Int {
        timestamps.contains(where: wasOpenedInInstitutionalWindow)
            ? institutionalHardExitMinutes
            : defaultHardExitMinutes
    }

    // MARK: - Pattern criteria (ToS / CandlestickPattern.swift)
    //
    // Doc values mirrored here so the auditor can confirm PatternRecognizer
    // hasn't drifted. Heuristics not in the doc are excluded — see
    // memory/feedback_catch_drift_always.md.

    static let volumeFactorThreshold: Double = 2.0   // 200% of 30-period avg
    static let dojiMaxBodyPercent: Double = 0.10
    static let smallBodyMaxPercent: Double = 0.30    // Shooting Star / Hammer / Hanging Man
    static let shadowToBodyRatio: Double = 2.0       // long shadow ≥ 2× body
    static let oppositeShadowMaxPercent: Double = 0.10 // short opposite shadow

    // MARK: - 5-criteria gate weights (display only)
    //
    // The strategy treats all 5 as MANDATORY; weights are for the doc's
    // "pilot checklist" explanation and don't relax the all-required rule.
    static let volumeWeight: Double = 0.30
    static let timeWindowWeight: Double = 0.25
    static let ratioWeight: Double = 0.25
    static let keyLevelWeight: Double = 0.15
    static let patternWeight: Double = 0.05

    // MARK: - Exit thresholds
    static let profitTargetPercent: Double = 30      // first scale at 30%, full at 50%
    static let profitFullExitPercent: Double = 50
    static let stopLossPercent: Double = 50

    // MARK: - Circuit breakers (philosophy doc)
    static let consecutiveLossesCutoff: Int = 2
    static let vixPauseLevel: Double = 25
    static let vixCrisisLevel: Double = 30
    static let weeklyDrawdownReviewDollars: Int = 500
}
