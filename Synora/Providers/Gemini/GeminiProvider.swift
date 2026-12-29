import Foundation

/// Native Google Gemini API adapter using `streamGenerateContent?alt=sse` and header auth (`x-goog-api-key`).
public final class GeminiProvider: InferenceProvider, ModelCatalogProvider, Sendable {
    public let providerID: ProviderID
    public let kind: ProviderKind = .gemini
    public let displayName: String
    public let executionLocation: ExecutionLocation = .cloud
    public let capabilities: ProviderCapabilities = .gemini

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
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")

        let response = try await httpClient.data(for: req)
        guard (200...299).contains(response.statusCode) else {
            throw URLSessionHTTPClient.mapHTTPError(
                statusCode: response.statusCode,
                headers: response.headers,
                body: response.body,
                providerName: displayName
            )
        }
        let decoded = try JSONDecoder().decode(GeminiModelListResponse.self, from: response.body)
        return decoded.models
            .filter { ($0.supportedGenerationMethods ?? []).contains("generateContent") }
            .map { item in
                let shortName = item.name.hasPrefix("models/") ? String(item.name.dropFirst(7)) : item.name
                return ModelDescriptor(
                    id: ModelID(providerID: providerID, modelName: shortName),
                    displayName: item.displayName ?? shortName,
                    providerName: displayName,
                    providerKind: .gemini,
                    executionLocation: .cloud,
                    installStatus: .cloudAvailable,
                    isAvailable: true,
                    contextCapacity: item.inputTokenLimit,
                    contextCapacityProvenance: item.inputTokenLimit != nil ? .providerReported : .unavailable,
                    capabilities: ModelCapabilities(
                        inputModalities: [.text, .vision],
                        outputModalities: [.text],
                        supportsStreaming: true,
                        supportsReasoning: shortName.contains("2.5") || shortName.contains("thinking"),
                        supportsToolCalling: true,
                        supportsStructuredOutput: true
                    )
                )
            }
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
                    let modelPath = request.modelID.modelName.hasPrefix("models/")
                        ? request.modelID.modelName
                        : "models/\(request.modelID.modelName)"
                    guard var components = URLComponents(
                        url: baseURL.appendingPathComponent("\(modelPath):streamGenerateContent"),
                        resolvingAgainstBaseURL: false
                    ) else {
                        throw InferenceError.invalidEndpoint("Unable to construct Gemini streaming URL")
                    }
                    components.queryItems = [URLQueryItem(name: "alt", value: "sse")]
                    guard let url = components.url else {
                        throw InferenceError.invalidEndpoint("Unable to construct Gemini streaming URL")
                    }

                    let contents = request.messages
                        .filter { $0.role != .system }
                        .map { msg -> GeminiContentDTO in
                            var parts: [GeminiPartDTO] = msg.attachments.map {
                                GeminiPartDTO(
                                    text: nil,
                                    thought: nil,
                                    inlineData: GeminiInlineDataDTO(mimeType: $0.mimeType, data: $0.base64Data)
                                )
                            }
                            parts.append(GeminiPartDTO(text: msg.content, thought: nil, inlineData: nil))
                            return GeminiContentDTO(
                                role: msg.role == .assistant ? "model" : "user",
                                parts: parts
                            )
                        }

                    let sysPrompt = request.settings.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                    let payload = GeminiGenerateRequest(
                        systemInstruction: sysPrompt.isEmpty ? nil : GeminiContentDTO(role: nil, parts: [GeminiPartDTO(text: sysPrompt, thought: nil, inlineData: nil)]),
                        contents: contents,
                        generationConfig: GeminiGenerationConfig(
                            temperature: request.settings.temperature,
                            topP: request.settings.topP,
                            topK: request.settings.topK,
                            maxOutputTokens: request.settings.maxTokens
                        )
                    )

                    var urlReq = URLRequest(url: url)
                    urlReq.httpMethod = "POST"
                    urlReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    urlReq.setValue(key, forHTTPHeaderField: "x-goog-api-key")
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
                        guard let data = sse.data.data(using: .utf8), !sse.data.isEmpty else { return }
                        let chunk = try decoder.decode(GeminiStreamChunk.self, from: data)
                        if let parts = chunk.candidates?.first?.content?.parts {
                            for part in parts {
                                guard let text = part.text, !text.isEmpty else { continue }
                                if firstTokenClock == nil { firstTokenClock = ContinuousClock.now }
                                if part.thought == true {
                                    continuation.yield(.reasoningDelta(text))
                                } else {
                                    continuation.yield(.textDelta(text))
                                }
                            }
                        }
                        if let meta = chunk.usageMetadata {
                            let u = TokenUsage(
                                inputTokens: meta.promptTokenCount,
                                outputTokens: meta.candidatesTokenCount,
                                cachedTokens: meta.cachedContentTokenCount,
                                reasoningTokens: meta.thoughtsTokenCount,
                                provenance: .providerReported
                            )
                            finalUsage = u
                            continuation.yield(.usage(u))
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
                    if let out = finalUsage?.outputTokens, out > 0, let gen = genDuration, gen > 0.05 {
                        tps = Double(out) / gen
                        tpsProv = .estimated
                    }

                    continuation.yield(.completed(metrics: InferenceMetrics(
                        timeToFirstTokenSeconds: ttft,
                        totalDurationSeconds: elapsed,
                        generationDurationSeconds: genDuration,
                        tokensPerSecond: tps,
                        throughputProvenance: tpsProv,
                        usage: finalUsage,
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

// MARK: - Gemini Wire DTOs

private struct GeminiModelListResponse: Codable {
    let models: [GeminiModelItem]
}

private struct GeminiModelItem: Codable {
    let name: String
    let displayName: String?
    let inputTokenLimit: Int?
    let supportedGenerationMethods: [String]?
}

private struct GeminiGenerateRequest: Codable {
    let systemInstruction: GeminiContentDTO?
    let contents: [GeminiContentDTO]
    let generationConfig: GeminiGenerationConfig?
}

private struct GeminiContentDTO: Codable {
    let role: String?
    let parts: [GeminiPartDTO]
}

private struct GeminiPartDTO: Codable {
    let text: String?
    let thought: Bool?
    let inlineData: GeminiInlineDataDTO?
}

private struct GeminiInlineDataDTO: Codable {
    let mimeType: String
    let data: String
}

private struct GeminiGenerationConfig: Codable {
    let temperature: Double?
    let topP: Double?
    let topK: Int?
    let maxOutputTokens: Int?
}

private struct GeminiStreamChunk: Codable {
    let candidates: [GeminiCandidate]?
    let usageMetadata: GeminiUsageMetadata?
}

private struct GeminiCandidate: Codable {
    let content: GeminiContentDTO?
}

private struct GeminiUsageMetadata: Codable {
    let promptTokenCount: Int?
    let candidatesTokenCount: Int?
    let cachedContentTokenCount: Int?
    let thoughtsTokenCount: Int?
}
