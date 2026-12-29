import Foundation
import Testing
@testable import SynoraCore

/// ADR-0037: no recording leaves this Mac without permission, and none stays on disk.
/// These tests record to small files of their own and never open a microphone.
@MainActor
@Suite("Audio privacy: cloud consent and temporary recordings")
struct AudioPrivacyTests {
    private struct AllowedMicrophone: MicrophoneAuthorizing {
        func currentStatus() -> MicrophonePermissionStatus { .authorized }
        func requestAccess() async -> Bool { true }
    }

    private actor FakeSpeech: SpeechRecognitionProvider {
        nonisolated let providerID: ProviderID
        nonisolated let displayName = "Fake Speech"
        nonisolated let executionLocation: ExecutionLocation
        nonisolated let supportedMode: TranscriptionMode = .batch
        nonisolated let supportsLanguageSelection = true
        nonisolated let supportsTranslation = false
        private let reply: String
        private let waits: Bool
        private(set) var received = 0

        init(cloud: Bool = false, reply: String = "Hello", waits: Bool = false) {
            providerID = cloud ? .openAI : .appleSpeech
            executionLocation = cloud ? .cloud : .nativeOS
            self.reply = reply
            self.waits = waits
        }

        func isAvailable() async -> Bool { true }
        func cancelTranscription() {}
        func transcribe(audioURL: URL, options: SpeechRecognitionOptions, onProgress: @escaping @Sendable (Double, String?) -> Void) async throws -> TranscriptionResult {
            received += 1
            if waits { try await Task.sleep(for: .seconds(60)) }
            return TranscriptionResult(
                text: reply, segments: [], detectedLanguage: "en", hasReliableTimestamps: false,
                providerID: providerID, providerName: displayName, modelName: options.modelID,
                metrics: SpeechRecognitionMetrics(audioDurationSeconds: 1, transcriptionDurationSeconds: 0.1, segmentCount: 0)
            )
        }
    }

    /// Remembers every file the recorder was given.
    private final class Recordings {
        var files: [URL] = []
        var remaining: Int { files.count { FileManager.default.fileExists(atPath: $0.path) } }
    }

    private func makeRecorder() -> (NativeAudioCaptureService, Recordings) {
        let recorder = NativeAudioCaptureService(authorizer: AllowedMicrophone())
        let recordings = Recordings()
        recorder.fileInsteadOfMicrophone = {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("synora-test-\(UUID().uuidString).wav")
            try Data([1, 2, 3]).write(to: url)
            recordings.files.append(url)
            return url
        }
        return (recorder, recordings)
    }

    private func makeChat(_ recorder: NativeAudioCaptureService, test: String = #function) throws -> (ChatViewModel, PreferencesStore) {
        let suiteName = "dev.synora.tests.audio.\(test.prefix { $0 != "(" })"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let database = try SQLiteDatabase(path: ":memory:")
        let preferences = PreferencesStore(defaults: defaults)
        let chat = ChatViewModel(
            conversationRepository: ConversationRepository(database: database),
            providerRegistry: ProviderRegistry(),
            contextManager: ContextManager(),
            sessionTracker: InferenceSessionTracker(),
            usageService: UsageAccountingService(database: database),
            modelRouter: ModelRouter(),
            preferences: preferences,
            logStore: LogStore()
        )
        chat.audioCaptureService = recorder
        return (chat, preferences)
    }

    private func wait(until condition: () -> Bool) async throws {
        for _ in 0..<600 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
        #expect(condition())
    }

    // MARK: Consent

    @Test("Dictation with a cloud engine opens the microphone only after permission, once per chat")
    func cloudDictationAsksFirst() async throws {
        let (recorder, recordings) = makeRecorder()
        let (chat, _) = try makeChat(recorder)
        let cloud = FakeSpeech(cloud: true)
        chat.speechProviderResolver = { cloud }

        await chat.toggleVoiceDictation()
        #expect(chat.pendingCloudDictation == .openAI)
        #expect(recordings.files.isEmpty && !recorder.state.isRecording)

        await chat.confirmCloudDictation(.openAI)
        #expect(chat.pendingCloudDictation == nil && recorder.state.isRecording)
        await chat.toggleVoiceDictation()
        #expect(chat.composerText == "Hello")
        #expect(await cloud.received == 1)
        #expect(recordings.remaining == 0)

        await chat.toggleVoiceDictation()
        #expect(chat.pendingCloudDictation == nil && recorder.state.isRecording)
        chat.cancelVoiceDictation()
        #expect(recordings.remaining == 0)

        chat.startNewConversation()
        await chat.toggleVoiceDictation()
        #expect(chat.pendingCloudDictation == .openAI && !recorder.state.isRecording)
    }

    @Test("Dictation with an engine on this Mac never asks")
    func localDictationDoesNotAsk() async throws {
        let (recorder, _) = makeRecorder()
        let (chat, _) = try makeChat(recorder)
        chat.speechProviderResolver = { FakeSpeech() }
        await chat.toggleVoiceDictation()
        #expect(chat.pendingCloudDictation == nil && recorder.state.isRecording)
        chat.cancelVoiceDictation()
    }

    @Test("Switching to a cloud engine while talking does not redirect the recording")
    func engineIsFixedAtStart() async throws {
        let (recorder, recordings) = makeRecorder()
        let (chat, _) = try makeChat(recorder)
        let (local, cloud) = (FakeSpeech(), FakeSpeech(cloud: true))
        chat.speechProviderResolver = { local }
        await chat.toggleVoiceDictation()
        chat.speechProviderResolver = { cloud }
        await chat.toggleVoiceDictation()
        #expect(await local.received == 1)
        #expect(await cloud.received == 0)
        #expect(recordings.remaining == 0)
    }

    @Test("Local-Only Mode blocks cloud dictation before and during a recording")
    func localOnlyBlocksDictation() async throws {
        let (recorder, recordings) = makeRecorder()
        let (chat, preferences) = try makeChat(recorder)
        let cloud = FakeSpeech(cloud: true)
        chat.speechProviderResolver = { cloud }
        await chat.confirmCloudDictation(.openAI)
        #expect(recorder.state.isRecording)
        preferences.localOnlyMode = true
        await chat.toggleVoiceDictation()
        #expect(chat.errorMessage != nil && chat.composerText.isEmpty && !chat.isTranscribingDictation)

        await chat.toggleVoiceDictation()
        #expect(!recorder.state.isRecording && chat.errorMessage != nil)
        #expect(await cloud.received == 0)
        #expect(recordings.files.count == 1 && recordings.remaining == 0)
    }

    // MARK: Temporary files

    @Test("At the time limit, a recording is handed over or deleted, never left behind")
    func recorderTimeLimit() async throws {
        let (recorder, recordings) = makeRecorder()
        try await recorder.startRecording()
        recorder.finishAtTimeLimit()
        #expect(recordings.remaining == 0 && !recorder.state.isRecording)

        try await recorder.startRecording {}
        recorder.finishAtTimeLimit()
        #expect(recordings.remaining == 0 && !recorder.state.isRecording)

        var clip: RecordedAudioClip?
        try await recorder.startRecording { clip = try? recorder.stopRecording() }
        recorder.finishAtTimeLimit()
        #expect(!recorder.state.isRecording)
        #expect(clip?.byteCount == 3 && recordings.remaining == 1)
        clip.map(NativeAudioCaptureService.discardTemporaryClip)
        #expect(recordings.remaining == 0)
    }

    @Test("Dictation that reaches the time limit keeps its text and says why it stopped")
    func dictationTimeLimit() async throws {
        let (recorder, recordings) = makeRecorder()
        let (chat, _) = try makeChat(recorder)
        chat.speechProviderResolver = { FakeSpeech() }
        await chat.toggleVoiceDictation()
        recorder.finishAtTimeLimit()
        #expect(!recorder.state.isRecording && chat.isTranscribingDictation)
        try await wait { !chat.isTranscribingDictation }
        #expect(chat.composerText == "Hello")
        #expect(chat.errorMessage?.contains("5:00") == true)
        #expect(recordings.remaining == 0)
    }

    @Test("Quitting while dictation is being transcribed deletes the recording right away")
    func cancelDuringTranscription() async throws {
        let (recorder, recordings) = makeRecorder()
        let (chat, _) = try makeChat(recorder)
        let slow = FakeSpeech(waits: true)
        chat.speechProviderResolver = { slow }
        await chat.toggleVoiceDictation()
        chat.finishDictation()
        #expect(chat.isTranscribingDictation && recordings.remaining == 1)
        chat.cancelVoiceDictation()
        #expect(recordings.remaining == 0 && !chat.isTranscribingDictation)
        try await Task.sleep(for: .milliseconds(30))
        #expect(chat.errorMessage == nil && chat.composerText.isEmpty)
    }

    @Test("A voice turn uses the engine it started with, also at the time limit, and cancelling deletes it")
    func voiceTurn() async throws {
        let (recorder, recordings) = makeRecorder()
        let (chat, _) = try makeChat(recorder)
        let voice = VoiceSessionCoordinator(
            audioCapture: recorder,
            speechSynthesizer: NativeSpeechSynthesisService(),
            resourceScheduler: MultimodalResourceScheduler(logger: LogStore()),
            logger: LogStore()
        )
        // An empty transcript ends the turn before a chat model is needed.
        let local = FakeSpeech(reply: "")
        await voice.beginPushToTalkRecording(speechProvider: local, speechOptions: SpeechRecognitionOptions()) {
            voice.finishRecordingAndRespond(ttsOptions: SpeechSynthesisOptions(), chatViewModel: chat)
        }
        #expect(voice.state == .recording)
        recorder.finishAtTimeLimit()
        try await wait { voice.state == .completed }
        #expect(await local.received == 1)
        #expect(voice.errorMessage?.contains("5:00") == true)
        #expect(recordings.remaining == 0)

        await voice.beginPushToTalkRecording(speechProvider: FakeSpeech(waits: true), speechOptions: SpeechRecognitionOptions()) {}
        voice.finishRecordingAndRespond(ttsOptions: SpeechSynthesisOptions(), chatViewModel: chat)
        #expect(voice.state == .transcribing && recordings.remaining == 1)
        await voice.cancelCurrentTurn(chatViewModel: chat)
        #expect(recordings.remaining == 0)
    }
}
