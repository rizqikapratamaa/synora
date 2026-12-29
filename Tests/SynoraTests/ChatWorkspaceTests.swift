import Foundation
import Observation
import Testing
@testable import SynoraCore

@Suite("Chat workspace: streaming, scrolling and model selector")
struct ChatWorkspaceTests {
    private func model(_ name: String, cloud: Bool = false, reasoning: Bool = false) -> ModelDescriptor {
        ModelDescriptor(
            id: ModelID(providerID: cloud ? .anthropic : .ollama, modelName: name),
            providerName: cloud ? "Anthropic" : "Ollama (Local)",
            providerKind: cloud ? .anthropic : .ollama,
            executionLocation: cloud ? .cloud : .local,
            installStatus: cloud ? .cloudAvailable : .installed,
            capabilities: ModelCapabilities(supportsReasoning: reasoning)
        )
    }

    @MainActor
    private func makeViewModel(chunks: Int, delay: Int, test: String = #function) async throws -> (ChatViewModel, ConversationRepository) {
        let suiteName = "dev.synora.tests.chat.\(test.prefix { $0 != "(" })"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let database = try SQLiteDatabase(path: ":memory:")
        let logStore = LogStore()
        let registry = ProviderRegistry()
        let http = MockHTTPClient(streamHandler: { _ in
            let lines = (1...chunks).map { #"{"message":{"role":"assistant","content":"word\#($0) "},"done":\#($0 == chunks)}"# + "\n" }
            return HTTPStreamResponse(statusCode: 200, headers: [:], chunks: makeChunkStream(lines, delayMilliseconds: delay))
        })
        let ollama = OllamaProvider(httpClient: http, logger: logStore)
        await registry.register(inference: ollama, catalog: ollama)
        let repository = ConversationRepository(database: database)
        let viewModel = ChatViewModel(
            conversationRepository: repository,
            providerRegistry: registry,
            contextManager: ContextManager(),
            sessionTracker: InferenceSessionTracker(),
            usageService: UsageAccountingService(database: database),
            modelRouter: ModelRouter(),
            preferences: PreferencesStore(defaults: defaults),
            logStore: logStore
        )
        viewModel.updateAvailableModels([model("gemma3:4b")])
        return (viewModel, repository)
    }

    @MainActor
    private func wait(until condition: () -> Bool) async throws {
        for _ in 0..<600 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
        #expect(condition())
    }

    // MARK: Streaming

    @Test("Streamed text leaves the conversation untouched until the reply ends")
    @MainActor func streamingIsIsolated() async throws {
        final class Flag: @unchecked Sendable { var changed = false }
        let (viewModel, repository) = try await makeViewModel(chunks: 12, delay: 40)
        viewModel.composerText = "Hi"
        viewModel.sendCurrentComposer()
        try await wait { viewModel.streamingReply?.content.isEmpty == false }

        let flag = Flag()
        withObservationTracking { _ = viewModel.activeConversation } onChange: { flag.changed = true }
        let before = try #require(viewModel.streamingReply?.content)
        try await wait { (viewModel.streamingReply?.content.count ?? 0) > before.count }
        #expect(!flag.changed)
        #expect(viewModel.activeConversation.messages.last?.content.isEmpty == true)

        // Saving or exporting in the middle still includes the partial text.
        #expect(viewModel.activeConversationSnapshot.messages.last?.content.hasPrefix("word1 ") == true)
        #expect(viewModel.exportActiveConversationMarkdown().contains("word1 "))

        try await wait { !viewModel.isGenerating }
        let expected = (1...12).map { "word\($0) " }.joined()
        #expect(viewModel.streamingReply == nil)
        #expect(viewModel.activeConversation.messages.last?.content == expected)
        #expect(viewModel.activeConversation.messages.last?.completionStatus == .completed)
        try await wait { viewModel.conversations.first?.messages.last?.content == expected }
        #expect(try await repository.listConversations().first?.messages.last?.content == expected)
    }

    @Test("Quitting in the middle of a reply saves the partial text as stopped")
    @MainActor func shutdownKeepsPartialText() async throws {
        let (viewModel, repository) = try await makeViewModel(chunks: 200, delay: 20)
        viewModel.composerText = "Hi"
        viewModel.sendCurrentComposer()
        try await wait { viewModel.streamingReply?.content.isEmpty == false }
        await viewModel.cancelAndFlushForShutdown()
        let saved = try #require(try await repository.listConversations().first?.messages.last)
        #expect(saved.content.hasPrefix("word1 "))
        #expect(saved.completionStatus == .cancelled)
        #expect(viewModel.streamingReply == nil)
    }

    // MARK: Scrolling

    @Test("The transcript follows a growing reply until the reader scrolls up")
    @MainActor func followState() {
        let state = TranscriptFollowState()
        #expect(state.contentMoved(contentHeight: 1_000, distanceFromEnd: 0))
        // Layout alone never stops following, even when it moves the content far from the end.
        #expect(state.contentMoved(contentHeight: 1_300, distanceFromEnd: 300))
        #expect(!state.contentMoved(contentHeight: 1_150, distanceFromEnd: 180))
        #expect(state.isFollowing)
        // The reader scrolls up: more text must not pull them back.
        state.readerScrolled(distanceFromEnd: 100)
        #expect(!state.isFollowing)
        #expect(state.contentMoved(contentHeight: 1_400, distanceFromEnd: 350))
        #expect(!state.contentMoved(contentHeight: 1_400, distanceFromEnd: 0))
        #expect(!state.isFollowing)
        // Back near the end: follow again.
        state.readerScrolled(distanceFromEnd: 10)
        #expect(state.isFollowing)
    }

    // MARK: Model selector

    @Test("Each model appears once, in the first group that fits")
    func pickerGroups() {
        let models = [model("a"), model("b"), model("c"), model("d", cloud: true)]
        let sections = ModelPickerIndex.sections(
            models: models, localOnlyMode: false,
            favorites: [models[1].id.canonicalKey],
            recents: [models[3].id.canonicalKey, models[1].id.canonicalKey, models[0].id.canonicalKey]
        )
        #expect(sections.map(\.title) == ["Favorites", "Recent", "On this Mac"])
        #expect(sections.map { $0.models.map(\.displayName) } == [["b"], ["d", "a"], ["c"]])
    }

    @Test("Search and filters combine, and Local-Only Mode always hides cloud models")
    func pickerFilters() {
        let models = [model("gemma"), model("qwen", reasoning: true), model("sample-cloud", cloud: true, reasoning: true)]
        func names(_ query: String = "", _ location: ModelLocationFilter = .all, reasoning: Bool = false, localOnly: Bool = false) -> [String] {
            ModelPickerIndex.sections(models: models, query: query, location: location, reasoningOnly: reasoning, localOnlyMode: localOnly)
                .flatMap(\.models).map(\.displayName)
        }
        #expect(names() == ["gemma", "qwen", "sample-cloud"])
        #expect(names("ollama QWEN") == ["qwen"])
        #expect(names(reasoning: true) == ["qwen", "sample-cloud"])
        #expect(names("", .cloud) == ["sample-cloud"])
        #expect(names("", .local) == ["gemma", "qwen"])
        #expect(names(localOnly: true) == ["gemma", "qwen"])
        #expect(names("", .cloud, localOnly: true).isEmpty)
    }

    // MARK: Small rules

    @Test("An unknown provider is never described as local")
    func locationOfPastReplies() {
        #expect(ChatLocation(providerID: .mlx, models: []).isLocal)
        #expect(!ChatLocation(providerID: .anthropic, models: []).isLocal)
        let unknown = ChatLocation(providerID: ProviderID("my-server"), models: [])
        #expect(!unknown.isLocal)
        #expect(unknown.name == "my-server")
    }

    @Test("PDF page ranges stay inside the document")
    func pageRanges() {
        #expect(PageRange.parse("1-3, 5", pageCount: 10) == [1, 2, 3, 5])
        #expect(PageRange.parse("8-99", pageCount: 10) == [8, 9, 10])
        #expect(PageRange.parse("3-1, x, 0, 11", pageCount: 10) == [1])
        #expect(PageRange.parse("2,2,1", pageCount: 10) == [1, 2])
    }
}
