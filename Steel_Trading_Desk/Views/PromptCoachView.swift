import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

// MARK: - Prompt Desk (Second Read Cockpit)
//
// Fast, zero-friction workflow:
//   1. Pick a prompt on the left (Live Check is selected by default; every
//      scheduled ET window, Post-Trade Review, and Crisis/Tilt check is one
//      click away — never locked out).
//   2. Verify the live tape strip injected into the prompt.
//   3. Hit COPY PROMPT (or 1-click Copy + Open in ChatGPT / Claude / Gemini).

struct PromptCoachView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel = PromptCoachViewModel()
    @ObservedObject private var liveTape = LiveTapeService.shared

    @State private var selectedItemID: String = "live-check"
    @State private var copiedFeedback: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(DesignSystem.hairline).frame(height: 1)

            #if os(macOS)
            HStack(spacing: 0) {
                promptSidebar
                    .frame(width: 240)
                    .background(DesignSystem.bg1)

                Rectangle().fill(DesignSystem.hairline).frame(width: 1)

                promptWorkspace
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(DesignSystem.bg)
            }
            #else
            VStack(spacing: 0) {
                mobilePromptPicker
                Rectangle().fill(DesignSystem.hairline).frame(height: 1)
                promptWorkspace
            }
            #endif
        }
        .frame(minWidth: 780, idealWidth: 900, minHeight: 580, idealHeight: 680)
        .background(DesignSystem.bg.ignoresSafeArea())
        .task {
            await viewModel.startMonitoring()
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Text("SECOND READ · PROMPT DESK")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.6)
                    .foregroundColor(DesignSystem.amber)
                Text("COPY → PASTE INTO AI FOR COLD DISCIPLINE CHECK")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(DesignSystem.muted)
                    .lineLimit(1)
            }

            Spacer()

            headerActionButton("arrow.clockwise", label: "REFRESH") {
                viewModel.refreshPrompts()
            }

            #if os(macOS)
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(DesignSystem.text2)
                    .frame(width: 28, height: 28)
                    .background(DesignSystem.bg1)
                    .overlay(Rectangle().stroke(DesignSystem.hairline, lineWidth: 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help("Close Prompt Desk")
            #endif
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(DesignSystem.bg1)
    }

    private func headerActionButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(label)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .tracking(0.8)
            }
            .foregroundColor(DesignSystem.text2)
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(DesignSystem.bg)
            .overlay(Rectangle().stroke(DesignSystem.hairline, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Left Sidebar (Pick Prompt)

    private var promptSidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                sidebarSection("NOW")
                sidebarRow(
                    id: "live-check",
                    title: "LIVE TAPE CHECK",
                    subtitle: "All 5 gates · ready anytime",
                    badge: liveTape.isLive ? "LIVE" : "TAPE",
                    badgeAccent: liveTape.isLive ? DesignSystem.long : DesignSystem.amber
                )

                sidebarSection("ET WINDOWS")
                ForEach(viewModel.scheduledWindowPrompts, id: \.id) { prompt in
                    let status = viewModel.etScheduleStatus(for: prompt)
                    sidebarRow(
                        id: "sched-\(prompt.type.rawKey)",
                        title: prompt.type.shortTitle,
                        subtitle: status.clockLabel,
                        badge: status.badge,
                        badgeAccent: status.accent
                    )
                }

                sidebarSection("REVIEW & DISCIPLINE")
                sidebarRow(
                    id: "post-trade",
                    title: "POST-TRADE REVIEW",
                    subtitle: viewModel.postTradeAnalysisPrompt != nil ? "Journal trade loaded" : "Manual trade debrief",
                    badge: viewModel.postTradeAnalysisPrompt != nil ? "READY" : nil,
                    badgeAccent: DesignSystem.long
                )
                sidebarRow(
                    id: "crisis",
                    title: "CRISIS MODE (VIX >30)",
                    subtitle: "Regime & size cut check",
                    badge: (viewModel.manualDataEntry?.vixLevel ?? 0) >= 30 ? "ACTIVE" : nil,
                    badgeAccent: DesignSystem.short
                )
                sidebarRow(
                    id: "tilt",
                    title: "LOSING STREAK / TILT",
                    subtitle: "Reset before forcing a trade",
                    badge: nil,
                    badgeAccent: DesignSystem.short
                )

                if !viewModel.promptHistory.isEmpty {
                    sidebarSection("RECENTLY COPIED")
                    ForEach(Array(viewModel.promptHistory.prefix(4))) { record in
                        HStack {
                            Text(record.label)
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundColor(DesignSystem.muted)
                                .lineLimit(1)
                            Spacer()
                            Text(record.timestamp, style: .relative)
                                .font(.system(size: 10, weight: .regular, design: .monospaced))
                                .foregroundColor(DesignSystem.faint)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                    }
                }
            }
        }
    }

    private func sidebarSection(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .tracking(1.4)
            .foregroundColor(DesignSystem.muted)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DesignSystem.bg)
            .overlay(Rectangle().fill(DesignSystem.hairline).frame(height: 1), alignment: .top)
            .overlay(Rectangle().fill(DesignSystem.hairline).frame(height: 1), alignment: .bottom)
    }

    private func sidebarRow(
        id: String,
        title: String,
        subtitle: String,
        badge: String?,
        badgeAccent: Color
    ) -> some View {
        let isSelected = selectedItemID == id
        return Button {
            selectedItemID = id
            copiedFeedback = nil
        } label: {
            HStack(spacing: 8) {
                Rectangle()
                    .fill(isSelected ? DesignSystem.amber : Color.clear)
                    .frame(width: 3)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                        .foregroundColor(isSelected ? DesignSystem.amber : DesignSystem.text)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                        .foregroundColor(DesignSystem.muted)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if let badge {
                    Text(badge)
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundColor(badge == "LIVE" || badge == "ACTIVE" ? .black : badgeAccent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(badge == "LIVE" || badge == "ACTIVE" ? badgeAccent : badgeAccent.opacity(0.14))
                }
            }
            .padding(.trailing, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? DesignSystem.amber.opacity(0.08) : Color.clear)
            .overlay(Rectangle().fill(DesignSystem.hairline).frame(height: 1), alignment: .bottom)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    #if !os(macOS)
    private var mobilePromptPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                mobileChip("live-check", "LIVE CHECK")
                ForEach(viewModel.scheduledWindowPrompts, id: \.id) { p in
                    mobileChip("sched-\(p.type.rawKey)", p.type.shortTitle)
                }
                mobileChip("post-trade", "POST-TRADE")
                mobileChip("crisis", "CRISIS")
                mobileChip("tilt", "TILT RESET")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(DesignSystem.bg1)
    }

    private func mobileChip(_ id: String, _ label: String) -> some View {
        let isSelected = selectedItemID == id
        return Button {
            selectedItemID = id
            copiedFeedback = nil
        } label: {
            Text(label)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(isSelected ? .black : DesignSystem.text2)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(isSelected ? DesignSystem.amber : DesignSystem.bg)
                .overlay(Rectangle().stroke(isSelected ? Color.clear : DesignSystem.hairline, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    #endif

    // MARK: - Right Workspace (Live Strip + Prompt + Actions)

    private var activePromptSpec: (title: String, purpose: String, text: String) {
        if selectedItemID == "live-check" {
            return (
                "LIVE TAPE CHECK",
                "Paste into an AI for a brutally honest Go / No-Go second read on your live 5 gates.",
                viewModel.currentTapePrompt(snapshot: liveTape.lastSnapshot)
            )
        }
        if selectedItemID == "post-trade" {
            return (
                "POST-TRADE REVIEW",
                "Debrief your latest Trade Journal entry against your VXX discipline rules.",
                viewModel.postTradeAnalysisPrompt ?? viewModel.fallbackPostTradePrompt
            )
        }
        if selectedItemID == "crisis" {
            let p = PromptLibrary.shared.prompts.first(where: { $0.type == .crisisMode })
            return (
                "CRISIS MODE (VIX > 30)",
                "Check whether VIX regime expansion invalidates standard fade sizing.",
                p.map { viewModel.generatePromptWithLiveData($0, snapshot: liveTape.lastSnapshot) } ?? ""
            )
        }
        if selectedItemID == "tilt" {
            let p = PromptLibrary.shared.prompts.first(where: { $0.type == .losingStreak })
            return (
                "LOSING STREAK / TILT RESET",
                "Run before taking another contract after consecutive losses.",
                p.map { viewModel.generatePromptWithLiveData($0, snapshot: liveTape.lastSnapshot) } ?? ""
            )
        }
        if let match = viewModel.scheduledWindowPrompts.first(where: { "sched-\($0.type.rawKey)" == selectedItemID }) {
            return (
                match.type.displayName.uppercased(),
                "Pre-filled with live VXX/VIX/VWAP/volume data for the \(viewModel.etScheduleStatus(for: match).clockLabel) window.",
                viewModel.generatePromptWithLiveData(match, snapshot: liveTape.lastSnapshot)
            )
        }
        return (
            "LIVE TAPE CHECK",
            "Live 5-gate discipline check.",
            viewModel.currentTapePrompt(snapshot: liveTape.lastSnapshot)
        )
    }

    private var promptWorkspace: some View {
        let spec = activePromptSpec

        return VStack(alignment: .leading, spacing: 0) {
            // Live data strip injected into this prompt
            injectedLiveTapeStrip
            Rectangle().fill(DesignSystem.hairline).frame(height: 1)
            injectedOptionsStrip
            Rectangle().fill(DesignSystem.hairline).frame(height: 1)

            // Prompt title + purpose
            VStack(alignment: .leading, spacing: 4) {
                Text(spec.title)
                    .font(DesignSystem.Typography.headlineFont)
                    .foregroundColor(DesignSystem.amber)
                Text(spec.purpose)
                    .font(.system(size: 12, weight: .regular, design: .default))
                    .foregroundColor(DesignSystem.text2)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            // Crisp, selectable prompt preview
            ScrollView {
                Text(spec.text)
                    .font(.system(size: 12.5, weight: .regular, design: .monospaced))
                    .foregroundColor(DesignSystem.text)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
            .background(DesignSystem.bg1)
            .overlay(Rectangle().stroke(DesignSystem.hairline, lineWidth: 1))
            .padding(.horizontal, 16)

            // Action bar: primary Copy + 1-click Copy & Open in AI
            VStack(spacing: 8) {
                Button {
                    copyAndRecord(title: spec.title, text: spec.text, feedback: "COPIED TO CLIPBOARD")
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: copiedFeedback != nil ? "checkmark.circle.fill" : "doc.on.clipboard.fill")
                            .font(.system(size: 13, weight: .bold))
                        Text(copiedFeedback ?? "COPY PROMPT")
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .tracking(1.2)
                    }
                    .foregroundColor(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(copiedFeedback != nil ? DesignSystem.long : DesignSystem.amber)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                #if os(macOS)
                HStack(spacing: 8) {
                    aiLaunchButton("COPY + CLAUDE", urlString: "https://claude.ai/new", title: spec.title, text: spec.text)
                    aiLaunchButton("COPY + CHATGPT", urlString: "https://chatgpt.com/", title: spec.title, text: spec.text)
                    aiLaunchButton("COPY + GEMINI", urlString: "https://gemini.google.com/app", title: spec.title, text: spec.text)
                }
                #endif
            }
            .padding(16)
        }
    }

    private var injectedLiveTapeStrip: some View {
        HStack(spacing: 12) {
            if let entry = viewModel.manualDataEntry {
                stripMetric("VXX", String(format: "$%.2f", entry.price), accent: DesignSystem.text)
                stripMetric("VIX", String(format: "%.2f", entry.vixLevel), accent: DesignSystem.text)
                stripMetric("RATIO", String(format: "%.3f", entry.ratio),
                            accent: entry.ratio >= StrategySpec.minimumRatioForEntry ? DesignSystem.long : DesignSystem.short)
                stripMetric("VOL", "\(Int(entry.volumePercent))%",
                            accent: entry.volumePercent >= entry.timeWindow.requiredVolumePercent ? DesignSystem.long : DesignSystem.short)
                if entry.vwapValue > 0 {
                    stripMetric("VWAP", String(format: "$%.2f %@", entry.vwapValue, entry.vwapPosition.shortName), accent: DesignSystem.vwap)
                }
                stripMetric("WIN", entry.timeWindow.shortName, accent: DesignSystem.amber)
            } else {
                Text("NO LIVE TAPE YET — ENTER TAPE OR ENABLE SCHWAB LIVE")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(DesignSystem.short)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(DesignSystem.bg1)
    }

    private var injectedOptionsStrip: some View {
        HStack(spacing: 10) {
            Text("OPTIONS")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(DesignSystem.amber)

            if viewModel.isLoadingChains && viewModel.liveChainPicks == nil {
                Text("FETCHING LIVE VXX & SPY CHAINS...")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(DesignSystem.muted)
            } else if let picks = viewModel.liveChainPicks {
                optionPickChip("VXX P", picks.vxxPut, accent: DesignSystem.amber)
                optionPickChip("VXX C", picks.vxxCall, accent: DesignSystem.vwap)
                optionPickChip("SPY P", picks.spyPut, accent: DesignSystem.short)
                optionPickChip("SPY C", picks.spyCall, accent: DesignSystem.long)
                if let note = picks.statusNote, picks.isEmpty {
                    Text(note)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundColor(DesignSystem.muted)
                        .lineLimit(1)
                }
            } else {
                Text("CONNECT SCHWAB LIVE FOR AUTO OPTIONS")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(DesignSystem.faint)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(DesignSystem.bg)
    }

    @ViewBuilder
    private func optionPickChip(_ label: String, _ pick: ContractSuggestion?, accent: Color) -> some View {
        if let pick {
            HStack(spacing: 4) {
                Text(label)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundColor(.black)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(accent)
                Text(String(format: "$%.0f · %.2fΔ · $%.2f", pick.contract.strike, abs(pick.contract.delta), pick.contract.ask))
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(DesignSystem.text2)
            }
        }
    }

    private func stripMetric(_ label: String, _ value: String, accent: Color) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(DesignSystem.muted)
            Text(value)
                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                .foregroundColor(accent)
        }
    }

    #if os(macOS)
    private func aiLaunchButton(_ label: String, urlString: String, title: String, text: String) -> some View {
        Button {
            copyAndRecord(title: title, text: text, feedback: "COPIED · OPENING \(label.replacingOccurrences(of: "COPY + ", with: ""))")
            if let url = URL(string: urlString) {
                NSWorkspace.shared.open(url)
            }
        } label: {
            HStack(spacing: 5) {
                Text(label)
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .tracking(0.6)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 9.5, weight: .bold))
            }
            .foregroundColor(DesignSystem.text2)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(DesignSystem.bg1)
            .overlay(Rectangle().stroke(DesignSystem.hairline, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    #endif

    private func copyAndRecord(title: String, text: String, feedback: String) {
        copyToPasteboard(text)
        viewModel.recordCopy(label: title)
        copiedFeedback = feedback
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            copiedFeedback = nil
        }
    }

    private func copyToPasteboard(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

// MARK: - PromptType Presentation Helpers

private extension TradingPrompt.PromptType {
    var rawKey: String {
        switch self {
        case .preMarketAnalysis: return "premarket"
        case .morningWindow: return "morning"
        case .lunchWindow: return "lunch"
        case .powerHourAnalysis: return "power"
        case .institutionalFlowAlert: return "inst"
        case .exitReminder: return "exit"
        case .postTradeAnalysis: return "post"
        case .weeklyReview: return "weekly"
        case .monthlyReview: return "monthly"
        case .crisisMode: return "crisis"
        case .losingStreak: return "streak"
        }
    }

    var shortTitle: String {
        switch self {
        case .preMarketAnalysis: return "PRE-MARKET"
        case .morningWindow: return "MORNING FADE"
        case .lunchWindow: return "LUNCH CHECK"
        case .powerHourAnalysis: return "POWER HOUR"
        case .institutionalFlowAlert: return "INSTITUTIONAL"
        case .exitReminder: return "EXIT REMINDER"
        case .postTradeAnalysis: return "POST-TRADE"
        case .weeklyReview: return "WEEKLY"
        case .monthlyReview: return "MONTHLY"
        case .crisisMode: return "CRISIS MODE"
        case .losingStreak: return "TILT RESET"
        }
    }
}

// MARK: - Prompt History Record
struct PromptHistoryRecord: Identifiable {
    let id = UUID()
    let label: String
    let timestamp: Date
}

// MARK: - Live Chain Comparison
struct LiveChainComparison {
    let vxxPut: ContractSuggestion?
    let vxxCall: ContractSuggestion?
    let spyPut: ContractSuggestion?
    let spyCall: ContractSuggestion?
    let statusNote: String?

    var isEmpty: Bool {
        vxxPut == nil && vxxCall == nil && spyPut == nil && spyCall == nil
    }
}

// MARK: - View Model
@MainActor
class PromptCoachViewModel: ObservableObject {
    @Published var activePrompt: TradingPrompt?
    @Published var todayPrompts: [TradingPrompt] = []
    @Published var conditionalPrompts: [TradingPrompt] = []
    @Published var promptHistory: [PromptHistoryRecord] = []
    @Published var manualDataEntry: MarketDataEntry?
    @Published var postTradeAnalysisPrompt: String? = nil
    @Published var liveChainPicks: LiveChainComparison? = nil
    @Published var isLoadingChains: Bool = false

    private let promptLibrary = PromptLibrary.shared
    private let journal = TradeJournal.shared
    private var monitoringTask: Task<Void, Never>?

    init() {
        loadManualDataEntry()
        loadTodayPrompts()
        refreshPostTradePrompt()
    }

    var scheduledWindowPrompts: [TradingPrompt] {
        todayPrompts.filter {
            switch $0.type {
            case .preMarketAnalysis, .morningWindow, .lunchWindow, .powerHourAnalysis, .institutionalFlowAlert, .exitReminder:
                return true
            default:
                return false
            }
        }
    }

    func startMonitoring() async {
        loadTodayPrompts()
        loadManualDataEntry()
        checkActivePrompt()
        checkConditionalPrompts()
        refreshPostTradePrompt()
        await loadLiveChainPicks()

        monitoringTask?.cancel()
        monitoringTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard !Task.isCancelled else { break }
                loadManualDataEntry()
                checkActivePrompt()
                checkConditionalPrompts()
            }
        }
    }

    func loadLiveChainPicks() async {
        guard AppConfig.Schwab.hasOAuthTokens else { return }
        guard !isLoadingChains else { return }
        isLoadingChains = true
        defer { isLoadingChains = false }

        let availability = OptionSelector.chainAvailability(symbol: "VXX")
        if case .closedFrozenChain(let reason) = availability {
            liveChainPicks = LiveChainComparison(
                vxxPut: nil, vxxCall: nil, spyPut: nil, spyCall: nil, statusNote: reason
            )
            return
        }

        let ratio = manualDataEntry?.ratio ?? 0
        let vxxTier = ratio >= StrategySpec.minimumRatioForEntry
            ? StrategySpec.tier(forRatio: ratio)
            : StrategySpec.tier(forRatio: StrategySpec.minimumRatioForEntry)
        let mult = manualDataEntry?.timeWindow.positionSizeMultiplier ?? 1.0
        let vxxBudget = max(Double(vxxTier.maxPositionDollars) * max(mult, 0.25), 250)
        let spyBudget = max(Double(StrategySpec.tier(forRatio: StrategySpec.minimumRatioForEntry).maxPositionDollars) * max(mult, 0.25), 350)

        async let vxxChainTask: OptionsChain? = try? SchwabService.shared.fetchOptionsChain("VXX")
        async let spyChainTask: OptionsChain? = try? SchwabService.shared.fetchOptionsChain("SPY")

        let vxxChain = await vxxChainTask
        let spyChain = await spyChainTask

        let vxxPut = vxxChain.flatMap {
            OptionSelector.suggestWithFallback(side: .put, chain: $0, budget: vxxBudget, isExtendedGTH: availability.isExtendedGTH)
        }
        let vxxCall = vxxChain.flatMap {
            OptionSelector.suggestWithFallback(side: .call, chain: $0, budget: vxxBudget, isExtendedGTH: availability.isExtendedGTH)
        }
        let spyPut = spyChain.flatMap {
            OptionSelector.suggestWithFallback(side: .put, chain: $0, budget: spyBudget, isExtendedGTH: availability.isExtendedGTH)
        }
        let spyCall = spyChain.flatMap {
            OptionSelector.suggestWithFallback(side: .call, chain: $0, budget: spyBudget, isExtendedGTH: availability.isExtendedGTH)
        }

        let note: String? = (vxxChain == nil && spyChain == nil)
            ? "Unable to fetch live Schwab chains right now."
            : nil
        liveChainPicks = LiveChainComparison(
            vxxPut: vxxPut,
            vxxCall: vxxCall,
            spyPut: spyPut,
            spyCall: spyCall,
            statusNote: note
        )
    }

    func loadTodayPrompts() {
        todayPrompts = promptLibrary.getTodayPrompts()
    }

    func checkActivePrompt() {
        activePrompt = promptLibrary.getScheduledPrompt()
    }

    func checkConditionalPrompts() {
        let vix = manualDataEntry?.vixLevel ?? 0
        let losingStreak = journal.calculateLosingStreak()
        conditionalPrompts = promptLibrary.checkConditionalPrompts(vix: vix, losingStreak: losingStreak)
    }

    func loadManualDataEntry() {
        if let data = UserDefaults.standard.data(forKey: "lastMarketDataEntry"),
           let entry = try? JSONDecoder().decode(MarketDataEntry.self, from: data) {
            manualDataEntry = entry
        }
    }

    func recordCopy(label: String) {
        promptHistory.insert(PromptHistoryRecord(label: label, timestamp: Date()), at: 0)
    }

    struct ScheduleStatus {
        let clockLabel: String
        let badge: String?
        let accent: Color
    }

    /// Always computed in America/New_York ET (never device local timezone).
    func etScheduleStatus(for prompt: TradingPrompt, now: Date = Date()) -> ScheduleStatus {
        guard case let .time(hour, minute) = prompt.scheduledTime else {
            return ScheduleStatus(clockLabel: "Conditional", badge: nil, accent: DesignSystem.muted)
        }
        let clockLabel = String(format: "%02d:%02d ET", hour, minute)
        let cal = StrategySpec.easternCalendar
        let comps = cal.dateComponents(in: StrategySpec.easternTimeZone, from: now)
        let nowMin = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        let targetMin = hour * 60 + minute
        let diff = targetMin - nowMin

        if abs(diff) <= 15 {
            return ScheduleStatus(clockLabel: clockLabel, badge: "LIVE", accent: DesignSystem.long)
        }
        if diff > 0 {
            let text = diff >= 60 ? "IN \(diff / 60)H" : "IN \(diff)M"
            return ScheduleStatus(clockLabel: clockLabel, badge: text, accent: DesignSystem.amber)
        }
        return ScheduleStatus(clockLabel: clockLabel, badge: "PAST", accent: DesignSystem.faint)
    }

    /// Live-tape prompt built from the exact same 5-gate numbers shown on the desk.
    func currentTapePrompt(snapshot: LiveTapeService.LiveSnapshot?) -> String {
        guard let entry = manualDataEntry else {
            return "No live tape yet. Enable Schwab Live in Settings or enter a manual read first."
        }

        let reqVol = Int(entry.timeWindow.requiredVolumePercent)
        let volPass = entry.volumePercent >= entry.timeWindow.requiredVolumePercent
        let winPass = entry.timeWindow.isVXXEntryWindow
        let ratioPass = entry.ratio >= StrategySpec.minimumRatioForEntry

        var lines: [String] = [
            "Act as a strict, no-nonsense VXX fade trading coach. Evaluate my live 5-gate setup right now (\(dataFreshness(entry.timestamp))). Do not validate a weak trade.",
            "",
            "LIVE DESK READ:",
            "- VXX: $\(String(format: "%.2f", entry.price))",
            "- VIX: \(String(format: "%.2f", entry.vixLevel))",
            "- VXX/VIX Ratio: \(String(format: "%.3f", entry.ratio)) (\(entry.ratioTier.uppercased()))"
        ]
        if let snap = snapshot {
            let lead = snap.divergencePoints >= 0 ? "VXX outpacing VIX" : "VIX outpacing VXX"
            lines.append(String(format: "- VXX/VIX Divergence: VXX %+.2f%% vs VIX %+.2f%% (%@ by %+.2fpp)", snap.vxxPctChange, snap.vixPctChange, lead, snap.divergencePoints))
            if snap.spyPrice > 0 {
                let spyVol = LiveTapeService.volumePercent(from: snap.spyCandles, now: snap.timestamp)
                let spyPat = snap.spyPatternSummary ?? "none"
                lines.append(String(format: "- SPY: $%.2f (%+.2f%%) · VWAP $%.2f · Vol %.0f%% · Pattern: %@", snap.spyPrice, snap.spyPctChange, snap.spyVwap, spyVol, spyPat))
            }
        }
        if entry.vwapValue > 0 {
            lines.append(String(format: "- VXX VWAP: $%.2f (%@)", entry.vwapValue, entry.vwapPosition.shortName))
        } else {
            lines.append("- VXX VWAP: \(entry.vwapPosition.shortName)")
        }

        let patternLabel = entry.patternConfirmed
            ? (snapshot?.detectedPatternSummary ?? "Confirmed")
            : "Waiting (none confirmed)"

        let windowStatusLabel: String = {
            guard winPass else { return "FAIL" }
            switch entry.timeWindow {
            case .open, .afternoonFlex, .close:
                return "PASS (off-peak, reduced size)"
            default:
                return "PASS"
            }
        }()

        lines.append(contentsOf: [
            "",
            "FIVE-GATE ORDER OF ATTACK (VXX):",
            "1. Volume: \(Int(entry.volumePercent))% (need ≥\(reqVol)%) → \(volPass ? "PASS" : "FAIL")",
            "2. Window: \(entry.timeWindow.displayName) → \(windowStatusLabel)",
            "3. VXX/VIX Ratio: \(String(format: "%.3f", entry.ratio)) (need ≥\(String(format: "%.2f", StrategySpec.minimumRatioForEntry))) → \(ratioPass ? "PASS" : "FAIL")",
            "4. VWAP / Key Level: \(entry.keyLevelConfirmed ? "CONFIRMED" : "NOT CONFIRMED") → \(entry.keyLevelConfirmed ? "PASS" : "FAIL")",
            "5. Pattern: \(patternLabel) → \(entry.patternConfirmed ? "PASS" : "FAIL")"
        ])

        if let picks = liveChainPicks {
            lines.append("")
            lines.append("BEST LIVE OPTIONS CANDIDATES (ANY DIRECTION):")
            if picks.isEmpty {
                lines.append("- \(picks.statusNote ?? "No contracts matched Δ/DTE/spread/budget filters.")")
            } else {
                if let p = picks.vxxPut  { lines.append("- VXX PUT  (fade):    \(formatOptionLine(p))") }
                if let c = picks.vxxCall { lines.append("- VXX CALL (spike):   \(formatOptionLine(c))") }
                if let p = picks.spyPut  { lines.append("- SPY PUT  (bearish): \(formatOptionLine(p))") }
                if let c = picks.spyCall { lines.append("- SPY CALL (bullish): \(formatOptionLine(c))") }
            }
        }

        lines.append(contentsOf: [
            "",
            "GIVE ME A CRISP 4-PART VERDICT:",
            "1. GO or NO-GO right now? (Do not force a trade if the edge isn't there.)",
            "2. QUICK COMPARISON OF BEST TRADE (VXX Put vs VXX Call vs SPY Put vs SPY Call): rank the top 1-2 contracts by setup edge, spread/liquidity, and risk/reward — or state NO TRADE.",
            "3. If NO-GO, what exact trigger upgrades the #1 candidate to a real entry?",
            "4. For the #1 candidate, what is the exact invalidation / stop level?"
        ])
        return lines.joined(separator: "\n")
    }

    private func formatOptionLine(_ pick: ContractSuggestion) -> String {
        let side = pick.contract.type == .put ? "PUT" : "CALL"
        let band = pick.isDocFallback ? " [1-10d]" : ""
        return String(
            format: "$%.0f %@ (%@) · %dd · Δ %.2f · ask $%.2f × %d ($%.0f) · spread %.1f%%%@",
            pick.contract.strike,
            side,
            pick.tosOptionSymbol,
            pick.daysToExpiration,
            pick.contract.delta,
            pick.contract.ask,
            pick.contractCount,
            pick.estimatedCost,
            pick.spreadPercent * 100,
            band
        )
    }

    func generatePromptWithLiveData(_ prompt: TradingPrompt, snapshot: LiveTapeService.LiveSnapshot?) -> String {
        guard let entry = manualDataEntry else {
            return prompt.template + "\n\n[NOTE: No live tape loaded yet.]"
        }

        let actualVWAP = entry.vwapValue > 0
            ? entry.vwapValue
            : (entry.vwapPosition == .above ? entry.price * 0.99 : entry.price * 1.01)

        let marketData = MarketData(
            quote: Quote(
                symbol: "VXX",
                price: entry.price,
                volume: Int(entry.volumePercent * 10_000),
                vwap: actualVWAP,
                previousClose: entry.price,
                timestamp: entry.timestamp,
                recentCandles: snapshot?.vxxCandles ?? []
            ),
            vwap: actualVWAP,
            volume: Int(entry.volumePercent * 10_000),
            trades: 0,
            ivRank: 0,
            daysToEarnings: 0,
            hasFundamentalNews: false,
            vix: entry.vixLevel,
            vixDailyChange: snapshot?.vixPctChange ?? 0,
            spyDailyChange: 0,
            newsRisk: entry.newsRisk.toNewsRisk(),
            hasZDTEOptions: false,
            averageVolume: 1_000_000,
            averageOptionsVolume: 0,
            optionsVolume: 0,
            rsi: 0,
            emaBreakout: false,
            vwapBreakout: false,
            isWeeklyExpiration: false,
            otmProbability: 0,
            minutesSinceMarketOpen: 0,
            marketOpen: 0,
            detectedPattern: nil,
            technicalIndicators: nil,
            detectedArrowSignal: nil
        )

        let stats = TradingStats.current()
        var filledPrompt = prompt.generateWithLiveData(marketData: marketData, tradingStats: stats)
        filledPrompt = filledPrompt.replacingOccurrences(of: "[VOLUME_LEVEL]", with: volumeClassification(entry.volumePercent))
        filledPrompt += "\n\n[LIVE TAPE · \(dataFreshness(entry.timestamp))]"
        return filledPrompt
    }

    var fallbackPostTradePrompt: String {
        """
        You are my VXX fade trading coach. Review this trade against my 5-gate discipline rules (Volume ≥200%/300%, Window, VXX/VIX Ratio ≥1.45, VWAP/Key Level, Rejection Pattern, 16:15 ET close):

        - Entry price & time (ET): [FILL IN]
        - Exit price & time (ET): [FILL IN]
        - Contract & size: [FILL IN]
        - Result ($ / %): [FILL IN]
        - Did all 5 gates pass before entry? [YES/NO]

        In 4 concise bullet points: did I follow the system, what was the real edge or mistake, and what one rule do I enforce on the next setup?
        """
    }

    private func volumeClassification(_ volumePct: Double) -> String {
        if volumePct >= 400 { return "MAJOR INSTITUTION (\(Int(volumePct))%)" }
        if volumePct >= 300 { return "INSTITUTIONAL FLOW (\(Int(volumePct))%)" }
        if volumePct >= 200 { return "STANDARD ENTRY OK (\(Int(volumePct))%)" }
        return "BELOW THRESHOLD (\(Int(volumePct))%)"
    }

    private func dataFreshness(_ date: Date) -> String {
        let secs = Int(Date().timeIntervalSince(date))
        if secs < 60 { return "\(max(0, secs))s ago" }
        let mins = secs / 60
        if mins < 60 { return "\(mins)m ago" }
        return "\(mins / 60)h ago"
    }

    func refreshPostTradePrompt() {
        let context = journal.postTradeAnalysisContext()
        guard !context.isEmpty else {
            postTradeAnalysisPrompt = nil
            return
        }
        postTradeAnalysisPrompt = """
        You are a VXX trading coach. Analyze this trade entry against my 5-gate discipline framework: \
        Volume ≥200%/300%, valid ET window, VXX/VIX ratio ≥1.45, VWAP/key level, rejection pattern, no fresh news.

        \(context)

        In 3-4 concise sentences: did the setup meet all five gates? What was the actual edge? \
        What should be reinforced or avoided next time?
        """
    }

    func refreshPrompts() {
        loadManualDataEntry()
        loadTodayPrompts()
        checkActivePrompt()
        checkConditionalPrompts()
        refreshPostTradePrompt()
        Task { await loadLiveChainPicks() }
    }

    deinit {
        monitoringTask?.cancel()
    }
}
