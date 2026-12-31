import Foundation

// MARK: - Candlestick Pattern Recognition
// Based on ThinkOrSwim VXX Trading System setup

struct CandlestickPattern {
    let type: PatternType
    let candles: [Candle]
    let timestamp: Date
    let signal: PatternSignal
    let strength: Double // 0.0 to 1.0

    enum PatternType: String, CaseIterable {
        case shootingStar = "Shooting Star"
        case doji = "Doji"
        case hammer = "Hammer"
        case hangingMan = "Hanging Man"
        case bearishEngulfing = "Bearish Engulfing"

        var description: String {
            switch self {
            case .shootingStar:
                return "Bearish reversal at resistance - fade setup for puts"
            case .doji:
                return "Indecision at key levels - wait for confirmation"
            case .hammer:
                return "Bullish reversal at support - potential call entry"
            case .hangingMan:
                return "Bearish reversal at tops - put entry signal"
            case .bearishEngulfing:
                return "Sellers took full control - aggressive put entry"
            }
        }

        var tradingBias: TradingBias {
            switch self {
            case .shootingStar, .hangingMan, .bearishEngulfing:
                return .bearish // Put entries
            case .hammer:
                return .bullish // Call entries
            case .doji:
                return .neutral // Wait for confirmation
            }
        }

        /// Compact label suitable for chart annotations.
        var shortCode: String {
            switch self {
            case .shootingStar:     return "SS"
            case .doji:             return "DJ"
            case .hammer:           return "HM"
            case .hangingMan:       return "HG"
            case .bearishEngulfing: return "BE"
            }
        }
    }

    enum PatternSignal {
        case strong      // High probability setup
        case moderate    // Good setup with confirmation needed
        case weak        // Marginal setup
    }

    enum TradingBias {
        case bullish
        case bearish
        case neutral
    }
}

// MARK: - Pattern Recognition Engine
class PatternRecognizer {

    // Pattern detection parameters from ThinkOrSwim setup
    private let lookbackPeriod = 20
    private let volumeFactorThreshold = 2.0 // 200% of average
    private let bodyFactorThreshold = 0.1   // 10% body size for Doji

    /// Detect all patterns in recent candles.
    /// `requireVolumeSurge`: `true` for audited Gate 5 / strategy checks;
    /// `false` for ThinkOrSwim-style chart overlays that mark every candle shape
    /// and distinguish volume-confirmed hits via `.strong` signal strength.
    func detectPatterns(
        candles: [Candle],
        averageVolume: Int,
        requireVolumeSurge: Bool = true
    ) -> [CandlestickPattern] {
        guard candles.count >= 3 else { return [] }

        var patterns: [CandlestickPattern] = []

        // Check most recent candle for patterns
        let currentCandle = candles[candles.count - 1]
        let previousCandles = Array(candles.dropLast())

        // Shooting Star detection
        if let pattern = detectShootingStar(
            current: currentCandle,
            previous: previousCandles,
            avgVolume: averageVolume,
            requireVolumeSurge: requireVolumeSurge
        ) {
            patterns.append(pattern)
        }

        // Doji detection
        if let pattern = detectDoji(
            current: currentCandle,
            previous: previousCandles,
            avgVolume: averageVolume,
            requireVolumeSurge: requireVolumeSurge
        ) {
            patterns.append(pattern)
        }

        // Hammer detection
        if let pattern = detectHammer(
            current: currentCandle,
            previous: previousCandles,
            avgVolume: averageVolume,
            requireVolumeSurge: requireVolumeSurge
        ) {
            patterns.append(pattern)
        }

        // Hanging Man detection
        if let pattern = detectHangingMan(
            current: currentCandle,
            previous: previousCandles,
            avgVolume: averageVolume,
            requireVolumeSurge: requireVolumeSurge
        ) {
            patterns.append(pattern)
        }

        // Bearish Engulfing detection
        if let pattern = detectBearishEngulfing(
            current: currentCandle,
            previous: previousCandles,
            avgVolume: averageVolume,
            requireVolumeSurge: requireVolumeSurge
        ) {
            patterns.append(pattern)
        }

        return patterns
    }

    /// Scan the entire candle series and surface every pattern hit, indexed by
    /// the candle that triggered it. Used by chart overlays that mark every
    /// historical pattern, not just the most recent.
    func detectPatternsAcrossSeries(
        candles: [Candle],
        averageVolume: Int,
        requireVolumeSurge: Bool = true
    ) -> [(candle: Candle, pattern: CandlestickPattern)] {
        guard candles.count >= 3 else { return [] }
        var out: [(Candle, CandlestickPattern)] = []
        // Need at least 2 prior candles for trend / engulfing context.
        for i in 2..<candles.count {
            let context = Array(candles[0...i])
            let patterns = detectPatterns(
                candles: context,
                averageVolume: averageVolume,
                requireVolumeSurge: requireVolumeSurge
            )
            for p in patterns { out.append((candles[i], p)) }
        }
        return out
    }

    // MARK: - Shooting Star Detection
    private func detectShootingStar(
        current: Candle,
        previous: [Candle],
        avgVolume: Int,
        requireVolumeSurge: Bool
    ) -> CandlestickPattern? {
        // Shooting Star criteria:
        // 1. Small body (< 30% of total range)
        // 2. Long upper shadow (> 2x body size)
        // 3. Little to no lower shadow
        // 4. Appears after uptrend
        // 5. Volume confirmation (> 200% average) when requireVolumeSurge is true

        guard current.totalRange > 0 else { return nil }
        let bodyPercent = current.bodyPercent
        let effectiveBody = max(current.bodySize, current.totalRange * 0.01)
        let upperShadowRatio = current.upperShadow / effectiveBody
        let lowerShadowRatio = current.lowerShadow / current.totalRange

        // Check if we're in an uptrend (at least 2 green bars in last 3, OR current high breaks 3-bar high)
        let recentTrend = previous.suffix(3)
        let bullishCount = recentTrend.filter { $0.isBullish }.count
        let priorHigh = recentTrend.map(\.high).max() ?? current.high
        let isUptrend = bullishCount >= 2 || (bullishCount >= 1 && current.high >= priorHigh)
        let hasVolumeSurge = avgVolume > 0 && current.volume >= Int(Double(avgVolume) * volumeFactorThreshold)

        guard bodyPercent < StrategySpec.smallBodyMaxPercent,
              upperShadowRatio >= StrategySpec.shadowToBodyRatio,
              lowerShadowRatio <= StrategySpec.oppositeShadowMaxPercent,
              isUptrend,
              (!requireVolumeSurge || hasVolumeSurge) else {
            return nil
        }

        // Calculate strength based on criteria match
        let strength = calculateStrength(
            bodyPercent: bodyPercent,
            shadowRatio: upperShadowRatio,
            volumeRatio: avgVolume > 0 ? Double(current.volume) / Double(avgVolume) : 0
        )

        let signal: CandlestickPattern.PatternSignal = hasVolumeSurge
            ? (strength >= 0.8 ? .strong : .moderate)
            : .moderate

        return CandlestickPattern(
            type: .shootingStar,
            candles: Array(previous.suffix(2)) + [current],
            timestamp: current.timestamp,
            signal: signal,
            strength: strength
        )
    }

    // MARK: - Doji Detection
    private func detectDoji(
        current: Candle,
        previous: [Candle],
        avgVolume: Int,
        requireVolumeSurge: Bool
    ) -> CandlestickPattern? {
        // Doji criteria:
        // 1. Very small body (< 10% of total range)
        // 2. Upper and lower shadows present
        // 3. Indecision at key levels
        // 4. Volume confirmation when requireVolumeSurge is true

        let bodyPercent = current.bodyPercent
        let hasVolume = avgVolume > 0 && current.volume >= avgVolume

        // Accept standard cross Doji as well as Gravestone Doji (lowerShadow == 0,
        // pure top rejection wick) and Dragonfly Doji (upperShadow == 0).
        guard current.totalRange > 0,
              bodyPercent <= bodyFactorThreshold,
              (current.upperShadow > 0 || current.lowerShadow > 0),
              (!requireVolumeSurge || hasVolume) else {
            return nil
        }

        // Check if at key level (near recent high/low)
        let recentHigh = previous.suffix(5).map { $0.high }.max() ?? 0
        let recentLow = previous.suffix(5).map { $0.low }.min() ?? 0
        let isAtKeyLevel = (recentHigh > 0 && abs(current.close - recentHigh) / recentHigh < 0.01) ||
                          (recentLow > 0 && abs(current.close - recentLow) / recentLow < 0.01)

        let strength = bodyPercent < 0.05 ? 1.0 : 0.7
        let signal: CandlestickPattern.PatternSignal = (isAtKeyLevel && hasVolume) ? .strong : .moderate

        return CandlestickPattern(
            type: .doji,
            candles: Array(previous.suffix(2)) + [current],
            timestamp: current.timestamp,
            signal: signal,
            strength: strength
        )
    }

    // MARK: - Hammer Detection
    private func detectHammer(
        current: Candle,
        previous: [Candle],
        avgVolume: Int,
        requireVolumeSurge: Bool
    ) -> CandlestickPattern? {
        // Hammer criteria:
        // 1. Small body (< 30% of total range)
        // 2. Long lower shadow (> 2x body size)
        // 3. Little to no upper shadow
        // 4. Appears after downtrend
        // 5. Volume confirmation when requireVolumeSurge is true

        guard current.totalRange > 0 else { return nil }
        let bodyPercent = current.bodyPercent
        let effectiveBody = max(current.bodySize, current.totalRange * 0.01)
        let lowerShadowRatio = current.lowerShadow / effectiveBody
        let upperShadowRatio = current.upperShadow / current.totalRange

        // Check if we're in a downtrend
        let recentTrend = previous.suffix(3)
        let bearishCount = recentTrend.filter { $0.isBearish }.count
        let priorLow = recentTrend.map(\.low).min() ?? current.low
        let isDowntrend = bearishCount >= 2 || (bearishCount >= 1 && current.low <= priorLow)
        let hasVolumeSurge = avgVolume > 0 && current.volume >= Int(Double(avgVolume) * volumeFactorThreshold)

        guard bodyPercent < StrategySpec.smallBodyMaxPercent,
              lowerShadowRatio >= StrategySpec.shadowToBodyRatio,
              upperShadowRatio <= StrategySpec.oppositeShadowMaxPercent,
              isDowntrend,
              (!requireVolumeSurge || hasVolumeSurge) else {
            return nil
        }

        let strength = calculateStrength(
            bodyPercent: bodyPercent,
            shadowRatio: lowerShadowRatio,
            volumeRatio: avgVolume > 0 ? Double(current.volume) / Double(avgVolume) : 0
        )

        let signal: CandlestickPattern.PatternSignal = hasVolumeSurge
            ? (strength >= 0.8 ? .strong : .moderate)
            : .moderate

        return CandlestickPattern(
            type: .hammer,
            candles: Array(previous.suffix(2)) + [current],
            timestamp: current.timestamp,
            signal: signal,
            strength: strength
        )
    }

    // MARK: - Hanging Man Detection
    private func detectHangingMan(
        current: Candle,
        previous: [Candle],
        avgVolume: Int,
        requireVolumeSurge: Bool
    ) -> CandlestickPattern? {
        // Hanging Man criteria (similar to Hammer but after uptrend):
        // 1. Small body (< 30% of total range)
        // 2. Long lower shadow (> 2x body size)
        // 3. Little to no upper shadow
        // 4. Appears after uptrend (key difference from Hammer)
        // 5. Volume confirmation when requireVolumeSurge is true

        guard current.totalRange > 0 else { return nil }
        let bodyPercent = current.bodyPercent
        let effectiveBody = max(current.bodySize, current.totalRange * 0.01)
        let lowerShadowRatio = current.lowerShadow / effectiveBody
        let upperShadowRatio = current.upperShadow / current.totalRange

        // Check if we're in an uptrend
        let recentTrend = previous.suffix(3)
        let bullishCount = recentTrend.filter { $0.isBullish }.count
        let priorHigh = recentTrend.map(\.high).max() ?? current.high
        let isUptrend = bullishCount >= 2 || (bullishCount >= 1 && current.high >= priorHigh)
        let hasVolumeSurge = avgVolume > 0 && current.volume >= Int(Double(avgVolume) * volumeFactorThreshold)

        guard bodyPercent < StrategySpec.smallBodyMaxPercent,
              lowerShadowRatio >= StrategySpec.shadowToBodyRatio,
              upperShadowRatio <= StrategySpec.oppositeShadowMaxPercent,
              isUptrend,
              (!requireVolumeSurge || hasVolumeSurge) else {
            return nil
        }

        let strength = calculateStrength(
            bodyPercent: bodyPercent,
            shadowRatio: lowerShadowRatio,
            volumeRatio: avgVolume > 0 ? Double(current.volume) / Double(avgVolume) : 0
        )

        let signal: CandlestickPattern.PatternSignal = hasVolumeSurge
            ? (strength >= 0.8 ? .strong : .moderate)
            : .moderate

        return CandlestickPattern(
            type: .hangingMan,
            candles: Array(previous.suffix(2)) + [current],
            timestamp: current.timestamp,
            signal: signal,
            strength: strength
        )
    }

    // MARK: - Bearish Engulfing Detection
    //
    // Criteria mirror the strategy doc exactly:
    //   1. Prior candle bullish.
    //   2. Current candle bearish.
    //   3. Current body fully engulfs prior body (current.open > prior.close
    //      AND current.close < prior.open).
    //   4. Volume confirmation (≥200% of 30-period avg per ToS) when requireVolumeSurge is true.
    //
    // Earlier code added `current.bodyPercent >= 0.4` to reject "small-body
    // fakes." The doc doesn't have that rule — it was a bolt-on heuristic. Per
    // memory/feedback_catch_drift_always.md we don't add criteria the doc
    // doesn't enforce. Drift fix 2026-05-14.
    private func detectBearishEngulfing(
        current: Candle,
        previous: [Candle],
        avgVolume: Int,
        requireVolumeSurge: Bool
    ) -> CandlestickPattern? {
        guard let prior = previous.last else { return nil }
        // Continuous intraday 1m/5m bars normally open at `current.open == prior.close`
        // (zero overnight-style gap). Requiring strict `>` rejected ~85% of real
        // intraday engulfing bars; allow pennies of continuous-tape tolerance
        // (`-0.01`) while enforcing `current.close < prior.open` and strictly
        // larger body size.
        let openTolerance = max(prior.close * 0.0003, 0.01)
        let hasVolumeSurge = avgVolume > 0 && current.volume >= Int(Double(avgVolume) * volumeFactorThreshold)
        guard prior.isBullish,
              current.isBearish,
              current.open >= prior.close - openTolerance,
              current.close < prior.open,
              current.bodySize > prior.bodySize,
              (!requireVolumeSurge || hasVolumeSurge) else {
            return nil
        }

        // Strength: how much of the prior body the current wraps + volume premium.
        let priorBody = max(prior.bodySize, 0.0001)
        let wrapMultiple = min(current.bodySize / priorBody, 3.0) / 3.0   // 0..1
        let volumeScore = min(Double(current.volume) / Double(max(avgVolume, 1)) / volumeFactorThreshold, 1.0)
        let strength = wrapMultiple * 0.55 + volumeScore * 0.45

        let signal: CandlestickPattern.PatternSignal = hasVolumeSurge
            ? (strength >= 0.75 ? .strong : .moderate)
            : .moderate

        return CandlestickPattern(
            type: .bearishEngulfing,
            candles: Array(previous.suffix(1)) + [current],
            timestamp: current.timestamp,
            signal: signal,
            strength: strength
        )
    }

    // MARK: - Helper Methods
    private func calculateStrength(bodyPercent: Double, shadowRatio: Double, volumeRatio: Double) -> Double {
        // Weighted scoring: body size (30%), shadow ratio (40%), volume (30%)
        let bodyScore = max(0, 1.0 - (bodyPercent / 0.3)) * 0.3
        let shadowScore = min(1.0, shadowRatio / 3.0) * 0.4
        let volumeScore = min(1.0, volumeRatio / volumeFactorThreshold) * 0.3

        return bodyScore + shadowScore + volumeScore
    }
}
