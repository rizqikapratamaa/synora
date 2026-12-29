import Foundation

// MARK: - Capability-Based Multimodal Provider Interfaces (ADR-0026)

/// Base capability-agnostic provider identity.
public protocol ModelProvider: Sendable {
    var providerID: ProviderID { get }
    var displayName: String { get }
    var executionLocation: ExecutionLocation { get }
}

/// Language and vision-language conversational inference provider.
public protocol LanguageModelProvider: InferenceProvider, ModelProvider {}

extension OllamaProvider: LanguageModelProvider {}
extension OpenAICompatibleProvider: LanguageModelProvider {}
extension AnthropicProvider: LanguageModelProvider {}
extension GeminiProvider: LanguageModelProvider {}

/// Speech-to-text provider interface (implemented by Apple Speech, whisper.cpp, OpenAI Audio, and future WhisperKit).
public protocol SpeechRecognitionProvider: ModelProvider {
    var supportedMode: TranscriptionMode { get }
    var supportsLanguageSelection: Bool { get }
    var supportsTranslation: Bool { get }

    func isAvailable() async -> Bool
    func transcribe(
        audioURL: URL,
        options: SpeechRecognitionOptions,
        onProgress: @escaping @Sendable (Double, String?) -> Void
    ) async throws -> TranscriptionResult
    func cancelTranscription() async
}

/// Text-to-speech provider interface (implemented by native AVSpeechSynthesizer, OpenAI TTS, and future Kokoro/Piper).
public protocol SpeechSynthesisProvider: ModelProvider {
    func availableVoices() async -> [SpeechSynthesisVoiceInfo]
    func speak(
        text: String,
        messageID: UUID?,
        options: SpeechSynthesisOptions
    ) async throws -> SpeechSynthesisMetrics
    func pause() async
    func resume() async
    func stop() async
}

/// Optional voice activity detection capability.
public enum VADDecision: Equatable, Sendable {
    case silence
    case speechStarted
    case speechContinuing
    case speechEnded
    case suppressedDuringPlayback
}

public protocol VoiceActivityDetectionProvider: Sendable {
    func evaluate(rmsLevel: Float, timestamp: Date, isAssistantSpeaking: Bool) async -> VADDecision
    func reset() async
}

/// Native or local Optical Character Recognition capability (ADR-0035).
public struct OCRRecognitionResult: Hashable, Sendable {
    public let fullText: String
    public let lines: [String]
    public let recognizedLanguages: [String]
    public let durationSeconds: Double

    public init(fullText: String, lines: [String], recognizedLanguages: [String], durationSeconds: Double) {
        self.fullText = fullText
        self.lines = lines
        self.recognizedLanguages = recognizedLanguages
        self.durationSeconds = durationSeconds
    }
}

public protocol OpticalCharacterRecognitionProvider: ModelProvider {
    func supportedLanguages() -> [String]
    func recognizeText(in imageData: Data, languages: [String]) async throws -> OCRRecognitionResult
}

/// Local or cloud vector embedding capability.
public protocol EmbeddingProvider: ModelProvider {
    func embed(model: String, inputs: [String]) async throws -> [[Double]]
}

extension OllamaProvider: EmbeddingProvider {}

/// Extensibility protocol for future Phase F full-duplex realtime speech-to-speech engines.
public protocol RealtimeAudioProvider: ModelProvider {
    var supportsFullDuplex: Bool { get }
}

/// Artifact manager for independently downloaded non-Ollama model files (e.g., Whisper GGML models, ADR-0030).
public struct ModelArtifactDescriptor: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let displayName: String
    public let family: String
    public let category: ModelCategory
    public let fileName: String
    public let downloadURLString: String
    public let approxSizeBytes: Int64
    public let estimatedMemoryBytes: Int64
    public let supportedLanguages: [String]
    public let isMultilingual: Bool
    public let expectedSHA256: String?
    public let license: String
    public let summary: String

    public init(
        id: String,
        displayName: String,
        family: String,
        category: ModelCategory,
        fileName: String,
        downloadURLString: String,
        approxSizeBytes: Int64,
        estimatedMemoryBytes: Int64,
        supportedLanguages: [String],
        isMultilingual: Bool,
        expectedSHA256: String? = nil,
        license: String = "MIT",
        summary: String
    ) {
        self.id = id
        self.displayName = displayName
        self.family = family
        self.category = category
        self.fileName = fileName
        self.downloadURLString = downloadURLString
        self.approxSizeBytes = approxSizeBytes
        self.estimatedMemoryBytes = estimatedMemoryBytes
        self.supportedLanguages = supportedLanguages
        self.isMultilingual = isMultilingual
        self.expectedSHA256 = expectedSHA256
        self.license = license
        self.summary = summary
    }
}

public struct InstalledArtifactInfo: Hashable, Sendable, Identifiable {
    public let id: String
    public let descriptor: ModelArtifactDescriptor
    public let fileURL: URL
    public let actualSizeBytes: Int64
    public let installedAt: Date
    public let verifiedSHA256: String?
    public let isLoaded: Bool

    public init(
        descriptor: ModelArtifactDescriptor,
        fileURL: URL,
        actualSizeBytes: Int64,
        installedAt: Date,
        verifiedSHA256: String? = nil,
        isLoaded: Bool = false
    ) {
        self.id = descriptor.id
        self.descriptor = descriptor
        self.fileURL = fileURL
        self.actualSizeBytes = actualSizeBytes
        self.installedAt = installedAt
        self.verifiedSHA256 = verifiedSHA256
        self.isLoaded = isLoaded
    }
}

public protocol ModelArtifactManager: Sendable {
    var storageDirectory: URL { get }
    func catalog() -> [ModelArtifactDescriptor]
    func listInstalled() async -> [InstalledArtifactInfo]
    func download(
        artifactID: String,
        onProgress: @escaping @Sendable (ModelDownloadProgress) -> Void
    ) async throws -> InstalledArtifactInfo
    func cancelDownload(artifactID: String) async
    func delete(artifactID: String) async throws
}

/// Centralized multimodal resource scheduler abstraction (ADR-0036).
public enum ScheduledWorkloadKind: String, Codable, Hashable, Sendable {
    case languageInference
    case visionInference
    case speechRecognition
    case speechSynthesis
    case ocr
    case artifactDownload
}

public struct ResourceSlotTicket: Hashable, Sendable, Identifiable {
    public let id: UUID
    public let kind: ScheduledWorkloadKind
    public let modelLabel: String
    public let acquiredAt: Date

    public init(id: UUID = UUID(), kind: ScheduledWorkloadKind, modelLabel: String, acquiredAt: Date = Date()) {
        self.id = id
        self.kind = kind
        self.modelLabel = modelLabel
        self.acquiredAt = acquiredAt
    }
}

public protocol ResourceScheduler: Sendable {
    func acquireSlot(kind: ScheduledWorkloadKind, modelLabel: String) async throws -> ResourceSlotTicket
    func releaseSlot(_ ticket: ResourceSlotTicket) async
    func activeTickets() async -> [ResourceSlotTicket]
}
