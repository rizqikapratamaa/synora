import Foundation

/// How Ollama was discovered on this Mac.
public enum RuntimeInstallSource: String, Codable, Hashable, Sendable {
    case homebrewAppleSilicon
    case homebrewIntelOrUnix
    case officialMacApp
    case pathLookup
    case customConfigured
    case externalEndpointOnly

    public var label: String {
        switch self {
        case .homebrewAppleSilicon: "Homebrew (/opt/homebrew)"
        case .homebrewIntelOrUnix: "Homebrew / Unix (/usr/local)"
        case .officialMacApp: "Ollama.app"
        case .pathLookup: "PATH"
        case .customConfigured: "Custom Path"
        case .externalEndpointOnly: "External Server"
        }
    }
}

public struct RuntimeInstallation: Hashable, Sendable {
    public let executablePath: String?
    public let source: RuntimeInstallSource
    public let version: String?

    public init(executablePath: String?, source: RuntimeInstallSource, version: String? = nil) {
        self.executablePath = executablePath
        self.source = source
        self.version = version
    }
}

/// Process ownership boundary (ADR-0005).
public enum RuntimeOwnership: String, Codable, Hashable, Sendable {
    case none
    case managedBySynora
    case externalAttachOnly

    public var label: String {
        switch self {
        case .none: "Stopped"
        case .managedBySynora: "Managed by Synora"
        case .externalAttachOnly: "External (Attach-Only)"
        }
    }
}

public enum RuntimeLifecycleState: Equatable, Sendable {
    case notInstalled
    case stopped
    case starting(progress: String)
    case running(ownership: RuntimeOwnership, pid: Int32?, version: String?)
    case stopping
    case failed(message: String)

    public var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    public var ownership: RuntimeOwnership {
        if case .running(let ownership, _, _) = self {
            return ownership
        }
        return .none
    }

    public var statusText: String {
        switch self {
        case .notInstalled: "Not Installed"
        case .stopped: "Stopped"
        case .starting(let progress): progress
        case .running(let ownership, _, let version):
            if let version {
                "\(ownership.label) · v\(version)"
            } else {
                ownership.label
            }
        case .stopping: "Stopping…"
        case .failed(let message): "Error: \(message)"
        }
    }
}

public struct RuntimeHealth: Equatable, Sendable {
    public let isHealthy: Bool
    public let version: String?
    public let latencyMilliseconds: Double?
    public let checkedAt: Date
    public let detail: String

    public init(
        isHealthy: Bool,
        version: String? = nil,
        latencyMilliseconds: Double? = nil,
        checkedAt: Date = Date(),
        detail: String
    ) {
        self.isHealthy = isHealthy
        self.version = version
        self.latencyMilliseconds = latencyMilliseconds
        self.checkedAt = checkedAt
        self.detail = detail
    }
}

/// Policy defining quit behavior for Synora-owned resources (ADR-0042, superseding `keepRunningOnQuit` in ADR-0005).
/// Quitting Synora ALWAYS stops all Synora-owned inference services and subprocesses; no background daemon persists.
public enum RuntimeShutdownPolicy: String, Codable, CaseIterable, Sendable, Identifiable {
    case stopManagedOnQuit
    case askBeforeQuitting

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .stopManagedOnQuit: "Stop all Synora-managed resources immediately on quit"
        case .askBeforeQuitting: "Confirm before quitting only if active generation/downloads are running (still stops all managed resources)"
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self)) ?? Self.stopManagedOnQuit.rawValue
        switch raw {
        case "askBeforeQuitting":
            self = .askBeforeQuitting
        default:
            // Legacy "keepRunningOnQuit" preferences migrate safely to strict complete shutdown (ADR-0042).
            self = .stopManagedOnQuit
        }
    }
}

/// Managed Ollama runtime configuration (Section 18 & 24).
public struct OllamaRuntimeConfig: Codable, Hashable, Sendable {
    public var customExecutablePath: String?
    public var host: String
    public var port: Int
    public var maxLoadedModels: Int
    public var numParallel: Int
    public var defaultContextLength: Int
    public var defaultKeepAlive: String
    public var autoRestartOnCrash: Bool
    public var launchAtLogin: Bool
    public var shutdownPolicy: RuntimeShutdownPolicy

    public var endpointURLString: String {
        "http://\(host):\(port)"
    }

    public init(
        customExecutablePath: String? = nil,
        host: String = "127.0.0.1",
        port: Int = 11434,
        maxLoadedModels: Int = 1,
        numParallel: Int = 1,
        defaultContextLength: Int = 4096,
        defaultKeepAlive: String = "60s",
        autoRestartOnCrash: Bool = true,
        launchAtLogin: Bool = false,
        shutdownPolicy: RuntimeShutdownPolicy = .stopManagedOnQuit
    ) {
        self.customExecutablePath = customExecutablePath
        self.host = host
        self.port = port
        self.maxLoadedModels = maxLoadedModels
        self.numParallel = numParallel
        self.defaultContextLength = defaultContextLength
        self.defaultKeepAlive = defaultKeepAlive
        self.autoRestartOnCrash = autoRestartOnCrash
        self.launchAtLogin = launchAtLogin
        self.shutdownPolicy = shutdownPolicy
    }

    /// Documented Ollama environment variables applied ONLY to Synora-managed launches.
    /// Changes require restarting the managed runtime.
    public var environmentVariables: [String: String] {
        [
            "OLLAMA_HOST": "\(host):\(port)",
            "OLLAMA_MAX_LOADED_MODELS": String(max(1, maxLoadedModels)),
            "OLLAMA_NUM_PARALLEL": String(max(1, numParallel)),
            "OLLAMA_CONTEXT_LENGTH": String(max(512, defaultContextLength)),
            "OLLAMA_KEEP_ALIVE": defaultKeepAlive
        ]
    }
}

/// Resource policy profile (Section 24 / ADR-0015).
public enum ResourceProfilePreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case conservative16GB
    case balanced
    case custom

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .conservative16GB: "Conservative (16 GB Apple Silicon)"
        case .balanced: "Balanced"
        case .custom: "Custom"
        }
    }
}

public struct ResourcePolicyConfig: Codable, Hashable, Sendable {
    public var preset: ResourceProfilePreset
    public var maxLoadedModels: Int
    public var parallelRequestsPerModel: Int
    public var defaultContextLength: Int
    public var keepAliveSeconds: Int
    public var notifyOnHighMemoryPressure: Bool
    /// Opt-in automatic unloading of idle models under sustained high/critical memory pressure.
    public var autoUnloadIdleOnSustainedPressure: Bool
    /// Number of consecutive high-pressure samples required before unloading (hysteresis).
    public var sustainedPressureSampleCount: Int
    /// Minimum seconds between automatic unload interventions (cooldown).
    public var unloadCooldownSeconds: TimeInterval

    public init(
        preset: ResourceProfilePreset = .conservative16GB,
        maxLoadedModels: Int = 1,
        parallelRequestsPerModel: Int = 1,
        defaultContextLength: Int = 4096,
        keepAliveSeconds: Int = 60,
        notifyOnHighMemoryPressure: Bool = true,
        autoUnloadIdleOnSustainedPressure: Bool = false,
        sustainedPressureSampleCount: Int = 3,
        unloadCooldownSeconds: TimeInterval = 120
    ) {
        self.preset = preset
        self.maxLoadedModels = maxLoadedModels
        self.parallelRequestsPerModel = parallelRequestsPerModel
        self.defaultContextLength = defaultContextLength
        self.keepAliveSeconds = keepAliveSeconds
        self.notifyOnHighMemoryPressure = notifyOnHighMemoryPressure
        self.autoUnloadIdleOnSustainedPressure = autoUnloadIdleOnSustainedPressure
        self.sustainedPressureSampleCount = sustainedPressureSampleCount
        self.unloadCooldownSeconds = unloadCooldownSeconds
    }

    public static let conservative16GB = ResourcePolicyConfig(
        preset: .conservative16GB,
        maxLoadedModels: 1,
        parallelRequestsPerModel: 1,
        defaultContextLength: 4096,
        keepAliveSeconds: 60,
        notifyOnHighMemoryPressure: true,
        autoUnloadIdleOnSustainedPressure: false,
        sustainedPressureSampleCount: 3,
        unloadCooldownSeconds: 120
    )

    public static let balanced = ResourcePolicyConfig(
        preset: .balanced,
        maxLoadedModels: 2,
        parallelRequestsPerModel: 2,
        defaultContextLength: 8192,
        keepAliveSeconds: 300,
        notifyOnHighMemoryPressure: true,
        autoUnloadIdleOnSustainedPressure: false,
        sustainedPressureSampleCount: 4,
        unloadCooldownSeconds: 180
    )
}

/// Configuration for the optional, disabled-by-default loopback local inference proxy (ADR-0024).
public struct LocalProxyConfig: Codable, Hashable, Sendable {
    public var isEnabled: Bool
    public var host: String
    public var port: Int
    public var maxConcurrentRequests: Int
    public var requestTimeoutSeconds: Double
    /// Always false by default: never log prompts or generated response content.
    public var logPayloadBodies: Bool

    public var listenAddress: String {
        "http://\(host):\(port)"
    }

    public init(
        isEnabled: Bool = false,
        host: String = "127.0.0.1",
        port: Int = 11435,
        maxConcurrentRequests: Int = 4,
        requestTimeoutSeconds: Double = 180,
        logPayloadBodies: Bool = false
    ) {
        self.isEnabled = isEnabled
        self.host = host
        self.port = port
        self.maxConcurrentRequests = max(1, min(32, maxConcurrentRequests))
        self.requestTimeoutSeconds = max(5, requestTimeoutSeconds)
        self.logPayloadBodies = logPayloadBodies
    }
}
