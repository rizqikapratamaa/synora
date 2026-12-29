import Foundation
import Network

public enum LocalProxyState: Equatable, Sendable {
    case stopped
    case listening(endpoint: String)
    case failed(message: String)

    public var isListening: Bool {
        if case .listening = self { return true }
        return false
    }

    public var label: String {
        switch self {
        case .stopped: "Disabled / Stopped"
        case .listening(let endpoint): "Listening on \(endpoint)"
        case .failed(let message): "Error: \(message)"
        }
    }
}

public struct ParsedProxyHTTPRequest: Equatable, Sendable {
    public let method: String
    public let path: String
    public let headers: [String: String]
    public let body: Data

    public var clientIdentifier: String {
        if let explicit = headers["x-synora-client"]?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            return "External (\(explicit))"
        }
        if let ua = headers["user-agent"]?.trimmingCharacters(in: .whitespacesAndNewlines), !ua.isEmpty {
            let short = String(ua.split(separator: " ").first ?? Substring(ua.prefix(24)))
            return "External (\(short))"
        }
        return "External Client"
    }

    /// Extracts only the JSON `"model"` name if present; NEVER logs prompt content.
    public var extractedModelName: String? {
        guard !body.isEmpty,
              let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let model = obj["model"] as? String,
              !model.isEmpty else {
            return nil
        }
        return model
    }

    public var isInferenceEndpoint: Bool {
        let lower = path.lowercased()
        return lower.hasPrefix("/api/chat")
            || lower.hasPrefix("/api/generate")
            || lower.hasPrefix("/v1/chat/completions")
            || lower.hasPrefix("/v1/completions")
    }
}

/// Pure, testable HTTP/1.1 request parser for loopback proxy connections.
public enum ProxyHTTPParser {
    public static func parse(_ rawData: Data) -> ParsedProxyHTTPRequest? {
        let separator = Data([0x0D, 0x0A, 0x0D, 0x0A]) // \r\n\r\n
        guard let headerEndRange = rawData.range(of: separator) else { return nil }
        let headerData = rawData[rawData.startIndex..<headerEndRange.lowerBound]
        guard let headerText = String(data: headerData, encoding: .utf8) else { return nil }

        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }

        let method = String(parts[0]).uppercased()
        let path = String(parts[1])

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers[key] = value
            }
        }

        let bodyStart = headerEndRange.upperBound
        let availableBody = rawData[bodyStart...]
        if let lenStr = headers["content-length"], let expectedLen = Int(lenStr) {
            guard availableBody.count >= expectedLen else { return nil }
            let body = Data(availableBody.prefix(expectedLen))
            return ParsedProxyHTTPRequest(method: method, path: path, headers: headers, body: body)
        }

        return ParsedProxyHTTPRequest(method: method, path: path, headers: headers, body: Data(availableBody))
    }

    public static func formatChunkedResponseHeader(statusCode: Int, contentType: String) -> Data {
        let reason: String = switch statusCode {
        case 200: "OK"
        case 400: "Bad Request"
        case 404: "Not Found"
        case 408: "Request Timeout"
        case 502: "Bad Gateway"
        case 503: "Service Unavailable"
        default: "Status"
        }
        let header = "HTTP/1.1 \(statusCode) \(reason)\r\nContent-Type: \(contentType)\r\nTransfer-Encoding: chunked\r\nConnection: close\r\nX-Synora-Proxy: active\r\n\r\n"
        return Data(header.utf8)
    }

    public static func encodeHTTPChunk(_ payload: Data) -> Data {
        guard !payload.isEmpty else { return Data() }
        var frame = Data("\(String(payload.count, radix: 16))\r\n".utf8)
        frame.append(payload)
        frame.append(Data("\r\n".utf8))
        return frame
    }

    public static let terminatingChunk = Data("0\r\n\r\n".utf8)

    public static func formatSimpleResponse(statusCode: Int, body: String) -> Data {
        let bodyData = Data(body.utf8)
        let header = "HTTP/1.1 \(statusCode) Error\r\nContent-Type: application/json\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\nX-Synora-Proxy: active\r\n\r\n"
        var full = Data(header.utf8)
        full.append(bodyData)
        return full
    }
}

/// Optional, disabled-by-default loopback HTTP proxy for observing external clients routed through Synora (ADR-0024).
/// Uses native Apple `Network.framework` (`NWListener`) with zero third-party dependencies.
public actor LocalInferenceProxy {
    private var config: LocalProxyConfig
    private let upstreamBaseURLProvider: @Sendable () -> URL
    private let httpClient: any HTTPClientProtocol
    private let sessionTracker: InferenceSessionTracker
    private let logger: LogStore

    private var listener: NWListener?
    private let listenerQueue = DispatchQueue(label: "dev.synora.local-proxy", qos: .userInitiated)
    private var activeConnections: [UUID: NWConnection] = [:]
    private var state: LocalProxyState = .stopped
    private var inFlightCount: Int = 0
    private var totalForwardedCount: Int = 0
    private var rejectedBackpressureCount: Int = 0

    public init(
        config: LocalProxyConfig = LocalProxyConfig(),
        upstreamBaseURLProvider: @escaping @Sendable () -> URL,
        httpClient: any HTTPClientProtocol,
        sessionTracker: InferenceSessionTracker,
        logger: LogStore
    ) {
        self.config = config
        self.upstreamBaseURLProvider = upstreamBaseURLProvider
        self.httpClient = httpClient
        self.sessionTracker = sessionTracker
        self.logger = logger
    }

    public func currentState() -> LocalProxyState { state }
    public func currentConfig() -> LocalProxyConfig { config }
    public func stats() -> (inFlight: Int, totalForwarded: Int, rejectedBackpressure: Int) {
        (inFlightCount, totalForwardedCount, rejectedBackpressureCount)
    }

    public func updateConfig(_ newConfig: LocalProxyConfig) throws {
        _ = try InputValidator.validateRuntimeHost(newConfig.host, allowNonLoopback: false)
        _ = try InputValidator.validatePort(newConfig.port)
        self.config = newConfig
    }

    public func start() async throws -> LocalProxyState {
        _ = try InputValidator.validateRuntimeHost(config.host, allowNonLoopback: false)
        _ = try InputValidator.validatePort(config.port)

        if let listener, state.isListening {
            _ = listener
            return state
        }

        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host("127.0.0.1"),
            port: NWEndpoint.Port(rawValue: UInt16(config.port))!
        )

        let newListener: NWListener
        do {
            newListener = try NWListener(using: params)
        } catch {
            state = .failed(message: error.localizedDescription)
            throw error
        }

        newListener.newConnectionHandler = { [weak self] connection in
            Task { await self?.handleConnection(connection) }
        }

        let listenResult: Result<Void, Error> = await withCheckedContinuation { continuation in
            let once = OnceBox()
            newListener.stateUpdateHandler = { newState in
                switch newState {
                case .ready:
                    if once.tryComplete() { continuation.resume(returning: .success(())) }
                case .failed(let error):
                    if once.tryComplete() { continuation.resume(returning: .failure(error)) }
                case .cancelled:
                    if once.tryComplete() { continuation.resume(returning: .failure(CancellationError())) }
                default:
                    break
                }
            }
            newListener.start(queue: listenerQueue)
        }

        switch listenResult {
        case .success:
            self.listener = newListener
            self.state = .listening(endpoint: config.listenAddress)
            await logger.log(.info, category: .runtime, "Opt-in local inference proxy listening on \(config.listenAddress) (loopback only, body logging off).")
            return state
        case .failure(let err):
            newListener.cancel()
            self.state = .failed(message: err.localizedDescription)
            await logger.log(.error, category: .runtime, "Local inference proxy failed to start: \(err.localizedDescription)")
            throw err
        }
    }

    public func stop() async -> LocalProxyState {
        listener?.cancel()
        listener = nil
        for (_, conn) in activeConnections {
            conn.cancel()
        }
        activeConnections.removeAll()
        state = .stopped
        await logger.log(.info, category: .runtime, "Local inference proxy stopped.")
        return state
    }

    public func listeningPortIfActive() -> Int? {
        guard state.isListening else { return nil }
        return config.port
    }

    /// Core testable forwarding pipeline with backpressure, timeouts, cancellation, and session tracking.
    /// Does NOT log prompt or generated response payloads by default.
    public func forward(
        request: ParsedProxyHTTPRequest,
        onHeader: @escaping @Sendable (Int, String) async -> Void,
        onChunk: @escaping @Sendable (Data) async -> Void
    ) async -> Int {
        // Enforce bounded concurrency / backpressure
        guard inFlightCount < config.maxConcurrentRequests else {
            rejectedBackpressureCount += 1
            await logger.log(.warning, category: .runtime, "Proxy rejected \(request.method) \(request.path) from \(request.clientIdentifier): max concurrency (\(config.maxConcurrentRequests)) reached.")
            await onHeader(503, "application/json")
            await onChunk(Data(#"{"error":"Synora local proxy max concurrency reached"}"#.utf8))
            return 503
        }

        inFlightCount += 1
        totalForwardedCount += 1
        defer { inFlightCount = max(0, inFlightCount - 1) }

        let upstreamBase = upstreamBaseURLProvider()
        let cleanPath = request.path.hasPrefix("/") ? String(request.path.dropFirst()) : request.path
        guard let targetURL = URL(string: cleanPath, relativeTo: upstreamBase)?.absoluteURL else {
            await onHeader(400, "application/json")
            await onChunk(Data(#"{"error":"Invalid request path"}"#.utf8))
            return 400
        }

        var upstreamReq = URLRequest(url: targetURL)
        upstreamReq.httpMethod = request.method
        upstreamReq.timeoutInterval = config.requestTimeoutSeconds
        if let contentType = request.headers["content-type"] {
            upstreamReq.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        if !request.body.isEmpty {
            upstreamReq.httpBody = request.body
        }

        let requestID = UUID()
        let modelName = request.extractedModelName ?? request.path
        let shouldTrackSession = request.isInferenceEndpoint
        let cancellationFlag = CancellationBox()

        let forwardingTask = Task<Int, Never> {
            let startClock = ContinuousClock.now
            var firstByteClock: ContinuousClock.Instant?
            var forwardedBytes = 0

            do {
                let response = try await httpClient.stream(for: upstreamReq)
                let contentType = response.headers["content-type"] ?? "application/json"
                await onHeader(response.statusCode, contentType)

                for try await chunk in response.chunks {
                    if Task.isCancelled || cancellationFlag.isCancelled {
                        throw CancellationError()
                    }
                    if firstByteClock == nil && !chunk.isEmpty {
                        firstByteClock = ContinuousClock.now
                    }
                    forwardedBytes += chunk.count
                    await onChunk(chunk)
                }

                let elapsed = Self.seconds(from: startClock.duration(to: .now))
                let ttft = firstByteClock.map { Self.seconds(from: startClock.duration(to: $0)) }
                if shouldTrackSession {
                    await sessionTracker.finishSession(
                        requestID: requestID,
                        status: .completed,
                        metrics: InferenceMetrics(timeToFirstTokenSeconds: ttft, totalDurationSeconds: elapsed)
                    )
                }
                await logger.log(.info, category: .runtime, "[proxy] \(request.clientIdentifier) \(request.method) \(request.path) -> HTTP \(response.statusCode) (\(forwardedBytes) B, \(SynoraFormatter.duration(elapsed)))")
                return response.statusCode
            } catch is CancellationError {
                if shouldTrackSession {
                    await sessionTracker.finishSession(requestID: requestID, status: .cancelled)
                }
                await logger.log(.info, category: .runtime, "[proxy] Cancelled \(request.method) \(request.path) from \(request.clientIdentifier)")
                return 499
            } catch let err as InferenceError where err == .cancelled {
                if shouldTrackSession {
                    await sessionTracker.finishSession(requestID: requestID, status: .cancelled)
                }
                return 499
            } catch {
                if shouldTrackSession {
                    await sessionTracker.finishSession(requestID: requestID, status: .failed, errorSummary: error.localizedDescription)
                }
                await logger.log(.warning, category: .runtime, "[proxy] Upstream error for \(request.method) \(request.path): \(error.localizedDescription)")
                await onHeader(502, "application/json")
                await onChunk(Data(#"{"error":"Upstream local runtime unavailable"}"#.utf8))
                return 502
            }
        }

        if shouldTrackSession {
            await sessionTracker.beginSession(
                requestID: requestID,
                conversationID: nil,
                providerID: .ollama,
                providerName: "Ollama (via Local Proxy)",
                modelID: ModelID(providerID: .ollama, modelName: modelName),
                executionLocation: .local,
                clientLabel: request.clientIdentifier,
                isExternalProxy: true
            ) {
                cancellationFlag.cancel()
                forwardingTask.cancel()
            }
        }

        return await forwardingTask.value
    }

    // MARK: - NWConnection Handling

    private func handleConnection(_ connection: NWConnection) {
        let connID = UUID()
        activeConnections[connID] = connection
        connection.start(queue: listenerQueue)
        Task { [weak self] in
            guard let request = await Self.readCompleteRequest(from: connection, maxBytes: 2 * 1024 * 1024) else {
                Self.send(ProxyHTTPParser.formatSimpleResponse(statusCode: 400, body: #"{"error":"Malformed HTTP request"}"#), over: connection) {
                    connection.cancel()
                }
                await self?.removeConnection(connID)
                return
            }

            _ = await self?.forward(
                request: request,
                onHeader: { statusCode, contentType in
                    let headerData = ProxyHTTPParser.formatChunkedResponseHeader(statusCode: statusCode, contentType: contentType)
                    await Self.sendAsync(headerData, over: connection)
                },
                onChunk: { chunk in
                    let encoded = ProxyHTTPParser.encodeHTTPChunk(chunk)
                    if !encoded.isEmpty {
                        await Self.sendAsync(encoded, over: connection)
                    }
                }
            )

            await Self.sendAsync(ProxyHTTPParser.terminatingChunk, over: connection)
            connection.cancel()
            await self?.removeConnection(connID)
        }
    }

    private func removeConnection(_ id: UUID) {
        activeConnections.removeValue(forKey: id)
    }

    private static func readCompleteRequest(from connection: NWConnection, maxBytes: Int) async -> ParsedProxyHTTPRequest? {
        var buffer = Data()
        while buffer.count < maxBytes {
            let chunk: Data? = await withCheckedContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                    if error != nil {
                        continuation.resume(returning: nil)
                    } else if let data, !data.isEmpty {
                        continuation.resume(returning: data)
                    } else if isComplete {
                        continuation.resume(returning: Data())
                    } else {
                        continuation.resume(returning: nil)
                    }
                }
            }
            guard let chunk else { return nil }
            if chunk.isEmpty {
                return ProxyHTTPParser.parse(buffer)
            }
            buffer.append(chunk)
            if let parsed = ProxyHTTPParser.parse(buffer) {
                return parsed
            }
        }
        return ProxyHTTPParser.parse(buffer)
    }

    private static func send(_ data: Data, over connection: NWConnection, completion: @escaping @Sendable () -> Void) {
        connection.send(content: data, completion: .contentProcessed { _ in completion() })
    }

    private static func sendAsync(_ data: Data, over connection: NWConnection) async {
        await withCheckedContinuation { continuation in
            connection.send(content: data, completion: .contentProcessed { _ in
                continuation.resume()
            })
        }
    }

    private static func seconds(from duration: Duration) -> Double {
        let (sec, atto) = duration.components
        return Double(sec) + Double(atto) / 1e18
    }
}

private final class OnceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var completed = false
    func tryComplete() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !completed else { return false }
        completed = true
        return true
    }
}

private final class CancellationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}
