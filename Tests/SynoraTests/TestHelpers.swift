import Foundation
@testable import SynoraCore

/// Deterministic mocked HTTP transport for unit tests (zero network traffic, zero model downloads).
actor MockHTTPClient: HTTPClientProtocol {
    typealias DataHandler = @Sendable (URLRequest) async throws -> HTTPDataResponse
    typealias StreamHandler = @Sendable (URLRequest) async throws -> HTTPStreamResponse

    var recordedRequests: [URLRequest] = []
    private var dataHandler: DataHandler
    private var streamHandler: StreamHandler

    init(
        dataHandler: @escaping DataHandler = { _ in HTTPDataResponse(statusCode: 404, headers: [:], body: Data()) },
        streamHandler: @escaping StreamHandler = { _ in
            HTTPStreamResponse(statusCode: 404, headers: [:], chunks: AsyncThrowingStream { $0.finish() })
        }
    ) {
        self.dataHandler = dataHandler
        self.streamHandler = streamHandler
    }

    func setDataHandler(_ handler: @escaping DataHandler) {
        self.dataHandler = handler
    }

    func setStreamHandler(_ handler: @escaping StreamHandler) {
        self.streamHandler = handler
    }

    func data(for request: URLRequest) async throws -> HTTPDataResponse {
        recordedRequests.append(request)
        return try await dataHandler(request)
    }

    func stream(for request: URLRequest) async throws -> HTTPStreamResponse {
        recordedRequests.append(request)
        return try await streamHandler(request)
    }
}

struct MockExecutableChecker: ExecutableFileChecking {
    let executables: Set<String>
    let pathEnv: String

    init(executables: Set<String>, pathEnv: String = "") {
        self.executables = executables
        self.pathEnv = pathEnv
    }

    func isExecutable(atPath path: String) -> Bool {
        executables.contains(path)
    }

    func environmentPATH() -> String {
        pathEnv
    }
}

final class MockProcessHandle: ManagedProcessHandle, @unchecked Sendable {
    let processIdentifier: Int32
    var isRunning: Bool = true
    var terminateCallCount: Int = 0
    var onTerminateCallback: (@Sendable (Int32) -> Void)?

    init(pid: Int32 = 4242) {
        self.processIdentifier = pid
    }

    func terminate() {
        terminateCallCount += 1
        isRunning = false
        onTerminateCallback?(0)
    }

    func interrupt() {
        terminate()
    }

    func simulateCrash(exitCode: Int32 = 1) {
        isRunning = false
        onTerminateCallback?(exitCode)
    }
}

final class MockProcessLauncher: ProcessLauncher, @unchecked Sendable {
    var launchCount = 0
    var lastLaunchedPath: String?
    var lastLaunchedArguments: [String] = []
    var lastLaunchedEnv: [String: String] = [:]
    var portListening = false
    var versionOutput = "ollama version is 0.6.5"
    var nextHandleFactory: () -> MockProcessHandle = { MockProcessHandle(pid: 5150) }
    var lastHandle: MockProcessHandle?
    var onLaunchSideEffect: (@Sendable () -> Void)?

    func launch(
        executablePath: String,
        arguments: [String],
        environment: [String: String],
        onOutput: @escaping @Sendable (String) -> Void,
        onTermination: @escaping @Sendable (Int32) -> Void
    ) throws -> any ManagedProcessHandle {
        launchCount += 1
        lastLaunchedPath = executablePath
        lastLaunchedArguments = arguments
        lastLaunchedEnv = environment
        let handle = nextHandleFactory()
        handle.onTerminateCallback = onTermination
        lastHandle = handle
        onOutput("Listening on \(environment["OLLAMA_HOST"] ?? "127.0.0.1:11434")")
        onLaunchSideEffect?()
        return handle
    }

    func runCommandForOutput(executablePath: String, arguments: [String]) async throws -> String {
        versionOutput
    }

    func isPortListening(host: String, port: Int) -> Bool {
        portListening
    }
}

func makeChunkStream(_ chunks: [String], delayMilliseconds: Int = 0) -> AsyncThrowingStream<Data, Error> {
    AsyncThrowingStream { continuation in
        let task = Task {
            for str in chunks {
                if Task.isCancelled {
                    continuation.finish(throwing: CancellationError())
                    return
                }
                if delayMilliseconds > 0 {
                    try? await Task.sleep(for: .milliseconds(delayMilliseconds))
                }
                if let data = str.data(using: .utf8) {
                    continuation.yield(data)
                }
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
    }
}
