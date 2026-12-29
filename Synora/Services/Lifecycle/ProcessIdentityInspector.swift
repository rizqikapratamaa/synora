import Darwin
import Foundation

/// Verified operating-system identity of a live process read via public macOS `libproc` APIs (ADR-0044).
/// Combines PID with kernel process creation timestamp (`pbi_start_tvsec`/`pbi_start_tvusec`) and executable path
/// to eliminate PID-reuse mistakes during shutdown and crash recovery.
public struct ProcessIdentity: Codable, Hashable, Sendable {
    public let pid: Int32
    public let parentPID: Int32
    public let startTimeSec: UInt64
    public let startTimeUsec: UInt64
    public let executablePath: String?

    public init(
        pid: Int32,
        parentPID: Int32,
        startTimeSec: UInt64,
        startTimeUsec: UInt64,
        executablePath: String?
    ) {
        self.pid = pid
        self.parentPID = parentPID
        self.startTimeSec = startTimeSec
        self.startTimeUsec = startTimeUsec
        self.executablePath = executablePath
    }
}

/// Protocol abstracting public macOS process inspection and POSIX signaling for deterministic unit testing
/// and real-kernel verification (ADR-0044, ADR-0045, ADR-0050).
public protocol ProcessInspecting: Sendable {
    /// Returns verified identity of a live (non-zombie) process, or `nil` if the PID is not running.
    func inspect(pid: Int32) -> ProcessIdentity?

    /// Lists direct child PIDs of `parentPID` using `libproc`.
    func childPIDs(of parentPID: Int32) -> [Int32]

    /// Sends a specific POSIX signal (`SIGTERM` or `SIGKILL`) to a single validated PID (> 1).
    /// NEVER sends broadcast or process-group signals.
    @discardableResult
    func sendSignal(_ signal: Int32, to pid: Int32) -> Bool

    /// Returns true if `pid` is currently alive (non-zombie).
    func isAlive(pid: Int32) -> Bool
}

extension ProcessInspecting {
    public func isAlive(pid: Int32) -> Bool {
        inspect(pid: pid) != nil
    }

    /// Breadth-first discovery of verified descendant processes up to a safe depth cap (ADR-0045).
    public func descendantIdentities(of rootPID: Int32, maxDepth: Int = 6) -> [ProcessIdentity] {
        guard rootPID > 1 else { return [] }
        var visited: Set<Int32> = [rootPID]
        var results: [ProcessIdentity] = []
        var frontier: [Int32] = [rootPID]
        var depth = 0

        while !frontier.isEmpty && depth < maxDepth {
            depth += 1
            var nextFrontier: [Int32] = []
            for parent in frontier {
                for child in childPIDs(of: parent) {
                    guard child > 1, !visited.contains(child) else { continue }
                    visited.insert(child)
                    if let identity = inspect(pid: child) {
                        results.append(identity)
                        nextFrontier.append(child)
                    }
                }
            }
            frontier = nextFrontier
        }
        return results
    }
}

/// Public macOS `libproc` implementation requiring zero administrator privileges and zero private APIs.
public final class SystemProcessIdentityInspector: ProcessInspecting, Sendable {
    /// BSD `SZOMB` state value (`<sys/proc.h>`). Zombies are already exited awaiting waitpid.
    private static let bsdZombieStatus: UInt32 = 5

    public init() {}

    public func inspect(pid: Int32) -> ProcessIdentity? {
        guard pid > 0 else { return nil }

        var bsdInfo = proc_bsdinfo()
        let infoSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        let bytesRead = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, infoSize)
        guard bytesRead == infoSize else {
            return nil
        }

        // Treat zombie processes as exited so shutdown verification never stalls on an un-reaped child.
        if bsdInfo.pbi_status == Self.bsdZombieStatus {
            return nil
        }

        var pathBuffer = [CChar](repeating: 0, count: 4096)
        let pathLen = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
        let execPath: String? = pathLen > 0 ? Self.decodeCString(pathBuffer) : nil

        return ProcessIdentity(
            pid: pid,
            parentPID: Int32(bsdInfo.pbi_ppid),
            startTimeSec: bsdInfo.pbi_start_tvsec,
            startTimeUsec: bsdInfo.pbi_start_tvusec,
            executablePath: execPath
        )
    }

    public func childPIDs(of parentPID: Int32) -> [Int32] {
        guard parentPID > 0 else { return [] }

        // Primary path: direct public libproc child PID query
        let neededBytes = proc_listchildpids(parentPID, nil, 0)
        if neededBytes > 0 {
            let count = Int(neededBytes) / MemoryLayout<pid_t>.size + 16
            var pids = [pid_t](repeating: 0, count: count)
            let actualBytes = proc_listchildpids(parentPID, &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
            let actualCount = max(0, Int(actualBytes) / MemoryLayout<pid_t>.size)
            let valid = pids.prefix(actualCount).filter { $0 > 1 && $0 != parentPID }
            if !valid.isEmpty {
                return Array(valid)
            }
        }

        // Fallback: scan process table for matching pbi_ppid
        let allBytes = proc_listallpids(nil, 0)
        guard allBytes > 0 else { return [] }
        var allPids = [pid_t](repeating: 0, count: Int(allBytes) + 64)
        let readBytes = proc_listallpids(&allPids, Int32(allPids.count * MemoryLayout<pid_t>.size))
        let total = max(0, Int(readBytes) / MemoryLayout<pid_t>.size)

        var children: [Int32] = []
        let infoSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        for i in 0..<total {
            let candidate = allPids[i]
            guard candidate > 1, candidate != parentPID else { continue }
            var info = proc_bsdinfo()
            if proc_pidinfo(candidate, PROC_PIDTBSDINFO, 0, &info, infoSize) == infoSize,
               Int32(info.pbi_ppid) == parentPID,
               info.pbi_status != Self.bsdZombieStatus {
                children.append(candidate)
            }
        }
        return children
    }

    @discardableResult
    public func sendSignal(_ signal: Int32, to pid: Int32) -> Bool {
        // Hard safety guard: NEVER signal PID <= 1 (init/launchd, process group 0, or broadcast -1).
        guard pid > 1 else { return false }
        // Only permit SIGTERM, SIGINT, or SIGKILL through this API.
        guard signal == SIGTERM || signal == SIGINT || signal == SIGKILL else { return false }
        return Darwin.kill(pid, signal) == 0
    }

    public static func canonicalPath(_ path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func decodeCString(_ buffer: [CChar]) -> String {
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
