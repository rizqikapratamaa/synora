import Foundation

/// Native local Ollama inference and model catalog provider using documented REST endpoints.
public final class OllamaProvider: InferenceProvider, ModelCatalogProvider, Sendable {
    public let providerID: ProviderID
    public let kind: ProviderKind = .ollama
    public let displayName: String
    public let executionLocation: ExecutionLocation = .local
    public let capabilities: ProviderCapabilities = .ollama

    private let endpointProvider: @Sendable () -> URL
    private let httpClient: any HTTPClientProtocol
    private let logger: LogStore?

    public init(
        providerID: ProviderID = .ollama,
        displayName: String = "Ollama (Local)",
        endpointURL: URL = URL(string: "http://127.0.0.1:11434")!,
        httpClient: any HTTPClientProtocol,
        logger: LogStore? = nil
    ) {
        self.providerID = providerID
        self.displayName = displayName
        self.endpointProvider = { endpointURL }
        self.httpClient = httpClient
        self.logger = logger
    }

    public init(
        providerID: ProviderID = .ollama,
        displayName: String = "Ollama (Local)",
        endpointProvider: @escaping @Sendable () -> URL,
        httpClient: any HTTPClientProtocol,
        logger: LogStore? = nil
    ) {
        self.providerID = providerID
        self.displayName = displayName
        self.endpointProvider = endpointProvider
        self.httpClient = httpClient
        self.logger = logger
    }

    public var baseURL: URL { endpointProvider() }

    // MARK: - Health & Metadata Endpoints

    public func fetchVersion() async throws -> String {
        let url = baseURL.appendingPathComponent("api/version")
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 5
        let response = try await httpClient.data(for: req)
        guard (200...299).contains(response.statusCode) else {
            throw URLSessionHTTPClient.mapHTTPError(
                statusCode: response.statusCode,
                headers: response.headers,
                body: response.body,
                providerName: displayName
            )
        }
        let decoded = try JSONDecoder().decode(OllamaVersionResponse.self, from: response.body)
        return decoded.version
    }

    public func checkHealth() async -> ProviderConnectionStatus {
        do {
            let version = try await fetchVersion()
            return .connected(detail: "Ollama v\(version)")
        } catch let error as InferenceError {
            return .disconnected(reason: error.localizedDescription)
        } catch {
            return .disconnected(reason: error.localizedDescription)
        }
    }

    public func fetchInstalledTags() async throws -> [OllamaTagModel] {
        let url = baseURL.appendingPathComponent("api/tags")
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        let response = try await httpClient.data(for: req)
        guard (200...299).contains(response.statusCode) else {
            throw URLSessionHTTPClient.mapHTTPError(
                statusCode: response.statusCode,
                headers: response.headers,
                body: response.body,
                providerName: displayName
            )
        }
        return try JSONDecoder().decode(OllamaTagsResponse.self, from: response.body).models
    }

    public func fetchLoadedModels() async throws -> [LoadedModelInfo] {
        let url = baseURL.appendingPathComponent("api/ps")
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        let response = try await httpClient.data(for: req)
        guard (200...299).contains(response.statusCode) else {
            throw URLSessionHTTPClient.mapHTTPError(
                statusCode: response.statusCode,
                headers: response.headers,
                body: response.body,
                providerName: displayName
            )
        }
        let decoded = try JSONDecoder().decode(OllamaPSResponse.self, from: response.body)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let fallbackISO = ISO8601DateFormatter()

        return decoded.models.map { item in
            let expires = item.expiresAt.flatMap { iso.date(from: $0) ?? fallbackISO.date(from: $0) }
            return LoadedModelInfo(
                name: item.name,
                model: item.model ?? item.name,
                digest: item.digest,
                sizeBytes: item.size ?? 0,
                sizeVRAMBytes: item.sizeVRAM ?? 0,
                contextLength: item.contextLength,
                expiresAt: expires,
                family: item.details?.family,
                parameterSize: item.details?.parameterSize,
                quantization: item.details?.quantizationLevel
            )
        }
    }

    public func showModelDetails(name: String) async throws -> OllamaShowResponse {
        let validName = try InputValidator.validateModelName(name)
        let url = baseURL.appendingPathComponent("api/show")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(OllamaShowRequest(model: validName))
        let response = try await httpClient.data(for: req)
        guard (200...299).contains(response.statusCode) else {
            throw URLSessionHTTPClient.mapHTTPError(
                statusCode: response.statusCode,
                headers: response.headers,
                body: response.body,
                providerName: displayName
            )
        }
        return try JSONDecoder().decode(OllamaShowResponse.self, from: response.body)
    }

    public func pullModel(name: String) -> AsyncThrowingStream<ModelDownloadProgress, Error> {
        let baseURL = self.baseURL
        let client = self.httpClient
        let providerName = self.displayName
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let validName = try InputValidator.validateModelName(name)
                    let url = baseURL.appendingPathComponent("api/pull")
                    var req = URLRequest(url: url)
                    req.httpMethod = "POST"
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    req.httpBody = try JSONEncoder().encode(OllamaPullRequest(name: validName, stream: true))

                    let streamResponse = try await client.stream(for: req)
                    guard (200...299).contains(streamResponse.statusCode) else {
                        var errBody = Data()
                        for try await chunk in streamResponse.chunks { errBody.append(chunk) }
                        throw URLSessionHTTPClient.mapHTTPError(
                            statusCode: streamResponse.statusCode,
                            headers: streamResponse.headers,
                            body: errBody,
                            providerName: providerName
                        )
                    }

                    var lineParser = StreamLineParser()
                    let decoder = JSONDecoder()

                    func handleLine(_ line: String) throws {
                        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return }
                        let chunk = try decoder.decode(OllamaPullChunk.self, from: data)
                        if let err = chunk.error, !err.isEmpty {
                            throw InferenceError.httpError(statusCode: 500, message: err)
                        }
                        continuation.yield(ModelDownloadProgress(
                            modelName: validName,
                            status: chunk.status ?? "Downloading…",
                            digest: chunk.digest,
                            totalBytes: chunk.total,
                            completedBytes: chunk.completed
                        ))
                    }

                    for try await dataChunk in streamResponse.chunks {
                        try Task.checkCancellation()
                        for line in lineParser.append(dataChunk) {
                            try handleLine(line)
                        }
                    }
                    if let remaining = lineParser.flush() {
                        try handleLine(remaining)
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: InferenceError.cancelled)
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func deleteModel(name: String) async throws {
        let validName = try InputValidator.validateModelName(name)
        let url = baseURL.appendingPathComponent("api/delete")
        var req = URLRequest(url: url)
        req.httpMethod = "DELETE"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(OllamaDeleteRequest(name: validName))
        let response = try await httpClient.data(for: req)
        guard (200...299).contains(response.statusCode) else {
            throw URLSessionHTTPClient.mapHTTPError(
                statusCode: response.statusCode,
                headers: response.headers,
                body: response.body,
                providerName: displayName
            )
        }
    }

    /// Explicitly loads (`keep_alive: "5m"`) or unloads (`keep_alive: 0`) a model via documented `/api/generate`.
    public func setModelLoaded(name: String, keepAlive: OllamaKeepAliveValue) async throws {
        let validName = try InputValidator.validateModelName(name)
        let url = baseURL.appendingPathComponent("api/generate")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(OllamaKeepAliveRequest(model: validName, keepAlive: keepAlive))
        let response = try await httpClient.data(for: req)
        guard (200...299).contains(response.statusCode) else {
            throw URLSessionHTTPClient.mapHTTPError(
                statusCode: response.statusCode,
                headers: response.headers,
                body: response.body,
                providerName: displayName
            )
        }
    }

    /// Generates local embeddings via Ollama's documented `POST /api/embed` endpoint (Phase 5 Local RAG).
    public func embed(model: String, inputs: [String]) async throws -> [[Double]] {
        let validModel = try InputValidator.validateModelName(model)
        let url = baseURL.appendingPathComponent("api/embed")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(OllamaEmbedRequest(model: validModel, input: inputs))
        let response = try await httpClient.data(for: req)
        guard (200...299).contains(response.statusCode) else {
            throw URLSessionHTTPClient.mapHTTPError(
                statusCode: response.statusCode,
                headers: response.headers,
                body: response.body,
                providerName: displayName
            )
        }
        return try JSONDecoder().decode(OllamaEmbedResponse.self, from: response.body).embeddings
    }

    // MARK: - ModelCatalogProvider

    public func fetchModels() async throws -> [ModelDescriptor] {
        let tags = try await fetchInstalledTags()
        let loaded = (try? await fetchLoadedModels()) ?? []
        let loadedMap = Dictionary(uniqueKeysWithValues: loaded.map { ($0.name, $0) })

        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoStd = ISO8601DateFormatter()

        var descriptors: [ModelDescriptor] = []
        for tag in tags {
            let running = loadedMap[tag.name]
            let modified = tag.modifiedAt.flatMap { isoFrac.date(from: $0) ?? isoStd.date(from: $0) }
            let estimatedMem: Int64? = running?.sizeBytes ?? tag.size.map { Int64(Double($0) * 1.2) }
            let memProvenance: MetadataProvenance = running != nil ? .runtimeReported : (estimatedMem != nil ? .estimated : .unavailable)
            let isCustom = tag.name.hasPrefix("local/") || (tag.details?.parentModel?.isEmpty == false)

            // Dynamically inspect /api/show capabilities where available (ADR-0033)
            let showDetails = try? await showModelDetails(name: tag.name)
            let reportedCaps = Set((showDetails?.capabilities ?? []).map { $0.lowercased() })
            let supportsVision: Bool
            if !reportedCaps.isEmpty {
                supportsVision = reportedCaps.contains("vision")
            } else {
                supportsVision = Self.likelySupportsVision(modelName: tag.name)
            }
            let supportsReasoning = reportedCaps.contains("thinking")
                || Self.likelySupportsReasoning(modelName: tag.name, family: tag.details?.family)
            let supportsTools = reportedCaps.isEmpty ? true : reportedCaps.contains("tools")
            let ctxCap = running?.contextLength ?? showDetails?.discoveredContextLength
            let ctxProv: MetadataProvenance = (ctxCap != nil) ? .runtimeReported : .unavailable

            let category: ModelCategory
            if reportedCaps.contains("embedding") || tag.name.lowercased().contains("embed") {
                category = .embedding
            } else if supportsVision {
                category = .visionLanguage
            } else {
                category = .language
            }

            descriptors.append(ModelDescriptor(
                id: ModelID(providerID: providerID, modelName: tag.name),
                displayName: tag.name,
                providerName: displayName,
                providerKind: .ollama,
                executionLocation: .local,
                family: tag.details?.family,
                parameterSize: tag.details?.parameterSize,
                quantization: tag.details?.quantizationLevel,
                digest: tag.digest,
                installStatus: running != nil ? .loaded : .installed,
                isAvailable: true,
                contextCapacity: ctxCap,
                contextCapacityProvenance: ctxProv,
                capabilities: ModelCapabilities(
                    inputModalities: supportsVision ? [.text, .vision] : [.text],
                    outputModalities: [.text],
                    supportsStreaming: true,
                    supportsReasoning: supportsReasoning,
                    supportsToolCalling: supportsTools,
                    supportsStructuredOutput: true
                ),
                logicalSizeBytes: tag.size,
                estimatedMemoryBytes: estimatedMem,
                estimatedMemoryProvenance: memProvenance,
                modifiedAt: modified,
                isCustomLocalModel: isCustom,
                category: category
            ))
        }
        return descriptors
    }

    private static func likelySupportsVision(modelName: String) -> Bool {
        let lower = modelName.lowercased()
        return lower.contains("vision")
            || lower.contains("llava")
            || lower.contains("gemma3")
            || lower.contains("vl")
            || lower.contains("moondream")
            || lower.contains("minicpm-v")
    }

    private static func likelySupportsReasoning(modelName: String, family: String?) -> Bool {
        let lower = modelName.lowercased()
        return lower.contains("r1")
            || lower.contains("qwq")
            || lower.contains("qwen3")
            || lower.contains("thinking")
            || lower.contains("deepseek-r")
            || lower.contains("gpt-oss")
            || (family?.lowercased().contains("qwen3") == true)
    }

    // MARK: - InferenceProvider Streaming (`/api/chat`)

    public func stream(request: InferenceRequest) -> AsyncThrowingStream<InferenceEvent, Error> {
        let baseURL = self.baseURL
        let client = self.httpClient
        let providerName = self.displayName
        let logger = self.logger

        return AsyncThrowingStream { continuation in
            let task = Task {
                let startClock = ContinuousClock.now
                var firstTokenClock: ContinuousClock.Instant?
                continuation.yield(.started(requestID: request.requestID))

                do {
                    let validModel = try InputValidator.validateModelName(request.modelID.modelName)
                    let url = baseURL.appendingPathComponent("api/chat")

                    var chatMessages: [OllamaChatMessage] = []
                    let trimmedSys = request.settings.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedSys.isEmpty {
                        chatMessages.append(OllamaChatMessage(role: "system", content: trimmedSys))
                    }
                    for msg in request.messages {
                        let imgs = msg.attachments.isEmpty ? nil : msg.attachments.map(\.base64Data)
                        chatMessages.append(OllamaChatMessage(role: msg.role.rawValue, content: msg.content, images: imgs))
                    }

                    let options = OllamaChatOptions(
                        temperature: request.settings.temperature,
                        topP: request.settings.topP,
                        topK: request.settings.topK,
                        numPredict: request.settings.maxTokens,
                        numCtx: request.settings.contextLength,
                        seed: request.settings.seed,
                        repeatPenalty: request.settings.repeatPenalty
                    )

                    let thinkParam: OllamaThinkValue? = switch request.settings.thinkingMode {
                    case .providerDefault: nil
                    case .disabled: .bool(false)
                    case .enabled: .bool(true)
                    case .level(let level): .string(level)
                    }

                    let payload = OllamaChatRequest(
                        model: validModel,
                        messages: chatMessages,
                        stream: true,
                        keepAlive: request.settings.keepAlive,
                        think: thinkParam,
                        options: options
                    )

                    var urlReq = URLRequest(url: url)
                    urlReq.httpMethod = "POST"
                    urlReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    urlReq.httpBody = try JSONEncoder().encode(payload)

                    continuation.yield(.modelLoading(status: "Sending request to Ollama (\(validModel))…"))

                    let streamResponse = try await client.stream(for: urlReq)
                    guard (200...299).contains(streamResponse.statusCode) else {
                        var errData = Data()
                        for try await chunk in streamResponse.chunks { errData.append(chunk) }
                        throw URLSessionHTTPClient.mapHTTPError(
                            statusCode: streamResponse.statusCode,
                            headers: streamResponse.headers,
                            body: errData,
                            providerName: providerName
                        )
                    }

                    var lineParser = StreamLineParser()
                    let decoder = JSONDecoder()
                    var finalChunk: OllamaChatStreamChunk?

                    func processLine(_ line: String) throws {
                        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return }
                        let chunk: OllamaChatStreamChunk
                        do {
                            chunk = try decoder.decode(OllamaChatStreamChunk.self, from: data)
                        } catch {
                            throw InferenceError.decodingError(detail: error.localizedDescription)
                        }

                        if let err = chunk.error, !err.isEmpty {
                            throw InferenceError.httpError(statusCode: 500, message: err)
                        }

                        if let thinking = chunk.message?.thinking, !thinking.isEmpty {
                            if firstTokenClock == nil { firstTokenClock = ContinuousClock.now }
                            continuation.yield(.reasoningDelta(thinking))
                        }

                        if let content = chunk.message?.content, !content.isEmpty {
                            if firstTokenClock == nil { firstTokenClock = ContinuousClock.now }
                            continuation.yield(.textDelta(content))
                        }

                        if chunk.done == true {
                            finalChunk = chunk
                        }
                    }

                    for try await dataChunk in streamResponse.chunks {
                        try Task.checkCancellation()
                        for line in lineParser.append(dataChunk) {
                            try processLine(line)
                        }
                    }
                    if let tail = lineParser.flush() {
                        try processLine(tail)
                    }

                    let elapsed = Self.seconds(from: startClock.duration(to: .now))
                    let ttft = firstTokenClock.map { Self.seconds(from: startClock.duration(to: $0)) }

                    let loadSec = finalChunk?.loadDuration.map { Double($0) / 1_000_000_000.0 }
                    let promptSec = finalChunk?.promptEvalDuration.map { Double($0) / 1_000_000_000.0 }
                    let evalSec = finalChunk?.evalDuration.map { Double($0) / 1_000_000_000.0 }
                    let totalSec = finalChunk?.totalDuration.map { Double($0) / 1_000_000_000.0 } ?? elapsed

                    var tps: Double? = nil
                    var tpsProv: MetadataProvenance = .unavailable
                    if let evalCount = finalChunk?.evalCount, let evalDuration = evalSec, evalDuration > 0, evalCount > 0 {
                        tps = Double(evalCount) / evalDuration
                        tpsProv = .runtimeReported
                    }

                    var usage: TokenUsage? = nil
                    if finalChunk?.promptEvalCount != nil || finalChunk?.evalCount != nil {
                        let u = TokenUsage(
                            inputTokens: finalChunk?.promptEvalCount,
                            outputTokens: finalChunk?.evalCount,
                            provenance: .runtimeReported
                        )
                        usage = u
                        continuation.yield(.usage(u))
                    }

                    let metrics = InferenceMetrics(
                        timeToFirstTokenSeconds: ttft,
                        totalDurationSeconds: totalSec,
                        modelLoadDurationSeconds: loadSec,
                        promptEvalDurationSeconds: promptSec,
                        generationDurationSeconds: evalSec,
                        tokensPerSecond: tps,
                        throughputProvenance: tpsProv,
                        usage: usage,
                        estimatedCostUSD: nil,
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
                        await logger?.log(.error, category: .inference, "Ollama inference failed: \(error.localizedDescription)")
                    }
                    continuation.finish(throwing: error)
                } catch {
                    await logger?.log(.error, category: .inference, "Ollama inference failed: \(error.localizedDescription)")
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private static func seconds(from duration: Duration) -> Double {
        let (sec, atto) = duration.components
        return Double(sec) + Double(atto) / 1e18
    }
}
