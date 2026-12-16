import Foundation
import Darwin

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

    /// When true, mirrors prompts, active control pills, and completion toasts across every connected display.
    var showOnAllDisplays: Bool = true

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
        showOnAllDisplays = try c.decodeIfPresent(Bool.self, forKey: .showOnAllDisplays) ?? true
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

    static var leaseStateLockFile: URL {
        configDir.appendingPathComponent("lease-state.lock")
    }

    static var logFile: URL {
        configDir.appendingPathComponent("events.log")
    }

    static func ensureDirectories() {
        SecureFileIO.ensurePrivateDirectory(configDir)
        SecureFileIO.ensurePrivateDirectory(leasesDir)
    }

    static func load() -> DeskGateConfig {
        ensureDirectories()
        guard let data = SecureFileIO.readRegularFile(at: configFile) else {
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
        return SecureFileIO.writePrivateFile(data, to: DeskGateConfig.configFile, permissions: 0o600)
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
        case "showOnAllDisplays", "allDisplays", "allScreens":
            guard let b = parseBool(value) else {
                return .failure(.invalidValue("showOnAllDisplays must be true or false"))
            }
            showOnAllDisplays = b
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

// MARK: - Secure Local File I/O & Log Sanitization

enum SecureFileIO {
    /// Ensures `url` (and `configDir` if `url` is a child of it) is a real, non-symlink directory
    /// owned by the current user with `0700` permissions. Returns `false` if tampered or invalid.
    @discardableResult
    static func ensurePrivateDirectory(_ url: URL) -> Bool {
        let normalized = url.standardizedFileURL
        // If this is a subdirectory inside configDir (e.g. leasesDir), validate configDir first
        let cfgDir = DeskGateConfig.configDir.standardizedFileURL
        if normalized.path != cfgDir.path && normalized.path.hasPrefix(cfgDir.path + "/") {
            guard ensureSinglePrivateDirectory(cfgDir) else { return false }
        }
        return ensureSinglePrivateDirectory(normalized)
    }

    private static func ensureSinglePrivateDirectory(_ url: URL) -> Bool {
        let fm = FileManager.default
        var st = stat()
        if lstat(url.path, &st) == 0 {
            guard (st.st_mode & S_IFMT) == S_IFDIR, st.st_uid == getuid() else {
                return false
            }
            return chmod(url.path, 0o700) == 0
        }
        guard errno == ENOENT else { return false }
        do {
            try fm.createDirectory(
                at: url,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            return false
        }
        guard lstat(url.path, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFDIR,
              st.st_uid == getuid() else {
            return false
        }
        return chmod(url.path, 0o700) == 0
    }

    /// Reads a regular file owned by the current user without following symlinks on parent dir or file.
    static func readRegularFile(at url: URL, maxBytes: Int = 2 * 1024 * 1024) -> Data? {
        guard ensurePrivateDirectory(url.deletingLastPathComponent()) else { return nil }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var st = stat()
        guard fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_uid == getuid() else {
            return nil
        }

        let fileSize = Int(st.st_size)
        guard fileSize >= 0 && fileSize <= maxBytes else { return nil }
        if fileSize == 0 { return Data() }

        var data = Data(count: fileSize)
        let bytesRead = data.withUnsafeMutableBytes { ptr -> Int in
            guard let base = ptr.baseAddress else { return -1 }
            var total = 0
            while total < fileSize {
                let n = read(fd, base.advanced(by: total), fileSize - total)
                if n <= 0 { break }
                total += n
            }
            return total
        }
        guard bytesRead >= 0 else { return nil }
        if bytesRead < fileSize {
            data.removeSubrange(bytesRead..<fileSize)
        }
        return data
    }

    /// Atomically writes a private file with restrictive POSIX permissions using `O_CREAT | O_EXCL | O_NOFOLLOW`,
    /// refusing to traverse symlinked directories or replace symlinks / files owned by another user.
    @discardableResult
    static func writePrivateFile(_ data: Data, to url: URL, permissions: mode_t = 0o600) -> Bool {
        let dir = url.deletingLastPathComponent()
        guard ensurePrivateDirectory(dir) else { return false }

        var existing = stat()
        if lstat(url.path, &existing) == 0 {
            guard (existing.st_mode & S_IFMT) == S_IFREG, existing.st_uid == getuid() else {
                return false
            }
        }

        let tempURL = dir.appendingPathComponent(".\(url.lastPathComponent).tmp.\(UUID().uuidString)")
        let fd = open(tempURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, permissions)
        guard fd >= 0 else { return false }

        let wroteAll: Bool = data.withUnsafeBytes { ptr in
            guard let base = ptr.baseAddress else { return true }
            var remaining = data.count
            var offset = 0
            while remaining > 0 {
                let n = write(fd, base.advanced(by: offset), remaining)
                if n <= 0 { return false }
                offset += n
                remaining -= n
            }
            return true
        }
        _ = fchmod(fd, permissions)
        let closedOk = (close(fd) == 0)

        guard wroteAll && closedOk else {
            _ = unlink(tempURL.path)
            return false
        }
        if rename(tempURL.path, url.path) != 0 {
            _ = unlink(tempURL.path)
            return false
        }
        return true
    }

    /// Opens an existing or newly created lock file safely (no symlinked parent dir or file, owner verified, 0600).
    static func openPrivateLockFile(at url: URL) -> Int32 {
        guard ensurePrivateDirectory(url.deletingLastPathComponent()) else { return -1 }
        let fd = open(url.path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return -1 }

        var st = stat()
        guard fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_uid == getuid() else {
            close(fd)
            return -1
        }
        _ = fchmod(fd, 0o600)
        return fd
    }
}

func sanitizeLogField(_ raw: String) -> String {
    var out = ""
    out.reserveCapacity(raw.count)
    for scalar in raw.unicodeScalars {
        if scalar.value < 0x20 || scalar.value == 0x7F {
            out.append(" ")
        } else {
            out.unicodeScalars.append(scalar)
        }
    }
    return out.trimmingCharacters(in: .whitespaces)
}

/// Redacts potentially sensitive typed or set-value text before persisting action summaries to leases or logs.
func redactActionSummaryForLog(_ summary: String) -> String {
    let cleaned = sanitizeLogField(summary)
    if cleaned.hasPrefix("agent-desktop ") {
        let tokens = cleaned.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        let sensitiveSubcommands: Set<String> = [
            "type", "set-value", "set_value", "paste", "fill", "input", "clipboard"
        ]
        if let idx = tokens.firstIndex(where: { sensitiveSubcommands.contains($0.lowercased()) }),
           idx + 1 < tokens.count {
            let sub = tokens[idx].lowercased()
            if (sub == "set-value" || sub == "set_value") && idx + 2 < tokens.count {
                // Keep target identifier (`set-value <target>`), redact the value argument(s)
                let prefix = tokens[0...(idx + 1)].joined(separator: " ")
                return "\(prefix) [redacted]"
            }
            let prefix = tokens[0...idx].joined(separator: " ")
            return "\(prefix) [redacted]"
        }
    }
    if let range = cleaned.range(of: ": \"") {
        return String(cleaned[..<range.lowerBound]) + ": [redacted]"
    }
    return cleaned
}

// MARK: - Event Logging & Log Reader

func appendEventLog(_ message: String) {
    let url = DeskGateConfig.logFile
    guard SecureFileIO.ensurePrivateDirectory(url.deletingLastPathComponent()) else { return }
    let formatter = ISO8601DateFormatter()
    let safeMessage = sanitizeLogField(message)
    let line = "[\(formatter.string(from: Date()))] \(safeMessage)\n"

    let fd = open(url.path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { return }

    var st = stat()
    let validFile = (fstat(fd, &st) == 0) && ((st.st_mode & S_IFMT) == S_IFREG) && (st.st_uid == getuid())
    if validFile, let data = line.data(using: .utf8) {
        _ = fchmod(fd, 0o600)
        data.withUnsafeBytes { ptr in
            guard let base = ptr.baseAddress else { return }
            var offset = 0
            while offset < data.count {
                let n = write(fd, base.advanced(by: offset), data.count - offset)
                if n <= 0 { break }
                offset += n
            }
        }
    }
    let currentSize = st.st_size
    close(fd)

    // Keep log compact (< 128 KB)
    if validFile && currentSize > 131_072,
       let rawData = SecureFileIO.readRegularFile(at: url),
       let content = String(data: rawData, encoding: .utf8) {
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
        let trimmed = lines.suffix(300).joined(separator: "\n")
        if let outData = trimmed.data(using: .utf8) {
            SecureFileIO.writePrivateFile(outData, to: url, permissions: 0o600)
        }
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

    /// Safely shell-escapes `binaryPath` when it contains whitespace or shell metacharacters,
    /// while preserving clean unquoted paths for safe POSIX paths (so existing Codex hook hashes stay stable).
    static func shellEscapeCommandPath(_ path: String) -> String {
        let safeScalars = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_./~-")
        if !path.isEmpty && path.unicodeScalars.allSatisfy({ safeScalars.contains($0) }) {
            return path
        }
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func loadExistingJSONDictionary(at url: URL) -> Result<[String: Any], Error> {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else {
            return .success([:])
        }
        do {
            let data = try Data(contentsOf: url)
            if data.isEmpty || String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true {
                return .success([:])
            }
            guard let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return .failure(NSError(domain: "DeskGate", code: 2, userInfo: [NSLocalizedDescriptionKey: "Existing file is not a JSON object: \(url.path)"]))
            }
            return .success(parsed)
        } catch {
            return .failure(error)
        }
    }

    private static func installCodexOrClaudeHooks(path: String, provider: String, binaryPath: String, wrapInSettings: Bool) -> Bool {
        let url = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

        // Never overwrite an unreadable or malformed settings/hooks JSON file with an empty object.
        var root: [String: Any]
        switch loadExistingJSONDictionary(at: url) {
        case .success(let parsed):
            root = parsed
        case .failure(let err):
            fputs("DeskGate refused to overwrite malformed JSON at \(path): \(err.localizedDescription)\n", stderr)
            return false
        }

        if let existingHooks = root["hooks"], !(existingHooks is [String: Any]) {
            fputs("DeskGate refused to overwrite non-object 'hooks' field in \(path)\n", stderr)
            return false
        }
        var hooksObj = (root["hooks"] as? [String: Any]) ?? [:]
        let quotedBin = shellEscapeCommandPath(binaryPath)
        let preCmd = "\(quotedBin) hook \(provider) pre-tool"
        let stopCmd = "\(quotedBin) hook \(provider) stop"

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

        var existingPre: [[String: Any]] = []
        if let rawPre = hooksObj["PreToolUse"] {
            guard let typedPre = rawPre as? [[String: Any]] else {
                fputs("DeskGate refused to overwrite non-array 'hooks.PreToolUse' field in \(path)\n", stderr)
                return false
            }
            existingPre = typedPre
        }
        var existingStop: [[String: Any]] = []
        if let rawStop = hooksObj["Stop"] {
            guard let typedStop = rawStop as? [[String: Any]] else {
                fputs("DeskGate refused to overwrite non-array 'hooks.Stop' field in \(path)\n", stderr)
                return false
            }
            existingStop = typedStop
        }

        hooksObj["PreToolUse"] = upsertHookEntry(
            in: existingPre,
            replacement: preEntry,
            provider: provider,
            event: "pre-tool"
        )
        hooksObj["Stop"] = upsertHookEntry(
            in: existingStop,
            replacement: stopEntry,
            provider: provider,
            event: "stop"
        )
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

    private static func isDeskGateHookCommand(_ command: String, provider: String, event: String) -> Bool {
        return command.contains("desk-gate hook \(provider) \(event)")
            || command.contains("desk-gate' hook \(provider) \(event)")
            || command.contains("desk-gate\" hook \(provider) \(event)")
    }

    /// Replaces or inserts DeskGate's hook entry while preserving any unrelated user hooks
    /// (even if a user previously placed another hook inside the same matcher group).
    private static func upsertHookEntry(in list: [[String: Any]], replacement: [String: Any], provider: String, event: String) -> [[String: Any]] {
        var result: [[String: Any]] = []
        var inserted = false
        for item in list {
            let subhooks = item["hooks"] as? [[String: Any]] ?? []
            let nonDeskGate = subhooks.filter { sub in
                guard let cmd = sub["command"] as? String else { return true }
                return !isDeskGateHookCommand(cmd, provider: provider, event: event)
            }
            let hadDeskGate = nonDeskGate.count != subhooks.count
            if hadDeskGate {
                if !nonDeskGate.isEmpty {
                    var preserved = item
                    preserved["hooks"] = nonDeskGate
                    result.append(preserved)
                }
                if !inserted {
                    result.append(replacement)
                    inserted = true
                }
            } else {
                result.append(item)
            }
        }
        if !inserted {
            result.append(replacement)
        }
        return result
    }

    private static func installGeminiHooks(path: String, binaryPath: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

        var root: [String: Any]
        switch loadExistingJSONDictionary(at: url) {
        case .success(let parsed):
            root = parsed
        case .failure(let err):
            fputs("DeskGate refused to overwrite malformed JSON at \(path): \(err.localizedDescription)\n", stderr)
            return false
        }

        let quotedBin = shellEscapeCommandPath(binaryPath)
        root["desk-gate"] = [
            "PreToolUse": [
                [
                    "matcher": "run_command|.*computer[_-]?use.*|.*agent[_-]?desktop.*",
                    "hooks": [
                        [
                            "type": "command",
                            "command": "\(quotedBin) hook antigravity pre-tool",
                            "timeout": 600
                        ]
                    ]
                ]
            ],
            "Stop": [
                [
                    "type": "command",
                    "command": "\(quotedBin) hook antigravity stop",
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
            let fm = FileManager.default
            let t3ProvidersDir = fm.homeDirectoryForCurrentUser
                .appendingPathComponent(".t3/userdata/providers/antigravity", isDirectory: true)
            if let profiles = try? fm.contentsOfDirectory(at: t3ProvidersDir, includingPropertiesForKeys: nil) {
                for profile in profiles {
                    let cfgDir = profile.appendingPathComponent("config", isDirectory: true)
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: cfgDir.path, isDirectory: &isDir), isDir.boolValue {
                        let linkURL = cfgDir.appendingPathComponent("hooks.json")
                        if let currentDest = try? fm.destinationOfSymbolicLink(atPath: linkURL.path) {
                            if currentDest == url.path {
                                continue
                            }
                            try? fm.removeItem(at: linkURL)
                        } else if fm.fileExists(atPath: linkURL.path) {
                            // Preserve any existing non-symlink file as a backup instead of deleting it
                            let backupURL = cfgDir.appendingPathComponent("hooks.json.bak.\(Int(Date().timeIntervalSince1970))")
                            try? fm.moveItem(at: linkURL, to: backupURL)
                        }
                        try? fm.createSymbolicLink(at: linkURL, withDestinationURL: url)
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
