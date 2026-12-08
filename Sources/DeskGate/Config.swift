import Foundation

enum GateMode: String, Codable, CaseIterable {
    case countdown
    case manual

    var displayName: String {
        switch self {
        case .countdown: return "Auto-Countdown"
        case .manual: return "Require Approval"
        }
    }
}

enum HUDPosition: String, Codable, CaseIterable {
    case topRight = "top-right"
    case topCenter = "top-center"
    case bottomRight = "bottom-right"

    var displayName: String {
        switch self {
        case .topRight: return "Top Right"
        case .topCenter: return "Top Center"
        case .bottomRight: return "Bottom Right"
        }
    }
}

struct DeskGateConfig: Codable {
    /// "countdown" auto-approves after countdownSeconds unless denied/snoozed;
    /// "manual" waits for explicit Allow / Snooze / Deny.
    var mode: GateMode = .countdown

    /// Seconds before auto-approval in countdown mode (also used when a snooze finishes).
    var countdownSeconds: Int = 5

    /// Timeout in seconds when waiting in manual mode (denies cleanly on timeout).
    var manualTimeoutSeconds: Int = 90

    /// Snooze quick-button presets in seconds (e.g. [30, 60, 120]).
    var snoozePresets: [Int] = [30, 60, 120]

    /// Max total time (seconds) a single request can stay snoozed before politely denying.
    var maxSnoozeTotalSeconds: Int = 480

    /// Seconds of inactivity before an approved desktop lease automatically expires.
    var leaseIdleTimeoutSeconds: Int = 90

    /// If false, read-only agent-desktop commands (snapshot, list-windows, etc.) pass without prompting.
    var gateReadOnly: Bool = false

    /// Show a floating "Agent has control" pill while a lease is active.
    var showActiveIndicator: Bool = true

    /// Show a brief "Agent is done — desktop is yours" toast when a turn finishes.
    var showDoneToast: Bool = true

    /// Play macOS sounds on request and completion.
    var soundEnabled: Bool = true
    var requestSound: String = "Ping"
    var doneSound: String = "Glass"

    /// HUD placement on the active display.
    var position: HUDPosition = .topRight

    /// Master switch to temporarily bypass gating without editing hooks.
    var enabled: Bool = true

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
        if copy.snoozePresets.isEmpty {
            copy.snoozePresets = [30, 60, 120]
        } else {
            copy.snoozePresets = copy.snoozePresets.map { max(5, min(300, $0)) }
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
                return .failure(.invalidValue("position must be top-right, top-center, or bottom-right"))
            }
            position = pos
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
