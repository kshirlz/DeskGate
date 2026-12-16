import Foundation

struct ToolClassification {
    let shouldGate: Bool
    let isDesktopTool: Bool
    let isReadOnly: Bool
    let toolLabel: String
    let actionSummary: String
}

enum ToolClassifier {
    /// agent-desktop subcommands that physically move the cursor, steal OS focus,
    /// or always require foreground interaction even if `--headed` was omitted.
    static let focusStealingAgentDesktopSubcommands: Set<String> = [
        "focus-window",
        "double-click",
        "triple-click",
        "hover",
        "drag",
        "mouse-move",
        "mouse-click",
        "mouse-down",
        "mouse-up",
        "mouse-wheel",
        "open-system-surface"
    ]

    /// agent-desktop subcommands that only inspect UI state without stealing focus or sending input.
    static let readOnlyAgentDesktopSubcommands: Set<String> = [
        "snapshot",
        "find",
        "screenshot",
        "get",
        "is",
        "list-windows",
        "list-displays",
        "list-apps",
        "list-surfaces",
        "list-notifications",
        "status",
        "skills",
        "trace",
        "help",
        "version",
        "wait",
        "permissions",
        "session"
    ]

    /// Shell wrapper prefixes to strip before identifying the real executable.
    static let wrapperCommands: Set<String> = [
        "env", "sudo", "nohup", "time", "command", "builtin", "exec"
    ]

    /// Inspects a tool call (name + raw args dictionary) and decides whether it touches the desktop.
    static func classify(toolName: String, args: [String: Any], config: DeskGateConfig) -> ToolClassification {
        let lowerName = toolName.lowercased()

        // 1. Shell & code-mode exec tool calls (run_command, Bash, exec, shell, exec_command, shell_command)
        if isShellTool(lowerName) {
            if let command = extractShellCommand(from: args) {
                let direct = classifyShellCommand(command, config: config)
                if direct.isDesktopTool || lowerName != "exec" {
                    return direct
                }
                return classifyCodeModeExec(command, config: config)
            }
            return ToolClassification(shouldGate: false, isDesktopTool: false, isReadOnly: true, toolLabel: toolName, actionSummary: "")
        }

        // 2. Codex Computer Use MCP / native tools
        if isComputerUseTool(lowerName) {
            let summary = summarizeComputerUse(toolName: toolName, args: args)
            return ToolClassification(
                shouldGate: true,
                isDesktopTool: true,
                isReadOnly: false,
                toolLabel: "Codex Computer Use",
                actionSummary: summary
            )
        }

        // 3. agent-desktop MCP tools (e.g. mcp__agent-desktop__click, mcp_agent_desktop_snapshot)
        if isAgentDesktopMCPTool(lowerName) {
            let subcommand = extractAgentDesktopMCPSubcommand(lowerName)
            let headed = (args["headed"] as? Bool) == true
            let activate = (args["activate"] as? Bool) == true
            let readOnly = !headed && readOnlyAgentDesktopSubcommands.contains(subcommand)
            let takesFocus = headed
                || (subcommand == "launch" && activate)
                || focusStealingAgentDesktopSubcommands.contains(subcommand)
            let shouldGate = takesFocus || (!readOnly && config.gateHeadless) || (readOnly && config.gateReadOnly)
            let summary = "agent-desktop" + (headed ? " --headed" : "") + " \(subcommand)"
            return ToolClassification(
                shouldGate: shouldGate,
                isDesktopTool: true,
                isReadOnly: readOnly,
                toolLabel: "agent-desktop (MCP)",
                actionSummary: summary
            )
        }

        return ToolClassification(shouldGate: false, isDesktopTool: false, isReadOnly: true, toolLabel: toolName, actionSummary: "")
    }

    static func isShellTool(_ lowerName: String) -> Bool {
        let shellNames: Set<String> = [
            "run_command", "bash", "exec", "shell", "exec_command", "shell_command", "terminal", "local_shell"
        ]
        return shellNames.contains(lowerName)
    }

    static func isComputerUseTool(_ lowerName: String) -> Bool {
        if lowerName.contains("computer_use") || lowerName.contains("computer-use") {
            return true
        }
        if lowerName == "computer" || lowerName.hasPrefix("mcp__cua") || lowerName.contains("skycomputeruse") {
            return true
        }
        return false
    }

    static func isAgentDesktopMCPTool(_ lowerName: String) -> Bool {
        return lowerName.contains("agent-desktop") || lowerName.contains("agent_desktop")
    }

    static func extractAgentDesktopMCPSubcommand(_ lowerName: String) -> String {
        if let range = lowerName.range(of: "agent-desktop__") {
            return String(lowerName[range.upperBound...]).replacingOccurrences(of: "_", with: "-")
        }
        if let range = lowerName.range(of: "agent_desktop__") {
            return String(lowerName[range.upperBound...]).replacingOccurrences(of: "_", with: "-")
        }
        if let range = lowerName.range(of: "agent_desktop_") {
            return String(lowerName[range.upperBound...]).replacingOccurrences(of: "_", with: "-")
        }
        if let range = lowerName.range(of: "agent-desktop_") {
            return String(lowerName[range.upperBound...]).replacingOccurrences(of: "_", with: "-")
        }
        return lowerName
    }

    static func extractShellCommand(from args: [String: Any]) -> String? {
        for key in ["CommandLine", "command", "cmd", "commandLine", "script", "code", "input"] {
            if let str = args[key] as? String, !str.isEmpty {
                return str
            }
            if let arr = args[key] as? [String], !arr.isEmpty {
                return arr.joined(separator: " ")
            }
        }
        return nil
    }

    /// Inspects Codex code-mode `exec` JavaScript cells (e.g. `await tools.exec_command({cmd:"agent-desktop --headed ..."})`)
    /// by extracting quoted string literals and classifying embedded `agent-desktop` commands or computer-use tool calls.
    static func classifyCodeModeExec(_ source: String, config: DeskGateConfig) -> ToolClassification {
        let lowerSource = source.lowercased()
        if lowerSource.contains("tools.computer_use") || lowerSource.contains("computer_use(") {
            return ToolClassification(
                shouldGate: true,
                isDesktopTool: true,
                isReadOnly: false,
                toolLabel: "Codex Computer Use",
                actionSummary: "computer_use"
            )
        }

        let literals = extractQuotedStringLiterals(from: source)
        var foundAny = false
        var needsGate = false
        var bestSummary = ""

        for literal in literals where literal.contains("agent-desktop") {
            let res = classifyShellCommand(literal, config: config)
            if res.isDesktopTool {
                foundAny = true
                if res.shouldGate {
                    needsGate = true
                    if bestSummary.isEmpty {
                        bestSummary = res.actionSummary
                    }
                } else if bestSummary.isEmpty {
                    bestSummary = res.actionSummary
                }
            }
        }

        if !foundAny {
            if let fallback = classifyIndirectAgentDesktopReference(source, toolLabel: "exec", config: config) {
                return fallback
            }
            return ToolClassification(shouldGate: false, isDesktopTool: false, isReadOnly: true, toolLabel: "exec", actionSummary: "")
        }

        if !needsGate,
           let fallback = classifyIndirectAgentDesktopReference(source, toolLabel: "exec", config: config),
           fallback.shouldGate {
            return fallback
        }

        return ToolClassification(
            shouldGate: needsGate,
            isDesktopTool: true,
            isReadOnly: !needsGate,
            toolLabel: "agent-desktop",
            actionSummary: bestSummary
        )
    }

    /// Catches indirect or dynamically constructed invocations such as `x=agent-desktop; "$x" --headed click ...`
    /// or JS template/concatenation expressions referencing `agent-desktop` alongside focus-taking flags/subcommands.
    private static func classifyIndirectAgentDesktopReference(_ text: String, toolLabel: String, config: DeskGateConfig) -> ToolClassification? {
        guard text.contains("agent-desktop") || text.contains("agent_desktop") else { return nil }
        let lower = text.lowercased()
        let hasFocusFlag = lower.contains("--headed") || (lower.contains("launch") && lower.contains("--activate"))
        let matchedFocusSub = focusStealingAgentDesktopSubcommands.first { sub in
            lower.range(of: #"(?<![a-z0-9_-])\#(sub)(?![a-z0-9_-])"#, options: .regularExpression) != nil
        }
        if hasFocusFlag || matchedFocusSub != nil {
            let summary = matchedFocusSub.map { "agent-desktop \($0)" } ?? "agent-desktop --headed"
            return ToolClassification(
                shouldGate: true,
                isDesktopTool: true,
                isReadOnly: false,
                toolLabel: "agent-desktop",
                actionSummary: summary
            )
        }
        return nil
    }

    private static func extractQuotedStringLiterals(from source: String) -> [String] {
        var results: [String] = []
        let chars = Array(source)
        var i = 0
        while i < chars.count {
            let quote = chars[i]
            if quote == "\"" || quote == "'" || quote == "`" {
                i += 1
                var buf = ""
                var escaped = false
                while i < chars.count {
                    let c = chars[i]
                    if escaped {
                        switch c {
                        case "n": buf.append("\n")
                        case "t": buf.append("\t")
                        default: buf.append(c)
                        }
                        escaped = false
                        i += 1
                        continue
                    }
                    if c == "\\" {
                        escaped = true
                        i += 1
                        continue
                    }
                    if c == quote {
                        i += 1
                        break
                    }
                    buf.append(c)
                    i += 1
                }
                if !buf.isEmpty {
                    results.append(buf)
                }
            } else {
                i += 1
            }
        }
        return results
    }

    static func summarizeComputerUse(toolName: String, args: [String: Any]) -> String {
        var shortTool = toolName
        if let idx = shortTool.range(of: "__", options: .backwards) {
            shortTool = String(shortTool[idx.upperBound...])
        }
        if let action = args["action"] as? String, !action.isEmpty {
            return "computer_use: \(action)"
        }
        if let app = args["app"] as? String, !app.isEmpty {
            return "\(shortTool) (\(app))"
        }
        if let text = args["text"] as? String, !text.isEmpty {
            let preview = text.count > 28 ? String(text.prefix(28)) + "…" : text
            return "\(shortTool): \"\(preview)\""
        }
        return shortTool
    }

    /// Parses a shell command line into segments and inspects each invocation of `agent-desktop`.
    static func classifyShellCommand(_ commandLine: String, config: DeskGateConfig) -> ToolClassification {
        let segments = splitShellSegments(commandLine)
        var foundAny = false
        var needsGate = false
        var bestSummary = ""

        for segment in segments {
            let tokens = tokenizeShellSegment(segment)
            guard !tokens.isEmpty else { continue }

            // Find the executable token after stripping leading env assignments (FOO=bar) and wrappers
            var idx = 0
            while idx < tokens.count {
                let tok = tokens[idx]
                if isEnvAssignment(tok) {
                    idx += 1
                    continue
                }
                if wrapperCommands.contains(tok) {
                    idx += 1
                    // Skip short flags on wrapper like `sudo -n`
                    while idx < tokens.count && tokens[idx].hasPrefix("-") {
                        idx += 1
                    }
                    continue
                }
                break
            }
            guard idx < tokens.count else { continue }

            let executable = (tokens[idx] as NSString).lastPathComponent

            // Unwrap nested shell invocations like `sh -c "agent-desktop click ..."`
            if ["sh", "bash", "zsh"].contains(executable),
               let cIdx = tokens[(idx + 1)...].firstIndex(where: { $0 == "-c" || $0 == "-lc" }),
               cIdx + 1 < tokens.count {
                let nested = classifyShellCommand(tokens[cIdx + 1], config: config)
                if nested.isDesktopTool {
                    foundAny = true
                    if nested.shouldGate {
                        needsGate = true
                        if bestSummary.isEmpty {
                            bestSummary = nested.actionSummary
                        }
                    } else if bestSummary.isEmpty {
                        bestSummary = nested.actionSummary
                    }
                }
                continue
            }

            guard executable == "agent-desktop" else { continue }

            foundAny = true
            let rest = Array(tokens.dropFirst(idx + 1))

            // Determine if --headed / --activate is passed or if subcommand steals focus/cursor
            let hasHeaded = rest.contains("--headed")
            let hasActivate = rest.contains("--activate")
            let subcommand = firstNonFlagSubcommand(in: rest)

            // Pure help/version flags never need gating
            if subcommand == nil && (rest.contains("--help") || rest.contains("-h") || rest.contains("--version") || rest.contains("-V")) {
                continue
            }

            let isReadOnly: Bool
            if hasHeaded {
                isReadOnly = false
            } else if let sub = subcommand {
                isReadOnly = readOnlyAgentDesktopSubcommands.contains(sub)
            } else {
                isReadOnly = true
            }

            let takesFocus = hasHeaded
                || (subcommand == "launch" && hasActivate)
                || (subcommand.map { focusStealingAgentDesktopSubcommands.contains($0) } ?? false)

            let summary = buildAgentDesktopSummary(subcommand: subcommand ?? "command", rest: rest)
            let shouldGateSegment = takesFocus || (!isReadOnly && config.gateHeadless) || (isReadOnly && config.gateReadOnly)
            if shouldGateSegment {
                needsGate = true
                if bestSummary.isEmpty {
                    bestSummary = summary
                }
            } else if bestSummary.isEmpty {
                bestSummary = summary
            }
        }

        if !foundAny {
            if let fallback = classifyIndirectAgentDesktopReference(commandLine, toolLabel: "shell", config: config) {
                return fallback
            }
            return ToolClassification(shouldGate: false, isDesktopTool: false, isReadOnly: true, toolLabel: "shell", actionSummary: "")
        }

        if !needsGate,
           let fallback = classifyIndirectAgentDesktopReference(commandLine, toolLabel: "shell", config: config),
           fallback.shouldGate {
            return fallback
        }

        return ToolClassification(
            shouldGate: needsGate,
            isDesktopTool: true,
            isReadOnly: !needsGate,
            toolLabel: "agent-desktop",
            actionSummary: bestSummary
        )
    }

    private static func firstNonFlagSubcommand(in args: [String]) -> String? {
        let flagsTakingValue: Set<String> = [
            "--screenshot", "--session", "--agent-id", "--trace",
            "-w", "--wait-for", "--wait-for-gone", "--wait-timeout"
        ]
        var i = 0
        while i < args.count {
            let tok = args[i]
            if flagsTakingValue.contains(tok) {
                i += 2
                continue
            }
            if tok.hasPrefix("-") {
                i += 1
                continue
            }
            return tok
        }
        return nil
    }

    private static func buildAgentDesktopSummary(subcommand: String, rest: [String]) -> String {
        let joined = rest.prefix(5).joined(separator: " ")
        let raw = "agent-desktop " + (joined.isEmpty ? subcommand : joined)
        if raw.count > 64 {
            return String(raw.prefix(61)) + "…"
        }
        return raw
    }

    private static func isEnvAssignment(_ token: String) -> Bool {
        guard let eq = token.firstIndex(of: "="), eq != token.startIndex else { return false }
        let name = token[..<eq]
        return name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    /// Splits a shell string on top-level `;`, `&&`, `||`, `|`, and newlines (ignoring quoted regions).
    private static func splitShellSegments(_ input: String) -> [String] {
        var segments: [String] = []
        var current = ""
        var inSingle = false
        var inDouble = false
        var escaped = false

        let chars = Array(input)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if escaped {
                current.append(c)
                escaped = false
                i += 1
                continue
            }
            if c == "\\" && !inSingle {
                escaped = true
                current.append(c)
                i += 1
                continue
            }
            if c == "'" && !inDouble {
                inSingle.toggle()
                current.append(c)
                i += 1
                continue
            }
            if c == "\"" && !inSingle {
                inDouble.toggle()
                current.append(c)
                i += 1
                continue
            }
            if !inSingle && !inDouble {
                if c == ";" || c == "\n" {
                    segments.append(current)
                    current = ""
                    i += 1
                    continue
                }
                if (c == "&" || c == "|") {
                    segments.append(current)
                    current = ""
                    if i + 1 < chars.count && chars[i + 1] == c {
                        i += 2
                    } else {
                        i += 1
                    }
                    continue
                }
            }
            current.append(c)
            i += 1
        }
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            segments.append(current)
        }
        return segments
    }

    /// Simple shell word tokenizer respecting single and double quotes.
    private static func tokenizeShellSegment(_ segment: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inSingle = false
        var inDouble = false
        var escaped = false

        for c in segment {
            if escaped {
                current.append(c)
                escaped = false
                continue
            }
            if c == "\\" && !inSingle {
                escaped = true
                continue
            }
            if c == "'" && !inDouble {
                inSingle.toggle()
                continue
            }
            if c == "\"" && !inSingle {
                inDouble.toggle()
                continue
            }
            if !inSingle && !inDouble && c.isWhitespace {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
                continue
            }
            current.append(c)
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }
}
