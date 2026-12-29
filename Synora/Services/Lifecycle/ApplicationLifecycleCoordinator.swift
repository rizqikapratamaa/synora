import Foundation

/// Ordered 8-stage shutdown progression (ADR-0046).
public enum ShutdownStage: Int, CaseIterable, Codable, Hashable, Sendable {
    case enteringShutdown = 1
    case cancellingOperations = 2
    case persistingState = 3
    case releasingInferenceResources = 4
    case stoppingManagedServices = 5
    case releasingNativeResources = 6
    case verifyingCleanup = 7
    case terminating = 8

    public var userFacingStatus: String {
        switch self {
        case .enteringShutdown: "Preparing shutdown…"
        case .cancellingOperations: "Finishing active operations…"
        case .persistingState: "Saving conversations…"
        case .releasingInferenceResources: "Releasing models…"
        case .stoppingManagedServices: "Stopping local runtimes…"
        case .releasingNativeResources: "Closing audio services…"
        case .verifyingCleanup: "Verifying cleanup…"
        case .terminating: "Completing shutdown…"
        }
    }
}

public enum AppLifecyclePhase: Equatable, Sendable {
    case launching
    case running
    case stoppingManagedResources(stage: ShutdownStage)
    case terminating(stage: ShutdownStage)
    case terminated

    public var isTerminatingOrTerminated: Bool {
        switch self {
        case .terminating, .terminated: true
        default: false
        }
    }

    public var isBusyStopping: Bool {
        switch self {
        case .stoppingManagedResources, .terminating: true
        default: false
        }
    }
}

/// Configurable bounded timeouts for graceful shutdown and escalation (ADR-0046).
public struct ShutdownTimeouts: Equatable, Sendable {
    /// Graceful wait after SIGTERM (default 4.0s; responsive processes exit in < 200ms).
    public var gracefulProcessSeconds: Double
    /// Bounded wait after verified SIGKILL escalation.
    public var escalationSeconds: Double
    /// Hard upper bound for the entire shutdown sequence so macOS termination never hangs.
    public var overallDeadlineSeconds: Double

    public init(
        gracefulProcessSeconds: Double = 4.0,
        escalationSeconds: Double = 1.5,
        overallDeadlineSeconds: Double = 10.0
    ) {
        self.gracefulProcessSeconds = max(0.2, gracefulProcessSeconds)
        self.escalationSeconds = max(0.2, escalationSeconds)
        self.overallDeadlineSeconds = max(1.0, overallDeadlineSeconds)
    }

    public static let `default` = ShutdownTimeouts()
}

/// Live item displayed in the Resource Ownership Dashboard (Section 16).
public struct ResourceInventoryEntry: Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let resourceType: ManagedResourceType
    public let ownership: ManagedResourceOwnership
    public let lifecycleState: String
    public let pid: Int32?
    public let endpoint: String?
    public let estimatedMemoryBytes: Int64?
    public let shutdownBehavior: String
    public let detail: String?

    public init(
        id: String,
        name: String,
        resourceType: ManagedResourceType,
        ownership: ManagedResourceOwnership,
        lifecycleState: String,
        pid: Int32? = nil,
        endpoint: String? = nil,
        estimatedMemoryBytes: Int64? = nil,
        shutdownBehavior: String,
        detail: String? = nil
    ) {
        self.id = id
        self.name = name
        self.resourceType = resourceType
        self.ownership = ownership
        self.lifecycleState = lifecycleState
        self.pid = pid
        self.endpoint = endpoint
        self.estimatedMemoryBytes = estimatedMemoryBytes
        self.shutdownBehavior = shutdownBehavior
        self.detail = detail
    }
}

public enum ShutdownExecutionMode: String, Codable, Equatable, Sendable {
    case applicationQuit
    case manualStopAll
}

/// Structured audit report produced at the end of Stage 7/8 verifying cleanup outcomes.
public struct ShutdownReport: Equatable, Sendable {
    public let mode: ShutdownExecutionMode
    public let startedAt: Date
    public let completedAt: Date
    public let durationSeconds: Double
    public let completedStages: [ShutdownStage]
    public let processResults: [ProcessTerminationResult]
    public let remainingOwnedPIDs: [Int32]
    public let remainingOwnedPorts: [Int]
    public let databaseFlushed: Bool
    public let errors: [String]

    public var isClean: Bool {
        remainingOwnedPIDs.isEmpty && remainingOwnedPorts.isEmpty && errors.isEmpty
    }

    public init(
        mode: ShutdownExecutionMode,
        startedAt: Date,
        completedAt: Date,
        durationSeconds: Double,
        completedStages: [ShutdownStage],
        processResults: [ProcessTerminationResult],
        remainingOwnedPIDs: [Int32],
        remainingOwnedPorts: [Int],
        databaseFlushed: Bool,
        errors: [String]
    ) {
        self.mode = mode
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.durationSeconds = durationSeconds
        self.completedStages = completedStages
        self.processResults = processResults
        self.remainingOwnedPIDs = remainingOwnedPIDs
        self.remainingOwnedPorts = remainingOwnedPorts
        self.databaseFlushed = databaseFlushed
        self.errors = errors
    }
}

/// Stage callbacks connecting `ApplicationLifecycleCoordinator` to application subsystems without circular coupling.
public struct LifecycleShutdownHooks: Sendable {
    public var onEnterShutdown: @Sendable (_ isApplicationQuit: Bool) async -> Void
    public var onCancelActiveOperations: @Sendable () async -> Void
    public var onPersistState: @Sendable () async throws -> Bool
    public var onReleaseInferenceResources: @Sendable () async -> Void
    public var onStopManagedServices: @Sendable () async -> [String]
    public var onReleaseNativeResources: @Sendable (_ isApplicationQuit: Bool) async -> Void
    public var onVerifyOwnedPortsClosed: @Sendable () async -> [Int]
    public var onStageChanged: @Sendable (ShutdownStage) async -> Void

    public init(
        onEnterShutdown: @escaping @Sendable (_ isApplicationQuit: Bool) async -> Void = { _ in },
        onCancelActiveOperations: @escaping @Sendable () async -> Void = {},
        onPersistState: @escaping @Sendable () async throws -> Bool = { true },
        onReleaseInferenceResources: @escaping @Sendable () async -> Void = {},
        onStopManagedServices: @escaping @Sendable () async -> [String] = { [] },
        onReleaseNativeResources: @escaping @Sendable (_ isApplicationQuit: Bool) async -> Void = { _ in },
        onVerifyOwnedPortsClosed: @escaping @Sendable () async -> [Int] = { [] },
        onStageChanged: @escaping @Sendable (ShutdownStage) async -> Void = { _ in }
    ) {
        self.onEnterShutdown = onEnterShutdown
        self.onCancelActiveOperations = onCancelActiveOperations
        self.onPersistState = onPersistState
        self.onReleaseInferenceResources = onReleaseInferenceResources
        self.onStopManagedServices = onStopManagedServices
        self.onReleaseNativeResources = onReleaseNativeResources
        self.onVerifyOwnedPortsClosed = onVerifyOwnedPortsClosed
        self.onStageChanged = onStageChanged
    }
}

public enum LifecycleRejectionError: LocalizedError, Equatable, Sendable {
    case shuttingDown(operation: String)

    public var errorDescription: String? {
        switch self {
        case .shuttingDown(let op):
            "Cannot start \(op) while Synora is shutting down."
        }
    }
}

/// Centralized application lifecycle and 8-stage bounded shutdown coordinator (ADR-0041, ADR-0042, ADR-0046).
/// Guarantees idempotency under duplicate quit signals, rejects new work in Stage 1, and ensures
/// every registered Synora-owned process and resource is cleanly released before termination.
public actor ApplicationLifecycleCoordinator {
    private let processRegistry: ManagedProcessRegistry
    private let timeouts: ShutdownTimeouts
    private let logger: LogStore

    private var phase: AppLifecyclePhase = .launching
    private var inFlightQuitTask: Task<ShutdownReport, Never>?
    private var inFlightManualStopTask: Task<ShutdownReport, Never>?
    private var lastReport: ShutdownReport?

    public init(
        processRegistry: ManagedProcessRegistry,
        timeouts: ShutdownTimeouts = .default,
        logger: LogStore = LogStore()
    ) {
        self.processRegistry = processRegistry
        self.timeouts = timeouts
        self.logger = logger
    }

    public func currentPhase() -> AppLifecyclePhase { phase }
    public func lastShutdownReport() -> ShutdownReport? { lastReport }

    public func markRunning() {
        if case .launching = phase {
            phase = .running
        }
    }

    /// Stage 1 admission guard: returns false as soon as Synora enters shutdown or manual stop-all.
    public func isAcceptingNewWork() -> Bool {
        switch phase {
        case .launching, .running:
            true
        case .stoppingManagedResources, .terminating, .terminated:
            false
        }
    }

    public func requireAcceptingNewWork(for operation: String) throws {
        guard isAcceptingNewWork() else {
            throw LifecycleRejectionError.shuttingDown(operation: operation)
        }
    }

    /// Idempotent complete 8-stage application termination sequence (Command + Q / App Menu / Dock Quit).
    /// Multiple simultaneous termination calls coalesce onto the exact same in-flight task.
    public func initiateApplicationShutdown(hooks: LifecycleShutdownHooks) async -> ShutdownReport {
        if case .terminated = phase, let existing = lastReport, existing.mode == .applicationQuit {
            return existing
        }
        if let activeTask = inFlightQuitTask {
            return await activeTask.value
        }

        let task = Task<ShutdownReport, Never> {
            await self.executeSequence(mode: .applicationQuit, hooks: hooks)
        }
        inFlightQuitTask = task
        let report = await task.value
        lastReport = report
        return report
    }

    /// Stops all Synora-owned runtimes, active operations, proxy, and audio resources while keeping
    /// Synora open for lazy re-initialization (Section 17).
    public func stopAllManagedResources(hooks: LifecycleShutdownHooks) async -> ShutdownReport {
        if case .terminating = phase, let activeQuit = inFlightQuitTask {
            return await activeQuit.value
        }
        if case .terminated = phase, let existing = lastReport {
            return existing
        }
        if let activeManual = inFlightManualStopTask {
            return await activeManual.value
        }

        let task = Task<ShutdownReport, Never> {
            await self.executeSequence(mode: .manualStopAll, hooks: hooks)
        }
        inFlightManualStopTask = task
        let report = await task.value
        inFlightManualStopTask = nil
        lastReport = report
        if !phase.isTerminatingOrTerminated {
            phase = .running
        }
        return report
    }

    // MARK: - 8-Stage Ordered Sequence

    private func executeSequence(
        mode: ShutdownExecutionMode,
        hooks: LifecycleShutdownHooks
    ) async -> ShutdownReport {
        let isQuit = (mode == .applicationQuit)
        let startedAt = Date()
        let clock = ContinuousClock.now
        let hardDeadline = clock + .milliseconds(Int(timeouts.overallDeadlineSeconds * 1000))

        var completedStages: [ShutdownStage] = []
        var processResults: [ProcessTerminationResult] = []
        var errors: [String] = []
        var dbFlushed = false

        func enterStage(_ stage: ShutdownStage) async {
            phase = isQuit ? .terminating(stage: stage) : .stoppingManagedResources(stage: stage)
            await hooks.onStageChanged(stage)
        }

        func remainingSeconds() -> Double {
            let dur = ContinuousClock.now.duration(to: hardDeadline)
            let (sec, atto) = dur.components
            return max(0.1, Double(sec) + Double(atto) / 1e18)
        }

        await logger.log(
            .info,
            category: .app,
            isQuit
                ? "Beginning Synora 8-stage complete shutdown sequence."
                : "Beginning Stop All Managed Resources sequence."
        )

        // Stage 1 — Enter Shutdown Mode
        await enterStage(.enteringShutdown)
        await hooks.onEnterShutdown(isQuit)
        completedStages.append(.enteringShutdown)

        // Stage 2 — Cancel Active Operations
        await enterStage(.cancellingOperations)
        await hooks.onCancelActiveOperations()
        completedStages.append(.cancellingOperations)

        // Stage 3 — Persist Application State
        await enterStage(.persistingState)
        do {
            dbFlushed = try await hooks.onPersistState()
        } catch {
            errors.append("State persistence error: \(error.localizedDescription)")
        }
        completedStages.append(.persistingState)

        // Stage 4 — Release Inference Resources
        await enterStage(.releasingInferenceResources)
        await hooks.onReleaseInferenceResources()
        completedStages.append(.releasingInferenceResources)

        // Stage 5 — Stop Managed Services (Runtime Managers + Registry Safety Net)
        await enterStage(.stoppingManagedServices)
        let serviceErrors = await hooks.onStopManagedServices()
        errors.append(contentsOf: serviceErrors)

        // Safety net: ensure any remaining registered Synora-owned subprocesses and verified descendants are stopped.
        let remainingBudget = remainingSeconds()
        let gracefulCap = min(timeouts.gracefulProcessSeconds, max(0.3, remainingBudget * 0.65))
        let escalationCap = min(timeouts.escalationSeconds, max(0.2, remainingBudget * 0.25))
        let registryResults = await processRegistry.terminateAllOwned(
            gracefulTimeoutSeconds: gracefulCap,
            escalationTimeoutSeconds: escalationCap
        )
        processResults.append(contentsOf: registryResults)
        for res in registryResults {
            if case .failed(let msg) = res.outcome {
                errors.append(msg)
            }
            if res.descendantsRemaining > 0 {
                errors.append("\(res.descendantsRemaining) descendant process(es) of '\(res.record.resourceID)' remained alive.")
            }
        }
        completedStages.append(.stoppingManagedServices)

        // Stage 6 — Release Native Resources
        await enterStage(.releasingNativeResources)
        await hooks.onReleaseNativeResources(isQuit)
        completedStages.append(.releasingNativeResources)

        // Stage 7 — Verify Cleanup
        await enterStage(.verifyingCleanup)
        let stillAlive = await processRegistry.verifyNoOwnedProcessesRemaining()
        let remainingPIDs = stillAlive.map(\.pid)
        let remainingPorts = await hooks.onVerifyOwnedPortsClosed()
        if !remainingPIDs.isEmpty {
            errors.append("Owned process(es) still active after verification: \(remainingPIDs)")
        }
        if !remainingPorts.isEmpty {
            errors.append("Owned listening port(s) still active after verification: \(remainingPorts)")
        }
        completedStages.append(.verifyingCleanup)

        // Stage 8 — Complete / Terminate
        if isQuit {
            await enterStage(.terminating)
            completedStages.append(.terminating)
            phase = .terminated
        }

        let completedAt = Date()
        let elapsed = Self.seconds(from: clock.duration(to: .now))

        await logger.log(
            errors.isEmpty ? .info : .warning,
            category: .app,
            "\(isQuit ? "Shutdown" : "Stop-All") completed in \(String(format: "%.3fs", elapsed)) (clean=\(errors.isEmpty), processes=\(processResults.count), remainingPIDs=\(remainingPIDs.count), remainingPorts=\(remainingPorts.count))."
        )

        return ShutdownReport(
            mode: mode,
            startedAt: startedAt,
            completedAt: completedAt,
            durationSeconds: elapsed,
            completedStages: completedStages,
            processResults: processResults,
            remainingOwnedPIDs: remainingPIDs,
            remainingOwnedPorts: remainingPorts,
            databaseFlushed: dbFlushed,
            errors: errors
        )
    }

    private static func seconds(from duration: Duration) -> Double {
        let (sec, atto) = duration.components
        return Double(sec) + Double(atto) / 1e18
    }
}
