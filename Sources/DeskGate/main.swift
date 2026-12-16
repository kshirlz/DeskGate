import Darwin
import Foundation

func printUsage() {
    let text = """
    desk-gate — macOS Dynamic Notch desktop-control gatekeeper for Codex, Gemini & Claude

    USAGE:
      desk-gate hook <antigravity|codex|claude> <pre-tool|stop>
                                                           Run as a lifecycle hook (reads stdin JSON)
      desk-gate request [--agent NAME] [--reason TEXT] [--session ID] [--force]
                                                           Request desktop control interactively
      desk-gate release [--session ID | --all] [--silent]  Release control and show done flash
      desk-gate revoke  [--session ID | --all]             Immediately stop active control lease(s)
      desk-gate status                                     Show active leases and config summary
      desk-gate doctor                                     Verify app, hooks, config & notch displays
      desk-gate install-hooks [--agent codex|gemini|claude|all]
                                                           Install/update lifecycle hooks safely
      desk-gate config [show|path|reset|set <key> <value>] Inspect or update config.json
      desk-gate settings [--tab general|timing|agents|activity]
                                                           Open the DeskGate macOS Settings app window
      desk-gate test [--agent NAME]                        Run a live interactive HUD lifecycle demo
      desk-gate preview <state> [--agent NAME] [--position notch|top-right|bottom-right]
                        [--duration SEC] [--reason TEXT] [--silent]
                                                           Inspect any HUD UI state non-destructively:
                                                           prompt | manual | queued | snooze |
                                                           active | done | stopped | tour

    COMMON SETTINGS:
      desk-gate config set mode countdown        # Auto-Countdown (default) or 'manual'
      desk-gate config set countdownSeconds 5    # Seconds before auto-approval (1-60)
      desk-gate config set snoozePresets 30,60,120
      desk-gate config set gateReadOnly false    # Let snapshot/list-windows pass silently
      desk-gate config set soundEnabled true
      desk-gate config set position notch        # notch (default) | top-right | bottom-right
    """
    print(text)
}

func flagValue(_ flag: String, in args: [String]) -> String? {
    guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
    return args[idx + 1]
}

func parseSettingsTab(_ raw: String?) -> SettingsTab {
    switch raw?.lowercased() {
    case "timing", "snooze": return .timing
    case "agents", "hooks": return .agents
    case "activity", "log", "logs": return .activity
    default: return .general
    }
}

// Strip macOS LaunchServices process serial number flags (-psn_...)
let args = Array(CommandLine.arguments.dropFirst()).filter { !$0.hasPrefix("-psn_") }

guard let command = args.first else {
    // Launched from Finder / Spotlight / Dock (.app bundle with non-TTY stdin) -> open Settings UI
    if isatty(STDIN_FILENO) == 0 {
        HUDRunner.runSettingsWindow(initialTab: .general)
        exit(0)
    }
    printUsage()
    exit(0)
}

let subArgs = Array(args.dropFirst())

switch command {
case "-h", "--help", "help":
    printUsage()
    exit(0)

case "hook":
    guard subArgs.count >= 2, let provider = HookProvider(rawValue: subArgs[0].lowercased()) else {
        fputs("Usage: desk-gate hook <antigravity|codex|claude> <pre-tool|stop>\n", stderr)
        exit(1)
    }
    let code = HookProtocol.handle(provider: provider, event: subArgs[1])
    exit(code)

case "request":
    let agent = flagValue("--agent", in: subArgs) ?? "Agent"
    let reason = flagValue("--reason", in: subArgs) ?? "Desktop automation"
    let session = flagValue("--session", in: subArgs) ?? "cli-\(agent.lowercased())"
    let force = subArgs.contains("--force")
    let config = DeskGateConfig.load()

    let outcome = HookProtocol.evaluateGateRequest(
        sessionId: session,
        agentName: agent,
        toolLabel: "manual request",
        actionSummary: reason,
        config: config,
        forcePrompt: force
    )
    switch outcome {
    case .allow:
        print("ALLOWED")
        exit(0)
    case .deny(let msg):
        fputs("DENIED: \(msg)\n", stderr)
        exit(2)
    }

case "release":
    let silent = subArgs.contains("--silent")
    if subArgs.contains("--all") {
        let n = LeaseManager.releaseAllLeases(showToast: !silent)
        print("Released \(n) active lease(s).")
        exit(0)
    }
    if let session = flagValue("--session", in: subArgs) {
        if LeaseManager.releaseLease(sessionId: session, showToast: !silent) != nil {
            print("Released lease for session \(session).")
        } else {
            print("No active lease for session \(session).")
        }
        exit(0)
    }
    let active = LeaseManager.activeLeases()
    if active.isEmpty {
        print("No active desktop leases.")
    } else {
        for lease in active {
            _ = LeaseManager.releaseLease(sessionId: lease.sessionId, showToast: !silent)
        }
        print("Released \(active.count) active lease(s).")
    }
    exit(0)

case "revoke":
    if let session = flagValue("--session", in: subArgs) {
        LeaseManager.revokeLease(sessionId: session)
        print("Revoked session \(session).")
    } else {
        let n = LeaseManager.revokeAllLeases()
        print("Revoked \(n) active lease(s).")
    }
    exit(0)

case "status":
    let config = DeskGateConfig.load()
    let leases = LeaseManager.activeLeases()
    print("DeskGate Status")
    print("  Enabled:        \(config.enabled)")
    print("  Mode:           \(config.mode.rawValue) (countdown: \(config.countdownSeconds)s, manual timeout: \(config.manualTimeoutSeconds)s)")
    print("  Retry presets:  \(config.snoozePresets.map { formatDurationShort($0) }.joined(separator: ", "))")
    print("  Gate read-only: \(config.gateReadOnly)")
    print("  Position:       \(config.position.rawValue) (\(config.showOnAllDisplays ? "all displays" : "active display"))")
    print("  Config file:    \(DeskGateConfig.configFile.path)")
    if leases.isEmpty {
        print("  Active leases:  none")
    } else {
        print("  Active leases:")
        for l in leases {
            let age = Int(Date().timeIntervalSince1970 - l.grantedAt)
            print("    - \(l.agentName) [\(l.sessionId)] (\(age)s ago): \(l.reason)")
        }
    }
    exit(0)

case "doctor":
    let config = DeskGateConfig.load()
    let fm = FileManager.default
    let appExists = fm.fileExists(atPath: "/Applications/DeskGate.app")
    let binPath = "\(fm.homeDirectoryForCurrentUser.path)/.local/bin/desk-gate"
    let resolvedBin = (try? fm.destinationOfSymbolicLink(atPath: binPath)) ?? binPath

    print("DeskGate Doctor")
    print("  App bundle:     \(appExists ? "/Applications/DeskGate.app (installed)" : "not installed")")
    print("  CLI binary:     \(binPath) -> \(resolvedBin)")
    print("  Gating enabled: \(config.enabled) (mode=\(config.mode.rawValue), position=\(config.position.rawValue), allDisplays=\(config.showOnAllDisplays))")
    print("  Agent hooks:")
    for hook in HookInspector.inspectAll() {
        let mark = !hook.isHooked ? "MISSING" : (hook.needsApproval ? "APPROVE" : "OK")
        print("    [\(mark)] \(hook.name) — \(hook.configPath)")
        if let hint = hook.approvalHint {
            print("            ↳ \(hint)")
        }
    }
    print("  Displays:")
    for line in HUDPlacement.screenDiagnostics() {
        print("    - \(line)")
    }
    exit(0)

case "install-hooks":
    let agentArg = (flagValue("--agent", in: subArgs) ?? "all").lowercased()
    let targets: Set<String>
    switch agentArg {
    case "all": targets = ["codex", "gemini", "claude"]
    case "antigravity", "gemini": targets = ["gemini"]
    case "codex": targets = ["codex"]
    case "claude": targets = ["claude"]
    default:
        fputs("Unknown agent: \(agentArg). Use codex, gemini, claude, or all.\n", stderr)
        exit(1)
    }
    for line in HookInspector.installHooks(targets: targets) {
        print(line)
    }
    if targets.contains("codex"),
       let codexInfo = HookInspector.inspectAll().first(where: { $0.id == "codex" }),
       let hint = codexInfo.approvalHint {
        print("  Note: \(hint)")
    }
    exit(0)

case "config":
    if subArgs.isEmpty || subArgs[0] == "show" || subArgs[0] == "path" {
        let cfg = DeskGateConfig.load()
        if subArgs.first == "path" {
            print(DeskGateConfig.configFile.path)
            exit(0)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(cfg), let str = String(data: data, encoding: .utf8) {
            print(str)
        }
        exit(0)
    }
    if subArgs[0] == "reset" {
        let defaults = DeskGateConfig()
        defaults.save()
        print("Reset config to defaults at \(DeskGateConfig.configFile.path)")
        exit(0)
    }
    if subArgs[0] == "set", subArgs.count >= 3 {
        var cfg = DeskGateConfig.load()
        switch cfg.setKey(subArgs[1], value: subArgs[2]) {
        case .success(let msg):
            print(msg)
            exit(0)
        case .failure(let err):
            fputs("Error: \(err)\n", stderr)
            exit(1)
        }
    }
    fputs("Usage: desk-gate config [show|path|reset|set <key> <value>]\n", stderr)
    exit(1)

case "settings":
    let tab = parseSettingsTab(flagValue("--tab", in: subArgs))
    HUDRunner.runSettingsWindow(initialTab: tab)
    exit(0)

case "preview":
    let state = subArgs.first(where: { !$0.hasPrefix("-") }) ?? "prompt"
    let agent = flagValue("--agent", in: subArgs) ?? (state == "conflict" ? "Gemini" : "Codex")
    let reason = flagValue("--reason", in: subArgs)
    let posOverride = flagValue("--position", in: subArgs).flatMap { HUDPosition(rawValue: $0.lowercased()) }
    let durOverride = flagValue("--duration", in: subArgs).flatMap { Double($0) }
    let silent = subArgs.contains("--silent")

    if state.lowercased() == "tour" || state.lowercased() == "all" {
        let stepDur = durOverride ?? 2.4
        let steps: [(String, String, String?)] = [
            ("prompt", "Codex", "agent-desktop --headed click @s1:e4"),
            ("queued", "Gemini", "agent-desktop --headed type \"Quarterly review\""),
            ("snooze", "Codex", nil),
            ("active", "Codex", nil),
            ("done", "Codex", nil),
            ("stopped", "Codex", nil),
        ]
        for (st, ag, rsn) in steps {
            print("Previewing state: \(st) (\(ag))")
            HUDRunner.runPreview(
                state: st,
                agentName: ag,
                reason: rsn,
                positionOverride: posOverride,
                durationOverride: stepDur,
                silent: silent
            )
            Thread.sleep(forTimeInterval: 0.25)
        }
        exit(0)
    }

    HUDRunner.runPreview(
        state: state,
        agentName: agent,
        reason: reason,
        positionOverride: posOverride,
        durationOverride: durOverride,
        silent: silent
    )
    exit(0)

case "test":
    if let state = flagValue("--state", in: subArgs) {
        let agent = flagValue("--agent", in: subArgs) ?? "Codex"
        let reason = flagValue("--reason", in: subArgs)
        let posOverride = flagValue("--position", in: subArgs).flatMap { HUDPosition(rawValue: $0.lowercased()) }
        let durOverride = flagValue("--duration", in: subArgs).flatMap { Double($0) }
        HUDRunner.runPreview(
            state: state,
            agentName: agent,
            reason: reason,
            positionOverride: posOverride,
            durationOverride: durOverride,
            silent: subArgs.contains("--silent")
        )
        exit(0)
    }

    let agent = flagValue("--agent", in: subArgs) ?? "Codex"
    let session = "test-\(UUID().uuidString.prefix(8))"
    let config = DeskGateConfig.load()
    let outcome = HookProtocol.evaluateGateRequest(
        sessionId: session,
        agentName: agent,
        toolLabel: "agent-desktop",
        actionSummary: "agent-desktop click @s1:e4 (test demo)",
        config: config,
        forcePrompt: true
    )
    switch outcome {
    case .allow:
        print("Test result: ALLOWED (showing active pill for 3s, then done toast)")
        Thread.sleep(forTimeInterval: 3.0)
        _ = LeaseManager.releaseLease(sessionId: session, showToast: true)
        Thread.sleep(forTimeInterval: 0.3)
        exit(0)
    case .deny(let reason):
        print("Test result: DENIED — \(reason)")
        exit(0)
    }

case "_pill":
    let session = flagValue("--session", in: subArgs) ?? "default"
    let agent = flagValue("--agent", in: subArgs) ?? "Agent"
    HUDRunner.runActivePill(sessionId: session, agentName: agent)
    exit(0)

case "_toast":
    let agent = flagValue("--agent", in: subArgs) ?? "Agent"
    let message = flagValue("--message", in: subArgs) ?? "\(agent) is done — desktop is yours"
    let kindStr = flagValue("--kind", in: subArgs) ?? "done"
    let kind = ToastKind(rawValue: kindStr.lowercased()) ?? .done
    HUDRunner.runDoneToast(agentName: agent, message: message, kind: kind)
    exit(0)

default:
    fputs("Unknown command: \(command)\n", stderr)
    printUsage()
    exit(1)
}
