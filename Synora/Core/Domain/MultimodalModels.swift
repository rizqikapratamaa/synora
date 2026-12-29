import Foundation

// MARK: - Typed Multimodal Content Parts (ADR-0027)

public enum AttachmentRepresentationKind: String, Codable, Hashable, Sendable {
    case original
    case processed
    case providerTransmitted
    case derivedTranscription
    case derivedOCR
}

public struct ImageDimensions: Codable, Hashable, Sendable {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    public var label: String { "\(width)×\(height)" }
}

public struct StoredAttachmentReference: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public let fileName: String
    public let mimeType: String
    public let byteCount: Int
    public let representation: AttachmentRepresentationKind
    public let originalDimensions: ImageDimensions?
    public let processedDimensions: ImageDimensions?
    public let metadataStripped: Bool
    public let wasResized: Bool

    public init(
        id: UUID = UUID(),
        fileName: String,
        mimeType: String,
        byteCount: Int,
        representation: AttachmentRepresentationKind = .processed,
        originalDimensions: ImageDimensions? = nil,
        processedDimensions: ImageDimensions? = nil,
        metadataStripped: Bool = false,
        wasResized: Bool = false
    ) {
        self.id = id
        self.fileName = fileName
        self.mimeType = mimeType
        self.byteCount = byteCount
        self.representation = representation
        self.originalDimensions = originalDimensions
        self.processedDimensions = processedDimensions
        self.metadataStripped = metadataStripped
        self.wasResized = wasResized
    }
}

public struct TranscriptionContentPart: Codable, Hashable, Sendable {
    public let text: String
    public let language: String?
    public let audioDurationSeconds: Double?
    public let realTimeFactor: Double?
    public let providerName: String

    public init(
        text: String,
        language: String? = nil,
        audioDurationSeconds: Double? = nil,
        realTimeFactor: Double? = nil,
        providerName: String
    ) {
        self.text = text
        self.language = language
        self.audioDurationSeconds = audioDurationSeconds
        self.realTimeFactor = realTimeFactor
        self.providerName = providerName
    }
}

public struct OCRContentPart: Codable, Hashable, Sendable {
    public let extractedText: String
    public let sourceAttachmentID: UUID?
    public let sourceFileName: String
    public let recognizedLanguages: [String]
    public let lineCount: Int

    public init(
        extractedText: String,
        sourceAttachmentID: UUID? = nil,
        sourceFileName: String,
        recognizedLanguages: [String] = [],
        lineCount: Int
    ) {
        self.extractedText = extractedText
        self.sourceAttachmentID = sourceAttachmentID
        self.sourceFileName = sourceFileName
        self.recognizedLanguages = recognizedLanguages
        self.lineCount = lineCount
    }
}

public struct DocumentContentPart: Codable, Hashable, Sendable {
    public let fileName: String
    public let totalPages: Int
    public let selectedPages: [Int]
    public let extractionMode: String
    public let extractedText: String

    public init(
        fileName: String,
        totalPages: Int,
        selectedPages: [Int],
        extractionMode: String,
        extractedText: String
    ) {
        self.fileName = fileName
        self.totalPages = totalPages
        self.selectedPages = selectedPages
        self.extractionMode = extractionMode
        self.extractedText = extractedText
    }
}

/// Typed multimodal content part stored alongside text content (ADR-0027).
public enum MessageContentPart: Codable, Hashable, Sendable {
    case text(String)
    case image(StoredAttachmentReference)
    case audio(StoredAttachmentReference)
    case document(DocumentContentPart)
    case transcription(TranscriptionContentPart)
    case ocrResult(OCRContentPart)
    case toolResult(toolName: String, summary: String)
}

// MARK: - Audio Capture & VAD Models (ADR-0028)

public enum MicrophonePermissionStatus: String, Codable, Hashable, Sendable {
    case notDetermined
    case authorized
    case denied
    case restricted

    public var label: String {
        switch self {
        case .notDetermined: "Permission Not Requested"
        case .authorized: "Authorized"
        case .denied: "Denied"
        case .restricted: "Restricted"
        }
    }
}

public struct AudioInputDevice: Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let isDefault: Bool

    public init(id: String, name: String, isDefault: Bool = false) {
        self.id = id
        self.name = name
        self.isDefault = isDefault
    }
}

public enum AudioCaptureState: Equatable, Sendable {
    case idle
    case requestingPermission
    case recording(durationSeconds: Double, level: Float)
    case paused(durationSeconds: Double)
    case failed(message: String)

    public var isRecording: Bool {
        if case .recording = self { return true }
        return false
    }

    public var label: String {
        switch self {
        case .idle: "Idle"
        case .requestingPermission: "Requesting Permission"
        case .recording: "Recording"
        case .paused: "Paused"
        case .failed(let msg): "Failed: \(msg)"
        }
    }
}

public struct RecordedAudioClip: Hashable, Sendable {
    public let fileURL: URL
    public let durationSeconds: Double
    public let sampleRate: Double
    public let channelCount: Int
    public let byteCount: Int

    public init(
        fileURL: URL,
        durationSeconds: Double,
        sampleRate: Double = 16_000,
        channelCount: Int = 1,
        byteCount: Int
    ) {
        self.fileURL = fileURL
        self.durationSeconds = durationSeconds
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.byteCount = byteCount
    }
}

// MARK: - Speech Recognition Models (ADR-0029 & ADR-0030)

public enum TranscriptionMode: String, Codable, Hashable, Sendable {
    case batch = "Batch"
    case incremental = "Incremental"
}

public struct SpeechLanguageOption: Hashable, Sendable, Identifiable {
    public var id: String { code }
    public let code: String
    public let displayName: String

    public init(code: String, displayName: String) {
        self.code = code
        self.displayName = displayName
    }

    public static let common: [SpeechLanguageOption] = [
        SpeechLanguageOption(code: "auto", displayName: "Auto-Detect (Multilingual)"),
        SpeechLanguageOption(code: "id", displayName: "Indonesian (Bahasa Indonesia)"),
        SpeechLanguageOption(code: "en", displayName: "English"),
        SpeechLanguageOption(code: "ja", displayName: "Japanese"),
        SpeechLanguageOption(code: "zh", displayName: "Chinese"),
        SpeechLanguageOption(code: "es", displayName: "Spanish"),
        SpeechLanguageOption(code: "fr", displayName: "French"),
        SpeechLanguageOption(code: "de", displayName: "German"),
        SpeechLanguageOption(code: "ko", displayName: "Korean")
    ]
}

public struct SpeechRecognitionOptions: Hashable, Sendable {
    public var modelID: String
    /// ISO language code (`"auto"`, `"id"`, `"en"`, etc.). Defaults to multilingual `"auto"`.
    public var languageCode: String
    public var translateToEnglish: Bool
    public var includeWordTimestamps: Bool

    public init(
        modelID: String = "apple-on-device",
        languageCode: String = "auto",
        translateToEnglish: Bool = false,
        includeWordTimestamps: Bool = false
    ) {
        self.modelID = modelID
        self.languageCode = languageCode
        self.translateToEnglish = translateToEnglish
        self.includeWordTimestamps = includeWordTimestamps
    }
}

public struct TranscriptionWord: Codable, Hashable, Sendable {
    public let word: String
    public let startSeconds: Double
    public let endSeconds: Double

    public init(word: String, startSeconds: Double, endSeconds: Double) {
        self.word = word
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
    }
}

public struct TranscriptionSegment: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public let startSeconds: Double
    public let endSeconds: Double
    public var text: String
    public let words: [TranscriptionWord]

    public init(
        id: UUID = UUID(),
        startSeconds: Double,
        endSeconds: Double,
        text: String,
        words: [TranscriptionWord] = []
    ) {
        self.id = id
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
        self.text = text
        self.words = words
    }
}

public struct SpeechRecognitionMetrics: Codable, Hashable, Sendable {
    public let audioDurationSeconds: Double
    public let modelLoadDurationSeconds: Double?
    public let transcriptionDurationSeconds: Double
    /// Strictly computed as `transcriptionDurationSeconds / audioDurationSeconds` (ADR-0038).
    public let realTimeFactor: Double?
    public let detectedLanguage: String?
    public let segmentCount: Int
    public let mode: TranscriptionMode
    public let provenance: MetadataProvenance

    public init(
        audioDurationSeconds: Double,
        modelLoadDurationSeconds: Double? = nil,
        transcriptionDurationSeconds: Double,
        detectedLanguage: String? = nil,
        segmentCount: Int,
        mode: TranscriptionMode = .batch,
        provenance: MetadataProvenance = .measured
    ) {
        self.audioDurationSeconds = audioDurationSeconds
        self.modelLoadDurationSeconds = modelLoadDurationSeconds
        self.transcriptionDurationSeconds = transcriptionDurationSeconds
        self.realTimeFactor = audioDurationSeconds > 0 ? (transcriptionDurationSeconds / audioDurationSeconds) : nil
        self.detectedLanguage = detectedLanguage
        self.segmentCount = segmentCount
        self.mode = mode
        self.provenance = provenance
    }
}

public struct TranscriptionResult: Codable, Hashable, Sendable {
    public let text: String
    public let segments: [TranscriptionSegment]
    public let detectedLanguage: String?
    public let hasReliableTimestamps: Bool
    public let providerID: ProviderID
    public let providerName: String
    public let modelName: String
    public let metrics: SpeechRecognitionMetrics

    public init(
        text: String,
        segments: [TranscriptionSegment],
        detectedLanguage: String?,
        hasReliableTimestamps: Bool,
        providerID: ProviderID,
        providerName: String,
        modelName: String,
        metrics: SpeechRecognitionMetrics
    ) {
        self.text = text
        self.segments = segments
        self.detectedLanguage = detectedLanguage
        self.hasReliableTimestamps = hasReliableTimestamps
        self.providerID = providerID
        self.providerName = providerName
        self.modelName = modelName
        self.metrics = metrics
    }
}

// MARK: - Speech Synthesis Models (ADR-0031)

public struct SpeechSynthesisVoiceInfo: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let languageCode: String
    public let providerID: ProviderID
    public let executionLocation: ExecutionLocation
    /// Explicitly true only when verified locally available offline.
    public let isVerifiedOffline: Bool
    public let qualityLabel: String

    public init(
        id: String,
        name: String,
        languageCode: String,
        providerID: ProviderID,
        executionLocation: ExecutionLocation,
        isVerifiedOffline: Bool,
        qualityLabel: String = "Default"
    ) {
        self.id = id
        self.name = name
        self.languageCode = languageCode
        self.providerID = providerID
        self.executionLocation = executionLocation
        self.isVerifiedOffline = isVerifiedOffline
        self.qualityLabel = qualityLabel
    }
}

public struct SpeechSynthesisOptions: Codable, Hashable, Sendable {
    public var voiceID: String?
    public var languageCode: String
    /// Normalized speech rate (0.5 = slow, 1.0 = normal, 2.0 = fast).
    public var rateMultiplier: Double
    /// Pitch multiplier (0.5...2.0, default 1.0).
    public var pitchMultiplier: Double
    /// Volume (0.0...1.0).
    public var volume: Double

    public init(
        voiceID: String? = nil,
        languageCode: String = "en-US",
        rateMultiplier: Double = 1.0,
        pitchMultiplier: Double = 1.0,
        volume: Double = 1.0
    ) {
        self.voiceID = voiceID
        self.languageCode = languageCode
        self.rateMultiplier = max(0.5, min(2.0, rateMultiplier))
        self.pitchMultiplier = max(0.5, min(2.0, pitchMultiplier))
        self.volume = max(0.0, min(1.0, volume))
    }
}

public enum SpeechPlaybackState: Equatable, Sendable {
    case idle
    case speaking(messageID: UUID?, progress: Double)
    case paused(messageID: UUID?, progress: Double)
    case failed(message: String)

    public var isActive: Bool {
        switch self {
        case .speaking, .paused: true
        default: false
        }
    }

    public var label: String {
        switch self {
        case .idle: "Idle"
        case .speaking: "Speaking"
        case .paused: "Paused"
        case .failed(let msg): "Failed: \(msg)"
        }
    }
}

public struct SpeechSynthesisMetrics: Codable, Hashable, Sendable {
    public let synthesisDurationSeconds: Double
    public let timeToFirstAudioSeconds: Double?
    public let playbackDurationSeconds: Double?
    public let voiceName: String
    public let audioFormat: String
    public let characterCount: Int
    public let provenance: MetadataProvenance

    public init(
        synthesisDurationSeconds: Double,
        timeToFirstAudioSeconds: Double? = nil,
        playbackDurationSeconds: Double? = nil,
        voiceName: String,
        audioFormat: String,
        characterCount: Int,
        provenance: MetadataProvenance = .measured
    ) {
        self.synthesisDurationSeconds = synthesisDurationSeconds
        self.timeToFirstAudioSeconds = timeToFirstAudioSeconds
        self.playbackDurationSeconds = playbackDurationSeconds
        self.voiceName = voiceName
        self.audioFormat = audioFormat
        self.characterCount = characterCount
        self.provenance = provenance
    }
}

// MARK: - Vision, OCR & Multimodal Usage Telemetry (ADR-0034, ADR-0035, ADR-0038)

public struct VisionInferenceMetrics: Codable, Hashable, Sendable {
    public let imageCount: Int
    public let originalDimensions: [ImageDimensions]
    public let processedDimensions: [ImageDimensions]
    public let preprocessingDurationSeconds: Double
    public let metadataStripped: Bool
    public let provenance: MetadataProvenance

    public init(
        imageCount: Int,
        originalDimensions: [ImageDimensions],
        processedDimensions: [ImageDimensions],
        preprocessingDurationSeconds: Double,
        metadataStripped: Bool,
        provenance: MetadataProvenance = .measured
    ) {
        self.imageCount = imageCount
        self.originalDimensions = originalDimensions
        self.processedDimensions = processedDimensions
        self.preprocessingDurationSeconds = preprocessingDurationSeconds
        self.metadataStripped = metadataStripped
        self.provenance = provenance
    }
}

public struct ImageProcessingOptions: Codable, Hashable, Sendable {
    public var maxDimensionPixels: Int?
    public var jpegQuality: Double
    public var stripMetadataForCloud: Bool
    public var preserveOriginalResolution: Bool

    public init(
        maxDimensionPixels: Int? = 1536,
        jpegQuality: Double = 0.85,
        stripMetadataForCloud: Bool = true,
        preserveOriginalResolution: Bool = false
    ) {
        self.maxDimensionPixels = maxDimensionPixels
        self.jpegQuality = max(0.3, min(1.0, jpegQuality))
        self.stripMetadataForCloud = stripMetadataForCloud
        self.preserveOriginalResolution = preserveOriginalResolution
    }
}

public enum MultimodalUsageKind: String, Codable, Hashable, Sendable {
    case speechRecognitionAudioSeconds
    case speechSynthesisCharacters
    case visionImageInput
}

/// Provider-accurate non-token multimodal accounting (never converts audio/images into fake tokens, ADR-0038).
public struct MultimodalUsageRecord: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public let providerID: ProviderID
    public let providerName: String
    public let modelName: String
    public let executionLocation: ExecutionLocation
    public let kind: MultimodalUsageKind
    public let quantity: Double
    public let unitLabel: String
    public let estimatedCostUSD: Decimal?
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        providerID: ProviderID,
        providerName: String,
        modelName: String,
        executionLocation: ExecutionLocation,
        kind: MultimodalUsageKind,
        quantity: Double,
        unitLabel: String,
        estimatedCostUSD: Decimal? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.providerID = providerID
        self.providerName = providerName
        self.modelName = modelName
        self.executionLocation = executionLocation
        self.kind = kind
        self.quantity = quantity
        self.unitLabel = unitLabel
        self.estimatedCostUSD = estimatedCostUSD
        self.timestamp = timestamp
    }
}

// MARK: - Voice Conversation State Machine (ADR-0032)

public enum VoiceSessionState: Equatable, Sendable {
    case idle
    case requestingPermission
    case listening
    case recording
    case transcribing
    case preparingInference
    case generating
    case speaking
    case interrupted
    case completed
    case failed(message: String)

    public var label: String {
        switch self {
        case .idle: "Idle"
        case .requestingPermission: "Requesting Microphone Permission"
        case .listening: "Listening"
        case .recording: "Recording"
        case .transcribing: "Transcribing"
        case .preparingInference: "Preparing Inference"
        case .generating: "Generating Response"
        case .speaking: "Speaking"
        case .interrupted: "Interrupted"
        case .completed: "Completed"
        case .failed(let msg): "Failed: \(msg)"
        }
    }

    public var isMicrophoneActive: Bool {
        self == .listening || self == .recording
    }

    public var isActive: Bool {
        switch self {
        case .idle, .completed, .interrupted, .failed:
            false
        default:
            true
        }
    }

    /// Strict state-transition validation preventing feedback loops and invalid half-duplex states.
    public static func canTransition(from current: VoiceSessionState, to next: VoiceSessionState) -> Bool {
        if case .failed = next { return true }
        if next == .idle { return true }
        if next == .interrupted {
            return current != .idle && current != .completed
        }

        switch (current, next) {
        case (.idle, .requestingPermission),
             (.idle, .listening),
             (.idle, .recording),
             (.requestingPermission, .listening),
             (.requestingPermission, .recording),
             (.listening, .recording),
             (.listening, .completed),
             (.recording, .transcribing),
             (.recording, .completed),
             (.transcribing, .preparingInference),
             (.transcribing, .completed),
             (.preparingInference, .generating),
             (.generating, .speaking),
             (.generating, .completed),
             (.speaking, .completed),
             (.speaking, .listening),
             (.speaking, .recording),
             (.interrupted, .listening),
             (.interrupted, .recording),
             (.interrupted, .completed),
             (.completed, .listening),
             (.completed, .recording):
            return true
        case (.failed, .requestingPermission), (.failed, .listening), (.failed, .recording):
            return true
        default:
            return false
        }
    }
}
