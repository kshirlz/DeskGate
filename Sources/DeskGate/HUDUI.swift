import AppKit
import Foundation

// MARK: - Non-activating floating glass panel

final class NonActivatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        self.isFloatingPanel = true
        self.level = .statusBar
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.hidesOnDeactivate = false
        self.ignoresMouseEvents = false
        self.isMovableByWindowBackground = true
    }
}

// MARK: - Styled HUD Button

final class HUDButton: NSButton {
    private var bgColor: NSColor
    private var hoverBgColor: NSColor
    private var fgColor: NSColor
    private var borderCol: NSColor?
    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    init(
        title: String,
        bgColor: NSColor,
        hoverBgColor: NSColor,
        fgColor: NSColor,
        borderColor: NSColor? = nil,
        fontSize: CGFloat = 12.5,
        weight: NSFont.Weight = .medium,
        target: AnyObject?,
        action: Selector?
    ) {
        self.bgColor = bgColor
        self.hoverBgColor = hoverBgColor
        self.fgColor = fgColor
        self.borderCol = borderColor
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        self.isBordered = false
        self.wantsLayer = true
        self.layer?.cornerRadius = 7
        self.layer?.masksToBounds = true
        self.font = NSFont.systemFont(ofSize: fontSize, weight: weight)
        self.setButtonType(.momentaryPushIn)
        applyAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func updateColors(bg: NSColor, hover: NSColor, fg: NSColor, border: NSColor? = nil) {
        self.bgColor = bg
        self.hoverBgColor = hover
        self.fgColor = fg
        self.borderCol = border
        applyAppearance()
    }

    private func applyAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let fill = isHovered ? hoverBgColor : bgColor
            self.layer?.backgroundColor = fill.cgColor
            if let bc = borderCol {
                self.layer?.borderWidth = 1
                self.layer?.borderColor = bc.cgColor
            } else {
                self.layer?.borderWidth = 0
            }
            let attr = NSAttributedString(
                string: self.title,
                attributes: [
                    .foregroundColor: self.fgColor,
                    .font: self.font ?? NSFont.systemFont(ofSize: 12.5, weight: .medium)
                ]
            )
            self.attributedTitle = attr
        }
    }
}

// MARK: - Helpers

enum HUDPlacement {
    static func targetScreen() -> NSScreen? {
        let mouseLoc = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) }) {
            return screen
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    static func origin(for size: NSSize, position: HUDPosition, verticalOffset: CGFloat = 0) -> NSPoint {
        guard let screen = targetScreen() else {
            return NSPoint(x: 100, y: 100)
        }
        let vis = screen.visibleFrame
        let margin: CGFloat = 16
        switch position {
        case .topRight:
            return NSPoint(
                x: vis.maxX - size.width - margin,
                y: vis.maxY - size.height - margin - verticalOffset
            )
        case .topCenter:
            return NSPoint(
                x: vis.midX - size.width / 2,
                y: vis.maxY - size.height - margin - verticalOffset
            )
        case .bottomRight:
            return NSPoint(
                x: vis.maxX - size.width - margin,
                y: vis.minY + margin + verticalOffset
            )
        }
    }

    static func playSound(_ name: String, enabled: Bool) {
        guard enabled, !name.isEmpty, name.lowercased() != "none" else { return }
        if let sound = NSSound(named: NSSound.Name(name)) {
            sound.play()
        }
    }

    static func makeGlassContainer(frame: NSRect, cornerRadius: CGFloat = 14) -> NSVisualEffectView {
        let vfx = NSVisualEffectView(frame: frame)
        vfx.material = .hudWindow
        vfx.blendingMode = .behindWindow
        vfx.state = .active
        vfx.wantsLayer = true
        vfx.layer?.cornerRadius = cornerRadius
        vfx.layer?.masksToBounds = true
        vfx.layer?.borderWidth = 1
        vfx.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        vfx.autoresizingMask = [.width, .height]
        return vfx
    }
}

// MARK: - HUD Runner Entrypoints

enum HUDRunner {
    static func promptForControl(
        agentName: String,
        toolLabel: String,
        actionSummary: String,
        conflictNote: String?,
        config: DeskGateConfig
    ) -> GateOutcome {
        guard NSScreen.screens.first != nil else {
            // Headless environment fallback
            if config.mode == .countdown {
                Thread.sleep(forTimeInterval: TimeInterval(config.countdownSeconds))
                return .allow
            }
            return .deny("No active macOS display available for manual approval.")
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let controller = RequestHUDController(
            agentName: agentName,
            toolLabel: toolLabel,
            actionSummary: actionSummary,
            conflictNote: conflictNote,
            config: config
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

    static func runDoneToast(agentName: String, message: String) {
        guard NSScreen.screens.first != nil else { return }
        let config = DeskGateConfig.load()
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        HUDPlacement.playSound(config.doneSound, enabled: config.soundEnabled)
        if !config.showDoneToast {
            Thread.sleep(forTimeInterval: 0.7)
            return
        }
        let controller = ToastController(agentName: agentName, message: message, position: config.position)
        controller.run()
    }

    static func runSettingsWindow() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let controller = SettingsWindowController()
        controller.showAndRun()
    }
}

// MARK: - 1. Request Control HUD Controller

private final class RequestHUDController: NSObject {
    private enum Phase {
        case prompt
        case snoozed
    }

    private let agentName: String
    private let toolLabel: String
    private let actionSummary: String
    private let conflictNote: String?
    private var config: DeskGateConfig

    private var phase: Phase = .prompt
    private var settingsExpanded = false
    private var remainingSeconds: Double = 5
    private var totalPhaseSeconds: Double = 5
    private var totalSnoozedSeconds: Double = 0
    private var outcome: GateOutcome = .deny("Cancelled")

    private var panel: NonActivatingPanel!
    private var timer: Timer?

    // Prompt UI elements
    private var statusLabel: NSTextField!
    private var progressFill: NSView!
    private var progressTrack: NSView!
    private var progressWidthConstraint: NSLayoutConstraint?

    // Snooze pill UI elements
    private var snoozeStatusLabel: NSTextField!

    init(
        agentName: String,
        toolLabel: String,
        actionSummary: String,
        conflictNote: String?,
        config: DeskGateConfig
    ) {
        self.agentName = agentName
        self.toolLabel = toolLabel
        self.actionSummary = actionSummary
        self.conflictNote = conflictNote
        self.config = config
        super.init()
        resetPromptTimer()
    }

    private func resetPromptTimer() {
        switch config.mode {
        case .countdown:
            totalPhaseSeconds = Double(config.countdownSeconds)
            remainingSeconds = totalPhaseSeconds
        case .manual:
            totalPhaseSeconds = Double(config.manualTimeoutSeconds)
            remainingSeconds = totalPhaseSeconds
        }
    }

    func runModal() -> GateOutcome {
        panel = NonActivatingPanel(contentRect: NSRect(x: 0, y: 0, width: 368, height: 185))
        rebuildUI()
        panel.orderFrontRegardless()
        HUDPlacement.playSound(config.requestSound, enabled: config.soundEnabled)

        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.tick()
        }
        if let timer = timer {
            RunLoop.main.add(timer, forMode: .common)
        }

        NSApplication.shared.run()
        timer?.invalidate()
        panel.orderOut(nil)
        return outcome
    }

    private func finish(with result: GateOutcome) {
        outcome = result
        timer?.invalidate()
        timer = nil
        NSApplication.shared.stop(nil)
        // Post dummy event so NSApp.run() exits immediately
        let ev = NSEvent.otherEvent(
            with: .applicationDefined,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 0,
            data1: 0,
            data2: 0
        )
        if let ev = ev {
            NSApplication.shared.postEvent(ev, atStart: true)
        }
    }

    private func tick() {
        remainingSeconds -= 0.1
        if phase == .snoozed {
            totalSnoozedSeconds += 0.1
        }

        if remainingSeconds <= 0 {
            switch phase {
            case .prompt:
                if config.mode == .countdown {
                    finish(with: .allow)
                } else {
                    finish(with: .deny("Desktop control request timed out waiting for user approval. Ask the user before retrying."))
                }
                return
            case .snoozed:
                // Snooze finished — expand back into the normal countdown/approval HUD so we never ambush!
                phase = .prompt
                resetPromptTimer()
                rebuildUI()
                HUDPlacement.playSound(config.requestSound, enabled: config.soundEnabled)
                return
            }
        }

        updateDynamicLabels()
    }

    private func updateDynamicLabels() {
        let secs = max(1, Int(ceil(remainingSeconds)))
        switch phase {
        case .prompt:
            if config.mode == .countdown {
                statusLabel?.stringValue = "Taking control in \(secs)s…"
            } else {
                statusLabel?.stringValue = "Waiting for approval (\(secs)s timeout)"
            }
            if let track = progressTrack, let fill = progressFill {
                let fraction = max(0, min(1, remainingSeconds / max(0.1, totalPhaseSeconds)))
                var f = fill.frame
                f.size.width = track.bounds.width * CGFloat(fraction)
                fill.frame = f
            }
        case .snoozed:
            snoozeStatusLabel?.stringValue = "\(agentName) paused · \(formatDurationShort(secs))"
        }
    }

    private func rebuildUI() {
        switch phase {
        case .prompt:
            buildPromptView()
        case .snoozed:
            buildSnoozePillView()
        }
        updateDynamicLabels()
    }

    private func buildPromptView() {
        let width: CGFloat = 376
        let hasConflict = conflictNote != nil
        let baseHeight: CGFloat = hasConflict ? 204 : 184
        let settingsHeight: CGFloat = settingsExpanded ? 116 : 0
        let totalHeight = baseHeight + settingsHeight

        let origin = HUDPlacement.origin(for: NSSize(width: width, height: totalHeight), position: config.position)
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: totalHeight)), display: true, animate: true)

        let container = HUDPlacement.makeGlassContainer(frame: NSRect(x: 0, y: 0, width: width, height: totalHeight))
        var y = totalHeight - 14

        // Top Header Row: Badge + Title + Gear Button
        y -= 22
        let badge = makeBadge(text: agentName.uppercased(), color: agentAccentColor())
        badge.frame = NSRect(x: 14, y: y + 2, width: 64, height: 18)
        container.addSubview(badge)

        let titleLabel = makeLabel(
            "wants desktop control",
            size: 13.5,
            weight: .semibold,
            color: .labelColor
        )
        titleLabel.frame = NSRect(x: 86, y: y + 1, width: width - 134, height: 20)
        container.addSubview(titleLabel)

        let gearBtn = HUDButton(
            title: "⚙",
            bgColor: NSColor.labelColor.withAlphaComponent(0.08),
            hoverBgColor: NSColor.labelColor.withAlphaComponent(0.16),
            fgColor: .secondaryLabelColor,
            fontSize: 13,
            weight: .regular,
            target: self,
            action: #selector(toggleSettings)
        )
        gearBtn.frame = NSRect(x: width - 40, y: y, width: 26, height: 22)
        gearBtn.toolTip = "Configure countdown & approval settings"
        container.addSubview(gearBtn)

        // Action summary line
        y -= 22
        let detailText = actionSummary.isEmpty ? toolLabel : actionSummary
        let detailLabel = makeLabel(detailText, size: 11.5, weight: .regular, color: .secondaryLabelColor)
        detailLabel.lineBreakMode = .byTruncatingTail
        detailLabel.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        detailLabel.frame = NSRect(x: 14, y: y, width: width - 28, height: 18)
        container.addSubview(detailLabel)

        // Optional conflict warning
        if let conflict = conflictNote {
            y -= 20
            let warn = makeLabel("⚠ \(conflict)", size: 11, weight: .medium, color: .systemOrange)
            warn.frame = NSRect(x: 14, y: y, width: width - 28, height: 16)
            container.addSubview(warn)
        }

        // Countdown / Status text
        y -= 24
        statusLabel = makeLabel("", size: 12, weight: .medium, color: .labelColor)
        statusLabel.frame = NSRect(x: 14, y: y, width: width - 28, height: 18)
        container.addSubview(statusLabel)

        // Progress Bar
        y -= 10
        progressTrack = NSView(frame: NSRect(x: 14, y: y, width: width - 28, height: 4))
        progressTrack.wantsLayer = true
        progressTrack.layer?.cornerRadius = 2
        progressTrack.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.12).cgColor
        container.addSubview(progressTrack)

        progressFill = NSView(frame: NSRect(x: 0, y: 0, width: width - 28, height: 4))
        progressFill.wantsLayer = true
        progressFill.layer?.cornerRadius = 2
        progressFill.layer?.backgroundColor = (config.mode == .countdown ? NSColor.controlAccentColor : NSColor.systemOrange).cgColor
        progressTrack.addSubview(progressFill)

        // Primary Actions Row: Allow Now | Deny
        y -= 38
        let halfWidth = (width - 28 - 8) / 2
        let allowBtn = HUDButton(
            title: "Allow Now",
            bgColor: NSColor.systemGreen.withAlphaComponent(0.85),
            hoverBgColor: NSColor.systemGreen,
            fgColor: .white,
            fontSize: 12.5,
            weight: .semibold,
            target: self,
            action: #selector(onAllow)
        )
        allowBtn.frame = NSRect(x: 14, y: y, width: halfWidth, height: 30)
        container.addSubview(allowBtn)

        let denyBtn = HUDButton(
            title: "Deny",
            bgColor: NSColor.systemRed.withAlphaComponent(0.18),
            hoverBgColor: NSColor.systemRed.withAlphaComponent(0.32),
            fgColor: .systemRed,
            borderColor: NSColor.systemRed.withAlphaComponent(0.35),
            fontSize: 12.5,
            weight: .semibold,
            target: self,
            action: #selector(onDeny)
        )
        denyBtn.frame = NSRect(x: 14 + halfWidth + 8, y: y, width: halfWidth, height: 30)
        container.addSubview(denyBtn)

        // Snooze ("Retry in…") Row
        y -= 36
        let retryLbl = makeLabel("Retry in:", size: 11.5, weight: .medium, color: .secondaryLabelColor)
        retryLbl.frame = NSRect(x: 14, y: y + 5, width: 58, height: 16)
        container.addSubview(retryLbl)

        let presets = Array(config.snoozePresets.prefix(4))
        let availWidth = width - 14 - 74
        let gap: CGFloat = 6
        let btnW = (availWidth - gap * CGFloat(max(0, presets.count - 1))) / CGFloat(max(1, presets.count))

        for (i, secs) in presets.enumerated() {
            let btn = HUDButton(
                title: "+\(formatDurationShort(secs))",
                bgColor: NSColor.labelColor.withAlphaComponent(0.09),
                hoverBgColor: NSColor.labelColor.withAlphaComponent(0.18),
                fgColor: .labelColor,
                borderColor: NSColor.labelColor.withAlphaComponent(0.12),
                fontSize: 11.5,
                weight: .medium,
                target: self,
                action: #selector(onSnoozeButton(_:))
            )
            btn.tag = secs
            btn.frame = NSRect(x: 74 + CGFloat(i) * (btnW + gap), y: y, width: btnW, height: 26)
            container.addSubview(btn)
        }

        // Optional inline settings drawer
        if settingsExpanded {
            y -= 10
            let divider = NSView(frame: NSRect(x: 14, y: y, width: width - 28, height: 1))
            divider.wantsLayer = true
            divider.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.12).cgColor
            container.addSubview(divider)

            // Mode selector
            y -= 30
            let modeLbl = makeLabel("Mode:", size: 11.5, weight: .medium, color: .secondaryLabelColor)
            modeLbl.frame = NSRect(x: 14, y: y + 4, width: 72, height: 16)
            container.addSubview(modeLbl)

            let modeSeg = NSSegmentedControl(
                labels: ["Auto-Countdown", "Require Approval"],
                trackingMode: .selectOne,
                target: self,
                action: #selector(onModeChanged(_:))
            )
            modeSeg.selectedSegment = (config.mode == .countdown) ? 0 : 1
            modeSeg.controlSize = .small
            modeSeg.frame = NSRect(x: 88, y: y, width: width - 102, height: 24)
            container.addSubview(modeSeg)

            // Countdown seconds quick selector
            y -= 30
            let cdLbl = makeLabel("Countdown:", size: 11.5, weight: .medium, color: .secondaryLabelColor)
            cdLbl.frame = NSRect(x: 14, y: y + 4, width: 72, height: 16)
            container.addSubview(cdLbl)

            let options = [3, 5, 10, 15]
            let cdSeg = NSSegmentedControl(
                labels: options.map { "\($0)s" },
                trackingMode: .selectOne,
                target: self,
                action: #selector(onCountdownPresetChanged(_:))
            )
            if let idx = options.firstIndex(of: config.countdownSeconds) {
                cdSeg.selectedSegment = idx
            }
            cdSeg.controlSize = .small
            cdSeg.frame = NSRect(x: 88, y: y, width: width - 102, height: 24)
            container.addSubview(cdSeg)

            // Sound + Read-Only toggles
            y -= 30
            let soundBtn = HUDButton(
                title: config.soundEnabled ? "🔊 Sound: On" : "🔇 Sound: Off",
                bgColor: NSColor.labelColor.withAlphaComponent(0.08),
                hoverBgColor: NSColor.labelColor.withAlphaComponent(0.16),
                fgColor: .labelColor,
                fontSize: 11,
                weight: .medium,
                target: self,
                action: #selector(onToggleSound)
            )
            soundBtn.frame = NSRect(x: 14, y: y, width: (width - 36) / 2, height: 24)
            container.addSubview(soundBtn)

            let roBtn = HUDButton(
                title: config.gateReadOnly ? "Gate Read-Only: On" : "Gate Read-Only: Off",
                bgColor: NSColor.labelColor.withAlphaComponent(0.08),
                hoverBgColor: NSColor.labelColor.withAlphaComponent(0.16),
                fgColor: .labelColor,
                fontSize: 11,
                weight: .medium,
                target: self,
                action: #selector(onToggleReadOnly)
            )
            roBtn.frame = NSRect(x: 14 + (width - 36) / 2 + 8, y: y, width: (width - 36) / 2, height: 24)
            container.addSubview(roBtn)
        }

        panel.contentView = container
    }

    private func buildSnoozePillView() {
        let width: CGFloat = 342
        let height: CGFloat = 42
        let origin = HUDPlacement.origin(for: NSSize(width: width, height: height), position: config.position)
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: true, animate: true)

        let container = HUDPlacement.makeGlassContainer(frame: NSRect(x: 0, y: 0, width: width, height: height), cornerRadius: 21)

        let dot = NSView(frame: NSRect(x: 14, y: 16, width: 10, height: 10))
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 5
        dot.layer?.backgroundColor = NSColor.systemOrange.cgColor
        container.addSubview(dot)

        snoozeStatusLabel = makeLabel("", size: 12, weight: .semibold, color: .labelColor)
        snoozeStatusLabel.frame = NSRect(x: 30, y: 12, width: 146, height: 18)
        container.addSubview(snoozeStatusLabel)

        let defaultBump = config.snoozePresets.first ?? 30
        let bumpBtn = HUDButton(
            title: "+\(formatDurationShort(defaultBump))",
            bgColor: NSColor.labelColor.withAlphaComponent(0.10),
            hoverBgColor: NSColor.labelColor.withAlphaComponent(0.20),
            fgColor: .labelColor,
            fontSize: 11,
            weight: .medium,
            target: self,
            action: #selector(onAddSnooze(_:))
        )
        bumpBtn.tag = defaultBump
        bumpBtn.frame = NSRect(x: 180, y: 8, width: 46, height: 26)
        container.addSubview(bumpBtn)

        let allowBtn = HUDButton(
            title: "Allow",
            bgColor: NSColor.systemGreen.withAlphaComponent(0.85),
            hoverBgColor: NSColor.systemGreen,
            fgColor: .white,
            fontSize: 11,
            weight: .semibold,
            target: self,
            action: #selector(onAllow)
        )
        allowBtn.frame = NSRect(x: 232, y: 8, width: 50, height: 26)
        container.addSubview(allowBtn)

        let denyBtn = HUDButton(
            title: "Deny",
            bgColor: NSColor.systemRed.withAlphaComponent(0.20),
            hoverBgColor: NSColor.systemRed.withAlphaComponent(0.35),
            fgColor: .systemRed,
            fontSize: 11,
            weight: .semibold,
            target: self,
            action: #selector(onDeny)
        )
        denyBtn.frame = NSRect(x: 288, y: 8, width: 44, height: 26)
        container.addSubview(denyBtn)

        panel.contentView = container
    }

    // MARK: Actions

    @objc private func onAllow() {
        finish(with: .allow)
    }

    @objc private func onDeny() {
        finish(with: .deny("User declined desktop control right now. Do not touch the desktop until the user asks or confirms they are ready."))
    }

    @objc private func onSnoozeButton(_ sender: NSButton) {
        let secs = Double(sender.tag)
        if totalSnoozedSeconds + secs > Double(config.maxSnoozeTotalSeconds) {
            finish(with: .deny("User snoozed desktop control past the wait limit. Ask the user when they are ready."))
            return
        }
        phase = .snoozed
        settingsExpanded = false
        totalPhaseSeconds = secs
        remainingSeconds = secs
        appendEventLog("SNOOZE agent=\(agentName) seconds=\(Int(secs))")
        rebuildUI()
    }

    @objc private func onAddSnooze(_ sender: NSButton) {
        let bump = Double(sender.tag)
        if totalSnoozedSeconds + remainingSeconds + bump > Double(config.maxSnoozeTotalSeconds) {
            finish(with: .deny("User snoozed desktop control past the wait limit. Ask the user when they are ready."))
            return
        }
        remainingSeconds += bump
        totalPhaseSeconds += bump
        updateDynamicLabels()
    }

    @objc private func toggleSettings() {
        settingsExpanded.toggle()
        rebuildUI()
    }

    @objc private func onModeChanged(_ sender: NSSegmentedControl) {
        config.mode = (sender.selectedSegment == 0) ? .countdown : .manual
        config.save()
        resetPromptTimer()
        rebuildUI()
    }

    @objc private func onCountdownPresetChanged(_ sender: NSSegmentedControl) {
        let options = [3, 5, 10, 15]
        guard sender.selectedSegment >= 0 && sender.selectedSegment < options.count else { return }
        config.countdownSeconds = options[sender.selectedSegment]
        config.save()
        if config.mode == .countdown {
            resetPromptTimer()
        }
        rebuildUI()
    }

    @objc private func onToggleSound() {
        config.soundEnabled.toggle()
        config.save()
        rebuildUI()
    }

    @objc private func onToggleReadOnly() {
        config.gateReadOnly.toggle()
        config.save()
        rebuildUI()
    }

    // MARK: UI Factory

    private func agentAccentColor() -> NSColor {
        if agentName.lowercased().contains("gemini") {
            return NSColor.systemBlue
        }
        return NSColor.systemPurple
    }

    private func makeBadge(text: String, color: NSColor) -> NSView {
        let box = NSView()
        box.wantsLayer = true
        box.layer?.cornerRadius = 5
        box.layer?.backgroundColor = color.withAlphaComponent(0.22).cgColor
        box.layer?.borderWidth = 1
        box.layer?.borderColor = color.withAlphaComponent(0.45).cgColor

        let lbl = makeLabel(text, size: 10, weight: .bold, color: color)
        lbl.alignment = .center
        lbl.frame = NSRect(x: 0, y: 2, width: 64, height: 14)
        lbl.autoresizingMask = [.width]
        box.addSubview(lbl)
        return box
    }

    private func makeLabel(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSTextField {
        let tf = NSTextField(labelWithString: text)
        tf.font = NSFont.systemFont(ofSize: size, weight: weight)
        tf.textColor = color
        tf.isEditable = false
        tf.isSelectable = false
        tf.isBezeled = false
        tf.drawsBackground = false
        return tf
    }
}

// MARK: - 2. Active Control Indicator Pill

private final class ActivePillController: NSObject {
    private let sessionId: String
    private let agentName: String
    private var panel: NonActivatingPanel!
    private var timer: Timer?
    private var sigSource: DispatchSourceSignal?

    init(sessionId: String, agentName: String) {
        self.sessionId = sessionId
        self.agentName = agentName
        super.init()
    }

    func run() {
        let config = DeskGateConfig.load()
        let width: CGFloat = 248
        let height: CGFloat = 34
        let origin = HUDPlacement.origin(for: NSSize(width: width, height: height), position: config.position)

        panel = NonActivatingPanel(contentRect: NSRect(origin: origin, size: NSSize(width: width, height: height)))
        let container = HUDPlacement.makeGlassContainer(frame: NSRect(x: 0, y: 0, width: width, height: height), cornerRadius: 17)

        let dot = NSView(frame: NSRect(x: 12, y: 12, width: 10, height: 10))
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 5
        dot.layer?.backgroundColor = NSColor.systemGreen.cgColor
        container.addSubview(dot)

        let lbl = NSTextField(labelWithString: "\(agentName) has control")
        lbl.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        lbl.textColor = .labelColor
        lbl.frame = NSRect(x: 28, y: 8, width: 144, height: 18)
        container.addSubview(lbl)

        let revokeBtn = HUDButton(
            title: "Revoke",
            bgColor: NSColor.systemRed.withAlphaComponent(0.20),
            hoverBgColor: NSColor.systemRed.withAlphaComponent(0.38),
            fgColor: .systemRed,
            fontSize: 11,
            weight: .semibold,
            target: self,
            action: #selector(onRevoke)
        )
        revokeBtn.frame = NSRect(x: width - 68, y: 5, width: 60, height: 24)
        container.addSubview(revokeBtn)

        panel.contentView = container
        panel.orderFrontRegardless()

        // Graceful exit on SIGTERM
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { [weak self] in
            self?.stopAndExit()
        }
        source.resume()
        self.sigSource = source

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

        NSApplication.shared.run()
    }

    @objc private func onRevoke() {
        LeaseManager.revokeLease(sessionId: sessionId)
        _ = LeaseManager.spawnDetached(arguments: [
            "_toast",
            "--agent", agentName,
            "--message", "Revoked \(agentName) desktop control"
        ])
        stopAndExit()
    }

    private func stopAndExit() {
        timer?.invalidate()
        panel?.orderOut(nil)
        NSApplication.shared.terminate(nil)
    }
}

// MARK: - 3. Done Toast

private final class ToastController: NSObject {
    private let agentName: String
    private let message: String
    private let position: HUDPosition
    private var panel: NonActivatingPanel!

    init(agentName: String, message: String, position: HUDPosition) {
        self.agentName = agentName
        self.message = message
        self.position = position
        super.init()
    }

    func run() {
        let width: CGFloat = 310
        let height: CGFloat = 44
        let origin = HUDPlacement.origin(for: NSSize(width: width, height: height), position: position)

        panel = NonActivatingPanel(contentRect: NSRect(origin: origin, size: NSSize(width: width, height: height)))
        let container = HUDPlacement.makeGlassContainer(frame: NSRect(x: 0, y: 0, width: width, height: height), cornerRadius: 12)

        let icon = NSTextField(labelWithString: "✓")
        icon.font = NSFont.systemFont(ofSize: 15, weight: .bold)
        icon.textColor = .systemGreen
        icon.frame = NSRect(x: 14, y: 12, width: 20, height: 20)
        container.addSubview(icon)

        let lbl = NSTextField(labelWithString: message)
        lbl.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        lbl.textColor = .labelColor
        lbl.lineBreakMode = .byTruncatingTail
        lbl.frame = NSRect(x: 38, y: 13, width: width - 52, height: 18)
        container.addSubview(lbl)

        panel.contentView = container
        panel.alphaValue = 0
        panel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            panel.animator().alphaValue = 1.0
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 3.6) { [weak self] in
            guard let self = self else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.35
                self.panel.animator().alphaValue = 0
            }, completionHandler: {
                NSApplication.shared.terminate(nil)
            })
        }

        NSApplication.shared.run()
    }
}

// MARK: - 4. Standalone Settings Window (`desk-gate settings`)

private final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var config = DeskGateConfig.load()
    private var window: NSWindow!

    private var enabledCheck: NSButton!
    private var modePopup: NSPopUpButton!
    private var countdownField: NSTextField!
    private var manualTimeoutField: NSTextField!
    private var snoozeField: NSTextField!
    private var leaseField: NSTextField!
    private var positionPopup: NSPopUpButton!
    private var gateReadOnlyCheck: NSButton!
    private var activePillCheck: NSButton!
    private var doneToastCheck: NSButton!
    private var soundCheck: NSButton!
    private var statusNote: NSTextField!

    func showAndRun() {
        let w: CGFloat = 440
        let h: CGFloat = 420
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: w, height: h),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "DeskGate Settings"
        window.delegate = self
        window.center()

        let content = NSView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        var y = h - 38

        func addRow(label: String, control: NSView, controlWidth: CGFloat = 190) {
            let lbl = NSTextField(labelWithString: label)
            lbl.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
            lbl.frame = NSRect(x: 20, y: y + 3, width: 200, height: 18)
            content.addSubview(lbl)
            control.frame = NSRect(x: 225, y: y, width: controlWidth, height: 24)
            content.addSubview(control)
            y -= 34
        }

        enabledCheck = NSButton(checkboxWithTitle: "Enable desktop gating", target: nil, action: nil)
        enabledCheck.state = config.enabled ? .on : .off
        enabledCheck.frame = NSRect(x: 20, y: y, width: 280, height: 20)
        content.addSubview(enabledCheck)
        y -= 34

        modePopup = NSPopUpButton()
        modePopup.addItems(withTitles: GateMode.allCases.map { $0.displayName })
        modePopup.selectItem(at: config.mode == .countdown ? 0 : 1)
        addRow(label: "Approval mode:", control: modePopup)

        countdownField = NSTextField(string: "\(config.countdownSeconds)")
        addRow(label: "Auto-countdown (seconds):", control: countdownField, controlWidth: 80)

        manualTimeoutField = NSTextField(string: "\(config.manualTimeoutSeconds)")
        addRow(label: "Manual timeout (seconds):", control: manualTimeoutField, controlWidth: 80)

        snoozeField = NSTextField(string: config.snoozePresets.map(String.init).joined(separator: ","))
        addRow(label: "Retry-in presets (seconds):", control: snoozeField, controlWidth: 160)

        leaseField = NSTextField(string: "\(config.leaseIdleTimeoutSeconds)")
        addRow(label: "Lease idle expiry (seconds):", control: leaseField, controlWidth: 80)

        positionPopup = NSPopUpButton()
        positionPopup.addItems(withTitles: HUDPosition.allCases.map { $0.displayName })
        if let idx = HUDPosition.allCases.firstIndex(of: config.position) {
            positionPopup.selectItem(at: idx)
        }
        addRow(label: "HUD position:", control: positionPopup)

        gateReadOnlyCheck = NSButton(checkboxWithTitle: "Also gate read-only commands (snapshot, list-windows)", target: nil, action: nil)
        gateReadOnlyCheck.state = config.gateReadOnly ? .on : .off
        gateReadOnlyCheck.frame = NSRect(x: 20, y: y, width: 390, height: 20)
        content.addSubview(gateReadOnlyCheck)
        y -= 26

        activePillCheck = NSButton(checkboxWithTitle: "Show floating pill while agent has control", target: nil, action: nil)
        activePillCheck.state = config.showActiveIndicator ? .on : .off
        activePillCheck.frame = NSRect(x: 20, y: y, width: 360, height: 20)
        content.addSubview(activePillCheck)
        y -= 26

        doneToastCheck = NSButton(checkboxWithTitle: "Show toast when agent is done", target: nil, action: nil)
        doneToastCheck.state = config.showDoneToast ? .on : .off
        doneToastCheck.frame = NSRect(x: 20, y: y, width: 360, height: 20)
        content.addSubview(doneToastCheck)
        y -= 26

        soundCheck = NSButton(checkboxWithTitle: "Play macOS sound alerts", target: nil, action: nil)
        soundCheck.state = config.soundEnabled ? .on : .off
        soundCheck.frame = NSRect(x: 20, y: y, width: 360, height: 20)
        content.addSubview(soundCheck)
        y -= 36

        statusNote = NSTextField(labelWithString: "Config: \(DeskGateConfig.configFile.path)")
        statusNote.font = NSFont.systemFont(ofSize: 10.5)
        statusNote.textColor = .secondaryLabelColor
        statusNote.frame = NSRect(x: 20, y: y + 4, width: 260, height: 16)
        content.addSubview(statusNote)

        let saveBtn = NSButton(title: "Save", target: self, action: #selector(onSave))
        saveBtn.bezelStyle = .rounded
        saveBtn.keyEquivalent = "\r"
        saveBtn.frame = NSRect(x: w - 100, y: y - 2, width: 80, height: 28)
        content.addSubview(saveBtn)

        let testBtn = NSButton(title: "Test HUD", target: self, action: #selector(onTest))
        testBtn.bezelStyle = .rounded
        testBtn.frame = NSRect(x: w - 190, y: y - 2, width: 84, height: 28)
        content.addSubview(testBtn)

        window.contentView = content
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        NSApplication.shared.run()
    }

    @objc private func onSave() {
        config.enabled = (enabledCheck.state == .on)
        config.mode = (modePopup.indexOfSelectedItem == 0) ? .countdown : .manual
        if let n = Int(countdownField.stringValue) { config.countdownSeconds = n }
        if let n = Int(manualTimeoutField.stringValue) { config.manualTimeoutSeconds = n }
        let parsedPresets = snoozeField.stringValue
            .split(separator: ",")
            .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        if !parsedPresets.isEmpty { config.snoozePresets = parsedPresets }
        if let n = Int(leaseField.stringValue) { config.leaseIdleTimeoutSeconds = n }
        let posIdx = positionPopup.indexOfSelectedItem
        if posIdx >= 0 && posIdx < HUDPosition.allCases.count {
            config.position = HUDPosition.allCases[posIdx]
        }
        config.gateReadOnly = (gateReadOnlyCheck.state == .on)
        config.showActiveIndicator = (activePillCheck.state == .on)
        config.showDoneToast = (doneToastCheck.state == .on)
        config.soundEnabled = (soundCheck.state == .on)
        config = config.clamped()
        config.save()
        statusNote.stringValue = "Saved ✓"
    }

    @objc private func onTest() {
        onSave()
        _ = LeaseManager.spawnDetached(arguments: ["test"])
    }

    func windowWillClose(_ notification: Notification) {
        NSApplication.shared.terminate(nil)
    }
}
