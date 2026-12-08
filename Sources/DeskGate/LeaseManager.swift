import Foundation
import Darwin

struct DesktopLease: Codable {
    var sessionId: String
    var agentName: String
    var reason: String
    var grantedAt: TimeInterval
    var lastActivityAt: TimeInterval
    var idleTimeoutSeconds: Int
    var revoked: Bool
    var pillPid: Int32?

    var isExpired: Bool {
        Date().timeIntervalSince1970 - lastActivityAt > Double(idleTimeoutSeconds)
    }

    var isActive: Bool {
        !revoked && !isExpired
    }
}

final class GateLock {
    private var fd: Int32 = -1

    func acquire() {
        DeskGateConfig.ensureDirectories()
        fd = open(DeskGateConfig.lockFile.path, O_CREAT | O_RDWR, 0o600)
        if fd >= 0 {
            _ = flock(fd, LOCK_EX)
        }
    }

    func release() {
        if fd >= 0 {
            _ = flock(fd, LOCK_UN)
            close(fd)
            fd = -1
        }
    }

    deinit {
        release()
    }
}

enum LeaseManager {
    static func sanitizedSessionKey(_ sessionId: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = sessionId.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let str = String(cleaned)
        if str.isEmpty { return "default" }
        return String(str.prefix(80))
    }

    static func leaseURL(for sessionId: String) -> URL {
        DeskGateConfig.leasesDir.appendingPathComponent("\(sanitizedSessionKey(sessionId)).json")
    }

    static func readLease(sessionId: String) -> DesktopLease? {
        let url = leaseURL(for: sessionId)
        guard let data = try? Data(contentsOf: url),
              let lease = try? JSONDecoder().decode(DesktopLease.self, from: data) else {
            return nil
        }
        return lease
    }

    static func writeLease(_ lease: DesktopLease) {
        DeskGateConfig.ensureDirectories()
        let url = leaseURL(for: lease.sessionId)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        if let data = try? encoder.encode(lease) {
            try? data.write(to: url, options: .atomic)
        }
    }

    static func allLeases() -> [DesktopLease] {
        DeskGateConfig.ensureDirectories()
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: DeskGateConfig.leasesDir, includingPropertiesForKeys: nil) else {
            return []
        }
        var results: [DesktopLease] = []
        for url in items where url.pathExtension == "json" {
            if let data = try? Data(contentsOf: url),
               let lease = try? JSONDecoder().decode(DesktopLease.self, from: data) {
                if lease.isExpired {
                    try? fm.removeItem(at: url)
                } else {
                    results.append(lease)
                }
            }
        }
        return results
    }

    static func activeLeases() -> [DesktopLease] {
        allLeases().filter { $0.isActive }
    }

    /// Checks whether this session already holds an active lease.
    /// If active, touches lastActivityAt and returns `.active`.
    /// If revoked by the user, clears the revoked marker and returns `.revoked`.
    static func checkExistingLease(sessionId: String) -> LeaseCheckResult {
        guard var lease = readLease(sessionId: sessionId) else {
            return .none
        }
        if lease.revoked {
            // Keep revoked state for 5 seconds or clear once consumed so next turn can ask fresh
            removeLeaseFile(sessionId: sessionId)
            return .revoked(lease)
        }
        if lease.isExpired {
            removeLeaseFile(sessionId: sessionId)
            return .none
        }
        lease.lastActivityAt = Date().timeIntervalSince1970
        writeLease(lease)
        return .active(lease)
    }

    static func grantLease(sessionId: String, agentName: String, reason: String, config: DeskGateConfig) -> DesktopLease {
        // Strict single-agent coordination: ensure no other agent retains headed desktop control.
        if config.exclusiveControl {
            revokeOtherLeases(except: sessionId)
        }
        let now = Date().timeIntervalSince1970
        var lease = DesktopLease(
            sessionId: sessionId,
            agentName: agentName,
            reason: reason,
            grantedAt: now,
            lastActivityAt: now,
            idleTimeoutSeconds: config.leaseIdleTimeoutSeconds,
            revoked: false,
            pillPid: nil
        )
        writeLease(lease)
        if config.showActiveIndicator {
            if let pid = spawnDetached(arguments: ["_pill", "--session", sessionId, "--agent", agentName]) {
                lease.pillPid = pid
                writeLease(lease)
            }
        }
        appendEventLog("GRANT session=\(sessionId) agent=\(agentName) reason=\(reason)")
        return lease
    }

    /// Politely waits while another agent session holds an active headed desktop lease,
    /// returning nil once the desktop is free, or the still-active conflicting lease if `maxWaitSeconds` elapses.
    static func waitForExclusiveTurn(sessionId: String, agentName: String, maxWaitSeconds: Int) -> DesktopLease? {
        guard let initialOther = activeLeases().first(where: { $0.sessionId != sessionId }) else {
            return nil
        }
        guard maxWaitSeconds > 0 else {
            return initialOther
        }
        appendEventLog("QUEUE session=\(sessionId) agent=\(agentName) waitingFor=\(initialOther.agentName)")
        let deadline = Date().addingTimeInterval(TimeInterval(maxWaitSeconds))
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.4)
            guard let stillActive = activeLeases().first(where: { $0.sessionId != sessionId }) else {
                return nil
            }
            // Keep looping while stillActive holds the desktop
            _ = stillActive
        }
        return activeLeases().first(where: { $0.sessionId != sessionId })
    }

    static func revokeOtherLeases(except sessionId: String) {
        for lease in activeLeases() where lease.sessionId != sessionId {
            revokeLease(sessionId: lease.sessionId)
        }
    }

    /// Releases a session's lease cleanly (called on Stop hook or `desk-gate release`).
    /// Returns the released lease if one was active.
    @discardableResult
    static func releaseLease(sessionId: String, showToast: Bool = true) -> DesktopLease? {
        guard let lease = readLease(sessionId: sessionId) else {
            return nil
        }
        let wasActive = lease.isActive
        removeLeaseFile(sessionId: sessionId)
        if let pid = lease.pillPid, pid > 0 {
            kill(pid, SIGTERM)
        }
        appendEventLog("RELEASE session=\(sessionId) agent=\(lease.agentName) wasActive=\(wasActive)")
        if wasActive && showToast {
            let config = DeskGateConfig.load()
            if config.showDoneToast || config.soundEnabled {
                _ = spawnDetached(arguments: [
                    "_toast",
                    "--agent", lease.agentName,
                    "--kind", "done",
                    "--message", "\(lease.agentName) is done — desktop is yours"
                ])
            }
        }
        return wasActive ? lease : nil
    }

    static func releaseAllLeases(showToast: Bool = false) -> Int {
        let leases = allLeases()
        var count = 0
        for lease in leases {
            if releaseLease(sessionId: lease.sessionId, showToast: showToast) != nil {
                count += 1
            }
        }
        return count
    }

    /// Marks a lease as revoked so the active pill closes and the next agent tool call is denied.
    static func revokeLease(sessionId: String) {
        if var lease = readLease(sessionId: sessionId) {
            lease.revoked = true
            writeLease(lease)
            if let pid = lease.pillPid, pid > 0 && pid != getpid() {
                kill(pid, SIGTERM)
            }
            appendEventLog("REVOKE session=\(sessionId) agent=\(lease.agentName)")
        }
    }

    static func revokeAllLeases() -> Int {
        let leases = activeLeases()
        for lease in leases {
            revokeLease(sessionId: lease.sessionId)
        }
        return leases.count
    }

    static func removeLeaseFile(sessionId: String) {
        try? FileManager.default.removeItem(at: leaseURL(for: sessionId))
    }

    @discardableResult
    static func spawnDetached(arguments: [String]) -> Int32? {
        let resolvedPath: String
        if let bundleExe = Bundle.main.executablePath, !bundleExe.isEmpty {
            resolvedPath = bundleExe
        } else {
            let exePath = CommandLine.arguments[0]
            if exePath.hasPrefix("/") {
                resolvedPath = exePath
            } else {
                let cwd = FileManager.default.currentDirectoryPath
                resolvedPath = URL(fileURLWithPath: cwd).appendingPathComponent(exePath).path
            }
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: resolvedPath)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            return process.processIdentifier
        } catch {
            appendEventLog("SPAWN_ERROR args=\(arguments) error=\(error)")
            return nil
        }
    }
}

enum LeaseCheckResult {
    case none
    case active(DesktopLease)
    case revoked(DesktopLease)
}
