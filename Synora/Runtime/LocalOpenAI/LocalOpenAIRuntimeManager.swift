import Foundation

public enum LocalOpenAIRuntimeKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case llamaCpp
    case mlx

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .llamaCpp: "llama.cpp (llama-server)"
        case .mlx: "MLX (mlx_lm.server)"
        }
    }

    public var providerID: ProviderID {
        switch self {
        case .llamaCpp: .llamaCpp
        case .mlx: .mlx
        }
    }

    public var defaultExecutableNames: [String] {
        switch self {
        case .llamaCpp: ["llama-server"]
        case .mlx: ["mlx_lm.server"]
        }
    }

    public var defaultPort: Int {
        switch self {
        case .llamaCpp: 8080
        case .mlx: 8081
        }
    }

    public var defaultCandidatePaths: [(String, RuntimeInstallSource)] {
        switch self {
        case .llamaCpp:
            return [
                ("/opt/homebrew/bin/llama-server", .homebrewAppleSilicon),
                ("/usr/local/bin/llama-server", .homebrewIntelOrUnix)
            ]
        case .mlx:
            let home = NSHomeDirectory()
            return [
                ("/opt/homebrew/bin/mlx_lm.server", .homebrewAppleSilicon),
                ("/usr/local/bin/mlx_lm.server", .homebrewIntelOrUnix),
                ("\(home)/.local/bin/mlx_lm.server", .pathLookup)
            ]
        }
    }
}

/// Configuration for a managed `llama.cpp` or `MLX` local OpenAI-compatible server.
public struct LocalOpenAIRuntimeConfig: Codable, Hashable, Sendable {
    public var kind: LocalOpenAIRuntimeKind
    public var customExecutablePath: String?
    public var host: String
    public var port: Int
    /// For llama.cpp: path to local `.gguf` file. For MLX: Hugging Face repo ID or local MLX directory.
    public var modelPathOrID: String
    public var contextLength: Int

    public var baseURLString: String {
        "http://\(host):\(port)/v1"
    }

    public init(
        kind: LocalOpenAIRuntimeKind,
        customExecutablePath: String? = nil,
        host: String = "127.0.0.1",
        port: Int? = nil,
        modelPathOrID: String = "",
        contextLength: Int = 4096
    ) {
        self.kind = kind
        self.customExecutablePath = customExecutablePath
        self.host = host
        self.port = port ?? kind.defaultPort
        self.modelPathOrID = modelPathOrID
        self.contextLength = max(512, contextLength)
    }

    public func buildLaunchArguments() throws -> [String] {
        _ = try InputValidator.validateRuntimeHost(host, allowNonLoopback: false)
        _ = try InputValidator.validatePort(port)
        let model = modelPathOrID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            throw RuntimeManagerError.invalidConfiguration(
                kind == .llamaCpp
                    ? "Specify a local .gguf model file path before starting llama-server."
                    : "Specify a local MLX model directory or Hugging Face model ID (e.g. mlx-community/Qwen2.5-7B-Instruct-4bit) before starting mlx_lm.server."
            )
        }
        guard !model.contains("\0"), !model.contains("\n") else {
            throw RuntimeManagerError.invalidConfiguration("Model argument contains disallowed characters.")
        }

        switch kind {
        case .llamaCpp:
            return [
                "--host", host,
                "--port", String(port),
                "--model", model,
                "--ctx-size", String(contextLength)
            ]
        case .mlx:
            return [
                "--host", host,
                "--port", String(port),
                "--model", model
            ]
        }
    }
}

/// Native `RuntimeManager` for `llama.cpp` (`llama-server`) and `MLX` (`mlx_lm.server`) (ADR-0025).
/// Preserves strict loopback binding, structured `Process.arguments`, explicit process ownership,
/// and attach-only mode for externally running servers.
public actor LocalOpenAIRuntimeManager: RuntimeManager {
    public nonisolated let runtimeName: String
    public nonisolated let kind: LocalOpenAIRuntimeKind

    private var config: LocalOpenAIRuntimeConfig
    private let fileChecker: any ExecutableFileChecking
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

    public init(
        config: LocalOpenAIRuntimeConfig,
        fileChecker: any ExecutableFileChecking = SystemExecutableFileChecker(),
        processLauncher: any ProcessLauncher = FoundationProcessLauncher(),
        httpClient: any HTTPClientProtocol,
        logger: LogStore,
        processRegistry: ManagedProcessRegistry? = nil
    ) {
        self.kind = config.kind
        self.runtimeName = config.kind.displayName
        self.config = config
        self.fileChecker = fileChecker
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

    public func currentConfig() -> LocalOpenAIRuntimeConfig { config }
    public func currentState() -> RuntimeLifecycleState { state }
    public func currentInstallation() -> RuntimeInstallation? { installation }
    public func currentHealth() -> RuntimeHealth? { lastHealth }

    public func updateConfig(_ newConfig: LocalOpenAIRuntimeConfig) throws {
        _ = try InputValidator.validateRuntimeHost(newConfig.host, allowNonLoopback: false)
        _ = try InputValidator.validatePort(newConfig.port)
        self.config = newConfig
    }

    public func discoverInstallation() async -> RuntimeInstallation? {
        if let custom = config.customExecutablePath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty,
           (try? InputValidator.validateExecutablePath(custom, checkFileSystem: false)) != nil,
           fileChecker.isExecutable(atPath: custom) {
            let found = RuntimeInstallation(executablePath: custom, source: .customConfigured)
            installation = found
            return found
        }

        for (path, source) in kind.defaultCandidatePaths where fileChecker.isExecutable(atPath: path) {
            let found = RuntimeInstallation(executablePath: path, source: source)
            installation = found
            return found
        }

        let pathDirs = fileChecker.environmentPATH().split(separator: ":").map(String.init)
        for dir in pathDirs where !dir.isEmpty {
            for bin in kind.defaultExecutableNames {
                let candidate = (dir as NSString).appendingPathComponent(bin)
                if fileChecker.isExecutable(atPath: candidate) {
                    let found = RuntimeInstallation(executablePath: candidate, source: .pathLookup)
                    installation = found
                    return found
                }
            }
        }

        installation = nil
        return nil
    }

    public func checkHealth() async -> RuntimeHealth {
        let clock = ContinuousClock.now
        guard let url = URL(string: "\(config.baseURLString)/models") else {
            let h = RuntimeHealth(isHealthy: false, detail: "Invalid endpoint URL")
            lastHealth = h
            return h
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 3
        do {
            let response = try await httpClient.data(for: req)
            let ms = Self.milliseconds(from: clock.duration(to: .now))
            if (200...299).contains(response.statusCode) {
                let h = RuntimeHealth(isHealthy: true, latencyMilliseconds: ms, detail: "Healthy (\(runtimeName))")
                lastHealth = h
                return h
            }
            let h = RuntimeHealth(isHealthy: false, latencyMilliseconds: ms, detail: "HTTP \(response.statusCode)")
            lastHealth = h
            return h
        } catch {
            let h = RuntimeHealth(isHealthy: false, detail: "Unreachable at \(config.baseURLString)")
            lastHealth = h
            return h
        }
    }

    public func refreshStatus() async -> RuntimeLifecycleState {
        let found = await discoverInstallation()
        let health = await checkHealth()

        if let proc = managedProcess, proc.isRunning {
            state = health.isHealthy
                ? .running(ownership: .managedBySynora, pid: proc.processIdentifier, version: nil)
                : .starting(progress: "Managed \(runtimeName) starting…")
            return state
        }

        if health.isHealthy {
            if found == nil {
                installation = RuntimeInstallation(executablePath: nil, source: .externalEndpointOnly)
            }
            state = .running(ownership: .externalAttachOnly, pid: nil, version: nil)
            return state
        }

        state = (found == nil) ? .notInstalled : .stopped
        return state
    }

    public func start() async throws -> RuntimeLifecycleState {
        guard !isShuttingDown else {
            throw RuntimeManagerError.shuttingDown
        }
        if let proc = managedProcess, proc.isRunning {
            state = .running(ownership: .managedBySynora, pid: proc.processIdentifier, version: nil)
            return state
        }

        // Attach safely if an external instance is already healthy on the configured port
        let existing = await checkHealth()
        if existing.isHealthy {
            state = .running(ownership: .externalAttachOnly, pid: nil, version: nil)
            await logger.log(.info, category: .runtime, "Attached to external \(runtimeName) on \(config.baseURLString) in read-only mode.")
            return state
        }

        if processLauncher.isPortListening(host: config.host, port: config.port) {
            let err = RuntimeManagerError.portConflict(host: config.host, port: config.port)
            state = .failed(message: err.localizedDescription)
            throw err
        }

        let found = await discoverInstallation()
        guard let execPath = found?.executablePath else {
            state = .notInstalled
            throw RuntimeManagerError.notInstalled
        }

        let args = try config.buildLaunchArguments()
        intentionalStop = false
        state = .starting(progress: "Launching \(runtimeName)…")
        await logger.log(.info, category: .runtime, "Starting managed \(runtimeName) on \(config.baseURLString)")

        let logStore = self.logger
        let tag = kind.rawValue
        let handle = try processLauncher.launch(
            executablePath: execPath,
            arguments: args,
            environment: [:],
            onOutput: { line in
                Task { await logStore.log(.debug, category: .runtime, "[\(tag)] \(line)") }
            },
            onTermination: { [weak self] code in
                Task { await self?.handleTermination(exitCode: code) }
            }
        )
        managedProcess = handle
        if let registry = processRegistry {
            let record = await registry.register(
                resourceID: "runtime-\(kind.rawValue)",
                resourceType: .runtimeServer,
                providerID: kind.providerID.rawValue,
                runtimeID: kind.rawValue,
                pid: handle.processIdentifier,
                executablePath: execPath,
                listeningHost: config.host,
                listeningPort: config.port
            )
            activeProcessRecordID = record.id
        }

        for attempt in 1...25 {
            if isShuttingDown {
                intentionalStop = true
                _ = try? await stop()
                throw RuntimeManagerError.shuttingDown
            }
            if !handle.isRunning {
                managedProcess = nil
                if let recID = activeProcessRecordID {
                    await processRegistry?.unregister(recordID: recID)
                    activeProcessRecordID = nil
                }
                let msg = "\(runtimeName) exited during startup."
                state = .failed(message: msg)
                throw RuntimeManagerError.launchFailed(msg)
            }
            let health = await checkHealth()
            if health.isHealthy {
                state = .running(ownership: .managedBySynora, pid: handle.processIdentifier, version: nil)
                await logger.log(.info, category: .runtime, "Managed \(runtimeName) ready (PID \(handle.processIdentifier)).")
                return state
            }
            state = .starting(progress: "Waiting for \(runtimeName) health (\(attempt)/25)…")
            try? await Task.sleep(for: .milliseconds(250))
        }

        intentionalStop = true
        if let recID = activeProcessRecordID, let registry = processRegistry {
            _ = await registry.terminateProcess(recordID: recID, gracefulTimeoutSeconds: 2.0, escalationTimeoutSeconds: 1.0)
            activeProcessRecordID = nil
        }
        handle.terminate()
        managedProcess = nil
        let msg = "Timed out waiting for \(runtimeName) on \(config.baseURLString)"
        state = .failed(message: msg)
        throw RuntimeManagerError.startupTimeout(msg)
    }

    public func stop() async throws -> RuntimeLifecycleState {
        if state.ownership == .externalAttachOnly && managedProcess == nil {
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
        if let recID = activeProcessRecordID, let registry = processRegistry {
            _ = await registry.terminateProcess(recordID: recID, gracefulTimeoutSeconds: 4.0, escalationTimeoutSeconds: 1.5)
            activeProcessRecordID = nil
        }
        if proc.isRunning {
            proc.terminate()
            for _ in 0..<20 {
                if !proc.isRunning { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        managedProcess = nil
        state = .stopped
        await logger.log(.info, category: .runtime, "Stopped managed \(runtimeName).")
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

    private func handleTermination(exitCode: Int32) async {
        managedProcess = nil
        if let recID = activeProcessRecordID {
            await processRegistry?.unregister(recordID: recID)
            activeProcessRecordID = nil
        }
        if intentionalStop || isShuttingDown {
            state = .stopped
        } else {
            state = .failed(message: "\(runtimeName) exited unexpectedly (code \(exitCode))")
            await logger.log(.warning, category: .runtime, "\(runtimeName) exited unexpectedly (code \(exitCode)).")
        }
    }

    private static func milliseconds(from duration: Duration) -> Double {
        let (sec, atto) = duration.components
        return (Double(sec) + Double(atto) / 1e18) * 1000.0
    }
}
