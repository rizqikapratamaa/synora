import Darwin
import Foundation

/// High-level ownership boundary displayed in the Resource Ownership Dashboard (ADR-0044, ADR-0049).
public enum ManagedResourceOwnership: String, Codable, Hashable, Sendable {
    case synoraOwned
    case externalRuntime
    case nativeOSService
    case remoteCloudService

    public var label: String {
        switch self {
        case .synoraOwned: "Managed by Synora"
        case .externalRuntime: "External Runtime"
        case .nativeOSService: "Native macOS Service"
        case .remoteCloudService: "Remote Cloud Service"
        }
    }

    public var quitsWithSynora: Bool {
        self == .synoraOwned
    }
}

/// Classification of every resource-owning subsystem tracked by Synora's lifecycle architecture.
public enum ManagedResourceType: String, Codable, Hashable, Sendable {
    case runtimeServer
    case modelRunner
    case localProxy
    case speechWorker
    case installerWorker
    case mcpWorker
    case audioCapture
    case speechSynthesis
    case inferenceSession
    case modelDownload
    case backgroundMonitor
    case database

    public var label: String {
        switch self {
        case .runtimeServer: "Runtime Server"
        case .modelRunner: "Model Runner"
        case .localProxy: "Local Proxy"
        case .speechWorker: "Speech Worker"
        case .installerWorker: "Installer Worker"
        case .mcpWorker: "MCP Tool Worker"
        case .audioCapture: "Microphone Capture"
        case .speechSynthesis: "Speech Synthesis"
        case .inferenceSession: "Inference Request"
        case .modelDownload: "Model Download"
        case .backgroundMonitor: "Resource Monitor"
        case .database: "Local Database"
        }
    }
}

/// Persisted ownership record for a single Synora-spawned OS subprocess (ADR-0044, ADR-0047).
public struct ManagedProcessRecord: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public let resourceID: String
    public let resourceType: ManagedResourceType
    public let providerID: String
    public let runtimeID: String
    public let pid: Int32
    public let startTimeSec: UInt64
    public let startTimeUsec: UInt64
    public let executablePath: String
    public let ownershipToken: UUID
    public let parentPID: Int32
    public let listeningHost: String?
    public let listeningPort: Int?
    public let startedAt: Date
    public var state: String

    public init(
        id: UUID = UUID(),
        resourceID: String,
        resourceType: ManagedResourceType,
        providerID: String,
        runtimeID: String,
        pid: Int32,
        startTimeSec: UInt64,
        startTimeUsec: UInt64,
        executablePath: String,
        ownershipToken: UUID = UUID(),
        parentPID: Int32 = getpid(),
        listeningHost: String? = nil,
        listeningPort: Int? = nil,
        startedAt: Date = Date(),
        state: String = "running"
    ) {
        self.id = id
        self.resourceID = resourceID
        self.resourceType = resourceType
        self.providerID = providerID
        self.runtimeID = runtimeID
        self.pid = pid
        self.startTimeSec = startTimeSec
        self.startTimeUsec = startTimeUsec
        self.executablePath = executablePath
        self.ownershipToken = ownershipToken
        self.parentPID = parentPID
        self.listeningHost = listeningHost
        self.listeningPort = listeningPort
        self.startedAt = startedAt
        self.state = state
    }

    /// Verifies that a live OS `ProcessIdentity` still belongs to this exact owned launch,
    /// protecting against PID reuse and unrelated processes (ADR-0044).
    public func matches(liveIdentity: ProcessIdentity) -> Bool {
        guard liveIdentity.pid == pid else { return false }

        // Require exact kernel process creation timestamp match whenever captured at registration.
        if startTimeSec > 0 || startTimeUsec > 0 {
            guard liveIdentity.startTimeSec == startTimeSec,
                  liveIdentity.startTimeUsec == startTimeUsec else {
                return false
            }
        } else {
            // If we have no creation timestamp at all, fail closed for safety.
            return false
        }

        // Verify executable path identity when available from libproc.
        if let liveExec = SystemProcessIdentityInspector.canonicalPath(liveIdentity.executablePath),
           let recordedExec = SystemProcessIdentityInspector.canonicalPath(executablePath),
           !liveExec.isEmpty, !recordedExec.isEmpty {
            let liveBase = (liveExec as NSString).lastPathComponent
            let recBase = (recordedExec as NSString).lastPathComponent
            if liveExec != recordedExec && liveBase != recBase {
                return false
            }
        }

        return true
    }
}

public enum ProcessTerminationOutcome: Equatable, Sendable {
    case alreadyExited
    case gracefulSIGTERM
    case escalatedSIGKILL
    case skippedIdentityMismatch
    case failed(String)

    public var isStoppedOrSafe: Bool {
        switch self {
        case .alreadyExited, .gracefulSIGTERM, .escalatedSIGKILL, .skippedIdentityMismatch:
            true
        case .failed:
            false
        }
    }
}

public struct ProcessTerminationResult: Equatable, Sendable {
    public let record: ManagedProcessRecord
    public let outcome: ProcessTerminationOutcome
    public let descendantsTerminated: Int
    public let descendantsRemaining: Int
    public let durationSeconds: Double

    public init(
        record: ManagedProcessRecord,
        outcome: ProcessTerminationOutcome,
        descendantsTerminated: Int = 0,
        descendantsRemaining: Int = 0,
        durationSeconds: Double = 0
    ) {
        self.record = record
        self.outcome = outcome
        self.descendantsTerminated = descendantsTerminated
        self.descendantsRemaining = descendantsRemaining
        self.durationSeconds = durationSeconds
    }
}

public struct OrphanRecoveryReport: Equatable, Sendable {
    public let inspectedCount: Int
    public let recoveredOrphans: [ProcessTerminationResult]
    public let skippedIdentityMismatchCount: Int
    public let prunedStaleCount: Int

    public init(
        inspectedCount: Int = 0,
        recoveredOrphans: [ProcessTerminationResult] = [],
        skippedIdentityMismatchCount: Int = 0,
        prunedStaleCount: Int = 0
    ) {
        self.inspectedCount = inspectedCount
        self.recoveredOrphans = recoveredOrphans
        self.skippedIdentityMismatchCount = skippedIdentityMismatchCount
        self.prunedStaleCount = prunedStaleCount
    }
}

/// Centralized, atomically persisted registry of Synora-owned subprocesses (ADR-0044, ADR-0045, ADR-0047).
/// Performs strict `(pid, startTime, executablePath)` identity verification before every signal,
/// cleans up verified descendants, and recovers orphaned processes after unexpected crashes on relaunch.
public actor ManagedProcessRegistry {
    private let inspector: any ProcessInspecting
    private let storageURL: URL?
    private let logger: LogStore
    private var records: [UUID: ManagedProcessRecord] = [:]

    public static func defaultStorageURL() throws -> URL {
        let appSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let dir = appSupport.appendingPathComponent("Synora", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("managed-processes.json")
    }

    public init(
        inspector: any ProcessInspecting = SystemProcessIdentityInspector(),
        storageURL: URL? = nil,
        logger: LogStore = LogStore()
    ) {
        self.inspector = inspector
        self.storageURL = storageURL
        self.logger = logger
    }

    /// Registers a newly spawned Synora-owned subprocess, capturing its authoritative OS start timestamp.
    @discardableResult
    public func register(
        resourceID: String,
        resourceType: ManagedResourceType,
        providerID: String,
        runtimeID: String,
        pid: Int32,
        executablePath: String,
        listeningHost: String? = nil,
        listeningPort: Int? = nil,
        parentPID: Int32 = getpid()
    ) async -> ManagedProcessRecord {
        let live = inspector.inspect(pid: pid)
        let resolvedExec = live?.executablePath ?? executablePath
        let record = ManagedProcessRecord(
            resourceID: resourceID,
            resourceType: resourceType,
            providerID: providerID,
            runtimeID: runtimeID,
            pid: pid,
            startTimeSec: live?.startTimeSec ?? 0,
            startTimeUsec: live?.startTimeUsec ?? 0,
            executablePath: resolvedExec,
            parentPID: live?.parentPID ?? parentPID,
            listeningHost: listeningHost,
            listeningPort: listeningPort,
            state: "running"
        )
        records[record.id] = record
        persistRecordsAtomically()
        await logger.log(
            .debug,
            category: .runtime,
            "Registered owned process '\(resourceID)' (PID \(pid), start=\(record.startTimeSec).\(record.startTimeUsec))."
        )
        return record
    }

    /// Registers a pre-built record (used for crash-recovery fixtures and unit tests).
    public func registerExplicitRecord(_ record: ManagedProcessRecord) {
        records[record.id] = record
        persistRecordsAtomically()
    }

    public func unregister(recordID: UUID) {
        guard records.removeValue(forKey: recordID) != nil else { return }
        persistRecordsAtomically()
    }

    public func unregister(pid: Int32) {
        let matching = records.values.filter { $0.pid == pid }.map(\.id)
        guard !matching.isEmpty else { return }
        for id in matching {
            records.removeValue(forKey: id)
        }
        persistRecordsAtomically()
    }

    public func activeRecords() -> [ManagedProcessRecord] {
        records.values.sorted { $0.startedAt < $1.startedAt }
    }

    public func record(for id: UUID) -> ManagedProcessRecord? {
        records[id]
    }

    public func record(forPID pid: Int32) -> ManagedProcessRecord? {
        records.values.first { $0.pid == pid }
    }

    public func verifyOwnership(of record: ManagedProcessRecord) -> Bool {
        guard let live = inspector.inspect(pid: record.pid) else { return false }
        return record.matches(liveIdentity: live)
    }

    /// Gracefully stops a single confirmed Synora-owned process and its verified descendants,
    /// escalating to `SIGKILL` ONLY after re-verifying `(pid, startTime, executablePath)` (ADR-0045, ADR-0046).
    public func terminateProcess(
        recordID: UUID,
        gracefulTimeoutSeconds: Double = 4.0,
        escalationTimeoutSeconds: Double = 1.5
    ) async -> ProcessTerminationResult? {
        guard let record = records[recordID] else { return nil }
        let result = await terminateVerifiedRecord(
            record,
            gracefulTimeoutSeconds: gracefulTimeoutSeconds,
            escalationTimeoutSeconds: escalationTimeoutSeconds
        )
        records.removeValue(forKey: recordID)
        persistRecordsAtomically()
        return result
    }

    /// Terminates all currently registered Synora-owned processes in reverse startup order (dependents first).
    public func terminateAllOwned(
        gracefulTimeoutSeconds: Double = 4.0,
        escalationTimeoutSeconds: Double = 1.5
    ) async -> [ProcessTerminationResult] {
        let ordered = records.values.sorted { $0.startedAt > $1.startedAt }
        var results: [ProcessTerminationResult] = []
        for record in ordered {
            let res = await terminateVerifiedRecord(
                record,
                gracefulTimeoutSeconds: gracefulTimeoutSeconds,
                escalationTimeoutSeconds: escalationTimeoutSeconds
            )
            results.append(res)
            records.removeValue(forKey: record.id)
        }
        persistRecordsAtomically()
        return results
    }

    /// Verifies that zero confirmed Synora-owned processes remain alive after cleanup.
    public func verifyNoOwnedProcessesRemaining() -> [ManagedProcessRecord] {
        var remaining: [ManagedProcessRecord] = []
        for record in records.values {
            if let live = inspector.inspect(pid: record.pid), record.matches(liveIdentity: live) {
                remaining.append(record)
            }
        }
        return remaining
    }

    /// Best-effort crash recovery executed on Synora launch (ADR-0047).
    /// Reads persisted ownership records from prior runs, strictly verifies `(pid, startTime, executablePath)`,
    /// safely stops confirmed Synora orphans, and NEVER signals reused PIDs belonging to unrelated processes.
    public func recoverOrphanedProcessesOnLaunch(
        currentSynoraPID: Int32 = getpid(),
        gracefulTimeoutSeconds: Double = 2.5,
        escalationTimeoutSeconds: Double = 1.0
    ) async -> OrphanRecoveryReport {
        let persisted = loadPersistedRecords()
        guard !persisted.isEmpty else {
            return OrphanRecoveryReport()
        }

        var recovered: [ProcessTerminationResult] = []
        var skippedMismatch = 0
        var prunedStale = 0

        for record in persisted {
            // Skip records belonging to the current running Synora instance
            if record.parentPID == currentSynoraPID {
                continue
            }

            guard let live = inspector.inspect(pid: record.pid) else {
                prunedStale += 1
                continue
            }

            guard record.matches(liveIdentity: live) else {
                skippedMismatch += 1
                await logger.log(
                    .warning,
                    category: .security,
                    "Crash recovery skipped stale PID \(record.pid) ('\(record.resourceID)'): live process identity did not match recorded launch timestamp/executable (PID reuse protected)."
                )
                continue
            }

            await logger.log(
                .warning,
                category: .runtime,
                "Detected orphaned Synora-owned process '\(record.resourceID)' (PID \(record.pid)) from an interrupted session; cleaning up…"
            )
            let result = await terminateVerifiedRecord(
                record,
                gracefulTimeoutSeconds: gracefulTimeoutSeconds,
                escalationTimeoutSeconds: escalationTimeoutSeconds
            )
            recovered.append(result)
        }

        // Persist clean state (preserving only records created by this current launch)
        persistRecordsAtomically()

        if !recovered.isEmpty || prunedStale > 0 || skippedMismatch > 0 {
            await logger.log(
                .info,
                category: .runtime,
                "Crash recovery finished: \(recovered.count) orphan(s) cleaned, \(prunedStale) stale record(s) pruned, \(skippedMismatch) PID-reuse mismatch(es) protected."
            )
        }

        return OrphanRecoveryReport(
            inspectedCount: persisted.count,
            recoveredOrphans: recovered,
            skippedIdentityMismatchCount: skippedMismatch,
            prunedStaleCount: prunedStale
        )
    }

    // MARK: - Verified Termination & Descendant Cleanup

    private func terminateVerifiedRecord(
        _ record: ManagedProcessRecord,
        gracefulTimeoutSeconds: Double,
        escalationTimeoutSeconds: Double
    ) async -> ProcessTerminationResult {
        let clock = ContinuousClock.now

        guard let liveBefore = inspector.inspect(pid: record.pid) else {
            return ProcessTerminationResult(
                record: record,
                outcome: .alreadyExited,
                durationSeconds: Self.seconds(from: clock.duration(to: .now))
            )
        }

        guard record.matches(liveIdentity: liveBefore) else {
            await logger.log(
                .warning,
                category: .security,
                "Refused to signal PID \(record.pid) for '\(record.resourceID)': live process identity no longer matches Synora ownership record."
            )
            return ProcessTerminationResult(
                record: record,
                outcome: .skippedIdentityMismatch,
                durationSeconds: Self.seconds(from: clock.duration(to: .now))
            )
        }

        // Snapshot verified descendants BEFORE signaling the parent so orphaned runners can be verified & cleaned (ADR-0045).
        let snapshottedDescendants = inspector.descendantIdentities(of: record.pid)

        // Step 1: Graceful SIGTERM
        _ = inspector.sendSignal(SIGTERM, to: record.pid)
        let exitedGracefully = await waitUntilProcessStops(
            record: record,
            timeoutSeconds: gracefulTimeoutSeconds
        )

        let parentOutcome: ProcessTerminationOutcome
        if exitedGracefully {
            parentOutcome = .gracefulSIGTERM
        } else {
            // Step 2: Re-verify identity before ANY SIGKILL escalation (ADR-0046)
            if let liveCheck = inspector.inspect(pid: record.pid), record.matches(liveIdentity: liveCheck) {
                await logger.log(
                    .warning,
                    category: .runtime,
                    "Owned process '\(record.resourceID)' (PID \(record.pid)) did not exit after SIGTERM; escalating to SIGKILL after re-verifying ownership."
                )
                _ = inspector.sendSignal(SIGKILL, to: record.pid)
                let exitedAfterKill = await waitUntilProcessStops(
                    record: record,
                    timeoutSeconds: escalationTimeoutSeconds
                )
                if exitedAfterKill {
                    parentOutcome = .escalatedSIGKILL
                } else {
                    parentOutcome = .failed("Owned process PID \(record.pid) remained alive after SIGKILL escalation.")
                }
            } else {
                parentOutcome = .alreadyExited
            }
        }

        // Step 3: Verify & clean up any surviving snapshotted descendants (e.g., Ollama model runners)
        var descendantsTerminated = 0
        var descendantsRemaining = 0

        for desc in snapshottedDescendants {
            guard let liveDesc = inspector.inspect(pid: desc.pid),
                  Self.identitiesMatch(recorded: desc, live: liveDesc) else {
                continue // Already exited cleanly with parent or PID reused
            }

            let descRecord = ManagedProcessRecord(
                resourceID: "\(record.resourceID)-descendant-\(desc.pid)",
                resourceType: .modelRunner,
                providerID: record.providerID,
                runtimeID: record.runtimeID,
                pid: desc.pid,
                startTimeSec: desc.startTimeSec,
                startTimeUsec: desc.startTimeUsec,
                executablePath: desc.executablePath ?? "",
                parentPID: record.pid
            )

            _ = inspector.sendSignal(SIGTERM, to: desc.pid)
            let descGraceful = await waitUntilProcessStops(record: descRecord, timeoutSeconds: min(1.5, gracefulTimeoutSeconds))
            if descGraceful {
                descendantsTerminated += 1
            } else if let recheck = inspector.inspect(pid: desc.pid),
                      Self.identitiesMatch(recorded: desc, live: recheck) {
                _ = inspector.sendSignal(SIGKILL, to: desc.pid)
                let descKilled = await waitUntilProcessStops(record: descRecord, timeoutSeconds: min(1.0, escalationTimeoutSeconds))
                if descKilled {
                    descendantsTerminated += 1
                } else {
                    descendantsRemaining += 1
                }
            } else {
                descendantsTerminated += 1
            }
        }

        return ProcessTerminationResult(
            record: record,
            outcome: parentOutcome,
            descendantsTerminated: descendantsTerminated,
            descendantsRemaining: descendantsRemaining,
            durationSeconds: Self.seconds(from: clock.duration(to: .now))
        )
    }

    private func waitUntilProcessStops(
        record: ManagedProcessRecord,
        timeoutSeconds: Double
    ) async -> Bool {
        let deadline = ContinuousClock.now + .milliseconds(Int(max(50, timeoutSeconds * 1000)))
        while ContinuousClock.now < deadline {
            guard let live = inspector.inspect(pid: record.pid), record.matches(liveIdentity: live) else {
                return true
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
        guard let live = inspector.inspect(pid: record.pid), record.matches(liveIdentity: live) else {
            return true
        }
        return false
    }

    private static func identitiesMatch(recorded: ProcessIdentity, live: ProcessIdentity) -> Bool {
        guard recorded.pid == live.pid,
              recorded.startTimeSec == live.startTimeSec,
              recorded.startTimeUsec == live.startTimeUsec else {
            return false
        }
        if let rPath = SystemProcessIdentityInspector.canonicalPath(recorded.executablePath),
           let lPath = SystemProcessIdentityInspector.canonicalPath(live.executablePath),
           !rPath.isEmpty, !lPath.isEmpty {
            return rPath == lPath || (rPath as NSString).lastPathComponent == (lPath as NSString).lastPathComponent
        }
        return true
    }

    // MARK: - Atomic JSON Persistence

    private func persistRecordsAtomically() {
        guard let storageURL else { return }
        let snapshot = records.values.sorted { $0.startedAt < $1.startedAt }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        try? FileManager.default.createDirectory(
            at: storageURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: storageURL, options: [.atomic])
    }

    private func loadPersistedRecords() -> [ManagedProcessRecord] {
        guard let storageURL,
              let data = try? Data(contentsOf: storageURL) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([ManagedProcessRecord].self, from: data)) ?? []
    }

    private static func seconds(from duration: Duration) -> Double {
        let (sec, atto) = duration.components
        return Double(sec) + Double(atto) / 1e18
    }
}
