import Foundation

/// Stable identifier for a configured provider instance.
public struct ProviderID: Hashable, Codable, Sendable, RawRepresentable, CustomStringConvertible, Identifiable {
    public let rawValue: String

    public var id: String { rawValue }
    public var description: String { rawValue }

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ value: String) {
        self.rawValue = value
    }

    public static let ollama = ProviderID("ollama-local")
    public static let llamaCpp = ProviderID("llamacpp-local")
    public static let mlx = ProviderID("mlx-local")
    public static let appleSpeech = ProviderID("apple-speech-native")
    public static let whisperCpp = ProviderID("whisper-cpp-local")
    public static let appleTTS = ProviderID("apple-tts-native")
    public static let appleVisionOCR = ProviderID("apple-vision-ocr")
    public static let openAI = ProviderID("openai")
    public static let anthropic = ProviderID("anthropic")
    public static let gemini = ProviderID("gemini")
    public static let openRouter = ProviderID("openrouter")
}

/// Supported inference provider protocols/adapters.
public enum ProviderKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case ollama
    case llamaCpp
    case mlx
    case openAI
    case anthropic
    case gemini
    case openRouter
    case openAICompatible

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .ollama: "Ollama"
        case .llamaCpp: "llama.cpp"
        case .mlx: "MLX (Apple Silicon)"
        case .openAI: "OpenAI"
        case .anthropic: "Anthropic"
        case .gemini: "Google Gemini"
        case .openRouter: "OpenRouter"
        case .openAICompatible: "OpenAI-Compatible"
        }
    }

    public var executionLocation: ExecutionLocation {
        switch self {
        case .ollama, .llamaCpp, .mlx: .local
        case .openAI, .anthropic, .gemini, .openRouter: .cloud
        case .openAICompatible: .cloud
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .ollama: "http://127.0.0.1:11434"
        case .llamaCpp: "http://127.0.0.1:8080/v1"
        case .mlx: "http://127.0.0.1:8081/v1"
        case .openAI: "https://api.openai.com/v1"
        case .anthropic: "https://api.anthropic.com/v1"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta"
        case .openRouter: "https://openrouter.ai/api/v1"
        case .openAICompatible: "https://api.example.com/v1"
        }
    }

    public var requiresAPIKeyByDefault: Bool {
        switch self {
        case .ollama, .llamaCpp, .mlx: false
        case .openAI, .anthropic, .gemini, .openRouter: true
        case .openAICompatible: false
        }
    }

    public var symbolName: String {
        switch self {
        case .ollama: "desktopcomputer"
        case .llamaCpp: "cpu"
        case .mlx: "bolt.shield"
        case .openAI: "sparkles"
        case .anthropic: "brain.head.profile"
        case .gemini: "diamond"
        case .openRouter: "point.3.connected.trianglepath.dotted"
        case .openAICompatible: "server.rack"
        }
    }
}

/// Explicitly distinguishes local, remote self-hosted, cloud, and native OS execution (ADR-0026).
public enum ExecutionLocation: String, Codable, Sendable, Hashable {
    case local
    case remoteSelfHosted
    case cloud
    case nativeOS

    public var displayName: String {
        switch self {
        case .local: "Local"
        case .remoteSelfHosted: "Self-Hosted"
        case .cloud: "Cloud"
        case .nativeOS: "macOS Native"
        }
    }

    public var symbolName: String {
        switch self {
        case .local: "lock.shield"
        case .remoteSelfHosted: "server.rack"
        case .cloud: "cloud"
        case .nativeOS: "apple.logo"
        }
    }

    /// True if data never leaves this Mac.
    public var isOnDevice: Bool {
        self == .local || self == .nativeOS
    }
}

/// Capabilities declared by an inference provider adapter.
public struct ProviderCapabilities: Codable, Hashable, Sendable {
    public let supportsStreaming: Bool
    public let supportsSystemPrompt: Bool
    public let supportsReasoning: Bool
    public let supportsToolCalling: Bool
    public let supportsStructuredOutput: Bool
    public let supportsDynamicModelDiscovery: Bool
    public let supportsTemperature: Bool
    public let supportsTopP: Bool
    public let supportsTopK: Bool
    public let supportsMaxTokens: Bool
    public let supportsSeed: Bool
    public let supportsRepeatPenalty: Bool
    public let supportsContextLengthOverride: Bool
    public let supportsKeepAlive: Bool
    public let reportsExactTokenUsage: Bool
    public let supportsLocalRuntimeManagement: Bool

    public init(
        supportsStreaming: Bool = true,
        supportsSystemPrompt: Bool = true,
        supportsReasoning: Bool = false,
        supportsToolCalling: Bool = false,
        supportsStructuredOutput: Bool = false,
        supportsDynamicModelDiscovery: Bool = false,
        supportsTemperature: Bool = true,
        supportsTopP: Bool = true,
        supportsTopK: Bool = false,
        supportsMaxTokens: Bool = true,
        supportsSeed: Bool = false,
        supportsRepeatPenalty: Bool = false,
        supportsContextLengthOverride: Bool = false,
        supportsKeepAlive: Bool = false,
        reportsExactTokenUsage: Bool = true,
        supportsLocalRuntimeManagement: Bool = false
    ) {
        self.supportsStreaming = supportsStreaming
        self.supportsSystemPrompt = supportsSystemPrompt
        self.supportsReasoning = supportsReasoning
        self.supportsToolCalling = supportsToolCalling
        self.supportsStructuredOutput = supportsStructuredOutput
        self.supportsDynamicModelDiscovery = supportsDynamicModelDiscovery
        self.supportsTemperature = supportsTemperature
        self.supportsTopP = supportsTopP
        self.supportsTopK = supportsTopK
        self.supportsMaxTokens = supportsMaxTokens
        self.supportsSeed = supportsSeed
        self.supportsRepeatPenalty = supportsRepeatPenalty
        self.supportsContextLengthOverride = supportsContextLengthOverride
        self.supportsKeepAlive = supportsKeepAlive
        self.reportsExactTokenUsage = reportsExactTokenUsage
        self.supportsLocalRuntimeManagement = supportsLocalRuntimeManagement
    }

    public static let ollama = ProviderCapabilities(
        supportsStreaming: true,
        supportsSystemPrompt: true,
        supportsReasoning: true,
        supportsToolCalling: true,
        supportsStructuredOutput: true,
        supportsDynamicModelDiscovery: true,
        supportsTemperature: true,
        supportsTopP: true,
        supportsTopK: true,
        supportsMaxTokens: true,
        supportsSeed: true,
        supportsRepeatPenalty: true,
        supportsContextLengthOverride: true,
        supportsKeepAlive: true,
        reportsExactTokenUsage: true,
        supportsLocalRuntimeManagement: true
    )

    public static let openAI = ProviderCapabilities(
        supportsStreaming: true,
        supportsSystemPrompt: true,
        supportsReasoning: true,
        supportsToolCalling: true,
        supportsStructuredOutput: true,
        supportsDynamicModelDiscovery: true,
        supportsTemperature: true,
        supportsTopP: true,
        supportsTopK: false,
        supportsMaxTokens: true,
        supportsSeed: true,
        supportsRepeatPenalty: false,
        supportsContextLengthOverride: false,
        supportsKeepAlive: false,
        reportsExactTokenUsage: true,
        supportsLocalRuntimeManagement: false
    )

    public static let anthropic = ProviderCapabilities(
        supportsStreaming: true,
        supportsSystemPrompt: true,
        supportsReasoning: true,
        supportsToolCalling: true,
        supportsStructuredOutput: false,
        supportsDynamicModelDiscovery: true,
        supportsTemperature: true,
        supportsTopP: true,
        supportsTopK: true,
        supportsMaxTokens: true,
        supportsSeed: false,
        supportsRepeatPenalty: false,
        supportsContextLengthOverride: false,
        supportsKeepAlive: false,
        reportsExactTokenUsage: true,
        supportsLocalRuntimeManagement: false
    )

    public static let gemini = ProviderCapabilities(
        supportsStreaming: true,
        supportsSystemPrompt: true,
        supportsReasoning: true,
        supportsToolCalling: true,
        supportsStructuredOutput: true,
        supportsDynamicModelDiscovery: true,
        supportsTemperature: true,
        supportsTopP: true,
        supportsTopK: true,
        supportsMaxTokens: true,
        supportsSeed: false,
        supportsRepeatPenalty: false,
        supportsContextLengthOverride: false,
        supportsKeepAlive: false,
        reportsExactTokenUsage: true,
        supportsLocalRuntimeManagement: false
    )
}

/// Non-secret provider configuration persisted in UserDefaults.
/// Credentials are ALWAYS stored separately in Keychain via `CredentialStore`.
public struct ProviderConfiguration: Codable, Hashable, Sendable, Identifiable {
    public let id: ProviderID
    public var kind: ProviderKind
    public var displayName: String
    public var baseURL: String
    public var isEnabled: Bool
    public var customModelIDs: [String]
    public var allowsInsecureLoopback: Bool

    public init(
        id: ProviderID,
        kind: ProviderKind,
        displayName: String,
        baseURL: String,
        isEnabled: Bool = true,
        customModelIDs: [String] = [],
        allowsInsecureLoopback: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.displayName = displayName
        self.baseURL = baseURL
        self.isEnabled = isEnabled
        self.customModelIDs = customModelIDs
        self.allowsInsecureLoopback = allowsInsecureLoopback
    }

    public var executionLocation: ExecutionLocation {
        if kind == .ollama || kind == .llamaCpp || kind == .mlx {
            return .local
        }
        if kind == .openAICompatible, let url = URL(string: baseURL),
           let host = url.host?.lowercased(),
           host == "127.0.0.1" || host == "localhost" || host == "::1" {
            return .local
        }
        return .cloud
    }

    public static var defaults: [ProviderConfiguration] {
        [
            ProviderConfiguration(
                id: .ollama,
                kind: .ollama,
                displayName: "Ollama (Local)",
                baseURL: ProviderKind.ollama.defaultBaseURL,
                isEnabled: true,
                allowsInsecureLoopback: true
            ),
            ProviderConfiguration(
                id: .llamaCpp,
                kind: .llamaCpp,
                displayName: "llama.cpp (Local)",
                baseURL: ProviderKind.llamaCpp.defaultBaseURL,
                isEnabled: false,
                allowsInsecureLoopback: true
            ),
            ProviderConfiguration(
                id: .mlx,
                kind: .mlx,
                displayName: "MLX (Apple Silicon)",
                baseURL: ProviderKind.mlx.defaultBaseURL,
                isEnabled: false,
                allowsInsecureLoopback: true
            ),
            ProviderConfiguration(
                id: .openAI,
                kind: .openAI,
                displayName: "OpenAI",
                baseURL: ProviderKind.openAI.defaultBaseURL,
                isEnabled: false
            ),
            ProviderConfiguration(
                id: .anthropic,
                kind: .anthropic,
                displayName: "Anthropic",
                baseURL: ProviderKind.anthropic.defaultBaseURL,
                isEnabled: false
            ),
            ProviderConfiguration(
                id: .gemini,
                kind: .gemini,
                displayName: "Google Gemini",
                baseURL: ProviderKind.gemini.defaultBaseURL,
                isEnabled: false
            ),
            ProviderConfiguration(
                id: .openRouter,
                kind: .openRouter,
                displayName: "OpenRouter",
                baseURL: ProviderKind.openRouter.defaultBaseURL,
                isEnabled: false
            )
        ]
    }
}

/// Runtime status of a provider for UI badges.
public enum ProviderConnectionStatus: Hashable, Sendable {
    case connected(detail: String)
    case disconnected(reason: String)
    case unconfigured
    case blockedByLocalOnlyMode
    case checking

    public var label: String {
        switch self {
        case .connected(let detail): detail.isEmpty ? "Connected" : detail
        case .disconnected(let reason): reason
        case .unconfigured: "Not Configured"
        case .blockedByLocalOnlyMode: "Blocked (Local-Only)"
        case .checking: "Checking…"
        }
    }

    public var isAvailable: Bool {
        if case .connected = self { return true }
        return false
    }
}
