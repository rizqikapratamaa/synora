import Foundation
import Testing
@testable import SynoraCore

@Suite("Inference & Unified Streaming")
struct InferenceStreamingTests {
    @Test("NDJSON StreamLineParser handles split JSON chunks across arbitrary byte boundaries")
    func partialChunkBuffering() {
        var parser = StreamLineParser()
        let part1 = Data(#"{"message":{"con"#.utf8)
        let part2 = Data(#"tent":"Hello"},"done":false}"#.utf8) + Data([0x0A]) + Data(#"{"done":true}"#.utf8)
        #expect(parser.append(part1).isEmpty)
        let lines = parser.append(part2)
        #expect(lines == [#"{"message":{"content":"Hello"},"done":false}"#])
        #expect(parser.flush() == #"{"done":true}"#)
    }

    @Test("Ollama streaming normalizes thinking deltas, text deltas, and nanosecond metrics")
    func ollamaStreamingAndThinking() async throws {
        let chunks = [
            #"{"model":"qwen3:8b","message":{"role":"assistant","content":"","thinking":"Step 1: "},"done":false}"# + "\n",
            #"{"model":"qwen3:8b","message":{"role":"assistant","content":"Answer: "},"done":false}"# + "\n",
            #"{"model":"qwen3:8b","message":{"role":"assistant","content":"42"},"done":true,"total_duration":2000000000,"load_duration":500000000,"prompt_eval_count":20,"prompt_eval_duration":250000000,"eval_count":40,"eval_duration":1000000000}"# + "\n"
        ]
        // Split deliberately in the middle of JSON lines to test chunk resilience
        let joined = chunks.joined()
        let mid = joined.index(joined.startIndex, offsetBy: joined.count / 2)
        let splitChunks = [String(joined[..<mid]), String(joined[mid...])]

        let http = MockHTTPClient(streamHandler: { _ in
            HTTPStreamResponse(statusCode: 200, headers: [:], chunks: makeChunkStream(splitChunks))
        })

        let provider = OllamaProvider(httpClient: http)
        let req = InferenceRequest(
            modelID: ModelID(providerID: .ollama, modelName: "qwen3:8b"),
            messages: [InferenceMessage(role: .user, content: "What is 6*7?")],
            settings: GenerationSettings(thinkingMode: .enabled)
        )

        var reasoning = ""
        var text = ""
        var completedMetrics: InferenceMetrics?

        for try await event in provider.stream(request: req) {
            switch event {
            case .reasoningDelta(let r): reasoning += r
            case .textDelta(let t): text += t
            case .completed(let m): completedMetrics = m
            default: break
            }
        }

        #expect(reasoning == "Step 1: ")
        #expect(text == "Answer: 42")
        #expect(completedMetrics?.usage?.inputTokens == 20)
        #expect(completedMetrics?.usage?.outputTokens == 40)
        #expect(completedMetrics?.tokensPerSecond == 40.0)
        #expect(completedMetrics?.throughputProvenance == .runtimeReported)
        #expect(completedMetrics?.modelLoadDurationSeconds == 0.5)
    }

    @Test("OpenAI-compatible SSE adapter parses deltas, usage, and maps 401/429 errors")
    func openAISSEAndErrors() async throws {
        let sse = [
            "data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"Plan\"}}]}\n\n",
            "data: {\"choices\":[{\"delta\":{\"content\":\"Hi there\"}}]}\n\n",
            "data: {\"choices\":[],\"usage\":{\"prompt_tokens\":12,\"completion_tokens\":8,\"prompt_tokens_details\":{\"cached_tokens\":4}}}\n\n",
            "data: [DONE]\n\n"
        ]
        let http = MockHTTPClient(streamHandler: { req in
            #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test-secret-12345")
            return HTTPStreamResponse(statusCode: 200, headers: [:], chunks: makeChunkStream(sse))
        })
        let store = InMemoryCredentialStore(initial: [.openAI: "sk-test-secret-12345"])
        let cfg = ProviderConfiguration(id: .openAI, kind: .openAI, displayName: "OpenAI", baseURL: "https://api.openai.com/v1", isEnabled: true)
        let provider = OpenAICompatibleProvider(configuration: cfg, credentialStore: store, httpClient: http)

        let req = InferenceRequest(
            modelID: ModelID(providerID: .openAI, modelName: "gpt-4o-mini"),
            messages: [InferenceMessage(role: .user, content: "Hi")],
            settings: GenerationSettings()
        )

        var text = ""
        var reasoning = ""
        var usage: TokenUsage?
        for try await event in provider.stream(request: req) {
            switch event {
            case .textDelta(let t): text += t
            case .reasoningDelta(let r): reasoning += r
            case .usage(let u): usage = u
            default: break
            }
        }
        #expect(reasoning == "Plan")
        #expect(text == "Hi there")
        #expect(usage?.inputTokens == 12)
        #expect(usage?.outputTokens == 8)
        #expect(usage?.cachedTokens == 4)

        // Test 429 rate-limit mapping
        await http.setStreamHandler { _ in
            HTTPStreamResponse(statusCode: 429, headers: ["retry-after": "30"], chunks: makeChunkStream(["rate limit"]))
        }
        await #expect(throws: InferenceError.rateLimited(providerName: "OpenAI", retryAfterSeconds: 30)) {
            for try await _ in provider.stream(request: req) {}
        }

        // Test 401 auth failure mapping
        await http.setStreamHandler { _ in
            HTTPStreamResponse(statusCode: 401, headers: [:], chunks: makeChunkStream(["invalid key"]))
        }
        await #expect(throws: InferenceError.authenticationFailed(providerName: "OpenAI", detail: "invalid key")) {
            for try await _ in provider.stream(request: req) {}
        }
    }

    @Test("Anthropic SSE adapter parses thinking_delta, text_delta, and token usage")
    func anthropicStreaming() async throws {
        let sse = [
            "event: message_start\ndata: {\"type\":\"message_start\",\"message\":{\"usage\":{\"input_tokens\":50,\"cache_read_input_tokens\":10}}}\n\n",
            "event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"delta\":{\"type\":\"thinking_delta\",\"thinking\":\"Analyzing\"}}\n\n",
            "event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"Hello from Claude\"}}\n\n",
            "event: message_delta\ndata: {\"type\":\"message_delta\",\"usage\":{\"output_tokens\":15}}\n\n"
        ]
        let http = MockHTTPClient(streamHandler: { req in
            #expect(req.value(forHTTPHeaderField: "x-api-key") == "sk-ant-test-key")
            return HTTPStreamResponse(statusCode: 200, headers: [:], chunks: makeChunkStream(sse))
        })
        let store = InMemoryCredentialStore(initial: [.anthropic: "sk-ant-test-key"])
        let cfg = ProviderConfiguration(id: .anthropic, kind: .anthropic, displayName: "Anthropic", baseURL: "https://api.anthropic.com/v1", isEnabled: true)
        let provider = AnthropicProvider(configuration: cfg, credentialStore: store, httpClient: http)

        let req = InferenceRequest(
            modelID: ModelID(providerID: .anthropic, modelName: "claude-sonnet-4"),
            messages: [InferenceMessage(role: .user, content: "Hello")],
            settings: GenerationSettings()
        )
        var text = ""
        var reasoning = ""
        var usage: TokenUsage?
        for try await event in provider.stream(request: req) {
            switch event {
            case .textDelta(let t): text += t
            case .reasoningDelta(let r): reasoning += r
            case .usage(let u): usage = u
            default: break
            }
        }
        #expect(reasoning == "Analyzing")
        #expect(text == "Hello from Claude")
        #expect(usage?.inputTokens == 50)
        #expect(usage?.outputTokens == 15)
        #expect(usage?.cachedTokens == 10)
    }

    @Test("Gemini SSE adapter parses thought parts, text parts, and usageMetadata")
    func geminiStreaming() async throws {
        let sse = [
            "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"Thinking...\",\"thought\":true},{\"text\":\"Gemini reply\"}]}}],\"usageMetadata\":{\"promptTokenCount\":30,\"candidatesTokenCount\":18,\"thoughtsTokenCount\":6}}\n\n"
        ]
        let http = MockHTTPClient(streamHandler: { req in
            #expect(req.value(forHTTPHeaderField: "x-goog-api-key") == "AIzaTestKey1234567890")
            return HTTPStreamResponse(statusCode: 200, headers: [:], chunks: makeChunkStream(sse))
        })
        let store = InMemoryCredentialStore(initial: [.gemini: "AIzaTestKey1234567890"])
        let cfg = ProviderConfiguration(id: .gemini, kind: .gemini, displayName: "Google Gemini", baseURL: "https://generativelanguage.googleapis.com/v1beta", isEnabled: true)
        let provider = GeminiProvider(configuration: cfg, credentialStore: store, httpClient: http)

        let req = InferenceRequest(
            modelID: ModelID(providerID: .gemini, modelName: "gemini-2.5-flash"),
            messages: [InferenceMessage(role: .user, content: "Hi")],
            settings: GenerationSettings()
        )
        var text = ""
        var reasoning = ""
        var usage: TokenUsage?
        for try await event in provider.stream(request: req) {
            switch event {
            case .textDelta(let t): text += t
            case .reasoningDelta(let r): reasoning += r
            case .usage(let u): usage = u
            default: break
            }
        }
        #expect(reasoning == "Thinking...")
        #expect(text == "Gemini reply")
        #expect(usage?.inputTokens == 30)
        #expect(usage?.outputTokens == 18)
        #expect(usage?.reasoningTokens == 6)
    }
}
