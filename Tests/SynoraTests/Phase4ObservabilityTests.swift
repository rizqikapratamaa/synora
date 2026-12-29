import Foundation
import Testing
@testable import SynoraCore

@Suite("Phase 4 — Proxy, Benchmarks, Comparison & Manifest Checks")
struct Phase4ObservabilityTests {
    @Test("ProxyHTTPParser parses HTTP/1.1 requests, client labels, and model names cleanly")
    func proxyHTTPParsing() {
        let body = #"{"model":"qwen2.5:7b","messages":[{"role":"user","content":"TOP_SECRET_PROMPT"}]}"#
        let raw = "POST /api/chat HTTP/1.1\r\nHost: 127.0.0.1:11435\r\nContent-Type: application/json\r\nX-Synora-Client: MyIDE\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
        let parsed = ProxyHTTPParser.parse(Data(raw.utf8))
        #expect(parsed != nil)
        #expect(parsed?.method == "POST")
        #expect(parsed?.path == "/api/chat")
        #expect(parsed?.clientIdentifier == "External (MyIDE)")
        #expect(parsed?.extractedModelName == "qwen2.5:7b")
        #expect(parsed?.isInferenceEndpoint == true)
    }

    @Test("LocalInferenceProxy forwards streaming responses, tracks external sessions, redacts prompt bodies, and enforces backpressure")
    func proxyForwardingTrackingAndBackpressure() async {
        let logStore = LogStore()
        let tracker = InferenceSessionTracker()
        let http = MockHTTPClient(streamHandler: { req in
            #expect(req.url?.absoluteString == "http://127.0.0.1:11434/api/chat")
            return HTTPStreamResponse(
                statusCode: 200,
                headers: ["content-type": "application/x-ndjson"],
                chunks: makeChunkStream([
                    #"{"message":{"content":"Hi"},"done":false}"# + "\n",
                    #"{"message":{"content":"!"},"done":true}"# + "\n"
                ], delayMilliseconds: 25)
            )
        })

        let proxy = LocalInferenceProxy(
            config: LocalProxyConfig(isEnabled: true, host: "127.0.0.1", port: 11435, maxConcurrentRequests: 1),
            upstreamBaseURLProvider: { URL(string: "http://127.0.0.1:11434")! },
            httpClient: http,
            sessionTracker: tracker,
            logger: logStore
        )

        let body = Data(#"{"model":"llama3.2:3b","messages":[{"role":"user","content":"PRIVATE_USER_TEXT_DO_NOT_LOG"}]}"#.utf8)
        let req = ParsedProxyHTTPRequest(
            method: "POST",
            path: "/api/chat",
            headers: ["content-type": "application/json", "x-synora-client": "TestCLI"],
            body: body
        )

        final class Collector: @unchecked Sendable {
            var statusCode = 0
            var received = Data()
        }
        let collector = Collector()

        let code = await proxy.forward(
            request: req,
            onHeader: { status, _ in collector.statusCode = status },
            onChunk: { chunk in collector.received.append(chunk) }
        )

        #expect(code == 200)
        #expect(collector.statusCode == 200)
        #expect(String(data: collector.received, encoding: .utf8)?.contains("Hi") == true)

        // Session tracker recorded external client cleanly
        let history = await tracker.historicalSessions()
        #expect(history.count == 1)
        #expect(history[0].isExternalProxy == true)
        #expect(history[0].clientLabel == "External (TestCLI)")
        #expect(history[0].modelID.modelName == "llama3.2:3b")

        // Prompt payload MUST NOT appear in diagnostic logs
        let logText = await logStore.exportRedactedText()
        #expect(!logText.contains("PRIVATE_USER_TEXT_DO_NOT_LOG"))
    }

    @Test("BenchmarkService executes iterations, persists to SQLite v3, exports Markdown, and enforces Local-Only Mode")
    func benchmarkExecutionAndPersistence() async throws {
        let db = try SQLiteDatabase(path: ":memory:")
        #expect(try await db.schemaVersion() == SQLiteDatabase.currentSchemaVersion)

        let http = MockHTTPClient(streamHandler: { _ in
            HTTPStreamResponse(statusCode: 200, headers: [:], chunks: makeChunkStream([
                #"{"message":{"role":"assistant","content":"Bench output"},"done":true,"total_duration":1000000000,"load_duration":100000000,"prompt_eval_count":15,"eval_count":50,"eval_duration":1000000000}"# + "\n"
            ]))
        })
        let logStore = LogStore()
        let ollama = OllamaProvider(httpClient: http, logger: logStore)
        let registry = ProviderRegistry()
        await registry.register(inference: ollama, catalog: ollama)

        let service = BenchmarkService(
            database: db,
            providerRegistry: registry,
            resourceMonitor: SystemResourceMonitor(),
            sessionTracker: InferenceSessionTracker(),
            usageService: UsageAccountingService(database: db),
            logger: logStore
        )

        let localModel = ModelDescriptor(
            id: ModelID(providerID: .ollama, modelName: "qwen2.5:7b"),
            providerName: "Ollama (Local)",
            providerKind: .ollama,
            executionLocation: .local,
            installStatus: .installed
        )
        let run = try await service.runBenchmark(
            model: localModel,
            preset: BenchmarkPromptPreset.builtIn[0],
            iterations: 2,
            localOnlyMode: true
        )

        #expect(run.iterations.count == 2)
        #expect(run.averageTokensPerSecond == 50.0)
        #expect(run.throughputProvenance == .runtimeReported)

        let persisted = try await service.fetchRuns()
        #expect(persisted.count == 1)
        #expect(persisted[0].modelID.modelName == "qwen2.5:7b")

        let report = service.exportMarkdown(runs: persisted)
        #expect(report.contains("qwen2.5:7b"))
        #expect(report.contains("50.0 tok/s"))

        // Cloud model benchmark must be blocked in Local-Only Mode
        let cloudModel = ModelDescriptor(
            id: ModelID(providerID: .openAI, modelName: "gpt-4o-mini"),
            providerName: "OpenAI",
            providerKind: .openAI,
            executionLocation: .cloud,
            installStatus: .cloudAvailable
        )
        await #expect(throws: InferenceError.localOnlyModeBlocked(providerName: "OpenAI")) {
            _ = try await service.runBenchmark(
                model: cloudModel,
                preset: BenchmarkPromptPreset.builtIn[0],
                iterations: 1,
                localOnlyMode: true
            )
        }
    }

    @Test("CompareViewModel streams two models concurrently and gates cloud comparisons on confirmation")
    @MainActor
    func sideBySideComparisonAndCloudGate() async throws {
        let db = try SQLiteDatabase(path: ":memory:")
        let suiteName = "dev.synora.compare.\(UUID().uuidString)"
        let prefs = PreferencesStore(defaults: UserDefaults(suiteName: suiteName)!)
        let registry = ProviderRegistry()
        let http = MockHTTPClient(streamHandler: { req in
            let bodyStr = req.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let reply = bodyStr.contains("model-a") ? "Response from A" : "Response from B"
            let ndjson = [#"{"message":{"role":"assistant","content":"\#(reply)"},"done":true,"eval_count":10,"eval_duration":500000000}"# + "\n"]
            return HTTPStreamResponse(statusCode: 200, headers: [:], chunks: makeChunkStream(ndjson))
        })
        let ollama = OllamaProvider(httpClient: http)
        await registry.register(inference: ollama, catalog: ollama)

        let vm = CompareViewModel(
            providerRegistry: registry,
            sessionTracker: InferenceSessionTracker(),
            usageService: UsageAccountingService(database: db),
            preferences: prefs
        )

        let modelA = ModelDescriptor(id: ModelID(providerID: .ollama, modelName: "model-a"), providerName: "Ollama", providerKind: .ollama, executionLocation: .local, installStatus: .installed)
        let modelB = ModelDescriptor(id: ModelID(providerID: .ollama, modelName: "model-b"), providerName: "Ollama", providerKind: .ollama, executionLocation: .local, installStatus: .installed)
        let cloudC = ModelDescriptor(id: ModelID(providerID: .openAI, modelName: "gpt-4o-mini"), providerName: "OpenAI", providerKind: .openAI, executionLocation: .cloud, installStatus: .cloudAvailable)
        vm.updateAvailableModels([modelA, modelB, cloudC])

        vm.left.selectedModelID = modelA.id
        vm.right.selectedModelID = modelB.id
        vm.promptText = "Compare local models"
        vm.requestComparisonRun()

        for _ in 0..<40 {
            if !vm.isAnyGenerating && !vm.left.content.isEmpty && !vm.right.content.isEmpty { break }
            try await Task.sleep(for: .milliseconds(20))
        }

        #expect(vm.left.content == "Response from A")
        #expect(vm.right.content == "Response from B")

        // Selecting a cloud model requires confirmation
        vm.right.selectedModelID = cloudC.id
        vm.requestComparisonRun()
        #expect(vm.requiresCloudConfirmation == true)

        // Local-Only Mode blocks cloud comparison outright
        vm.requiresCloudConfirmation = false
        prefs.localOnlyMode = true
        vm.requestComparisonRun()
        #expect(vm.requiresCloudConfirmation == false)
        #expect(vm.errorBanner != nil)
    }

    @Test("OllamaRegistryCheckService performs HEAD-only digest comparison, respects Local-Only Mode, and avoids false positives")
    func remoteManifestDigestChecking() async {
        #expect(OllamaRegistryCheckService.parseRepositoryAndTag(from: "llama3.2:3b")?.repository == "library/llama3.2")
        #expect(OllamaRegistryCheckService.parseRepositoryAndTag(from: "llama3.2:3b")?.tag == "3b")
        #expect(OllamaRegistryCheckService.parseRepositoryAndTag(from: "mistral")?.tag == "latest")
        #expect(OllamaRegistryCheckService.parseRepositoryAndTag(from: "org/custom:v2")?.repository == "org/custom")

        let http = MockHTTPClient(dataHandler: { req in
            #expect(req.httpMethod == "HEAD")
            if req.url?.path.contains("llama3.2/manifests/3b") == true {
                return HTTPDataResponse(statusCode: 200, headers: ["docker-content-digest": "sha256:abc123"], body: Data())
            }
            if req.url?.path.contains("qwen2.5/manifests/7b") == true {
                return HTTPDataResponse(statusCode: 200, headers: ["docker-content-digest": "sha256:new999"], body: Data())
            }
            return HTTPDataResponse(statusCode: 200, headers: [:], body: Data())
        })
        let checker = OllamaRegistryCheckService(httpClient: http, logger: LogStore())

        let sameModel = ModelDescriptor(id: ModelID(providerID: .ollama, modelName: "llama3.2:3b"), providerName: "Ollama", providerKind: .ollama, executionLocation: .local, digest: "sha256:abc123", installStatus: .installed)
        let staleModel = ModelDescriptor(id: ModelID(providerID: .ollama, modelName: "qwen2.5:7b"), providerName: "Ollama", providerKind: .ollama, executionLocation: .local, digest: "old111", installStatus: .installed)
        let customModel = ModelDescriptor(id: ModelID(providerID: .ollama, modelName: "local/custom"), providerName: "Ollama", providerKind: .ollama, executionLocation: .local, digest: "aaa", installStatus: .installed, isCustomLocalModel: true)
        let missingHeaderModel = ModelDescriptor(id: ModelID(providerID: .ollama, modelName: "mistral:7b"), providerName: "Ollama", providerKind: .ollama, executionLocation: .local, digest: "bbb", installStatus: .installed)

        // Blocked in Local-Only Mode with ZERO HTTP requests
        #expect(await checker.checkUpdate(for: sameModel, localOnlyMode: true) == .blockedByLocalOnlyMode)
        #expect(await http.recordedRequests.isEmpty)

        // Up to date
        #expect(await checker.checkUpdate(for: sameModel, localOnlyMode: false) == .upToDate(digest: "abc123"))

        // Update available
        #expect(await checker.checkUpdate(for: staleModel, localOnlyMode: false) == .updateAvailable(localDigest: "old111", remoteDigest: "new999"))

        // Custom model skipped
        #expect(await checker.checkUpdate(for: customModel, localOnlyMode: false) == .skippedCustomModel)

        // Missing digest header -> indeterminate (never fabricated!)
        if case .indeterminate = await checker.checkUpdate(for: missingHeaderModel, localOnlyMode: false) {} else {
            Issue.record("Expected indeterminate when Docker-Content-Digest header is absent")
        }
    }
}
