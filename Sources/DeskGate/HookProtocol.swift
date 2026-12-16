import Foundation
import Darwin

enum HookProvider: String {
    case antigravity
    case codex
    case claude

    var displayAgentName: String {
        switch self {
        case .antigravity: return "Gemini"
        case .codex: return "Codex"
        case .claude: return "Claude"
        }
    }
}

enum GateOutcome {
    case allow
    case deny(String)
}

enum HookProtocol {
    private static let maxStdinBytes = 2 * 1024 * 1024

    static func handle(provider: HookProvider, event: String) -> Int32 {
        let stdinResult = readBoundedStdin(maxBytes: maxStdinBytes)

        switch event.lowercased() {
        case "pre-tool", "pretooluse", "pre_tool":
            let config = DeskGateConfig.load()
            if !config.enabled {
                emitPreToolResponse(provider: provider, outcome: .allow)
                return 0
            }
            switch stdinResult {
            case .tooLarge:
                let reason = "DeskGate denied hook call: payload exceeded \(maxStdinBytes) byte limit."
                appendEventLog("DENY session=\(provider.rawValue)-invalid agent=\(provider.displayAgentName) reason=payload_too_large")
                emitPreToolResponse(provider: provider, outcome: .deny(reason))
                return 0
            case .ok(let data):
                guard !data.isEmpty,
                      let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    let reason = "DeskGate denied hook call: malformed or empty hook JSON payload."
                    appendEventLog("DENY session=\(provider.rawValue)-invalid agent=\(provider.displayAgentName) reason=malformed_json")
                    emitPreToolResponse(provider: provider, outcome: .deny(reason))
                    return 0
                }
                return handlePreTool(provider: provider, payload: parsed, config: config)
            }

        case "stop":
            if case .ok(let data) = stdinResult,
               !data.isEmpty,
               let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                return handleStop(provider: provider, payload: parsed)
            }
            print("{}")
            return 0

        default:
            fputs("Unknown hook event: \(event)\n", stderr)
            return 1
        }
    }

    private enum StdinReadResult {
        case ok(Data)
        case tooLarge
    }

    private static func readBoundedStdin(maxBytes: Int) -> StdinReadResult {
        var data = Data()
        let chunkSize = 65_536
        var buf = [UInt8](repeating: 0, count: chunkSize)
        while true {
            let n = Darwin.read(STDIN_FILENO, &buf, chunkSize)
            if n < 0 {
                if errno == EINTR { continue }
                break
            }
            if n == 0 { break }
            if data.count + n > maxBytes {
                return .tooLarge
            }
            data.append(contentsOf: buf[0..<n])
        }
        return .ok(data)
    }

    private static func handlePreTool(provider: HookProvider, payload: [String: Any], config: DeskGateConfig) -> Int32 {
        let (toolName, args) = extractToolCall(from: payload, provider: provider)
        if toolName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let reason = "DeskGate denied hook call: missing required tool name in hook payload."
            appendEventLog("DENY session=\(provider.rawValue)-invalid agent=\(provider.displayAgentName) reason=missing_tool_name")
            emitPreToolResponse(provider: provider, outcome: .deny(reason))
            return 0
        }

        let classification = ToolClassifier.classify(toolName: toolName, args: args, config: config)
        if !classification.shouldGate {
            emitPreToolResponse(provider: provider, outcome: .allow)
            return 0
        }

        let sessionId = extractSessionId(from: payload, provider: provider) ?? "\(provider.rawValue)-ephemeral-\(UUID().uuidString)"
        let safeAction = redactActionSummaryForLog(classification.actionSummary)
        appendEventLog("HOOK pre-tool provider=\(provider.rawValue) session=\(sanitizeLogField(sessionId)) tool=\(sanitizeLogField(toolName)) action=\(safeAction)")

        let outcome = evaluateGateRequest(
            sessionId: sessionId,
            agentName: provider.displayAgentName,
            toolLabel: classification.toolLabel,
            actionSummary: classification.actionSummary,
            config: config
        )

        emitPreToolResponse(provider: provider, outcome: outcome)
        return 0
    }

    private static func handleStop(provider: HookProvider, payload: [String: Any]) -> Int32 {
        if let sessionId = extractSessionId(from: payload, provider: provider) {
            _ = LeaseManager.releaseLease(sessionId: sessionId, showToast: true)
        }
        print("{}")
        return 0
    }

    /// Shared decision engine used by both hooks and `desk-gate request`.
    static func evaluateGateRequest(
        sessionId: String,
        agentName: String,
        toolLabel: String,
        actionSummary: String,
        config: DeskGateConfig,
        forcePrompt: Bool = false
    ) -> GateOutcome {
        // Fast path: check existing session lease atomically before acquiring the HUD lock
        if !forcePrompt {
            switch LeaseManager.checkExistingLease(sessionId: sessionId) {
            case .active:
                return .allow
            case .revoked:
                return .deny("User revoked desktop control. Pause and ask the user before taking desktop control again.")
            case .lockFailed:
                return .deny("DeskGate could not verify lease state safely. Retry after checking ~/.config/desk-gate permissions.")
            case .none:
                break
            }
        }

        let lock = GateLock()
        guard lock.acquire() else {
            appendEventLog("DENY session=\(sanitizeLogField(sessionId)) agent=\(sanitizeLogField(agentName)) reason=gate_lock_failed")
            return .deny("DeskGate could not acquire its coordination lock safely. Check ~/.config/desk-gate permissions.")
        }
        defer { lock.release() }

        // Re-check after acquiring lock in case a parallel call in the same session just got approved
        if !forcePrompt {
            switch LeaseManager.checkExistingLease(sessionId: sessionId) {
            case .active:
                return .allow
            case .revoked:
                return .deny("User revoked desktop control. Pause and ask the user before taking desktop control again.")
            case .lockFailed:
                return .deny("DeskGate could not verify lease state safely. Retry after checking ~/.config/desk-gate permissions.")
            case .none:
                break
            }
        }

        // Reload fresh config in case user just changed it via HUD or CLI
        let freshConfig = DeskGateConfig.load()
        if !freshConfig.enabled && !forcePrompt {
            return .allow
        }

        let otherActive = LeaseManager.activeLeases().first(where: { $0.sessionId != sessionId })
        let queuedBehind: DesktopLease?
        let conflictNote: String?
        if freshConfig.exclusiveControl && !forcePrompt, let other = otherActive {
            appendEventLog("QUEUE session=\(sanitizeLogField(sessionId)) agent=\(sanitizeLogField(agentName)) waitingFor=\(sanitizeLogField(other.agentName))")
            queuedBehind = other
            conflictNote = nil
        } else {
            queuedBehind = nil
            conflictNote = otherActive.map { "\($0.agentName) currently holds desktop control" }
        }

        let decision = HUDRunner.promptForControl(
            sessionId: sessionId,
            agentName: agentName,
            toolLabel: toolLabel,
            actionSummary: actionSummary,
            conflictNote: conflictNote,
            queuedBehind: queuedBehind,
            config: freshConfig
        )

        switch decision {
        case .allow:
            let updatedConfig = DeskGateConfig.load()
            guard LeaseManager.grantLease(
                sessionId: sessionId,
                agentName: agentName,
                reason: actionSummary,
                config: updatedConfig
            ) != nil else {
                return .deny("DeskGate could not persist desktop lease safely. Check ~/.config/desk-gate permissions.")
            }
            return .allow

        case .deny(let reason):
            appendEventLog("DENY session=\(sanitizeLogField(sessionId)) agent=\(sanitizeLogField(agentName)) reason=\(sanitizeLogField(reason))")
            return .deny(reason)
        }
    }

    private static func extractSessionId(from payload: [String: Any], provider: HookProvider) -> String? {
        for key in ["conversationId", "session_id", "sessionId", "thread_id", "threadId"] {
            if let s = payload[key] as? String {
                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return "\(provider.rawValue)-\(trimmed)"
                }
            }
        }
        return nil
    }

    private static func extractToolCall(from payload: [String: Any], provider: HookProvider) -> (String, [String: Any]) {
        // Antigravity format: { toolCall: { name: "...", args: { ... } } }
        if let toolCall = payload["toolCall"] as? [String: Any] {
            let name = (toolCall["name"] as? String) ?? ""
            let args = (toolCall["args"] as? [String: Any]) ?? [:]
            return (name, args)
        }
        // Codex / Claude Code format: { tool_name: "...", tool_input: { ... } }
        let name = (payload["tool_name"] as? String) ?? (payload["toolName"] as? String) ?? ""
        if let input = payload["tool_input"] as? [String: Any] {
            return (name, input)
        }
        if let input = payload["toolInput"] as? [String: Any] {
            return (name, input)
        }
        if let inputStr = payload["tool_input"] as? String {
            return (name, ["command": inputStr])
        }
        return (name, [:])
    }

    private static func emitPreToolResponse(provider: HookProvider, outcome: GateOutcome) {
        let obj: [String: Any]
        switch provider {
        case .antigravity:
            switch outcome {
            case .allow:
                obj = ["decision": "allow"]
            case .deny(let reason):
                obj = ["decision": "deny", "reason": reason]
            }

        case .codex:
            switch outcome {
            case .allow:
                // Codex 0.174+ rejects `permissionDecision: "allow"` on PreToolUse;
                // returning `{}` with exit 0 is the documented allow response.
                obj = [:]
            case .deny(let reason):
                obj = [
                    "hookSpecificOutput": [
                        "hookEventName": "PreToolUse",
                        "permissionDecision": "deny",
                        "permissionDecisionReason": reason
                    ]
                ]
            }

        case .claude:
            switch outcome {
            case .allow:
                obj = [
                    "hookSpecificOutput": [
                        "hookEventName": "PreToolUse",
                        "permissionDecision": "allow"
                    ]
                ]
            case .deny(let reason):
                obj = [
                    "hookSpecificOutput": [
                        "hookEventName": "PreToolUse",
                        "permissionDecision": "deny",
                        "permissionDecisionReason": reason
                    ]
                ]
            }
        }

        if let data = try? JSONSerialization.data(withJSONObject: obj),
           let str = String(data: data, encoding: .utf8) {
            print(str)
        } else {
            print("{}")
        }
    }
}
