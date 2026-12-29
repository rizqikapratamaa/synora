import Foundation
import Testing
@testable import SynoraCore

@Suite("Voice, Transcribe and Compare screens")
struct VoiceTranscribeCompareTests {
    /// Answers after a delay, or waits until cancelled when `delay` is nil.
    private actor FakeSpeechProvider: SpeechRecognitionProvider {
        nonisolated let providerID: ProviderID
        nonisolated let displayName = "Fake Speech"
        nonisolated let executionLocation: ExecutionLocation
        nonisolated let supportedMode: TranscriptionMode = .batch
        nonisolated let supportsLanguageSelection = true
        nonisolated let supportsTranslation: Bool
        private let reply: String
        private let delay: Duration?
        private(set) var cancelCount = 0
        private(set) var lastOptions: SpeechRecognitionOptions?

        init(reply: String = "Hello there", delay: Duration? = .milliseconds(5), location: ExecutionLocation = .nativeOS, translates: Bool = false) {
            self.reply = reply
            self.delay = delay
            self.executionLocation = location
            self.supportsTranslation = translates
            self.providerID = location == .cloud ? .openAI : .appleSpeech
        }

        func isAvailable() async -> Bool { true }
        func cancelTranscription() { cancelCount += 1 }

        func transcribe(audioURL: URL, options: SpeechRecognitionOptions, onProgress: @escaping @Sendable (Double, String?) -> Void) async throws -> TranscriptionResult {
            lastOptions = options
            onProgress(0.5, "Hello")
            try await Task.sleep(for: delay ?? .seconds(60))
            return TranscriptionResult(
                text: reply,
                segments: [TranscriptionSegment(startSeconds: 0, endSeconds: 2, text: reply)],
                detectedLanguage: "en",
                hasReliableTimestamps: true,
                providerID: providerID,
                providerName: displayName,
                modelName: options.modelID,
                metrics: SpeechRecognitionMetrics(audioDurationSeconds: 2, transcriptionDurationSeconds: 0.5, segmentCount: 1)
            )
        }
    }

    @MainActor
    private func makeTranscriber(_ provider: FakeSpeechProvider, localOnly: Bool = false) throws -> TranscribeViewModel {
        let viewModel = TranscribeViewModel(
            resourceScheduler: MultimodalResourceScheduler(logger: LogStore()),
            usageService: UsageAccountingService(database: try SQLiteDatabase(path: ":memory:")),
            isLocalOnly: { localOnly }
        )
        viewModel.speechProvider = { provider }
        viewModel.speechOptions = { SpeechRecognitionOptions(modelID: "fake") }
        return viewModel
    }

    @MainActor
    private func wait(until condition: () -> Bool) async throws {
        for _ in 0..<600 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
        #expect(condition())
    }

    private let audio = URL(fileURLWithPath: "/nonexistent/interview.m4a")

    // MARK: Voice

    @Test("The orb offers the action that fits each voice state")
    func voiceStageActions() {
        func action(_ state: VoiceSessionState, model: String? = "gemma3:4b", muted: Bool = false) -> VoiceStage.Action {
            VoiceStage(state: state, modelName: model, isMuted: muted, stopsOnSilence: false).action
        }
        #expect(action(.idle) == .talk)
        #expect(action(.recording) == .send)
        // The microphone must never open while a reply is on its way.
        for state in [VoiceSessionState.transcribing, .preparingInference, .generating] { #expect(action(state) == .stop) }
        #expect(action(.speaking) == .talk)
        #expect(action(.speaking, muted: true) == .stop)
        #expect(action(.requestingPermission) == .none)
        #expect(action(.idle, muted: true) == .none)
        #expect(action(.completed, model: nil) == .none)
        #expect(action(.failed(message: "x")) == .talk)
    }

    @Test("Voice shows the last spoken turn, and never a typed one")
    func lastVoiceTurn() {
        let chat = UUID()
        let spoken = ChatMessage(conversationID: chat, role: .user, content: "Hi", contentParts: [
            .text("Hi"),
            .transcription(TranscriptionContentPart(text: "Hi", language: "en", audioDurationSeconds: 1, realTimeFactor: 0.2, providerName: "Apple"))
        ])
        let typed = ChatMessage(conversationID: chat, role: .user, content: "Typed", contentParts: [.text("Typed")])
        let reply = ChatMessage(conversationID: chat, role: .assistant, content: "Hello")
        #expect(VoiceStage.lastTurn(in: [typed, reply]).isEmpty)
        #expect(VoiceStage.lastTurn(in: [spoken]).map(\.id) == [spoken.id])
        #expect(VoiceStage.lastTurn(in: [spoken, reply, typed]).map(\.id) == [spoken.id, reply.id])
    }

    @Test("Voice names every place a turn is sent to")
    func voiceRoute() {
        let cloud = ModelDescriptor(id: ModelID(providerID: .anthropic, modelName: "c"), providerName: "Anthropic", providerKind: .anthropic, executionLocation: .cloud, installStatus: .cloudAvailable)
        #expect(VoiceRoute.labels(engine: .apple, model: nil).map(\.text) == ["Stays on this Mac"])
        #expect(VoiceRoute.labels(engine: .openAI, model: cloud).map(\.text) == ["Sends audio to OpenAI", "Sends text to Anthropic"])
        #expect(VoiceRoute.labels(engine: .apple, model: cloud).allSatisfy { !$0.isLocal })
    }

    @Test("Switching speech engine also picks a model that engine understands")
    func engineModels() {
        #expect(SpeechEngine.apple.modelID(current: "ggml-base", installedWhisperModels: []) == "apple-on-device")
        #expect(SpeechEngine.openAI.modelID(current: "ggml-base", installedWhisperModels: ["ggml-base"]) == "whisper-1")
        #expect(SpeechEngine.whisper.modelID(current: "ggml-small", installedWhisperModels: ["ggml-base", "ggml-small"]) == "ggml-small")
        #expect(SpeechEngine.whisper.modelID(current: "apple-on-device", installedWhisperModels: ["ggml-base"]) == "ggml-base")
    }

    @Test("The ring shows levels newest first, fills with progress and stays still with Reduce Motion")
    func voiceRing() {
        var levels = Array(repeating: 0.0, count: VoiceOrb.levelCount)
        levels[0] = 1
        let ring = VoiceRing.lengths(for: .levels(levels), reduceMotion: false)
        #expect(ring.count == VoiceRing.barCount)
        #expect(ring[0] == 1 && ring[1] == VoiceRing.restLength)
        #expect(ring[5] == ring[VoiceRing.barCount - 5])
        #expect(Set(VoiceRing.lengths(for: .levels(levels), reduceMotion: true)).count == 1)
        #expect(VoiceRing.lengths(for: .progress(0.5), reduceMotion: false).filter { $0 > 0 }.count == VoiceRing.barCount / 2)
        #expect(VoiceRing.lengths(for: .rest, reduceMotion: false).allSatisfy { $0 == 0 })
    }

    // MARK: Transcribe

    @MainActor
    @Test("A transcript arrives, tracks edits and says which exports include them")
    func transcribe() async throws {
        let viewModel = try makeTranscriber(FakeSpeechProvider())
        viewModel.open(audio)
        viewModel.translateToEnglish = true
        viewModel.start()
        #expect(viewModel.isTranscribing)
        try await wait { !viewModel.isTranscribing }
        let result = try #require(viewModel.result)
        #expect(viewModel.text == "Hello there" && !viewModel.hasEdits)
        viewModel.text += "!"
        #expect(viewModel.hasEdits)
        #expect(TranscriptExportFormat.allCases.filter { $0.includesEdits(to: result) } == [.txt])
        viewModel.open(URL(fileURLWithPath: "/nonexistent/other.wav"))
        #expect(viewModel.result == nil && viewModel.text.isEmpty)
    }

    @MainActor
    @Test("Translation is requested only from an engine that supports it")
    func translation() async throws {
        for supported in [true, false] {
            let provider = FakeSpeechProvider(translates: supported)
            let viewModel = try makeTranscriber(provider)
            viewModel.open(audio)
            viewModel.translateToEnglish = true
            viewModel.start()
            try await wait { !viewModel.isTranscribing }
            #expect(await provider.lastOptions?.translateToEnglish == supported)
        }
    }

    @MainActor
    @Test("Stopping frees the engine, and a stopped run never replaces the next one")
    func cancelTranscription() async throws {
        let slow = FakeSpeechProvider(delay: nil)
        let viewModel = try makeTranscriber(slow)
        viewModel.open(audio)
        viewModel.start()
        try await wait { viewModel.progressNote == "Hello" }
        viewModel.cancel()
        #expect(!viewModel.isTranscribing && viewModel.progressNote == nil && viewModel.errorMessage == nil)

        viewModel.speechProvider = { FakeSpeechProvider(reply: "Second") }
        viewModel.start()
        try await wait { !viewModel.isTranscribing }
        #expect(viewModel.text == "Second" && viewModel.errorMessage == nil)
        #expect(await slow.cancelCount == 1)
    }

    @MainActor
    @Test("Local-Only Mode and quitting both refuse to start, and unknown files are rejected")
    func refusals() async throws {
        let cloud = FakeSpeechProvider(location: .cloud)
        let blocked = try makeTranscriber(cloud, localOnly: true)
        blocked.open(audio)
        blocked.start()
        #expect(!blocked.isTranscribing && blocked.errorMessage != nil)
        #expect(await cloud.lastOptions == nil)

        let quitting = try makeTranscriber(FakeSpeechProvider(delay: nil))
        quitting.open(audio)
        quitting.start()
        quitting.isShuttingDown = true
        quitting.stopForShutdown()
        #expect(!quitting.isTranscribing)
        quitting.start()
        #expect(!quitting.isTranscribing && quitting.errorMessage != nil)

        quitting.open(URL(fileURLWithPath: "/nonexistent/notes.pdf"))
        #expect(quitting.audioURL == audio)
    }

    @Test("Search and the playing segment follow the transcript")
    func segments() {
        let segments = [
            TranscriptionSegment(startSeconds: 0, endSeconds: 2, text: "Café opening"),
            TranscriptionSegment(startSeconds: 3, endSeconds: 5, text: "Closing time")
        ]
        #expect(TranscriptSearch.matches(segments, query: " cafe ").count == 1)
        #expect(TranscriptSearch.matches(segments, query: "").count == 2)
        #expect(TranscriptSearch.current(in: segments, at: 0) == nil)
        #expect(TranscriptSearch.current(in: segments, at: 2.5) == nil)
        #expect(TranscriptSearch.current(in: segments, at: 3) == segments[1].id)
        #expect(SynoraFormatter.clock(3723) == "1:02:03" && SynoraFormatter.clock(7.9) == "0:07" && SynoraFormatter.clock(.nan) == "0:00")
    }

    // MARK: Compare

    @Test("Compare judges only speed, and only when both sides have a value")
    func comparisonRows() throws {
        let fast = InferenceMetrics(timeToFirstTokenSeconds: 0.2, totalDurationSeconds: 3, tokensPerSecond: 60, usage: TokenUsage(inputTokens: 1, outputTokens: 90))
        let slow = InferenceMetrics(timeToFirstTokenSeconds: 0.9, totalDurationSeconds: 5, tokensPerSecond: 20)
        let rows = ComparisonMetric.rows(left: fast, right: slow)
        #expect(rows.first { $0.name == "Speed" }?.better == .left)
        #expect(rows.first { $0.name == "First token" }?.better == .left)
        #expect(rows.first { $0.name == "Total time" }?.better == nil)
        #expect(rows.first { $0.name == "Length" }?.right == nil)
        #expect(!rows.contains { $0.name == "Cost" })
        #expect(ComparisonMetric.rows(left: fast, right: nil).allSatisfy { $0.better == nil })
        #expect(ComparisonMetric.rows(left: fast, right: fast).allSatisfy { $0.better == nil })
        #expect(ComparisonMetric.rows(left: nil, right: nil).isEmpty)
    }

    @MainActor
    @Test("A stopped comparison keeps its text, and cannot write into the next run")
    func comparisonRuns() async throws {
        let suiteName = "dev.synora.tests.compare.runs"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let registry = ProviderRegistry()
        let http = MockHTTPClient(streamHandler: { request in
            let body = request.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let word = body.contains("second question") ? "new" : "old"
            let lines = (1...40).map { #"{"message":{"role":"assistant","content":"\#(word) "},"done":\#($0 == 40)}"# + "\n" }
            return HTTPStreamResponse(statusCode: 200, headers: [:], chunks: makeChunkStream(lines, delayMilliseconds: 5))
        })
        let ollama = OllamaProvider(httpClient: http)
        await registry.register(inference: ollama, catalog: ollama)
        let viewModel = CompareViewModel(
            providerRegistry: registry,
            sessionTracker: InferenceSessionTracker(),
            usageService: UsageAccountingService(database: try SQLiteDatabase(path: ":memory:")),
            preferences: PreferencesStore(defaults: defaults)
        )
        let models = ["a", "b"].map { ModelDescriptor(id: ModelID(providerID: .ollama, modelName: $0), providerName: "Ollama", providerKind: .ollama, executionLocation: .local, installStatus: .installed) }
        viewModel.updateAvailableModels(models)

        viewModel.promptText = "first question"
        viewModel.requestComparisonRun()
        try await wait { !viewModel.left.content.isEmpty && !viewModel.right.content.isEmpty }
        viewModel.stopAll()
        #expect(viewModel.left.status == .cancelled && viewModel.left.content.contains("old"))
        #expect(viewModel.left.resultModelID == models[0].id)

        viewModel.promptText = "second question"
        viewModel.requestComparisonRun()
        try await wait { !viewModel.isAnyGenerating }
        for side in [viewModel.left, viewModel.right] {
            #expect(side.status == .completed)
            #expect(side.content == String(repeating: "new ", count: 40))
        }
    }
}
