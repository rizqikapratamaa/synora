import Foundation

/// Globally unique provider-qualified model identity (ADR-0008).
public struct ModelID: Hashable, Codable, Sendable, CustomStringConvertible, Identifiable {
    public let providerID: ProviderID
    public let modelName: String

    public var id: String { canonicalKey }
    public var canonicalKey: String { "\(providerID.rawValue)::\(modelName)" }
    public var description: String { canonicalKey }

    public init(providerID: ProviderID, modelName: String) {
        self.providerID = providerID
        self.modelName = modelName
    }

    public init?(canonicalKey: String) {
        let parts = canonicalKey.components(separatedBy: "::")
        guard parts.count >= 2, !parts[0].isEmpty else { return nil }
        let name = parts.dropFirst().joined(separator: "::")
        guard !name.isEmpty else { return nil }
        self.providerID = ProviderID(parts[0])
        self.modelName = name
    }
}

/// Source provenance of metadata or telemetry fields.
public enum MetadataProvenance: String, Codable, Hashable, Sendable {
    case measured
    case verified
    case providerReported
    case runtimeReported
    case estimated
    case userConfigured
    case unavailable

    public var label: String {
        switch self {
        case .measured: "Measured"
        case .verified: "Verified"
        case .providerReported: "Provider"
        case .runtimeReported: "Runtime"
        case .estimated: "Estimated"
        case .userConfigured: "Configured"
        case .unavailable: "Unavailable"
        }
    }
}

public enum Modality: String, Codable, Hashable, Sendable, CaseIterable {
    case text
    case vision
    case audio
    case audioInput
    case audioOutput
    case document
    case code
}

public enum ModelCategory: String, Codable, Hashable, Sendable, CaseIterable, Identifiable {
    case language = "Language"
    case visionLanguage = "Vision-Language"
    case speechRecognition = "Speech Recognition"
    case speechSynthesis = "Speech Synthesis"
    case audio = "Audio"
    case embedding = "Embeddings"

    public var id: String { rawValue }
}

public enum ModelInstallStatus: String, Codable, Hashable, Sendable {
    case installed
    case loaded
    case cloudAvailable
    case downloading
    case unavailable

    public var label: String {
        switch self {
        case .installed: "Installed"
        case .loaded: "Loaded"
        case .cloudAvailable: "Cloud"
        case .downloading: "Downloading"
        case .unavailable: "Unavailable"
        }
    }
}

/// Model-specific declared capabilities.
public struct ModelCapabilities: Codable, Hashable, Sendable {
    public var inputModalities: Set<Modality>
    public var outputModalities: Set<Modality>
    public var supportsStreaming: Bool
    public var supportsReasoning: Bool
    public var reasoningLevels: [String]
    public var supportsToolCalling: Bool
    public var supportsStructuredOutput: Bool

    public init(
        inputModalities: Set<Modality> = [.text],
        outputModalities: Set<Modality> = [.text],
        supportsStreaming: Bool = true,
        supportsReasoning: Bool = false,
        reasoningLevels: [String] = [],
        supportsToolCalling: Bool = false,
        supportsStructuredOutput: Bool = false
    ) {
        self.inputModalities = inputModalities
        self.outputModalities = outputModalities
        self.supportsStreaming = supportsStreaming
        self.supportsReasoning = supportsReasoning
        self.reasoningLevels = reasoningLevels
        self.supportsToolCalling = supportsToolCalling
        self.supportsStructuredOutput = supportsStructuredOutput
    }
}

/// Versioned, dated cloud pricing entry using Decimal arithmetic (ADR-0017).
public struct ModelPricing: Codable, Hashable, Sendable {
    /// USD per 1,000,000 input tokens.
    public let inputPerMillionUSD: Decimal
    /// USD per 1,000,000 output tokens.
    public let outputPerMillionUSD: Decimal
    /// Optional USD per 1,000,000 cached input tokens.
    public let cachedInputPerMillionUSD: Decimal?
    public let effectiveDate: String
    public let source: String
    public let provenance: MetadataProvenance

    public init(
        inputPerMillionUSD: Decimal,
        outputPerMillionUSD: Decimal,
        cachedInputPerMillionUSD: Decimal? = nil,
        effectiveDate: String,
        source: String,
        provenance: MetadataProvenance = .userConfigured
    ) {
        self.inputPerMillionUSD = inputPerMillionUSD
        self.outputPerMillionUSD = outputPerMillionUSD
        self.cachedInputPerMillionUSD = cachedInputPerMillionUSD
        self.effectiveDate = effectiveDate
        self.source = source
        self.provenance = provenance
    }

    public func estimateCost(inputTokens: Int, outputTokens: Int, cachedTokens: Int = 0) -> Decimal {
        let million = Decimal(1_000_000)
        let billableInput = max(0, inputTokens - cachedTokens)
        let inputCost = (Decimal(billableInput) / million) * inputPerMillionUSD
        let outputCost = (Decimal(outputTokens) / million) * outputPerMillionUSD
        let cachedRate = cachedInputPerMillionUSD ?? inputPerMillionUSD
        let cachedCost = (Decimal(max(0, cachedTokens)) / million) * cachedRate
        return inputCost + outputCost + cachedCost
    }
}

/// Unified descriptor for any local or cloud model in Synora's catalog.
public struct ModelDescriptor: Codable, Hashable, Sendable, Identifiable {
    public let id: ModelID
    public var displayName: String
    public var providerName: String
    public var providerKind: ProviderKind
    public var executionLocation: ExecutionLocation
    public var family: String?
    public var parameterSize: String?
    public var quantization: String?
    public var digest: String?
    public var installStatus: ModelInstallStatus
    public var isAvailable: Bool
    public var contextCapacity: Int?
    public var contextCapacityProvenance: MetadataProvenance
    public var capabilities: ModelCapabilities
    /// Logical model size in bytes (distinguished from deduplicated physical disk blobs).
    public var logicalSizeBytes: Int64?
    public var estimatedMemoryBytes: Int64?
    public var estimatedMemoryProvenance: MetadataProvenance
    public var modifiedAt: Date?
    public var lastRefreshedAt: Date?
    public var pricing: ModelPricing?
    public var isCustomLocalModel: Bool
    public var category: ModelCategory
    public var supportedLanguages: [String]
    public var license: String?
    public var isOSManagedService: Bool

    public init(
        id: ModelID,
        displayName: String? = nil,
        providerName: String,
        providerKind: ProviderKind,
        executionLocation: ExecutionLocation,
        family: String? = nil,
        parameterSize: String? = nil,
        quantization: String? = nil,
        digest: String? = nil,
        installStatus: ModelInstallStatus,
        isAvailable: Bool = true,
        contextCapacity: Int? = nil,
        contextCapacityProvenance: MetadataProvenance = .unavailable,
        capabilities: ModelCapabilities = ModelCapabilities(),
        logicalSizeBytes: Int64? = nil,
        estimatedMemoryBytes: Int64? = nil,
        estimatedMemoryProvenance: MetadataProvenance = .unavailable,
        modifiedAt: Date? = nil,
        lastRefreshedAt: Date? = nil,
        pricing: ModelPricing? = nil,
        isCustomLocalModel: Bool = false,
        category: ModelCategory? = nil,
        supportedLanguages: [String] = [],
        license: String? = nil,
        isOSManagedService: Bool = false
    ) {
        self.id = id
        self.displayName = displayName ?? id.modelName
        self.providerName = providerName
        self.providerKind = providerKind
        self.executionLocation = executionLocation
        self.family = family
        self.parameterSize = parameterSize
        self.quantization = quantization
        self.digest = digest
        self.installStatus = installStatus
        self.isAvailable = isAvailable
        self.contextCapacity = contextCapacity
        self.contextCapacityProvenance = contextCapacityProvenance
        self.capabilities = capabilities
        self.logicalSizeBytes = logicalSizeBytes
        self.estimatedMemoryBytes = estimatedMemoryBytes
        self.estimatedMemoryProvenance = estimatedMemoryProvenance
        self.modifiedAt = modifiedAt
        self.lastRefreshedAt = lastRefreshedAt
        self.pricing = pricing
        self.isCustomLocalModel = isCustomLocalModel
        self.category = category ?? (capabilities.inputModalities.contains(.vision) ? .visionLanguage : .language)
        self.supportedLanguages = supportedLanguages
        self.license = license
        self.isOSManagedService = isOSManagedService
    }
}

/// Information about a model currently loaded in memory by a local runtime (e.g. Ollama `/api/ps`).
public struct LoadedModelInfo: Codable, Hashable, Sendable, Identifiable {
    public var id: String { name }
    public let name: String
    public let model: String
    public let digest: String?
    /// Total memory reported by runtime (bytes).
    public let sizeBytes: Int64
    /// Accelerator/VRAM portion reported by runtime (on Apple Silicon, part of unified memory pool).
    public let sizeVRAMBytes: Int64
    public let contextLength: Int?
    public let expiresAt: Date?
    public let family: String?
    public let parameterSize: String?
    public let quantization: String?

    public init(
        name: String,
        model: String,
        digest: String? = nil,
        sizeBytes: Int64,
        sizeVRAMBytes: Int64,
        contextLength: Int? = nil,
        expiresAt: Date? = nil,
        family: String? = nil,
        parameterSize: String? = nil,
        quantization: String? = nil
    ) {
        self.name = name
        self.model = model
        self.digest = digest
        self.sizeBytes = sizeBytes
        self.sizeVRAMBytes = sizeVRAMBytes
        self.contextLength = contextLength
        self.expiresAt = expiresAt
        self.family = family
        self.parameterSize = parameterSize
        self.quantization = quantization
    }
}

/// Result of refreshing/re-pulling a local model comparing pre/post digests (ADR-0007).
public enum ModelRefreshOutcome: Equatable, Sendable {
    case updated(previousDigest: String?, newDigest: String?)
    case upToDate(digest: String?)
    case skipped(reason: String)
    case failed(message: String)

    public var summary: String {
        switch self {
        case .updated: "Updated (digest changed)"
        case .upToDate: "Up to date (digest unchanged)"
        case .skipped(let reason): "Skipped: \(reason)"
        case .failed(let message): "Failed: \(message)"
        }
    }
}

public struct ModelDownloadProgress: Hashable, Sendable {
    public let modelName: String
    public let status: String
    public let digest: String?
    public let totalBytes: Int64?
    public let completedBytes: Int64?

    public var fractionCompleted: Double? {
        guard let total = totalBytes, total > 0, let completed = completedBytes else { return nil }
        return min(1.0, max(0.0, Double(completed) / Double(total)))
    }

    public init(
        modelName: String,
        status: String,
        digest: String? = nil,
        totalBytes: Int64? = nil,
        completedBytes: Int64? = nil
    ) {
        self.modelName = modelName
        self.status = status
        self.digest = digest
        self.totalBytes = totalBytes
        self.completedBytes = completedBytes
    }
}
