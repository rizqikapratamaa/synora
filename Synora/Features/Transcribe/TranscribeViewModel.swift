import Foundation
import Observation

/// State of the Transcribe screen. The app container owns it, so opening another screen neither
/// loses a finished transcript nor hides one that is still running.
///
/// Lifecycle: one task per transcription, started by the user, stopped by `cancel()` or by
/// `stopForShutdown()` when Synora quits.
@MainActor
@Observable
public final class TranscribeViewModel {
    public static let supportedExtensions: Set<String> = ["wav", "mp3", "m4a", "aac", "flac", "aiff", "caf"]

    public private(set) var audioURL: URL?
    public private(set) var audioDuration: Double = 0
    /// Set while a transcription runs.
    public private(set) var startedAt: Date?
    /// The engine's own words: its current step, or the text it has recognized so far.
    public private(set) var progressNote: String?
    public private(set) var result: TranscriptionResult?
    public var text = ""
    public var translateToEnglish = false
    public var errorMessage: String?
    public var isShuttingDown = false

    let playback = AudioPlayback()

    @ObservationIgnored var speechProvider: (() -> any SpeechRecognitionProvider)?
    @ObservationIgnored var speechOptions: (() -> SpeechRecognitionOptions)?
    @ObservationIgnored var onUsageRecorded: (() async -> Void)?

    private let resourceScheduler: any ResourceScheduler
    private let usageService: UsageAccountingService
    private let isLocalOnly: () -> Bool
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var stoppedTask: Task<Void, Never>?
    @ObservationIgnored private var activeProvider: (any SpeechRecognitionProvider)?

    public init(resourceScheduler: any ResourceScheduler, usageService: UsageAccountingService, isLocalOnly: @escaping () -> Bool) {
        self.resourceScheduler = resourceScheduler
        self.usageService = usageService
        self.isLocalOnly = isLocalOnly
    }

    public var isTranscribing: Bool { startedAt != nil }
    public var hasEdits: Bool { result.map { $0.text != text } ?? false }

    /// Opens a file and clears the transcript of the previous one.
    public func open(_ url: URL) {
        guard Self.supportedExtensions.contains(url.pathExtension.lowercased()) else {
            errorMessage = "Synora can't read \(url.lastPathComponent). Use a WAV, MP3, M4A, AAC, FLAC, AIFF or CAF file."
            return
        }
        cancel()
        playback.unload()
        audioURL = url
        audioDuration = 0
        result = nil
        text = ""
        errorMessage = nil
        Task {
            let duration = await AppleSpeechRecognitionProvider.audioDurationSeconds(for: url)
            if audioURL == url { audioDuration = duration }
        }
    }

    /// Cloud engines need the user's consent first. The view asks before calling this.
    public func start() {
        guard let url = audioURL, !isTranscribing, let provider = speechProvider?(), var options = speechOptions?() else { return }
        guard !isShuttingDown else {
            errorMessage = LifecycleRejectionError.shuttingDown(operation: "transcription").localizedDescription
            return
        }
        guard !(isLocalOnly() && provider.executionLocation == .cloud) else {
            errorMessage = SpeechRecognitionError.cloudBlockedByLocalOnlyMode.localizedDescription
            return
        }
        options.translateToEnglish = provider.supportsTranslation && translateToEnglish
        errorMessage = nil
        progressNote = nil
        startedAt = Date()
        activeProvider = provider
        let stopped = stoppedTask
        stoppedTask = nil
        task = Task { [options] in
            // A stopped run holds the only speech slot until its engine has let go.
            await stopped?.value
            await run(provider, url: url, options: options)
        }
    }

    public func cancel() {
        guard isTranscribing else { return }
        task?.cancel()
        stoppedTask = task
        if let activeProvider { Task { await activeProvider.cancelTranscription() } }
        finish()
    }

    public func stopForShutdown() {
        cancel()
        playback.unload()
    }

    func togglePlayback() {
        if playback.isPlaying { playback.pause() } else { play(from: nil) }
    }

    func play(from seconds: Double?) {
        guard let audioURL else { return }
        do {
            try playback.play(audioURL, from: seconds)
        } catch {
            errorMessage = "Synora can't play this file: \(error.localizedDescription)"
        }
    }

    private func finish() {
        startedAt = nil
        progressNote = nil
        task = nil
        activeProvider = nil
    }

    private func run(_ provider: any SpeechRecognitionProvider, url: URL, options: SpeechRecognitionOptions) async {
        do {
            let ticket = try await resourceScheduler.acquireSlot(kind: .speechRecognition, modelLabel: options.modelID)
            let transcript: TranscriptionResult
            do {
                try Task.checkCancellation()
                transcript = try await provider.transcribe(audioURL: url, options: options) { [weak self] _, note in
                    // The fraction is a fixed value per step, not measured progress, so it is not shown.
                    guard let note else { return }
                    Task { @MainActor in
                        if self?.isTranscribing == true, self?.audioURL == url { self?.progressNote = note }
                    }
                }
            } catch {
                await resourceScheduler.releaseSlot(ticket)
                throw error
            }
            await resourceScheduler.releaseSlot(ticket)
            if !Task.isCancelled {
                result = transcript
                text = transcript.text
                finish()
            }
            // Counted even if cancelled at the last moment, because the audio was processed (ADR-0038).
            try? await usageService.recordMultimodal(MultimodalUsageRecord(
                providerID: transcript.providerID,
                providerName: transcript.providerName,
                modelName: transcript.modelName,
                executionLocation: provider.executionLocation,
                kind: .speechRecognitionAudioSeconds,
                quantity: transcript.metrics.audioDurationSeconds,
                unitLabel: "seconds"
            ))
            await onUsageRecorded?()
        } catch {
            // A cancelled run was already cleaned up by `cancel()`, and a new one may be running.
            guard !Task.isCancelled else { return }
            if !(error is CancellationError) { errorMessage = error.localizedDescription }
            finish()
        }
    }
}

extension TranscriptExportFormat {
    /// Whether an export contains the edited text. Formats built from timestamped segments keep the original words.
    func includesEdits(to result: TranscriptionResult) -> Bool {
        switch self {
        case .txt: true
        case .markdown: !(result.hasReliableTimestamps && !result.segments.isEmpty)
        case .srt, .webvtt, .json: false
        }
    }

    func isAvailable(for result: TranscriptionResult) -> Bool {
        !requiresTimestamps || (result.hasReliableTimestamps && !result.segments.isEmpty)
    }
}
