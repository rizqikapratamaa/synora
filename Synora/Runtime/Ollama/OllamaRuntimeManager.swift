import Foundation

public enum RuntimeManagerError: LocalizedError, Equatable, Sendable {
    case notInstalled
    case alreadyRunningExternally
    case portConflict(host: String, port: Int)
    case cannotStopExternalRuntime
    case invalidConfiguration(String)
    case startupTimeout(String)
    case launchFailed(String)
    case shuttingDown

    public var errorDescription: String? {
        switch self {
        case .notInstalled:
            "Ollama was not found on this Mac. Install Ollama natively (e.g. `brew install ollama` or Ollama.app) or configure a custom executable path."
        case .alreadyRunningExternally:
            "An external Ollama server is already running on the configured port. Synora attached in read-only lifecycle mode."
        case .portConflict(let host, let port):
            "Port \(port) on \(host) is already occupied by another process that is not a healthy Ollama server."
        case .cannotStopExternalRuntime:
            "Synora cannot stop an externally managed Ollama server. Stop it through Ollama.app, Homebrew (`brew services stop ollama`), or its parent terminal."
        case .invalidConfiguration(let detail):
            "Invalid runtime configuration: \(detail)"
        case .startupTimeout(let detail):
            "Ollama server did not become healthy in time: \(detail)"
        case .launchFailed(let detail):
            "Failed to launch Ollama server: \(detail)"
        case .shuttingDown:
            "Cannot start Ollama while Synora is shutting down."
        }
    }
}

/// Manages native Ollama server discovery, safe process ownership, attach-only external mode,
/// health checks, log capture, and crash recovery (ADR-0005).
public actor OllamaRuntimeManager: RuntimeManager {
    public nonisolated let runtimeName = "Ollama"

    private var config: OllamaRuntimeConfig
    private let discovery: OllamaDiscovery
    private let processLauncher: any ProcessLauncher
    private let httpClient: any HTTPClientProtocol
    private let logger: LogStore
    private let processRegistry: ManagedProcessRegistry?

    private var managedProcess: (any ManagedProcessHandle)?
    private var activeProcessRecordID: UUID?
    private var state: RuntimeLifecycleState = .stopped
    private var installation: RuntimeInstallation?
    private var lastHealth: RuntimeHealth?
    private var intentionalStop = false
    private var isShuttingDown = false
    private var consecutiveCrashRecoveries = 0
    private var pendingRestartRequired = false

    public init(
        config: OllamaRuntimeConfig = OllamaRuntimeConfig(),
        discovery: OllamaDiscovery = OllamaDiscovery(),
        processLauncher: any ProcessLauncher = FoundationProcessLauncher(),
        httpClient: any HTTPClientProtocol,
        logger: LogStore,
        processRegistry: ManagedProcessRegistry? = nil
    ) {
        self.config = config
        self.discovery = discovery
        self.processLauncher = processLauncher
        self.httpClient = httpClient
        self.logger = logger
        self.processRegistry = processRegistry
    }

    public func beginShutdownMode() {
        isShuttingDown = true
        intentionalStop = true
    }

    public func resumeAcceptingStarts() {
        isShuttingDown = false
    }

    public func managedListeningPortIfOwned() -> Int? {
        guard state.ownership == .managedBySynora, managedProcess != nil else { return nil }
        return config.port
    }

    public func currentConfig() -> OllamaRuntimeConfig { config }
    public func currentState() -> RuntimeLifecycleState { state }
    public func currentInstallation() -> RuntimeInstallation? { installation }
    public func currentHealth() -> RuntimeHealth? { lastHealth }
    public func requiresRestartForConfig() -> Bool { pendingRestartRequired }

    public func updateConfig(_ newConfig: OllamaRuntimeConfig) throws {
        _ = try InputValidator.validateRuntimeHost(newConfig.host)
        _ = try InputValidator.validatePort(newConfig.port)
        if let custom = newConfig.customExecutablePath, !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            _ = try InputValidator.validateExecutablePath(custom, checkFileSystem: false)
        }
        let envChanged = newConfig.environmentVariables != config.environmentVariables
            || newConfig.customExecutablePath != config.customExecutablePath
        self.config = newConfig
        if envChanged && state.ownership == .managedBySynora {
            pendingRestartRequired = true
        }
    }

    public func discoverInstallation() async -> RuntimeInstallation? {
        var found = discovery.discover(customPath: config.customExecutablePath)
        if let execPath = found?.executablePath {
            if let versionOutput = try? await processLauncher.runCommandForOutput(
                executablePath: execPath,
                arguments: ["--version"]
            ) {
                let parsed = Self.parseCLIVersion(versionOutput)
                found = RuntimeInstallation(executablePath: execPath, source: found!.source, version: parsed)
            }
        }
        self.installation = found
        return found
    }

    public func checkHealth() async -> RuntimeHealth {
        let clock = ContinuousClock.now
        guard let url = URL(string: "\(config.endpointURLString)/api/version") else {
            let health = RuntimeHealth(isHealthy: false, detail: "Invalid runtime endpoint URL")
            self.lastHealth = health
            return health
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 3
        do {
            let response = try await httpClient.data(for: req)
            let elapsedMs = Self.milliseconds(from: clock.duration(to: .now))
            if (200...299).contains(response.statusCode),
               let decoded = try? JSONDecoder().decode(OllamaVersionResponse.self, from: response.body) {
                let health = RuntimeHealth(
                    isHealthy: true,
                    version: decoded.version,
                    latencyMilliseconds: elapsedMs,
                    detail: "Healthy (Ollama v\(decoded.version))"
                )
                self.lastHealth = health
                return health
            } else {
                let health = RuntimeHealth(
                    isHealthy: false,
                    latencyMilliseconds: elapsedMs,
                    detail: "Unexpected HTTP \(response.statusCode) from \(config.endpointURLString)"
                )
                self.lastHealth = health
                return health
            }
        } catch {
            let health = RuntimeHealth(
                isHealthy: false,
                detail: "Unreachable at \(config.endpointURLString)"
            )
            self.lastHealth = health
            return health
        }
    }

    public func refreshStatus() async -> RuntimeLifecycleState {
        let found = await discoverInstallation()
        let health = await checkHealth()

        if let proc = managedProcess, proc.isRunning {
            if health.isHealthy {
                state = .running(ownership: .managedBySynora, pid: proc.processIdentifier, version: health.version ?? found?.version)
            } else {
                state = .starting(progress: "Managed Ollama process running (PID \(proc.processIdentifier)), awaiting health…")
            }
            return state
        }

        // Not managed by Synora — check if an external Ollama server is already responding.
        if health.isHealthy {
            if found == nil {
                installation = RuntimeInstallation(executablePath: nil, source: .externalEndpointOnly, version: health.version)
            }
            state = .running(ownership: .externalAttachOnly, pid: nil, version: health.version)
            return state
        }

        if found == nil {
            state = .notInstalled
        } else {
            state = .stopped
        }
        return state
    }

    public func start() async throws -> RuntimeLifecycleState {
        guard !isShuttingDown else {
            throw RuntimeManagerError.shuttingDown
        }

        // 1. Validate configuration
        do {
            _ = try InputValidator.validateRuntimeHost(config.host)
            _ = try InputValidator.validatePort(config.port)
        } catch {
            throw RuntimeManagerError.invalidConfiguration(error.localizedDescription)
        }

        // 2. Prevent duplicate instance if Synora already runs a managed server
        if let proc = managedProcess, proc.isRunning {
            let health = await checkHealth()
            state = .running(ownership: .managedBySynora, pid: proc.processIdentifier, version: health.version)
            return state
        }

        // 3. Check if an external Ollama server is already healthy on the configured port -> Attach-Only!
        let existingHealth = await checkHealth()
        if existingHealth.isHealthy {
            state = .running(ownership: .externalAttachOnly, pid: nil, version: existingHealth.version)
            await logger.log(.info, category: .runtime, "Detected healthy external Ollama server at \(config.endpointURLString); attached in read-only lifecycle mode.")
            return state
        }

        // 4. Detect port conflict with a non-Ollama process before spawning
        if processLauncher.isPortListening(host: config.host, port: config.port) {
            state = .failed(message: RuntimeManagerError.portConflict(host: config.host, port: config.port).localizedDescription)
            await logger.log(.error, category: .runtime, "Port conflict on \(config.host):\(config.port) — another process is listening.")
            throw RuntimeManagerError.portConflict(host: config.host, port: config.port)
        }

        // 5. Discover native binary
        let found = await discoverInstallation()
        guard let execPath = found?.executablePath else {
            state = .notInstalled
            throw RuntimeManagerError.notInstalled
        }

        // 6. Launch managed process with structured args & validated env vars
        intentionalStop = false
        pendingRestartRequired = false
        state = .starting(progress: "Launching Ollama server…")
        await logger.log(.info, category: .runtime, "Starting managed Ollama server (\(execPath)) on \(config.endpointURLString)")

        let logStore = self.logger
        let handle: any ManagedProcessHandle
        do {
            handle = try processLauncher.launch(
                executablePath: execPath,
                arguments: ["serve"],
                environment: config.environmentVariables,
                onOutput: { line in
                    Task {
                        await logStore.log(.debug, category: .runtime, "[ollama] \(line)")
                    }
                },
                onTermination: { [weak self] exitCode in
                    Task {
                        await self?.handleManagedTermination(exitCode: exitCode)
                    }
                }
            )
        } catch {
            state = .failed(message: error.localizedDescription)
            await logger.log(.error, category: .runtime, "Failed to launch Ollama: \(error.localizedDescription)")
            throw RuntimeManagerError.launchFailed(error.localizedDescription)
        }

        managedProcess = handle
        if let registry = processRegistry {
            let record = await registry.register(
                resourceID: "runtime-ollama",
                resourceType: .runtimeServer,
                providerID: ProviderID.ollama.rawValue,
                runtimeID: "ollama",
                pid: handle.processIdentifier,
                executablePath: execPath,
                listeningHost: config.host,
                listeningPort: config.port
            )
            activeProcessRecordID = record.id
        }

        // 7. Poll health endpoint up to ~10 seconds (20 attempts)
        for attempt in 1...20 {
            if isShuttingDown {
                intentionalStop = true
                _ = try? await stop()
                throw RuntimeManagerError.shuttingDown
            }
            if !handle.isRunning {
                let errMsg = "Ollama exited during startup."
                state = .failed(message: errMsg)
                managedProcess = nil
                if let recID = activeProcessRecordID {
                    await processRegistry?.unregister(recordID: recID)
                    activeProcessRecordID = nil
                }
                throw RuntimeManagerError.launchFailed(errMsg)
            }
            let health = await checkHealth()
            if health.isHealthy {
                consecutiveCrashRecoveries = 0
                state = .running(ownership: .managedBySynora, pid: handle.processIdentifier, version: health.version ?? found?.version)
                await logger.log(.info, category: .runtime, "Managed Ollama ready (PID \(handle.processIdentifier), v\(health.version ?? "unknown")).")
                return state
            }
            state = .starting(progress: "Waiting for Ollama health check (\(attempt)/20)…")
            try? await Task.sleep(for: .milliseconds(250))
        }

        // Startup timed out — terminate our own managed process cleanly
        intentionalStop = true
        if let recID = activeProcessRecordID, let registry = processRegistry {
            _ = await registry.terminateProcess(recordID: recID, gracefulTimeoutSeconds: 2.0, escalationTimeoutSeconds: 1.0)
            activeProcessRecordID = nil
        }
        handle.terminate()
        managedProcess = nil
        let msg = "Timed out waiting for \(config.endpointURLString)/api/version"
        state = .failed(message: msg)
        await logger.log(.error, category: .runtime, msg)
        throw RuntimeManagerError.startupTimeout(msg)
    }

    public func stop() async throws -> RuntimeLifecycleState {
        // NEVER silently terminate externally managed runtimes (ADR-0005, ADR-0049).
        if state.ownership == .externalAttachOnly && managedProcess == nil {
            await logger.log(.warning, category: .runtime, "Refused to stop externally managed Ollama server.")
            throw RuntimeManagerError.cannotStopExternalRuntime
        }

        guard let proc = managedProcess else {
            if let recID = activeProcessRecordID {
                await processRegistry?.unregister(recordID: recID)
                activeProcessRecordID = nil
            }
            state = (installation == nil) ? .notInstalled : .stopped
            return state
        }

        intentionalStop = true
        state = .stopping
        await logger.log(.info, category: .runtime, "Stopping Synora-managed Ollama server (PID \(proc.processIdentifier))…")

        // Use verified ManagedProcessRegistry for real OS processes (graceful SIGTERM -> descendant cleanup -> verified SIGKILL escalation)
        if let recID = activeProcessRecordID, let registry = processRegistry {
            let result = await registry.terminateProcess(
                recordID: recID,
                gracefulTimeoutSeconds: 4.0,
                escalationTimeoutSeconds: 1.5
            )
            activeProcessRecordID = nil
            if let result, result.descendantsTerminated > 0 {
                await logger.log(.info, category: .runtime, "Cleaned up \(result.descendantsTerminated) Ollama runner/descendant process(es).")
            }
        }

        // Also signal the abstract handle directly for deterministic mocked unit tests
        if proc.isRunning {
            proc.terminate()
            for _ in 0..<20 {
                if !proc.isRunning { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }

        managedProcess = nil
        pendingRestartRequired = false
        state = .stopped
        await logger.log(.info, category: .runtime, "Managed Ollama server stopped.")
        return state
    }

    public func restart() async throws -> RuntimeLifecycleState {
        guard !isShuttingDown else {
            throw RuntimeManagerError.shuttingDown
        }
        if state.ownership == .externalAttachOnly && managedProcess == nil {
            throw RuntimeManagerError.cannotStopExternalRuntime
        }
        _ = try await stop()
        return try await start()
    }

    /// Invoked during strict application termination (ADR-0042).
    /// Unconditionally stops any Synora-managed Ollama server and never touches external servers.
    public func handleApplicationWillTerminate() async {
        beginShutdownMode()
        guard managedProcess != nil || activeProcessRecordID != nil else { return }
        _ = try? await stop()
    }

    private func handleManagedTermination(exitCode: Int32) async {
        managedProcess = nil
        if let recID = activeProcessRecordID {
            await processRegistry?.unregister(recordID: recID)
            activeProcessRecordID = nil
        }
        if intentionalStop || isShuttingDown {
            state = .stopped
            return
        }

        await logger.log(.warning, category: .runtime, "Managed Ollama server exited unexpectedly (exit code \(exitCode)).")
        state = .failed(message: "Unexpected termination (exit code \(exitCode))")

        if config.autoRestartOnCrash && !isShuttingDown && consecutiveCrashRecoveries < 2 {
            consecutiveCrashRecoveries += 1
            await logger.log(.info, category: .runtime, "Attempting automatic recovery (\(consecutiveCrashRecoveries)/2)…")
            try? await Task.sleep(for: .milliseconds(500))
            guard !isShuttingDown else { return }
            _ = try? await start()
        }
    }

    public static func parseCLIVersion(_ output: String) -> String? {
        // Example: "ollama version is 0.6.2"
        let tokens = output.split(whereSeparator: { $0.isWhitespace })
        for token in tokens.reversed() {
            let cleaned = token.trimmingCharacters(in: CharacterSet(charactersIn: "v.,;"))
            if cleaned.first?.isNumber == true && cleaned.contains(".") {
                return cleaned
            }
        }
        return nil
    }

    private static func milliseconds(from duration: Duration) -> Double {
        let (sec, atto) = duration.components
        return (Double(sec) + Double(atto) / 1e18) * 1000.0
    }
}
