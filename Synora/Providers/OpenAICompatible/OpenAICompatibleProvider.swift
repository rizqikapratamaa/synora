import Foundation

/// Unified SSE adapter for OpenAI, OpenRouter, and OpenAI-compatible custom endpoints.
public final class OpenAICompatibleProvider: InferenceProvider, ModelCatalogProvider, Sendable {
    public let providerID: ProviderID
    public let kind: ProviderKind
    public let displayName: String
    public let executionLocation: ExecutionLocation
    public let capabilities: ProviderCapabilities = .openAI

    private let configuration: ProviderConfiguration
    private let credentialStore: any CredentialStore
    private let httpClient: any HTTPClientProtocol
    private let logger: LogStore?

    public init(
        configuration: ProviderConfiguration,
        credentialStore: any CredentialStore,
        httpClient: any HTTPClientProtocol,
        logger: LogStore? = nil
    ) {
        self.configuration = configuration
        self.providerID = configuration.id
        self.kind = configuration.kind
        self.displayName = configuration.displayName
        self.executionLocation = configuration.executionLocation
        self.credentialStore = credentialStore
        self.httpClient = httpClient
        self.logger = logger
    }

    private func validatedBaseURL() throws -> URL {
        do {
            return try InputValidator.validateEndpointURL(
                configuration.baseURL,
                allowLoopbackHTTP: configuration.allowsInsecureLoopback || executionLocation == .local
            )
        } catch {
            throw InferenceError.invalidEndpoint(error.localizedDescription)
        }
    }

    private func applyAuth(to request: inout URLRequest) async throws {
        let key = try? await credentialStore.loadAPIKey(for: providerID)
        if let key, !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        } else if kind.requiresAPIKeyByDefault {
            throw InferenceError.missingCredentials(providerName: displayName)
        }
        if kind == .openRouter {
            request.setValue("Synora", forHTTPHeaderField: "X-Title")
        }
    }

    public func checkHealth() async -> ProviderConnectionStatus {
        guard configuration.isEnabled else { return .unconfigured }
        let hasKey = await credentialStore.hasAPIKey(for: providerID)
        if kind.requiresAPIKeyByDefault && !hasKey {
            return .unconfigured
        }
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
        var discovered: [ModelDescriptor] = []

        var req = URLRequest(url: baseURL.appendingPathComponent("models"))
        req.httpMethod = "GET"
        req.timeoutInterval = 15
        try await applyAuth(to: &req)

        if let response = try? await httpClient.data(for: req), (200...299).contains(response.statusCode) {
            if let list = try? JSONDecoder().decode(OpenAIModelListResponse.self, from: response.body) {
                discovered = list.data.map { item in
                    let pricing: ModelPricing? = item.pricing.flatMap { p in
                        guard let promptStr = p.prompt, let compStr = p.completion,
                              let promptPerToken = Decimal(string: promptStr),
                              let compPerToken = Decimal(string: compStr) else { return nil }
                        let million = Decimal(1_000_000)
                        return ModelPricing(
                            inputPerMillionUSD: promptPerToken * million,
                            outputPerMillionUSD: compPerToken * million,
                            effectiveDate: "Live catalog",
                            source: displayName,
                            provenance: .providerReported
                        )
                    }
                    return ModelDescriptor(
                        id: ModelID(providerID: providerID, modelName: item.id),
                        displayName: item.name ?? item.id,
                        providerName: displayName,
                        providerKind: kind,
                        executionLocation: executionLocation,
                        installStatus: executionLocation == .local ? .installed : .cloudAvailable,
                        isAvailable: true,
                        contextCapacity: item.contextLength,
                        contextCapacityProvenance: item.contextLength != nil ? .providerReported : .unavailable,
                        capabilities: ModelCapabilities(
                            inputModalities: (item.id.contains("4o") || item.id.contains("4.1") || item.id.contains("vision") || item.id.contains("gemini") || item.id.contains("claude")) ? [.text, .vision] : [.text],
                            outputModalities: [.text],
                            supportsStreaming: true,
                            supportsReasoning: item.id.contains("o1") || item.id.contains("o3") || item.id.contains("r1") || item.id.contains("thinking"),
                            supportsToolCalling: true,
                            supportsStructuredOutput: true
                        ),
                        pricing: pricing
                    )
                }
            }
        }

        // Merge manually configured custom model IDs without duplicating discovered entries
        let existingNames = Set(discovered.map { $0.id.modelName })
        for custom in configuration.customModelIDs where !custom.isEmpty && !existingNames.contains(custom) {
            discovered.append(ModelDescriptor(
                id: ModelID(providerID: providerID, modelName: custom),
                displayName: custom,
                providerName: displayName,
                providerKind: kind,
                executionLocation: executionLocation,
                installStatus: executionLocation == .local ? .installed : .cloudAvailable,
                isAvailable: true,
                capabilities: ModelCapabilities(supportsStreaming: true, supportsReasoning: true, supportsToolCalling: true)
            ))
        }

        return discovered.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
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
                    let url = baseURL.appendingPathComponent("chat/completions")

                    var apiMessages: [OpenAIChatMessage] = []
                    let trimmedSys = request.settings.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedSys.isEmpty {
                        apiMessages.append(OpenAIChatMessage(role: "system", content: .text(trimmedSys)))
                    }
                    for msg in request.messages {
                        if msg.attachments.isEmpty {
                            apiMessages.append(OpenAIChatMessage(role: msg.role.rawValue, content: .text(msg.content)))
                        } else {
                            var parts: [OpenAIContentPart] = [.text(msg.content)]
                            for att in msg.attachments {
                                parts.append(.imageURL("data:\(att.mimeType);base64,\(att.base64Data)"))
                            }
                            apiMessages.append(OpenAIChatMessage(role: msg.role.rawValue, content: .parts(parts)))
                        }
                    }

                    let payload = OpenAIChatCompletionRequest(
                        model: request.modelID.modelName,
                        messages: apiMessages,
                        stream: true,
                        streamOptions: OpenAIStreamOptions(includeUsage: true),
                        temperature: request.settings.temperature,
                        topP: request.settings.topP,
                        maxTokens: request.settings.maxTokens,
                        seed: request.settings.seed
                    )

                    var urlReq = URLRequest(url: url)
                    urlReq.httpMethod = "POST"
                    urlReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    try await self.applyAuth(to: &urlReq)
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
                    var finalUsage: TokenUsage?

                    func handleEvent(_ sse: SSEEvent) throws {
                        let trimmed = sse.data.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty, trimmed != "[DONE]" else { return }
                        guard let data = trimmed.data(using: .utf8) else { return }
                        let chunk = try decoder.decode(OpenAIChatCompletionChunk.self, from: data)

                        if let delta = chunk.choices?.first?.delta {
                            if let reasoning = delta.reasoningContent ?? delta.reasoning, !reasoning.isEmpty {
                                if firstTokenClock == nil { firstTokenClock = ContinuousClock.now }
                                continuation.yield(.reasoningDelta(reasoning))
                            }
                            if let text = delta.content, !text.isEmpty {
                                if firstTokenClock == nil { firstTokenClock = ContinuousClock.now }
                                continuation.yield(.textDelta(text))
                            }
                        }

                        if let usage = chunk.usage {
                            let normalized = TokenUsage(
                                inputTokens: usage.promptTokens,
                                outputTokens: usage.completionTokens,
                                cachedTokens: usage.promptTokensDetails?.cachedTokens,
                                reasoningTokens: usage.completionTokensDetails?.reasoningTokens,
                                provenance: .providerReported
                            )
                            finalUsage = normalized
                            continuation.yield(.usage(normalized))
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

                    let elapsed = Self.seconds(from: startClock.duration(to: .now))
                    let ttft = firstTokenClock.map { Self.seconds(from: startClock.duration(to: $0)) }
                    let genDuration = firstTokenClock.map { Self.seconds(from: $0.duration(to: .now)) }
                    var tps: Double?
                    var tpsProv: MetadataProvenance = .unavailable
                    if let outTokens = finalUsage?.outputTokens, outTokens > 0,
                       let gen = genDuration, gen > 0.05 {
                        tps = Double(outTokens) / gen
                        tpsProv = .estimated
                    }

                    let metrics = InferenceMetrics(
                        timeToFirstTokenSeconds: ttft,
                        totalDurationSeconds: elapsed,
                        generationDurationSeconds: genDuration,
                        tokensPerSecond: tps,
                        throughputProvenance: tpsProv,
                        usage: finalUsage,
                        configuredContextLength: request.settings.contextLength
                    )
                    continuation.yield(.completed(metrics: metrics))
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

// MARK: - OpenAI / OpenRouter Wire DTOs

private struct OpenAIModelListResponse: Codable {
    let data: [OpenAIModelItem]
}

private struct OpenAIModelItem: Codable {
    let id: String
    let name: String?
    let contextLength: Int?
    let pricing: OpenRouterPricingDTO?

    enum CodingKeys: String, CodingKey {
        case id, name, pricing
        case contextLength = "context_length"
    }
}

private struct OpenRouterPricingDTO: Codable {
    let prompt: String?
    let completion: String?
}

private struct OpenAIChatCompletionRequest: Encodable {
    let model: String
    let messages: [OpenAIChatMessage]
    let stream: Bool
    let streamOptions: OpenAIStreamOptions?
    let temperature: Double?
    let topP: Double?
    let maxTokens: Int?
    let seed: Int?

    enum CodingKeys: String, CodingKey {
        case model, messages, stream, temperature, seed
        case streamOptions = "stream_options"
        case topP = "top_p"
        case maxTokens = "max_tokens"
    }
}

private struct OpenAIStreamOptions: Codable {
    let includeUsage: Bool
    enum CodingKeys: String, CodingKey { case includeUsage = "include_usage" }
}

private struct OpenAIChatMessage: Encodable {
    let role: String
    let content: OpenAIMessageContent
}

private enum OpenAIMessageContent: Encodable {
    case text(String)
    case parts([OpenAIContentPart])

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .text(let s): try container.encode(s)
        case .parts(let parts): try container.encode(parts)
        }
    }
}

private enum OpenAIContentPart: Encodable {
    case text(String)
    case imageURL(String)

    private struct TextPayload: Encodable {
        let type = "text"
        let text: String
    }

    private struct ImagePayload: Encodable {
        let type = "image_url"
        let imageURL: URLObj
        struct URLObj: Encodable { let url: String }
        enum CodingKeys: String, CodingKey {
            case type
            case imageURL = "image_url"
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .text(let t): try container.encode(TextPayload(text: t))
        case .imageURL(let u): try container.encode(ImagePayload(imageURL: .init(url: u)))
        }
    }
}

private struct OpenAIChatCompletionChunk: Codable {
    let choices: [OpenAIChoiceDelta]?
    let usage: OpenAIUsageDTO?
}

private struct OpenAIChoiceDelta: Codable {
    let delta: OpenAIDeltaContent?
}

private struct OpenAIDeltaContent: Codable {
    let content: String?
    let reasoningContent: String?
    let reasoning: String?

    enum CodingKeys: String, CodingKey {
        case content, reasoning
        case reasoningContent = "reasoning_content"
    }
}

private struct OpenAIUsageDTO: Codable {
    let promptTokens: Int?
    let completionTokens: Int?
    let promptTokensDetails: PromptDetails?
    let completionTokensDetails: CompletionDetails?

    struct PromptDetails: Codable {
        let cachedTokens: Int?
        enum CodingKeys: String, CodingKey { case cachedTokens = "cached_tokens" }
    }

    struct CompletionDetails: Codable {
        let reasoningTokens: Int?
        enum CodingKeys: String, CodingKey { case reasoningTokens = "reasoning_tokens" }
    }

    enum CodingKeys: String, CodingKey {
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
        case promptTokensDetails = "prompt_tokens_details"
        case completionTokensDetails = "completion_tokens_details"
    }
}
