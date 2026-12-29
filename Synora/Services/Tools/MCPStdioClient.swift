import Foundation

/// User-configured local stdio Model Context Protocol (MCP) server entry (ADR-0025).
public struct MCPServerConfig: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public var displayName: String
    public var executablePath: String
    public var arguments: [String]
    public var isEnabled: Bool

    public init(
        id: String = UUID().uuidString,
        displayName: String,
        executablePath: String,
        arguments: [String] = [],
        isEnabled: Bool = true
    ) {
        self.id = id
        self.displayName = displayName
        self.executablePath = executablePath
        self.arguments = arguments
        self.isEnabled = isEnabled
    }
}

public struct MCPDiscoveredTool: Codable, Hashable, Sendable, Identifiable {
    public var id: String { "\(serverID)::\(name)" }
    public let serverID: String
    public let serverName: String
    public let name: String
    public let description: String

    public init(serverID: String, serverName: String, name: String, description: String) {
        self.serverID = serverID
        self.serverName = serverName
        self.name = name
        self.description = description
    }
}

public enum MCPClientError: LocalizedError, Equatable, Sendable {
    case invalidExecutable(String)
    case protocolError(String)
    case serverExited(Int32)

    public var errorDescription: String? {
        switch self {
        case .invalidExecutable(let msg): "Invalid MCP server executable: \(msg)"
        case .protocolError(let msg): "MCP JSON-RPC error: \(msg)"
        case .serverExited(let code): "MCP server exited with code \(code)."
        }
    }
}

/// Pure, testable JSON-RPC 2.0 codec for Model Context Protocol (`initialize`, `tools/list`, `tools/call`).
public enum MCPJSONRPCCodec {
    public static func encodeInitialize(requestID: Int = 1) throws -> Data {
        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": requestID,
            "method": "initialize",
            "params": [
                "protocolVersion": "2024-11-05",
                "capabilities": [:],
                "clientInfo": ["name": "Synora", "version": "0.1.0"]
            ]
        ]
        var data = try JSONSerialization.data(withJSONObject: payload)
        data.append(0x0A)
        return data
    }

    public static func encodeListTools(requestID: Int = 2) throws -> Data {
        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": requestID,
            "method": "tools/list",
            "params": [:]
        ]
        var data = try JSONSerialization.data(withJSONObject: payload)
        data.append(0x0A)
        return data
    }

    public static func encodeCallTool(
        requestID: Int = 3,
        name: String,
        arguments: [String: String]
    ) throws -> Data {
        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": requestID,
            "method": "tools/call",
            "params": [
                "name": name,
                "arguments": arguments
            ]
        ]
        var data = try JSONSerialization.data(withJSONObject: payload)
        data.append(0x0A)
        return data
    }

    public static func decodeToolsList(
        from jsonLine: Data,
        serverID: String,
        serverName: String
    ) throws -> [MCPDiscoveredTool] {
        guard let root = try JSONSerialization.jsonObject(with: jsonLine) as? [String: Any] else {
            throw MCPClientError.protocolError("Invalid JSON-RPC response object.")
        }
        if let err = root["error"] as? [String: Any], let msg = err["message"] as? String {
            throw MCPClientError.protocolError(msg)
        }
        guard let result = root["result"] as? [String: Any],
              let tools = result["tools"] as? [[String: Any]] else {
            return []
        }
        return tools.compactMap { item in
            guard let name = item["name"] as? String, !name.isEmpty else { return nil }
            let desc = item["description"] as? String ?? ""
            return MCPDiscoveredTool(serverID: serverID, serverName: serverName, name: name, description: desc)
        }
    }

    public static func decodeToolCallResult(from jsonLine: Data) throws -> String {
        guard let root = try JSONSerialization.jsonObject(with: jsonLine) as? [String: Any] else {
            throw MCPClientError.protocolError("Invalid JSON-RPC tool response.")
        }
        if let err = root["error"] as? [String: Any], let msg = err["message"] as? String {
            throw MCPClientError.protocolError(msg)
        }
        guard let result = root["result"] as? [String: Any],
              let content = result["content"] as? [[String: Any]] else {
            return ""
        }
        let texts = content.compactMap { $0["text"] as? String }
        return SecretRedactor.redact(texts.joined(separator: "\n"))
    }
}

/// Minimal, scrubbed-environment stdio MCP client using structured `Foundation.Process` arguments.
/// NEVER passes Synora Keychain secrets or cloud API keys to child MCP processes (ADR-0023).
public actor MCPStdioClient {
    private let logger: LogStore
    private let processRegistry: ManagedProcessRegistry?
    private var activeProcesses: [UUID: Process] = [:]

    public init(logger: LogStore, processRegistry: ManagedProcessRegistry? = nil) {
        self.logger = logger
        self.processRegistry = processRegistry
    }

    /// Terminates any in-flight MCP stdio worker subprocesses cleanly during Stage 2/5 shutdown.
    public func cancelAllActiveProcesses() async {
        let running = activeProcesses
        activeProcesses.removeAll()
        for (id, proc) in running {
            if proc.isRunning {
                proc.terminate()
            }
            if let registry = processRegistry {
                await registry.unregister(pid: proc.processIdentifier)
            }
            _ = id
        }
    }

    /// Safe minimal environment for child MCP processes — explicitly excludes API keys.
    public nonisolated static func scrubbedEnvironment() -> [String: String] {
        let env = ProcessInfo.processInfo.environment
        var safe: [String: String] = [:]
        for key in ["PATH", "HOME", "USER", "LANG", "LC_ALL", "TMPDIR"] {
            if let val = env[key] { safe[key] = val }
        }
        return safe
    }

    /// Discovers tools exposed by a local stdio MCP server via `initialize` + `tools/list`.
    public func discoverTools(for config: MCPServerConfig) async throws -> [MCPDiscoveredTool] {
        let validatedPath: String
        do {
            validatedPath = try InputValidator.validateExecutablePath(config.executablePath, checkFileSystem: true)
        } catch {
            throw MCPClientError.invalidExecutable(error.localizedDescription)
        }

        let initMsg = try MCPJSONRPCCodec.encodeInitialize(requestID: 1)
        let listMsg = try MCPJSONRPCCodec.encodeListTools(requestID: 2)
        var inputPayload = Data()
        inputPayload.append(initMsg)
        inputPayload.append(listMsg)

        let lines = try await runOneShotStdioSession(
            executablePath: validatedPath,
            arguments: config.arguments,
            stdinPayload: inputPayload
        )

        for line in lines.reversed() {
            if let data = line.data(using: .utf8),
               let parsed = try? MCPJSONRPCCodec.decodeToolsList(from: data, serverID: config.id, serverName: config.displayName),
               !parsed.isEmpty {
                await logger.log(.info, category: .security, "Discovered \(parsed.count) MCP tool(s) from '\(config.displayName)'.")
                return parsed
            }
        }
        return []
    }

    /// Invokes a single user-approved MCP tool over stdio.
    public func callApprovedTool(
        on config: MCPServerConfig,
        toolName: String,
        arguments: [String: String]
    ) async throws -> String {
        let validatedPath: String
        do {
            validatedPath = try InputValidator.validateExecutablePath(config.executablePath, checkFileSystem: true)
        } catch {
            throw MCPClientError.invalidExecutable(error.localizedDescription)
        }

        let initMsg = try MCPJSONRPCCodec.encodeInitialize(requestID: 1)
        let callMsg = try MCPJSONRPCCodec.encodeCallTool(requestID: 2, name: toolName, arguments: arguments)
        var inputPayload = Data()
        inputPayload.append(initMsg)
        inputPayload.append(callMsg)

        let lines = try await runOneShotStdioSession(
            executablePath: validatedPath,
            arguments: config.arguments,
            stdinPayload: inputPayload
        )
        for line in lines.reversed() {
            if let data = line.data(using: .utf8),
               let text = try? MCPJSONRPCCodec.decodeToolCallResult(from: data),
               !text.isEmpty {
                return text
            }
        }
        return ""
    }

    private func trackProcess(_ process: Process, token: UUID) {
        activeProcesses[token] = process
    }

    private func untrackProcess(token: UUID) {
        activeProcesses.removeValue(forKey: token)
    }

    private func runOneShotStdioSession(
        executablePath: String,
        arguments: [String],
        stdinPayload: Data
    ) async throws -> [String] {
        let token = UUID()
        let registry = self.processRegistry
        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = arguments
            process.environment = Self.scrubbedEnvironment()

            let inPipe = Pipe()
            let outPipe = Pipe()
            process.standardInput = inPipe
            process.standardOutput = outPipe
            process.standardError = Pipe()

            process.terminationHandler = { [weak self] proc in
                let pid = proc.processIdentifier
                Task {
                    await self?.untrackProcess(token: token)
                    await registry?.unregister(pid: pid)
                }
                let data = outPipe.fileHandleForReading.readDataToEndOfFile()
                let output = String(data: data, encoding: .utf8) ?? ""
                let lines = output.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                if proc.terminationStatus == 0 || !lines.isEmpty {
                    continuation.resume(returning: lines)
                } else {
                    continuation.resume(throwing: MCPClientError.serverExited(proc.terminationStatus))
                }
            }

            do {
                try process.run()
                let pid = process.processIdentifier
                Task {
                    self.trackProcess(process, token: token)
                    await registry?.register(
                        resourceID: "mcp-stdio-\(token.uuidString.prefix(8))",
                        resourceType: .mcpWorker,
                        providerID: "mcp",
                        runtimeID: "mcp-stdio",
                        pid: pid,
                        executablePath: executablePath
                    )
                }
                inPipe.fileHandleForWriting.write(stdinPayload)
                try? inPipe.fileHandleForWriting.close()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}
