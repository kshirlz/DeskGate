import AppKit
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "General"
    case timing = "Timing & Snooze"
    case agents = "Agents & Hooks"
    case activity = "Activity Log"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .timing: return "clock"
        case .agents: return "cpu"
        case .activity: return "list.bullet"
        }
    }
}

enum ActivityFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case allowed = "Allowed"
    case snoozed = "Snoozed"
    case denied = "Denied"

    var id: String { rawValue }
}

final class SettingsStore: ObservableObject {
    @Published var config: DeskGateConfig {
        didSet {
            guard !isSyncing else { return }
            let clamped = config.clamped()
            if clamped != config {
                isSyncing = true
                config = clamped
                isSyncing = false
            }
            config.save()
        }
    }

    @Published var hooks: [AgentHookInfo] = []
    @Published var activeLeases: [DesktopLease] = []
    @Published var logEntries: [ActivityLogEntry] = []
    @Published var logFileSize: String = ""
    @Published var copiedRuleFeedback: Bool = false
    @Published var installFeedback: String? = nil

    private var isSyncing = false
    private var refreshTimer: Timer?

    init() {
        self.config = DeskGateConfig.load()
        refreshRuntimeData()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.refreshRuntimeData()
        }
    }

    deinit {
        refreshTimer?.invalidate()
    }

    func refreshRuntimeData() {
        hooks = HookInspector.inspectAll()
        activeLeases = LeaseManager.activeLeases()
        logEntries = ActivityLogStore.load(limit: 120)
        logFileSize = ActivityLogStore.fileSizeDescription()
    }

    var hookedAgentCount: Int {
        hooks.filter(\.isHooked).count
    }

    func resetDefaults() {
        config = DeskGateConfig()
    }

    func addSnoozePreset(_ seconds: Int) {
        var next = config.snoozePresets
        guard !next.contains(seconds), next.count < 4 else { return }
        next.append(seconds)
        next.sort()
        config.snoozePresets = next
    }

    func removeSnoozePreset(_ seconds: Int) {
        guard config.snoozePresets.count > 1 else { return }
        config.snoozePresets = config.snoozePresets.filter { $0 != seconds }
    }

    func stopLease(_ lease: DesktopLease) {
        LeaseManager.revokeLease(sessionId: lease.sessionId)
        _ = LeaseManager.spawnDetached(arguments: [
            "_toast",
            "--agent", lease.agentName,
            "--kind", "stopped",
            "--message", "Stopped \(lease.agentName) control"
        ])
        refreshRuntimeData()
    }

    func clearLog() {
        ActivityLogStore.clear()
        refreshRuntimeData()
    }

    func playSound(_ name: String) {
        HUDPlacement.playSound(name, enabled: true)
    }

    func testHUD() {
        _ = LeaseManager.spawnDetached(arguments: ["test"])
    }

    func revealConfigInFinder() {
        DeskGateConfig.ensureDirectories()
        if !FileManager.default.fileExists(atPath: DeskGateConfig.configFile.path) {
            config.save()
        }
        NSWorkspace.shared.activateFileViewerSelecting([DeskGateConfig.configFile])
    }

    func revealLogInFinder() {
        DeskGateConfig.ensureDirectories()
        if !FileManager.default.fileExists(atPath: DeskGateConfig.logFile.path) {
            try? "".write(to: DeskGateConfig.logFile, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.activateFileViewerSelecting([DeskGateConfig.logFile])
    }

    func revealPath(_ path: String) {
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }

    func copyGlobalRule() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(HookInspector.globalAgentRuleSnippet, forType: .string)
        copiedRuleFeedback = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            self?.copiedRuleFeedback = false
        }
    }

    func installCLIAndHooks() {
        let msg = HookInspector.installCLIAndHooks()
        refreshRuntimeData()
        installFeedback = msg
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            self?.installFeedback = nil
        }
    }
}

// MARK: - Root Settings Window View

struct DeskGateSettingsView: View {
    @StateObject private var store = SettingsStore()
    @State private var selectedTab: SettingsTab
    @State private var activityFilter: ActivityFilter = .all

    init(initialTab: SettingsTab = .general) {
        _selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 214)

            Divider()

            VStack(spacing: 0) {
                toolbar
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        switch selectedTab {
                        case .general:
                            GeneralTabView(store: store)
                        case .timing:
                            TimingTabView(store: store)
                        case .agents:
                            AgentsTabView(store: store)
                        case .activity:
                            ActivityTabView(store: store, filter: $activityFilter)
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 16)
                }
                .background(Color(nsColor: .windowBackgroundColor))
            }
        }
        .frame(minWidth: 760, idealWidth: 836, minHeight: 560, idealHeight: 610)
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // App Identity Header
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.14, green: 0.15, blue: 0.18), Color(red: 0.08, green: 0.09, blue: 0.11)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .shadow(color: .black.opacity(0.18), radius: 3, y: 1.5)
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 1) {
                    Text("DeskGate")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("Desktop Control Gate")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 38)
            .padding(.bottom, 16)

            // Navigation Rows
            VStack(spacing: 2) {
                ForEach(SettingsTab.allCases) { tab in
                    let isSelected = selectedTab == tab
                    Button {
                        selectedTab = tab
                        store.refreshRuntimeData()
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(isSelected ? .white : Color.accentColor)
                                .frame(width: 16)

                            Text(tab.rawValue)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(isSelected ? .white : .primary)

                            Spacer()

                            if tab == .agents && store.hookedAgentCount > 0 {
                                Text("\(store.hookedAgentCount)")
                                    .font(.system(size: 11).monospacedDigit())
                                    .foregroundStyle(isSelected ? Color.white.opacity(0.85) : .secondary)
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isSelected ? Color.accentColor : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)

            Spacer()

            // Connected Status Footer
            Divider()
                .padding(.horizontal, 12)

            HStack(spacing: 7) {
                Circle()
                    .fill(store.hookedAgentCount > 0 ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text(hookSummaryLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .background(VisualEffectBackdrop(material: .sidebar))
    }

    private var hookSummaryLabel: String {
        let names = store.hooks.filter(\.isHooked).map { info -> String in
            if info.id == "gemini" { return "Gemini" }
            if info.id == "claude" { return "Claude" }
            return info.name
        }
        if names.isEmpty { return "No agents hooked" }
        return "\(names.joined(separator: " · ")) hooked"
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack {
            Text(selectedTab.rawValue)
                .font(.system(size: 15, weight: .semibold))

            Spacer()

            switch selectedTab {
            case .general:
                Button {
                    store.testHUD()
                } label: {
                    Label("Test HUD", systemImage: "play.fill")
                        .font(.system(size: 12, weight: .medium))
                }
                .controlSize(.regular)

            case .timing:
                Button("Reset Defaults") {
                    store.resetDefaults()
                }
                .controlSize(.regular)

            case .agents:
                HStack(spacing: 8) {
                    if let msg = store.installFeedback {
                        Text(msg)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.green)
                    }
                    Button("Verify Hooks") {
                        store.refreshRuntimeData()
                    }
                    .controlSize(.regular)

                    Button("Install CLI & Hooks") {
                        store.installCLIAndHooks()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                }

            case .activity:
                HStack(spacing: 10) {
                    Picker("Filter", selection: $activityFilter) {
                        ForEach(ActivityFilter.allCases) { f in
                            Text(f.rawValue).tag(f)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 248)

                    Button("Clear") {
                        store.clearLog()
                    }
                    .controlSize(.regular)
                }
            }
        }
        .padding(.horizontal, 22)
        .frame(height: 48)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
    }
}

// MARK: - Grouped Card Helpers

private struct GroupedSectionCard<Content: View>: View {
    var title: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title = title {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 10)
            }
            VStack(spacing: 0) {
                content()
            }
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
        }
    }
}

private struct SettingsRow<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                if let subtitle = subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

private struct StepperControlRow: View {
    let title: String
    let subtitle: String?
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step: Int = 1
    var formatter: (Int) -> String = { "\($0) sec" }

    var body: some View {
        SettingsRow(title: title, subtitle: subtitle) {
            HStack(spacing: 8) {
                Text(formatter(value))
                    .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .frame(minWidth: 58)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
                Stepper("", value: $value, in: range, step: step)
                    .labelsHidden()
            }
        }
    }
}

private struct SnoozePresetChipsEditor: View {
    @ObservedObject var store: SettingsStore
    @State private var showAddPopover = false

    private let candidatePresets = [15, 30, 45, 60, 90, 120, 180, 300]

    var body: some View {
        HStack(spacing: 5) {
            ForEach(store.config.snoozePresets, id: \.self) { secs in
                HStack(spacing: 4) {
                    Text(formatDurationShort(secs))
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    if store.config.snoozePresets.count > 1 {
                        Button {
                            store.removeSnoozePreset(secs)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9)
                .frame(height: 23)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )
            }

            if store.config.snoozePresets.count < 4 {
                Button {
                    showAddPopover = true
                } label: {
                    Text("+ Add")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 9)
                        .frame(height: 23)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.accentColor.opacity(0.12))
                        )
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showAddPopover, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Add Snooze Preset")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            ForEach(candidatePresets.filter { !store.config.snoozePresets.contains($0) }, id: \.self) { secs in
                                Button(formatDurationShort(secs)) {
                                    store.addSnoozePreset(secs)
                                    showAddPopover = false
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                    .padding(12)
                }
            }
        }
    }
}

// MARK: - Tab 1: General

private struct GeneralTabView: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        // Hero Master Protection Card
        GroupedSectionCard {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.accentColor.opacity(0.12))
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
                .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Enable desktop gating")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("Warn and wait before Codex or Gemini sends mouse or keyboard input")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: $store.config.enabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }

        // Approval Section
        GroupedSectionCard(title: "Approval") {
            SettingsRow(title: "When an agent requests control") {
                Picker("Mode", selection: $store.config.mode) {
                    Text("Auto-Countdown").tag(GateMode.countdown)
                    Text("Ask Every Time").tag(GateMode.manual)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 230)
            }

            Divider().padding(.leading, 14)

            StepperControlRow(
                title: "Countdown duration",
                subtitle: "Auto-approves after countdown unless you snooze or deny",
                value: $store.config.countdownSeconds,
                range: 1...60
            )

            Divider().padding(.leading, 14)

            SettingsRow(title: "Retry-in presets") {
                SnoozePresetChipsEditor(store: store)
            }

            Divider().padding(.leading, 14)

            SettingsRow(
                title: "Also gate headless background actions",
                subtitle: "Prompt even when agent-desktop acts silently without taking cursor focus"
            ) {
                Toggle("", isOn: $store.config.gateHeadless)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
        }

        // HUD & Feedback Section
        GroupedSectionCard(title: "HUD & feedback") {
            SettingsRow(
                title: "HUD style & placement",
                subtitle: "Fuses into MacBook notch; floats on external displays"
            ) {
                HStack(spacing: 10) {
                    ForEach(HUDPosition.pickerCases, id: \.self) { pos in
                        PositionTileButton(
                            position: pos,
                            isSelected: store.config.position == pos || (pos == .notch && store.config.position == .topCenter)
                        ) {
                            store.config.position = pos
                        }
                    }
                }
            }

            Divider().padding(.leading, 14)

            SettingsRow(title: "Show active control pill") {
                Toggle("", isOn: $store.config.showActiveIndicator)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }

            Divider().padding(.leading, 14)

            SettingsRow(title: "Completion toast & sound") {
                HStack(spacing: 10) {
                    Picker("Sound", selection: $store.config.doneSound) {
                        ForEach(DeskGateConfig.availableSounds, id: \.self) { sound in
                            Text(sound).tag(sound)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 96)
                    .onChange(of: store.config.doneSound) { _, newVal in
                        store.playSound(newVal)
                    }

                    Toggle("", isOn: $store.config.showDoneToast)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            }
        }

        // Footer
        HStack {
            Text("Changes apply immediately · ~/.config/desk-gate/config.json")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            Spacer()
            Button("Reveal in Finder") {
                store.revealConfigInFinder()
            }
            .buttonStyle(.link)
            .font(.system(size: 11, weight: .medium))
        }
        .padding(.horizontal, 4)
    }
}

private struct PositionTileButton: View {
    let position: HUDPosition
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.accentColor.opacity(0.14), Color.purple.opacity(0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )

                    // Mini menu bar
                    Rectangle()
                        .fill(Color.white.opacity(0.65))
                        .frame(height: 6)

                    // Indicator graphic
                    switch position {
                    case .notch, .topCenter:
                        UnevenRoundedRectangle(
                            topLeadingRadius: 0,
                            bottomLeadingRadius: 5,
                            bottomTrailingRadius: 5,
                            topTrailingRadius: 0
                        )
                        .fill(Color.black)
                        .frame(width: 24, height: 10)

                    case .topRight:
                        VStack {
                            HStack {
                                Spacer()
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.32))
                                    .frame(width: 18, height: 8)
                            }
                            .padding(.top, 10)
                            .padding(.trailing, 4)
                            Spacer()
                        }

                    case .bottomRight:
                        VStack {
                            Spacer()
                            HStack {
                                Spacer()
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.32))
                                    .frame(width: 18, height: 8)
                            }
                            .padding(.bottom, 4)
                            .padding(.trailing, 4)
                        }
                    }
                }
                .frame(width: 64, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(
                            isSelected ? Color.accentColor : Color.primary.opacity(0.14),
                            lineWidth: isSelected ? 1.6 : 0.8
                        )
                )
                .shadow(color: isSelected ? Color.accentColor.opacity(0.18) : .clear, radius: 3)

                Text(position.displayName)
                    .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    .lineLimit(1)
            }
            .frame(width: 74)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Tab 2: Timing & Snooze

private struct TimingTabView: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        GroupedSectionCard(title: "Timeouts & leases") {
            StepperControlRow(
                title: "Auto-countdown duration",
                subtitle: "Seconds before auto-approval (1–60s)",
                value: $store.config.countdownSeconds,
                range: 1...60
            )

            Divider().padding(.leading, 14)

            StepperControlRow(
                title: "Ask Every Time timeout",
                subtitle: "Denies politely if you do not respond (10–300s)",
                value: $store.config.manualTimeoutSeconds,
                range: 10...300,
                step: 10
            )

            Divider().padding(.leading, 14)

            StepperControlRow(
                title: "Active lease idle expiry",
                subtitle: "Releases control automatically if an agent stops sending actions",
                value: $store.config.leaseIdleTimeoutSeconds,
                range: 15...600,
                step: 15
            )
        }

        GroupedSectionCard(title: "Snooze (“Retry in…”)") {
            SettingsRow(
                title: "Quick snooze presets",
                subtitle: "Up to 4 presets shown inside the Dynamic Notch strip"
            ) {
                SnoozePresetChipsEditor(store: store)
            }

            Divider().padding(.leading, 14)

            StepperControlRow(
                title: "Maximum total snooze wait",
                subtitle: "Politely denies the tool call if snoozed past this limit",
                value: $store.config.maxSnoozeTotalSeconds,
                range: 30...540,
                step: 30,
                formatter: formatDurationVerbose
            )
        }

        GroupedSectionCard(title: "Audio cues") {
            SettingsRow(title: "Play macOS sound alerts") {
                Toggle("", isOn: $store.config.soundEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }

            Divider().padding(.leading, 14)

            SettingsRow(title: "Request alert sound") {
                HStack(spacing: 7) {
                    Picker("Request Sound", selection: $store.config.requestSound) {
                        ForEach(DeskGateConfig.availableSounds, id: \.self) { sound in
                            Text(sound).tag(sound)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 108)

                    Button {
                        store.playSound(store.config.requestSound)
                    } label: {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            Divider().padding(.leading, 14)

            SettingsRow(title: "Completion chime") {
                HStack(spacing: 7) {
                    Picker("Completion Sound", selection: $store.config.doneSound) {
                        ForEach(DeskGateConfig.availableSounds, id: \.self) { sound in
                            Text(sound).tag(sound)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 108)

                    Button {
                        store.playSound(store.config.doneSound)
                    } label: {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }

        HStack {
            Text("Snooze always re-expands into a fresh countdown before acting")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            Spacer()
            Button("Test Sounds") {
                store.playSound(store.config.requestSound)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                    store.playSound(store.config.doneSound)
                }
            }
            .buttonStyle(.link)
            .font(.system(size: 11, weight: .medium))
        }
        .padding(.horizontal, 4)
    }
}

// MARK: - Tab 3: Agents & Hooks

private struct AgentsTabView: View {
    @ObservedObject var store: SettingsStore

    private let readOnlyTags = ["snapshot", "list-windows", "screenshot", "find", "get", "is", "status"]

    var body: some View {
        GroupedSectionCard(title: "Connected agents") {
            ForEach(Array(store.hooks.enumerated()), id: \.element.id) { idx, hook in
                if idx > 0 {
                    Divider().padding(.leading, 14)
                }
                HStack(spacing: 11) {
                    AgentGlyphView(agentName: hook.name, isDarkSurface: false)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(hook.name)
                            .font(.system(size: 13, weight: .semibold))
                        Text("\(hook.subtitle) · \(hook.configPath.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~"))")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    HStack(spacing: 5) {
                        Circle()
                            .fill(hook.isHooked ? Color.green : Color.orange)
                            .frame(width: 6, height: 6)
                        Text(hook.isHooked ? "Hooked" : "Not set")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(hook.isHooked ? Color.green : Color.orange)
                    .padding(.horizontal, 9)
                    .frame(height: 22)
                    .background(
                        Capsule(style: .continuous)
                            .fill((hook.isHooked ? Color.green : Color.orange).opacity(0.12))
                    )

                    Button("Inspect") {
                        store.revealPath(hook.configPath)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
            }
        }

        GroupedSectionCard(title: "Active desktop leases") {
            if store.activeLeases.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.shield")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("No agent currently holds desktop control")
                            .font(.system(size: 13))
                        Text("Active sessions appear here with instant one-click Stop")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            } else {
                ForEach(Array(store.activeLeases.enumerated()), id: \.element.sessionId) { idx, lease in
                    if idx > 0 {
                        Divider().padding(.leading, 14)
                    }
                    let age = max(0, Int(Date().timeIntervalSince1970 - lease.grantedAt))
                    HStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(Color.accentColor.opacity(0.12))
                            Image(systemName: "cursorarrow.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.accentColor)
                        }
                        .frame(width: 26, height: 26)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(lease.agentName) · Active \(age)s")
                                .font(.system(size: 13, weight: .medium))
                            Text("\(HumanActionFormatter.describe(actionSummary: lease.reason, toolLabel: "agent-desktop")) · Expires after \(lease.idleTimeoutSeconds)s idle")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        CapsuleActionButton(title: "Stop", tone: .glassDestructive, compact: true) {
                            store.stopLease(lease)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                }
            }
        }

        GroupedSectionCard(title: "Tool classification & coordination") {
            SettingsRow(
                title: "Exclusive single-agent headed control",
                subtitle: "Queues other agents until the active agent finishes; handoffs revoke prior leases"
            ) {
                Toggle("", isOn: $store.config.exclusiveControl)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }

            Divider().padding(.leading, 14)

            SettingsRow(
                title: "Allow headless background actions silently",
                subtitle: "Only prompt when an agent takes mouse/window focus (--headed or Computer Use)"
            ) {
                Toggle("", isOn: Binding(
                    get: { !store.config.gateHeadless },
                    set: { store.config.gateHeadless = !$0 }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
            }

            Divider().padding(.leading, 14)

            VStack(alignment: .leading, spacing: 8) {
                Text("Silent headless commands (no cursor/focus steal)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)

                HStack(spacing: 6) {
                    ForEach(readOnlyTags, id: \.self) { tag in
                        Text(tag)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(Color.primary.opacity(0.06))
                            )
                    }
                    Spacer()
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().padding(.leading, 14)

            SettingsRow(
                title: "Always gate physical cursor & focus actions",
                subtitle: "Codex Computer Use, --headed, focus-window, mouse-click, drag, launch --activate"
            ) {
                Label("Protected", systemImage: "checkmark.shield")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }

        HStack {
            Text("Binary · ~/.local/bin/desk-gate")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            Spacer()
            Button(store.copiedRuleFeedback ? "Copied ✓" : "Copy Global Agent Rule") {
                store.copyGlobalRule()
            }
            .buttonStyle(.link)
            .font(.system(size: 11, weight: .medium))
        }
        .padding(.horizontal, 4)
    }
}

// MARK: - Tab 4: Activity Log

private struct ActivityTabView: View {
    @ObservedObject var store: SettingsStore
    @Binding var filter: ActivityFilter

    private var filteredEntries: [ActivityLogEntry] {
        switch filter {
        case .all:
            return store.logEntries
        case .allowed:
            return store.logEntries.filter { $0.category == .allowed || $0.category == .released }
        case .snoozed:
            return store.logEntries.filter { $0.category == .snoozed }
        case .denied:
            return store.logEntries.filter { $0.category == .denied || $0.category == .stopped }
        }
    }

    var body: some View {
        GroupedSectionCard(title: "Recent activity") {
            if filteredEntries.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 20))
                        .foregroundStyle(.tertiary)
                    Text("No matching activity yet")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("Desktop control requests, snoozes, stops, and handbacks appear here.")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
            } else {
                ForEach(Array(filteredEntries.prefix(40).enumerated()), id: \.element.id) { idx, entry in
                    if idx > 0 {
                        Divider().padding(.leading, 14)
                    }
                    HStack(spacing: 11) {
                        Text(entry.timeString)
                            .font(.system(size: 11, design: .monospaced).monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .frame(width: 56, alignment: .leading)

                        Image(systemName: symbolName(for: entry.category))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(symbolColor(for: entry.category))
                            .frame(width: 16)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.title)
                                .font(.system(size: 13))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(entry.subtitle)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)

                        Text(entry.badge)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(badgeTextColor(for: entry.category))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(badgeFillColor(for: entry.category))
                            )
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                }
            }
        }

        HStack {
            Text("~/.config/desk-gate/events.log · \(store.logFileSize) · Auto-trimmed at 128 KB")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            Spacer()
            Button("Reveal in Finder") {
                store.revealLogInFinder()
            }
            .buttonStyle(.link)
            .font(.system(size: 11, weight: .medium))
        }
        .padding(.horizontal, 4)
    }

    private func symbolName(for cat: ActivityCategory) -> String {
        switch cat {
        case .released: return "checkmark.circle.fill"
        case .allowed: return "cursorarrow.fill"
        case .snoozed: return "pause.circle"
        case .stopped: return "hand.raised.fill"
        case .denied: return "xmark.circle"
        case .silent: return "eye"
        }
    }

    private func symbolColor(for cat: ActivityCategory) -> Color {
        switch cat {
        case .released: return .green
        case .allowed: return .accentColor
        case .snoozed, .stopped: return .orange
        case .denied: return .red
        case .silent: return .secondary
        }
    }

    private func badgeTextColor(for cat: ActivityCategory) -> Color {
        switch cat {
        case .allowed: return .accentColor
        case .snoozed, .stopped: return .orange
        case .denied: return .red
        case .released, .silent: return .secondary
        }
    }

    private func badgeFillColor(for cat: ActivityCategory) -> Color {
        switch cat {
        case .allowed: return Color.accentColor.opacity(0.12)
        case .snoozed, .stopped: return Color.orange.opacity(0.12)
        case .denied: return Color.red.opacity(0.10)
        case .released, .silent: return Color.primary.opacity(0.06)
        }
    }
}
