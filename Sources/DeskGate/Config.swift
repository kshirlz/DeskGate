import Foundation

enum GateMode: String, Codable, CaseIterable {
    case countdown
    case manual

    var displayName: String {
        switch self {
        case .countdown: return "Auto-Countdown"
        case .manual: return "Ask Every Time"
        }
    }
}

enum HUDPosition: String, Codable, CaseIterable {
    case notch = "notch"
    case topRight = "top-right"
    case topCenter = "top-center"
    case bottomRight = "bottom-right"

    var displayName: String {
        switch self {
        case .notch: return "Dynamic Notch"
        case .topRight: return "Top Right"
        case .topCenter: return "Top Center"
        case .bottomRight: return "Bottom Right"
        }
    }

    /// Primary choices shown in the visual Settings display picker.
    static var pickerCases: [HUDPosition] {
        [.notch, .topRight, .bottomRight]
    }
}

enum ToastKind: String {
    case done
    case stopped
}

struct DeskGateConfig: Codable, Equatable {
    /// "countdown" auto-approves after countdownSeconds unless denied/snoozed;
    /// "manual" waits for explicit Allow / Snooze / Deny.
    var mode: GateMode = .countdown

    /// Seconds before auto-approval in countdown mode (also used when a snooze finishes).
    var countdownSeconds: Int = 10

    /// Timeout in seconds when waiting in manual mode (denies cleanly on timeout).
    var manualTimeoutSeconds: Int = 90

    /// Snooze quick-button presets in seconds (e.g. [30, 60, 300]).
    var snoozePresets: [Int] = [30, 60, 300]

    /// Max total time (seconds) a single request can stay snoozed before politely denying.
    var maxSnoozeTotalSeconds: Int = 480

    /// Seconds of inactivity before an approved desktop lease automatically expires.
    var leaseIdleTimeoutSeconds: Int = 90

    /// If false (default), silent headless agent-desktop actions pass without prompting;
    /// DeskGate only prompts when an agent takes physical mouse/keyboard/window focus
    /// (Codex Computer Use, `agent-desktop --headed`, `focus-window`, `mouse-*`, etc.).
    var gateHeadless: Bool = false

    /// Legacy alias: if true, even read-only inspection queries (`snapshot`, `list-windows`) are gated.
    var gateReadOnly: Bool = false

    /// Show a live indicator while a lease is active.
    var showActiveIndicator: Bool = true

    /// Show a brief confirmation when a turn finishes or is stopped.
    var showDoneToast: Bool = true

    /// Play macOS sounds on request and completion.
    var soundEnabled: Bool = true
    var requestSound: String = "Ping"
    var doneSound: String = "Glass"

    /// HUD style & placement on the active display. Defaults to Dynamic Notch.
    var position: HUDPosition = .notch

    /// Enforce that strictly one agent can hold headed desktop control at a time.
    /// Other agents politely queue until the active lease finishes, and handoffs revoke prior leases.
    var exclusiveControl: Bool = true

    /// Max seconds a second agent waits quietly in queue before prompting the user for manual handoff.
    var queueWaitSeconds: Int = 60

    /// Master switch to temporarily bypass gating without editing hooks.
    var enabled: Bool = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.decodeIfPresent(GateMode.self, forKey: .mode) ?? .countdown
        countdownSeconds = try c.decodeIfPresent(Int.self, forKey: .countdownSeconds) ?? 10
        manualTimeoutSeconds = try c.decodeIfPresent(Int.self, forKey: .manualTimeoutSeconds) ?? 90
        snoozePresets = try c.decodeIfPresent([Int].self, forKey: .snoozePresets) ?? [30, 60, 300]
        maxSnoozeTotalSeconds = try c.decodeIfPresent(Int.self, forKey: .maxSnoozeTotalSeconds) ?? 480
        leaseIdleTimeoutSeconds = try c.decodeIfPresent(Int.self, forKey: .leaseIdleTimeoutSeconds) ?? 90
        gateHeadless = try c.decodeIfPresent(Bool.self, forKey: .gateHeadless) ?? false
        gateReadOnly = try c.decodeIfPresent(Bool.self, forKey: .gateReadOnly) ?? false
        showActiveIndicator = try c.decodeIfPresent(Bool.self, forKey: .showActiveIndicator) ?? true
        showDoneToast = try c.decodeIfPresent(Bool.self, forKey: .showDoneToast) ?? true
        soundEnabled = try c.decodeIfPresent(Bool.self, forKey: .soundEnabled) ?? true
        requestSound = try c.decodeIfPresent(String.self, forKey: .requestSound) ?? "Ping"
        doneSound = try c.decodeIfPresent(String.self, forKey: .doneSound) ?? "Glass"
        position = try c.decodeIfPresent(HUDPosition.self, forKey: .position) ?? .notch
        exclusiveControl = try c.decodeIfPresent(Bool.self, forKey: .exclusiveControl) ?? true
        queueWaitSeconds = try c.decodeIfPresent(Int.self, forKey: .queueWaitSeconds) ?? 60
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }

    static let availableSounds: [String] = [
        "Ping", "Glass", "Pop", "Tink", "Submarine", "Purr", "Hero", "Basso", "None"
    ]

    static var configDir: URL {
        if let custom = ProcessInfo.processInfo.environment["DESK_GATE_HOME"], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/desk-gate", isDirectory: true)
    }

    static var configFile: URL {
        configDir.appendingPathComponent("config.json")
    }

    static var leasesDir: URL {
        configDir.appendingPathComponent("leases", isDirectory: true)
    }

    static var lockFile: URL {
        configDir.appendingPathComponent("gate.lock")
    }

    static var logFile: URL {
        configDir.appendingPathComponent("events.log")
    }

    static func ensureDirectories() {
        let fm = FileManager.default
        try? fm.createDirectory(at: configDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: leasesDir, withIntermediateDirectories: true)
    }

    static func load() -> DeskGateConfig {
        ensureDirectories()
        guard let data = try? Data(contentsOf: configFile) else {
            let defaults = DeskGateConfig()
            defaults.save()
            return defaults
        }
        let decoder = JSONDecoder()
        if let decoded = try? decoder.decode(DeskGateConfig.self, from: data) {
            return decoded.clamped()
        }
        return DeskGateConfig()
    }

    func clamped() -> DeskGateConfig {
        var copy = self
        copy.countdownSeconds = max(1, min(60, copy.countdownSeconds))
        copy.manualTimeoutSeconds = max(10, min(300, copy.manualTimeoutSeconds))
        copy.maxSnoozeTotalSeconds = max(30, min(540, copy.maxSnoozeTotalSeconds))
        copy.leaseIdleTimeoutSeconds = max(15, min(600, copy.leaseIdleTimeoutSeconds))
        copy.queueWaitSeconds = max(0, min(300, copy.queueWaitSeconds))
        if copy.snoozePresets.isEmpty {
            copy.snoozePresets = [30, 60, 300]
        } else {
            copy.snoozePresets = Array(copy.snoozePresets.map { max(5, min(300, $0)) }.prefix(4))
        }
        return copy
    }

    @discardableResult
    func save() -> Bool {
        DeskGateConfig.ensureDirectories()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(self.clamped()) else { return false }
        do {
            try data.write(to: DeskGateConfig.configFile, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    mutating func setKey(_ key: String, value: String) -> Result<String, ConfigError> {
        switch key {
        case "mode":
            guard let parsed = GateMode(rawValue: value.lowercased()) else {
                return .failure(.invalidValue("mode must be 'countdown' or 'manual'"))
            }
            mode = parsed
        case "countdownSeconds", "countdown":
            guard let n = Int(value), n >= 1, n <= 60 else {
                return .failure(.invalidValue("countdownSeconds must be an integer between 1 and 60"))
            }
            countdownSeconds = n
        case "manualTimeoutSeconds", "manualTimeout":
            guard let n = Int(value), n >= 10, n <= 300 else {
                return .failure(.invalidValue("manualTimeoutSeconds must be between 10 and 300"))
            }
            manualTimeoutSeconds = n
        case "snoozePresets", "snooze":
            let parts = value.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard !parts.isEmpty else {
                return .failure(.invalidValue("snoozePresets must be comma-separated seconds, e.g. 30,60,120"))
            }
            snoozePresets = parts
        case "maxSnoozeTotalSeconds":
            guard let n = Int(value), n >= 30, n <= 540 else {
                return .failure(.invalidValue("maxSnoozeTotalSeconds must be between 30 and 540"))
            }
            maxSnoozeTotalSeconds = n
        case "leaseIdleTimeoutSeconds", "leaseTimeout":
            guard let n = Int(value), n >= 15, n <= 600 else {
                return .failure(.invalidValue("leaseIdleTimeoutSeconds must be between 15 and 600"))
            }
            leaseIdleTimeoutSeconds = n
        case "gateHeadless", "headless":
            guard let b = parseBool(value) else {
                return .failure(.invalidValue("gateHeadless must be true or false"))
            }
            gateHeadless = b
        case "gateReadOnly":
            guard let b = parseBool(value) else {
                return .failure(.invalidValue("gateReadOnly must be true or false"))
            }
            gateReadOnly = b
        case "showActiveIndicator":
            guard let b = parseBool(value) else {
                return .failure(.invalidValue("showActiveIndicator must be true or false"))
            }
            showActiveIndicator = b
        case "showDoneToast":
            guard let b = parseBool(value) else {
                return .failure(.invalidValue("showDoneToast must be true or false"))
            }
            showDoneToast = b
        case "soundEnabled", "sound":
            guard let b = parseBool(value) else {
                return .failure(.invalidValue("soundEnabled must be true or false"))
            }
            soundEnabled = b
        case "requestSound":
            requestSound = value
        case "doneSound":
            doneSound = value
        case "position":
            guard let pos = HUDPosition(rawValue: value.lowercased()) else {
                return .failure(.invalidValue("position must be notch, top-right, top-center, or bottom-right"))
            }
            position = pos
        case "exclusiveControl", "exclusive":
            guard let b = parseBool(value) else {
                return .failure(.invalidValue("exclusiveControl must be true or false"))
            }
            exclusiveControl = b
        case "queueWaitSeconds", "queueWait":
            guard let n = Int(value), n >= 0, n <= 300 else {
                return .failure(.invalidValue("queueWaitSeconds must be between 0 and 300"))
            }
            queueWaitSeconds = n
        case "enabled":
            guard let b = parseBool(value) else {
                return .failure(.invalidValue("enabled must be true or false"))
            }
            enabled = b
        default:
            return .failure(.unknownKey(key))
        }
        save()
        return .success("Updated \(key) = \(value)")
    }

    private func parseBool(_ str: String) -> Bool? {
        switch str.lowercased() {
        case "true", "1", "yes", "on": return true
        case "false", "0", "no", "off": return false
        default: return nil
        }
    }
}

enum ConfigError: Error, CustomStringConvertible {
    case unknownKey(String)
    case invalidValue(String)

    var description: String {
        switch self {
        case .unknownKey(let k): return "Unknown config key: \(k)"
        case .invalidValue(let msg): return msg
        }
    }
}

func formatDurationShort(_ seconds: Int) -> String {
    if seconds >= 60 && seconds % 60 == 0 {
        return "\(seconds / 60)m"
    }
    if seconds >= 60 {
        return "\(seconds / 60)m \(seconds % 60)s"
    }
    return "\(seconds)s"
}

func formatDurationVerbose(_ seconds: Int) -> String {
    if seconds >= 60 && seconds % 60 == 0 {
        return "\(seconds / 60) min"
    }
    return "\(seconds) sec"
}

// MARK: - Event Logging & Log Reader

func appendEventLog(_ message: String) {
    DeskGateConfig.ensureDirectories()
    let formatter = ISO8601DateFormatter()
    let line = "[\(formatter.string(from: Date()))] \(message)\n"
    let url = DeskGateConfig.logFile
    if let handle = try? FileHandle(forWritingTo: url) {
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        if let data = line.data(using: .utf8) {
            try? handle.write(contentsOf: data)
        }
    } else {
        try? line.write(to: url, atomically: true, encoding: .utf8)
    }
    // Keep log compact (< 128 KB)
    if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
       let size = attrs[.size] as? NSNumber,
       size.intValue > 131_072,
       let content = try? String(contentsOf: url, encoding: .utf8) {
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
        let trimmed = lines.suffix(300).joined(separator: "\n")
        try? trimmed.write(to: url, atomically: true, encoding: .utf8)
    }
}

enum ActivityCategory: String, CaseIterable {
    case allowed
    case snoozed
    case stopped
    case denied
    case released
    case silent
}

struct ActivityLogEntry: Identifiable, Hashable {
    let id: String
    let timestamp: Date?
    let timeString: String
    let title: String
    let subtitle: String
    let badge: String
    let category: ActivityCategory
    let rawLine: String
}

enum ActivityLogStore {
    static func load(limit: Int = 100) -> [ActivityLogEntry] {
        guard let content = try? String(contentsOf: DeskGateConfig.logFile, encoding: .utf8) else {
            return []
        }
        let iso = ISO8601DateFormatter()
        let timeFmt = DateFormatter()
        timeFmt.dateFormat = "HH:mm:ss"

        let lines = content.split(separator: "\n").map(String.init).reversed()
        var entries: [ActivityLogEntry] = []

        for (idx, line) in lines.prefix(limit).enumerated() {
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            var date: Date?
            var body = line
            if line.hasPrefix("["), let close = line.firstIndex(of: "]") {
                let ts = String(line[line.index(after: line.startIndex)..<close])
                date = iso.date(from: ts)
                let after = line.index(after: close)
                body = String(line[after...]).trimmingCharacters(in: .whitespaces)
            }
            let timeStr = date.map { timeFmt.string(from: $0) } ?? "--:--:--"

            // Skip raw low-level HOOK noise if we want clean human timeline, or parse meaningfully
            if body.hasPrefix("HOOK ") {
                continue
            }

            let entry = parseBody(body, id: "\(idx)-\(timeStr)-\(body.hashValue)", date: date, timeStr: timeStr, raw: line)
            entries.append(entry)
        }
        return entries
    }

    static func clear() {
        try? "".write(to: DeskGateConfig.logFile, atomically: true, encoding: .utf8)
    }

    static func fileSizeDescription() -> String {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: DeskGateConfig.logFile.path),
              let size = attrs[.size] as? NSNumber else {
            return "Empty"
        }
        let bytes = size.intValue
        if bytes < 1024 {
            return "\(bytes) B"
        }
        return "\(bytes / 1024) KB"
    }

    private static func extractField(_ key: String, from body: String) -> String? {
        guard let range = body.range(of: "\(key)=") else { return nil }
        let tail = body[range.upperBound...]
        if key == "reason" || key == "action" {
            return String(tail).trimmingCharacters(in: .whitespaces)
        }
        if let space = tail.firstIndex(of: " ") {
            return String(tail[..<space])
        }
        return String(tail)
    }

    private static func parseBody(_ body: String, id: String, date: Date?, timeStr: String, raw: String) -> ActivityLogEntry {
        let agent = extractField("agent", from: body) ?? "Agent"
        if body.hasPrefix("GRANT") {
            let reason = extractField("reason", from: body) ?? "Desktop automation"
            return ActivityLogEntry(
                id: id,
                timestamp: date,
                timeString: timeStr,
                title: "\(agent) granted desktop control",
                subtitle: HumanActionFormatter.describe(actionSummary: reason, toolLabel: "agent-desktop"),
                badge: "Allowed",
                category: .allowed,
                rawLine: raw
            )
        }
        if body.hasPrefix("SNOOZE") {
            let secs = Int(extractField("seconds", from: body) ?? "30") ?? 30
            return ActivityLogEntry(
                id: id,
                timestamp: date,
                timeString: timeStr,
                title: "\(agent) snoozed for \(formatDurationShort(secs))",
                subtitle: "Collapsed while waiting for user",
                badge: "Snoozed",
                category: .snoozed,
                rawLine: raw
            )
        }
        if body.hasPrefix("REVOKE") {
            return ActivityLogEntry(
                id: id,
                timestamp: date,
                timeString: timeStr,
                title: "Stopped \(agent) desktop control",
                subtitle: "Manually stopped by user",
                badge: "Stopped",
                category: .stopped,
                rawLine: raw
            )
        }
        if body.hasPrefix("RELEASE") {
            return ActivityLogEntry(
                id: id,
                timestamp: date,
                timeString: timeStr,
                title: "\(agent) finished desktop turn",
                subtitle: "Desktop control lease released cleanly",
                badge: "Released",
                category: .released,
                rawLine: raw
            )
        }
        if body.hasPrefix("DENY") {
            let reason = extractField("reason", from: body) ?? "Declined by user"
            return ActivityLogEntry(
                id: id,
                timestamp: date,
                timeString: timeStr,
                title: "\(agent) request denied",
                subtitle: reason,
                badge: "Denied",
                category: .denied,
                rawLine: raw
            )
        }
        if body.hasPrefix("QUEUE") {
            let waitingFor = extractField("waitingFor", from: body) ?? "another agent"
            return ActivityLogEntry(
                id: id,
                timestamp: date,
                timeString: timeStr,
                title: "\(agent) queued behind \(waitingFor)",
                subtitle: "Waiting for single-agent desktop lock to clear",
                badge: "Queued",
                category: .snoozed,
                rawLine: raw
            )
        }
        return ActivityLogEntry(
            id: id,
            timestamp: date,
            timeString: timeStr,
            title: body,
            subtitle: "DeskGate event",
            badge: "Event",
            category: .silent,
            rawLine: raw
        )
    }
}

// MARK: - Connected Agent Hook Inspector

struct AgentHookInfo: Identifiable {
    let id: String
    let name: String
    let subtitle: String
    let configPath: String
    let agentKey: String // "codex", "gemini", or "claude"
    let isHooked: Bool
    let needsApproval: Bool
    let approvalHint: String?
}

enum HookInspector {
    static func inspectAll() -> [AgentHookInfo] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let codexPath = "\(home)/.codex/hooks.json"
        let codexConfigPath = "\(home)/.codex/config.toml"
        let geminiPath = "\(home)/.gemini/config/hooks.json"
        let claudePath = "\(home)/.claude/settings.json"

        let codexHooked = fileContainsDeskGate(codexPath)
        let codexTrusted = codexHooked && codexHooksHaveTrustEntry(hooksPath: codexPath, configTomlPath: codexConfigPath)

        return [
            AgentHookInfo(
                id: "codex",
                name: "Codex",
                subtitle: "Computer Use & agent-desktop",
                configPath: codexPath,
                agentKey: "codex",
                isHooked: codexHooked,
                needsApproval: codexHooked && !codexTrusted,
                approvalHint: (codexHooked && !codexTrusted) ? "Run /hooks in Codex CLI (or Codex app → Settings → Hooks) to approve DeskGate" : nil
            ),
            AgentHookInfo(
                id: "gemini",
                name: "Gemini / Antigravity",
                subtitle: "agent-desktop & MCP",
                configPath: geminiPath,
                agentKey: "gemini",
                isHooked: fileContainsDeskGate(geminiPath),
                needsApproval: false,
                approvalHint: nil
            ),
            AgentHookInfo(
                id: "claude",
                name: "Claude Code",
                subtitle: "Bash agent-desktop & MCP",
                configPath: claudePath,
                agentKey: "claude",
                isHooked: fileContainsDeskGate(claudePath),
                needsApproval: false,
                approvalHint: nil
            ),
        ]
    }

    private static func fileContainsDeskGate(_ path: String) -> Bool {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return false }
        return text.contains("desk-gate")
    }

    /// Codex 0.174+ requires user-level hooks in `~/.codex/hooks.json` to be approved via `/hooks`
    /// (persisted under `[hooks.state."...hooks.json:..."]` with `trusted_hash` or `trusted_content_hash` in `~/.codex/config.toml`).
    private static func codexHooksHaveTrustEntry(hooksPath: String, configTomlPath: String) -> Bool {
        guard let toml = try? String(contentsOfFile: configTomlPath, encoding: .utf8) else { return false }
        let hasHooksState = toml.contains("[hooks.state") || toml.contains("hooks.state.")
        let hasHooksFileRef = toml.contains("hooks.json")
        let hasTrustedHash = toml.contains("trusted_hash") || toml.contains("trusted_content_hash")
        return hasHooksState && hasHooksFileRef && hasTrustedHash
    }

    /// Safely installs or updates DeskGate hooks for Codex, Gemini, and/or Claude Code
    /// without overwriting existing user hooks (such as `dcg`).
    static func installHooks(targets: Set<String>, binaryPath: String = "\(FileManager.default.homeDirectoryForCurrentUser.path)/.local/bin/desk-gate") -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var results: [String] = []

        if targets.contains("codex") {
            let path = "\(home)/.codex/hooks.json"
            if installCodexOrClaudeHooks(path: path, provider: "codex", binaryPath: binaryPath, wrapInSettings: false) {
                results.append("Codex: installed -> \(path)")
            } else {
                results.append("Codex: failed -> \(path)")
            }
        }

        if targets.contains("gemini") {
            let path = "\(home)/.gemini/config/hooks.json"
            if installGeminiHooks(path: path, binaryPath: binaryPath) {
                results.append("Gemini: installed -> \(path)")
            } else {
                results.append("Gemini: failed -> \(path)")
            }
        }

        if targets.contains("claude") {
            let path = "\(home)/.claude/settings.json"
            if installCodexOrClaudeHooks(path: path, provider: "claude", binaryPath: binaryPath, wrapInSettings: true) {
                results.append("Claude Code: installed -> \(path)")
            } else {
                results.append("Claude Code: failed -> \(path)")
            }
        }

        return results
    }

    private static func installCodexOrClaudeHooks(path: String, provider: String, binaryPath: String, wrapInSettings: Bool) -> Bool {
        let url = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

        var root: [String: Any] = [:]
        if let data = try? Data(contentsOf: url),
           let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            root = parsed
        }

        var hooksObj = (root["hooks"] as? [String: Any]) ?? [:]
        let preCmd = "\(binaryPath) hook \(provider) pre-tool"
        let stopCmd = "\(binaryPath) hook \(provider) stop"

        let preEntry: [String: Any] = [
            "matcher": "Bash|exec|shell|shell_command|exec_command|local_shell|.*computer[_-]?use.*|.*agent[_-]?desktop.*",
            "hooks": [
                [
                    "type": "command",
                    "command": preCmd,
                    "timeout": 600
                ]
            ]
        ]

        let stopEntry: [String: Any] = [
            "matcher": ".*",
            "hooks": [
                [
                    "type": "command",
                    "command": stopCmd,
                    "timeout": 15
                ]
            ]
        ]

        hooksObj["PreToolUse"] = upsertHookEntry(in: hooksObj["PreToolUse"] as? [[String: Any]] ?? [], replacement: preEntry, matchSubstring: "desk-gate hook \(provider) pre-tool")
        hooksObj["Stop"] = upsertHookEntry(in: hooksObj["Stop"] as? [[String: Any]] ?? [], replacement: stopEntry, matchSubstring: "desk-gate hook \(provider) stop")
        root["hooks"] = hooksObj

        guard let out = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else {
            return false
        }
        do {
            try out.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private static func upsertHookEntry(in list: [[String: Any]], replacement: [String: Any], matchSubstring: String) -> [[String: Any]] {
        var result: [[String: Any]] = []
        var replaced = false
        for item in list {
            let subhooks = item["hooks"] as? [[String: Any]] ?? []
            let matches = subhooks.contains { ($0["command"] as? String)?.contains(matchSubstring) == true }
            if matches {
                if !replaced {
                    result.append(replacement)
                    replaced = true
                }
            } else {
                result.append(item)
            }
        }
        if !replaced {
            result.append(replacement)
        }
        return result
    }

    private static func installGeminiHooks(path: String, binaryPath: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

        var root: [String: Any] = [:]
        if let data = try? Data(contentsOf: url),
           let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            root = parsed
        }

        root["desk-gate"] = [
            "PreToolUse": [
                [
                    "matcher": "run_command|.*computer[_-]?use.*|.*agent[_-]?desktop.*",
                    "hooks": [
                        [
                            "type": "command",
                            "command": "\(binaryPath) hook antigravity pre-tool",
                            "timeout": 600
                        ]
                    ]
                ]
            ],
            "Stop": [
                [
                    "type": "command",
                    "command": "\(binaryPath) hook antigravity stop",
                    "timeout": 15
                ]
            ]
        ]

        guard let out = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else {
            return false
        }
        do {
            try out.write(to: url, options: .atomic)
            // Also symlink hooks.json into any T3 Code isolated Antigravity profile directories
            // (matching how T3 Code symlinks mcp_config.json and skills from ~/.gemini/config/).
            let t3ProvidersDir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".t3/userdata/providers/antigravity", isDirectory: true)
            if let profiles = try? FileManager.default.contentsOfDirectory(at: t3ProvidersDir, includingPropertiesForKeys: nil) {
                for profile in profiles {
                    let cfgDir = profile.appendingPathComponent("config", isDirectory: true)
                    var isDir: ObjCBool = false
                    if FileManager.default.fileExists(atPath: cfgDir.path, isDirectory: &isDir), isDir.boolValue {
                        let linkURL = cfgDir.appendingPathComponent("hooks.json")
                        if FileManager.default.fileExists(atPath: linkURL.path) || (try? FileManager.default.destinationOfSymbolicLink(atPath: linkURL.path)) != nil {
                            try? FileManager.default.removeItem(at: linkURL)
                        }
                        try? FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: url)
                    }
                }
            }
            return true
        } catch {
            return false
        }
    }

    /// Ensures `~/.local/bin/desk-gate` points to the current executable (e.g. inside DeskGate.app)
    /// and installs DeskGate hooks for Codex, Gemini / Antigravity, and Claude Code.
    static func installCLIAndHooks() -> String {
        let fm = FileManager.default
        let binDir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin", isDirectory: true)
        let cliLink = binDir.appendingPathComponent("desk-gate")
        try? fm.createDirectory(at: binDir, withIntermediateDirectories: true)

        if let exePath = Bundle.main.executablePath, !exePath.isEmpty {
            let resolvedExe = URL(fileURLWithPath: exePath).resolvingSymlinksInPath()
            let currentDest = (try? fm.destinationOfSymbolicLink(atPath: cliLink.path))
            if currentDest != resolvedExe.path && cliLink.path != resolvedExe.path {
                try? fm.removeItem(at: cliLink)
                try? fm.createSymbolicLink(at: cliLink, withDestinationURL: resolvedExe)
            }
        }

        let results = installHooks(targets: ["codex", "gemini", "claude"], binaryPath: cliLink.path)
        let okCount = results.filter { $0.contains("installed") }.count
        return "Installed CLI & hooks (\(okCount)/3 agents)"
    }

    static let globalAgentRuleSnippet = """
    ## Desktop Control (DeskGate)
    - Desktop automation (`agent-desktop` and `computer_use`) is gated by `desk-gate`, which warns the user before control begins and notifies them when the turn finishes.
    - Prefer read-only inspection (`agent-desktop snapshot`, `list-windows`, `screenshot`) before mutating UI actions, and batch desktop actions in a single turn so the user is only prompted once.
    - If a desktop tool call is denied or revoked by `desk-gate`, stop attempting desktop control immediately, tell the user what you need to do on screen, and wait for their confirmation before retrying.
    """
}
