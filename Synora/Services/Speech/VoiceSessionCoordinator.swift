import Foundation
import Observation

/// Deterministic half-duplex voice conversation coordinator (ADR-0032):
/// Microphone → Optional VAD → Speech Recognition → ResourceScheduler → LLM → Speech Synthesis.
@MainActor
@Observable
public final class VoiceSessionCoordinator {
    public var state: VoiceSessionState = .idle
    public var isMuted: Bool = false
    public var useVADAutoStop: Bool = false
    public var lastTranscript: String = ""
    public var lastAssistantReply: String = ""
    public var lastSpeechMetrics: SpeechRecognitionMetrics?
    public var lastSynthesisMetrics: SpeechSynthesisMetrics?
    public var errorMessage: String?

    private let audioCapture: NativeAudioCaptureService
    private let vad: EnergyVoiceActivityDetector
    private let speechSynthesizer: NativeSpeechSynthesisService
    private let resourceScheduler: any ResourceScheduler
    private let logger: LogStore

    private var activePipelineTask: Task<Void, Never>?
    private var turnClip: RecordedAudioClip?
    /// Chosen when the turn starts. Changing the engine while talking must not send this recording
    /// somewhere the person has not agreed to (ADR-0037).
    private var turnSpeech: (provider: any SpeechRecognitionProvider, options: SpeechRecognitionOptions)?

    public init(
        audioCapture: NativeAudioCaptureService,
        vad: EnergyVoiceActivityDetector = EnergyVoiceActivityDetector(),
        speechSynthesizer: NativeSpeechSynthesisService,
        resourceScheduler: any ResourceScheduler,
        logger: LogStore
    ) {
        self.audioCapture = audioCapture
        self.vad = vad
        self.speechSynthesizer = speechSynthesizer
        self.resourceScheduler = resourceScheduler
        self.logger = logger
    }

    /// Validates and performs a state transition using `VoiceSessionState.canTransition(from:to:)`.
    @discardableResult
    public func transition(to next: VoiceSessionState) -> Bool {
        guard VoiceSessionState.canTransition(from: state, to: next) else {
            return false
        }
        state = next
        return true
    }

    /// - Parameter onAutoStop: Finishes the turn after a silence (when enabled) or at the time limit.
    public func beginPushToTalkRecording(
        speechProvider: any SpeechRecognitionProvider,
        speechOptions: SpeechRecognitionOptions,
        onAutoStop: @escaping @MainActor @Sendable () -> Void
    ) async {
        errorMessage = nil
        // Half-duplex: stop any assistant TTS immediately before opening mic
        if state == .speaking || speechSynthesizer.playbackState.isActive {
            await speechSynthesizer.stop()
            transition(to: .interrupted)
        }

        guard !isMuted else {
            errorMessage = "Microphone is muted. Unmute before recording."
            return
        }

        transition(to: .requestingPermission)
        await vad.reset()

        if useVADAutoStop {
            let vadRef = self.vad
            audioCapture.onAudioLevelSample = { [weak self] level, ts in
                Task {
                    let isSpeaking = await MainActor.run { self?.state == .speaking }
                    let decision = await vadRef.evaluate(rmsLevel: level, timestamp: ts, isAssistantSpeaking: isSpeaking)
                    if decision == .speechEnded {
                        await MainActor.run { onAutoStop() }
                    }
                }
            }
        } else {
            audioCapture.onAudioLevelSample = nil
        }

        do {
            turnSpeech = (speechProvider, speechOptions)
            try await audioCapture.startRecording { [weak self] in self?.finishAtTimeLimit(onAutoStop) }
            transition(to: .recording)
        } catch {
            errorMessage = error.localizedDescription
            transition(to: .failed(message: error.localizedDescription))
        }
    }

    /// Sends what was said so far, and tells the person why the microphone closed.
    func finishAtTimeLimit(_ onAutoStop: @MainActor () -> Void) {
        onAutoStop()
        guard state == .transcribing else { return }
        let limit = AudioCaptureError.bufferLimitExceeded(maxSeconds: audioCapture.maxRecordingDurationSeconds)
        errorMessage = "\(limit.localizedDescription) What you said up to then was kept."
    }

    /// Completes recording and runs the sequential multimodal pipeline:
    /// Transcribe → LLM Inference (persisted in ChatViewModel) → Native TTS Playback.
    public func finishRecordingAndRespond(
        ttsOptions: SpeechSynthesisOptions,
        chatViewModel: ChatViewModel
    ) {
        guard state == .recording, let (speechProvider, speechOptions) = turnSpeech else { return }
        turnSpeech = nil
        audioCapture.onAudioLevelSample = nil

        let clip: RecordedAudioClip
        do {
            clip = try audioCapture.stopRecording()
        } catch {
            errorMessage = error.localizedDescription
            transition(to: .failed(message: error.localizedDescription))
            return
        }

        turnClip = clip
        transition(to: .transcribing)

        activePipelineTask?.cancel()
        activePipelineTask = Task { [weak self] in
            guard let self else { return }
            defer { NativeAudioCaptureService.discardTemporaryClip(clip) }

            do {
                // 1. Acquire speech recognition slot & transcribe locally (or authorized cloud)
                let sttTicket = try await self.resourceScheduler.acquireSlot(
                    kind: .speechRecognition,
                    modelLabel: speechOptions.modelID
                )
                let transcription: TranscriptionResult
                do {
                    transcription = try await speechProvider.transcribe(audioURL: clip.fileURL, options: speechOptions) { [weak self] _, partial in
                        if let partial {
                            Task { @MainActor in self?.lastTranscript = partial }
                        }
                    }
                } catch {
                    await self.resourceScheduler.releaseSlot(sttTicket)
                    throw error
                }
                await self.resourceScheduler.releaseSlot(sttTicket)

                try Task.checkCancellation()
                let cleanText = transcription.text.trimmingCharacters(in: .whitespacesAndNewlines)
                self.lastTranscript = cleanText
                self.lastSpeechMetrics = transcription.metrics

                guard !cleanText.isEmpty else {
                    self.transition(to: .completed)
                    return
                }

                // 2. Dispatch into ChatViewModel (preserves full persistence, Local-Only Mode, and consent gates)
                self.transition(to: .preparingInference)
                chatViewModel.composerText = cleanText
                self.transition(to: .generating)
                let assistantReply = await chatViewModel.sendAndAwaitResponse(
                    transcriptionPart: TranscriptionContentPart(
                        text: cleanText,
                        language: transcription.detectedLanguage,
                        audioDurationSeconds: transcription.metrics.audioDurationSeconds,
                        realTimeFactor: transcription.metrics.realTimeFactor,
                        providerName: transcription.providerName
                    )
                )

                try Task.checkCancellation()
                guard let reply = assistantReply, !reply.isEmpty else {
                    if let err = chatViewModel.errorMessage {
                        self.errorMessage = err
                        self.transition(to: .failed(message: err))
                    } else {
                        self.transition(to: .completed)
                    }
                    return
                }
                self.lastAssistantReply = reply

                // 3. Half-duplex Speech Synthesis playback (mic stays strictly closed during .speaking)
                self.transition(to: .speaking)
                let ttsMetrics = try await self.speechSynthesizer.speak(
                    text: reply,
                    messageID: chatViewModel.activeConversation.messages.last?.id,
                    options: ttsOptions
                )
                self.lastSynthesisMetrics = ttsMetrics
                self.transition(to: .completed)
            } catch is CancellationError {
                self.transition(to: .interrupted)
            } catch {
                self.errorMessage = error.localizedDescription
                self.transition(to: .failed(message: error.localizedDescription))
                await self.logger.log(.error, category: .inference, "Voice conversation turn failed: \(error.localizedDescription)")
            }
        }
    }

    public func cancelCurrentTurn(chatViewModel: ChatViewModel) async {
        activePipelineTask?.cancel()
        activePipelineTask = nil
        audioCapture.cancelRecording()
        turnSpeech = nil
        // Quitting does not wait for the speech engine, so the file is deleted here.
        turnClip.map(NativeAudioCaptureService.discardTemporaryClip)
        turnClip = nil
        chatViewModel.stopGeneration()
        await speechSynthesizer.stop()
        transition(to: .interrupted)
    }

    public func endSession(chatViewModel: ChatViewModel) async {
        await cancelCurrentTurn(chatViewModel: chatViewModel)
        transition(to: .idle)
    }
}
