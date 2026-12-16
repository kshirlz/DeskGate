import Foundation
import Darwin
import CryptoKit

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

    /// Acquires the exclusive HUD coordination lock. Returns `false` if the lock file
    /// cannot be safely opened (e.g. symlink tampering, permission error) or locked.
    @discardableResult
    func acquire() -> Bool {
        DeskGateConfig.ensureDirectories()
        fd = SecureFileIO.openPrivateLockFile(at: DeskGateConfig.lockFile)
        guard fd >= 0 else { return false }
        if flock(fd, LOCK_EX) != 0 {
            close(fd)
            fd = -1
            return false
        }
        return true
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

/// Short-lived lock protecting lease file read-modify-write transitions against races
/// between concurrent tool calls, Stop hooks, and manual Stop/revocation.
enum LeaseStateLock {
    static func withLock<T>(_ body: () -> T) -> T? {
        DeskGateConfig.ensureDirectories()
        let fd = SecureFileIO.openPrivateLockFile(at: DeskGateConfig.leaseStateLockFile)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { return nil }
        defer { _ = flock(fd, LOCK_UN) }
        return body()
    }
}

enum LeaseManager {
    /// Collision-resistant SHA-256 filename derived from the raw session ID.
    static func sanitizedSessionKey(_ sessionId: String) -> String {
        let digest = SHA256.hash(data: Data(sessionId.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func leaseURL(for sessionId: String) -> URL {
        DeskGateConfig.leasesDir.appendingPathComponent("\(sanitizedSessionKey(sessionId)).json")
    }

    private static func readLeaseUnlocked(sessionId: String) -> DesktopLease? {
        let url = leaseURL(for: sessionId)
        guard let data = SecureFileIO.readRegularFile(at: url),
              let lease = try? JSONDecoder().decode(DesktopLease.self, from: data) else {
            return nil
        }
        return lease
    }

    @discardableResult
    private static func writeLeaseUnlocked(_ lease: DesktopLease) -> Bool {
        guard SecureFileIO.ensurePrivateDirectory(DeskGateConfig.leasesDir) else { return false }
        let url = leaseURL(for: lease.sessionId)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        guard let data = try? encoder.encode(lease) else { return false }
        return SecureFileIO.writePrivateFile(data, to: url, permissions: 0o600)
    }

    private static func removeLeaseFileUnlocked(sessionId: String) {
        let url = leaseURL(for: sessionId)
        var st = stat()
        if lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_uid == getuid() {
            _ = unlink(url.path)
        }
    }

    private static func allLeasesUnlocked() -> [DesktopLease] {
        DeskGateConfig.ensureDirectories()
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: DeskGateConfig.leasesDir, includingPropertiesForKeys: nil) else {
            return []
        }
        var results: [DesktopLease] = []
        for url in items where url.pathExtension == "json" {
            if let data = SecureFileIO.readRegularFile(at: url),
               let lease = try? JSONDecoder().decode(DesktopLease.self, from: data) {
                if lease.isExpired {
                    _ = unlink(url.path)
                } else {
                    results.append(lease)
                }
            }
        }
        return results
    }

    private static func revokeLeaseUnlocked(sessionId: String) -> (ok: Bool, pid: Int32?) {
        guard var lease = readLeaseUnlocked(sessionId: sessionId) else { return (true, nil) }
        lease.revoked = true
        let pidToStop = lease.pillPid
        lease.pillPid = nil
        guard writeLeaseUnlocked(lease) else {
            return (false, nil)
        }
        appendEventLog("REVOKE session=\(sanitizeLogField(sessionId)) agent=\(sanitizeLogField(lease.agentName))")
        return (true, pidToStop)
    }

    static func readLease(sessionId: String) -> DesktopLease? {
        LeaseStateLock.withLock {
            readLeaseUnlocked(sessionId: sessionId)
        } ?? nil
    }

    static func allLeases() -> [DesktopLease] {
        LeaseStateLock.withLock {
            allLeasesUnlocked()
        } ?? []
    }

    static func activeLeases() -> [DesktopLease] {
        allLeases().filter { $0.isActive }
    }

    /// Checks whether this session already holds an active lease atomically under `LeaseStateLock`.
    /// If active, touches lastActivityAt and returns `.active`.
    /// If revoked by the user, clears the revoked marker and returns `.revoked`.
    /// Fails closed (`.lockFailed`) if the lease state lock cannot be acquired.
    static func checkExistingLease(sessionId: String) -> LeaseCheckResult {
        guard let result: LeaseCheckResult = LeaseStateLock.withLock({
            guard SecureFileIO.ensurePrivateDirectory(DeskGateConfig.leasesDir) else {
                return .lockFailed
            }
            guard var lease = readLeaseUnlocked(sessionId: sessionId) else {
                return .none
            }
            if lease.revoked {
                removeLeaseFileUnlocked(sessionId: sessionId)
                return .revoked(lease)
            }
            if lease.isExpired {
                removeLeaseFileUnlocked(sessionId: sessionId)
                return .none
            }
            lease.lastActivityAt = Date().timeIntervalSince1970
            guard writeLeaseUnlocked(lease) else {
                return .lockFailed
            }
            return .active(lease)
        }) else {
            return .lockFailed
        }
        return result
    }

    /// Atomically revokes conflicting leases (when `exclusiveControl` is on) and persists a new lease.
    /// Returns `nil` if lock acquisition, handoff revocation, or lease persistence fails (caller must fail closed).
    @discardableResult
    static func grantLease(sessionId: String, agentName: String, reason: String, config: DeskGateConfig) -> DesktopLease? {
        let safeReason = redactActionSummaryForLog(reason)
        let now = Date().timeIntervalSince1970
        var lease = DesktopLease(
            sessionId: sessionId,
            agentName: agentName,
            reason: safeReason,
            grantedAt: now,
            lastActivityAt: now,
            idleTimeoutSeconds: config.leaseIdleTimeoutSeconds,
            revoked: false,
            pillPid: nil
        )

        var pidsToStop: [Int32] = []
        guard let granted = LeaseStateLock.withLock({ () -> Bool in
            // Strict single-agent coordination: atomically revoke other active leases before granting.
            if config.exclusiveControl {
                for other in allLeasesUnlocked() where other.isActive && other.sessionId != sessionId {
                    let rev = revokeLeaseUnlocked(sessionId: other.sessionId)
                    guard rev.ok else { return false }
                    if let pid = rev.pid {
                        pidsToStop.append(pid)
                    }
                }
            }
            return writeLeaseUnlocked(lease)
        }), granted else {
            appendEventLog("DENY session=\(sanitizeLogField(sessionId)) agent=\(sanitizeLogField(agentName)) reason=lease_persist_failed")
            return nil
        }

        for pid in pidsToStop {
            terminateIfDeskGate(pid: pid)
        }

        if config.showActiveIndicator {
            if let pid = spawnDetached(arguments: ["_pill", "--session", sessionId, "--agent", agentName]) {
                var orphanedPill = false
                _ = LeaseStateLock.withLock {
                    if var current = readLeaseUnlocked(sessionId: sessionId),
                       current.grantedAt == now,
                       !current.revoked {
                        current.pillPid = pid
                        if writeLeaseUnlocked(current) {
                            lease.pillPid = pid
                        }
                    } else {
                        // Lease was revoked or released while pill was starting
                        orphanedPill = true
                    }
                }
                if orphanedPill {
                    terminateIfDeskGate(pid: pid)
                }
            }
        }
        appendEventLog("GRANT session=\(sanitizeLogField(sessionId)) agent=\(sanitizeLogField(agentName)) reason=\(safeReason)")
        return lease
    }

    static func revokeOtherLeases(except sessionId: String) {
        var pidsToStop: [Int32] = []
        _ = LeaseStateLock.withLock {
            for other in allLeasesUnlocked() where other.isActive && other.sessionId != sessionId {
                let rev = revokeLeaseUnlocked(sessionId: other.sessionId)
                if rev.ok, let pid = rev.pid {
                    pidsToStop.append(pid)
                }
            }
        }
        for pid in pidsToStop {
            terminateIfDeskGate(pid: pid)
        }
    }

    /// Releases a session's lease cleanly (called on Stop hook or `desk-gate release`).
    /// Returns the released lease if one was active.
    @discardableResult
    static func releaseLease(sessionId: String, showToast: Bool = true) -> DesktopLease? {
        var released: DesktopLease?
        var wasActive = false
        var pidToStop: Int32?

        _ = LeaseStateLock.withLock {
            guard let lease = readLeaseUnlocked(sessionId: sessionId) else { return }
            wasActive = lease.isActive
            pidToStop = lease.pillPid
            released = lease
            removeLeaseFileUnlocked(sessionId: sessionId)
        }

        guard let lease = released else { return nil }
        if let pid = pidToStop {
            terminateIfDeskGate(pid: pid)
        }
        appendEventLog("RELEASE session=\(sanitizeLogField(sessionId)) agent=\(sanitizeLogField(lease.agentName)) wasActive=\(wasActive)")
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
        let rev = LeaseStateLock.withLock {
            revokeLeaseUnlocked(sessionId: sessionId)
        }
        if let rev = rev, rev.ok, let pid = rev.pid {
            terminateIfDeskGate(pid: pid)
        }
    }

    static func revokeAllLeases() -> Int {
        var pidsToStop: [Int32] = []
        let count = LeaseStateLock.withLock { () -> Int in
            let active = allLeasesUnlocked().filter { $0.isActive }
            var revokedCount = 0
            for lease in active {
                let rev = revokeLeaseUnlocked(sessionId: lease.sessionId)
                if rev.ok {
                    revokedCount += 1
                    if let pid = rev.pid {
                        pidsToStop.append(pid)
                    }
                }
            }
            return revokedCount
        } ?? 0
        for pid in pidsToStop {
            terminateIfDeskGate(pid: pid)
        }
        return count
    }

    static func removeLeaseFile(sessionId: String) {
        _ = LeaseStateLock.withLock {
            removeLeaseFileUnlocked(sessionId: sessionId)
        }
    }

    /// Verifies that `pid` actually points to a `desk-gate` executable before sending `SIGTERM`,
    /// preventing stale/reused PIDs from signaling unrelated user processes.
    private static func terminateIfDeskGate(pid: Int32) {
        guard pid > 0, pid != getpid() else { return }
        var pathBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let len = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
        guard len > 0 else { return }
        let procPath = String(cString: pathBuf)
        let procName = (procPath as NSString).lastPathComponent
        guard procName == "desk-gate" else { return }
        _ = kill(pid, SIGTERM)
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
            appendEventLog("SPAWN_ERROR args=\(sanitizeLogField(arguments.joined(separator: " "))) error=\(sanitizeLogField("\(error)"))")
            return nil
        }
    }
}

enum LeaseCheckResult {
    case none
    case active(DesktopLease)
    case revoked(DesktopLease)
    case lockFailed
}
