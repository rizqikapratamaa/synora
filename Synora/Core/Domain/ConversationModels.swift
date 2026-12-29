import Foundation

public enum MessageRole: String, Codable, Hashable, Sendable {
    case system
    case user
    case assistant
}

public enum MessageCompletionStatus: String, Codable, Hashable, Sendable {
    case streaming
    case completed
    case cancelled
    case failed
}

/// Privacy classification governing local-to-cloud transfer consent (ADR-0018).
public enum PrivacyClassification: String, Codable, Hashable, Sendable {
    /// Conversation has only ever interacted with local models.
    case localOnly
    /// User explicitly authorized transferring previously local content to a cloud provider.
    case cloudAuthorized
    /// Conversation began with a cloud model.
    case cloudOrigin

    public var label: String {
        switch self {
        case .localOnly: "Local Only"
        case .cloudAuthorized: "Cloud Authorized"
        case .cloudOrigin: "Cloud"
        }
    }
}

public enum ThinkingMode: Codable, Hashable, Sendable {
    case providerDefault
    case disabled
    case enabled
    case level(String)

    public var displayLabel: String {
        switch self {
        case .providerDefault: "Default"
        case .disabled: "Off"
        case .enabled: "On"
        case .level(let level): level.capitalized
        }
    }
}

/// Configurable generation settings; only parameters supported by the active provider/model are sent.
public struct GenerationSettings: Codable, Hashable, Sendable {
    public var temperature: Double?
    public var topP: Double?
    public var topK: Int?
    public var maxTokens: Int?
    public var contextLength: Int?
    public var seed: Int?
    public var repeatPenalty: Double?
    public var keepAlive: String?
    public var systemPrompt: String
    public var thinkingMode: ThinkingMode
    public var presetName: String

    public init(
        temperature: Double? = 0.7,
        topP: Double? = 0.9,
        topK: Int? = nil,
        maxTokens: Int? = nil,
        contextLength: Int? = 4096,
        seed: Int? = nil,
        repeatPenalty: Double? = nil,
        keepAlive: String? = "60s",
        systemPrompt: String = "",
        thinkingMode: ThinkingMode = .providerDefault,
        presetName: String = GenerationPreset.generalChat.name
    ) {
        self.temperature = temperature
        self.topP = topP
        self.topK = topK
        self.maxTokens = maxTokens
        self.contextLength = contextLength
        self.seed = seed
        self.repeatPenalty = repeatPenalty
        self.keepAlive = keepAlive
        self.systemPrompt = systemPrompt
        self.thinkingMode = thinkingMode
        self.presetName = presetName
    }
}

/// Reusable documented generation presets (Section 16).
public struct GenerationPreset: Codable, Hashable, Sendable, Identifiable {
    public var id: String { name }
    public let name: String
    public let description: String
    public let settings: GenerationSettings

    public init(name: String, description: String, settings: GenerationSettings) {
        self.name = name
        self.description = description
        self.settings = settings
    }

    public static let generalChat = GenerationPreset(
        name: "General Chat",
        description: "Balanced creativity and accuracy with conservative 4096 context.",
        settings: GenerationSettings(
            temperature: 0.7,
            topP: 0.9,
            maxTokens: nil,
            contextLength: 4096,
            keepAlive: "60s",
            presetName: "General Chat"
        )
    )

    public static let coding = GenerationPreset(
        name: "Coding",
        description: "Lower temperature (0.2) for deterministic, focused code generation.",
        settings: GenerationSettings(
            temperature: 0.2,
            topP: 0.95,
            maxTokens: 2048,
            contextLength: 8192,
            keepAlive: "5m",
            presetName: "Coding"
        )
    )

    public static let creativeWriting = GenerationPreset(
        name: "Creative Writing",
        description: "Higher temperature (0.95) for expressive prose and brainstorming.",
        settings: GenerationSettings(
            temperature: 0.95,
            topP: 0.95,
            maxTokens: 2048,
            contextLength: 4096,
            keepAlive: "2m",
            presetName: "Creative Writing"
        )
    )

    public static let lowMemory = GenerationPreset(
        name: "Low Memory",
        description: "Conservative 2048 context window and 30s keep-alive for tight RAM budgets.",
        settings: GenerationSettings(
            temperature: 0.6,
            topP: 0.9,
            maxTokens: 1024,
            contextLength: 2048,
            keepAlive: "30s",
            presetName: "Low Memory"
        )
    )

    public static let fastResponse = GenerationPreset(
        name: "Fast Response",
        description: "Short max output (512 tokens) with reasoning disabled for quick answers.",
        settings: GenerationSettings(
            temperature: 0.5,
            topP: 0.9,
            maxTokens: 512,
            contextLength: 4096,
            keepAlive: "2m",
            thinkingMode: .disabled,
            presetName: "Fast Response"
        )
    )

    public static let builtIn: [GenerationPreset] = [
        .generalChat,
        .coding,
        .creativeWriting,
        .lowMemory,
        .fastResponse
    ]
}

/// Token accounting attached to a message or completed inference request.
public struct TokenUsage: Codable, Hashable, Sendable {
    public var inputTokens: Int?
    public var outputTokens: Int?
    public var cachedTokens: Int?
    public var reasoningTokens: Int?
    public var provenance: MetadataProvenance

    public var totalTokens: Int? {
        guard inputTokens != nil || outputTokens != nil else { return nil }
        return (inputTokens ?? 0) + (outputTokens ?? 0)
    }

    public init(
        inputTokens: Int? = nil,
        outputTokens: Int? = nil,
        cachedTokens: Int? = nil,
        reasoningTokens: Int? = nil,
        provenance: MetadataProvenance = .providerReported
    ) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cachedTokens = cachedTokens
        self.reasoningTokens = reasoningTokens
        self.provenance = provenance
    }
}

/// Provenance-aware inference performance metrics (ADR-0013).
public struct InferenceMetrics: Codable, Hashable, Sendable {
    /// Client-measured time from request start to first visible content/reasoning delta (seconds).
    public var timeToFirstTokenSeconds: Double?
    /// Client-measured total wall-clock duration (seconds).
    public var totalDurationSeconds: Double?
    /// Runtime-reported model load duration (seconds, e.g. Ollama `load_duration / 1e9`).
    public var modelLoadDurationSeconds: Double?
    /// Runtime-reported prompt evaluation duration (seconds).
    public var promptEvalDurationSeconds: Double?
    /// Runtime-reported token generation duration (seconds).
    public var generationDurationSeconds: Double?
    /// Generation throughput in tokens/second (only computed from verified/reported counts + duration).
    public var tokensPerSecond: Double?
    public var throughputProvenance: MetadataProvenance
    public var usage: TokenUsage?
    public var estimatedCostUSD: Decimal?
    public var configuredContextLength: Int?
    public var visionMetrics: VisionInferenceMetrics?

    public init(
        timeToFirstTokenSeconds: Double? = nil,
        totalDurationSeconds: Double? = nil,
        modelLoadDurationSeconds: Double? = nil,
        promptEvalDurationSeconds: Double? = nil,
        generationDurationSeconds: Double? = nil,
        tokensPerSecond: Double? = nil,
        throughputProvenance: MetadataProvenance = .unavailable,
        usage: TokenUsage? = nil,
        estimatedCostUSD: Decimal? = nil,
        configuredContextLength: Int? = nil,
        visionMetrics: VisionInferenceMetrics? = nil
    ) {
        self.timeToFirstTokenSeconds = timeToFirstTokenSeconds
        self.totalDurationSeconds = totalDurationSeconds
        self.modelLoadDurationSeconds = modelLoadDurationSeconds
        self.promptEvalDurationSeconds = promptEvalDurationSeconds
        self.generationDurationSeconds = generationDurationSeconds
        self.tokensPerSecond = tokensPerSecond
        self.throughputProvenance = throughputProvenance
        self.usage = usage
        self.estimatedCostUSD = estimatedCostUSD
        self.configuredContextLength = configuredContextLength
        self.visionMetrics = visionMetrics
    }
}

/// Validated multimodal attachment on a message (Phase 5).
public struct MessageAttachment: Codable, Hashable, Sendable, Identifiable {
    public static let maxImageByteCount = 10 * 1024 * 1024 // 10 MB
    public static let supportedImageMIMETypes: Set<String> = [
        "image/png", "image/jpeg", "image/webp", "image/gif"
    ]

    public let id: UUID
    public let fileName: String
    public let mimeType: String
    public let byteCount: Int
    public let base64Data: String
    public let originalDimensions: ImageDimensions?
    public let processedDimensions: ImageDimensions?
    public let wasResized: Bool
    public let metadataStripped: Bool

    public init(
        id: UUID = UUID(),
        fileName: String,
        mimeType: String,
        byteCount: Int,
        base64Data: String,
        originalDimensions: ImageDimensions? = nil,
        processedDimensions: ImageDimensions? = nil,
        wasResized: Bool = false,
        metadataStripped: Bool = false
    ) {
        self.id = id
        self.fileName = fileName
        self.mimeType = mimeType
        self.byteCount = byteCount
        self.base64Data = base64Data
        self.originalDimensions = originalDimensions
        self.processedDimensions = processedDimensions
        self.wasResized = wasResized
        self.metadataStripped = metadataStripped
    }

    public static func fromImageURL(_ url: URL) throws -> MessageAttachment {
        let ext = url.pathExtension.lowercased()
        let mime: String
        switch ext {
        case "png": mime = "image/png"
        case "jpg", "jpeg": mime = "image/jpeg"
        case "webp": mime = "image/webp"
        case "gif": mime = "image/gif"
        default:
            throw InferenceError.unsupportedCapability("Unsupported image format '.\(ext)'. Use PNG, JPEG, WebP, or GIF.")
        }
        let data = try Data(contentsOf: url)
        guard !data.isEmpty, data.count <= maxImageByteCount else {
            throw InferenceError.unsupportedCapability("Image exceeds the 10 MB per-attachment limit.")
        }
        return MessageAttachment(
            fileName: url.lastPathComponent,
            mimeType: mime,
            byteCount: data.count,
            base64Data: data.base64EncodedString()
        )
    }
}

/// Single persisted or streaming message within a conversation.
public struct ChatMessage: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public let conversationID: UUID
    public var role: MessageRole
    public var content: String
    public var reasoningContent: String?
    public var attachments: [MessageAttachment]
    public var contentParts: [MessageContentPart]
    public var createdAt: Date
    public var providerID: ProviderID?
    public var modelID: ModelID?
    public var modelDigest: String?
    public var completionStatus: MessageCompletionStatus
    public var errorMessage: String?
    public var metrics: InferenceMetrics?

    public init(
        id: UUID = UUID(),
        conversationID: UUID,
        role: MessageRole,
        content: String,
        reasoningContent: String? = nil,
        attachments: [MessageAttachment] = [],
        contentParts: [MessageContentPart] = [],
        createdAt: Date = Date(),
        providerID: ProviderID? = nil,
        modelID: ModelID? = nil,
        modelDigest: String? = nil,
        completionStatus: MessageCompletionStatus = .completed,
        errorMessage: String? = nil,
        metrics: InferenceMetrics? = nil
    ) {
        self.id = id
        self.conversationID = conversationID
        self.role = role
        self.content = content
        self.reasoningContent = reasoningContent
        self.attachments = attachments
        self.contentParts = contentParts
        self.createdAt = createdAt
        self.providerID = providerID
        self.modelID = modelID
        self.modelDigest = modelDigest
        self.completionStatus = completionStatus
        self.errorMessage = errorMessage
        self.metrics = metrics
    }
}

/// Conversation aggregate stored locally in SQLite (or in-memory when `isTemporary == true`).
public struct Conversation: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public var title: String
    public var createdAt: Date
    public var updatedAt: Date
    public var selectedProviderID: ProviderID
    public var selectedModelID: ModelID?
    public var selectedModelDigest: String?
    public var generationSettings: GenerationSettings
    public var privacyClassification: PrivacyClassification
    public var parentConversationID: UUID?
    public var branchedFromMessageID: UUID?
    public var isTemporary: Bool
    public var messages: [ChatMessage]

    public init(
        id: UUID = UUID(),
        title: String = "New Chat",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        selectedProviderID: ProviderID = .ollama,
        selectedModelID: ModelID? = nil,
        selectedModelDigest: String? = nil,
        generationSettings: GenerationSettings = GenerationSettings(),
        privacyClassification: PrivacyClassification = .localOnly,
        parentConversationID: UUID? = nil,
        branchedFromMessageID: UUID? = nil,
        isTemporary: Bool = false,
        messages: [ChatMessage] = []
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.selectedProviderID = selectedProviderID
        self.selectedModelID = selectedModelID
        self.selectedModelDigest = selectedModelDigest
        self.generationSettings = generationSettings
        self.privacyClassification = privacyClassification
        self.parentConversationID = parentConversationID
        self.branchedFromMessageID = branchedFromMessageID
        self.isTemporary = isTemporary
        self.messages = messages
    }
}

/// Persisted usage record for cloud (and optional local) accounting (ADR-0017).
public struct UsageRecord: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public let requestID: UUID
    public let conversationID: UUID?
    public let providerID: ProviderID
    public let providerName: String
    public let modelID: ModelID
    public let executionLocation: ExecutionLocation
    public let inputTokens: Int
    public let outputTokens: Int
    public let cachedTokens: Int
    public let reasoningTokens: Int
    public let durationSeconds: Double
    public let estimatedCostUSD: Decimal?
    public let timestamp: Date
    public let status: MessageCompletionStatus

    public init(
        id: UUID = UUID(),
        requestID: UUID,
        conversationID: UUID?,
        providerID: ProviderID,
        providerName: String,
        modelID: ModelID,
        executionLocation: ExecutionLocation,
        inputTokens: Int,
        outputTokens: Int,
        cachedTokens: Int = 0,
        reasoningTokens: Int = 0,
        durationSeconds: Double,
        estimatedCostUSD: Decimal? = nil,
        timestamp: Date = Date(),
        status: MessageCompletionStatus
    ) {
        self.id = id
        self.requestID = requestID
        self.conversationID = conversationID
        self.providerID = providerID
        self.providerName = providerName
        self.modelID = modelID
        self.executionLocation = executionLocation
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cachedTokens = cachedTokens
        self.reasoningTokens = reasoningTokens
        self.durationSeconds = durationSeconds
        self.estimatedCostUSD = estimatedCostUSD
        self.timestamp = timestamp
        self.status = status
    }
}
