import Foundation
import Testing
@testable import SynoraCore

@Suite("Model Management")
struct ModelManagementTests {
    @Test("Decodes /api/tags, /api/ps, and /api/show accurately")
    func decodeInstalledLoadedAndShow() async throws {
        let tagsJSON = """
        {
          "models": [
            {
              "name": "qwen2.5:7b",
              "model": "qwen2.5:7b",
              "modified_at": "2026-12-20T10:00:00Z",
              "size": 4683087332,
              "digest": "sha256:aaa111",
              "details": {
                "format": "gguf",
                "family": "qwen2",
                "parameter_size": "7.6B",
                "quantization_level": "Q4_K_M"
              }
            }
          ]
        }
        """
        let psJSON = """
        {
          "models": [
            {
              "name": "qwen2.5:7b",
              "model": "qwen2.5:7b",
              "size": 5200000000,
              "size_vram": 5200000000,
              "digest": "sha256:aaa111",
              "context_length": 4096,
              "expires_at": "2026-12-29T12:00:00Z"
            }
          ]
        }
        """
        let showJSON = """
        {
          "capabilities": ["completion", "tools"],
          "model_info": { "qwen2.context_length": 32768 }
        }
        """

        let http = MockHTTPClient(dataHandler: { req in
            switch req.url?.path {
            case "/api/tags":
                return HTTPDataResponse(statusCode: 200, headers: [:], body: Data(tagsJSON.utf8))
            case "/api/ps":
                return HTTPDataResponse(statusCode: 200, headers: [:], body: Data(psJSON.utf8))
            case "/api/show":
                return HTTPDataResponse(statusCode: 200, headers: [:], body: Data(showJSON.utf8))
            default:
                return HTTPDataResponse(statusCode: 404, headers: [:], body: Data())
            }
        })

        let provider = OllamaProvider(httpClient: http)
        let models = try await provider.fetchModels()
        #expect(models.count == 1)
        #expect(models[0].id.canonicalKey == "ollama-local::qwen2.5:7b")
        #expect(models[0].installStatus == .loaded)
        #expect(models[0].parameterSize == "7.6B")
        #expect(models[0].quantization == "Q4_K_M")
        #expect(models[0].contextCapacity == 4096)

        let show = try await provider.showModelDetails(name: "qwen2.5:7b")
        #expect(show.discoveredContextLength == 32768)
    }

    @Test("Refreshes model and compares pre/post digests without fabricating updates")
    func refreshDigestComparison() async {
        final class Counter: @unchecked Sendable { var tagCalls = 0 }
        let counter = Counter()

        let http = MockHTTPClient(
            dataHandler: { req in
                if req.url?.path == "/api/tags" {
                    counter.tagCalls += 1
                    let digest = counter.tagCalls == 1 ? "sha256:old111" : "sha256:new222"
                    let json = #"{"models":[{"name":"llama3.2:3b","digest":"\#(digest)","size":2000000000}]}"#
                    return HTTPDataResponse(statusCode: 200, headers: [:], body: Data(json.utf8))
                }
                return HTTPDataResponse(statusCode: 200, headers: [:], body: Data(#"{"models":[]}"#.utf8))
            },
            streamHandler: { req in
                #expect(req.url?.path == "/api/pull")
                let chunks = [
                    #"{"status":"pulling manifest"}"# + "\n",
                    #"{"status":"downloading","digest":"sha256:new222","total":1000,"completed":500}"# + "\n",
                    #"{"status":"success"}"# + "\n"
                ]
                return HTTPStreamResponse(statusCode: 200, headers: [:], chunks: makeChunkStream(chunks))
            }
        )

        let provider = OllamaProvider(httpClient: http)
        let registry = ProviderRegistry()
        await registry.register(inference: provider, catalog: provider)
        let service = ModelManagementService(ollamaProvider: provider, providerRegistry: registry, logger: LogStore())

        final class ProgressBox: @unchecked Sendable { var items: [ModelDownloadProgress] = [] }
        let box = ProgressBox()

        let outcome = await service.refreshLocalModel(name: "llama3.2:3b") { progress in
            box.items.append(progress)
        }

        #expect(outcome == .updated(previousDigest: "sha256:old111", newDigest: "sha256:new222"))
        #expect(box.items.count == 3)
        #expect(box.items[1].fractionCompleted == 0.5)
    }

    @Test("Batch refresh excludes custom models and models in active inference")
    func batchRefreshExclusions() async {
        let http = MockHTTPClient(
            dataHandler: { _ in
                HTTPDataResponse(statusCode: 200, headers: [:], body: Data(#"{"models":[{"name":"eligible:latest","digest":"sha256:same"}]}"#.utf8))
            },
            streamHandler: { _ in
                HTTPStreamResponse(statusCode: 200, headers: [:], chunks: makeChunkStream([#"{"status":"success"}"# + "\n"]))
            }
        )
        let provider = OllamaProvider(httpClient: http)
        let registry = ProviderRegistry()
        let service = ModelManagementService(ollamaProvider: provider, providerRegistry: registry, logger: LogStore())

        let models = [
            ModelDescriptor(id: ModelID(providerID: .ollama, modelName: "eligible:latest"), providerName: "Ollama", providerKind: .ollama, executionLocation: .local, installStatus: .installed, isCustomLocalModel: false),
            ModelDescriptor(id: ModelID(providerID: .ollama, modelName: "local/my-custom"), providerName: "Ollama", providerKind: .ollama, executionLocation: .local, installStatus: .installed, isCustomLocalModel: true),
            ModelDescriptor(id: ModelID(providerID: .ollama, modelName: "busy:7b"), providerName: "Ollama", providerKind: .ollama, executionLocation: .local, installStatus: .loaded, isCustomLocalModel: false)
        ]

        let results = await service.batchRefreshEligibleModels(models: models, activeModelNames: ["busy:7b"])
        #expect(results["eligible:latest"] == .upToDate(digest: "sha256:same"))
        if case .skipped = results["local/my-custom"] {} else { Issue.record("Expected custom model to be skipped") }
        if case .skipped = results["busy:7b"] {} else { Issue.record("Expected active model to be skipped") }
    }

    @Test("Supports pull stream cancellation cleanly")
    func pullCancellation() async {
        let http = MockHTTPClient(streamHandler: { _ in
            HTTPStreamResponse(
                statusCode: 200,
                headers: [:],
                chunks: makeChunkStream([
                    #"{"status":"downloading","total":1000,"completed":100}"# + "\n",
                    #"{"status":"downloading","total":1000,"completed":200}"# + "\n",
                    #"{"status":"downloading","total":1000,"completed":300}"# + "\n"
                ], delayMilliseconds: 40)
            )
        })
        let provider = OllamaProvider(httpClient: http)
        let task = Task {
            var count = 0
            for try await _ in provider.pullModel(name: "llama3.2:3b") {
                count += 1
                if count == 1 { break }
            }
            return count
        }
        let received = try? await task.value
        #expect(received == 1)
    }

    @Test("LocalModelCatalog filters by category/search, computes dynamic hardware fit, and matches installed tags")
    func localModelCatalogFilteringAndFit() {
        let codingModels = LocalModelCatalog.filter(category: .coding, searchQuery: "")
        #expect(!codingModels.isEmpty)
        #expect(codingModels.allSatisfy { $0.category == .coding })

        let reasoningHits = LocalModelCatalog.filter(category: .reasoning, searchQuery: "qwen3")
        #expect(reasoningHits.contains { $0.tag == "qwen3:8b" })

        let gb: UInt64 = 1_073_741_824
        let smallModel = LocalModelCatalog.curatedModels.first { $0.tag == "llama3.2:3b" }!
        let hugeModel = LocalModelCatalog.curatedModels.first { $0.tag == "qwen3:32b" }!

        if case .comfortable = smallModel.hardwareFit(totalUnifiedMemoryBytes: 16 * gb) {} else {
            Issue.record("Expected 3B model to fit comfortably in 16 GB")
        }
        if case .exceedsMemory = hugeModel.hardwareFit(totalUnifiedMemoryBytes: 16 * gb) {} else {
            Issue.record("Expected 32B model to exceed comfortable 16 GB fit")
        }
        if case .comfortable = hugeModel.hardwareFit(totalUnifiedMemoryBytes: 64 * gb) {} else {
            Issue.record("Expected 32B model to fit comfortably in 64 GB")
        }

        let installed = [
            ModelDescriptor(
                id: ModelID(providerID: .ollama, modelName: "qwen3:8b"),
                providerName: "Ollama",
                providerKind: .ollama,
                executionLocation: .local,
                installStatus: .installed
            )
        ]
        let qwen3Entry = LocalModelCatalog.curatedModels.first { $0.tag == "qwen3:8b" }!
        #expect(LocalModelCatalog.matchingInstalledModel(for: qwen3Entry, in: installed)?.id.modelName == "qwen3:8b")
        #expect(LocalModelCatalog.matchingInstalledModel(for: smallModel, in: installed) == nil)
    }
}
