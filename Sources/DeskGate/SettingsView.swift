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

    var codexAppURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex")
    }

    func copySlashHooksCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("/hooks", forType: .string)
    }

    /// Launches Terminal with an interactive `codex` session and copies `/hooks` to the clipboard
    /// so the user can approve DeskGate's hooks in one step without needing Automation permissions.
    func openCodexCLIForApproval() {
        copySlashHooksCommand()
        DeskGateConfig.ensureDirectories()
        let scriptURL = DeskGateConfig.configDir.appendingPathComponent("approve-codex.command")
        let script = """
        #!/bin/zsh
        clear
        echo "╔══════════════════════════════════════════════════════════╗"
        echo "║  DeskGate · Approve Codex Hooks (one-time setup)        ║"
        echo "╚══════════════════════════════════════════════════════════╝"
        echo ""
        echo "  '/hooks' has been copied to your clipboard."
        echo "  1. Paste (⌘V) or type /hooks in Codex and press Enter"
        echo "  2. Approve DeskGate's PreToolUse and Stop hooks"
        echo "  3. Press Ctrl+C when done — DeskGate updates automatically"
        echo ""
        export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH"
        if command -v codex >/dev/null 2>&1; then
          exec codex
        else
          echo "Codex CLI ('codex') was not found on PATH."
          echo "Open the Codex desktop app → Settings → Hooks to approve DeskGate."
          read -k 1 "?Press any key to close..."
        fi
        """
        if let scriptData = script.data(using: .utf8),
           SecureFileIO.writePrivateFile(scriptData, to: scriptURL, permissions: 0o700) {
            NSWorkspace.shared.open(scriptURL)
        } else {
            // Fallback: reveal hooks.json so user can inspect
            revealPath("\(FileManager.default.homeDirectoryForCurrentUser.path)/.codex/hooks.json")
        }
    }

    func openCodexApp() {
        copySlashHooksCommand()
        guard let url = codexAppURL else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: nil)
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

// MARK: - macOS 26+ Liquid Glass Control Helpers

private extension View {
    @ViewBuilder
    func liquidGlassPrimaryButton(tint: Color? = nil) -> some View {
        if #available(macOS 26.0, *) {
            if let tint = tint {
                self
                    .buttonStyle(.glassProminent)
                    .tint(tint)
                    .buttonBorderShape(.capsule)
            } else {
                self
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.capsule)
            }
        } else {
            if let tint = tint {
                self
                    .buttonStyle(.borderedProminent)
                    .tint(tint)
                    .buttonBorderShape(.capsule)
            } else {
                self
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
            }
        }
    }

    @ViewBuilder
    func liquidGlassSecondaryButton() -> some View {
        if #available(macOS 26.0, *) {
            self
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
        } else {
            self
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
        }
    }

    @ViewBuilder
    func softScrollEdgeIfAvailable() -> some View {
        if #available(macOS 26.0, *) {
            self.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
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

    private var selectionBinding: Binding<SettingsTab?> {
        Binding(
            get: { selectedTab },
            set: { newValue in
                if let tab = newValue {
                    selectedTab = tab
                    store.refreshRuntimeData()
                }
            }
        )
    }

    private var hasPendingApproval: Bool {
        store.hooks.contains(where: \.needsApproval)
    }

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            List(selection: selectionBinding) {
                Section {
                    ForEach(SettingsTab.allCases) { tab in
                        HStack(spacing: 9) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(selectedTab == tab ? Color.white : Color.accentColor)
                                .frame(width: 18)

                            Text(tab.rawValue)
                                .font(.system(size: 13, weight: .medium))
                                .lineLimit(1)

                            Spacer(minLength: 4)

                            if tab == .agents {
                                if hasPendingApproval {
                                    Circle()
                                        .fill(selectedTab == tab ? Color.white : Color.orange)
                                        .frame(width: 7, height: 7)
                                } else if store.hookedAgentCount > 0 {
                                    Text("\(store.hookedAgentCount)")
                                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                                        .foregroundStyle(selectedTab == tab ? Color.white.opacity(0.85) : .secondary)
                                }
                            }
                        }
                        .padding(.vertical, 3)
                        .tag(tab)
                    }
                } header: {
                    sidebarIdentityHeader
                        .textCase(nil)
                        .padding(.bottom, 6)
                }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                sidebarStatusFooter
            }
            .frame(minWidth: 218)
            .navigationSplitViewColumnWidth(min: 218, ideal: 228, max: 256)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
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
                .padding(.horizontal, 24)
                .padding(.top, 10)
                .padding(.bottom, 22)
            }
            .softScrollEdgeIfAvailable()
            .navigationTitle(selectedTab.rawValue)
            .toolbar {
                detailToolbarContent
            }
        }
        .frame(minWidth: 780, idealWidth: 860, minHeight: 560, idealHeight: 630)
    }

    // MARK: Sidebar Identity & Footer

    private var sidebarIdentityHeader: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.16, green: 0.17, blue: 0.21), Color(red: 0.07, green: 0.08, blue: 0.10)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
                    )
                    .shadow(color: .black.opacity(0.16), radius: 3, y: 1.5)
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 1) {
                Text("DeskGate")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Text("Desktop Control Gate")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.top, 2)
    }

    private var sidebarStatusFooter: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(hasPendingApproval || store.hookedAgentCount == 0 ? Color.orange : Color.green)
                .frame(width: 7, height: 7)
            Text(hookSummaryLabel)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var hookSummaryLabel: String {
        let ready = store.hooks.filter { $0.isHooked && !$0.needsApproval }
        let pending = store.hooks.filter(\.needsApproval)
        if ready.isEmpty && pending.isEmpty { return "Setup required" }
        if !pending.isEmpty {
            let pendingNames = pending.map(\.name).joined(separator: ", ")
            return "\(ready.count) hooked · \(pendingNames) pending"
        }
        let names = ready.map { info -> String in
            if info.id == "gemini" { return "Gemini" }
            if info.id == "claude" { return "Claude" }
            return info.name
        }
        return "\(names.joined(separator: " · ")) hooked"
    }

    // MARK: Native Liquid Glass Toolbar

    @ToolbarContentBuilder
    private var detailToolbarContent: some ToolbarContent {
        switch selectedTab {
        case .general:
            ToolbarItem(placement: .primaryAction) {
                Button {
                    store.testHUD()
                } label: {
                    Label("Test HUD", systemImage: "play.fill")
                        .labelStyle(.titleAndIcon)
                        .padding(.horizontal, 6)
                }
            }

        case .timing:
            ToolbarItem(placement: .primaryAction) {
                Button {
                    store.resetDefaults()
                } label: {
                    Text("Reset Defaults")
                        .padding(.horizontal, 6)
                }
            }

        case .agents:
            ToolbarItemGroup(placement: .primaryAction) {
                if let msg = store.installFeedback {
                    Text(msg)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 6)
                }

                Button {
                    store.refreshRuntimeData()
                } label: {
                    Text("Verify Hooks")
                        .padding(.horizontal, 6)
                }

                Button {
                    store.installCLIAndHooks()
                } label: {
                    Text("Install CLI & Hooks")
                        .padding(.horizontal, 8)
                }
                .liquidGlassPrimaryButton()
            }

        case .activity:
            ToolbarItem(placement: .principal) {
                Picker("Filter", selection: $activityFilter) {
                    ForEach(ActivityFilter.allCases) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 280)
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    store.clearLog()
                } label: {
                    Text("Clear")
                        .padding(.horizontal, 8)
                }
            }
        }
    }
}

// MARK: - Grouped Card Helpers

private struct GroupedSectionCard<Content: View>: View {
    var title: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title = title {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 12)
            }
            VStack(spacing: 0) {
                content()
            }
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.68))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.075), lineWidth: 0.5)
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
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 10)
            trailing()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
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
                    .padding(.horizontal, 11)
                    .padding(.vertical, 4)
                    .frame(minWidth: 62)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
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
        HStack(spacing: 6) {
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
                .padding(.horizontal, 10)
                .frame(height: 25)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
                )
            }

            if store.config.snoozePresets.count < 4 {
                Button {
                    showAddPopover = true
                } label: {
                    Text("+ Add")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 10)
                        .frame(height: 25)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.accentColor.opacity(0.12))
                        )
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showAddPopover, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Add Snooze Preset")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            ForEach(candidatePresets.filter { !store.config.snoozePresets.contains($0) }, id: \.self) { secs in
                                Button {
                                    store.addSnoozePreset(secs)
                                    showAddPopover = false
                                } label: {
                                    Text(formatDurationShort(secs))
                                        .padding(.horizontal, 4)
                                }
                                .liquidGlassSecondaryButton()
                                .controlSize(.regular)
                            }
                        }
                    }
                    .padding(14)
                }
            }
        }
    }
}

// MARK: - Codex Approval Helper Popover

private struct CodexApprovalPopoverView: View {
    @ObservedObject var store: SettingsStore
    @State private var copiedFeedback = false

    private var isApproved: Bool {
        guard let codex = store.hooks.first(where: { $0.id == "codex" }) else { return false }
        return codex.isHooked && !codex.needsApproval
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                AgentGlyphView(agentName: "Codex", isDarkSurface: false)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Approve DeskGate in Codex")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("One-time security confirmation")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            if isApproved {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.green)
                    Text("Codex hooks are approved and active.")
                        .font(.system(size: 12, weight: .medium))
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.green.opacity(0.11))
                )
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(alignment: .center, spacing: 8) {
                        stepBadge("1")
                        Text("Open Codex and run")
                            .font(.system(size: 12))
                            .foregroundStyle(.primary)

                        Text("/hooks")
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.primary.opacity(0.09))
                            )

                        Button {
                            store.copySlashHooksCommand()
                            copiedFeedback = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                                copiedFeedback = false
                            }
                        } label: {
                            Text(copiedFeedback ? "Copied ✓" : "Copy")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(copiedFeedback ? Color.green : Color.accentColor)
                        }
                        .buttonStyle(.plain)
                    }

                    HStack(alignment: .top, spacing: 8) {
                        stepBadge("2")
                        Text("Approve DeskGate's **PreToolUse** and **Stop** entries")
                            .font(.system(size: 12))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        store.openCodexCLIForApproval()
                    } label: {
                        Text("Open Codex CLI")
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 6)
                    }
                    .liquidGlassPrimaryButton()
                    .controlSize(.regular)

                    if store.codexAppURL != nil {
                        Button {
                            store.openCodexApp()
                        } label: {
                            Text("Open Codex App")
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, 6)
                        }
                        .liquidGlassSecondaryButton()
                        .controlSize(.regular)
                    }
                }

                Divider()
                    .opacity(0.5)

                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 6, height: 6)
                    Text("Waiting for approval — refreshes automatically")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .frame(width: 360)
    }

    private func stepBadge(_ num: String) -> some View {
        Text(num)
            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(.secondary)
            .frame(width: 18, height: 18)
            .background(
                Circle()
                    .fill(Color.primary.opacity(0.09))
            )
    }
}

// MARK: - Tab 1: General

private struct GeneralTabView: View {
    @ObservedObject var store: SettingsStore
    @State private var showCodexApprovalPopover = false

    private var needsInitialInstall: Bool {
        store.hooks.allSatisfy { !$0.isHooked }
    }

    private var codexNeedsApproval: Bool {
        store.hooks.contains { $0.id == "codex" && $0.needsApproval }
    }

    var body: some View {
        // First-run onboarding card (auto-hides once hooked & approved)
        if needsInitialInstall {
            GroupedSectionCard {
                HStack(spacing: 13) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color.accentColor.opacity(0.14))
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    .frame(width: 38, height: 38)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Finish setup")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text("Install the desk-gate CLI and connect Codex, Gemini, and Claude Code hooks")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        store.installCLIAndHooks()
                    } label: {
                        Text("Install CLI & Hooks")
                            .padding(.horizontal, 6)
                    }
                    .liquidGlassPrimaryButton()
                    .controlSize(.regular)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
        } else if codexNeedsApproval {
            GroupedSectionCard {
                HStack(spacing: 13) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color.orange.opacity(0.15))
                        Image(systemName: "exclamationmark.shield.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Color.orange)
                    }
                    .frame(width: 38, height: 38)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Approve DeskGate in Codex")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text("One-time Codex /hooks approval needed before DeskGate can gate Codex turns")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        showCodexApprovalPopover = true
                    } label: {
                        Text("Approve…")
                            .padding(.horizontal, 6)
                    }
                    .liquidGlassPrimaryButton(tint: .orange)
                    .controlSize(.regular)
                    .popover(isPresented: $showCodexApprovalPopover, arrowEdge: .bottom) {
                        CodexApprovalPopoverView(store: store)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
        }

        // Hero Master Protection Card
        GroupedSectionCard {
            HStack(spacing: 13) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.accentColor.opacity(0.14))
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
                .frame(width: 38, height: 38)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Enable desktop gating")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("Warn and wait before Codex, Gemini, or Claude sends mouse or keyboard input")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: $store.config.enabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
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

            Divider().padding(.leading, 16)

            StepperControlRow(
                title: "Countdown duration",
                subtitle: "Auto-approves after countdown unless you snooze or deny",
                value: $store.config.countdownSeconds,
                range: 1...60
            )

            Divider().padding(.leading, 16)

            SettingsRow(title: "Retry-in presets") {
                SnoozePresetChipsEditor(store: store)
            }

            Divider().padding(.leading, 16)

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

            Divider().padding(.leading, 16)

            SettingsRow(
                title: "Show HUD on all displays",
                subtitle: "Mirror prompts, active control pill, and toasts across every connected screen"
            ) {
                Toggle("", isOn: $store.config.showOnAllDisplays)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }

            Divider().padding(.leading, 16)

            SettingsRow(title: "Show active control pill") {
                Toggle("", isOn: $store.config.showActiveIndicator)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }

            Divider().padding(.leading, 16)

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
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.accentColor.opacity(0.18), Color.indigo.opacity(0.10), Color.purple.opacity(0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )

                    // Mini translucent menu bar
                    Rectangle()
                        .fill(Color.white.opacity(0.45))
                        .frame(height: 6)

                    // Indicator graphic
                    switch position {
                    case .notch, .topCenter:
                        UnevenRoundedRectangle(
                            topLeadingRadius: 0,
                            bottomLeadingRadius: 5.5,
                            bottomTrailingRadius: 5.5,
                            topTrailingRadius: 0
                        )
                        .fill(Color.black)
                        .frame(width: 28, height: 11)

                    case .topRight:
                        VStack {
                            HStack {
                                Spacer()
                                Capsule(style: .continuous)
                                    .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.32))
                                    .frame(width: 20, height: 8)
                            }
                            .padding(.top, 10)
                            .padding(.trailing, 5)
                            Spacer()
                        }

                    case .bottomRight:
                        VStack {
                            Spacer()
                            HStack {
                                Spacer()
                                Capsule(style: .continuous)
                                    .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.32))
                                    .frame(width: 20, height: 8)
                            }
                            .padding(.bottom, 5)
                            .padding(.trailing, 5)
                        }
                    }
                }
                .frame(width: 72, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            isSelected ? Color.accentColor : Color.primary.opacity(0.12),
                            lineWidth: isSelected ? 1.8 : 0.6
                        )
                )
                .shadow(color: isSelected ? Color.accentColor.opacity(0.20) : .clear, radius: 4, y: 1)

                Text(position.displayName)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    .lineLimit(1)
            }
            .frame(width: 88)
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

            Divider().padding(.leading, 16)

            StepperControlRow(
                title: "Ask Every Time timeout",
                subtitle: "Denies politely if you do not respond (10–300s)",
                value: $store.config.manualTimeoutSeconds,
                range: 10...300,
                step: 10
            )

            Divider().padding(.leading, 16)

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

            Divider().padding(.leading, 16)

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

            Divider().padding(.leading, 16)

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
                            .font(.system(size: 11.5))
                            .padding(.horizontal, 3)
                    }
                    .liquidGlassSecondaryButton()
                    .controlSize(.regular)
                }
            }

            Divider().padding(.leading, 16)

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
                            .font(.system(size: 11.5))
                            .padding(.horizontal, 3)
                    }
                    .liquidGlassSecondaryButton()
                    .controlSize(.regular)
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
    @State private var showCodexApprovalPopover = false

    private let readOnlyTags = ["snapshot", "list-windows", "screenshot", "find", "get", "is", "status"]

    var body: some View {
        GroupedSectionCard(title: "Connected agents") {
            ForEach(Array(store.hooks.enumerated()), id: \.element.id) { idx, hook in
                if idx > 0 {
                    Divider().padding(.leading, 16)
                }
                HStack(spacing: 11) {
                    AgentGlyphView(agentName: hook.name, isDarkSurface: false)

                    let shortPath = hook.configPath.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(hook.name)
                            .font(.system(size: 13, weight: .semibold))
                        Text(hook.needsApproval ? "Needs one-time /hooks approval · \(shortPath)" : "\(hook.subtitle) · \(shortPath)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(hook.needsApproval ? Color.orange : Color.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    if hook.needsApproval {
                        Button {
                            showCodexApprovalPopover = true
                        } label: {
                            Text("Approve…")
                                .padding(.horizontal, 6)
                        }
                        .liquidGlassPrimaryButton(tint: .orange)
                        .controlSize(.regular)
                        .popover(isPresented: $showCodexApprovalPopover, arrowEdge: .bottom) {
                            CodexApprovalPopoverView(store: store)
                        }
                    } else {
                        let statusColor: Color = hook.isHooked ? Color.green : Color.orange
                        let statusText: String = hook.isHooked ? "Hooked" : "Not set"
                        HStack(spacing: 5) {
                            Circle()
                                .fill(statusColor)
                                .frame(width: 6, height: 6)
                            Text(statusText)
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(statusColor)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(
                            Capsule(style: .continuous)
                                .fill(statusColor.opacity(0.12))
                        )
                    }

                    Button {
                        store.revealPath(hook.configPath)
                    } label: {
                        Text("Inspect")
                            .padding(.horizontal, 5)
                    }
                    .liquidGlassSecondaryButton()
                    .controlSize(.regular)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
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
                        Divider().padding(.leading, 16)
                    }
                    let age = max(0, Int(Date().timeIntervalSince1970 - lease.grantedAt))
                    HStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(Color.accentColor.opacity(0.12))
                            Image(systemName: "cursorarrow.click")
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

            Divider().padding(.leading, 16)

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

            Divider().padding(.leading, 16)

            VStack(alignment: .leading, spacing: 8) {
                Text("Silent headless commands (no cursor/focus steal)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)

                HStack(spacing: 6) {
                    ForEach(readOnlyTags, id: \.self) { tag in
                        Text(tag)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.primary.opacity(0.06))
                            )
                    }
                    Spacer()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider().padding(.leading, 16)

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
                        Divider().padding(.leading, 16)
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
        case .allowed: return "cursorarrow.click"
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
