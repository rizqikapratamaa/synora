import Foundation

/// Native Anthropic Messages API adapter supporting SSE streaming and `thinking_delta` blocks.
public final class AnthropicProvider: InferenceProvider, ModelCatalogProvider, Sendable {
    public let providerID: ProviderID
    public let kind: ProviderKind = .anthropic
    public let displayName: String
    public let executionLocation: ExecutionLocation = .cloud
    public let capabilities: ProviderCapabilities = .anthropic

    private let configuration: ProviderConfiguration
    private let credentialStore: any CredentialStore
    private let httpClient: any HTTPClientProtocol
    private let logger: LogStore?
    private let apiVersion = "2023-06-01"

    public init(
        configuration: ProviderConfiguration,
        credentialStore: any CredentialStore,
        httpClient: any HTTPClientProtocol,
        logger: LogStore? = nil
    ) {
        self.configuration = configuration
        self.providerID = configuration.id
        self.displayName = configuration.displayName
        self.credentialStore = credentialStore
        self.httpClient = httpClient
        self.logger = logger
    }

    private func validatedBaseURL() throws -> URL {
        do {
            return try InputValidator.validateEndpointURL(configuration.baseURL, allowLoopbackHTTP: false)
        } catch {
            throw InferenceError.invalidEndpoint(error.localizedDescription)
        }
    }

    private func loadKey() async throws -> String {
        guard let key = try? await credentialStore.loadAPIKey(for: providerID), !key.isEmpty else {
            throw InferenceError.missingCredentials(providerName: displayName)
        }
        return key
    }

    public func checkHealth() async -> ProviderConnectionStatus {
        guard configuration.isEnabled else { return .unconfigured }
        guard await credentialStore.hasAPIKey(for: providerID) else { return .unconfigured }
        do {
            let models = try await fetchModels()
            return .connected(detail: "\(models.count) models")
        } catch let err as InferenceError {
            return .disconnected(reason: err.localizedDescription)
        } catch {
            return .disconnected(reason: error.localizedDescription)
        }
    }

    public func fetchModels() async throws -> [ModelDescriptor] {
        let baseURL = try validatedBaseURL()
        let key = try await loadKey()
        var req = URLRequest(url: baseURL.appendingPathComponent("models"))
        req.httpMethod = "GET"
        req.timeoutInterval = 15
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue(apiVersion, forHTTPHeaderField: "anthropic-version")

        let response = try await httpClient.data(for: req)
        guard (200...299).contains(response.statusCode) else {
            throw URLSessionHTTPClient.mapHTTPError(
                statusCode: response.statusCode,
                headers: response.headers,
                body: response.body,
                providerName: displayName
            )
        }
        let decoded = try JSONDecoder().decode(AnthropicModelListResponse.self, from: response.body)
        var models = decoded.data.map { item in
            ModelDescriptor(
                id: ModelID(providerID: providerID, modelName: item.id),
                displayName: item.displayName ?? item.id,
                providerName: displayName,
                providerKind: .anthropic,
                executionLocation: .cloud,
                installStatus: .cloudAvailable,
                isAvailable: true,
                capabilities: ModelCapabilities(
                    inputModalities: [.text, .vision],
                    outputModalities: [.text],
                    supportsStreaming: true,
                    supportsReasoning: item.id.contains("3-7") || item.id.contains("sonnet-4") || item.id.contains("opus-4"),
                    supportsToolCalling: true
                )
            )
        }
        let existing = Set(models.map { $0.id.modelName })
        for custom in configuration.customModelIDs where !custom.isEmpty && !existing.contains(custom) {
            models.append(ModelDescriptor(
                id: ModelID(providerID: providerID, modelName: custom),
                displayName: custom,
                providerName: displayName,
                providerKind: .anthropic,
                executionLocation: .cloud,
                installStatus: .cloudAvailable,
                isAvailable: true,
                capabilities: ModelCapabilities(supportsStreaming: true, supportsReasoning: true, supportsToolCalling: true)
            ))
        }
        return models
    }

    public func stream(request: InferenceRequest) -> AsyncThrowingStream<InferenceEvent, Error> {
        let client = self.httpClient
        let logger = self.logger
        let providerName = self.displayName

        return AsyncThrowingStream { continuation in
            let task = Task {
                let startClock = ContinuousClock.now
                var firstTokenClock: ContinuousClock.Instant?
                continuation.yield(.started(requestID: request.requestID))

                do {
                    let baseURL = try self.validatedBaseURL()
                    let key = try await self.loadKey()
                    let url = baseURL.appendingPathComponent("messages")

                    let sysPrompt = request.settings.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                    let messages = request.messages
                        .filter { $0.role != .system }
                        .map { msg -> AnthropicMessageDTO in
                            if msg.attachments.isEmpty {
                                return AnthropicMessageDTO(role: msg.role.rawValue, content: .text(msg.content))
                            }
                            var blocks: [AnthropicContentBlock] = msg.attachments.map {
                                .image(mediaType: $0.mimeType, base64Data: $0.base64Data)
                            }
                            blocks.append(.text(msg.content))
                            return AnthropicMessageDTO(role: msg.role.rawValue, content: .blocks(blocks))
                        }

                    let payload = AnthropicMessagesRequest(
                        model: request.modelID.modelName,
                        maxTokens: request.settings.maxTokens ?? 4096,
                        system: sysPrompt.isEmpty ? nil : sysPrompt,
                        messages: messages,
                        temperature: request.settings.temperature,
                        topP: request.settings.topP,
                        topK: request.settings.topK,
                        stream: true
                    )

                    var urlReq = URLRequest(url: url)
                    urlReq.httpMethod = "POST"
                    urlReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    urlReq.setValue(key, forHTTPHeaderField: "x-api-key")
                    urlReq.setValue(self.apiVersion, forHTTPHeaderField: "anthropic-version")
                    urlReq.httpBody = try JSONEncoder().encode(payload)

                    let response = try await client.stream(for: urlReq)
                    guard (200...299).contains(response.statusCode) else {
                        var errBody = Data()
                        for try await chunk in response.chunks { errBody.append(chunk) }
                        throw URLSessionHTTPClient.mapHTTPError(
                            statusCode: response.statusCode,
                            headers: response.headers,
                            body: errBody,
                            providerName: providerName
                        )
                    }

                    var sseParser = SSEParser()
                    let decoder = JSONDecoder()
                    var inputTokens: Int?
                    var outputTokens: Int?
                    var cachedTokens: Int?

                    func handleEvent(_ sse: SSEEvent) throws {
                        guard let data = sse.data.data(using: .utf8), !sse.data.isEmpty else { return }
                        let evt = try decoder.decode(AnthropicStreamEnvelope.self, from: data)
                        switch evt.type {
                        case "message_start":
                            if let usage = evt.message?.usage {
                                inputTokens = usage.inputTokens
                                cachedTokens = usage.cacheReadInputTokens
                            }
                        case "content_block_delta":
                            if evt.delta?.type == "thinking_delta", let thinking = evt.delta?.thinking, !thinking.isEmpty {
                                if firstTokenClock == nil { firstTokenClock = ContinuousClock.now }
                                continuation.yield(.reasoningDelta(thinking))
                            } else if evt.delta?.type == "text_delta", let text = evt.delta?.text, !text.isEmpty {
                                if firstTokenClock == nil { firstTokenClock = ContinuousClock.now }
                                continuation.yield(.textDelta(text))
                            }
                        case "message_delta":
                            if let out = evt.usage?.outputTokens {
                                outputTokens = out
                            }
                        case "error":
                            throw InferenceError.httpError(
                                statusCode: 500,
                                message: evt.error?.message ?? "Anthropic stream error"
                            )
                        default:
                            break
                        }
                    }

                    for try await dataChunk in response.chunks {
                        try Task.checkCancellation()
                        for evt in sseParser.append(dataChunk) {
                            try handleEvent(evt)
                        }
                    }
                    for evt in sseParser.flush() {
                        try handleEvent(evt)
                    }

                    let usage: TokenUsage? = (inputTokens != nil || outputTokens != nil)
                        ? TokenUsage(
                            inputTokens: inputTokens,
                            outputTokens: outputTokens,
                            cachedTokens: cachedTokens,
                            provenance: .providerReported
                        )
                        : nil
                    if let usage { continuation.yield(.usage(usage)) }

                    let elapsed = Self.seconds(from: startClock.duration(to: .now))
                    let ttft = firstTokenClock.map { Self.seconds(from: startClock.duration(to: $0)) }
                    let genDuration = firstTokenClock.map { Self.seconds(from: $0.duration(to: .now)) }
                    var tps: Double?
                    var tpsProv: MetadataProvenance = .unavailable
                    if let out = outputTokens, out > 0, let gen = genDuration, gen > 0.05 {
                        tps = Double(out) / gen
                        tpsProv = .estimated
                    }

                    continuation.yield(.completed(metrics: InferenceMetrics(
                        timeToFirstTokenSeconds: ttft,
                        totalDurationSeconds: elapsed,
                        generationDurationSeconds: genDuration,
                        tokensPerSecond: tps,
                        throughputProvenance: tpsProv,
                        usage: usage,
                        configuredContextLength: request.settings.contextLength
                    )))
                    continuation.finish()
                } catch is CancellationError {
                    continuation.yield(.cancelled)
                    continuation.finish(throwing: InferenceError.cancelled)
                } catch let error as InferenceError {
                    if error == .cancelled {
                        continuation.yield(.cancelled)
                    } else {
                        await logger?.log(.error, category: .inference, "\(providerName) inference failed: \(error.localizedDescription)")
                    }
                    continuation.finish(throwing: error)
                } catch {
                    await logger?.log(.error, category: .inference, "\(providerName) inference failed: \(error.localizedDescription)")
                    continuation.finish(throwing: InferenceError.decodingError(detail: error.localizedDescription))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func seconds(from duration: Duration) -> Double {
        let (sec, atto) = duration.components
        return Double(sec) + Double(atto) / 1e18
    }
}

// MARK: - Anthropic Wire DTOs

private struct AnthropicModelListResponse: Codable {
    let data: [AnthropicModelItem]
}

private struct AnthropicModelItem: Codable {
    let id: String
    let displayName: String?
    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
    }
}

private struct AnthropicMessagesRequest: Encodable {
    let model: String
    let maxTokens: Int
    let system: String?
    let messages: [AnthropicMessageDTO]
    let temperature: Double?
    let topP: Double?
    let topK: Int?
    let stream: Bool

    enum CodingKeys: String, CodingKey {
        case model, system, messages, temperature, stream
        case maxTokens = "max_tokens"
        case topP = "top_p"
        case topK = "top_k"
    }
}

private struct AnthropicMessageDTO: Encodable {
    let role: String
    let content: AnthropicMessageContent
}

private enum AnthropicMessageContent: Encodable {
    case text(String)
    case blocks([AnthropicContentBlock])

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .text(let s): try container.encode(s)
        case .blocks(let b): try container.encode(b)
        }
    }
}

private enum AnthropicContentBlock: Encodable {
    case text(String)
    case image(mediaType: String, base64Data: String)

    private struct TextBlock: Encodable {
        let type = "text"
        let text: String
    }

    private struct ImageBlock: Encodable {
        let type = "image"
        let source: Source
        struct Source: Encodable {
            let type = "base64"
            let mediaType: String
            let data: String
            enum CodingKeys: String, CodingKey {
                case type, data
                case mediaType = "media_type"
            }
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .text(let t): try container.encode(TextBlock(text: t))
        case .image(let mime, let data): try container.encode(ImageBlock(source: .init(mediaType: mime, data: data)))
        }
    }
}

private struct AnthropicStreamEnvelope: Codable {
    let type: String
    let message: MessageStart?
    let delta: ContentDelta?
    let usage: Usage?
    let error: ErrorPayload?

    struct MessageStart: Codable { let usage: Usage? }
    struct ContentDelta: Codable {
        let type: String?
        let text: String?
        let thinking: String?
    }
    struct Usage: Codable {
        let inputTokens: Int?
        let outputTokens: Int?
        let cacheReadInputTokens: Int?
        enum CodingKeys: String, CodingKey {
            case inputTokens = "input_tokens"
            case outputTokens = "output_tokens"
            case cacheReadInputTokens = "cache_read_input_tokens"
        }
    }
    struct ErrorPayload: Codable { let message: String? }
}
