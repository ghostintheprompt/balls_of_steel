import Foundation
import SwiftUI

enum MarketPhase: String, CaseIterable {
    case preMarket = "Pre-Market"
    case earlyGTH = "Early GTH"
    case opening = "Market Open"
    case midday = "Midday"
    case powerHour = "Power Hour"
    case institutional = "Institutional Flow"
    case afterHours = "After Hours"
    case overnightGTH = "Overnight 24x5"
    case regular = "Regular Hours"

    var color: Color {
        switch self {
        case .preMarket: return DesignSystem.amber
        case .earlyGTH: return DesignSystem.amber
        case .opening: return DesignSystem.long
        case .midday: return DesignSystem.steel
        case .powerHour: return DesignSystem.amber
        case .institutional: return DesignSystem.amber
        case .afterHours: return DesignSystem.short
        case .overnightGTH: return DesignSystem.vwap
        case .regular: return DesignSystem.steel
        }
    }

    var displayName: String {
        return self.rawValue
    }

    var isMarketOpen: Bool {
        switch self {
        case .opening, .midday, .powerHour, .institutional, .regular:
            return true
        case .earlyGTH, .overnightGTH:
            return AppConfig.ExtendedHours.isWatchEnabled
        case .preMarket, .afterHours:
            return false
        }
    }
}