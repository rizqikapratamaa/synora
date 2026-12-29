import Foundation

/// Byte-chunk streaming response returned by `HTTPClientProtocol`.
public struct HTTPStreamResponse: Sendable {
    public let statusCode: Int
    public let headers: [String: String]
    public let chunks: AsyncThrowingStream<Data, Error>

    public init(statusCode: Int, headers: [String: String], chunks: AsyncThrowingStream<Data, Error>) {
        self.statusCode = statusCode
        self.headers = headers
        self.chunks = chunks
    }
}

public struct HTTPDataResponse: Sendable {
    public let statusCode: Int
    public let headers: [String: String]
    public let body: Data

    public init(statusCode: Int, headers: [String: String], body: Data) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }
}

/// Abstract HTTP transport enabling deterministic mocked tests without network access.
public protocol HTTPClientProtocol: Sendable {
    func data(for request: URLRequest) async throws -> HTTPDataResponse
    func stream(for request: URLRequest) async throws -> HTTPStreamResponse
    func cancelAllActiveRequests() async
}

extension HTTPClientProtocol {
    public func cancelAllActiveRequests() async {}
}

/// Native URLSession implementation respecting TLS defaults and structured Swift concurrency cancellation.
public final class URLSessionHTTPClient: HTTPClientProtocol, Sendable {
    private let session: URLSession

    public init(configuration: URLSessionConfiguration = .ephemeral) {
        let config = configuration
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 600
        self.session = URLSession(configuration: config)
    }

    public func data(for request: URLRequest) async throws -> HTTPDataResponse {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw InferenceError.decodingError(detail: "Non-HTTP response received")
            }
            return HTTPDataResponse(
                statusCode: http.statusCode,
                headers: Self.normalizeHeaders(http.allHeaderFields),
                body: data
            )
        } catch let error as InferenceError {
            throw error
        } catch is CancellationError {
            throw InferenceError.cancelled
        } catch let urlError as URLError {
            throw Self.mapURLError(urlError)
        } catch {
            throw InferenceError.networkUnavailable(detail: error.localizedDescription)
        }
    }

    public func stream(for request: URLRequest) async throws -> HTTPStreamResponse {
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw InferenceError.decodingError(detail: "Non-HTTP response received")
            }
            let headers = Self.normalizeHeaders(http.allHeaderFields)
            let statusCode = http.statusCode

            let chunkStream = AsyncThrowingStream<Data, Error> { continuation in
                let readerTask = Task {
                    var buffer = Data()
                    buffer.reserveCapacity(4096)
                    do {
                        for try await byte in bytes {
                            try Task.checkCancellation()
                            buffer.append(byte)
                            if byte == 0x0A || buffer.count >= 4096 {
                                continuation.yield(buffer)
                                buffer.removeAll(keepingCapacity: true)
                            }
                        }
                        if !buffer.isEmpty {
                            continuation.yield(buffer)
                        }
                        continuation.finish()
                    } catch is CancellationError {
                        continuation.finish(throwing: InferenceError.cancelled)
                    } catch let urlError as URLError {
                        continuation.finish(throwing: Self.mapURLError(urlError))
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
                continuation.onTermination = { _ in
                    readerTask.cancel()
                }
            }

            return HTTPStreamResponse(statusCode: statusCode, headers: headers, chunks: chunkStream)
        } catch let error as InferenceError {
            throw error
        } catch is CancellationError {
            throw InferenceError.cancelled
        } catch let urlError as URLError {
            throw Self.mapURLError(urlError)
        } catch {
            throw InferenceError.networkUnavailable(detail: error.localizedDescription)
        }
    }

    public func cancelAllActiveRequests() async {
        let tasks = await session.allTasks
        for task in tasks {
            task.cancel()
        }
    }

    public static func normalizeHeaders(_ raw: [AnyHashable: Any]) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in raw {
            result[String(describing: key).lowercased()] = String(describing: value)
        }
        return result
    }

    public static func mapURLError(_ error: URLError) -> InferenceError {
        switch error.code {
        case .cancelled:
            return .cancelled
        case .timedOut:
            return .timeout(detail: error.localizedDescription)
        case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
            return .networkUnavailable(detail: error.localizedDescription)
        default:
            return .networkUnavailable(detail: error.localizedDescription)
        }
    }

    public static func mapHTTPError(
        statusCode: Int,
        headers: [String: String],
        body: Data,
        providerName: String
    ) -> InferenceError {
        let bodyText = String(data: body, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let snippet = String(bodyText.prefix(300))

        switch statusCode {
        case 401, 403:
            return .authenticationFailed(providerName: providerName, detail: snippet.isEmpty ? nil : snippet)
        case 404:
            return .modelNotFound(snippet.isEmpty ? "Requested resource not found" : snippet)
        case 429:
            let retryAfter = headers["retry-after"].flatMap { Int($0) }
            return .rateLimited(providerName: providerName, retryAfterSeconds: retryAfter)
        default:
            return .httpError(statusCode: statusCode, message: snippet.isEmpty ? "HTTP \(statusCode)" : snippet)
        }
    }
}

/// Stateful incremental byte-buffer parser that handles arbitrary partial network chunks
/// for both NDJSON (Ollama) and Server-Sent Events (OpenAI, Anthropic, Gemini, OpenRouter).
public struct StreamLineParser: Sendable {
    private var buffer = Data()

    public init() {}

    /// Appends raw network bytes and returns any complete lines (stripped of trailing `\r\n` or `\n`).
    public mutating func append(_ chunk: Data) -> [String] {
        guard !chunk.isEmpty else { return [] }
        buffer.append(chunk)
        var lines: [String] = []
        while let newlineIndex = buffer.firstIndex(of: 0x0A) {
            var lineData = buffer[buffer.startIndex..<newlineIndex]
            if lineData.last == 0x0D {
                lineData = lineData.dropLast()
            }
            if let line = String(data: lineData, encoding: .utf8) {
                lines.append(line)
            }
            buffer.removeSubrange(buffer.startIndex...newlineIndex)
        }
        return lines
    }

    /// Flushes any remaining buffered bytes at EOF.
    public mutating func flush() -> String? {
        guard !buffer.isEmpty else { return nil }
        defer { buffer.removeAll(keepingCapacity: false) }
        var remaining = buffer
        if remaining.last == 0x0D {
            remaining.removeLast()
        }
        let text = String(data: remaining, encoding: .utf8)
        return (text?.isEmpty == false) ? text : nil
    }
}

/// Incremental SSE event accumulator built on `StreamLineParser`.
public struct SSEEvent: Equatable, Sendable {
    public let event: String?
    public let data: String

    public init(event: String?, data: String) {
        self.event = event
        self.data = data
    }
}

public struct SSEParser: Sendable {
    private var lineParser = StreamLineParser()
    private var currentEvent: String?
    private var currentDataLines: [String] = []

    public init() {}

    public mutating func append(_ chunk: Data) -> [SSEEvent] {
        let lines = lineParser.append(chunk)
        var events: [SSEEvent] = []
        for line in lines {
            if line.isEmpty {
                if let event = emitCurrent() {
                    events.append(event)
                }
                continue
            }
            if line.hasPrefix(":") {
                continue // SSE comment / keep-alive
            }
            if line.hasPrefix("event:") {
                let value = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                currentEvent = value
            } else if line.hasPrefix("data:") {
                var value = String(line.dropFirst(5))
                if value.hasPrefix(" ") {
                    value.removeFirst()
                }
                currentDataLines.append(value)
            }
        }
        return events
    }

    public mutating func flush() -> [SSEEvent] {
        var events: [SSEEvent] = []
        if let trailing = lineParser.flush() {
            if trailing.hasPrefix("data:") {
                var value = String(trailing.dropFirst(5))
                if value.hasPrefix(" ") { value.removeFirst() }
                currentDataLines.append(value)
            }
        }
        if let event = emitCurrent() {
            events.append(event)
        }
        return events
    }

    private mutating func emitCurrent() -> SSEEvent? {
        guard !currentDataLines.isEmpty else {
            currentEvent = nil
            return nil
        }
        let payload = currentDataLines.joined(separator: "\n")
        let evt = SSEEvent(event: currentEvent, data: payload)
        currentEvent = nil
        currentDataLines.removeAll(keepingCapacity: true)
        return evt
    }
}
