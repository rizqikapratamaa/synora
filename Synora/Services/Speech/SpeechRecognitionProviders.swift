@preconcurrency import AVFoundation
import Foundation
@preconcurrency import Speech

// MARK: - 1. Native macOS On-Device Speech Recognition (`SFSpeechRecognizer`, ADR-0029)

public enum SpeechRecognitionError: LocalizedError, Equatable, Sendable {
    case permissionDenied
    case recognizerUnavailable(String)
    case modelNotInstalled(String)
    case runtimeNotFound(String)
    case cloudBlockedByLocalOnlyMode
    case missingCredentials(String)
    case transcriptionFailed(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            "Speech Recognition permission was denied. Enable Synora in System Settings → Privacy & Security → Speech Recognition."
        case .recognizerUnavailable(let detail):
            "Speech recognizer unavailable: \(detail)"
        case .modelNotInstalled(let name):
            "Speech model '\(name)' is not installed. Install it in Models → Speech Recognition."
        case .runtimeNotFound(let detail):
            "Local speech runtime not found: \(detail)"
        case .cloudBlockedByLocalOnlyMode:
            "Strict Local-Only Mode is active. Cloud speech transcription is blocked."
        case .missingCredentials(let provider):
            "No API key configured in macOS Keychain for \(provider)."
        case .transcriptionFailed(let detail):
            "Transcription failed: \(detail)"
        case .cancelled:
            "Transcription was cancelled."
        }
    }
}

/// Zero-download native macOS on-device speech recognition (`SFSpeechRecognizer`, `requiresOnDeviceRecognition = true`).
/// Supports multilingual locales including Indonesian (`id-ID`) and English (`en-US`).
public actor AppleSpeechRecognitionProvider: SpeechRecognitionProvider {
    public nonisolated let providerID: ProviderID = .appleSpeech
    public nonisolated let displayName = "Apple Speech (On-Device)"
    public nonisolated let executionLocation: ExecutionLocation = .nativeOS
    public nonisolated let supportedMode: TranscriptionMode = .incremental
    public nonisolated let supportsLanguageSelection = true
    public nonisolated let supportsTranslation = false

    private var activeTask: SFSpeechRecognitionTask?
    private let logger: LogStore

    public init(logger: LogStore) {
        self.logger = logger
    }

    public func isAvailable() async -> Bool {
        if let rec = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), rec.isAvailable {
            return true
        }
        return SFSpeechRecognizer()?.isAvailable ?? false
    }

    public func cancelTranscription() {
        activeTask?.cancel()
        activeTask = nil
    }

    public func transcribe(
        audioURL: URL,
        options: SpeechRecognitionOptions,
        onProgress: @escaping @Sendable (Double, String?) -> Void
    ) async throws -> TranscriptionResult {
        let authStatus = await Self.requestSpeechAuthorization()
        guard authStatus == .authorized else {
            throw SpeechRecognitionError.permissionDenied
        }

        let localeID = Self.localeIdentifier(for: options.languageCode)
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeID)) ?? SFSpeechRecognizer() else {
            throw SpeechRecognitionError.recognizerUnavailable("Locale \(localeID) is not available on this Mac.")
        }
        guard recognizer.isAvailable else {
            throw SpeechRecognitionError.recognizerUnavailable("macOS Speech Recognition is currently unavailable.")
        }

        let audioDuration = await Self.audioDurationSeconds(for: audioURL)
        let startClock = ContinuousClock.now
        onProgress(0.1, "Running on-device Apple Speech (\(recognizer.locale.identifier))…")

        let request = SFSpeechURLRecognitionRequest(url: audioURL)
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }

        let outcome: (text: String, segments: [TranscriptionSegment]) = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let once = SpeechOnceGuard()
                let task = recognizer.recognitionTask(with: request) { result, error in
                    if let error {
                        if once.tryComplete() {
                            continuation.resume(throwing: SpeechRecognitionError.transcriptionFailed(error.localizedDescription))
                        }
                        return
                    }
                    guard let result else { return }
                    let text = result.bestTranscription.formattedString
                    if !result.isFinal {
                        onProgress(0.55, text)
                    } else if once.tryComplete() {
                        let segments = Self.buildSegments(from: result.bestTranscription)
                        continuation.resume(returning: (text, segments))
                    }
                }
                self.setActiveTask(task)
            }
        } onCancel: {
            Task { await self.cancelTranscription() }
        }

        activeTask = nil
        let elapsed = Self.seconds(from: startClock.duration(to: .now))
        onProgress(1.0, nil)

        let metrics = SpeechRecognitionMetrics(
            audioDurationSeconds: audioDuration,
            modelLoadDurationSeconds: nil,
            transcriptionDurationSeconds: elapsed,
            detectedLanguage: recognizer.locale.identifier,
            segmentCount: outcome.segments.count,
            mode: .incremental,
            provenance: .measured
        )

        await logger.log(.info, category: .inference, "Apple Speech transcribed \(SynoraFormatter.duration(audioDuration)) audio in \(SynoraFormatter.duration(elapsed)).")

        return TranscriptionResult(
            text: outcome.text,
            segments: outcome.segments,
            detectedLanguage: recognizer.locale.identifier,
            hasReliableTimestamps: !outcome.segments.isEmpty,
            providerID: providerID,
            providerName: displayName,
            modelName: "macOS On-Device (\(recognizer.locale.identifier))",
            metrics: metrics
        )
    }

    private func setActiveTask(_ task: SFSpeechRecognitionTask?) {
        self.activeTask = task
    }

    private static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        if current != .notDetermined { return current }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    public nonisolated static func localeIdentifier(for languageCode: String) -> String {
        switch languageCode.lowercased() {
        case "id", "id-id": "id-ID"
        case "en", "en-us": "en-US"
        case "ja": "ja-JP"
        case "zh": "zh-CN"
        case "es": "es-ES"
        case "fr": "fr-FR"
        case "de": "de-DE"
        case "ko": "ko-KR"
        default: Locale.current.identifier
        }
    }

    private static func buildSegments(from transcription: SFTranscription) -> [TranscriptionSegment] {
        guard !transcription.segments.isEmpty else { return [] }
        let words = transcription.segments.map { seg in
            TranscriptionWord(word: seg.substring, startSeconds: seg.timestamp, endSeconds: seg.timestamp + seg.duration)
        }
        let start = words.first?.startSeconds ?? 0
        let end = words.last?.endSeconds ?? start
        return [TranscriptionSegment(startSeconds: start, endSeconds: end, text: transcription.formattedString, words: words)]
    }

    public nonisolated static func audioDurationSeconds(for url: URL) async -> Double {
        let asset = AVURLAsset(url: url)
        if let duration = try? await asset.load(.duration) {
            let sec = CMTimeGetSeconds(duration)
            if sec.isFinite && sec > 0 { return sec }
        }
        return 0
    }

    private static func seconds(from duration: Duration) -> Double {
        let (sec, atto) = duration.components
        return Double(sec) + Double(atto) / 1e18
    }
}

// MARK: - 2. Local `whisper.cpp` Speech Recognition Provider (ADR-0029)

/// Local Apple Silicon `whisper.cpp` (`whisper-cli`) batch speech recognizer using structured `Process.arguments`.
public actor WhisperCppSpeechProvider: SpeechRecognitionProvider {
    public nonisolated let providerID: ProviderID = .whisperCpp
    public nonisolated let displayName = "Whisper.cpp (Local)"
    public nonisolated let executionLocation: ExecutionLocation = .local
    public nonisolated let supportedMode: TranscriptionMode = .batch
    public nonisolated let supportsLanguageSelection = true
    public nonisolated let supportsTranslation = true

    private let artifactManager: SpeechModelArtifactManager
    private let fileChecker: any ExecutableFileChecking
    private let processLauncher: any ProcessLauncher
    private let logger: LogStore
    private let processRegistry: ManagedProcessRegistry?
    private var activeProcess: (any ManagedProcessHandle)?
    private var activeRecordID: UUID?

    public init(
        artifactManager: SpeechModelArtifactManager,
        fileChecker: any ExecutableFileChecking = SystemExecutableFileChecker(),
        processLauncher: any ProcessLauncher = FoundationProcessLauncher(),
        logger: LogStore,
        processRegistry: ManagedProcessRegistry? = nil
    ) {
        self.artifactManager = artifactManager
        self.fileChecker = fileChecker
        self.processLauncher = processLauncher
        self.logger = logger
        self.processRegistry = processRegistry
    }

    public nonisolated func discoverExecutablePath() -> String? {
        let candidates = [
            "/opt/homebrew/bin/whisper-cli",
            "/usr/local/bin/whisper-cli",
            "/opt/homebrew/bin/whisper-cpp",
            "/usr/local/bin/whisper-cpp"
        ]
        for path in candidates where fileChecker.isExecutable(atPath: path) {
            return path
        }
        for dir in fileChecker.environmentPATH().split(separator: ":").map(String.init) where !dir.isEmpty {
            for name in ["whisper-cli", "whisper-cpp"] {
                let candidate = (dir as NSString).appendingPathComponent(name)
                if fileChecker.isExecutable(atPath: candidate) { return candidate }
            }
        }
        return nil
    }

    public func isAvailable() async -> Bool {
        guard discoverExecutablePath() != nil else { return false }
        let installed = await artifactManager.listInstalled()
        return !installed.isEmpty
    }

    public func cancelTranscription() {
        let proc = activeProcess
        let recID = activeRecordID
        activeProcess = nil
        activeRecordID = nil
        proc?.terminate()
        if let recID, let registry = processRegistry {
            Task {
                _ = await registry.terminateProcess(recordID: recID, gracefulTimeoutSeconds: 1.5, escalationTimeoutSeconds: 0.8)
            }
        }
    }

    private func setActiveRecordID(_ id: UUID?) {
        self.activeRecordID = id
    }

    public func transcribe(
        audioURL: URL,
        options: SpeechRecognitionOptions,
        onProgress: @escaping @Sendable (Double, String?) -> Void
    ) async throws -> TranscriptionResult {
        guard let execPath = discoverExecutablePath() else {
            throw SpeechRecognitionError.runtimeNotFound("Install whisper-cpp (`brew install whisper-cpp`) to run local Whisper GGML models.")
        }
        let installed = await artifactManager.listInstalled()
        guard let artifact = installed.first(where: { $0.id == options.modelID }) ?? installed.first else {
            throw SpeechRecognitionError.modelNotInstalled(options.modelID)
        }

        let audioDuration = await AppleSpeechRecognitionProvider.audioDurationSeconds(for: audioURL)
        let outputPrefix = FileManager.default.temporaryDirectory.appendingPathComponent("synora-whisper-\(UUID().uuidString)")
        let jsonOutURL = URL(fileURLWithPath: outputPrefix.path + ".json")
        defer { try? FileManager.default.removeItem(at: jsonOutURL) }

        var args = [
            "-m", artifact.fileURL.path,
            "-f", audioURL.path,
            "-l", options.languageCode.isEmpty ? "auto" : options.languageCode,
            "-ojf",
            "-of", outputPrefix.path
        ]
        if options.translateToEnglish {
            args.append("--translate")
        }

        let startClock = ContinuousClock.now
        onProgress(0.15, "Transcribing with \(artifact.descriptor.displayName)…")
        await artifactManager.markLoaded(artifact.id)
        defer { Task { await artifactManager.markLoaded(nil) } }

        let exitCode: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                do {
                    let handle = try processLauncher.launch(
                        executablePath: execPath,
                        arguments: args,
                        environment: [:],
                        onOutput: { _ in },
                        onTermination: { code in
                            continuation.resume(returning: code)
                        }
                    )
                    self.activeProcess = handle
                    let pid = handle.processIdentifier
                    if let registry = self.processRegistry {
                        Task {
                            let rec = await registry.register(
                                resourceID: "speech-whisper-cli",
                                resourceType: .speechWorker,
                                providerID: ProviderID.whisperCpp.rawValue,
                                runtimeID: "whisper.cpp",
                                pid: pid,
                                executablePath: execPath
                            )
                            self.setActiveRecordID(rec.id)
                        }
                    }
                } catch {
                    continuation.resume(throwing: SpeechRecognitionError.transcriptionFailed(error.localizedDescription))
                }
            }
        } onCancel: {
            Task { await self.cancelTranscription() }
        }

        if let recID = activeRecordID {
            await processRegistry?.unregister(recordID: recID)
            activeRecordID = nil
        }
        activeProcess = nil
        if Task.isCancelled { throw SpeechRecognitionError.cancelled }
        guard exitCode == 0 else {
            throw SpeechRecognitionError.transcriptionFailed("whisper-cli exited with code \(exitCode).")
        }

        let jsonData = try Data(contentsOf: jsonOutURL)
        let parsed = try Self.parseWhisperJSON(jsonData)
        let elapsed = Self.seconds(from: startClock.duration(to: .now))
        onProgress(1.0, nil)

        let metrics = SpeechRecognitionMetrics(
            audioDurationSeconds: audioDuration,
            modelLoadDurationSeconds: nil,
            transcriptionDurationSeconds: elapsed,
            detectedLanguage: parsed.language ?? options.languageCode,
            segmentCount: parsed.segments.count,
            mode: .batch,
            provenance: .measured
        )

        return TranscriptionResult(
            text: parsed.text,
            segments: parsed.segments,
            detectedLanguage: parsed.language,
            hasReliableTimestamps: !parsed.segments.isEmpty,
            providerID: providerID,
            providerName: displayName,
            modelName: artifact.descriptor.displayName,
            metrics: metrics
        )
    }

    /// Parses official `whisper.cpp -ojf` JSON output into normalized `TranscriptionSegment` records.
    public nonisolated static func parseWhisperJSON(_ data: Data) throws -> (text: String, segments: [TranscriptionSegment], language: String?) {
        let decoded = try JSONDecoder().decode(WhisperJSONOutput.self, from: data)
        let segments: [TranscriptionSegment] = (decoded.transcription ?? []).compactMap { item in
            let trimmed = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let start = Double(item.offsets?.from ?? 0) / 1000.0
            let end = Double(item.offsets?.to ?? 0) / 1000.0
            return TranscriptionSegment(startSeconds: start, endSeconds: max(start, end), text: trimmed)
        }
        let fullText = segments.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return (fullText, segments, decoded.result?.language)
    }

    private static func seconds(from duration: Duration) -> Double {
        let (sec, atto) = duration.components
        return Double(sec) + Double(atto) / 1e18
    }
}

private struct WhisperJSONOutput: Codable {
    let result: WhisperResultMeta?
    let transcription: [WhisperSegmentDTO]?

    struct WhisperResultMeta: Codable { let language: String? }
    struct WhisperSegmentDTO: Codable {
        let text: String
        let offsets: Offsets?
        struct Offsets: Codable {
            let from: Int?
            let to: Int?
        }
    }
}

// MARK: - 3. Cloud OpenAI Speech Provider (BYOK, Local-Only Guarded, ADR-0037)

public actor OpenAISpeechProvider: SpeechRecognitionProvider {
    public nonisolated let providerID: ProviderID = .openAI
    public nonisolated let displayName = "OpenAI Audio (Cloud)"
    public nonisolated let executionLocation: ExecutionLocation = .cloud
    public nonisolated let supportedMode: TranscriptionMode = .batch
    public nonisolated let supportsLanguageSelection = true
    public nonisolated let supportsTranslation = false

    private let baseURLString: String
    private let credentialStore: any CredentialStore
    private let httpClient: any HTTPClientProtocol
    private let localOnlyModeProvider: @Sendable () -> Bool

    public init(
        baseURLString: String = ProviderKind.openAI.defaultBaseURL,
        credentialStore: any CredentialStore,
        httpClient: any HTTPClientProtocol,
        localOnlyModeProvider: @escaping @Sendable () -> Bool
    ) {
        self.baseURLString = baseURLString
        self.credentialStore = credentialStore
        self.httpClient = httpClient
        self.localOnlyModeProvider = localOnlyModeProvider
    }

    public func isAvailable() async -> Bool {
        if localOnlyModeProvider() { return false }
        return await credentialStore.hasAPIKey(for: .openAI)
    }

    public func cancelTranscription() {}

    public func transcribe(
        audioURL: URL,
        options: SpeechRecognitionOptions,
        onProgress: @escaping @Sendable (Double, String?) -> Void
    ) async throws -> TranscriptionResult {
        if localOnlyModeProvider() {
            throw SpeechRecognitionError.cloudBlockedByLocalOnlyMode
        }
        guard let apiKey = try? await credentialStore.loadAPIKey(for: .openAI), !apiKey.isEmpty else {
            throw SpeechRecognitionError.missingCredentials("OpenAI")
        }
        let baseURL = try InputValidator.validateEndpointURL(baseURLString, allowLoopbackHTTP: false)
        let audioData = try Data(contentsOf: audioURL)
        let audioDuration = await AppleSpeechRecognitionProvider.audioDurationSeconds(for: audioURL)

        let boundary = "SynoraBoundary-\(UUID().uuidString)"
        var body = Data()
        func appendField(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        let modelName = options.modelID.isEmpty || options.modelID == "apple-on-device" ? "whisper-1" : options.modelID
        appendField("model", modelName)
        appendField("response_format", "verbose_json")
        if options.languageCode != "auto" && !options.languageCode.isEmpty {
            appendField("language", options.languageCode)
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(audioURL.lastPathComponent)\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(audioData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var req = URLRequest(url: baseURL.appendingPathComponent("audio/transcriptions"))
        req.httpMethod = "POST"
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body

        let startClock = ContinuousClock.now
        onProgress(0.3, "Uploading audio to OpenAI…")
        let response = try await httpClient.data(for: req)
        guard (200...299).contains(response.statusCode) else {
            throw URLSessionHTTPClient.mapHTTPError(
                statusCode: response.statusCode,
                headers: response.headers,
                body: response.body,
                providerName: displayName
            )
        }

        let decoded = try JSONDecoder().decode(OpenAITranscriptionResponse.self, from: response.body)
        let segments = (decoded.segments ?? []).map {
            TranscriptionSegment(startSeconds: $0.start, endSeconds: $0.end, text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let elapsed = Self.seconds(from: startClock.duration(to: .now))
        onProgress(1.0, nil)

        let metrics = SpeechRecognitionMetrics(
            audioDurationSeconds: decoded.duration ?? audioDuration,
            transcriptionDurationSeconds: elapsed,
            detectedLanguage: decoded.language,
            segmentCount: segments.count,
            mode: .batch,
            provenance: .providerReported
        )

        return TranscriptionResult(
            text: decoded.text,
            segments: segments,
            detectedLanguage: decoded.language,
            hasReliableTimestamps: !segments.isEmpty,
            providerID: providerID,
            providerName: displayName,
            modelName: modelName,
            metrics: metrics
        )
    }

    private static func seconds(from duration: Duration) -> Double {
        let (sec, atto) = duration.components
        return Double(sec) + Double(atto) / 1e18
    }
}

private struct OpenAITranscriptionResponse: Codable {
    let text: String
    let language: String?
    let duration: Double?
    let segments: [Segment]?
    struct Segment: Codable {
        let start: Double
        let end: Double
        let text: String
    }
}

// MARK: - Transcript Export Formatters (TXT, Markdown, SRT, WebVTT, JSON, Section 12)

public enum TranscriptExportFormat: String, CaseIterable, Sendable, Identifiable {
    case txt = "TXT"
    case markdown = "Markdown"
    case srt = "SRT"
    case webvtt = "WebVTT"
    case json = "JSON"

    public var id: String { rawValue }

    public var fileExtension: String {
        switch self {
        case .txt: "txt"
        case .markdown: "md"
        case .srt: "srt"
        case .webvtt: "vtt"
        case .json: "json"
        }
    }

    public var requiresTimestamps: Bool {
        self == .srt || self == .webvtt
    }
}

public enum TranscriptExporter {
    public static func export(
        result: TranscriptionResult,
        editedFullText: String,
        format: TranscriptExportFormat
    ) throws -> String {
        switch format {
        case .txt:
            return editedFullText
        case .markdown:
            var lines = [
                "# Audio Transcript",
                "",
                "- **Provider:** \(result.providerName)",
                "- **Model:** \(result.modelName)",
                "- **Language:** \(result.detectedLanguage ?? "Unknown")",
                "- **Audio Duration:** \(SynoraFormatter.duration(result.metrics.audioDurationSeconds))",
                ""
            ]
            if result.hasReliableTimestamps && !result.segments.isEmpty {
                lines.append("## Timestamped Segments")
                lines.append("")
                for seg in result.segments {
                    lines.append("- **[\(formatClock(seg.startSeconds)) → \(formatClock(seg.endSeconds))]** \(seg.text)")
                }
            } else {
                lines.append(editedFullText)
            }
            return lines.joined(separator: "\n")
        case .srt:
            guard result.hasReliableTimestamps && !result.segments.isEmpty else {
                throw InferenceError.unsupportedCapability("SRT export requires reliable segment timestamps.")
            }
            return result.segments.enumerated().map { idx, seg in
                "\(idx + 1)\n\(formatSRTTime(seg.startSeconds)) --> \(formatSRTTime(seg.endSeconds))\n\(seg.text)\n"
            }.joined(separator: "\n")
        case .webvtt:
            guard result.hasReliableTimestamps && !result.segments.isEmpty else {
                throw InferenceError.unsupportedCapability("WebVTT export requires reliable segment timestamps.")
            }
            let body = result.segments.map { seg in
                "\(formatVTTTime(seg.startSeconds)) --> \(formatVTTTime(seg.endSeconds))\n\(seg.text)\n"
            }.joined(separator: "\n")
            return "WEBVTT\n\n\(body)"
        case .json:
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try enc.encode(result)
            return String(data: data, encoding: .utf8) ?? "{}"
        }
    }

    private static func formatClock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private static func formatSRTTime(_ seconds: Double) -> String {
        let msTotal = max(0, Int((seconds * 1000).rounded()))
        let h = msTotal / 3_600_000
        let m = (msTotal % 3_600_000) / 60_000
        let s = (msTotal % 60_000) / 1000
        let ms = msTotal % 1000
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, ms)
    }

    private static func formatVTTTime(_ seconds: Double) -> String {
        formatSRTTime(seconds).replacingOccurrences(of: ",", with: ".")
    }
}

private final class SpeechOnceGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func tryComplete() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !done else { return false }
        done = true
        return true
    }
}
