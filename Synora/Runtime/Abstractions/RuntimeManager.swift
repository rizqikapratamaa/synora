import Darwin
import Foundation

/// Abstract handle to a managed OS subprocess for deterministic unit testing and safe ownership (ADR-0005, ADR-0044).
public protocol ManagedProcessHandle: AnyObject, Sendable {
    var processIdentifier: Int32 { get }
    var isRunning: Bool { get }
    func terminate()
    func interrupt()
    /// Escalated forced termination invoked ONLY after verified ownership re-check when graceful SIGTERM times out (ADR-0046).
    func forceTerminate()
}

extension ManagedProcessHandle {
    public func forceTerminate() {
        terminate()
    }
}

/// Abstract process launcher backed by `Foundation.Process` in production and mocks in tests.
/// NEVER invokes a shell; arguments are passed strictly as structured arrays.
public protocol ProcessLauncher: Sendable {
    func launch(
        executablePath: String,
        arguments: [String],
        environment: [String: String],
        onOutput: @escaping @Sendable (String) -> Void,
        onTermination: @escaping @Sendable (Int32) -> Void
    ) throws -> any ManagedProcessHandle

    func runCommandForOutput(
        executablePath: String,
        arguments: [String]
    ) async throws -> String

    func isPortListening(host: String, port: Int) -> Bool
}

/// Runtime lifecycle protocol implemented ONLY by local runtime managers (never cloud providers, ADR-0004).
public protocol RuntimeManager: Sendable {
    var runtimeName: String { get }
    func discoverInstallation() async -> RuntimeInstallation?
    func refreshStatus() async -> RuntimeLifecycleState
    func checkHealth() async -> RuntimeHealth
    func start() async throws -> RuntimeLifecycleState
    func stop() async throws -> RuntimeLifecycleState
    func restart() async throws -> RuntimeLifecycleState
}

// MARK: - Production Foundation.Process Implementation

public final class FoundationProcessHandle: ManagedProcessHandle, @unchecked Sendable {
    private let process: Process

    public init(process: Process) {
        self.process = process
    }

    public var processIdentifier: Int32 {
        process.processIdentifier
    }

    public var isRunning: Bool {
        process.isRunning
    }

    public func terminate() {
        if process.isRunning {
            process.terminate()
        }
    }

    public func interrupt() {
        if process.isRunning {
            process.interrupt()
        }
    }

    public func forceTerminate() {
        let pid = process.processIdentifier
        guard process.isRunning, pid > 1 else { return }
        _ = Darwin.kill(pid, SIGKILL)
    }
}

public final class FoundationProcessLauncher: ProcessLauncher, Sendable {
    public init() {}

    public func launch(
        executablePath: String,
        arguments: [String],
        environment: [String: String],
        onOutput: @escaping @Sendable (String) -> Void,
        onTermination: @escaping @Sendable (Int32) -> Void
    ) throws -> any ManagedProcessHandle {
        let validated = try InputValidator.validateExecutablePath(executablePath, checkFileSystem: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: validated)
        process.arguments = arguments

        var mergedEnv = ProcessInfo.processInfo.environment
        for (k, v) in environment {
            mergedEnv[k] = v
        }
        process.environment = mergedEnv

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            if let text = String(data: data, encoding: .utf8) {
                for line in text.split(whereSeparator: \.isNewline) {
                    onOutput(String(line))
                }
            }
        }

        process.terminationHandler = { proc in
            pipe.fileHandleForReading.readabilityHandler = nil
            onTermination(proc.terminationStatus)
        }

        try process.run()
        return FoundationProcessHandle(process: process)
    }

    public func runCommandForOutput(
        executablePath: String,
        arguments: [String]
    ) async throws -> String {
        let validated = try InputValidator.validateExecutablePath(executablePath, checkFileSystem: true)
        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: validated)
            process.arguments = arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            process.terminationHandler = { _ in
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let output = String(data: data, encoding: .utf8) ?? ""
                continuation.resume(returning: output.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    public func isPortListening(host: String, port: Int) -> Bool {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        let ip = (host == "localhost") ? "127.0.0.1" : host
        guard inet_pton(AF_INET, ip, &addr.sin_addr) == 1 else {
            return false
        }

        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var timeout = timeval(tv_sec: 0, tv_usec: 250_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        let result = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }
}
