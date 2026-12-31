import SwiftUI
import Combine
import Charts
#if os(macOS)
import AppKit
#endif

struct TradingDashboard: View {
    @ObservedObject var signalMonitor: SignalMonitor
    var openTape: (() -> Void)? = nil
    var openRisk: (() -> Void)? = nil
    @StateObject private var marketPulse = MarketPulse.shared
    @StateObject private var timeManager = TimeManager.shared
    @StateObject private var liveTape = LiveTapeService.shared
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @AppStorage("lastMarketDataEntry") private var lastMarketDataEntryData: Data = Data()

    private var lastMarketDataEntry: MarketDataEntry? {
        guard !lastMarketDataEntryData.isEmpty else { return nil }
        return try? JSONDecoder().decode(MarketDataEntry.self, from: lastMarketDataEntryData)
    }

    private var phoneStrategyState: VXXStrategyState {
        VXXStrategyState(entry: lastMarketDataEntry)
    }

    private var usesCompactPhoneLayout: Bool {
        #if os(macOS)
        return false
        #else
        return horizontalSizeClass == .compact
        #endif
    }

    @State private var isSettingsSheetOpen = false
    
    var body: some View {
        NavigationStack {
            ZStack {
                TradingBackdrop()

                if usesCompactPhoneLayout {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            phoneDeskContent
                        }
                        .padding(16)
                    }
                } else {
                    MacTerminalView(
                        signalMonitor: signalMonitor,
                        marketPulse: marketPulse,
                        entry: lastMarketDataEntry,
                        state: phoneStrategyState
                    )
                }
            }
            .navigationTitle(usesCompactPhoneLayout ? "Steel Desk" : "Steel Trading Desk")
            #if os(iOS)
            .navigationBarTitleDisplayMode(usesCompactPhoneLayout ? .inline : .large)
            #endif
            .toolbar {
                #if os(macOS)
                ToolbarItem(placement: .primaryAction) {
                    DeskSnapshotButton()
                }
                ToolbarItem(placement: .primaryAction) {
                    RecordingControlView()
                }
                #endif
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        isSettingsSheetOpen = true
                    } label: {
                        Image(systemName: "gearshape")
                            .foregroundColor(DesignSystem.amber)
                    }
                    .buttonStyle(.plain)
                    .help("Settings")
                }
            }
            .sheet(isPresented: $isSettingsSheetOpen) {
                SettingsView()
                // No fixed frame here -- SettingsView's own
                // .frame(minWidth:idealWidth:minHeight:idealHeight:) was
                // being silently overridden by a hard-fixed size that never
                // grew when Settings' own content did (e.g. today's font
                // bump), forcing an unnecessary scroll. Let SettingsView
                // size itself.
            }
            #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: .debugOpenSettings)) { _ in
                isSettingsSheetOpen = true
            }
            #endif
        }
    }

    @State private var selectedPhoneGate: PhoneGate?
    @State private var isChartSheetOpen = false

    private var phoneDeskContent: some View {
        Group {
            if currentDeskState.isTakeover {
                PhoneHardExitTakeover(
                    signalMonitor: signalMonitor,
                    state: phoneStrategyState,
                    openRisk: openRisk
                )
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    PhoneTickerStrip(entry: lastMarketDataEntry, phase: marketPulse.currentPhase)
                    PhoneStrategyRail(entry: lastMarketDataEntry, openTape: openTape, onSelectGate: { selectedPhoneGate = $0 })
                    PhoneCandleStrip(symbol: lastMarketDataEntry?.instrument ?? .vxx) {
                        isChartSheetOpen = true
                    }
                    PhoneCommandCard(state: phoneStrategyState, signalMonitor: signalMonitor, openRisk: openRisk)

                    if !signalMonitor.activeTrades.isEmpty {
                        activeTradesSection
                    }

                    PhoneClockFooter()
                    PhoneTapeActionCard(state: phoneStrategyState, openTape: openTape)
                }
                .sheet(item: $selectedPhoneGate) { gate in
                    PhoneGateDetailSheet(gate: gate, state: phoneStrategyState, entry: lastMarketDataEntry, openTape: openTape)
                }
                .sheet(isPresented: $isChartSheetOpen) {
                    PhoneChartSheet(symbol: lastMarketDataEntry?.instrument ?? .vxx)
                }
            }
        }
    }

    @MainActor
    private var currentDeskState: DeskState {
        DeskState.current(
            timeManager: timeManager,
            openPositions: signalMonitor.activeTrades.count,
            openPositionTimestamps: signalMonitor.activeTrades.map(\.timestamp)
        )
    }

    private var activeSignalsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            DeskSectionHeader(title: "Signals Live", systemImage: "bolt.fill", accent: DesignSystem.warningColor)

            if signalMonitor.activeSignals.isEmpty {
                InfoCard {
                    Text("No active signals.")
                        .font(DesignSystem.Typography.bodyFont)
                        .foregroundColor(DesignSystem.mutedText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ForEach(signalMonitor.activeSignals) { signal in
                    SharedSignalRowView(signal: signal)
                        .swipeActions {
                            Button("Trade") {
                                signalMonitor.startTrade(signal)
                            }
                            .tint(DesignSystem.successColor)
                        }
                }
            }
        }
    }

    private var activeTradesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            DeskSectionHeader(title: "Active Risk", systemImage: "flame.fill", accent: DesignSystem.dangerColor)

            if signalMonitor.activeTrades.isEmpty {
                InfoCard {
                    Text("No open risk.")
                        .font(DesignSystem.Typography.bodyFont)
                        .foregroundColor(DesignSystem.mutedText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ForEach(signalMonitor.activeTrades) { trade in
                    TradeRowView(trade: trade)
                }
            }
        }
    }
}

#if os(macOS)
// MARK: - Recording Control
//
// Native H.264 capture of this app's own window via ScreenCaptureKit +
// AVAssetWriter -- no external binary (this app is sandboxed, which blocks
// launching a subprocess like ffmpeg entirely). Added 2026-09-08 so Michael
// can record real alerts/trades hitting to show his old boss and friends,
// and to keep his own accountability record.
//
// Two things stay true at all times, not just right after a save:
//   1. There's always a way back to the recordings folder (a small, constant
//      icon -- same weight as the Settings gear elsewhere in this toolbar).
//   2. Stopping a recording gets a confirmation, but a temporary one: a
//      "Saved" toast that fades on its own after a few seconds instead of
//      permanently occupying toolbar space next to REC.
//
// Revision history: the first pass (2026-09-09) made the SAVED confirmation
// an icon-only glyph, which Michael couldn't find ("did it record, I don't
// know where it went"). The fix after that made it a permanent text label --
// which then never went away, crowding REC for the rest of the session every
// time after the first recording. This version keeps the permanent folder
// icon (always findable) separate from the save confirmation (transient, so
// it reads as an event, not a permanent fixture).
private struct RecordingControlView: View {
    @ObservedObject private var recorder = ScreenRecorder.shared
    @State private var showError = false
    @State private var showSavedToast = false
    @State private var toastTask: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 8) {
            if recorder.isRecording {
                Text(elapsedText)
                    .font(DesignSystem.Typography.labelFont)
                    .foregroundColor(DesignSystem.text)
                Text(sizeText)
                    .font(DesignSystem.Typography.labelFont)
                    .foregroundColor(DesignSystem.muted)
            } else if showSavedToast, let saved = recorder.lastSavedURL {
                Button {
                    recorder.revealLastRecordingInFinder()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(DesignSystem.long)
                        Text("SAVED")
                            .font(DesignSystem.Typography.labelFont)
                            .tracking(0.6)
                            .foregroundColor(DesignSystem.text)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(saved.lastPathComponent) — saved to ~/Movies/Steel Trading Desk Recordings")
                .transition(.opacity)
            }

            // Constant, low-weight affordance back to the recordings folder --
            // works even before anything's been recorded this session (falls
            // back to opening the folder itself; see revealLastRecordingInFinder).
            Button {
                recorder.revealLastRecordingInFinder()
            } label: {
                Image(systemName: "folder")
                    .foregroundColor(DesignSystem.muted)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open Steel Trading Desk Recordings in Finder")

            Button {
                recorder.toggle()
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(recorder.isRecording ? DesignSystem.short : DesignSystem.muted)
                        .frame(width: 8, height: 8)
                    Text(recorder.isRecording ? "STOP" : "REC")
                        .font(DesignSystem.Typography.labelFont)
                        .tracking(1.2)
                }
                .foregroundColor(recorder.isRecording ? DesignSystem.short : DesignSystem.amber)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(recorder.isRecording ? "Stop recording — saves to ~/Movies/Steel Trading Desk Recordings" : "Record this desk to ~/Movies/Steel Trading Desk Recordings")
        }
        .animation(.easeInOut(duration: 0.2), value: showSavedToast)
        .onChange(of: recorder.isRecording) { wasRecording, isRecording in
            guard wasRecording, !isRecording else { return }
            toastTask?.cancel()
            showSavedToast = true
            toastTask = Task {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard !Task.isCancelled else { return }
                showSavedToast = false
            }
        }
        .onChange(of: recorder.lastError) { _, newValue in
            showError = newValue != nil
        }
        .alert("Recording Error", isPresented: $showError, presenting: recorder.lastError) { _ in
            Button("OK") {}
        } message: { error in
            Text(error)
        }
    }

    private var elapsedText: String {
        let total = Int(recorder.elapsedSeconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private var sizeText: String {
        let mb = Double(recorder.fileSizeBytes) / 1_048_576
        if mb >= 1024 {
            return String(format: "%.2f GB", mb / 1024)
        }
        return String(format: "%.0f MB", mb)
    }
}

private struct DeskSnapshotButton: View {
    @State private var lastSavedURL: URL?
    @State private var showSavedToast = false
    @State private var toastTask: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 6) {
            if showSavedToast, let saved = lastSavedURL {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([saved])
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(DesignSystem.long)
                        Text("SNAP SAVED")
                            .font(DesignSystem.Typography.labelFont)
                            .tracking(0.6)
                            .foregroundColor(DesignSystem.text)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(saved.lastPathComponent) — saved to ~/Pictures/Steel Trading Desk & copied to clipboard")
                .transition(.opacity)
            }

            Button {
                if let url = TradeEvidenceCapture.captureDeskSnapshot() {
                    lastSavedURL = url
                    toastTask?.cancel()
                    showSavedToast = true
                    toastTask = Task {
                        try? await Task.sleep(nanoseconds: 4_000_000_000)
                        guard !Task.isCancelled else { return }
                        showSavedToast = false
                    }
                }
            } label: {
                Image(systemName: "camera")
                    .foregroundColor(DesignSystem.amber)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Screenshot desk to ~/Pictures/Steel Trading Desk (also copies to clipboard)")
        }
        .animation(.easeInOut(duration: 0.2), value: showSavedToast)
    }
}
#endif

private struct PhoneDeskHeader: View {
    let phase: MarketPhase

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text("STEEL DESK")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.0)
                    .foregroundColor(DesignSystem.primaryColor)
                Text("VXX / VIX / VWAP")
                    .font(DesignSystem.Typography.titleFont)
                    .foregroundColor(DesignSystem.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                Text("Find the entry. Skip the rest. Execute on broker.")
                    .font(DesignSystem.Typography.bodyFont)
                    .foregroundColor(DesignSystem.mutedText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()
                .overlay(DesignSystem.panelStroke)

            HStack(spacing: 10) {
                PhoneStatusChip(title: "Phase", value: phase.displayName, accent: phase.color)
                PhoneStatusChip(title: "Mode", value: "Manual", accent: DesignSystem.secondaryColor)
            }
        }
        .deskPanel(glow: .clear, padding: 16)
    }
}

private struct PhoneCommandCard: View {
    let state: VXXStrategyState
    @ObservedObject var signalMonitor: SignalMonitor
    let openRisk: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("NEXT MOVE")
                        .font(DesignSystem.Typography.labelFont)
                        .tracking(1.2)
                        .foregroundColor(DesignSystem.mutedText)
                    Text(state.commandTitle)
                        .font(.system(size: 31, weight: .black, design: .default))
                        .foregroundColor(state.commandColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                    Text(state.commandDetail)
                        .font(DesignSystem.Typography.bodyFont)
                        .foregroundColor(DesignSystem.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Image(systemName: state.commandIcon)
                    .font(.system(size: 25, weight: .black))
                    .foregroundColor(state.commandColor)
                    .frame(width: 42, height: 42)
                    .background(state.commandColor.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 2))
            }

            if state.ready {
                HStack(spacing: 10) {
                    NavigationLink {
                        PromptCoachView()
                    } label: {
                        Label("Prompt", systemImage: "doc.on.clipboard")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    if let openRisk {
                        Button(action: openRisk) {
                            Label("Risk", systemImage: "shield.lefthalf.filled")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        NavigationLink {
                            ActiveTradesView(signalMonitor: signalMonitor)
                        } label: {
                            Label("Risk", systemImage: "shield.lefthalf.filled")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        .deskPanel(glow: .clear, padding: 16)
    }
}

private struct PhoneTapeActionCard: View {
    let state: VXXStrategyState
    let openTape: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("TAPE")
                .font(DesignSystem.Typography.labelFont)
                .tracking(1.2)
                .foregroundColor(DesignSystem.mutedText)

            if let openTape {
                Button(action: openTape) {
                    Label(state.primaryActionTitle, systemImage: "slider.horizontal.3")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            } else {
                NavigationLink {
                    ManualDataEntryView()
                } label: {
                    Label(state.primaryActionTitle, systemImage: "slider.horizontal.3")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .deskPanel(glow: .clear, padding: 14)
    }
}

private struct PhoneTapeSnapshot: View {
    let entry: MarketDataEntry?
    let state: VXXStrategyState
    let openTape: (() -> Void)?

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DeskSectionHeader(title: "Current Tape", systemImage: "rectangle.and.text.magnifyingglass", accent: DesignSystem.secondaryColor)

            if let entry {
                LazyVGrid(columns: columns, spacing: 8) {
                    TapeMetric(title: entry.instrument.displayName, value: String(format: "$%.2f", entry.price), accent: DesignSystem.primaryColor)
                    TapeMetric(title: "Volume", value: "\(Int(entry.volumePercent))%", accent: state.volumePass ? DesignSystem.bullishColor : DesignSystem.dangerColor)
                    TapeMetric(title: "Ratio", value: entry.instrument == .vxx ? String(format: "%.2f", entry.ratio) : "N/A", accent: state.ratioStatus.color)
                    TapeMetric(title: "Window", value: entry.timeWindow.shortName, accent: state.windowPass ? DesignSystem.bullishColor : DesignSystem.dangerColor)
                    TapeMetric(title: "VWAP", value: entry.vwapPosition.shortName, accent: state.levelStatus.color)
                    TapeMetric(title: "Pattern", value: entry.patternConfirmed ? "YES" : "NO", accent: state.patternStatus.color)
                }

                HStack {
                    Text("Posted \(entry.timestamp.formatted(date: .omitted, time: .shortened))")
                        .font(DesignSystem.Typography.captionFont)
                        .foregroundColor(DesignSystem.mutedText)
                    Spacer()
                    tapeControl(title: "Update")
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("No tape posted yet.")
                        .font(DesignSystem.Typography.headlineFont)
                        .foregroundColor(DesignSystem.primaryText)
                    Text("Start with VXX, VIX, volume, VWAP, level, pattern, and window.")
                        .font(DesignSystem.Typography.bodyFont)
                        .foregroundColor(DesignSystem.mutedText)
                        .fixedSize(horizontal: false, vertical: true)
                    tapeControl(title: "Open Tape", fill: true)
                        .buttonStyle(.bordered)
                }
            }
        }
        .deskPanel(glow: .clear, padding: 14)
    }

    @ViewBuilder
    private func tapeControl(title: String, fill: Bool = false) -> some View {
        if let openTape {
            Button(action: openTape) {
                Label(title, systemImage: "slider.horizontal.3")
                    .font(fill ? DesignSystem.Typography.headlineFont : DesignSystem.Typography.labelFont)
                    .frame(maxWidth: fill ? .infinity : nil)
            }
        } else {
            NavigationLink {
                ManualDataEntryView()
            } label: {
                Label(title, systemImage: "slider.horizontal.3")
                    .font(fill ? DesignSystem.Typography.headlineFont : DesignSystem.Typography.labelFont)
                    .frame(maxWidth: fill ? .infinity : nil)
            }
        }
    }
}

private struct TapeMetric: View {
    let title: String
    let value: String
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title.uppercased())
                .font(DesignSystem.Typography.labelFont)
                .tracking(0.8)
                .foregroundColor(DesignSystem.mutedText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(value)
                .font(DesignSystem.Typography.headlineFont)
                .foregroundColor(DesignSystem.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .padding(10)
        .background(accent.opacity(0.08))
        .overlay(
            RoundedRectangle(cornerRadius: 2)
                .stroke(accent.opacity(0.28), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 2))
    }
}

private struct PhoneStrategyRail: View {
    let entry: MarketDataEntry?
    let openTape: (() -> Void)?

    var onSelectGate: ((PhoneGate) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("ORDER OF ATTACK")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.6)
                    .foregroundColor(DesignSystem.amber)
                Spacer()
            }

            VStack(spacing: 8) {
                gateButton(.volume) {
                    StrategyGateRow(
                        index: 1,
                        title: "Volume",
                        detail: state.volumeDetail,
                        status: state.volumeStatus,
                        systemImage: "chart.bar.xaxis",
                        accent: DesignSystem.amber,
                        isBlocker: blockerIndex == 1
                    )
                }

                gateButton(.window) {
                    StrategyGateRow(
                        index: 2,
                        title: "Window",
                        detail: state.windowDetail,
                        status: state.windowStatus,
                        systemImage: "clock",
                        accent: DesignSystem.amber,
                        isBlocker: blockerIndex == 2
                    )
                }

                gateButton(.ratio) {
                    StrategyGateRow(
                        index: 3,
                        title: "Ratio",
                        detail: state.ratioDetail,
                        status: state.ratioStatus,
                        systemImage: "divide.circle",
                        accent: DesignSystem.amber,
                        isBlocker: blockerIndex == 3
                    )
                }

                gateButton(.level) {
                    StrategyGateRow(
                        index: 4,
                        title: "VWAP / key level",
                        detail: state.levelDetail,
                        status: state.levelStatus,
                        systemImage: "scope",
                        accent: DesignSystem.steel,
                        isBlocker: blockerIndex == 4
                    )
                }

                gateButton(.pattern) {
                    StrategyGateRow(
                        index: 5,
                        title: "Pattern now",
                        detail: state.patternDetail,
                        status: state.patternStatus,
                        systemImage: "candlestickchart",
                        accent: DesignSystem.long,
                        isBlocker: blockerIndex == 5
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func gateButton<Content: View>(_ gate: PhoneGate, @ViewBuilder content: () -> Content) -> some View {
        if let onSelectGate {
            Button { onSelectGate(gate) } label: { content() }
                .buttonStyle(.plain)
        } else {
            content()
        }
    }

    private var blockerIndex: Int? { state.firstFailingGateIndex }

    private var state: VXXStrategyState {
        VXXStrategyState(entry: entry)
    }
}

private struct StrategyGateRow: View {
    let index: Int
    let title: String
    let detail: String
    let status: GateStatus
    let systemImage: String
    let accent: Color
    var isBlocker: Bool = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Rectangle()
                .fill(isBlocker ? DesignSystem.amber : status.color)
                .frame(width: isBlocker ? 4 : 3)

            Text(String(format: "%02d", index))
                .font(DesignSystem.Typography.labelFont)
                .tracking(1.2)
                .foregroundColor(DesignSystem.muted)
                .frame(width: 26, alignment: .leading)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(title.uppercased())
                        .font(DesignSystem.Typography.headlineFont)
                        .foregroundColor(status == .pass ? DesignSystem.long : (status == .fail ? DesignSystem.short : DesignSystem.text2))
                    if isBlocker {
                        Text("BLOCKER")
                            .font(DesignSystem.Typography.labelFont)
                            .tracking(1.4)
                            .foregroundColor(.black)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(DesignSystem.amber)
                    }
                }
                Text(detail)
                    .font(DesignSystem.Typography.bodyFont)
                    .foregroundColor(DesignSystem.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Image(systemName: status.icon)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(status.color)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .frame(minHeight: 64)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(rowBackground)
        .overlay(
            Rectangle()
                .stroke(isBlocker ? DesignSystem.amber.opacity(0.5) : DesignSystem.hairline, lineWidth: 1)
        )
    }

    private var rowBackground: Color {
        if isBlocker { return DesignSystem.amber.opacity(0.06) }
        if status == .locked { return DesignSystem.bg1 }
        return DesignSystem.panel
    }
}

private struct StrategyDecisionRow: View {
    let state: VXXStrategyState
    @ObservedObject var signalMonitor: SignalMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: state.ready ? "checkmark.seal.fill" : "hand.raised.fill")
                    .foregroundColor(state.ready ? DesignSystem.bullishColor : DesignSystem.warningColor)
                Text(state.ready ? "CLEARED: EXECUTE ON BROKER" : "NOT CLEARED")
                    .font(DesignSystem.Typography.headlineFont)
                    .foregroundColor(DesignSystem.primaryText)
            }

            Text(state.decisionDetail)
                .font(DesignSystem.Typography.bodyFont)
                .foregroundColor(DesignSystem.mutedText)
                .fixedSize(horizontal: false, vertical: true)

            if state.ready {
                HStack(spacing: 10) {
                    NavigationLink {
                        PromptCoachView()
                    } label: {
                        Label("Prompt", systemImage: "doc.on.clipboard")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    NavigationLink {
                        ActiveTradesView(signalMonitor: signalMonitor)
                    } label: {
                        Label("Risk", systemImage: "shield.lefthalf.filled")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else {
                NavigationLink {
                    ManualDataEntryView()
                } label: {
                    Label("Fix Tape", systemImage: "slider.horizontal.3")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
        .deskPanel(glow: .clear, padding: 16)
    }
}

private enum GateStatus: Equatable {
    case pass
    case fail
    case locked

    var icon: String {
        switch self {
        case .pass: return "checkmark.circle.fill"
        case .fail: return "xmark.circle.fill"
        case .locked: return "lock.fill"
        }
    }

    var color: Color {
        switch self {
        case .pass: return DesignSystem.bullishColor
        case .fail: return DesignSystem.dangerColor
        case .locked: return DesignSystem.mutedText
        }
    }
}

private struct VXXStrategyState {
    let entry: MarketDataEntry?
    /// Live divergence read. Read once at struct construction; views that
    /// observe `LiveTapeService.shared` will re-render with a fresh value.
    let liveSnapshot: LiveTapeService.LiveSnapshot?

    @MainActor
    init(entry: MarketDataEntry?) {
        self.entry = entry
        self.liveSnapshot = LiveTapeService.shared.lastSnapshot
    }

    init(entry: MarketDataEntry?, liveSnapshot: LiveTapeService.LiveSnapshot?) {
        self.entry = entry
        self.liveSnapshot = liveSnapshot
    }

    var volumePass: Bool {
        guard let entry else { return false }
        return entry.volumePercent >= entry.timeWindow.requiredVolumePercent
    }

    var windowPass: Bool {
        guard let entry else { return false }
        return entry.timeWindow.isVXXEntryWindow
    }

    var baseConditionsPass: Bool {
        volumePass && windowPass
    }

    /// True when VIX is meaningfully outpacing VXX.
    /// That's the wrong direction for this setup, so it needs plain warning
    /// copy before any sizing decision.
    /// Only evaluated when live data is available; manual mode has no
    /// pct-change input and can't enforce this constraint.
    var vixLeadingVxx: Bool {
        guard let snap = liveSnapshot else { return false }
        return snap.isDiverging && snap.divergencePoints < 0
    }

    var ratioPass: Bool {
        guard let entry else { return false }
        if entry.instrument == .spy {
            return entry.vixLevel <= 0 || entry.vixLevel < StrategySpec.vixCrisisLevel
        }
        // Strict doc rule: ratio ≥ 1.45. Convergence is now surfaced as a
        // soft warning in `ratioDetail` rather than blocking the gate —
        // [[feedback-catch-drift-always]] said don't bolt on heuristics the
        // doc doesn't enforce, and the strategy prompts list ratio>=1.45 as
        // the only ratio rule. Drift fix 2026-05-14.
        return entry.instrument == .vxx && entry.ratio >= StrategySpec.minimumRatioForEntry
    }

    var levelPass: Bool {
        guard let entry else { return false }
        return entry.keyLevelConfirmed
    }

    var patternPass: Bool {
        guard let entry else { return false }
        return entry.patternConfirmed
    }

    var ready: Bool {
        baseConditionsPass && ratioPass && levelPass && patternPass
    }

    /// True when Gates 1-4 (Volume + Window + Ratio + Key Level) are live and
    /// only Gate 5 (Rejection Pattern) is still forming. Pre-stages the option
    /// chain on NEXT MOVE so the trader already has the contract ready before
    /// the rejection candle closes.
    var stalkingPattern: Bool {
        baseConditionsPass && ratioPass && levelPass && !patternPass
    }

    var shouldStageChain: Bool {
        ready || stalkingPattern
    }

    /// 1...5 if there is a blocker (first failing condition), nil if all pass or no entry.
    var firstFailingGateIndex: Int? {
        guard entry != nil else { return 1 }
        if !volumePass { return 1 }
        if !windowPass { return 2 }
        if !ratioPass { return 3 }
        if !levelPass { return 4 }
        if !patternPass { return 5 }
        return nil
    }

    var volumeStatus: GateStatus {
        guard entry != nil else { return .fail }
        return volumePass ? .pass : .fail
    }

    var windowStatus: GateStatus {
        guard entry != nil else { return .fail }
        return windowPass ? .pass : .fail
    }

    // Real check/X always, matching the detail text below each row (which
    // already shows the real number regardless of whether an earlier gate
    // passed). `.locked` now means only "no tape entered at all" -- it no
    // longer means "we didn't bother evaluating this one."
    var ratioStatus: GateStatus {
        guard entry != nil else { return .locked }
        return ratioPass ? .pass : .fail
    }

    var levelStatus: GateStatus {
        guard entry != nil else { return .locked }
        return levelPass ? .pass : .fail
    }

    var patternStatus: GateStatus {
        guard entry != nil else { return .locked }
        return patternPass ? .pass : .fail
    }

    var volumeDetail: String {
        guard let entry else { return "No tape" }
        let req = Int(entry.timeWindow.requiredVolumePercent)
        return volumePass
            ? "\(Int(entry.volumePercent))% · ≥\(req)%"
            : "\(Int(entry.volumePercent))% · need ≥\(req)%"
    }

    var windowDetail: String {
        guard let entry else { return "No tape" }
        if !windowPass {
            return "\(entry.timeWindow.shortName) · closed"
        }
        let rel = entry.timeWindow.reliability.map { " · \($0)" } ?? ""
        if entry.timeWindow.isAnchorWindow {
            return "\(entry.timeWindow.shortName) · 100% size\(rel)"
        }
        let pct = Int(entry.timeWindow.positionSizeMultiplier * 100)
        return "\(entry.timeWindow.shortName) · \(pct)% cap\(rel)"
    }

    var ratioDetail: String {
        guard let entry else { return "—" }
        if entry.instrument == .spy {
            if entry.vixLevel <= 0 { return "VIX —" }
            if entry.vixLevel >= StrategySpec.vixCrisisLevel {
                return String(format: "VIX %.2f · CRISIS ≥%.0f", entry.vixLevel, StrategySpec.vixCrisisLevel)
            }
            if entry.vixLevel >= StrategySpec.vixPauseLevel {
                return String(format: "VIX %.2f · ELEVATED", entry.vixLevel)
            }
            return String(format: "VIX %.2f · NORMAL", entry.vixLevel)
        }
        let passes = entry.ratio >= StrategySpec.minimumRatioForEntry
        let divSuffix: String = {
            guard let snap = liveSnapshot, snap.isDiverging else { return "" }
            let lead = snap.divergencePoints > 0 ? "VXX" : "VIX"
            return " · \(lead) \(String(format: "%+.1f", snap.divergencePoints))pp"
        }()
        if !passes {
            return "\(String(format: "%.2f", entry.ratio)) · need ≥\(String(format: "%.2f", StrategySpec.minimumRatioForEntry))\(divSuffix)"
        }
        return "\(String(format: "%.2f", entry.ratio)) · \(entry.ratioTier)\(divSuffix)"
    }

    var levelDetail: String {
        guard let entry else { return "—" }
        let vwapReadout = entry.vwapValue > 0
            ? "$\(String(format: "%.2f", entry.vwapValue)) \(entry.vwapPosition.shortName)"
            : entry.vwapPosition.shortName
        return entry.keyLevelConfirmed
            ? "\(vwapReadout) · confirmed"
            : "\(vwapReadout) · no level"
    }

    var patternDetail: String {
        guard let entry else { return "—" }
        if entry.patternConfirmed {
            let summary = entry.instrument == .spy
                ? liveSnapshot?.spyPatternSummary
                : liveSnapshot?.detectedPatternSummary
            let label = summary ?? "Confirmed"
            return entry.arrowSignal == .none
                ? label
                : "\(label) · \(entry.arrowSignal.displayName)"
        }
        return "Waiting"
    }

    var decisionDetail: String {
        guard let entry else { return "Enter tape or enable Live." }
        if ready {
            let tierText = entry.instrument == .spy ? "SPY SETUP" : entry.ratioTier
            if entry.timeWindow.isAnchorWindow {
                return "\(tierText) · 100% size · 16:15 close"
            }
            let pct = Int(entry.timeWindow.positionSizeMultiplier * 100)
            return "\(tierText) · \(pct)% cap (\(entry.timeWindow.shortName)) · 16:15 close"
        }
        if stalkingPattern {
            return "4/5 live · awaiting pattern candle"
        }
        return "Stand by."
    }

    var commandTitle: String {
        guard let entry else { return "ENTER TAPE" }
        if ready { return "CLEARED" }
        if !volumePass { return "NO TRADE" }
        if !windowPass { return "NO TRADE" }
        if !ratioPass { return "NO TRADE" }
        if !levelPass { return "WAIT LEVEL" }
        if !patternPass { return "STALKING 4/5" }
        return "WAIT"
    }

    var commandDetail: String {
        guard entry != nil else {
            return "No tape loaded."
        }
        if ready || stalkingPattern {
            return decisionDetail
        }
        if !volumePass {
            return "Gate 1 · Vol \(volumeDetail)"
        }
        if !windowPass {
            return "Gate 2 · \(windowDetail)"
        }
        if !ratioPass {
            return "Gate 3 · Ratio \(ratioDetail)"
        }
        if !levelPass {
            return "Gate 4 · \(levelDetail)"
        }
        if !patternPass {
            return "Gate 5 · Pattern waiting"
        }
        return decisionDetail
    }

    var commandColor: Color {
        if ready { return DesignSystem.bullishColor }
        guard entry != nil else { return DesignSystem.primaryColor }
        if !volumePass || !windowPass || !ratioPass { return DesignSystem.dangerColor }
        return DesignSystem.warningColor
    }

    var commandIcon: String {
        if ready { return "checkmark.seal.fill" }
        guard entry != nil else { return "slider.horizontal.3" }
        if !volumePass || !windowPass || !ratioPass { return "xmark.octagon.fill" }
        return "clock.badge.exclamationmark"
    }

    var primaryActionTitle: String {
        entry == nil ? "Enter Tape" : "Fix Tape"
    }
}

private struct PhoneDeskReadout: View {
    let signalCount: Int
    let tradeCount: Int
    let phase: MarketPhase

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DeskSectionHeader(title: "Now", systemImage: "gauge.with.dots.needle.33percent", accent: phase.color)
            HStack(spacing: 10) {
                PhoneStatusChip(title: "Signals", value: "\(signalCount)", accent: DesignSystem.warningColor)
                PhoneStatusChip(title: "Risk", value: "\(tradeCount)", accent: DesignSystem.dangerColor)
            }
        }
    }
}

private struct PhoneStatusChip: View {
    let title: String
    let value: String
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title.uppercased())
                .font(DesignSystem.Typography.labelFont)
                .tracking(0.8)
                .foregroundColor(DesignSystem.mutedText)
            Text(value)
                .font(DesignSystem.Typography.headlineFont)
                .foregroundColor(DesignSystem.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(accent.opacity(0.08))
        .overlay(
            RoundedRectangle(cornerRadius: 2)
                .stroke(accent.opacity(0.28), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 2))
    }
}

struct TestSessionBanner: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if horizontalSizeClass == .compact {
                compactHeader
            } else {
                expandedHeader
            }

            Text("Manual SPY/VXX discipline desk: enter context, check the playbook, manage risk, get out clean.")
                .font(DesignSystem.Typography.bodyFont)
                .foregroundColor(DesignSystem.mutedText)
                .fixedSize(horizontal: false, vertical: true)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    sessionPill("Manual Only")
                    sessionPill("SPY / VXX")
                    sessionPill("Risk First")
                }

                VStack(alignment: .leading, spacing: 8) {
                    sessionPill("Manual Only")
                    sessionPill("SPY / VXX")
                    sessionPill("Risk First")
                }
            }
        }
        .deskPanel(glow: DesignSystem.primaryColor.opacity(0.12), padding: 20)
    }

    private var compactHeader: some View {
        HStack(alignment: .center, spacing: 14) {
            SteelDeskMark(size: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text("STEEL DESK")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.2)
                    .foregroundColor(DesignSystem.primaryColor)
                Text(AppConfig.Testing.nextTradingTestDate)
                    .font(DesignSystem.Typography.titleFont)
                    .foregroundColor(DesignSystem.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }
            Spacer(minLength: 0)
        }
    }

    private var expandedHeader: some View {
        HStack(alignment: .top) {
            HStack(alignment: .center, spacing: 16) {
                SteelDeskMark(size: 58)

                VStack(alignment: .leading, spacing: 4) {
                    Text("STEEL TRADING DESK")
                        .font(DesignSystem.Typography.labelFont)
                        .tracking(1.5)
                        .foregroundColor(DesignSystem.primaryColor)
                    Text(AppConfig.Testing.nextTradingTestDate)
                        .font(DesignSystem.Typography.heroFont)
                        .foregroundColor(DesignSystem.primaryText)
                        .lineLimit(1)
                }
            }

            Spacer()

            HStack(spacing: 8) {
                sessionTag("LOCAL FIRST", color: DesignSystem.primaryColor)
                sessionTag("NO AUTOTRADE", color: DesignSystem.secondaryColor)
            }
        }
    }

    private func sessionTag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(DesignSystem.Typography.labelFont)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.12))
            .overlay(
                Capsule().stroke(color.opacity(0.3), lineWidth: 1)
            )
            .clipShape(Capsule())
            .foregroundColor(color)
    }

    private func sessionPill(_ text: String) -> some View {
        Text(text.uppercased())
            .font(DesignSystem.Typography.labelFont)
            .tracking(1.0)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 2))
            .foregroundColor(DesignSystem.primaryText)
    }
}

private struct DashboardPulseStrip: View {
    let signalCount: Int
    let tradeCount: Int
    let phase: MarketPhase

    var body: some View {
        HStack(spacing: 12) {
            PulseTile(title: "Setups", value: "\(signalCount)", accent: DesignSystem.warningColor)
            PulseTile(title: "Risk", value: "\(tradeCount)", accent: DesignSystem.dangerColor)
            PulseTile(title: "Now", value: phase.displayName, accent: phase.color)
        }
    }
}

private struct PulseTile: View {
    let title: String
    let value: String
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                DeskPulseDot(accent: accent, size: 6)
                Text(title.uppercased())
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.2)
                    .foregroundColor(DesignSystem.mutedText)
            }
            Text(value)
                .font(DesignSystem.Typography.titleFont)
                .fontWeight(.black)
                .foregroundColor(DesignSystem.primaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .deskPanel(glow: accent.opacity(0.15), padding: 16)
    }
}

struct CloseManagementCard: View {
    let title: String
    let warningTime: String
    let hardExitTime: String
    let note: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "clock.badge.exclamationmark")
                    .foregroundColor(DesignSystem.warningColor)
                Text(title)
                    .font(DesignSystem.Typography.headlineFont)
                    .foregroundColor(DesignSystem.primaryText)
                Spacer()
            }

            HStack(spacing: 16) {
                timingColumn(label: "First Warning", value: warningTime)
                timingColumn(label: "Session Close", value: hardExitTime)
            }

            Text(note)
                .font(DesignSystem.Typography.captionFont)
                .foregroundColor(DesignSystem.mutedText)
        }
        .deskPanel(glow: DesignSystem.warningColor.opacity(0.12))
    }

    private func timingColumn(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased())
                .font(DesignSystem.Typography.labelFont)
                .tracking(0.8)
                .foregroundColor(DesignSystem.mutedText)
            Text(value)
                .font(DesignSystem.Typography.headlineFont)
                .foregroundColor(DesignSystem.primaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MarketStatusView: View {
    let phase: MarketPhase
    
    var body: some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("MARKET PHASE")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.5)
                    .foregroundColor(DesignSystem.mutedText)
                Text(phase.displayName)
                    .font(DesignSystem.Typography.titleFont)
                    .fontWeight(.black)
                    .foregroundColor(DesignSystem.primaryText)
                Text("Good tape pays. Dead tape wastes attention.")
                    .font(DesignSystem.Typography.bodyFont)
                    .foregroundColor(DesignSystem.mutedText)
                    .italic()
            }

            Spacer()

            DeskPulseDot(accent: phase.color, size: 16)
        }
        .deskPanel(glow: phase.color.opacity(0.18), padding: 20)
    }
}

struct TradeRowView: View {
    let trade: Trade
    
    var body: some View {
        InfoCard(glow: pnlColor.opacity(0.18)) {
            HStack(alignment: .center, spacing: 16) {
                DeskSignalGlyph(symbol: trade.symbol, accent: pnlColor, secondaryAccent: directionColor)

                VStack(alignment: .leading, spacing: 6) {
                    Text(trade.symbol)
                        .font(DesignSystem.Typography.titleFont)
                        .fontWeight(.black)
                        .foregroundColor(DesignSystem.primaryText)
                    StrategyBadge(strategy: trade.strategy)
                    Text(trade.direction.optionLabel)
                        .font(DesignSystem.Typography.captionFont)
                        .foregroundColor(DesignSystem.mutedText)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 8) {
                    HStack(spacing: 6) {
                        DeskPulseDot(accent: pnlColor, size: 6)
                        Text("LIVE P/L")
                            .font(DesignSystem.Typography.labelFont)
                            .tracking(1.2)
                            .foregroundColor(DesignSystem.mutedText)
                    }
                    Text(String(format: "$%.2f", trade.unrealizedPnL))
                        .font(DesignSystem.Typography.monospacedFont)
                        .foregroundColor(pnlColor)
                    
                    VStack(alignment: .trailing, spacing: 4) {
                        DeskMeterBar(value: progressToTarget, accent: pnlColor)
                            .frame(width: 100)
                        Text("\(progressToTarget * 100, specifier: "%.0f")% TO TARGET")
                            .font(DesignSystem.Typography.labelFont)
                            .foregroundColor(DesignSystem.mutedText)
                    }
                }
            }
        }
    }

    private var pnlColor: Color {
        trade.unrealizedPnL >= 0 ? DesignSystem.bullishColor : DesignSystem.bearishColor
    }

    private var directionColor: Color {
        trade.direction == .bullish ? DesignSystem.bullishColor : DesignSystem.bearishColor
    }

    private var progressToTarget: Double {
        let denominator = abs(trade.target - trade.entry)
        guard denominator > 0 else { return 0 }
        let moved = trade.direction == .bullish ? (trade.currentPrice - trade.entry) : (trade.entry - trade.currentPrice)
        return min(max(moved / denominator, 0), 1)
    }
}

// MARK: - Mac Single-Window Terminal (Phase 3)
//
// Three-column boiler-room layout: ticker strip / left rail / chart / right rail / status.
// The chart center renders only Schwab-authenticated live tape candles.

private enum MacTerminalSheet: Identifiable {
    case tape
    case prompt
    case journal
    case chain

    var id: String {
        switch self {
        case .tape: return "tape"
        case .prompt: return "prompt"
        case .journal: return "journal"
        case .chain: return "chain"
        }
    }
}

private struct MacTerminalView: View {
    @ObservedObject var signalMonitor: SignalMonitor
    @ObservedObject var marketPulse: MarketPulse
    @ObservedObject private var liveTape = LiveTapeService.shared
    let entry: MarketDataEntry?
    let state: VXXStrategyState

    @State private var selectedInstrument: TradingInstrument = .vxx
    @State private var activeSheet: MacTerminalSheet?

    private var activeEntry: MarketDataEntry? {
        if selectedInstrument == .spy {
            if let snap = liveTape.lastSnapshot,
               let liveSpy = LiveTapeService.spyEntry(from: snap, newsRisk: entry?.newsRisk ?? .none) {
                return liveSpy
            }
            if entry?.instrument == .spy { return entry }
            return nil
        }
        return entry
    }

    private var activeState: VXXStrategyState {
        if selectedInstrument == .vxx { return state }
        return VXXStrategyState(entry: activeEntry, liveSnapshot: liveTape.lastSnapshot)
    }

    #if os(macOS)
    private var tapeSheetSize: CGSize {
        let visibleFrame = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1100, height: 840)
        return CGSize(
            width: min(980, max(760, visibleFrame.width - 160)),
            height: min(780, max(640, visibleFrame.height - 120))
        )
    }
    #endif

    var body: some View {
        GeometryReader { geometry in
            terminalBody(for: geometry.size.width)
        }
        .background(DesignSystem.bg)
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .tape:
                ZStack {
                    DesignSystem.bg.ignoresSafeArea()
                    ManualDataEntryView()
                }
                    #if os(macOS)
                    .frame(width: tapeSheetSize.width, height: tapeSheetSize.height)
                    #endif
            case .prompt:
                ZStack {
                    DesignSystem.bg.ignoresSafeArea()
                    PromptCoachView()
                }
                    #if os(macOS)
                    .frame(minWidth: 820, idealWidth: 920, minHeight: 620, idealHeight: 680)
                    #endif
            case .journal:
                ZStack {
                    DesignSystem.bg.ignoresSafeArea()
                    TradeJournalView()
                }
                    #if os(macOS)
                    .frame(minWidth: 560, minHeight: 640)
                    #endif
            case .chain:
                ZStack {
                    DesignSystem.bg.ignoresSafeArea()
                    VXXChainSheetView(initialSymbol: selectedInstrument.symbol, entry: activeEntry)
                }
                    #if os(macOS)
                    .frame(minWidth: 820, idealWidth: 920, minHeight: 600, idealHeight: 680)
                    #endif
            }
        }
    }

    @ViewBuilder
    private func terminalBody(for width: CGFloat) -> some View {
        let metrics = MacDeskMetrics(width: width)

        VStack(spacing: 0) {
            TickerStripView(
                entry: activeEntry,
                marketPulse: marketPulse,
                selectedInstrument: $selectedInstrument
            )

            if metrics.isStacked {
                stackedTerminalBody
            } else {
                HStack(spacing: 0) {
                    if metrics.showsLeftRail {
                        LeftRailView(state: activeState, marketPulse: marketPulse)
                            .frame(width: metrics.leftRailWidth)
                            .frame(maxHeight: .infinity, alignment: .top)

                        Rectangle()
                            .fill(DesignSystem.hairline)
                            .frame(width: 1)
                    }

                    VStack(spacing: 0) {
                        if !metrics.showsLeftRail {
                            CompactGateStripView(state: activeState)
                        }

                        ChartCenterView(symbol: selectedInstrument)
                    }
                    .frame(minWidth: metrics.minimumChartWidth, maxWidth: .infinity, maxHeight: .infinity)

                    Rectangle()
                        .fill(DesignSystem.hairline)
                        .frame(width: 1)

                    RightRailView(
                        state: activeState,
                        entry: activeEntry,
                        signalMonitor: signalMonitor,
                        onEditTape: { activeSheet = .tape },
                        onSecondRead: { activeSheet = .prompt },
                        onOpenJournal: { activeSheet = .journal },
                        onOpenChain: { activeSheet = .chain }
                    )
                    .frame(width: metrics.rightRailWidth)
                    .frame(maxHeight: .infinity, alignment: .top)
                }
                .frame(maxHeight: .infinity)
            }

            StatusFooterView(marketPulse: marketPulse, entry: activeEntry)
        }
    }

    private var stackedTerminalBody: some View {
        VStack(spacing: 0) {
            CompactGateStripView(state: activeState)

            ChartCenterView(symbol: selectedInstrument)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Rectangle()
                .fill(DesignSystem.hairline)
                .frame(height: 1)

            RightRailView(
                state: activeState,
                entry: activeEntry,
                signalMonitor: signalMonitor,
                onEditTape: { activeSheet = .tape },
                onSecondRead: { activeSheet = .prompt },
                onOpenJournal: { activeSheet = .journal },
                onOpenChain: { activeSheet = .chain }
            )
            .frame(maxWidth: .infinity)
            .frame(height: 250)
        }
        .frame(maxHeight: .infinity)
    }
}

private struct MacDeskMetrics {
    let width: CGFloat

    var isStacked: Bool {
        width < 900
    }

    var showsLeftRail: Bool {
        width >= 1120
    }

    var leftRailWidth: CGFloat {
        if width >= 1700 { return 320 }
        if width >= 1440 { return 300 }
        return 260
    }

    var rightRailWidth: CGFloat {
        if width >= 1700 { return 430 }
        if width >= 1440 { return 390 }
        if width >= 1120 { return 340 }
        return min(320, max(290, width * 0.34))
    }

    var minimumChartWidth: CGFloat {
        showsLeftRail ? 540 : 560
    }
}

// MARK: - Ticker Strip

private struct TickerStripView: View {
    let entry: MarketDataEntry?
    @ObservedObject var marketPulse: MarketPulse
    @Binding var selectedInstrument: TradingInstrument
    @ObservedObject private var liveTape = LiveTapeService.shared
    @State private var schwabCredentialRevision = 0
    @State private var now = Date()
    private let clockTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 0) {
            connectivityCell
            divider
            instrumentSwitcher
            divider
            tickerCell(selectedInstrument.symbol, value: priceText, accent: DesignSystem.text)
            divider
            tickerCell("BID/ASK", value: bidAskText, accent: DesignSystem.text)
            divider
            tickerCell("VIX", value: vixText, accent: DesignSystem.text)
            divider
            if selectedInstrument == .vxx {
                tickerCell("VXX/VIX", value: ratioText, accent: ratioAccent)
            } else {
                tickerCell("SPY Δ", value: spyChangeText, accent: spyChangeAccent)
            }
            divider
            tickerCell("VWAP", value: vwapText, accent: DesignSystem.vwap)
            divider
            tickerCell("VOL", value: volText, accent: volAccent)
            divider
            tickerCell("PHASE", value: marketPulse.currentPhase.displayName.uppercased(), accent: DesignSystem.amber)
            Spacer(minLength: 0)
        }
        .frame(height: 40)
        .background(isDisconnected ? DesignSystem.short.opacity(0.16) : DesignSystem.bg1)
        .overlay(
            Rectangle()
                .fill(DesignSystem.hairline)
                .frame(height: 1),
            alignment: .bottom
        )
        .onReceive(NotificationCenter.default.publisher(for: .schwabCredentialsChanged)) { _ in
            schwabCredentialRevision += 1
        }
        .onReceive(clockTimer) { now = $0 }
    }

    // The one thing this whole app exists to catch (a dropped live feed) was
    // previously only visible in a 24px bottom footer or inside Settings.
    // This is the first thing rendered on the desk, so it's the first cell,
    // not an afterthought.
    private var connectivityCell: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(connectivityAccent)
                .frame(width: 7, height: 7)
            Text(connectivityText)
                .font(DesignSystem.Typography.settingsValueFont)
                .foregroundColor(connectivityAccent)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 12)
        .help(connectivityDetail)
    }

    private var isDisconnected: Bool {
        _ = schwabCredentialRevision
        return liveTape.isEnabled && liveTape.lastError != nil
    }

    private var connectivityText: String {
        _ = schwabCredentialRevision
        if liveTape.isLive {
            if let last = liveTape.lastTickAt {
                return "LIVE · \(max(0, Int(now.timeIntervalSince(last))))s"
            }
            return "LIVE"
        }
        if isDisconnected { return "DISCONNECTED" }
        if AppConfig.Schwab.oauthTokensStored { return "WAITING" }
        if AppConfig.Schwab.developerCredentialsStored { return "OAUTH REQ" }
        return "FEED OFF"
    }

    private var connectivityAccent: Color {
        if liveTape.isLive { return DesignSystem.long }
        if isDisconnected { return DesignSystem.short }
        if AppConfig.Schwab.oauthTokensStored || AppConfig.Schwab.developerCredentialsStored { return DesignSystem.amber }
        return DesignSystem.muted
    }

    private var connectivityDetail: String {
        if let error = liveTape.lastError, isDisconnected {
            return "Schwab feed error: \(error)"
        }
        if liveTape.isLive { return "Live Schwab feed connected." }
        return "Live feed is not connected. Open Settings → SCHWAB to sign in."
    }

    private var divider: some View {
        Rectangle()
            .fill(DesignSystem.hairline)
            .frame(width: 1, height: 22)
    }

    // Values bumped to settingsValueFont (14pt) -- this strip is the first
    // thing on the desk and now carries real diagnostic weight (bid/ask,
    // connectivity), so it needs to read at a glance, not just look tidy.
    // Scoped to this strip only, per the app's own rule against bumping the
    // dashboard's base type size globally.
    private func tickerCell(_ label: String, value: String, accent: Color) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(DesignSystem.Typography.labelFont)
                .tracking(1.4)
                .foregroundColor(DesignSystem.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(value)
                .font(DesignSystem.Typography.settingsValueFont)
                .foregroundColor(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 12)
    }

    private var priceText: String {
        guard let entry, entry.price > 0 else { return "—" }
        return String(format: "%.2f", entry.price)
    }

    // Bid/ask ticks on essentially every real quote, unlike the volume
    // aggregate -- the fastest way to eyeball whether the feed is genuinely
    // live right now versus re-showing a stale print.
    private var instrumentSwitcher: some View {
        HStack(spacing: 2) {
            ForEach([TradingInstrument.vxx, TradingInstrument.spy], id: \.self) { inst in
                let active = selectedInstrument == inst
                Button {
                    selectedInstrument = inst
                } label: {
                    Text(inst.symbol)
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .tracking(0.8)
                        .foregroundColor(active ? .black : DesignSystem.muted)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(active ? DesignSystem.amber : Color.clear)
                        .overlay(
                            Rectangle().stroke(active ? Color.clear : DesignSystem.hairline, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
    }

    private var bidAskText: String {
        guard let snap = liveTape.lastSnapshot else { return "—" }
        let bid = selectedInstrument == .spy ? snap.spyBid : snap.vxxBid
        let ask = selectedInstrument == .spy ? snap.spyAsk : snap.vxxAsk
        guard bid > 0, ask > 0 else { return "—" }
        return String(format: "%.2f/%.2f", bid, ask)
    }

    private var spyChangeText: String {
        guard let snap = liveTape.lastSnapshot, snap.spyPrice > 0 else { return "—" }
        return String(format: "%+.2f%%", snap.spyPctChange)
    }

    private var spyChangeAccent: Color {
        guard let snap = liveTape.lastSnapshot, snap.spyPrice > 0 else { return DesignSystem.muted }
        return snap.spyPctChange >= 0 ? DesignSystem.long : DesignSystem.short
    }

    private var vixText: String {
        guard let entry, entry.vixLevel > 0 else { return "—" }
        return String(format: "%.2f", entry.vixLevel)
    }

    private var ratioText: String {
        guard let entry, entry.instrument == .vxx, entry.ratio > 0 else { return "—" }
        return String(format: "%.3f", entry.ratio)
    }

    private var ratioAccent: Color {
        guard let entry, entry.instrument == .vxx, entry.ratio > 0 else { return DesignSystem.muted }
        if entry.ratio >= 1.55 { return DesignSystem.long }
        if entry.ratio >= 1.45 { return DesignSystem.amber }
        return DesignSystem.short
    }

    private var vwapText: String {
        guard let entry, entry.vwapValue > 0 else { return "—" }
        return "\(String(format: "%.2f", entry.vwapValue)) \(entry.vwapPosition.shortName)"
    }

    private var volText: String {
        guard let entry else { return "—" }
        return "\(Int(entry.volumePercent))%"
    }

    private var volAccent: Color {
        guard let entry else { return DesignSystem.muted }
        if entry.volumePercent >= 300 { return DesignSystem.long }
        if entry.volumePercent >= 200 { return DesignSystem.amber }
        return DesignSystem.short
    }
}

// MARK: - Left Rail

private struct CompactGateStripView: View {
    let state: VXXStrategyState

    var body: some View {
        HStack(spacing: 0) {
            gateCell("01", "VOL", state.volumeStatus)
            divider
            gateCell("02", "WIN", state.windowStatus)
            divider
            gateCell("03", "VXX/VIX", state.ratioStatus)
            divider
            gateCell("04", "LEVEL", state.levelStatus)
            divider
            gateCell("05", "PATTERN", state.patternStatus)
        }
        .frame(height: 44)
        .background(DesignSystem.bg1)
        .overlay(
            Rectangle().fill(DesignSystem.hairline).frame(height: 1),
            alignment: .bottom
        )
    }

    private var divider: some View {
        Rectangle().fill(DesignSystem.hairline).frame(width: 1, height: 22)
    }

    private func gateCell(_ index: String, _ label: String, _ status: GateStatus) -> some View {
        HStack(spacing: 7) {
            Text(index)
                .font(DesignSystem.Typography.labelFont)
                .foregroundColor(DesignSystem.muted)

            Image(systemName: status.icon)
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(status.color)

            Text(label)
                .font(DesignSystem.Typography.labelFont)
                .tracking(1.1)
                .foregroundColor(status.color)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
    }
}

private struct LeftRailView: View {
    let state: VXXStrategyState
    @ObservedObject var marketPulse: MarketPulse
    @ObservedObject private var riskManager = DailyRiskManager.shared
    @State private var now = Date()

    private let clockTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private static let etTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        f.timeZone = TimeZone(identifier: "America/New_York")
        return f
    }()

    private struct RailWindowItem: Identifiable {
        let id: String
        let time: String
        let name: String
        let startMinutes: Int
        let endMinutes: Int
    }

    private enum RailWindowStatus {
        case live
        case next
        case idle

        var label: String {
            switch self {
            case .live: return "LIVE"
            case .next: return "NEXT"
            case .idle: return ""
            }
        }

        var accent: Color {
            switch self {
            case .live: return DesignSystem.long
            case .next: return DesignSystem.amber
            case .idle: return DesignSystem.muted
            }
        }
    }

    private static let railWindows: [RailWindowItem] = [
        RailWindowItem(id: "open", time: compactRange(start: 9 * 60 + 35, end: 10 * 60 + 5), name: "Open Drive", startMinutes: 9 * 60 + 35, endMinutes: 10 * 60 + 5),
        RailWindowItem(id: "morning", time: compactRange(StrategySpec.morningWindow), name: "Morning Fade", startMinutes: StrategySpec.morningWindow.startMinutes, endMinutes: StrategySpec.morningWindow.endMinutes),
        RailWindowItem(id: "lunch", time: compactRange(start: 12 * 60 + 20, end: 12 * 60 + 40), name: "Lunch Window", startMinutes: 12 * 60 + 20, endMinutes: 12 * 60 + 40),
        RailWindowItem(id: "powerHour", time: compactRange(StrategySpec.powerHourWindow), name: "Power Hour", startMinutes: StrategySpec.powerHourWindow.startMinutes, endMinutes: StrategySpec.powerHourWindow.endMinutes),
        RailWindowItem(id: "institutional", time: compactRange(StrategySpec.institutionalWindow), name: "Institutional", startMinutes: StrategySpec.institutionalWindow.startMinutes, endMinutes: StrategySpec.institutionalWindow.endMinutes)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            railHeader("STEEL DESK")
                .padding(.top, 12)
                .padding(.horizontal, 12)

            Text(state.entry?.instrument == .spy ? "SPY / VIX / VWAP" : "VXX / VIX / VWAP")
                .font(DesignSystem.Typography.bodyFont)
                .foregroundColor(DesignSystem.text2)
                .padding(.horizontal, 12)
                .padding(.bottom, 14)

            railSection("ORDER OF ATTACK", trailing: orderOfAttackUpdatedText)
            VStack(spacing: 1) {
                gateRow(1, "VOLUME", state.volumeDetail, status: state.volumeStatus, isBlocker: state.firstFailingGateIndex == 1)
                gateRow(2, "WINDOW", state.windowDetail, status: state.windowStatus, isBlocker: state.firstFailingGateIndex == 2)
                gateRow(3, state.entry?.instrument == .spy ? "VIX REGIME" : "VXX/VIX", state.ratioDetail, status: state.ratioStatus, isBlocker: state.firstFailingGateIndex == 3)
                gateRow(4, "VWAP / LEVEL", state.levelDetail, status: state.levelStatus, isBlocker: state.firstFailingGateIndex == 4)
                gateRow(5, "PATTERN", state.patternDetail, status: state.patternStatus, isBlocker: state.firstFailingGateIndex == 5)
            }
            .padding(.bottom, 14)

            railSection("ET · SESSION")
            sessionClockBlock
                .padding(.horizontal, 12)
                .padding(.bottom, 14)

            railSection("TODAY · WINDOWS")
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Self.railWindows) { window in
                    windowRow(window, status: status(for: window))
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .padding(.bottom, 16)

            railSection("RISK BUDGET")
            riskBudgetSection
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .padding(.bottom, 16)

            railSection("ORDERS")
            Text("MANUAL ONLY")
                .font(DesignSystem.Typography.captionFont)
                .foregroundColor(DesignSystem.text2)
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .padding(.bottom, 16)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DesignSystem.bg1)
        .onReceive(clockTimer) { now = $0 }
    }

    // DailyRiskManager is persisted and updated by TradeJournal on every
    // close -- wired into this rail widget 2026-09-09.
    @ViewBuilder
    private var riskBudgetSection: some View {
        if riskManager.isTradingLocked {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Circle().fill(DesignSystem.short).frame(width: 6, height: 6)
                    Text("LOCKED")
                        .font(DesignSystem.Typography.labelFont)
                        .tracking(1.2)
                        .foregroundColor(DesignSystem.short)
                }
                Text(riskManager.lockReason ?? "Daily risk limit reached.")
                    .font(.system(size: 10, weight: .regular, design: .default))
                    .foregroundColor(DesignSystem.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                riskMeterRow(
                    label: "TRADES",
                    valueText: "\(riskManager.tradesExecutedToday) / \(riskManager.maxTradesPerDay)",
                    fraction: Double(riskManager.tradesExecutedToday) / Double(max(riskManager.maxTradesPerDay, 1)),
                    accent: DesignSystem.amber
                )
                riskMeterRow(
                    label: "DAILY P&L",
                    valueText: riskManager.dailyPnL < 0
                        ? "-$\(String(format: "%.0f", abs(riskManager.dailyPnL))) / -$\(Int(riskManager.maxDailyDrawdown))"
                        : "+$\(String(format: "%.0f", riskManager.dailyPnL))",
                    fraction: riskManager.dailyPnL < 0 ? abs(riskManager.dailyPnL) / riskManager.maxDailyDrawdown : 0,
                    accent: riskManager.dailyPnL < 0 ? DesignSystem.short : DesignSystem.long
                )
            }
        }
    }

    private func riskMeterRow(label: String, valueText: String, fraction: Double, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label)
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.2)
                    .foregroundColor(DesignSystem.muted)
                Spacer()
                Text(valueText)
                    .font(DesignSystem.Typography.captionFont)
                    .foregroundColor(DesignSystem.text)
            }
            DeskMeterBar(value: fraction, accent: accent)
        }
    }

    private func railHeader(_ text: String) -> some View {
        Text(text)
            .font(DesignSystem.Typography.labelFont)
            .tracking(1.6)
            .foregroundColor(DesignSystem.amber)
    }

    // Ticks every second off the same `now` clock the session block already
    // uses -- a live "how stale is this" readout right where you're reading
    // the gates, not something you have to go dig for.
    private var orderOfAttackUpdatedText: String {
        guard let timestamp = state.entry?.timestamp else { return "no data" }
        let age = Int(now.timeIntervalSince(timestamp))
        if age < 0 { return "just now" }
        if age < 60 { return "\(age)s ago" }
        return "\(age / 60)m \(age % 60)s ago"
    }

    private func railSection(_ text: String, trailing: String? = nil) -> some View {
        HStack {
            Text(text)
                .font(DesignSystem.Typography.labelFont)
                .tracking(1.4)
                .foregroundColor(DesignSystem.muted)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(DesignSystem.Typography.labelFont)
                    .foregroundColor(DesignSystem.faint)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(DesignSystem.bg)
        .overlay(
            Rectangle().fill(DesignSystem.hairline).frame(height: 1),
            alignment: .top
        )
        .overlay(
            Rectangle().fill(DesignSystem.hairline).frame(height: 1),
            alignment: .bottom
        )
    }

    private func gateRow(_ index: Int, _ title: String, _ detail: String, status: GateStatus, isBlocker: Bool = false) -> some View {
        let barColor: Color = isBlocker ? DesignSystem.amber : status.color
        let titleColor: Color = status == .pass ? DesignSystem.long : (isBlocker ? DesignSystem.amber : (status == .fail ? DesignSystem.short : DesignSystem.text2))
        let detailColor: Color = status == .pass ? DesignSystem.text : (isBlocker ? DesignSystem.text : DesignSystem.text2)

        return HStack(alignment: .center, spacing: 8) {
            Rectangle()
                .fill(barColor)
                .frame(width: isBlocker ? 4 : 3)

            Text(String(format: "%02d", index))
                .font(DesignSystem.Typography.labelFont)
                .foregroundColor(isBlocker ? DesignSystem.amber : DesignSystem.muted)
                .frame(width: 22, alignment: .leading)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.1)
                    .foregroundColor(titleColor)
                Text(detail)
                    .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                    .foregroundColor(detailColor)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 4)

            gateStatusBadge(status: status, isBlocker: isBlocker)
        }
        .padding(.trailing, 10)
        .padding(.vertical, 8)
        .background(blockerHighlight(status, isBlocker: isBlocker))
        .overlay(
            Rectangle().fill(DesignSystem.hairline).frame(height: 1),
            alignment: .bottom
        )
    }

    @ViewBuilder
    private func gateStatusBadge(status: GateStatus, isBlocker: Bool) -> some View {
        switch status {
        case .pass:
            Text("PASS")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .tracking(0.8)
                .foregroundColor(.black)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(DesignSystem.long)
        case .fail:
            Text(isBlocker ? "BLOCK" : "NO")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .tracking(0.8)
                .foregroundColor(isBlocker ? .black : DesignSystem.short)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(isBlocker ? DesignSystem.amber : DesignSystem.short.opacity(0.16))
                .overlay(
                    Rectangle().stroke(isBlocker ? Color.clear : DesignSystem.short.opacity(0.5), lineWidth: 1)
                )
        case .locked:
            Text("—")
                .font(DesignSystem.Typography.labelFont)
                .foregroundColor(DesignSystem.faint)
        }
    }

    private func blockerHighlight(_ status: GateStatus, isBlocker: Bool) -> Color {
        if isBlocker { return DesignSystem.amber.opacity(0.08) }
        if status == .pass { return DesignSystem.long.opacity(0.04) }
        if status == .fail { return DesignSystem.short.opacity(0.05) }
        return Color.clear
    }

    private var sessionClockBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("ET")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.2)
                    .foregroundColor(DesignSystem.muted)
                Spacer()
                Text(Self.etTimeFormatter.string(from: now))
                    .font(DesignSystem.Typography.monospacedFont)
                    .foregroundColor(DesignSystem.amber)
            }

            HStack {
                Text("4:15 CLOSE")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.2)
                    .foregroundColor(DesignSystem.muted)
                Spacer()
                Text(sessionCloseCountdown)
                    .font(DesignSystem.Typography.captionFont)
                    .foregroundColor(sessionCloseColor)
            }

            if AppConfig.ExtendedHours.isWatchEnabled {
                HStack {
                    Text("24x5 REGIME")
                        .font(DesignSystem.Typography.labelFont)
                        .tracking(1.2)
                        .foregroundColor(DesignSystem.muted)
                    Spacer()
                    Text(StrategySpec.sessionRegime(at: now).shortLabel)
                        .font(DesignSystem.Typography.captionFont)
                        .foregroundColor(DesignSystem.vwap)
                }
            }
        }
        .padding(.top, 7)
    }

    private var sessionCloseCountdown: String {
        let cal = StrategySpec.easternCalendar
        var components = cal.dateComponents(in: StrategySpec.easternTimeZone, from: now)
        components.hour = 16
        components.minute = 15
        components.second = 0
        guard let target = cal.date(from: components) else { return "—" }
        let interval = target.timeIntervalSince(now)
        if interval <= 0 { return "CLOSED" }
        let h = Int(interval) / 3600
        let m = (Int(interval) % 3600) / 60
        let s = Int(interval) % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }

    private var sessionCloseColor: Color {
        let cal = StrategySpec.easternCalendar
        var components = cal.dateComponents(in: StrategySpec.easternTimeZone, from: now)
        components.hour = 16
        components.minute = 15
        components.second = 0
        guard let target = cal.date(from: components) else { return DesignSystem.muted }
        let interval = target.timeIntervalSince(now)
        if interval <= 0 { return DesignSystem.short }
        if interval < 600 { return DesignSystem.short }
        if interval < 1800 { return DesignSystem.amber }
        return DesignSystem.text
    }

    private static func compactRange(_ window: StrategySpec.TradingWindow) -> String {
        compactRange(start: window.startMinutes, end: window.endMinutes)
    }

    private static func compactRange(start: Int, end: Int) -> String {
        String(
            format: "%02d:%02d-%02d:%02d",
            start / 60,
            start % 60,
            end / 60,
            end % 60
        )
    }

    private var etMinutes: Int {
        let eastern = TimeZone(identifier: "America/New_York")!
        let comps = Calendar.current.dateComponents(in: eastern, from: now)
        return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
    }

    private var nextWindowID: String? {
        Self.railWindows
            .filter { $0.endMinutes > etMinutes }
            .min { $0.startMinutes < $1.startMinutes }?
            .id
    }

    private func status(for window: RailWindowItem) -> RailWindowStatus {
        if etMinutes >= window.startMinutes && etMinutes < window.endMinutes {
            return .live
        }
        if window.id == nextWindowID {
            return .next
        }
        return .idle
    }

    private func windowRow(_ window: RailWindowItem, status: RailWindowStatus) -> some View {
        HStack(spacing: 10) {
            Text(window.time)
                .font(DesignSystem.Typography.captionFont)
                .foregroundColor(status == .idle ? DesignSystem.text2 : status.accent)
                .frame(width: 92, alignment: .leading)
            Text(window.name)
                .font(DesignSystem.Typography.captionFont)
                .foregroundColor(status == .idle ? DesignSystem.muted : status.accent)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
            Spacer(minLength: 0)
            if status != .idle {
                Text(status.label)
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(0.8)
                    .foregroundColor(status.accent)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(minWidth: 46, alignment: .trailing)
            }
        }
    }
}

// MARK: - Schwab Live Chart Center

private struct ChartCenterView: View {
    let symbol: TradingInstrument

    @State private var selectedTimeframe: String = "5m"
    @State private var showVWAP = true
    @State private var showSMA20 = true
    @State private var showSMA50 = true
    @State private var showPatterns = true
    @State private var showVolume = true
    @State private var showRatio = true
    @State private var hoveredCandle: Candle?

    // 1D deliberately excluded: LiveTapeService only carries today's 1-minute
    // bars (LiveSnapshot.vxxCandles), never multi-day daily candles, so a
    // real "1D" view has no data source yet. Shown disabled rather than
    // silently bucketing one day's tape into a single fake bar.
    private static let timeframeBuckets: [String: TimeInterval] = [
        "1m": 60, "5m": 300, "15m": 900, "1H": 3600
    ]

    var body: some View {
        VStack(spacing: 0) {
            chartToolbar
            if let series = currentSeries, !series.candles.isEmpty {
                MacChartReadoutStrip(series: series, hovered: hoveredCandle)
            }
            ZStack {
                DesignSystem.bg
                placeholder
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if showVolume, let series = currentSeries, !series.candles.isEmpty {
                PhoneVolumePanel(series: series, selectedTimestamp: hoveredCandle?.timestamp)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .frame(height: 108)
                    .background(DesignSystem.bg1)
                    .overlay(Rectangle().fill(DesignSystem.hairline).frame(height: 1), alignment: .top)
            }
            if symbol == .vxx, showRatio, let series = currentSeries, !series.candles.isEmpty {
                RatioDivergencePanel(
                    series: series,
                    snapshot: liveTape.lastSnapshot,
                    selectedTimestamp: hoveredCandle?.timestamp
                )
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .frame(height: 104)
                    .background(DesignSystem.bg1)
                    .overlay(Rectangle().fill(DesignSystem.hairline).frame(height: 1), alignment: .top)
            }
            chartFooter
        }
        .background(DesignSystem.bg)
        .onChange(of: selectedTimeframe) { _, _ in
            hoveredCandle = nil
        }
    }

    private var chartToolbar: some View {
        GeometryReader { geometry in
            let isCompact = geometry.size.width < 560
            let timeframes = isCompact ? ["1m", "5m", "15m", "1H"] : ["1m", "5m", "15m", "1H", "1D"]

            HStack(spacing: isCompact ? 6 : 10) {
                ForEach(timeframes, id: \.self) { tf in
                    timeframeButton(tf, isCompact: isCompact)
                }

                Rectangle().fill(DesignSystem.hairline).frame(width: 1, height: 14)

                overlayToggle("VWAP", isOn: $showVWAP)
                overlayToggle(isCompact ? "20" : "SMA20", isOn: $showSMA20)
                overlayToggle(isCompact ? "50" : "SMA50", isOn: $showSMA50)
                overlayToggle("PAT", isOn: $showPatterns)
                overlayToggle("VOL", isOn: $showVolume)
                overlayToggle("RATIO", isOn: $showRatio)

                Spacer(minLength: 6)

                Text(symbol.displayName)
                    .font(DesignSystem.Typography.captionFont)
                    .foregroundColor(DesignSystem.amber)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .padding(.horizontal, isCompact ? 10 : 16)
            .frame(width: geometry.size.width, height: 30, alignment: .leading)
        }
        .frame(height: 30)
        .clipped()
        .background(DesignSystem.bg1)
        .overlay(
            Rectangle().fill(DesignSystem.hairline).frame(height: 1),
            alignment: .bottom
        )
    }

    private func timeframeButton(_ tf: String, isCompact: Bool) -> some View {
        let isEnabled = Self.timeframeBuckets[tf] != nil
        let isSelected = tf == selectedTimeframe
        return Button {
            selectedTimeframe = tf
        } label: {
            Text(tf)
                .font(DesignSystem.Typography.captionFont)
                .tracking(1.0)
                .foregroundColor(
                    !isEnabled ? DesignSystem.faint.opacity(0.4)
                    : isSelected ? DesignSystem.amber : DesignSystem.muted
                )
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .allowsTightening(true)
                .padding(.horizontal, isCompact ? 6 : 8)
                .padding(.vertical, 5)
                .background(isSelected ? DesignSystem.amber.opacity(0.10) : Color.clear)
                // Color.clear does not hit-test by default in SwiftUI -- without
                // this, unselected buttons silently fail to register taps.
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .help(isEnabled ? "" : "Needs multi-day daily candles -- not wired up yet")
    }

    private func overlayToggle(_ label: String, isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            Text(label)
                .font(DesignSystem.Typography.captionFont)
                .tracking(1.0)
                .foregroundColor(isOn.wrappedValue ? DesignSystem.text2 : DesignSystem.faint.opacity(0.5))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .allowsTightening(true)
                .padding(.horizontal, 4)
                .padding(.vertical, 5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ObservedObject private var liveTape = LiveTapeService.shared

    @ViewBuilder
    private var placeholder: some View {
        if let series = currentSeries, !series.candles.isEmpty {
            PhoneCandleChart(
                series: series,
                showAxisLabels: true,
                windowStripeOpacity: 0.10,
                showPatternMarkers: showPatterns,
                enableSelection: true,
                showVWAP: showVWAP,
                showSMA20: showSMA20,
                showSMA50: showSMA50,
                selectedCandle: $hoveredCandle
            )
            .padding(12)
        } else {
            SchwabChartLockedState()
        }
    }

    private var currentSeries: PhoneChartSeries? {
        let snap = liveTape.lastSnapshot
        let bars = (symbol == .spy ? snap?.spyCandles : snap?.vxxCandles) ?? []
        guard AppConfig.Schwab.hasOAuthTokens, !bars.isEmpty else { return nil }
        let bucket = Self.timeframeBuckets[selectedTimeframe] ?? 300
        let vxxPrev = snap.flatMap { s -> Double? in
            let denom = 1.0 + s.vxxPctChange / 100.0
            return denom > 0 ? s.vxxPrice / denom : nil
        }
        let vixPrev = snap.flatMap { s -> Double? in
            let denom = 1.0 + s.vixPctChange / 100.0
            return denom > 0 ? s.vixPrice / denom : nil
        }
        return PhoneChartSeries.build(
            from: bars,
            vixRaw: symbol == .vxx ? (snap?.vixCandles ?? []) : [],
            fallbackVix: symbol == .vxx ? (snap?.vixPrice ?? 0) : 0,
            vxxPrevClose: vxxPrev,
            vixPrevClose: vixPrev,
            bucketSeconds: bucket
        )
    }

    private var chartFooter: some View {
        HStack {
            Text(chartSourceText)
                .font(DesignSystem.Typography.labelFont)
                .tracking(1.4)
                .foregroundColor(chartSourceAccent)
            Spacer()
            if let tick = liveTape.lastTickAt {
                Text("LAST · \(Self.tickFormatter.string(from: tick))")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.2)
                    .foregroundColor(DesignSystem.faint)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 22)
        .background(DesignSystem.bg1)
        .overlay(
            Rectangle().fill(DesignSystem.hairline).frame(height: 1),
            alignment: .top
        )
    }

    private var chartSourceText: String {
        if liveTape.isLive { return "SRC · SCHWAB LIVE" }
        if AppConfig.Schwab.hasOAuthTokens { return "SRC · SCHWAB · WAITING FOR TICK" }
        if AppConfig.Schwab.hasDeveloperCredentials { return "SRC · SCHWAB · OAUTH REQUIRED" }
        return "SRC · SCHWAB · KEYS REQUIRED"
    }

    private var chartSourceAccent: Color {
        liveTape.isLive ? DesignSystem.long : DesignSystem.amber
    }

    private static let tickFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        f.timeZone = TimeZone(identifier: "America/New_York")
        return f
    }()
}


private struct SchwabChartLockedState: View {
    @ObservedObject private var liveTape = LiveTapeService.shared
    @AppStorage(AppConfig.Schwab.lastOAuthErrorKey) private var lastOAuthError = ""

    var body: some View {
        VStack(spacing: 10) {
            Text("SCHWAB LIVE REQUIRED")
                .font(DesignSystem.Typography.titleFont)
                .foregroundColor(DesignSystem.amber)
                .lineLimit(1)
                .minimumScaleFactor(0.72)

            Text(statusText)
                .font(DesignSystem.Typography.captionFont)
                .foregroundColor(DesignSystem.mutedText)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                statusPip
                Text(sourceText)
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.2)
                    .foregroundColor(statusAccent)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var statusText: String {
        if let error = liveTape.lastError, !error.isEmpty {
            return error
        }
        if !lastOAuthError.isEmpty {
            return lastOAuthError
        }
        if AppConfig.Schwab.hasOAuthTokens {
            return "Waiting for first candle tick"
        }
        if AppConfig.Schwab.hasDeveloperCredentials {
            return "Connect OAuth in Settings"
        }
        return "Add Schwab keys in Settings"
    }

    private var sourceText: String {
        if liveTape.isLive { return "SCHWAB LIVE" }
        if AppConfig.Schwab.hasOAuthTokens { return "TOKEN STORED" }
        if AppConfig.Schwab.hasDeveloperCredentials { return "OAUTH REQUIRED" }
        return "KEYS REQUIRED"
    }

    private var statusAccent: Color {
        liveTape.isLive ? DesignSystem.long : DesignSystem.amber
    }

    private var statusPip: some View {
        Circle()
            .fill(statusAccent)
            .frame(width: 7, height: 7)
    }
}


// MARK: - Right Rail

private struct RightRailView: View {
    let state: VXXStrategyState
    let entry: MarketDataEntry?
    @ObservedObject var signalMonitor: SignalMonitor
    let onEditTape: () -> Void
    let onSecondRead: () -> Void
    let onOpenJournal: () -> Void
    let onOpenChain: () -> Void

    @ObservedObject private var liveTape = LiveTapeService.shared
    @State private var suggestion: ContractSuggestion?
    @State private var suggestionError: String?
    @State private var suggestionSessionNote: String?
    @State private var isFetchingSuggestion = false
    @State private var copiedOrderFeedback = false
    @State private var loggedTradeFeedback = false
    @State private var now = Date()
    private let clockTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            nextMoveSection
            railDivider
            rawReadSection
            railDivider
            secondReadSection
            railDivider
            tradeJournalSection
            railDivider
            vxxChainSection
            Spacer(minLength: 0)
        }
        .background(DesignSystem.bg1)
        .onReceive(clockTimer) { now = $0 }
    }

    // Same clock, same source (`entry.timestamp`) as Order of Attack's
    // stamp -- if these two ever show different ages, that's proof
    // something is out of sync, not just a coincidence of two separate
    // timers drifting.
    private var updatedText: String {
        guard let timestamp = entry?.timestamp else { return "no data" }
        let age = Int(now.timeIntervalSince(timestamp))
        if age < 0 { return "just now" }
        if age < 60 { return "\(age)s ago" }
        return "\(age / 60)m \(age % 60)s ago"
    }

    private var railDivider: some View {
        Rectangle().fill(DesignSystem.hairline).frame(height: 1)
    }

    // MARK: NEXT MOVE
    private var nextMoveSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("NEXT MOVE")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.6)
                    .foregroundColor(DesignSystem.amber)
                Spacer()
                Text(updatedText)
                    .font(DesignSystem.Typography.labelFont)
                    .foregroundColor(DesignSystem.faint)
            }

            Text(state.commandTitle)
                .font(.system(size: 36, weight: .heavy, design: .default))
                .foregroundColor(state.commandColor)
                .lineLimit(1)
                .minimumScaleFactor(0.6)

            Text(state.commandDetail)
                .font(DesignSystem.Typography.bodyFont)
                .foregroundColor(DesignSystem.text)
                .fixedSize(horizontal: false, vertical: true)

            if state.shouldStageChain {
                contractSuggestionView
            }

            if !signalMonitor.activeTrades.isEmpty {
                openPositionStrip
            }
        }
        .padding(16)
        .onChange(of: state.shouldStageChain) { _, shouldStage in
            if shouldStage {
                fetchSuggestion()
            } else {
                suggestion = nil
                suggestionError = nil
                suggestionSessionNote = nil
                copiedOrderFeedback = false
                loggedTradeFeedback = false
            }
        }
        .task(id: state.shouldStageChain) {
            if state.shouldStageChain, suggestion == nil, suggestionError == nil {
                fetchSuggestion()
            }
        }
    }

    private var openPositionStrip: some View {
        HStack(spacing: 8) {
            DeskPulseDot(accent: DesignSystem.amber, size: 6)
            Text("\(signalMonitor.activeTrades.count) OPEN")
                .font(DesignSystem.Typography.labelFont)
                .tracking(1.2)
                .foregroundColor(DesignSystem.amber)
            Spacer()
            Text(formattedNetPnL)
                .font(DesignSystem.Typography.captionFont)
                .foregroundColor(netPnL >= 0 ? DesignSystem.long : DesignSystem.short)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(DesignSystem.amber.opacity(0.08))
        .overlay(
            Rectangle().stroke(DesignSystem.amber.opacity(0.4), lineWidth: 1)
        )
    }

    // MARK: Contract suggestion
    //
    // This is a fade-only setup (always puts -- betting VXX reverts off the
    // spike), so side is fixed. Budget comes straight from StrategySpec's
    // own audited tier table, not a guessed number. Fetched once per
    // "ready" episode, not on every 30s poll tick -- chain fetches are
    // heavier than quote fetches and the suggestion doesn't need to be
    // that fresh.

    @ViewBuilder
    private var contractSuggestionView: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isFetchingSuggestion {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Checking the chain...")
                        .font(DesignSystem.Typography.captionFont)
                        .foregroundColor(DesignSystem.muted)
                }
            } else if let suggestion {
                if state.stalkingPattern {
                    Text("STAGED · AWAITING GATE 5")
                        .font(DesignSystem.Typography.labelFont)
                        .tracking(0.8)
                        .foregroundColor(DesignSystem.amber)
                        .padding(.bottom, 2)
                }
                contractRow("CONTRACT", "$\(String(format: "%.0f", suggestion.contract.strike)) PUT (\(suggestion.tosOptionSymbol))")
                contractRow("EXPIRATION", "\(Self.expirationFormatter.string(from: suggestion.contract.expiration)) (\(suggestion.daysToExpiration)d)")
                contractRow("DELTA", String(format: "%.2f", suggestion.contract.delta))
                contractRow("ASK", "$\(String(format: "%.2f", suggestion.contract.ask)) × \(suggestion.contractCount)")
                contractRow("COST", "$\(String(format: "%.0f", suggestion.estimatedCost))", accent: DesignSystem.amber)
                if suggestion.isDocFallback {
                    Text("FALLBACK · 1-10d · Δ 0.40-0.65")
                        .font(DesignSystem.Typography.labelFont)
                        .tracking(0.6)
                        .foregroundColor(DesignSystem.amber)
                        .padding(.top, 2)
                }
                if let suggestionSessionNote {
                    Text(suggestionSessionNote)
                        .font(DesignSystem.Typography.labelFont)
                        .tracking(0.6)
                        .foregroundColor(DesignSystem.vwap)
                        .padding(.top, 2)
                }
                if let windowSizeCapNote {
                    Text(windowSizeCapNote)
                        .font(DesignSystem.Typography.labelFont)
                        .tracking(0.6)
                        .foregroundColor(DesignSystem.amber)
                        .padding(.top, 2)
                }

                HStack(spacing: 8) {
                    Button {
                        copyOrderToClipboard(suggestion.tosOrderTicket)
                    } label: {
                        Text(copiedOrderFeedback ? "COPIED TOS ORDER" : "COPY TOS ORDER")
                            .font(DesignSystem.Typography.labelFont)
                            .tracking(0.8)
                            .foregroundColor(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(copiedOrderFeedback ? DesignSystem.long : DesignSystem.amber)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(suggestion.tosOrderTicket)

                    if state.ready {
                        Button {
                            logDeskEntry()
                        } label: {
                            Text(loggedTradeFeedback ? "LOGGED" : "LOG ENTRY")
                                .font(DesignSystem.Typography.labelFont)
                                .tracking(0.8)
                                .foregroundColor(DesignSystem.text)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(DesignSystem.bg)
                                .overlay(Rectangle().stroke(DesignSystem.hairline, lineWidth: 1))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Record trade in Trade Journal + capture desk screenshot")
                    }
                }
                .padding(.top, 4)
            } else if let suggestionError {
                Text(suggestionError)
                    .font(DesignSystem.Typography.captionFont)
                    .foregroundColor(DesignSystem.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(DesignSystem.bg1)
        .overlay(Rectangle().stroke(DesignSystem.hairline, lineWidth: 1))
    }

    private func contractRow(_ label: String, _ value: String, accent: Color = DesignSystem.text2) -> some View {
        HStack {
            Text(label)
                .font(DesignSystem.Typography.labelFont)
                .tracking(1.0)
                .foregroundColor(DesignSystem.mutedText)
            Spacer()
            Text(value)
                .font(DesignSystem.Typography.captionFont)
                .foregroundColor(accent)
        }
    }

    private static let expirationFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M/d"
        f.timeZone = TimeZone(identifier: "America/New_York")
        return f
    }()

    private func fetchSuggestion() {
        guard let entry = state.entry else { return }
        let sym = entry.instrument.symbol
        isFetchingSuggestion = true
        suggestion = nil
        suggestionError = nil
        suggestionSessionNote = nil

        let availability = OptionSelector.chainAvailability(symbol: sym)
        if case .closedFrozenChain(let reason) = availability {
            suggestionError = reason
            isFetchingSuggestion = false
            return
        }
        if case .liveExtendedGTH(let note) = availability {
            suggestionSessionNote = note
        }

        Task {
            do {
                let chain = try await SchwabService.shared.fetchOptionsChain(sym)
                let tier = entry.instrument == .vxx
                    ? StrategySpec.tier(forRatio: entry.ratio)
                    : StrategySpec.tier(forRatio: StrategySpec.minimumRatioForEntry)
                let windowMultiplier = entry.timeWindow.positionSizeMultiplier
                let budget = Double(tier.maxPositionDollars) * windowMultiplier
                let side: OptionType = (entry.instrument == .spy && liveTape.lastSnapshot?.spyPatternBias == .bullish) ? .call : .put
                guard budget > 0 else {
                    suggestionError = "No position size configured for the \(tier.label) tier."
                    isFetchingSuggestion = false
                    return
                }
                if let result = OptionSelector.suggestWithFallback(
                    side: side,
                    chain: chain,
                    budget: budget,
                    isExtendedGTH: availability.isExtendedGTH
                ) {
                    suggestion = result
                } else if windowMultiplier < 1.0 {
                    let pct = Int(windowMultiplier * 100)
                    suggestionError = "No contract fits \(pct)% cap ($\(String(format: "%.0f", budget)))."
                } else {
                    suggestionError = "No contract in delta/DTE band."
                }
            } catch {
                suggestionError = error.localizedDescription
            }
            isFetchingSuggestion = false
        }
    }

    private func copyOrderToClipboard(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #elseif os(iOS)
        UIPasteboard.general.string = text
        #endif
        copiedOrderFeedback = true
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            copiedOrderFeedback = false
        }
    }

    private func logDeskEntry() {
        guard let entry = state.entry else { return }
        let strategy: Strategy = {
            switch entry.timeWindow {
            case .morning: return .vxxMorningWindow
            case .powerHour: return .vxxPowerHour
            case .institutional: return .vxxInstitutionalFlow
            default: return .vxxFadeSetup
            }
        }()
        let sig = Signal(
            symbol: entry.instrument.symbol,
            strategy: strategy,
            direction: .bearish,
            entry: entry.price,
            stop: entry.price * 1.01,
            target: entry.price * 0.98,
            timestamp: Date(),
            confidence: 0.9,
            setupQuality: entry.ratio >= 1.60 ? .perfect : .good,
            positionSizePercent: entry.timeWindow.positionSizeMultiplier,
            kind: .entry,
            vix: entry.vixLevel,
            vxxVixRatio: entry.ratio
        )
        signalMonitor.startTrade(sig)
        loggedTradeFeedback = true
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            loggedTradeFeedback = false
        }
    }

    /// Non-nil only outside the three anchor windows -- the NEXT MOVE card
    /// shows this next to COST so a reduced size reads as a deliberate cap,
    /// not a stingier version of the same math. Added 2026-09-09.
    private var windowSizeCapNote: String? {
        guard let entry = state.entry, !entry.timeWindow.isAnchorWindow else { return nil }
        let pct = Int(entry.timeWindow.positionSizeMultiplier * 100)
        return "\(pct)% CAP · \(entry.timeWindow.shortName)"
    }

    private var netPnL: Double {
        signalMonitor.activeTrades.reduce(0) { $0 + $1.unrealizedPnL }
    }

    private var formattedNetPnL: String {
        String(format: "$%+.2f", netPnL)
    }

    // MARK: RAW READ
    private var rawReadSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("RAW READ")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.6)
                    .foregroundColor(DesignSystem.amber)
                Spacer()
                Button(action: onEditTape) {
                    Text(entry == nil ? "ENTER" : "EDIT")
                        .font(DesignSystem.Typography.labelFont)
                        .tracking(1.4)
                        .foregroundColor(.black)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(DesignSystem.amber)
                }
                .buttonStyle(.plain)
            }

            if let entry {
                rawReadGrid(entry)
            } else {
                Text("NO TAPE — ENTER TO BEGIN")
                    .font(DesignSystem.Typography.captionFont)
                    .foregroundColor(DesignSystem.muted)
            }
        }
        .padding(16)
    }

    private func rawReadGrid(_ entry: MarketDataEntry) -> some View {
        VStack(spacing: 6) {
            rawReadRow("PRICE", String(format: "$%.2f", entry.price))
            rawReadRow("VIX", String(format: "%.2f", entry.vixLevel))
            if entry.instrument == .vxx {
                rawReadRow("VXX/VIX", String(format: "%.3f", entry.ratio), accent: ratioAccent(entry))
                rawReadRow("TIER", entry.ratioTier.uppercased())
            }
            if let snap = liveTape.lastSnapshot {
                divergenceRows(snap)
            }
            rawReadRow("VOLUME", "\(Int(entry.volumePercent))%")
            rawReadRow("VWAP", entry.vwapPosition.shortName)
            rawReadRow("WINDOW", entry.timeWindow.displayName.uppercased())
            rawReadRow("LEVEL", entry.keyLevelConfirmed ? "CONFIRMED" : "MISSING",
                       accent: entry.keyLevelConfirmed ? DesignSystem.long : DesignSystem.short)
            rawReadRow("PATTERN", entry.patternConfirmed ? "CONFIRMED" : "WAITING",
                       accent: entry.patternConfirmed ? DesignSystem.long : DesignSystem.amber)
        }
    }

    @ViewBuilder
    private func divergenceRows(_ snap: LiveTapeService.LiveSnapshot) -> some View {
        rawReadRow("VXX Δ",
                   String(format: "%+.2f%%", snap.vxxPctChange),
                   accent: snap.vxxPctChange >= 0 ? DesignSystem.long : DesignSystem.short)
        rawReadRow("VIX Δ",
                   String(format: "%+.2f%%", snap.vixPctChange),
                   accent: snap.vixPctChange >= 0 ? DesignSystem.long : DesignSystem.short)
        rawReadRow("DIVERGE",
                   divergenceText(snap),
                   accent: divergenceAccent(snap))
    }

    private func divergenceText(_ snap: LiveTapeService.LiveSnapshot) -> String {
        let sign = snap.divergencePoints >= 0 ? "+" : ""
        let label: String
        if !snap.isDiverging {
            label = "TRACKING"
        } else if snap.divergencePoints > 0 {
            label = "VXX OUT"   // VXX outpacing VIX = fade-worthy expansion
        } else {
            label = "VIX OUT"   // VIX outpacing VIX = regime move, not the fade
        }
        return "\(label) \(sign)\(String(format: "%.2f", snap.divergencePoints))pp"
    }

    private func divergenceAccent(_ snap: LiveTapeService.LiveSnapshot) -> Color {
        if !snap.isDiverging { return DesignSystem.steel }
        return snap.divergencePoints > 0 ? DesignSystem.amber : DesignSystem.short
    }

    private func ratioAccent(_ entry: MarketDataEntry) -> Color {
        if entry.ratio >= 1.55 { return DesignSystem.long }
        if entry.ratio >= 1.45 { return DesignSystem.amber }
        return DesignSystem.short
    }

    private func rawReadRow(_ label: String, _ value: String, accent: Color = DesignSystem.text) -> some View {
        HStack {
            Text(label)
                .font(DesignSystem.Typography.labelFont)
                .tracking(1.2)
                .foregroundColor(DesignSystem.muted)
            Spacer()
            Text(value)
                .font(DesignSystem.Typography.captionFont)
                .foregroundColor(accent)
        }
    }

    // MARK: SECOND READ
    private var secondReadSection: some View {
        Button(action: onSecondRead) {
            HStack {
                Text("SECOND READ")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.6)
                    .foregroundColor(DesignSystem.amber)
                Spacer()
                Text("PROMPT")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.0)
                    .foregroundColor(DesignSystem.muted)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(DesignSystem.muted)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: TRADE JOURNAL
    @ObservedObject private var journal = TradeJournal.shared

    private var tradeJournalSection: some View {
        Button(action: onOpenJournal) {
            HStack {
                Text("TRADE JOURNAL")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.6)
                    .foregroundColor(DesignSystem.amber)
                Spacer()
                Text("\(journal.entries.count) LOGGED")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.0)
                    .foregroundColor(journal.entries.isEmpty ? DesignSystem.muted : DesignSystem.text2)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(DesignSystem.muted)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: OPTIONS CHAIN
    private var vxxChainSection: some View {
        Button(action: onOpenChain) {
            HStack {
                Text("OPTIONS CHAIN")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.6)
                    .foregroundColor(DesignSystem.amber)
                Spacer()
                Text(entry?.instrument.symbol ?? "VXX")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.0)
                    .foregroundColor(DesignSystem.muted)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(DesignSystem.muted)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

}

// MARK: - Status Footer

private struct StatusFooterView: View {
    @ObservedObject var marketPulse: MarketPulse
    let entry: MarketDataEntry?
    @ObservedObject private var liveTape = LiveTapeService.shared
    @State private var schwabCredentialRevision = 0

    var body: some View {
        HStack(spacing: 0) {
            footerCell("CHART", chartText, accent: chartAccent)
            divider
            footerCell("QUOTES", quotesText, accent: quotesAccent)
            divider
            footerCell("ORDERS", "MANUAL ONLY", accent: DesignSystem.muted)
            divider
            footerCell("PHASE", marketPulse.currentPhase.displayName.uppercased(), accent: DesignSystem.amber)
            Spacer(minLength: 0)
            footerCell("v1.0 · LOCAL", "", accent: DesignSystem.muted)
        }
        .frame(height: 24)
        .background(DesignSystem.bg1)
        .overlay(
            Rectangle().fill(DesignSystem.hairline).frame(height: 1),
            alignment: .top
        )
        .onReceive(NotificationCenter.default.publisher(for: .schwabCredentialsChanged)) { _ in
            schwabCredentialRevision += 1
        }
    }

    private var chartText: String {
        _ = schwabCredentialRevision
        if liveTape.isLive { return "SCHWAB LIVE" }
        if AppConfig.Schwab.oauthTokensStored { return "SCHWAB WAIT" }
        if AppConfig.Schwab.developerCredentialsStored { return "OAUTH REQ" }
        return "LOCKED"
    }

    private var chartAccent: Color {
        _ = schwabCredentialRevision
        if liveTape.isLive { return DesignSystem.long }
        if AppConfig.Schwab.oauthTokensStored || AppConfig.Schwab.developerCredentialsStored { return DesignSystem.amber }
        return DesignSystem.muted
    }

    private var quotesText: String {
        _ = schwabCredentialRevision
        if liveTape.isLive {
            if let last = liveTape.lastTickAt {
                let delta = Int(Date().timeIntervalSince(last))
                return "LIVE · \(delta)s"
            }
            return "LIVE"
        }
        if liveTape.isEnabled, let err = liveTape.lastError {
            return "LIVE · ERR · \(err.prefix(40))".uppercased()
        }
        if AppConfig.Schwab.oauthTokensStored {
            return "SCHWAB TOKEN · FEED OFF"
        }
        if AppConfig.Schwab.developerCredentialsStored {
            return "SCHWAB KEYS · OAUTH PENDING"
        }
        return entry == nil ? "NO TAPE" : "MANUAL TAPE"
    }

    private var quotesAccent: Color {
        _ = schwabCredentialRevision
        if liveTape.isLive { return DesignSystem.long }
        if liveTape.isEnabled && liveTape.lastError != nil { return DesignSystem.short }
        if AppConfig.Schwab.oauthTokensStored { return DesignSystem.bullishColor }
        if AppConfig.Schwab.developerCredentialsStored { return DesignSystem.warningColor }
        return entry == nil ? DesignSystem.short : DesignSystem.amber
    }

    private var divider: some View {
        Rectangle().fill(DesignSystem.hairline).frame(width: 1, height: 14)
    }

    private func footerCell(_ label: String, _ value: String, accent: Color) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(DesignSystem.Typography.labelFont)
                .tracking(1.4)
                .foregroundColor(DesignSystem.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if !value.isEmpty {
                Text(value)
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.2)
                    .foregroundColor(accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .padding(.horizontal, 12)
    }
}

// MARK: - Phone Gate Spine (Phase 4)

enum PhoneGate: Int, Identifiable, CaseIterable {
    case volume = 1
    case window = 2
    case ratio = 3
    case level = 4
    case pattern = 5

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .volume:       return "VOLUME"
        case .window:       return "WINDOW"
        case .ratio:        return "VXX/VIX"
        case .level:        return "VWAP / LEVEL"
        case .pattern:      return "PATTERN"
        }
    }

    var houseRule: String {
        switch self {
        case .volume:       return "No loud tape, no setup."
        case .window:       return "Wrong window, wrong trade."
        case .ratio:        return "Manufactured entries are how people donate."
        case .level:        return "No level, no edge. The tape has to earn it."
        case .pattern:      return "Rejection candle, or no candle. No early entry."
        }
    }
}

// MARK: Phone Ticker Strip

private struct PhoneTickerStrip: View {
    let entry: MarketDataEntry?
    let phase: MarketPhase

    var body: some View {
        HStack(spacing: 0) {
            cell("VXX", priceText, accent: DesignSystem.text)
            divider
            cell("R", ratioText, accent: ratioAccent)
            divider
            cell("VOL", volText, accent: volAccent)
            divider
            cell("VWAP", vwapText, accent: DesignSystem.vwap)
            divider
            cell("PHASE", phase.displayName.uppercased(), accent: DesignSystem.amber)
        }
        .frame(height: 32)
        .background(DesignSystem.bg1)
        .overlay(Rectangle().stroke(DesignSystem.hairline, lineWidth: 1))
    }

    private var divider: some View {
        Rectangle().fill(DesignSystem.hairline).frame(width: 1, height: 18)
    }

    private func cell(_ label: String, _ value: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 8, weight: .semibold, design: .monospaced))
                .tracking(1.2)
                .foregroundColor(DesignSystem.muted)
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
    }

    private var priceText: String {
        guard let entry, entry.price > 0 else { return "—" }
        return String(format: "%.2f", entry.price)
    }

    private var ratioText: String {
        guard let entry, entry.instrument == .vxx, entry.ratio > 0 else { return "—" }
        return String(format: "%.2f", entry.ratio)
    }

    private var ratioAccent: Color {
        guard let entry, entry.instrument == .vxx, entry.ratio > 0 else { return DesignSystem.muted }
        if entry.ratio >= 1.55 { return DesignSystem.long }
        if entry.ratio >= 1.45 { return DesignSystem.amber }
        return DesignSystem.short
    }

    private var volText: String {
        guard let entry else { return "—" }
        return "\(Int(entry.volumePercent))%"
    }

    private var volAccent: Color {
        guard let entry else { return DesignSystem.muted }
        if entry.volumePercent >= 300 { return DesignSystem.long }
        if entry.volumePercent >= 200 { return DesignSystem.amber }
        return DesignSystem.short
    }

    private var vwapText: String {
        guard let entry, entry.vwapValue > 0 else { return "—" }
        return "\(String(format: "%.2f", entry.vwapValue)) \(entry.vwapPosition.shortName)"
    }
}

// MARK: Phone Candle Strip + Chart Sheet
//
// Two-tier chart for the iPhone home, matching the pattern Robinhood / Webull /
// Schwab and ToS mobile use a compact native candle preview inline,
// preview inline on the dense view, and a fullscreen native chart on tap.
//
// Strategy context (see docs/trading docs/): the trader reads candle shape at
// VWAP / 20 SMA / 50 SMA to confirm entry. A 140pt squashed web embed
// hides exactly that wick-vs-body detail. Swift Charts gives crisp candles at
// 96pt and lets us draw the ToS overlays at the right colors.

private struct PhoneChartSeries {
    let candles: [Candle]
    let bucketSeconds: TimeInterval
    let vwap: [(Date, Double)]
    let sma20: [(Date, Double)]
    let sma50: [(Date, Double)]
    let ratioPoints: [(Date, Double)]
    let divergencePoints: [(Date, Double)]
    let priceLow: Double
    let priceHigh: Double
    let tradingWindows: [(start: Date, end: Date, label: String)]
    let avgVolume: Double  // 30-period prior-bar average — for 200% threshold
    let patterns: [(candle: Candle, pattern: CandlestickPattern)]

    static func build(
        from raw: [Candle],
        vixRaw: [Candle] = [],
        fallbackVix: Double = 0,
        vxxPrevClose: Double? = nil,
        vixPrevClose: Double? = nil,
        bucketSeconds: TimeInterval
    ) -> PhoneChartSeries {
        let bars = bucketSeconds > 60 ? raw.aggregated(bucketSeconds: bucketSeconds) : raw
        let candles = Array(bars.suffix(160))  // hard cap so the chart stays readable
        let vwap = runningVWAP(candles)
        let sma20 = sma(candles, period: 20)
        let sma50 = sma(candles, period: 50)

        let vixBars = bucketSeconds > 60 ? vixRaw.aggregated(bucketSeconds: bucketSeconds) : vixRaw
        let (ratioPoints, divergencePoints) = buildRatioAndDivergenceSeries(
            vxxCandles: candles,
            vixCandles: vixBars,
            fallbackVix: fallbackVix,
            vxxPrevClose: vxxPrevClose,
            vixPrevClose: vixPrevClose
        )

        let allLows = candles.map(\.low)
        let allHighs = candles.map(\.high)
        let low = allLows.min() ?? 0
        let high = allHighs.max() ?? 0
        // 4% headroom either side so candles don't kiss the chart edges
        let pad = max((high - low) * 0.04, 0.05)

        // Trading-window stripes — keep only the windows that overlap visible
        // candles, AND clamp each stripe's start/end to the candle range.
        // An unclamped stripe (e.g. Institutional's 3:45-4:10 window when
        // "now" is only 3:50) extends past the last real candle, which
        // silently widens this chart's auto-inferred x-domain past the
        // volume panel's (bars only, no stripes) -- the actual root cause
        // of the two charts drifting out of alignment. Clamping here fixes
        // that without needing an explicit .chartXScale, which broke
        // BarMark's ratio-width sizing when tried (2026-09-08).
        let firstTime = candles.first?.timestamp ?? Date()
        let lastTime = candles.last?.timestamp ?? Date()
        let windows = tradingWindowsForToday(reference: lastTime)
            .filter { w in w.end >= firstTime && w.start <= lastTime }
            .map { w in (start: max(w.start, firstTime), end: min(w.end, lastTime), label: w.label) }

        // 30-period rolling volume average of PRIOR completed bars (matches
        // LiveTapeService.volumePercent so the forming bar doesn't dilute its
        // own baseline right after open or bar rollover).
        let priorBars = Array(candles.dropLast().suffix(30))
        let baselinePool = priorBars.isEmpty ? candles : priorBars
        let avgVol = baselinePool.isEmpty ? 0 : Double(baselinePool.reduce(0) { $0 + $1.volume }) / Double(baselinePool.count)

        // Pattern hits across the whole visible series — Shooting Star / Doji /
        // Hammer / Hanging Man / Bearish Engulfing per the ToS strategy doc.
        // Uses requireVolumeSurge: false so every candle shape shows on the
        // chart just like ThinkOrSwim (volume-confirmed hits render `.strong`).
        let recognizer = PatternRecognizer()
        let patterns = recognizer.detectPatternsAcrossSeries(
            candles: candles,
            averageVolume: Int(avgVol),
            requireVolumeSurge: false
        )

        return PhoneChartSeries(
            candles: candles,
            bucketSeconds: max(bucketSeconds, 60),
            vwap: vwap,
            sma20: sma20,
            sma50: sma50,
            ratioPoints: ratioPoints,
            divergencePoints: divergencePoints,
            priceLow: low - pad,
            priceHigh: high + pad,
            tradingWindows: windows,
            avgVolume: avgVol,
            patterns: patterns
        )
    }

    /// Pairs each visible VXX bar with the matching (or nearest prior) $VIX bar
    /// to plot both the intraday VXX/VIX ratio curve and the VXX% − VIX%
    /// divergence spread (in percentage points).
    private static func buildRatioAndDivergenceSeries(
        vxxCandles: [Candle],
        vixCandles: [Candle],
        fallbackVix: Double,
        vxxPrevClose: Double?,
        vixPrevClose: Double?
    ) -> (ratio: [(Date, Double)], divergence: [(Date, Double)]) {
        guard !vxxCandles.isEmpty else { return ([], []) }
        let sortedVix = vixCandles.sorted { $0.timestamp < $1.timestamp }
        var vixIdx = 0
        var lastKnownVix: Double = sortedVix.first?.close ?? fallbackVix
        let vxxAnchor = (vxxPrevClose ?? 0) > 0 ? vxxPrevClose! : (vxxCandles.first?.open ?? 0)
        let vixAnchor = (vixPrevClose ?? 0) > 0 ? vixPrevClose! : (sortedVix.first?.open ?? fallbackVix)

        var ratioOut: [(Date, Double)] = []
        var divOut: [(Date, Double)] = []
        for c in vxxCandles {
            while vixIdx < sortedVix.count && sortedVix[vixIdx].timestamp <= c.timestamp {
                if sortedVix[vixIdx].close > 0 {
                    lastKnownVix = sortedVix[vixIdx].close
                }
                vixIdx += 1
            }
            let denom = lastKnownVix > 0 ? lastKnownVix : fallbackVix
            if denom > 0 {
                ratioOut.append((c.timestamp, c.close / denom))
            }
            if vxxAnchor > 0, vixAnchor > 0, denom > 0 {
                let vxxPct = ((c.close - vxxAnchor) / vxxAnchor) * 100
                let vixPct = ((denom - vixAnchor) / vixAnchor) * 100
                divOut.append((c.timestamp, vxxPct - vixPct))
            }
        }
        return (ratioOut, divOut)
    }

    /// The 3 ToS windows expressed as absolute Date ranges in the reference date's
    /// ET calendar day. Order matches the strategy doc.
    private static func tradingWindowsForToday(reference: Date) -> [(start: Date, end: Date, label: String)] {
        guard let etZone = TimeZone(identifier: "America/New_York") else { return [] }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = etZone
        let comps = cal.dateComponents([.year, .month, .day], from: reference)

        func make(_ h1: Int, _ m1: Int, _ h2: Int, _ m2: Int, _ label: String) -> (Date, Date, String)? {
            var s = comps; s.hour = h1; s.minute = m1; s.timeZone = etZone
            var e = comps; e.hour = h2; e.minute = m2; e.timeZone = etZone
            guard let sd = cal.date(from: s), let ed = cal.date(from: e) else { return nil }
            return (sd, ed, label)
        }

        return [
            make(9, 50, 10, 15, "MORN"),
            make(15, 10, 15, 25, "POWER"),
            make(15, 45, 16, 10, "INST")
        ].compactMap { $0 }
    }

    private static func runningVWAP(_ candles: [Candle]) -> [(Date, Double)] {
        var num: Double = 0
        var den: Double = 0
        var out: [(Date, Double)] = []
        for c in candles {
            let typical = (c.high + c.low + c.close) / 3
            num += typical * Double(c.volume)
            den += Double(c.volume)
            if den > 0 {
                out.append((c.timestamp, num / den))
            }
        }
        return out
    }

    private static func sma(_ candles: [Candle], period: Int) -> [(Date, Double)] {
        guard candles.count >= period, period > 0 else { return [] }
        var out: [(Date, Double)] = []
        for i in (period - 1)..<candles.count {
            let window = candles[(i - period + 1)...i]
            let avg = window.map(\.close).reduce(0, +) / Double(period)
            out.append((candles[i].timestamp, avg))
        }
        return out
    }
}

private struct PhoneCandleChart: View {
    let series: PhoneChartSeries
    let showAxisLabels: Bool
    var windowStripeOpacity: Double = 0.06   // subtle on tile; raise on the sheet
    var showPatternMarkers: Bool = false
    var enableSelection: Bool = false
    var showVWAP: Bool = true
    var showSMA20: Bool = true
    var showSMA50: Bool = true
    @Binding var selectedCandle: Candle?

    init(series: PhoneChartSeries,
         showAxisLabels: Bool,
         windowStripeOpacity: Double = 0.06,
         showPatternMarkers: Bool = false,
         enableSelection: Bool = false,
         showVWAP: Bool = true,
         showSMA20: Bool = true,
         showSMA50: Bool = true,
         selectedCandle: Binding<Candle?> = .constant(nil)) {
        self.series = series
        self.showAxisLabels = showAxisLabels
        self.windowStripeOpacity = windowStripeOpacity
        self.showPatternMarkers = showPatternMarkers
        self.enableSelection = enableSelection
        self.showVWAP = showVWAP
        self.showSMA20 = showSMA20
        self.showSMA50 = showSMA50
        self._selectedCandle = selectedCandle
    }

    var body: some View {
        baseChart
            .chartOverlay { proxy in
                if enableSelection {
                    selectionOverlay(proxy: proxy)
                }
            }
    }

    private var baseChart: some View {
        Chart {
            // Trading-window stripes (underlay) — faint amber bands for the 3 ToS windows
            ForEach(Array(series.tradingWindows.enumerated()), id: \.offset) { _, w in
                RectangleMark(
                    xStart: .value("Start", w.start),
                    xEnd: .value("End", w.end),
                    yStart: .value("Low", series.priceLow),
                    yEnd: .value("High", series.priceHigh)
                )
                .foregroundStyle(DesignSystem.amber.opacity(windowStripeOpacity))
            }

            // Selected-candle crosshair guides (vertical time + horizontal close)
            if enableSelection, let sel = selectedCandle {
                RuleMark(x: .value("Selected", sel.timestamp))
                    .foregroundStyle(DesignSystem.text.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                RuleMark(y: .value("SelectedPrice", sel.close))
                    .foregroundStyle(DesignSystem.text.opacity(0.28))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
            }

            // Wick (high to low) — thin rectangle
            ForEach(series.candles) { c in
                RectangleMark(
                    x: .value("Time", c.timestamp),
                    yStart: .value("Low", c.low),
                    yEnd: .value("High", c.high),
                    width: .fixed(1)
                )
                .foregroundStyle(c.isBullish ? DesignSystem.long : DesignSystem.short)
            }

            // Body (open to close)
            ForEach(series.candles) { c in
                RectangleMark(
                    x: .value("Time", c.timestamp),
                    yStart: .value("Open", c.open),
                    yEnd: .value("Close", c.close),
                    width: .ratio(0.65)
                )
                .foregroundStyle(c.isBullish ? DesignSystem.long : DesignSystem.short)
            }

            // VWAP (cyan) — primary institutional bias line
            if showVWAP {
                ForEach(Array(series.vwap.enumerated()), id: \.offset) { _, point in
                    LineMark(
                        x: .value("Time", point.0),
                        y: .value("VWAP", point.1),
                        series: .value("Overlay", "VWAP")
                    )
                    .foregroundStyle(DesignSystem.vwap)
                    .lineStyle(StrokeStyle(lineWidth: 1.4))
                }
            }

            // 20 SMA (steel yellow-ish — short-term trend)
            if showSMA20 {
                ForEach(Array(series.sma20.enumerated()), id: \.offset) { _, point in
                    LineMark(
                        x: .value("Time", point.0),
                        y: .value("20 SMA", point.1),
                        series: .value("Overlay", "20SMA")
                    )
                    .foregroundStyle(DesignSystem.amber.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1.0, dash: [3, 3]))
                }
            }

            // 50 SMA (amber — medium-term, the resistance line)
            if showSMA50 {
                ForEach(Array(series.sma50.enumerated()), id: \.offset) { _, point in
                    LineMark(
                        x: .value("Time", point.0),
                        y: .value("50 SMA", point.1),
                        series: .value("Overlay", "50SMA")
                    )
                    .foregroundStyle(DesignSystem.amber)
                    .lineStyle(StrokeStyle(lineWidth: 1.2))
                }
            }

            // Pattern markers — only on the sheet. Bearish triggers point down
            // above the candle (puts entry signal); doji is a small amber dot;
            // hammer is a muted up-triangle below the low (warning for puts).
            if showPatternMarkers {
                ForEach(Array(series.patterns.enumerated()), id: \.offset) { _, hit in
                    let above = hit.pattern.type.tradingBias != .bullish
                    PointMark(
                        x: .value("Time", hit.candle.timestamp),
                        y: .value("Marker", above ? hit.candle.high : hit.candle.low)
                    )
                    .symbolSize(0)  // hide the dot itself; we render via annotation
                    .annotation(position: above ? .top : .bottom, spacing: 2) {
                        PatternMarker(pattern: hit.pattern)
                    }
                }
            }
        }
        .chartYScale(domain: series.priceLow...series.priceHigh)
        // No explicit chartXScale -- forcing a continuous domain broke
        // BarMark's ratio-width sizing on the volume panel (2026-09-08);
        // RectangleMark's own .ratio()/.fixed() widths for the candle
        // wicks/bodies are exactly the same kind of mark, so removing this
        // rather than risk the same failure here. The window-stripe clamp
        // above fixes the alignment drift this was trying to solve.
        .chartXAxis {
            if showAxisLabels {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    // Every other timestamp in this app forces ET
                    // explicitly -- this was the one spot that didn't,
                    // rendering candle times in the device's local
                    // timezone instead of market time.
                    AxisValueLabel(
                        format: Date.FormatStyle(timeZone: TimeZone(identifier: "America/New_York")!)
                            .hour()
                            .minute(),
                        centered: true
                    )
                    .font(DesignSystem.Typography.labelFont)
                    .foregroundStyle(DesignSystem.muted)
                    AxisGridLine().foregroundStyle(DesignSystem.hairline)
                }
            } else {
                AxisMarks { _ in AxisGridLine().foregroundStyle(DesignSystem.hairline.opacity(0.4)) }
            }
        }
        .chartYAxis {
            if showAxisLabels {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 5)) { value in
                    AxisValueLabel()
                        .font(DesignSystem.Typography.labelFont)
                        .foregroundStyle(DesignSystem.muted)
                    AxisGridLine().foregroundStyle(DesignSystem.hairline)
                }
            } else {
                AxisMarks(position: .trailing) { _ in
                    AxisGridLine().foregroundStyle(DesignSystem.hairline.opacity(0.4))
                }
            }
        }
        .chartPlotStyle { plot in
            plot.background(DesignSystem.bg)
        }
    }

    @ViewBuilder
    private func selectionOverlay(proxy: ChartProxy) -> some View {
        GeometryReader { geo in
            Rectangle()
                .fill(Color.clear)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        let origin: CGPoint = proxy.plotFrame.map { geo[$0].origin } ?? .zero
                        let xInPlot = location.x - origin.x
                        if let date: Date = proxy.value(atX: xInPlot) {
                            selectedCandle = nearestCandle(to: date)
                        }
                    case .ended:
                        selectedCandle = nil
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let origin: CGPoint = proxy.plotFrame.map { geo[$0].origin } ?? .zero
                            let xInPlot = value.location.x - origin.x
                            if let date: Date = proxy.value(atX: xInPlot) {
                                selectedCandle = nearestCandle(to: date)
                            }
                        }
                )
        }
    }

    private func nearestCandle(to date: Date) -> Candle? {
        guard !series.candles.isEmpty else { return nil }
        return series.candles.min(by: { a, b in
            abs(a.timestamp.timeIntervalSince(date)) < abs(b.timestamp.timeIntervalSince(date))
        })
    }
}

// High-contrast pattern annotation pill matching ThinkOrSwim candlestick studies.
// Volume-confirmed (.strong) hits render with a solid accent fill; shape-only
// hits render with a crisp dark fill + colored border so both are immediately
// readable on the chart without losing volume-confirmation distinction.
private struct PatternMarker: View {
    let pattern: CandlestickPattern

    private var isVolumeConfirmed: Bool {
        pattern.signal == .strong
    }

    var body: some View {
        HStack(spacing: 2) {
            Text(glyph)
                .font(.system(size: 8, weight: .bold))
            Text(pattern.type.shortCode)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
        }
        .foregroundColor(isVolumeConfirmed ? .black : color)
        .padding(.horizontal, 4)
        .padding(.vertical, 1.5)
        .background(isVolumeConfirmed ? color : DesignSystem.bg.opacity(0.92))
        .overlay(
            RoundedRectangle(cornerRadius: 2)
                .stroke(color, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 2))
    }

    private var glyph: String {
        switch pattern.type.tradingBias {
        case .bearish: return "▼"
        case .bullish: return "▲"
        case .neutral: return "◆"
        }
    }

    private var color: Color {
        switch pattern.type.tradingBias {
        case .bearish: return DesignSystem.short
        case .bullish: return DesignSystem.long
        case .neutral: return DesignSystem.amber
        }
    }
}

private struct PhoneCandleStrip: View {
    let symbol: TradingInstrument
    let onTap: () -> Void

    @ObservedObject private var liveTape = LiveTapeService.shared

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("CHART · \(symbol.displayName.uppercased()) · 5M")
                        .font(DesignSystem.Typography.labelFont)
                        .tracking(1.6)
                        .foregroundColor(DesignSystem.amber)
                    Spacer()
                    Text("TAP TO READ →")
                        .font(DesignSystem.Typography.labelFont)
                        .tracking(1.4)
                        .foregroundColor(DesignSystem.muted)
                }

                HStack(alignment: .top, spacing: 10) {
                    chartBlock
                        .frame(maxWidth: .infinity)
                        .frame(height: 110)
                    readoutBlock
                        .frame(width: 76, alignment: .trailing)
                }

                HStack(spacing: 10) {
                    LegendDot(color: DesignSystem.vwap, label: "VWAP")
                    LegendDot(color: DesignSystem.amber, label: "50 SMA")
                    LegendDot(color: DesignSystem.amber.opacity(0.6), label: "20 SMA")
                    Spacer()
                    if let candleCount = currentSeries?.candles.count {
                        Text("\(candleCount) BARS")
                            .font(DesignSystem.Typography.labelFont)
                            .tracking(1.2)
                            .foregroundColor(DesignSystem.muted)
                    }
                }
            }
            .padding(10)
            .background(DesignSystem.bg1)
            .overlay(Rectangle().stroke(DesignSystem.hairline, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var chartBlock: some View {
        if let series = currentSeries, !series.candles.isEmpty {
            PhoneCandleChart(series: series, showAxisLabels: false)
        } else {
            VStack(spacing: 4) {
                Text("NO TAPE")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.6)
                    .foregroundColor(DesignSystem.muted)
                Text("ENABLE LIVE IN SETTINGS")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.2)
                    .foregroundColor(DesignSystem.faint)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DesignSystem.bg)
            .overlay(Rectangle().stroke(DesignSystem.hairline.opacity(0.5), lineWidth: 1))
        }
    }

    @ViewBuilder
    private var readoutBlock: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Text(priceText)
                .font(DesignSystem.Typography.monospacedFont)
                .foregroundColor(priceAccent)
            Text("PRICE")
                .font(DesignSystem.Typography.labelFont)
                .tracking(1.2)
                .foregroundColor(DesignSystem.faint)
            Spacer().frame(height: 4)
            Text(ratioText)
                .font(DesignSystem.Typography.monospacedFont)
                .foregroundColor(ratioAccent)
            Text("VXX/VIX")
                .font(DesignSystem.Typography.labelFont)
                .tracking(1.2)
                .foregroundColor(DesignSystem.faint)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var currentSeries: PhoneChartSeries? {
        let bars = liveTape.lastSnapshot?.vxxCandles ?? []
        guard !bars.isEmpty else { return nil }
        return PhoneChartSeries.build(from: bars, bucketSeconds: 5 * 60)
    }

    private var priceText: String {
        guard let p = liveTape.lastSnapshot?.vxxPrice, p > 0 else { return "—" }
        return String(format: "$%.2f", p)
    }

    private var ratioText: String {
        guard let r = liveTape.lastSnapshot?.ratio, r > 0 else { return "—" }
        return String(format: "%.2f", r)
    }

    private var priceAccent: Color {
        guard let snap = liveTape.lastSnapshot else { return DesignSystem.text }
        return snap.vxxPctChange >= 0 ? DesignSystem.long : DesignSystem.short
    }

    private var ratioAccent: Color {
        guard let r = liveTape.lastSnapshot?.ratio else { return DesignSystem.muted }
        if r >= 1.55 { return DesignSystem.long }
        if r >= 1.45 { return DesignSystem.amber }
        if r < 1.35  { return DesignSystem.short }
        return DesignSystem.steel
    }
}

private struct LegendDot: View {
    let color: Color
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            Rectangle().fill(color).frame(width: 8, height: 2)
            Text(label)
                .font(DesignSystem.Typography.labelFont)
                .tracking(1.2)
                .foregroundColor(DesignSystem.muted)
        }
    }
}

private struct PhoneChartSheet: View {
    let symbol: TradingInstrument

    @ObservedObject private var liveTape = LiveTapeService.shared
    @Environment(\.dismiss) private var dismiss
    @State private var interval: ChartInterval = .fiveMin
    @State private var selectedCandle: Candle?

    enum ChartInterval: String, CaseIterable, Identifiable {
        case oneMin = "1M"
        case fiveMin = "5M"
        case fifteenMin = "15M"

        var id: String { rawValue }
        var bucketSeconds: TimeInterval {
            switch self {
            case .oneMin:     return 60
            case .fiveMin:    return 5 * 60
            case .fifteenMin: return 15 * 60
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            intervalPicker
                .padding(.horizontal, 16)
                .padding(.bottom, 8)

            if let series = currentSeries, !series.candles.isEmpty {
                PhoneCandleChart(
                    series: series,
                    showAxisLabels: true,
                    windowStripeOpacity: 0.12,
                    showPatternMarkers: true,
                    enableSelection: true,
                    selectedCandle: $selectedCandle
                )
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .padding(.bottom, 6)
                .background(DesignSystem.bg)

                OHLCVReadout(selected: selectedCandle, avgVolume: series.avgVolume) {
                    selectedCandle = nil
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 6)

                PhoneVolumePanel(series: series)
                    .frame(height: 96)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)

                PhoneRatioTierBand(ratio: liveTape.lastSnapshot?.ratio)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            } else {
                emptyState
            }

            footer
        }
        .background(DesignSystem.bg.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("READ THE TAPE")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.6)
                    .foregroundColor(DesignSystem.amber)
                Text("\(symbol.displayName.uppercased()) · \(interval.rawValue)")
                    .font(DesignSystem.Typography.headlineFont)
                    .foregroundColor(DesignSystem.text)
            }
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(DesignSystem.text2)
                    .padding(8)
                    .background(DesignSystem.bg1)
                    .overlay(Rectangle().stroke(DesignSystem.hairline, lineWidth: 1))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var intervalPicker: some View {
        HStack(spacing: 6) {
            ForEach(ChartInterval.allCases) { opt in
                Button {
                    interval = opt
                } label: {
                    Text(opt.rawValue)
                        .font(DesignSystem.Typography.captionFont)
                        .foregroundColor(opt == interval ? DesignSystem.bg : DesignSystem.text2)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(opt == interval ? DesignSystem.amber : DesignSystem.bg1)
                        .overlay(Rectangle().stroke(DesignSystem.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        VStack(spacing: 6) {
            Text("NO TAPE")
                .font(DesignSystem.Typography.titleFont)
                .foregroundColor(DesignSystem.muted)
            Text("ENABLE LIVE MODE IN SETTINGS.")
                .font(DesignSystem.Typography.bodyFont)
                .foregroundColor(DesignSystem.faint)
            Text("CONNECT SCHWAB OAUTH IN SETTINGS.")
                .font(DesignSystem.Typography.labelFont)
                .tracking(1.2)
                .foregroundColor(DesignSystem.faint)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DesignSystem.bg)
    }

    private var footer: some View {
        HStack {
            Text("SCHWAB · 1-MIN BARS AGGREGATED")
                .font(DesignSystem.Typography.labelFont)
                .tracking(1.4)
                .foregroundColor(DesignSystem.muted)
            Spacer()
            if let tick = liveTape.lastTickAt {
                Text("LAST · \(Self.tickFormatter.string(from: tick))")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.2)
                    .foregroundColor(DesignSystem.faint)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(DesignSystem.bg1)
        .overlay(Rectangle().frame(height: 1).foregroundColor(DesignSystem.hairline), alignment: .top)
    }

    private var currentSeries: PhoneChartSeries? {
        let bars = liveTape.lastSnapshot?.vxxCandles ?? []
        guard !bars.isEmpty else { return nil }
        return PhoneChartSeries.build(from: bars, bucketSeconds: interval.bucketSeconds)
    }

    private static let tickFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        f.timeZone = TimeZone(identifier: "America/New_York")
        return f
    }()
}

// MARK: Phone Volume Panel
//
// Sub-panel under the price chart in the fullscreen sheet. Green/red bars by
// candle direction, dashed RuleMark at 2× the 30-period average (the 200%
// institutional-participation threshold from the ToS setup).

private struct PhoneVolumePanel: View {
    let series: PhoneChartSeries
    var selectedTimestamp: Date? = nil

    private var lastPercent: Double {
        guard let last = series.candles.last, series.avgVolume > 0 else { return 0 }
        return Double(last.volume) / series.avgVolume * 100
    }

    private var lastVolumeText: String {
        guard let v = series.candles.last?.volume, v > 0 else { return "—" }
        if v >= 1_000_000 { return String(format: "%.2fM", Double(v) / 1_000_000) }
        if v >= 1_000 { return String(format: "%.1fK", Double(v) / 1_000) }
        return "\(v)"
    }

    private var yMax: Double {
        let maxBar = Double(series.candles.map(\.volume).max() ?? 0)
        let threshold = series.avgVolume * 2
        return max(maxBar, threshold, 1) * 1.12
    }

    var body: some View {
        let halfWidth = series.bucketSeconds * 0.36

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("VOLUME")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.6)
                    .foregroundColor(DesignSystem.amber)
                Text(lastVolumeText)
                    .font(DesignSystem.Typography.labelFont)
                    .foregroundColor(DesignSystem.muted)
                Spacer()
                Text(String(format: "%.0f%%", lastPercent))
                    .font(DesignSystem.Typography.settingsValueFont)
                    .foregroundColor(lastPercent >= 200 ? DesignSystem.amber : DesignSystem.muted)
            }

            // Use explicit xStart/xEnd RectangleMark sized to 72% of the active
            // timeframe bucket instead of BarMark(.ratio) on a continuous Date
            // axis: BarMark(.ratio) without an explicit Calendar.Component unit
            // collapses or drops bars when only a few intraday candles exist.
            Chart {
                ForEach(series.candles, id: \.timestamp) { c in
                    RectangleMark(
                        xStart: .value("Start", c.timestamp.addingTimeInterval(-halfWidth)),
                        xEnd: .value("End", c.timestamp.addingTimeInterval(halfWidth)),
                        yStart: .value("Zero", 0),
                        yEnd: .value("Volume", c.volume)
                    )
                    .foregroundStyle(barColor(for: c))
                }

                if series.avgVolume > 0 {
                    RuleMark(y: .value("200% Avg", series.avgVolume * 2))
                        .foregroundStyle(DesignSystem.amber.opacity(0.65))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }

                if let selectedTimestamp {
                    RuleMark(x: .value("Selected", selectedTimestamp))
                        .foregroundStyle(DesignSystem.text.opacity(0.45))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                }
            }
            .chartYScale(domain: 0...yMax)
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 2)) { _ in
                    AxisGridLine().foregroundStyle(DesignSystem.hairline.opacity(0.4))
                    AxisValueLabel()
                        .font(DesignSystem.Typography.labelFont)
                        .foregroundStyle(DesignSystem.muted)
                }
            }
            .chartPlotStyle { plot in
                plot.background(DesignSystem.bg)
            }
        }
    }

    private func barColor(for candle: Candle) -> Color {
        if series.avgVolume > 0, Double(candle.volume) >= series.avgVolume * 2 {
            return DesignSystem.amber
        }
        return candle.isBullish ? DesignSystem.long : DesignSystem.short
    }
}

// MARK: VXX / VIX Ratio & Divergence Panel (ThinkOrSwim-style lower study)
//
// Plots the live intraday VXX/VIX ratio in cyan alongside the 1.45 entry floor
// and 1.60 premium fade threshold, plus the live VXX vs VIX % divergence badge
// right in the header so fade expansion reads at a glance without hunting in
// RAW READ.

private struct RatioDivergencePanel: View {
    enum PanelMode: String, CaseIterable {
        case ratio = "RATIO"
        case divergence = "DIV"
    }

    let series: PhoneChartSeries
    let snapshot: LiveTapeService.LiveSnapshot?
    var selectedTimestamp: Date? = nil
    @State private var mode: PanelMode = .ratio

    private var currentRatio: Double {
        if let r = snapshot?.ratio, r > 0 { return r }
        return series.ratioPoints.last?.1 ?? 0
    }

    private var ratioTierLabel: String {
        StrategySpec.tier(forRatio: currentRatio).label.uppercased()
    }

    private var ratioAccent: Color {
        if currentRatio >= 1.60 { return DesignSystem.long }
        if currentRatio >= 1.45 { return DesignSystem.amber }
        return DesignSystem.short
    }

    private var ratioDomain: ClosedRange<Double> {
        let values = series.ratioPoints.map(\.1)
        let dataMin = values.min() ?? currentRatio
        let dataMax = values.max() ?? currentRatio
        let lo = max(0.5, min(dataMin - 0.03, 1.42))
        let hi = max(dataMax + 0.03, 1.64)
        return lo...hi
    }

    private var divergenceDomain: ClosedRange<Double> {
        let values = series.divergencePoints.map(\.1)
        let dataMin = values.min() ?? 0
        let dataMax = values.max() ?? 0
        let maxAbs = max(abs(dataMin), abs(dataMax), 0.75) * 1.15
        return (-maxAbs)...maxAbs
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text("VXX / VIX")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.6)
                    .foregroundColor(DesignSystem.vwap)

                HStack(spacing: 2) {
                    ForEach(PanelMode.allCases, id: \.self) { m in
                        Button {
                            mode = m
                        } label: {
                            Text(m.rawValue)
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundColor(mode == m ? .black : DesignSystem.muted)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(mode == m ? DesignSystem.vwap : Color.clear)
                                .overlay(
                                    Rectangle().stroke(mode == m ? Color.clear : DesignSystem.hairline, lineWidth: 1)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }

                Text(currentRatio > 0 ? String(format: "%.3f", currentRatio) : "—")
                    .font(DesignSystem.Typography.captionFont)
                    .foregroundColor(ratioAccent)

                Text(ratioTierLabel)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(ratioAccent)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(ratioAccent.opacity(0.14))

                Spacer(minLength: 6)

                if let snap = snapshot {
                    divergenceBadge(snap)
                }
            }

            if mode == .ratio {
                ratioChart
            } else {
                divergenceChart
            }
        }
    }

    private var ratioChart: some View {
        Chart {
            // Premium fade zone (>= 1.60) subtle green band — matches ToS AddCloud
            if let first = series.ratioPoints.first?.0, let last = series.ratioPoints.last?.0, first < last {
                RectangleMark(
                    xStart: .value("Start", first),
                    xEnd: .value("End", last),
                    yStart: .value("Premium", 1.60),
                    yEnd: .value("Top", ratioDomain.upperBound)
                )
                .foregroundStyle(DesignSystem.long.opacity(0.10))
            }

            RuleMark(y: .value("1.45 Min", 1.45))
                .foregroundStyle(DesignSystem.amber.opacity(0.65))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .annotation(position: .bottom, alignment: .trailing, spacing: 1) {
                    Text("1.45 MIN")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundColor(DesignSystem.amber)
                }

            RuleMark(y: .value("1.60 Premium", 1.60))
                .foregroundStyle(DesignSystem.long.opacity(0.75))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .annotation(position: .top, alignment: .trailing, spacing: 1) {
                    Text("1.60 PREM")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundColor(DesignSystem.long)
                }

            ForEach(series.ratioPoints, id: \.0) { point in
                LineMark(
                    x: .value("Time", point.0),
                    y: .value("Ratio", point.1)
                )
                .foregroundStyle(DesignSystem.vwap)
                .lineStyle(StrokeStyle(lineWidth: 1.6))
            }

            if let selectedTimestamp {
                RuleMark(x: .value("Selected", selectedTimestamp))
                    .foregroundStyle(DesignSystem.text.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
            }
        }
        .chartYScale(domain: ratioDomain)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine().foregroundStyle(DesignSystem.hairline.opacity(0.4))
                AxisValueLabel()
                    .font(DesignSystem.Typography.labelFont)
                    .foregroundStyle(DesignSystem.muted)
            }
        }
        .chartPlotStyle { plot in
            plot.background(DesignSystem.bg)
        }
    }

    private var divergenceChart: some View {
        Chart {
            RuleMark(y: .value("Zero", 0.0))
                .foregroundStyle(DesignSystem.hairline)
                .lineStyle(StrokeStyle(lineWidth: 1))

            RuleMark(y: .value("VXX Out", 0.5))
                .foregroundStyle(DesignSystem.amber.opacity(0.65))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .annotation(position: .top, alignment: .trailing, spacing: 1) {
                    Text("+0.5pp VXX")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundColor(DesignSystem.amber)
                }

            RuleMark(y: .value("VIX Out", -0.5))
                .foregroundStyle(DesignSystem.short.opacity(0.65))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .annotation(position: .bottom, alignment: .trailing, spacing: 1) {
                    Text("-0.5pp VIX")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundColor(DesignSystem.short)
                }

            ForEach(series.divergencePoints, id: \.0) { point in
                LineMark(
                    x: .value("Time", point.0),
                    y: .value("Div", point.1)
                )
                .foregroundStyle(DesignSystem.amber)
                .lineStyle(StrokeStyle(lineWidth: 1.6))
            }

            if let selectedTimestamp {
                RuleMark(x: .value("Selected", selectedTimestamp))
                    .foregroundStyle(DesignSystem.text.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
            }
        }
        .chartYScale(domain: divergenceDomain)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine().foregroundStyle(DesignSystem.hairline.opacity(0.4))
                AxisValueLabel()
                    .font(DesignSystem.Typography.labelFont)
                    .foregroundStyle(DesignSystem.muted)
            }
        }
        .chartPlotStyle { plot in
            plot.background(DesignSystem.bg)
        }
    }

    private func divergenceBadge(_ snap: LiveTapeService.LiveSnapshot) -> some View {
        let div = snap.divergencePoints
        let accent: Color = !snap.isDiverging ? DesignSystem.steel : (div > 0 ? DesignSystem.amber : DesignSystem.short)
        let label: String = !snap.isDiverging ? "TRACK" : (div > 0 ? "VXX OUT" : "VIX OUT")
        return HStack(spacing: 6) {
            Text(String(format: "VXX %+.1f%% · VIX %+.1f%%", snap.vxxPctChange, snap.vixPctChange))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundColor(DesignSystem.text2)
            Text(String(format: "%@ %+.1fpp", label, div))
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundColor(snap.isDiverging ? .black : DesignSystem.text)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(accent)
        }
    }
}

// MARK: Phone Ratio Tier Band
//
// Horizontal level meter for the current VXX/VIX ratio against the 5 tiers from
// the ToS strategy doc. Not a time series — the actionable read on a phone is
// "where are we vs the tiers RIGHT NOW." Bigger zones on the band signal more
// of the ratio's typical operating range, which is roughly 1.30–1.70.

private struct PhoneRatioTierBand: View {
    let ratio: Double?

    private struct Tier {
        let upperBound: Double
        let color: Color
        let label: String
    }

    private static let lowerBound: Double = 1.20
    private static let upperBound: Double = 1.80
    private static let tiers: [Tier] = [
        Tier(upperBound: 1.35, color: DesignSystem.short,                   label: "<1.35 NO FADE"),
        Tier(upperBound: 1.45, color: DesignSystem.amber.opacity(0.45),     label: "1.35-1.45 WEAK"),
        Tier(upperBound: 1.55, color: DesignSystem.amber.opacity(0.85),     label: "1.45-1.55 NORMAL"),
        Tier(upperBound: 1.60, color: DesignSystem.long.opacity(0.55),      label: "1.55-1.60 STRONG"),
        Tier(upperBound: 1.80, color: DesignSystem.long,                    label: "≥1.60 PREMIUM")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("VXX / VIX RATIO")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.6)
                    .foregroundColor(DesignSystem.amber)
                Spacer()
                Text(readout)
                    .font(DesignSystem.Typography.captionFont)
                    .foregroundColor(readoutAccent)
            }

            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    HStack(spacing: 1) {
                        ForEach(Array(Self.tiers.enumerated()), id: \.offset) { _, tier in
                            Rectangle()
                                .fill(tier.color)
                                .frame(width: zoneWidth(tier: tier, total: geo.size.width))
                        }
                    }
                    .frame(height: 18)
                    .overlay(Rectangle().stroke(DesignSystem.hairline, lineWidth: 1))

                    if let r = ratio, r > 0 {
                        let x = position(for: r, total: geo.size.width)
                        Rectangle()
                            .fill(DesignSystem.text)
                            .frame(width: 2, height: 22)
                            .offset(x: max(0, min(geo.size.width - 2, x - 1)), y: -2)
                        Triangle()
                            .fill(DesignSystem.text)
                            .frame(width: 8, height: 6)
                            .offset(x: max(0, min(geo.size.width - 8, x - 4)), y: -8)
                    }
                }
            }
            .frame(height: 22)

            HStack {
                Text("1.20").tierLabel()
                Spacer()
                Text("1.35").tierLabel()
                Spacer()
                Text("1.45").tierLabel()
                Spacer()
                Text("1.55").tierLabel()
                Spacer()
                Text("1.60").tierLabel()
                Spacer()
                Text("1.80").tierLabel()
            }
        }
    }

    private func zoneWidth(tier: Tier, total: CGFloat) -> CGFloat {
        let prev = Self.tiers.first(where: { $0.upperBound < tier.upperBound })?.upperBound ?? Self.lowerBound
        let lower = max(prev, Self.lowerBound)
        let span = (tier.upperBound - lower) / (Self.upperBound - Self.lowerBound)
        return max(0, total * CGFloat(span))
    }

    private func position(for ratio: Double, total: CGFloat) -> CGFloat {
        let clamped = min(max(ratio, Self.lowerBound), Self.upperBound)
        let frac = (clamped - Self.lowerBound) / (Self.upperBound - Self.lowerBound)
        return total * CGFloat(frac)
    }

    private var readout: String {
        guard let r = ratio, r > 0 else { return "— · NO LIVE TAPE" }
        return String(format: "%.2f · %@", r, tierLabel(for: r))
    }

    private var readoutAccent: Color {
        guard let r = ratio, r > 0 else { return DesignSystem.muted }
        if r >= 1.60 { return DesignSystem.long }
        if r >= 1.55 { return DesignSystem.long.opacity(0.85) }
        if r >= 1.45 { return DesignSystem.amber }
        if r >= 1.35 { return DesignSystem.amber.opacity(0.7) }
        return DesignSystem.short
    }

    private func tierLabel(for ratio: Double) -> String {
        if ratio >= 1.60 { return "PREMIUM FADE" }
        if ratio >= 1.55 { return "STRONG FADE" }
        if ratio >= 1.45 { return "NORMAL FADE" }
        if ratio >= 1.35 { return "WEAK · CAUTION" }
        return "NO FADE"
    }
}

private struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

private extension Text {
    func tierLabel() -> some View {
        self
            .font(DesignSystem.Typography.labelFont)
            .tracking(1.0)
            .foregroundColor(DesignSystem.faint)
    }
}

// MARK: Mac Chart Crosshair OHLCV Strip
//
// Single-line fixed-height instrument bar under the Mac chart toolbar. Shows
// the hovered candle's exact ET timestamp, O/H/L/C, volume, vol%, VWAP,
// VXX/VIX ratio, and any detected pattern — falling back to the latest live
// bar when the cursor is off the chart so there's zero layout jump.

private struct MacChartReadoutStrip: View {
    let series: PhoneChartSeries
    let hovered: Candle?

    private var active: Candle? {
        hovered ?? series.candles.last
    }

    private var vwapAtActive: Double? {
        guard let c = active else { return nil }
        return series.vwap.first(where: { $0.0 == c.timestamp })?.1
    }

    private var ratioAtActive: Double? {
        guard let c = active else { return nil }
        return series.ratioPoints.first(where: { $0.0 == c.timestamp })?.1
    }

    private var patternAtActive: CandlestickPattern? {
        guard let c = active else { return nil }
        return series.patterns.first(where: { $0.candle.timestamp == c.timestamp })?.pattern
    }

    var body: some View {
        HStack(spacing: 10) {
            if let c = active {
                Text(Self.timeFormatter.string(from: c.timestamp))
                    .foregroundColor(hovered != nil ? DesignSystem.amber : DesignSystem.muted)
                item("O", String(format: "%.2f", c.open))
                item("H", String(format: "%.2f", c.high), accent: DesignSystem.long)
                item("L", String(format: "%.2f", c.low), accent: DesignSystem.short)
                item("C", String(format: "%.2f", c.close), accent: c.isBullish ? DesignSystem.long : DesignSystem.short)
                item("V", Self.compactVolume(c.volume))
                if series.avgVolume > 0 {
                    let pct = Double(c.volume) / series.avgVolume * 100
                    item("VOL%", String(format: "%.0f%%", pct), accent: pct >= 200 ? DesignSystem.amber : DesignSystem.text2)
                }
                if let vwap = vwapAtActive {
                    item("VWAP", String(format: "%.2f", vwap), accent: DesignSystem.vwap)
                }
                if let ratio = ratioAtActive {
                    item("R", String(format: "%.3f", ratio), accent: ratio >= 1.45 ? DesignSystem.long : DesignSystem.text2)
                }
                if let pat = patternAtActive {
                    Text(pat.type.rawValue.uppercased())
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(.black)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(pat.type.tradingBias == .bearish ? DesignSystem.short : (pat.type.tradingBias == .bullish ? DesignSystem.long : DesignSystem.amber))
                }
            }
            Spacer(minLength: 0)
            if hovered == nil {
                Text("HOVER BAR TO INSPECT")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(DesignSystem.faint)
            }
        }
        .font(.system(size: 11, weight: .semibold, design: .monospaced))
        .padding(.horizontal, 14)
        .frame(height: 24)
        .background(DesignSystem.bg)
        .overlay(Rectangle().fill(DesignSystem.hairline).frame(height: 1), alignment: .bottom)
    }

    private func item(_ label: String, _ value: String, accent: Color = DesignSystem.text) -> some View {
        HStack(spacing: 3) {
            Text(label).foregroundColor(DesignSystem.muted)
            Text(value).foregroundColor(accent)
        }
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        f.timeZone = TimeZone(identifier: "America/New_York")
        return f
    }()

    private static func compactVolume(_ v: Int) -> String {
        if v >= 1_000_000 { return String(format: "%.2fM", Double(v) / 1_000_000) }
        if v >= 1_000 { return String(format: "%.1fK", Double(v) / 1_000) }
        return "\(v)"
    }
}

// MARK: OHLCV Readout
//
// Floating row that surfaces when the user taps/scrubs a candle in the sheet.
// Sparse boiler-room formatting: T · O · H · L · C · V · VOL%. Tap the X to
// clear the selection.

private struct OHLCVReadout: View {
    let selected: Candle?
    let avgVolume: Double
    let onClear: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            if let c = selected {
                Group {
                    field("T", value: Self.timeFormatter.string(from: c.timestamp))
                    divider
                    field("O", value: String(format: "%.2f", c.open))
                    divider
                    field("H", value: String(format: "%.2f", c.high), accent: DesignSystem.long)
                    divider
                    field("L", value: String(format: "%.2f", c.low), accent: DesignSystem.short)
                    divider
                    field("C", value: String(format: "%.2f", c.close),
                          accent: c.isBullish ? DesignSystem.long : DesignSystem.short)
                    divider
                    field("V", value: Self.compactVolume(c.volume))
                    divider
                    field("VOL%", value: Self.volPercent(c.volume, avg: avgVolume),
                          accent: c.volume > 0 && avgVolume > 0 && (Double(c.volume) / avgVolume) >= 2 ? DesignSystem.long : DesignSystem.muted)
                }
                Spacer(minLength: 6)
                Button(action: onClear) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(DesignSystem.muted)
                        .frame(width: 22, height: 22)
                        .background(DesignSystem.bg)
                        .overlay(Rectangle().stroke(DesignSystem.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
            } else {
                Text("TAP A CANDLE FOR OHLCV")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.4)
                    .foregroundColor(DesignSystem.muted)
                Spacer()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(DesignSystem.bg1)
        .overlay(Rectangle().stroke(DesignSystem.hairline, lineWidth: 1))
    }

    @ViewBuilder
    private func field(_ label: String, value: String, accent: Color = DesignSystem.text) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(DesignSystem.Typography.labelFont)
                .tracking(1.0)
                .foregroundColor(DesignSystem.faint)
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(accent)
        }
        .padding(.horizontal, 4)
    }

    private var divider: some View {
        Rectangle().fill(DesignSystem.hairline).frame(width: 1, height: 18)
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        f.timeZone = TimeZone(identifier: "America/New_York")
        return f
    }()

    private static func compactVolume(_ v: Int) -> String {
        if v >= 1_000_000 { return String(format: "%.1fM", Double(v) / 1_000_000) }
        if v >= 1_000     { return String(format: "%.0fK", Double(v) / 1_000) }
        return "\(v)"
    }

    private static func volPercent(_ v: Int, avg: Double) -> String {
        guard avg > 0 else { return "—" }
        return String(format: "%.0f%%", Double(v) / avg * 100)
    }
}

// MARK: Phone Clock Footer

private struct PhoneClockFooter: View {
    @State private var now = Date()
    @ObservedObject private var liveTape = LiveTapeService.shared
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private static let etFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        f.timeZone = TimeZone(identifier: "America/New_York")
        return f
    }()

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("ET")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.4)
                    .foregroundColor(DesignSystem.muted)
                Text(Self.etFormatter.string(from: now))
                    .font(DesignSystem.Typography.monospacedFont)
                    .foregroundColor(DesignSystem.amber)
            }

            Rectangle().fill(DesignSystem.hairline).frame(width: 1, height: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text("4:15 CLOSE IN")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.4)
                    .foregroundColor(DesignSystem.muted)
                Text(sessionCloseCountdown)
                    .font(DesignSystem.Typography.monospacedFont)
                    .foregroundColor(sessionCloseAccent)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text("NEXT WINDOW")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.4)
                    .foregroundColor(DesignSystem.muted)
                Text(nextWindowText)
                    .font(DesignSystem.Typography.captionFont)
                    .foregroundColor(DesignSystem.text2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(DesignSystem.bg1)
        .overlay(Rectangle().stroke(DesignSystem.hairline, lineWidth: 1))
        .overlay(alignment: .topTrailing) {
            if liveTape.isLive {
                HStack(spacing: 4) {
                    DeskPulseDot(accent: DesignSystem.long, size: 5)
                    Text("LIVE")
                        .font(.system(size: 8, weight: .semibold, design: .monospaced))
                        .tracking(1.4)
                        .foregroundColor(DesignSystem.long)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(DesignSystem.long.opacity(0.10))
                .padding(6)
            }
        }
        .onReceive(timer) { now = $0 }
    }

    private var sessionCloseCountdown: String {
        let cal = Calendar(identifier: .gregorian)
        var components = cal.dateComponents(in: TimeZone(identifier: "America/New_York")!, from: now)
        components.hour = 16
        components.minute = 15
        components.second = 0
        guard let target = cal.date(from: components) else { return "—" }
        let interval = target.timeIntervalSince(now)
        if interval <= 0 { return "CLOSED" }
        let h = Int(interval) / 3600
        let m = (Int(interval) % 3600) / 60
        let s = Int(interval) % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }

    private var sessionCloseAccent: Color {
        let cal = Calendar(identifier: .gregorian)
        var components = cal.dateComponents(in: TimeZone(identifier: "America/New_York")!, from: now)
        components.hour = 16
        components.minute = 15
        components.second = 0
        guard let target = cal.date(from: components) else { return DesignSystem.muted }
        let interval = target.timeIntervalSince(now)
        if interval <= 0 { return DesignSystem.short }
        if interval < 600 { return DesignSystem.short }
        if interval < 1800 { return DesignSystem.amber }
        return DesignSystem.text
    }

    private var nextWindowText: String {
        let windows: [(String, Int, Int)] = [
            ("Open Drive", 9, 35),
            ("Morning", 9, 50),
            ("Lunch", 12, 20),
            ("Power Hour", 15, 10),
            ("Institutional", 15, 45)
        ]
        let cal = Calendar(identifier: .gregorian)
        var c = cal.dateComponents(in: TimeZone(identifier: "America/New_York")!, from: now)
        let curHour = c.hour ?? 0
        let curMin = c.minute ?? 0
        let curMins = curHour * 60 + curMin

        for (name, h, m) in windows {
            let target = h * 60 + m
            if target > curMins {
                let delta = target - curMins
                return "\(name) · \(delta)m"
            }
        }
        c.day = (c.day ?? 0) + 1
        return "Tomorrow · Open Drive"
    }
}

// MARK: Phone Session-Close Takeover (16:10-16:15 ET)

private struct PhoneHardExitTakeover: View {
    @ObservedObject var signalMonitor: SignalMonitor
    let state: VXXStrategyState
    let openRisk: (() -> Void)?

    @State private var now = Date()
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 16) {
            Text("SESSION CLOSE WINDOW")
                .font(DesignSystem.Typography.labelFont)
                .tracking(2.4)
                .foregroundColor(.black)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .background(DesignSystem.short)

            Text(countdown)
                .font(.system(size: 64, weight: .heavy, design: .monospaced))
                .foregroundColor(DesignSystem.short)
                .lineLimit(1)
                .minimumScaleFactor(0.5)

            Text("EXTENDED SESSION CLOSES AT 16:15 ET.")
                .font(DesignSystem.Typography.headlineFont)
                .foregroundColor(DesignSystem.text)
                .multilineTextAlignment(.center)

            if !signalMonitor.activeTrades.isEmpty {
                openPositionsBlock
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("RULES")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.6)
                    .foregroundColor(DesignSystem.amber)
                    .frame(maxWidth: .infinity, alignment: .leading)

                rule("01", "No fresh quote signals after 16:10.")
                rule("02", "Alert session closes at 16:15 ET.")
                rule("03", "After 16:15, stand down until the next session.")
            }
            .padding(12)
            .overlay(Rectangle().stroke(DesignSystem.hairline, lineWidth: 1))

            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onReceive(timer) { now = $0 }
    }

    private var countdown: String {
        let cal = Calendar(identifier: .gregorian)
        var components = cal.dateComponents(in: TimeZone(identifier: "America/New_York")!, from: now)
        components.hour = 16
        components.minute = 15
        components.second = 0
        guard let target = cal.date(from: components) else { return "—" }
        let interval = target.timeIntervalSince(now)
        if interval <= 0 { return "00:00" }
        let m = Int(interval) / 60
        let s = Int(interval) % 60
        return String(format: "%02d:%02d", m, s)
    }

    private var openPositionsBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("OPEN POSITIONS")
                    .font(DesignSystem.Typography.labelFont)
                    .tracking(1.4)
                    .foregroundColor(DesignSystem.amber)
                Spacer()
                Text(formattedNetPnL)
                    .font(DesignSystem.Typography.monospacedFont)
                    .foregroundColor(netPnL >= 0 ? DesignSystem.long : DesignSystem.short)
            }

            ForEach(signalMonitor.activeTrades) { trade in
                HStack {
                    Text(trade.symbol)
                        .font(DesignSystem.Typography.captionFont)
                        .foregroundColor(DesignSystem.text)
                    Spacer()
                    Text(String(format: "$%+.2f", trade.unrealizedPnL))
                        .font(DesignSystem.Typography.captionFont)
                        .foregroundColor(trade.unrealizedPnL >= 0 ? DesignSystem.long : DesignSystem.short)
                }
            }

            if let openRisk {
                Button(action: openRisk) {
                    Text("OPEN RISK")
                        .font(DesignSystem.Typography.labelFont)
                        .tracking(1.4)
                        .foregroundColor(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(DesignSystem.amber)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(DesignSystem.short.opacity(0.08))
        .overlay(Rectangle().stroke(DesignSystem.short, lineWidth: 1))
    }

    private var netPnL: Double {
        signalMonitor.activeTrades.reduce(0) { $0 + $1.unrealizedPnL }
    }

    private var formattedNetPnL: String {
        String(format: "$%+.2f", netPnL)
    }

    private func rule(_ index: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(index)
                .font(DesignSystem.Typography.labelFont)
                .tracking(1.2)
                .foregroundColor(DesignSystem.muted)
            Text(text)
                .font(DesignSystem.Typography.bodyFont)
                .foregroundColor(DesignSystem.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

// MARK: Phone Gate Detail Sheet

private struct PhoneGateDetailSheet: View {
    let gate: PhoneGate
    let state: VXXStrategyState
    let entry: MarketDataEntry?
    let openTape: (() -> Void)?

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            DesignSystem.bg.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(String(format: "GATE %02d", gate.rawValue))
                        .font(DesignSystem.Typography.labelFont)
                        .tracking(1.6)
                        .foregroundColor(DesignSystem.amber)
                    Spacer()
                    Button(action: { dismiss() }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(DesignSystem.text2)
                    }
                    .buttonStyle(.plain)
                }

                Text(gate.title)
                    .font(.system(size: 26, weight: .heavy, design: .default))
                    .foregroundColor(DesignSystem.text)

                bigNumber

                tierTable

                Text(gate.houseRule)
                    .font(DesignSystem.Typography.bodyFont)
                    .italic()
                    .foregroundColor(DesignSystem.amber)
                    .padding(.vertical, 8)

                Text(detail)
                    .font(DesignSystem.Typography.bodyFont)
                    .foregroundColor(DesignSystem.text2)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer()

                if let openTape {
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { openTape() }
                    } label: {
                        Text("EDIT TAPE")
                            .font(DesignSystem.Typography.labelFont)
                            .tracking(1.6)
                            .foregroundColor(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(DesignSystem.amber)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(20)
        }
    }

    @ViewBuilder
    private var bigNumber: some View {
        Text(numberText)
            .font(.system(size: 48, weight: .heavy, design: .monospaced))
            .foregroundColor(numberColor)
    }

    @ViewBuilder
    private var tierTable: some View {
        VStack(spacing: 1) {
            ForEach(tiers, id: \.label) { tier in
                HStack {
                    Text(tier.label)
                        .font(DesignSystem.Typography.captionFont)
                        .foregroundColor(tier.active ? .black : DesignSystem.text2)
                    Spacer()
                    Text(tier.range)
                        .font(DesignSystem.Typography.captionFont)
                        .foregroundColor(tier.active ? .black : DesignSystem.muted)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(tier.active ? tier.color : DesignSystem.panel)
            }
        }
        .overlay(Rectangle().stroke(DesignSystem.hairline, lineWidth: 1))
    }

    private var numberText: String {
        guard let entry else { return "—" }
        switch gate {
        case .volume:
            return "\(Int(entry.volumePercent))%"
        case .window:
            return entry.timeWindow.shortName
        case .ratio:
            return entry.instrument == .vxx ? String(format: "%.3f", entry.ratio) : "N/A"
        case .level:
            return entry.keyLevelConfirmed ? "YES" : "NO"
        case .pattern:
            return entry.patternConfirmed ? "YES" : "NO"
        }
    }

    private var numberColor: Color {
        switch gate {
        case .volume:
            return state.volumeStatus == .pass ? DesignSystem.long : DesignSystem.short
        case .window:
            return state.windowStatus == .pass ? DesignSystem.long : DesignSystem.short
        case .ratio:
            return state.ratioStatus == .pass ? DesignSystem.long : DesignSystem.short
        case .level:
            return state.levelStatus == .pass ? DesignSystem.long : DesignSystem.short
        case .pattern:
            return state.patternStatus == .pass ? DesignSystem.long : DesignSystem.short
        }
    }

    private var detail: String {
        switch gate {
        case .volume:       return state.volumeDetail
        case .window:       return state.windowDetail
        case .ratio:        return state.ratioDetail
        case .level:        return state.levelDetail
        case .pattern:      return state.patternDetail
        }
    }

    private struct Tier {
        let label: String
        let range: String
        let color: Color
        let active: Bool
    }

    private var tiers: [Tier] {
        switch gate {
        case .volume:
            let pct = entry?.volumePercent ?? 0
            return [
                Tier(label: "INSTITUTIONAL", range: "300%+",   color: DesignSystem.long,  active: pct >= 300),
                Tier(label: "STANDARD",      range: "200-299%",color: DesignSystem.amber, active: pct >= 200 && pct < 300),
                Tier(label: "BELOW",         range: "<200%",   color: DesignSystem.short, active: pct < 200)
            ]
        case .window:
            // Revised 2026-09-09 alongside TimeWindowInput.positionSizeMultiplier
            // -- this used to lump every non-anchor minute into one red
            // "OUTSIDE / no alert" row, which went stale the moment the
            // 2026-09-08 change made those windows alertable. Now mirrors the
            // real three-tier outcome: full size, capped size, or genuinely
            // closed (pre/after hours).
            let window = entry?.timeWindow
            return [
                Tier(label: "MORNING",       range: "9:50-10:15 · 100% size", color: DesignSystem.long,  active: window == .morning),
                Tier(label: "POWER",         range: "3:10-3:25 · 100% size",  color: DesignSystem.long,  active: window == .powerHour),
                Tier(label: "INSTITUTIONAL", range: "3:45-4:10 · 100% size",  color: DesignSystem.long,  active: window == .institutional),
                Tier(label: "LUNCH",         range: "12:20-12:40 · 50% size", color: DesignSystem.amber, active: window == .lunch),
                Tier(label: "OFF-ANCHOR",    range: "other open hours · 35% size", color: DesignSystem.amber, active: window == .open || window == .afternoonFlex || window == .close),
                Tier(label: "24x5 / GTH",    range: "7:30-9:25 & 8:15p-7:30a · 25% size", color: DesignSystem.vwap, active: window == .morningGTH || window == .overnightGTH),
                Tier(label: "CLOSED",        range: "pre/after hours · no alert", color: DesignSystem.short, active: window == .preMarket || window == .afterHours)
            ]
        case .ratio:
            let r = entry?.ratio ?? 0
            return [
                Tier(label: "PREMIUM FADE", range: "1.60+",     color: DesignSystem.long,  active: r >= 1.60),
                Tier(label: "STRONG FADE",  range: "1.55-1.60", color: DesignSystem.long,  active: r >= 1.55 && r < 1.60),
                Tier(label: "NORMAL FADE",  range: "1.45-1.55", color: DesignSystem.amber, active: r >= 1.45 && r < 1.55),
                Tier(label: "WEAK FADE",    range: "1.35-1.45", color: DesignSystem.short, active: r >= 1.35 && r < 1.45),
                Tier(label: "NO FADE",      range: "<1.35",     color: DesignSystem.short, active: r < 1.35)
            ]
        case .level:
            let confirmed = entry?.keyLevelConfirmed ?? false
            return [
                Tier(label: "CONFIRMED", range: "VWAP / SMA / round / break", color: DesignSystem.long,  active: confirmed),
                Tier(label: "MISSING",   range: "no anchor",                  color: DesignSystem.short, active: !confirmed)
            ]
        case .pattern:
            let confirmed = entry?.patternConfirmed ?? false
            return [
                Tier(label: "REJECTION", range: "candle confirmed", color: DesignSystem.long,  active: confirmed),
                Tier(label: "WAITING",   range: "no clean signal",  color: DesignSystem.amber, active: !confirmed)
            ]
        }
    }
}

// MARK: - VXX Options Chain Sheet
//
// Live Schwab VXX options chain viewer launched directly from the right rail
// under SECOND READ and TRADE JOURNAL. Highlights OptionSelector's audited
// fade-put pick and lets you copy a ready-to-paste ThinkOrSwim limit ticket
// for the suggested contract or any row in the chain.

private struct VXXChainSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let initialSymbol: String
    let entry: MarketDataEntry?

    @State private var activeSymbol: String = "VXX"
    @State private var chain: OptionsChain?
    @State private var suggestion: ContractSuggestion?
    @State private var errorMessage: String?
    @State private var sessionBanner: String?
    @State private var isLoading = false
    @State private var selectedSide: OptionType = .put
    @State private var selectedExpiration: String = "ALL"
    @State private var qualifiedOnly: Bool = false
    @State private var copiedContractID: UUID?

    init(initialSymbol: String = "VXX", entry: MarketDataEntry?) {
        self.initialSymbol = initialSymbol
        self.entry = entry
        _activeSymbol = State(initialValue: initialSymbol)
    }

    private enum ContractFit {
        case bestPick
        case pass
        case reject(String)
    }

    private func fit(for c: OptionContract) -> ContractFit {
        if suggestion?.contract.strike == c.strike
            && suggestion?.contract.expiration == c.expiration
            && suggestion?.contract.type == c.type {
            return .bestPick
        }
        let dte = OptionSelector.daysUntil(c.expiration, now: Date())
        let spread = max(c.ask - c.bid, 0)
        let mid = c.midPrice
        let maxAllowedSpread = max(OptionSelector.gthMaxSpreadAbsolute, mid * OptionSelector.docFallbackMaxSpreadPercent)
        let absDelta = abs(c.delta)

        if dte < OptionSelector.docFallbackDTEMin || dte > OptionSelector.docFallbackDTEMax {
            return .reject("DTE")
        }
        if c.ask <= 0 || c.ask * 100 > budget {
            return .reject("BUDGET")
        }
        if mid <= 0 || spread > maxAllowedSpread {
            return .reject("SPREAD")
        }
        if absDelta < OptionSelector.docFallbackDeltaMin || absDelta > OptionSelector.docFallbackDeltaMax {
            return .reject("Δ OUT")
        }
        return .pass
    }

    private var budget: Double {
        let ratio = entry?.ratio ?? 0
        let tier = ratio >= StrategySpec.minimumRatioForEntry
            ? StrategySpec.tier(forRatio: ratio)
            : StrategySpec.tier(forRatio: StrategySpec.minimumRatioForEntry)
        let mult = entry?.timeWindow.positionSizeMultiplier ?? 1.0
        return max(Double(tier.maxPositionDollars) * max(mult, 0.25), 250)
    }

    private var activeContracts: [OptionContract] {
        guard let chain else { return [] }
        let raw = selectedSide == .put ? chain.puts : chain.calls
        let byExp = selectedExpiration == "ALL"
            ? raw
            : raw.filter { Self.expKey($0.expiration) == selectedExpiration }
        let filtered: [OptionContract]
        if qualifiedOnly {
            filtered = byExp.filter {
                switch fit(for: $0) {
                case .bestPick, .pass: return true
                case .reject: return false
                }
            }
        } else {
            filtered = byExp
        }
        return filtered.sorted { lhs, rhs in
            if lhs.expiration != rhs.expiration { return lhs.expiration < rhs.expiration }
            return lhs.strike < rhs.strike
        }
    }

    private var expirationKeys: [String] {
        guard let chain else { return [] }
        let raw = selectedSide == .put ? chain.puts : chain.calls
        let uniqueDates = Array(Set(raw.map(\.expiration))).sorted()
        return uniqueDates.map(Self.expKey)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(DesignSystem.hairline).frame(height: 1)

            if let sessionBanner {
                HStack(spacing: 8) {
                    Circle().fill(DesignSystem.amber).frame(width: 6, height: 6)
                    Text(sessionBanner)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(DesignSystem.amber)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(DesignSystem.amber.opacity(0.08))
                Rectangle().fill(DesignSystem.hairline).frame(height: 1)
            }

            if let suggestion {
                suggestedContractBar(suggestion)
                Rectangle().fill(DesignSystem.hairline).frame(height: 1)
            }

            filterBar
            Rectangle().fill(DesignSystem.hairline).frame(height: 1)

            if isLoading && chain == nil {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("FETCHING LIVE SCHWAB VXX CHAIN...")
                        .font(DesignSystem.Typography.labelFont)
                        .tracking(1.2)
                        .foregroundColor(DesignSystem.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage, chain == nil {
                VStack(alignment: .leading, spacing: 10) {
                    Text("CHAIN UNAVAILABLE")
                        .font(DesignSystem.Typography.labelFont)
                        .tracking(1.4)
                        .foregroundColor(DesignSystem.short)
                    Text(errorMessage)
                        .font(.system(size: 12.5, weight: .regular, design: .monospaced))
                        .foregroundColor(DesignSystem.text2)
                        .textSelection(.enabled)
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                tableHeader
                Rectangle().fill(DesignSystem.hairline).frame(height: 1)

                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(activeContracts) { contract in
                            contractRow(contract)
                            Rectangle().fill(DesignSystem.hairline).frame(height: 1)
                        }
                    }
                }
            }
        }
        .background(DesignSystem.bg)
        .task {
            await loadChain()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("\(activeSymbol) OPTIONS CHAIN")
                .font(DesignSystem.Typography.labelFont)
                .tracking(1.6)
                .foregroundColor(DesignSystem.amber)

            HStack(spacing: 2) {
                ForEach(["VXX", "SPY"], id: \.self) { sym in
                    let isSelected = activeSymbol == sym
                    Button {
                        guard activeSymbol != sym else { return }
                        activeSymbol = sym
                        selectedExpiration = "ALL"
                        chain = nil
                        suggestion = nil
                        Task { await loadChain() }
                    } label: {
                        Text(sym)
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(isSelected ? .black : DesignSystem.muted)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(isSelected ? DesignSystem.amber : DesignSystem.bg)
                            .overlay(Rectangle().stroke(isSelected ? Color.clear : DesignSystem.hairline, lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            if let underlying = chain?.underlyingPrice, underlying > 0 {
                Text(String(format: "%@ $%.2f", activeSymbol, underlying))
                    .font(DesignSystem.Typography.captionFont)
                    .foregroundColor(DesignSystem.text)
            }

            if let chain {
                Text("\(chain.puts.count) PUTS · \(chain.calls.count) CALLS")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(DesignSystem.muted)
            }

            Spacer()

            Button {
                Task { await loadChain() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .semibold))
                    Text(isLoading ? "LOADING" : "REFRESH")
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
            .disabled(isLoading)

            #if os(macOS)
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(DesignSystem.text2)
                    .frame(width: 28, height: 28)
                    .background(DesignSystem.bg)
                    .overlay(Rectangle().stroke(DesignSystem.hairline, lineWidth: 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            #endif
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(DesignSystem.bg1)
    }

    private func suggestedContractBar(_ pick: ContractSuggestion) -> some View {
        let isCopied = copiedContractID == pick.contract.id
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("SUGGESTED FADE PUT")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .tracking(1.2)
                        .foregroundColor(DesignSystem.amber)
                    if pick.isDocFallback {
                        Text("1-10D FALLBACK")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundColor(.black)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(DesignSystem.amber)
                    }
                }
                Text(String(
                    format: "$%.0f PUT (%@) · %dd · Δ %.2f · ASK $%.2f × %d = $%.0f",
                    pick.contract.strike,
                    pick.tosOptionSymbol,
                    pick.daysToExpiration,
                    pick.contract.delta,
                    pick.contract.ask,
                    pick.contractCount,
                    pick.estimatedCost
                ))
                .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                .foregroundColor(DesignSystem.text)

                Text(String(
                    format: "WHY THIS ONE: closest to 0.55 Δ (%.2f) · %.1f%% spread ($%.2f) · %dd DTE · fits $%.0f budget",
                    abs(pick.contract.delta),
                    pick.spreadPercent * 100,
                    pick.spread,
                    pick.daysToExpiration,
                    budget
                ))
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundColor(DesignSystem.text2)
            }

            Spacer()

            Button {
                copyTicket(pick.tosOrderTicket, contractID: pick.contract.id)
            } label: {
                Text(isCopied ? "COPIED TOS ORDER" : "COPY TOS ORDER")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .tracking(0.8)
                    .foregroundColor(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(isCopied ? DesignSystem.long : DesignSystem.amber)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(pick.tosOrderTicket)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(DesignSystem.amber.opacity(0.06))
    }

    private var filterBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                sideButton(.put, label: "PUTS (FADE)")
                sideButton(.call, label: "CALLS")
            }

            Button {
                qualifiedOnly.toggle()
            } label: {
                Text("QUALIFIED ONLY")
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundColor(qualifiedOnly ? .black : DesignSystem.long)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(qualifiedOnly ? DesignSystem.long : DesignSystem.bg)
                    .overlay(Rectangle().stroke(qualifiedOnly ? Color.clear : DesignSystem.long.opacity(0.5), lineWidth: 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Rectangle().fill(DesignSystem.hairline).frame(width: 1, height: 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    expButton("ALL", label: "ALL EXP")
                    ForEach(expirationKeys, id: \.self) { key in
                        expButton(key, label: key)
                    }
                }
            }

            Spacer(minLength: 4)

            Text("CLICK ANY ROW TO COPY TOS ORDER")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(DesignSystem.faint)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(DesignSystem.bg1)
    }

    private func sideButton(_ side: OptionType, label: String) -> some View {
        let active = selectedSide == side
        return Button {
            selectedSide = side
            selectedExpiration = "ALL"
        } label: {
            Text(label)
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundColor(active ? .black : DesignSystem.text2)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(active ? DesignSystem.amber : DesignSystem.bg)
                .overlay(Rectangle().stroke(active ? Color.clear : DesignSystem.hairline, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func expButton(_ key: String, label: String) -> some View {
        let active = selectedExpiration == key
        return Button {
            selectedExpiration = key
        } label: {
            Text(label)
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundColor(active ? .black : DesignSystem.muted)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(active ? DesignSystem.vwap : DesignSystem.bg)
                .overlay(Rectangle().stroke(active ? Color.clear : DesignSystem.hairline, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var tableHeader: some View {
        HStack(spacing: 0) {
            colHeader("STRIKE", width: 82, align: .leading)
            colHeader("EXP", width: 92, align: .leading)
            colHeader("BID", width: 70, align: .trailing)
            colHeader("ASK", width: 70, align: .trailing)
            colHeader("SPRD", width: 64, align: .trailing)
            colHeader("DELTA", width: 70, align: .trailing)
            colHeader("VOL", width: 72, align: .trailing)
            colHeader("OI", width: 64, align: .trailing)
            colHeader("IV", width: 54, align: .trailing)
            colHeader("FIT", width: 78, align: .trailing)
            Spacer(minLength: 8)
            colHeader("TICKET", width: 82, align: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(DesignSystem.bg)
    }

    private func colHeader(_ title: String, width: CGFloat, align: Alignment) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .tracking(1.0)
            .foregroundColor(DesignSystem.muted)
            .frame(width: width, alignment: align)
    }

    private func contractRow(_ c: OptionContract) -> some View {
        let isPick = suggestion?.contract.strike == c.strike
            && suggestion?.contract.expiration == c.expiration
            && suggestion?.contract.type == c.type
        let isCopied = copiedContractID == c.id
        let dte = OptionSelector.daysUntil(c.expiration, now: Date())
        let spread = max(c.ask - c.bid, 0)
        let spreadPct = c.ask > 0 ? (spread / c.ask) * 100 : 0
        let count = c.ask > 0 ? max(1, Int(floor(budget / (c.ask * 100)))) : 1
        let tempSuggestion = ContractSuggestion(
            contract: c,
            contractCount: count,
            estimatedCost: c.ask * 100 * Double(count),
            spread: spread,
            spreadPercent: spreadPct,
            daysToExpiration: dte,
            isDocFallback: false
        )

        return Button {
            copyTicket(tempSuggestion.tosOrderTicket, contractID: c.id)
        } label: {
            HStack(spacing: 0) {
                HStack(spacing: 5) {
                    if isPick {
                        Rectangle().fill(DesignSystem.amber).frame(width: 3, height: 14)
                    }
                    Text(String(format: "$%.1f", c.strike))
                        .foregroundColor(isPick ? DesignSystem.amber : DesignSystem.text)
                }
                .frame(width: 82, alignment: .leading)

                Text("\(Self.expShort(c.expiration)) (\(dte)d)")
                    .foregroundColor(DesignSystem.text2)
                    .frame(width: 92, alignment: .leading)

                Text(String(format: "%.2f", c.bid))
                    .foregroundColor(DesignSystem.text2)
                    .frame(width: 70, alignment: .trailing)

                Text(String(format: "%.2f", c.ask))
                    .foregroundColor(DesignSystem.text)
                    .frame(width: 70, alignment: .trailing)

                Text(String(format: "%.1f%%", spreadPct))
                    .foregroundColor(spreadPct <= 10 ? DesignSystem.long : DesignSystem.short)
                    .frame(width: 64, alignment: .trailing)

                Text(String(format: "%.2f", c.delta))
                    .foregroundColor(abs(c.delta) >= 0.45 && abs(c.delta) <= 0.60 ? DesignSystem.long : DesignSystem.text2)
                    .frame(width: 70, alignment: .trailing)

                Text("\(c.volume)")
                    .foregroundColor(c.volume >= 100 ? DesignSystem.text : DesignSystem.muted)
                    .frame(width: 72, alignment: .trailing)

                Text("\(c.openInterest)")
                    .foregroundColor(c.openInterest >= 100 ? DesignSystem.text2 : DesignSystem.muted)
                    .frame(width: 64, alignment: .trailing)

                Text(String(format: "%.0f%%", c.impliedVolatility))
                    .foregroundColor(DesignSystem.muted)
                    .frame(width: 54, alignment: .trailing)

                fitBadge(for: c)
                    .frame(width: 78, alignment: .trailing)

                Spacer(minLength: 8)

                Text(isCopied ? "COPIED" : "BUY ×\(count)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(isCopied ? .black : (isPick ? DesignSystem.amber : DesignSystem.muted))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(isCopied ? DesignSystem.long : Color.clear)
                    .frame(width: 82, alignment: .trailing)
            }
            .font(.system(size: 12, weight: isPick ? .bold : .regular, design: .monospaced))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(isPick ? DesignSystem.amber.opacity(0.08) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func fitBadge(for c: OptionContract) -> some View {
        switch fit(for: c) {
        case .bestPick:
            Text("★ BUY")
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundColor(.black)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(DesignSystem.amber)
        case .pass:
            Text("PASS")
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundColor(DesignSystem.long)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .overlay(Rectangle().stroke(DesignSystem.long.opacity(0.5), lineWidth: 1))
        case .reject(let reason):
            Text(reason)
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundColor(DesignSystem.faint)
        }
    }

    @MainActor
    private func loadChain() async {
        isLoading = true
        errorMessage = nil
        sessionBanner = nil

        let availability = OptionSelector.chainAvailability(symbol: activeSymbol)
        if case .closedFrozenChain(let reason) = availability {
            sessionBanner = reason
        } else if case .liveExtendedGTH(let note) = availability {
            sessionBanner = note
        }

        do {
            let fetched = try await SchwabService.shared.fetchOptionsChain(activeSymbol)
            chain = fetched
            suggestion = OptionSelector.suggestWithFallback(
                side: selectedSide,
                chain: fetched,
                budget: budget,
                isExtendedGTH: availability.isExtendedGTH
            )
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func copyTicket(_ text: String, contractID: UUID) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
        copiedContractID = contractID
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if copiedContractID == contractID {
                copiedContractID = nil
            }
        }
    }

    private static let expKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M/d"
        f.timeZone = StrategySpec.easternTimeZone
        return f
    }()

    private static func expKey(_ date: Date) -> String {
        "\(expKeyFormatter.string(from: date)) (\(OptionSelector.daysUntil(date, now: Date()))d)"
    }

    private static func expShort(_ date: Date) -> String {
        expKeyFormatter.string(from: date)
    }
}
