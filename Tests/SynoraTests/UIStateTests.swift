import Foundation
import Testing
@testable import SynoraCore

@Suite("UI & ChatViewModel State Transitions")
@MainActor
struct UIStateTests {
    private func makeTestSuiteDefaults() -> PreferencesStore {
        let suiteName = "dev.synora.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return PreferencesStore(defaults: defaults)
    }

    @Test("ChatViewModel streams local response, persists to SQLite, and records session & usage")
    func chatStreamingAndPersistence() async throws {
        let db = try SQLiteDatabase(path: ":memory:")
        let prefs = makeTestSuiteDefaults()
        let logStore = LogStore()
        let registry = ProviderRegistry()
        let http = MockHTTPClient(streamHandler: { _ in
            let ndjson = [
                #"{"message":{"role":"assistant","content":"Hello "},"done":false}"# + "\n",
                #"{"message":{"role":"assistant","content":"Synora!"},"done":true,"prompt_eval_count":10,"eval_count":5,"eval_duration":500000000,"total_duration":700000000}"# + "\n"
            ]
            return HTTPStreamResponse(statusCode: 200, headers: [:], chunks: makeChunkStream(ndjson))
        })

        let ollama = OllamaProvider(httpClient: http, logger: logStore)
        await registry.register(inference: ollama, catalog: ollama)

        let repo = ConversationRepository(database: db)
        let tracker = InferenceSessionTracker()
        let usage = UsageAccountingService(database: db)

        let vm = ChatViewModel(
            conversationRepository: repo,
            providerRegistry: registry,
            contextManager: ContextManager(),
            sessionTracker: tracker,
            usageService: usage,
            modelRouter: ModelRouter(),
            preferences: prefs,
            logStore: logStore
        )

        let localModel = ModelDescriptor(
            id: ModelID(providerID: .ollama, modelName: "llama3.2:3b"),
            providerName: "Ollama (Local)",
            providerKind: .ollama,
            executionLocation: .local,
            installStatus: .installed
        )
        vm.updateAvailableModels([localModel])
        vm.composerText = "Say hi"
        vm.sendCurrentComposer()

        // Wait for async streaming task to finish
        for _ in 0..<50 {
            if !vm.isGenerating && vm.activeConversation.messages.count == 2 && vm.activeConversation.messages[1].completionStatus == .completed {
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }

        #expect(vm.activeConversation.messages.count == 2)
        #expect(vm.activeConversation.messages[1].content == "Hello Synora!")
        #expect(vm.activeConversation.messages[1].metrics?.tokensPerSecond == 10.0)

        let saved = try await repo.listConversations()
        #expect(saved.count == 1)
        let history = await tracker.historicalSessions()
        #expect(history.count == 1)
        #expect(history[0].status == .completed)
    }

    @Test("Temporary conversations are never persisted to SQLite")
    func temporaryConversationNotPersisted() async throws {
        let db = try SQLiteDatabase(path: ":memory:")
        let prefs = makeTestSuiteDefaults()
        let logStore = LogStore()
        let registry = ProviderRegistry()
        let http = MockHTTPClient(streamHandler: { _ in
            HTTPStreamResponse(statusCode: 200, headers: [:], chunks: makeChunkStream([
                #"{"message":{"role":"assistant","content":"Ephemeral reply"},"done":true}"# + "\n"
            ]))
        })
        let ollama = OllamaProvider(httpClient: http, logger: logStore)
        await registry.register(inference: ollama, catalog: ollama)

        let repo = ConversationRepository(database: db)
        let vm = ChatViewModel(
            conversationRepository: repo,
            providerRegistry: registry,
            contextManager: ContextManager(),
            sessionTracker: InferenceSessionTracker(),
            usageService: UsageAccountingService(database: db),
            modelRouter: ModelRouter(),
            preferences: prefs,
            logStore: logStore
        )

        let model = ModelDescriptor(id: ModelID(providerID: .ollama, modelName: "llama3.2:3b"), providerName: "Ollama", providerKind: .ollama, executionLocation: .local, installStatus: .installed)
        vm.updateAvailableModels([model])
        vm.startNewConversation(temporary: true)
        vm.composerText = "Secret scratchpad"
        vm.sendCurrentComposer()

        for _ in 0..<40 {
            if !vm.isGenerating && vm.activeConversation.messages.count == 2 && vm.activeConversation.messages[1].completionStatus == .completed {
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }

        #expect(vm.activeConversation.messages.count == 2)
        #expect((try await repo.listConversations()).isEmpty)
    }

    @Test("Switching a local conversation to a cloud model triggers confirmation modal before transfer")
    func localToCloudConfirmationGate() async throws {
        let db = try SQLiteDatabase(path: ":memory:")
        let prefs = makeTestSuiteDefaults()
        let vm = ChatViewModel(
            conversationRepository: ConversationRepository(database: db),
            providerRegistry: ProviderRegistry(),
            contextManager: ContextManager(),
            sessionTracker: InferenceSessionTracker(),
            usageService: UsageAccountingService(database: db),
            modelRouter: ModelRouter(),
            preferences: prefs,
            logStore: LogStore()
        )

        let localModel = ModelDescriptor(id: ModelID(providerID: .ollama, modelName: "qwen2.5:7b"), providerName: "Ollama", providerKind: .ollama, executionLocation: .local, installStatus: .installed)
        let cloudModel = ModelDescriptor(id: ModelID(providerID: .openAI, modelName: "gpt-4o"), providerName: "OpenAI", providerKind: .openAI, executionLocation: .cloud, installStatus: .cloudAvailable)
        vm.updateAvailableModels([localModel, cloudModel])
        vm.activeConversation.messages = [ChatMessage(conversationID: vm.activeConversation.id, role: .user, content: "Local private message")]

        vm.requestModelSelection(cloudModel)
        #expect(vm.pendingCloudTransfer != nil)
        #expect(vm.activeConversation.selectedModelID == localModel.id) // Did NOT switch silently

        vm.confirmPendingCloudTransfer()
        #expect(vm.pendingCloudTransfer == nil)
        #expect(vm.activeConversation.selectedModelID == cloudModel.id)
        #expect(vm.activeConversation.privacyClassification == .cloudAuthorized)
    }

    @Test("MarkdownBlockParser parses headings, lists, blockquotes, tables, and code blocks safely")
    func markdownParsing() {
        let md = """
        # Heading
        - Item 1
        - Item 2
        > Quote line
        | ColA | ColB |
        | --- | --- |
        | 1 | 2 |
        ```swift
        let x = 1
        ```
        """
        let blocks = MarkdownBlockParser.parse(md)
        #expect(blocks.contains(.heading(level: 1, text: "Heading")))
        #expect(blocks.contains(.list(items: ["Item 1", "Item 2"], ordered: false)))
        #expect(blocks.contains(.blockquote("Quote line")))
        #expect(blocks.contains(.table(headers: ["ColA", "ColB"], rows: [["1", "2"]])))
        #expect(blocks.contains(.codeBlock(language: "swift", code: "let x = 1")))
    }

    @Test("Every prefix of a reply parses, so a half-arrived heading or a hashtag cannot freeze the app", .timeLimit(.minutes(1)))
    func markdownParserAlwaysFinishes() {
        #expect(MarkdownBlockParser.parse("##") == [.paragraph("##")])
        #expect(MarkdownBlockParser.parse("#swift is fun\nNext") == [.paragraph("#swift is fun\nNext")])
        #expect(MarkdownBlockParser.parse("Text\n## Title") == [.paragraph("Text"), .heading(level: 2, text: "Title")])
        #expect(MarkdownBlockParser.parse("####### Seven") == [.paragraph("####### Seven")])
        let reply = "Intro\n\n### Title\n#tag #1\n> quote\n>\n- a\n-\n* b\n1. one\n2.\n| a | b |\n|---|---|\n| 1 |\n|\n---\n```swift\n# note\n```\n#"
        for end in reply.indices { #expect(MarkdownBlockParser.parse(String(reply[..<end])).count < 30) }
    }

    @Test("Stopping active generation transitions assistant message to cancelled cleanly")
    func stopGenerationCancelsCleanly() async throws {
        let db = try SQLiteDatabase(path: ":memory:")
        let prefs = makeTestSuiteDefaults()
        let logStore = LogStore()
        let registry = ProviderRegistry()
        let http = MockHTTPClient(streamHandler: { _ in
            let slowChunks = [
                #"{"message":{"role":"assistant","content":"Part 1 "},"done":false}"# + "\n",
                #"{"message":{"role":"assistant","content":"Part 2 "},"done":false}"# + "\n",
                #"{"message":{"role":"assistant","content":"Part 3"},"done":true}"# + "\n"
            ]
            return HTTPStreamResponse(statusCode: 200, headers: [:], chunks: makeChunkStream(slowChunks, delayMilliseconds: 80))
        })
        let ollama = OllamaProvider(httpClient: http, logger: logStore)
        await registry.register(inference: ollama, catalog: ollama)

        let vm = ChatViewModel(
            conversationRepository: ConversationRepository(database: db),
            providerRegistry: registry,
            contextManager: ContextManager(),
            sessionTracker: InferenceSessionTracker(),
            usageService: UsageAccountingService(database: db),
            modelRouter: ModelRouter(),
            preferences: prefs,
            logStore: logStore
        )

        let model = ModelDescriptor(id: ModelID(providerID: .ollama, modelName: "llama3.2:3b"), providerName: "Ollama", providerKind: .ollama, executionLocation: .local, installStatus: .installed)
        vm.updateAvailableModels([model])
        vm.composerText = "Stream slowly"
        vm.sendCurrentComposer()

        // Wait until the reply is really streaming. A fixed delay is not enough on a busy machine.
        for _ in 0..<200 where vm.streamingReply?.content.isEmpty != false {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(vm.isGenerating)
        vm.stopGeneration()
        try await Task.sleep(for: .milliseconds(60))

        #expect(vm.isGenerating == false)
        #expect(vm.activeConversation.messages.last?.completionStatus == .cancelled)
        #expect(vm.activeConversation.messages.last?.content.hasPrefix("Part 1") == true)
        #expect(vm.streamingReply == nil)
    }

    @Test("AppContainer installs and uninstalls cloud providers and cleans up Keychain credentials")
    func cloudProviderInstallUninstallLifecycle() async throws {
        let db = try SQLiteDatabase(path: ":memory:")
        let prefs = makeTestSuiteDefaults()
        let keyStore = InMemoryCredentialStore()
        let http = MockHTTPClient(dataHandler: { _ in
            HTTPDataResponse(statusCode: 200, headers: [:], body: Data(#"{"data":[]}"#.utf8))
        })

        let container = AppContainer(
            database: db,
            preferences: prefs,
            credentialStore: keyStore,
            httpClient: http,
            processLauncher: MockProcessLauncher(),
            discovery: OllamaDiscovery(fileChecker: MockExecutableChecker(executables: []))
        )

        let openAI = container.providerConfigs.first { $0.id == .openAI }!
        #expect(openAI.isEnabled == false)

        try await container.installCloudProvider(openAI, apiKey: "sk-install-test-123456")
        #expect(container.providerConfigs.first { $0.id == .openAI }?.isEnabled == true)
        #expect(await keyStore.hasAPIKey(for: .openAI) == true)

        await container.uninstallCloudProvider(.openAI, removeKeychainCredential: true)
        #expect(container.providerConfigs.first { $0.id == .openAI }?.isEnabled == false)
        #expect(await keyStore.hasAPIKey(for: .openAI) == false)
    }
}
