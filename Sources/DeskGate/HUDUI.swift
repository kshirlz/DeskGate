import AppKit
import Foundation
import SwiftUI

// MARK: - Non-activating floating panel (never steals keyboard focus)

final class NonActivatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect, isHardwareNotch: Bool) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        self.isFloatingPanel = true
        // Sit just above the menu bar when fused to the hardware notch so it merges with the bezel.
        if isHardwareNotch {
            self.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        } else {
            self.level = .statusBar
        }
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false // Shadows are drawn by the SwiftUI shape/container for crisp concave fillets
        self.hidesOnDeactivate = false
        self.ignoresMouseEvents = false
        self.isMovableByWindowBackground = !isHardwareNotch
    }
}

// MARK: - Placement & Hardware Notch Geometry

enum HUDPlacement {
    /// Extra transparent inset around non-notch content so SwiftUI drop shadows are never clipped.
    static let shadowPadH: CGFloat = 24
    static let shadowPadBottom: CGFloat = 26
    static let shadowPadTopFloating: CGFloat = 14

    static func targetScreen() -> NSScreen? {
        let mouseLoc = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) }) {
            return screen
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    static func targetScreens(showOnAllDisplays: Bool) -> [NSScreen] {
        if showOnAllDisplays, !NSScreen.screens.isEmpty {
            return NSScreen.screens
        }
        if let single = targetScreen() {
            return [single]
        }
        return []
    }

    static func hardwareNotchSize(for screen: NSScreen) -> NSSize? {
        guard screen.safeAreaInsets.top > 0,
              let left = screen.auxiliaryTopLeftArea,
              let right = screen.auxiliaryTopRightArea else {
            return nil
        }
        let width = max(160, screen.frame.width - left.width - right.width)
        let menuBarH = max(0, screen.frame.maxY - screen.visibleFrame.maxY)
        let height = max(32, max(screen.safeAreaInsets.top, menuBarH))
        return NSSize(width: width, height: height)
    }

    static func surfaceStyle(for position: HUDPosition, screen: NSScreen?) -> HUDSurfaceStyle {
        switch position {
        case .notch:
            if let screen = screen, let notch = hardwareNotchSize(for: screen) {
                return .hardwareNotch(notchWidth: notch.width, notchHeight: notch.height)
            }
            return .floatingIsland
        case .topCenter:
            return .floatingIsland
        case .topRight, .bottomRight:
            return .cornerGlass
        }
    }

    /// Computes the window frame (including shadow padding) for a given logical HUD content size.
    static func panelFrame(for contentSize: NSSize, position: HUDPosition, style: HUDSurfaceStyle, screen: NSScreen?) -> NSRect {
        guard let screen = screen else {
            return NSRect(x: 100, y: 100, width: contentSize.width, height: contentSize.height)
        }
        let full = screen.frame
        let vis = screen.visibleFrame

        switch style {
        case .hardwareNotch:
            let winW = contentSize.width + shadowPadH * 2
            let winH = contentSize.height + shadowPadBottom
            let x = full.midX - winW / 2
            // Flush against the physical top of the display (top of hardware notch)
            let y = full.maxY - winH
            return NSRect(x: round(x), y: round(y), width: round(winW), height: round(winH))

        case .floatingIsland:
            let winW = contentSize.width + shadowPadH * 2
            let winH = contentSize.height + shadowPadTopFloating + shadowPadBottom
            let x = vis.midX - winW / 2
            // Floats 8px below the menu bar on external / non-notch displays
            let y = vis.maxY - 8 - contentSize.height - shadowPadBottom
            return NSRect(x: round(x), y: round(y), width: round(winW), height: round(winH))

        case .cornerGlass:
            let margin: CGFloat = 16
            let winW = contentSize.width + shadowPadH * 2
            let winH = contentSize.height + shadowPadTopFloating + shadowPadBottom
            switch position {
            case .bottomRight:
                let x = vis.maxX - margin - contentSize.width - shadowPadH
                let y = vis.minY + margin - shadowPadBottom
                return NSRect(x: round(x), y: round(y), width: round(winW), height: round(winH))
            default:
                let x = vis.maxX - margin - contentSize.width - shadowPadH
                let y = vis.maxY - margin - contentSize.height - shadowPadBottom
                return NSRect(x: round(x), y: round(y), width: round(winW), height: round(winH))
            }
        }
    }

    static func playSound(_ name: String, enabled: Bool) {
        guard enabled, !name.isEmpty, name.lowercased() != "none" else { return }
        if let sound = NSSound(named: NSSound.Name(name)) {
            sound.play()
        }
    }

    static func screenDiagnostics() -> [String] {
        var lines: [String] = []
        for (i, screen) in NSScreen.screens.enumerated() {
            let name = screen.localizedName
            let size = "\(Int(screen.frame.width))x\(Int(screen.frame.height))"
            if let notch = hardwareNotchSize(for: screen) {
                lines.append("Display \(i + 1) (\(name)): \(size) — Hardware Notch detected (\(Int(notch.width))x\(Int(notch.height))pt)")
            } else {
                lines.append("Display \(i + 1) (\(name)): \(size) — No notch (uses floating black island fallback)")
            }
        }
        return lines
    }
}

/// Wraps a SwiftUI HUD view inside the exact shadow padding frame so shadows render cleanly
/// while hardware-notch views stay flush with the top edge of the panel.
private struct PaddedHUDHost<Content: View>: View {
    let contentSize: NSSize
    let style: HUDSurfaceStyle
    @ViewBuilder let content: () -> Content

    var body: some View {
        let topPad: CGFloat = style.isHardwareNotch ? 0 : HUDPlacement.shadowPadTopFloating
        VStack(spacing: 0) {
            content()
                .frame(width: contentSize.width, height: contentSize.height)
                .padding(.top, topPad)
                .padding(.bottom, HUDPlacement.shadowPadBottom)
                .padding(.horizontal, HUDPlacement.shadowPadH)
        }
        .background(Color.clear)
    }
}

// MARK: - HUD Runner Entrypoints

enum HUDRunner {
    static func promptForControl(
        sessionId: String,
        agentName: String,
        toolLabel: String,
        actionSummary: String,
        conflictNote: String?,
        queuedBehind: DesktopLease? = nil,
        config: DeskGateConfig
    ) -> GateOutcome {
        guard NSScreen.screens.first != nil else {
            if config.mode == .countdown {
                Thread.sleep(forTimeInterval: TimeInterval(config.countdownSeconds))
                return .allow
            }
            return .deny("No active macOS display available for manual approval.")
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let startPhase: RequestHUDModel.Phase = queuedBehind.map { .queued(activeAgent: $0.agentName) } ?? .prompt
        let controller = RequestHUDController(
            sessionId: sessionId,
            agentName: agentName,
            toolLabel: toolLabel,
            actionSummary: actionSummary,
            conflictNote: conflictNote,
            config: config,
            initialPhase: startPhase,
            queuedBehindSessionId: queuedBehind?.sessionId
        )
        return controller.runModal()
    }

    static func runActivePill(sessionId: String, agentName: String) {
        guard NSScreen.screens.first != nil else { return }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let controller = ActivePillController(sessionId: sessionId, agentName: agentName)
        controller.run()
    }

    static func runDoneToast(agentName: String, message: String, kind: ToastKind = .done) {
        guard NSScreen.screens.first != nil else { return }
        let config = DeskGateConfig.load()
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if kind == .done {
            HUDPlacement.playSound(config.doneSound, enabled: config.soundEnabled)
        }
        if !config.showDoneToast {
            Thread.sleep(forTimeInterval: 0.7)
            return
        }
        let controller = ToastController(
            agentName: agentName,
            message: message,
            kind: kind,
            position: config.position,
            showOnAllDisplays: config.showOnAllDisplays
        )
        controller.run()
    }

    static func runSettingsWindow(initialTab: SettingsTab = .general) {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let controller = SettingsWindowController(initialTab: initialTab)
        controller.showAndRun()
    }

    /// Non-destructive UI inspection preview runner for CLI & agent testing.
    static func runPreview(
        state: String,
        agentName: String,
        reason: String?,
        positionOverride: HUDPosition?,
        durationOverride: Double?,
        silent: Bool = false
    ) {
        guard NSScreen.screens.first != nil else {
            fputs("No active macOS display available for UI preview.\n", stderr)
            return
        }

        var cfg = DeskGateConfig.load()
        if let pos = positionOverride {
            cfg.position = pos
        }
        if silent {
            cfg.soundEnabled = false
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        switch state.lowercased() {
        case "prompt", "countdown":
            cfg.mode = .countdown
            if let d = durationOverride { cfg.countdownSeconds = max(1, Int(ceil(d))) }
            let controller = RequestHUDController(
                agentName: agentName,
                toolLabel: "agent-desktop",
                actionSummary: reason ?? "agent-desktop click @s1:e4",
                conflictNote: nil,
                config: cfg,
                previewOnly: true
            )
            _ = controller.runModal()

        case "manual", "ask":
            cfg.mode = .manual
            let controller = RequestHUDController(
                agentName: agentName,
                toolLabel: "agent-desktop",
                actionSummary: reason ?? "agent-desktop type \"Quarterly review\"",
                conflictNote: nil,
                config: cfg,
                previewOnly: true,
                autoDismissAfter: durationOverride
            )
            _ = controller.runModal()

        case "queued", "conflict":
            let other = agentName.lowercased().contains("codex") ? "Gemini" : "Codex"
            let controller = RequestHUDController(
                sessionId: "preview-queued",
                agentName: agentName,
                toolLabel: "agent-desktop",
                actionSummary: reason ?? "agent-desktop --headed type \"Quarterly review\"",
                conflictNote: nil,
                config: cfg,
                initialPhase: .queued(activeAgent: other),
                previewOnly: true,
                autoDismissAfter: durationOverride
            )
            _ = controller.runModal()

        case "snooze", "snoozed", "paused":
            let controller = RequestHUDController(
                agentName: agentName,
                toolLabel: "agent-desktop",
                actionSummary: reason ?? "agent-desktop click @s1:e4",
                conflictNote: nil,
                config: cfg,
                initialPhase: .snoozed,
                initialSnoozeSeconds: 28,
                previewOnly: true,
                autoDismissAfter: durationOverride
            )
            _ = controller.runModal()

        case "active", "pill":
            let controller = ActivePillController(
                sessionId: "preview-session",
                agentName: agentName,
                positionOverride: cfg.position,
                previewDuration: durationOverride ?? 5.0
            )
            controller.run()

        case "done":
            if cfg.soundEnabled {
                HUDPlacement.playSound(cfg.doneSound, enabled: true)
            }
            let controller = ToastController(
                agentName: agentName,
                message: "\(agentName) finished · Desktop is yours",
                kind: .done,
                position: cfg.position,
                showOnAllDisplays: cfg.showOnAllDisplays,
                duration: durationOverride ?? 2.6
            )
            controller.run()

        case "stopped", "revoked":
            let controller = ToastController(
                agentName: agentName,
                message: "Stopped \(agentName) control",
                kind: .stopped,
                position: cfg.position,
                showOnAllDisplays: cfg.showOnAllDisplays,
                duration: durationOverride ?? 2.6
            )
            controller.run()

        default:
            fputs("Unknown preview state: \(state). Use: prompt, manual, conflict, snooze, active, done, stopped, tour\n", stderr)
        }
    }
}

// MARK: - 1. Request & Snooze HUD Controller

private final class RequestHUDController: NSObject {
    private struct DisplayHUD {
        let screen: NSScreen
        let style: HUDSurfaceStyle
        let panel: NonActivatingPanel
    }

    private let sessionId: String
    private let agentName: String
    private let toolLabel: String
    private let actionSummary: String
    private let conflictNote: String?
    private let config: DeskGateConfig
    private let targetScreens: [NSScreen]
    private let primaryStyle: HUDSurfaceStyle
    private let initialPhase: RequestHUDModel.Phase
    private let initialSnoozeSeconds: Double
    private let previewOnly: Bool
    private let autoDismissAfter: Double?
    private var queuedBehindSessionId: String?

    private var model: RequestHUDModel!
    private var displays: [DisplayHUD] = []
    private var timer: Timer?
    private var elapsedPreviewSeconds: Double = 0
    private var elapsedQueueSeconds: Double = 0
    private var queuePollCounter: Int = 0
    private var totalSnoozedSeconds: Double = 0
    private var outcome: GateOutcome = .deny("Cancelled")

    init(
        sessionId: String = "preview",
        agentName: String,
        toolLabel: String,
        actionSummary: String,
        conflictNote: String?,
        config: DeskGateConfig,
        initialPhase: RequestHUDModel.Phase = .prompt,
        initialSnoozeSeconds: Double = 30,
        queuedBehindSessionId: String? = nil,
        previewOnly: Bool = false,
        autoDismissAfter: Double? = nil
    ) {
        self.sessionId = sessionId
        self.agentName = agentName
        self.toolLabel = toolLabel
        self.actionSummary = actionSummary
        self.conflictNote = conflictNote
        self.config = config
        self.initialPhase = initialPhase
        self.initialSnoozeSeconds = initialSnoozeSeconds
        self.queuedBehindSessionId = queuedBehindSessionId
        self.previewOnly = previewOnly
        self.autoDismissAfter = autoDismissAfter
        let screens = HUDPlacement.targetScreens(showOnAllDisplays: config.showOnAllDisplays)
        self.targetScreens = screens
        self.primaryStyle = HUDPlacement.surfaceStyle(for: config.position, screen: screens.first)
        super.init()
    }

    private func initialPromptSeconds() -> Double {
        switch config.mode {
        case .countdown: return Double(config.countdownSeconds)
        case .manual: return Double(config.manualTimeoutSeconds)
        }
    }

    private func contentSize(for phase: RequestHUDModel.Phase, style: HUDSurfaceStyle) -> NSSize {
        switch phase {
        case .queued:
            switch style {
            case .hardwareNotch(let notchW, let notchH):
                // Match ActivePillView width exactly so the notch drops cleanly downward with zero horizontal jitter
                let totalW = notchW + 16 + (NotchWingMetrics.activeEarWidth * 2) + 24
                return NSSize(width: totalW, height: max(36, notchH + 2) + 56)
            case .floatingIsland, .cornerGlass:
                return NSSize(width: 384, height: 102)
            }

        case .prompt:
            let hasConflict = conflictNote != nil
            switch style {
            case .hardwareNotch(_, let notchH):
                // Full notch clearance + 8pt top pad + content (~100pt / 134pt with conflict)
                return NSSize(width: 416, height: notchH + (hasConflict ? 140 : 106))
            case .floatingIsland:
                return NSSize(width: 384, height: hasConflict ? 140 : 108)
            case .cornerGlass:
                return NSSize(width: 372, height: hasConflict ? 142 : 110)
            }

        case .snoozed:
            switch style {
            case .hardwareNotch(let notchW, let notchH):
                let totalW = notchW + 16 + (NotchWingMetrics.snoozeEarWidth * 2) + 24
                return NSSize(width: totalW, height: max(38, notchH + 4))
            case .floatingIsland, .cornerGlass:
                return NSSize(width: 376, height: 40)
            }
        }
    }

    func runModal() -> GateOutcome {
        let subtitle = HumanActionFormatter.describe(actionSummary: actionSummary, toolLabel: toolLabel)
        let initSecs = initialPhase == .snoozed ? initialSnoozeSeconds : initialPromptSeconds()

        model = RequestHUDModel(
            agentName: agentName,
            subtitle: subtitle,
            conflictNote: conflictNote,
            config: config,
            surfaceStyle: primaryStyle,
            initialSeconds: initSecs,
            onAllow: { [weak self] in self?.finish(with: .allow) },
            onDeny: { [weak self] in
                guard let self = self else { return }
                if case .queued(let activeAgent) = self.model.phase {
                    self.finish(with: .deny("User cancelled queued desktop control request while \(activeAgent) was active. Ask the user before retrying."))
                } else {
                    self.finish(with: .deny("User declined desktop control right now. Do not touch the desktop until the user asks or confirms they are ready."))
                }
            },
            onSnooze: { [weak self] secs in self?.enterSnooze(seconds: secs) },
            onAddSnooze: { [weak self] bump in self?.addSnooze(seconds: bump) },
            onStopActiveAgent: { [weak self] in self?.stopActiveAgentAndPromote() }
        )
        model.phase = initialPhase

        displays = targetScreens.map { screen in
            let style = HUDPlacement.surfaceStyle(for: config.position, screen: screen)
            let size = contentSize(for: initialPhase, style: style)
            let frame = HUDPlacement.panelFrame(for: size, position: config.position, style: style, screen: screen)
            let panel = NonActivatingPanel(contentRect: frame, isHardwareNotch: style.isHardwareNotch)
            let entry = DisplayHUD(screen: screen, style: style, panel: panel)
            installHostingView(for: entry, contentSize: size)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            return entry
        }

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            for entry in displays {
                entry.panel.animator().alphaValue = 1.0
            }
        }

        if initialPhase == .prompt {
            HUDPlacement.playSound(config.requestSound, enabled: config.soundEnabled)
        }

        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.tick()
        }
        if let timer = timer {
            RunLoop.main.add(timer, forMode: .common)
        }

        NSApplication.shared.run()
        timer?.invalidate()
        for entry in displays {
            entry.panel.orderOut(nil)
        }
        displays.removeAll()
        return outcome
    }

    private func installHostingView(for entry: DisplayHUD, contentSize: NSSize) {
        let root = PaddedHUDHost(contentSize: contentSize, style: entry.style) {
            RequestHUDView(model: self.model, surfaceStyle: entry.style)
        }
        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: entry.panel.frame.size)
        hosting.autoresizingMask = [.width, .height]
        entry.panel.contentView = hosting
    }

    private func transitionTo(phase: RequestHUDModel.Phase) {
        model.phase = phase
        for entry in displays {
            let size = contentSize(for: phase, style: entry.style)
            let frame = HUDPlacement.panelFrame(for: size, position: config.position, style: entry.style, screen: entry.screen)
            installHostingView(for: entry, contentSize: size)
            entry.panel.setFrame(frame, display: true, animate: true)
        }
    }

    private func enterSnooze(seconds: Int) {
        let secs = Double(seconds)
        if totalSnoozedSeconds + secs > Double(config.maxSnoozeTotalSeconds) {
            finish(with: .deny("User snoozed desktop control past the wait limit. Ask the user when they are ready."))
            return
        }
        model.totalSeconds = secs
        model.remainingSeconds = secs
        if !previewOnly {
            appendEventLog("SNOOZE agent=\(agentName) seconds=\(seconds)")
        }
        transitionTo(phase: .snoozed)
    }

    private func addSnooze(seconds: Int) {
        let bump = Double(seconds)
        if totalSnoozedSeconds + model.remainingSeconds + bump > Double(config.maxSnoozeTotalSeconds) {
            finish(with: .deny("User snoozed desktop control past the wait limit. Ask the user when they are ready."))
            return
        }
        model.remainingSeconds += bump
        model.totalSeconds += bump
    }

    private func stopActiveAgentAndPromote() {
        if previewOnly {
            promoteFromQueueToPrompt()
            return
        }
        if let activeId = queuedBehindSessionId {
            LeaseManager.revokeLease(sessionId: activeId)
        } else {
            LeaseManager.revokeOtherLeases(except: sessionId)
        }
        promoteFromQueueToPrompt()
    }

    private func promoteFromQueueToPrompt() {
        queuedBehindSessionId = nil
        let fresh = initialPromptSeconds()
        model.totalSeconds = fresh
        model.remainingSeconds = fresh
        transitionTo(phase: .prompt)
        HUDPlacement.playSound(config.requestSound, enabled: config.soundEnabled)
    }

    private func tick() {
        elapsedPreviewSeconds += 0.1
        if let auto = autoDismissAfter, elapsedPreviewSeconds >= auto {
            finish(with: .allow)
            return
        }

        if case .queued(let activeAgent) = model.phase {
            if previewOnly { return }
            elapsedQueueSeconds += 0.1
            queuePollCounter += 1
            if queuePollCounter >= 4 {
                queuePollCounter = 0
                if let stillActive = LeaseManager.activeLeases().first(where: { $0.sessionId != sessionId }) {
                    queuedBehindSessionId = stillActive.sessionId
                    if stillActive.agentName != activeAgent {
                        model.phase = .queued(activeAgent: stillActive.agentName)
                    }
                } else {
                    promoteFromQueueToPrompt()
                    return
                }
            }
            if config.queueWaitSeconds > 0 && elapsedQueueSeconds >= Double(config.queueWaitSeconds) {
                finish(with: .deny("Timed out waiting in queue while \(activeAgent) held desktop control. Ask the user before retrying."))
            }
            return
        }

        model.remainingSeconds -= 0.1
        if model.phase == .snoozed {
            totalSnoozedSeconds += 0.1
        }

        if model.remainingSeconds <= 0 {
            switch model.phase {
            case .queued:
                break
            case .prompt:
                if config.mode == .countdown {
                    finish(with: .allow)
                } else {
                    finish(with: .deny("Desktop control request timed out waiting for user approval. Ask the user before retrying."))
                }
            case .snoozed:
                let fresh = initialPromptSeconds()
                model.totalSeconds = fresh
                model.remainingSeconds = fresh
                transitionTo(phase: .prompt)
                HUDPlacement.playSound(config.requestSound, enabled: config.soundEnabled)
            }
        }
    }

    private func finish(with result: GateOutcome) {
        outcome = result
        timer?.invalidate()
        timer = nil
        NSApplication.shared.stop(nil)
        if let ev = NSEvent.otherEvent(
            with: .applicationDefined,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 0,
            data1: 0,
            data2: 0
        ) {
            NSApplication.shared.postEvent(ev, atStart: true)
        }
    }
}

// MARK: - 2. Active Control Live Ear / Pill Controller

private final class ActivePillController: NSObject {
    private let sessionId: String
    private let agentName: String
    private let positionOverride: HUDPosition?
    private let previewDuration: Double?
    private var panels: [NonActivatingPanel] = []
    private var timer: Timer?
    private var sigSource: DispatchSourceSignal?

    init(sessionId: String, agentName: String, positionOverride: HUDPosition? = nil, previewDuration: Double? = nil) {
        self.sessionId = sessionId
        self.agentName = agentName
        self.positionOverride = positionOverride
        self.previewDuration = previewDuration
        super.init()
    }

    func run() {
        let config = DeskGateConfig.load()
        let pos = positionOverride ?? config.position
        let screens = HUDPlacement.targetScreens(showOnAllDisplays: config.showOnAllDisplays)
        let agent = self.agentName

        panels = screens.map { screen in
            let style = HUDPlacement.surfaceStyle(for: pos, screen: screen)
            let contentSize: NSSize
            switch style {
            case .hardwareNotch(let notchW, let notchH):
                let totalW = notchW + 16 + (NotchWingMetrics.activeEarWidth * 2) + 24
                contentSize = NSSize(width: totalW, height: max(36, notchH + 3))
            case .floatingIsland, .cornerGlass:
                contentSize = NSSize(width: 214, height: 36)
            }

            let frame = HUDPlacement.panelFrame(for: contentSize, position: pos, style: style, screen: screen)
            let panel = NonActivatingPanel(contentRect: frame, isHardwareNotch: style.isHardwareNotch)
            let root = PaddedHUDHost(contentSize: contentSize, style: style) { [weak self] in
                ActivePillView(agentName: agent, surfaceStyle: style) {
                    self?.onStop()
                }
            }
            let hosting = NSHostingView(rootView: root)
            hosting.frame = NSRect(origin: .zero, size: frame.size)
            hosting.autoresizingMask = [.width, .height]
            panel.contentView = hosting
            panel.orderFrontRegardless()
            return panel
        }

        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { [weak self] in
            self?.stopAndExit()
        }
        source.resume()
        self.sigSource = source

        if let previewSecs = previewDuration {
            DispatchQueue.main.asyncAfter(deadline: .now() + previewSecs) { [weak self] in
                self?.stopAndExit()
            }
        } else {
            timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                guard let self = self else { return }
                guard let lease = LeaseManager.readLease(sessionId: self.sessionId), lease.isActive else {
                    self.stopAndExit()
                    return
                }
            }
            if let timer = timer {
                RunLoop.main.add(timer, forMode: .common)
            }
        }

        NSApplication.shared.run()
    }

    private func onStop() {
        if previewDuration == nil {
            LeaseManager.revokeLease(sessionId: sessionId)
            _ = LeaseManager.spawnDetached(arguments: [
                "_toast",
                "--agent", agentName,
                "--kind", "stopped",
                "--message", "Stopped \(agentName) control"
            ])
        }
        stopAndExit()
    }

    private func stopAndExit() {
        timer?.invalidate()
        for panel in panels {
            panel.orderOut(nil)
        }
        panels.removeAll()
        if previewDuration != nil {
            NSApplication.shared.stop(nil)
            if let ev = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
                NSApplication.shared.postEvent(ev, atStart: true)
            }
        } else {
            NSApplication.shared.terminate(nil)
        }
    }
}

// MARK: - 3. Handback / Stopped Confirmation Controller

private final class ToastController: NSObject {
    private let agentName: String
    private let message: String
    private let kind: ToastKind
    private let position: HUDPosition
    private let showOnAllDisplays: Bool
    private let duration: Double
    private var panels: [NonActivatingPanel] = []

    init(
        agentName: String,
        message: String,
        kind: ToastKind,
        position: HUDPosition,
        showOnAllDisplays: Bool = true,
        duration: Double = 2.8
    ) {
        self.agentName = agentName
        self.message = message
        self.kind = kind
        self.position = position
        self.showOnAllDisplays = showOnAllDisplays
        self.duration = duration
        super.init()
    }

    func run() {
        let screens = HUDPlacement.targetScreens(showOnAllDisplays: showOnAllDisplays)
        panels = screens.map { screen in
            let style = HUDPlacement.surfaceStyle(for: position, screen: screen)
            let contentSize: NSSize
            switch style {
            case .hardwareNotch(let notchW, let notchH):
                let totalW = notchW + 16 + (NotchWingMetrics.toastEarWidth * 2) + 24
                contentSize = NSSize(width: totalW, height: max(36, notchH + 3))
            case .floatingIsland, .cornerGlass:
                contentSize = NSSize(width: 292, height: 38)
            }

            let frame = HUDPlacement.panelFrame(for: contentSize, position: position, style: style, screen: screen)
            let panel = NonActivatingPanel(contentRect: frame, isHardwareNotch: style.isHardwareNotch)
            let root = PaddedHUDHost(contentSize: contentSize, style: style) {
                ToastHUDView(
                    agentName: self.agentName,
                    message: self.message,
                    kind: self.kind,
                    surfaceStyle: style
                )
            }
            let hosting = NSHostingView(rootView: root)
            hosting.frame = NSRect(origin: .zero, size: frame.size)
            hosting.autoresizingMask = [.width, .height]
            panel.contentView = hosting
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            return panel
        }

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            for panel in panels {
                panel.animator().alphaValue = 1.0
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self = self else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.3
                for panel in self.panels {
                    panel.animator().alphaValue = 0
                }
            }, completionHandler: {
                NSApplication.shared.stop(nil)
                if let ev = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
                    NSApplication.shared.postEvent(ev, atStart: true)
                }
            })
        }

        NSApplication.shared.run()
        for panel in panels {
            panel.orderOut(nil)
        }
        panels.removeAll()
    }
}

// MARK: - 4. Native macOS System Settings Window (`desk-gate settings`)

private final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let initialTab: SettingsTab
    private var window: NSWindow!

    init(initialTab: SettingsTab = .general) {
        self.initialTab = initialTab
        super.init()
    }

    func showAndRun() {
        let w: CGFloat = 860
        let h: CGFloat = 630

        let hostingController = NSHostingController(rootView: DeskGateSettingsView(initialTab: initialTab))
        hostingController.view.frame = NSRect(x: 0, y: 0, width: w, height: h)

        window = NSWindow(contentViewController: hostingController)
        window.setContentSize(NSSize(width: w, height: h))
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.title = "DeskGate"
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = false
        window.minSize = NSSize(width: 780, height: 560)
        window.delegate = self
        window.center()

        installStandardMenu()

        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        NSApplication.shared.run()
    }

    private func installStandardMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "DeskGate")
        appMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit DeskGate", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)
        NSApplication.shared.mainMenu = mainMenu
    }

    func windowWillClose(_ notification: Notification) {
        NSApplication.shared.terminate(nil)
    }
}
