import Foundation

func printUsage() {
    let text = """
    desk-gate — macOS desktop-control gatekeeper for Codex & Gemini agents

    USAGE:
      desk-gate hook <antigravity|codex> <pre-tool|stop>   Run as a lifecycle hook (reads stdin JSON)
      desk-gate request [--agent NAME] [--reason TEXT] [--session ID] [--force]
                                                           Request desktop control interactively
      desk-gate release [--session ID | --all] [--silent]  Release control and show done toast
      desk-gate revoke  [--session ID | --all]             Immediately revoke active control lease(s)
      desk-gate status                                     Show active leases and config summary
      desk-gate config                                     Show ~/.config/desk-gate/config.json
      desk-gate config set <key> <value>                   Update a config setting
      desk-gate config reset                               Reset config to defaults
      desk-gate settings                                   Open the macOS visual settings window
      desk-gate test [--agent NAME]                        Show a live interactive test HUD

    COMMON SETTINGS:
      desk-gate config set mode countdown        # Auto-countdown (default) or 'manual'
      desk-gate config set countdownSeconds 5    # Seconds before auto-approval (1-60)
      desk-gate config set snoozePresets 30,60,120
      desk-gate config set gateReadOnly false    # Let snapshot/list-windows pass silently
      desk-gate config set soundEnabled true
      desk-gate config set position top-right    # top-right | top-center | bottom-right
    """
    print(text)
}

func flagValue(_ flag: String, in args: [String]) -> String? {
    guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
    return args[idx + 1]
}

let args = Array(CommandLine.arguments.dropFirst())

guard let command = args.first else {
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
        fputs("Usage: desk-gate hook <antigravity|codex> <pre-tool|stop>\n", stderr)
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
    print("  Position:       \(config.position.rawValue)")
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
    HUDRunner.runSettingsWindow()
    exit(0)

case "test":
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
    HUDRunner.runDoneToast(agentName: agent, message: message)
    exit(0)

default:
    fputs("Unknown command: \(command)\n", stderr)
    printUsage()
    exit(1)
}
