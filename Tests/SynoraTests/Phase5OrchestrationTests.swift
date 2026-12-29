import Foundation
import Testing
@testable import SynoraCore

@Suite("Phase 5 — Multi-Runtime, Multimodal, Local RAG, Tools & MCP")
struct Phase5OrchestrationTests {
    @Test("LocalOpenAIRuntimeManager discovers, launches with structured args, and stops llama.cpp and MLX safely")
    func llamaCppAndMLXRuntimeManagers() async throws {
        final class Flag: @unchecked Sendable { var healthy = false }
        let flag = Flag()
        let http = MockHTTPClient(dataHandler: { req in
            if flag.healthy && req.url?.path.hasSuffix("/models") == true {
                return HTTPDataResponse(statusCode: 200, headers: [:], body: Data(#"{"data":[{"id":"local-gguf"}]}"#.utf8))
            }
            throw InferenceError.networkUnavailable(detail: "offline")
        })
        let launcher = MockProcessLauncher()
        launcher.onLaunchSideEffect = { flag.healthy = true }

        // llama.cpp
        let llamaCfg = LocalOpenAIRuntimeConfig(
            kind: .llamaCpp,
            host: "127.0.0.1",
            port: 8080,
            modelPathOrID: "/Models/qwen2.5-7b.Q4_K_M.gguf",
            contextLength: 4096
        )
        let llamaMgr = LocalOpenAIRuntimeManager(
            config: llamaCfg,
            fileChecker: MockExecutableChecker(executables: ["/opt/homebrew/bin/llama-server"]),
            processLauncher: launcher,
            httpClient: http,
            logger: LogStore()
        )
        let llamaState = try await llamaMgr.start()
        #expect(llamaState == .running(ownership: .managedBySynora, pid: 5150, version: nil))
        #expect(launcher.lastLaunchedPath == "/opt/homebrew/bin/llama-server")
        #expect(launcher.lastLaunchedArguments == ["--host", "127.0.0.1", "--port", "8080", "--model", "/Models/qwen2.5-7b.Q4_K_M.gguf", "--ctx-size", "4096"])

        flag.healthy = false
        let stopped = try await llamaMgr.stop()
        #expect(stopped == .stopped)

        // MLX external attach-only mode refuses silent stop
        flag.healthy = true
        let mlxMgr = LocalOpenAIRuntimeManager(
            config: LocalOpenAIRuntimeConfig(kind: .mlx, modelPathOrID: "mlx-community/Qwen2.5-7B-Instruct-4bit"),
            fileChecker: MockExecutableChecker(executables: ["/opt/homebrew/bin/mlx_lm.server"]),
            processLauncher: launcher,
            httpClient: http,
            logger: LogStore()
        )
        let mlxAttached = try await mlxMgr.start()
        #expect(mlxAttached == .running(ownership: .externalAttachOnly, pid: nil, version: nil))
        await #expect(throws: RuntimeManagerError.cannotStopExternalRuntime) {
            _ = try await mlxMgr.stop()
        }
    }

    @Test("Multimodal image attachments encode natively across Ollama, OpenAI, Anthropic, and Gemini and persist in SQLite v4")
    func multimodalEncodingAndPersistence() async throws {
        let attachment = MessageAttachment(
            fileName: "diagram.png",
            mimeType: "image/png",
            byteCount: 16,
            base64Data: "iVBORw0KGgoAAAANSUhEUg=="
        )
        let msg = InferenceMessage(role: .user, content: "Describe this image", attachments: [attachment])

        // 1. Ollama encodes `images: [...]`
        let ollamaHTTP = MockHTTPClient(streamHandler: { req in
            let body = String(data: req.httpBody ?? Data(), encoding: .utf8) ?? ""
            #expect(body.contains(#""images":["iVBORw0KGgoAAAANSUhEUg=="]"#))
            return HTTPStreamResponse(statusCode: 200, headers: [:], chunks: makeChunkStream([#"{"message":{"role":"assistant","content":"Seen"},"done":true}"# + "\n"]))
        })
        let ollama = OllamaProvider(httpClient: ollamaHTTP)
        for try await _ in ollama.stream(request: InferenceRequest(modelID: ModelID(providerID: .ollama, modelName: "gemma3:4b"), messages: [msg], settings: GenerationSettings())) {}

        // 2. OpenAI encodes `image_url` data URI
        let openAIHTTP = MockHTTPClient(streamHandler: { req in
            let body = String(data: req.httpBody ?? Data(), encoding: .utf8) ?? ""
            #expect(body.contains("image_url"))
            #expect(body.contains("data:image/png;base64,iVBORw0KGgoAAAANSUhEUg==") || body.contains(#"data:image\/png;base64,iVBORw0KGgoAAAANSUhEUg=="#))
            return HTTPStreamResponse(statusCode: 200, headers: [:], chunks: makeChunkStream(["data: [DONE]\n\n"]))
        })
        let store = InMemoryCredentialStore(initial: [.openAI: "sk-test", .anthropic: "sk-ant-test", .gemini: "AIzaTest"])
        let openAI = OpenAICompatibleProvider(configuration: ProviderConfiguration(id: .openAI, kind: .openAI, displayName: "OpenAI", baseURL: "https://api.openai.com/v1"), credentialStore: store, httpClient: openAIHTTP)
        for try await _ in openAI.stream(request: InferenceRequest(modelID: ModelID(providerID: .openAI, modelName: "gpt-4o"), messages: [msg], settings: GenerationSettings())) {}

        // 3. Anthropic encodes base64 image block
        let anthHTTP = MockHTTPClient(streamHandler: { req in
            let body = String(data: req.httpBody ?? Data(), encoding: .utf8) ?? ""
            #expect(body.contains(#""media_type":"image\/png""#) || body.contains(#""media_type":"image/png""#))
            #expect(body.contains("iVBORw0KGgoAAAANSUhEUg=="))
            return HTTPStreamResponse(statusCode: 200, headers: [:], chunks: makeChunkStream([]))
        })
        let anth = AnthropicProvider(configuration: ProviderConfiguration(id: .anthropic, kind: .anthropic, displayName: "Anthropic", baseURL: "https://api.anthropic.com/v1"), credentialStore: store, httpClient: anthHTTP)
        for try await _ in anth.stream(request: InferenceRequest(modelID: ModelID(providerID: .anthropic, modelName: "claude-sonnet-4"), messages: [msg], settings: GenerationSettings())) {}

        // 4. Gemini encodes `inlineData`
        let gemHTTP = MockHTTPClient(streamHandler: { req in
            let body = String(data: req.httpBody ?? Data(), encoding: .utf8) ?? ""
            #expect(body.contains("inlineData"))
            #expect(body.contains("iVBORw0KGgoAAAANSUhEUg=="))
            return HTTPStreamResponse(statusCode: 200, headers: [:], chunks: makeChunkStream([]))
        })
        let gem = GeminiProvider(configuration: ProviderConfiguration(id: .gemini, kind: .gemini, displayName: "Gemini", baseURL: "https://generativelanguage.googleapis.com/v1beta"), credentialStore: store, httpClient: gemHTTP)
        for try await _ in gem.stream(request: InferenceRequest(modelID: ModelID(providerID: .gemini, modelName: "gemini-2.5-flash"), messages: [msg], settings: GenerationSettings())) {}

        // 5. SQLite v4 persists and restores message attachments
        let db = try SQLiteDatabase(path: ":memory:")
        #expect(try await db.schemaVersion() == SQLiteDatabase.currentSchemaVersion)
        let repo = ConversationRepository(database: db)
        let convoID = UUID()
        let savedMsg = ChatMessage(conversationID: convoID, role: .user, content: "Check photo", attachments: [attachment])
        try await repo.saveConversation(Conversation(id: convoID, title: "Vision", messages: [savedMsg]))
        let fetched = try await repo.fetchConversation(id: convoID)
        #expect(fetched?.messages.first?.attachments.count == 1)
        #expect(fetched?.messages.first?.attachments.first?.fileName == "diagram.png")
    }

    @Test("LocalKnowledgeBaseService supports offline BM25 retrieval and Ollama /api/embed vector cosine search")
    func localRAGBM25AndEmbeddings() async throws {
        let db = try SQLiteDatabase(path: ":memory:")
        let http = MockHTTPClient(dataHandler: { req in
            if req.url?.path == "/api/embed" {
                let body = String(data: req.httpBody ?? Data(), encoding: .utf8) ?? ""
                // Return distinct deterministic embeddings for query vs chunks
                if body.contains("unified memory") {
                    return HTTPDataResponse(statusCode: 200, headers: [:], body: Data(#"{"embeddings":[[1.0, 0.0]]}"#.utf8))
                } else {
                    return HTTPDataResponse(statusCode: 200, headers: [:], body: Data(#"{"embeddings":[[0.0, 1.0]]}"#.utf8))
                }
            }
            return HTTPDataResponse(statusCode: 404, headers: [:], body: Data())
        })
        let ollama = OllamaProvider(httpClient: http)
        let kb = LocalKnowledgeBaseService(database: db, ollamaProvider: ollama, logger: LogStore())

        // 1. Offline BM25 ingestion & retrieval (no embedding model)
        let doc1 = try await kb.ingestText(
            title: "architecture.md",
            text: "Synora uses Apple Silicon unified memory and SQLite WAL journaling for offline local conversations."
        )
        let doc2 = try await kb.ingestText(
            title: "cooking.md",
            text: "Boil pasta in salted water for nine minutes and add basil pesto."
        )
        #expect(doc1.chunkCount == 1)
        #expect(doc2.chunkCount == 1)

        let bm25Hits = try await kb.search(query: "SQLite unified memory", topK: 2)
        #expect(bm25Hits.first?.documentTitle == "architecture.md")
        #expect(bm25Hits.first?.method == .lexicalBM25)

        // 2. Vector retrieval via Ollama /api/embed
        _ = try await kb.ingestText(
            title: "metal-guide.md",
            text: "Apple Silicon unified memory enables zero-copy Metal acceleration.",
            embeddingModel: "nomic-embed-text"
        )
        let vecHits = try await kb.search(query: "unified memory", topK: 2, embeddingModel: "nomic-embed-text")
        #expect(vecHits.first?.documentTitle == "metal-guide.md")
        #expect(vecHits.first?.method == .vectorOllama)
    }

    @Test("ToolPermissionEngine enforces ADR-0023 approvals, directory sandboxing, sensitive path blocking, and auditing")
    func toolPermissionBoundaries() async throws {
        let db = try SQLiteDatabase(path: ":memory:")
        let logStore = LogStore()
        let monitor = SystemResourceMonitor()
        let kb = LocalKnowledgeBaseService(database: db, ollamaProvider: OllamaProvider(httpClient: MockHTTPClient()), logger: logStore)

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("synora-tool-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let safeFile = tempDir.appendingPathComponent("notes.txt")
        try "Safe text with sk-proj-secret1234567890".write(to: safeFile, atomically: true, encoding: .utf8)
        let envFile = tempDir.appendingPathComponent(".env")
        try "OPENAI_API_KEY=secret".write(to: envFile, atomically: true, encoding: .utf8)

        let engine = ToolPermissionEngine(
            allowedReadDirectories: [tempDir.path],
            resourceMonitor: monitor,
            knowledgeBase: kb,
            logger: logStore
        )

        // 1. Sensitive path (.env) MUST be blocked even inside an authorized directory
        await #expect(throws: ToolPermissionError.self) {
            _ = try await engine.validateReadableFilePath(envFile.path)
        }

        // 2. Path outside authorized directory MUST be blocked
        await #expect(throws: ToolPermissionError.self) {
            _ = try await engine.validateReadableFilePath("/etc/hosts")
        }

        // 3. Explicit approval workflow executes safe read-only file tool and redacts secrets
        let req = await engine.submitRequest(
            toolName: "synora_read_file",
            source: "Built-in",
            scope: .readOnlyFile(directoryPath: tempDir.path),
            arguments: ["path": safeFile.path]
        )
        #expect(req.status == .pendingApproval)

        let executed = try await engine.approveAndExecuteBuiltIn(requestID: req.id)
        #expect(executed.status == .executed)
        #expect(executed.outputSummary?.contains("Safe text") == true)
        #expect(executed.outputSummary?.contains("sk-proj-secret") == false)
        #expect((await engine.currentAuditTrail()).count == 1)

        // 4. Denial workflow logs denied status without executing
        let denyReq = await engine.submitRequest(
            toolName: "synora_system_snapshot",
            source: "Built-in",
            scope: .systemTelemetryRead,
            arguments: [:]
        )
        await engine.denyRequest(id: denyReq.id)
        #expect((await engine.currentAuditTrail()).first?.status == .denied)
    }

    @Test("MCPJSONRPCCodec encodes/decodes protocol frames and MCPStdioClient scrubs secrets from child env")
    func mcpProtocolAndScrubbedEnv() throws {
        let initData = try MCPJSONRPCCodec.encodeInitialize(requestID: 1)
        #expect(String(data: initData, encoding: .utf8)?.contains(#""method":"initialize""#) == true)

        let listResponse = Data(#"{"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"git_status","description":"Read git status"}]}}"#.utf8)
        let tools = try MCPJSONRPCCodec.decodeToolsList(from: listResponse, serverID: "s1", serverName: "Git MCP")
        #expect(tools.count == 1)
        #expect(tools[0].name == "git_status")

        let callResponse = Data(#"{"jsonrpc":"2.0","id":3,"result":{"content":[{"type":"text","text":"Clean tree Bearer sk-proj-abc1234567890xyz"}]}}"#.utf8)
        let output = try MCPJSONRPCCodec.decodeToolCallResult(from: callResponse)
        #expect(output.contains("Clean tree"))
        #expect(!output.contains("sk-proj-abc"))

        let env = MCPStdioClient.scrubbedEnvironment()
        #expect(env["OPENAI_API_KEY"] == nil)
        #expect(env["ANTHROPIC_API_KEY"] == nil)
    }
}
