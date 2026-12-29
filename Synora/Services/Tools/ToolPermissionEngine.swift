import Foundation

/// Explicit capability scope declared by every tool (ADR-0023).
/// Security invariant: NO capability ever grants access to `CredentialStore` or unrestricted shell execution.
public enum ToolCapabilityScope: Hashable, Codable, Sendable {
    case systemTelemetryRead
    case knowledgeBaseRead
    case readOnlyFile(directoryPath: String)
    case mcpServerTool(serverID: String, toolName: String)

    public var displayLabel: String {
        switch self {
        case .systemTelemetryRead: "Read System Telemetry"
        case .knowledgeBaseRead: "Search Local Knowledge Base"
        case .readOnlyFile(let dir): "Read-Only File (\(dir))"
        case .mcpServerTool(let server, let tool): "MCP Tool (\(server)/\(tool))"
        }
    }
}

public struct ToolDefinition: Hashable, Sendable, Identifiable {
    public var id: String { name }
    public let name: String
    public let description: String
    public let source: String
    public let scope: ToolCapabilityScope
    public let isReadOnly: Bool

    public init(
        name: String,
        description: String,
        source: String,
        scope: ToolCapabilityScope,
        isReadOnly: Bool = true
    ) {
        self.name = name
        self.description = description
        self.source = source
        self.scope = scope
        self.isReadOnly = isReadOnly
    }
}

public enum ToolApprovalStatus: String, Codable, Hashable, Sendable {
    case pendingApproval
    case approved
    case denied
    case executed
    case failed

    public var label: String {
        switch self {
        case .pendingApproval: "Awaiting Approval"
        case .approved: "Approved"
        case .denied: "Denied"
        case .executed: "Executed"
        case .failed: "Failed"
        }
    }
}

public struct ToolInvocationRequest: Hashable, Sendable, Identifiable {
    public let id: UUID
    public let toolName: String
    public let source: String
    public let scope: ToolCapabilityScope
    public let arguments: [String: String]
    public let requestedAt: Date
    public var status: ToolApprovalStatus
    public var outputSummary: String?

    public init(
        id: UUID = UUID(),
        toolName: String,
        source: String,
        scope: ToolCapabilityScope,
        arguments: [String: String],
        requestedAt: Date = Date(),
        status: ToolApprovalStatus = .pendingApproval,
        outputSummary: String? = nil
    ) {
        self.id = id
        self.toolName = toolName
        self.source = source
        self.scope = scope
        self.arguments = arguments
        self.requestedAt = requestedAt
        self.status = status
        self.outputSummary = outputSummary
    }
}

public enum ToolPermissionError: LocalizedError, Equatable, Sendable {
    case approvalRequired(requestID: UUID)
    case deniedByUser
    case pathOutsideAllowedDirectories(String)
    case sensitivePathBlocked(String)
    case unknownTool(String)
    case invalidArguments(String)

    public var errorDescription: String? {
        switch self {
        case .approvalRequired:
            "Explicit user approval is required before executing this tool."
        case .deniedByUser:
            "Tool invocation was denied by the user."
        case .pathOutsideAllowedDirectories(let path):
            "Access blocked: '\(path)' is outside user-authorized read-only directories."
        case .sensitivePathBlocked(let path):
            "Access blocked for security: '\(path)' matches a protected credential or secret path."
        case .unknownTool(let name):
            "Unknown tool '\(name)'."
        case .invalidArguments(let detail):
            "Invalid tool arguments: \(detail)"
        }
    }
}

/// Capability-based tool authorization engine enforcing ADR-0023 boundaries.
/// Every tool call is audited, credentials are never exposed, and execution requires explicit approval
/// or an explicit session-scoped read-only grant.
public actor ToolPermissionEngine {
    public static let builtInToolDefinitions: [ToolDefinition] = [
        ToolDefinition(
            name: "synora_system_snapshot",
            description: "Reads current macOS unified memory, memory pressure, swap, and CPU telemetry.",
            source: "Built-in",
            scope: .systemTelemetryRead,
            isReadOnly: true
        ),
        ToolDefinition(
            name: "synora_kb_search",
            description: "Searches Synora's offline Local Knowledge Base for matching document excerpts.",
            source: "Built-in",
            scope: .knowledgeBaseRead,
            isReadOnly: true
        ),
        ToolDefinition(
            name: "synora_read_file",
            description: "Reads a UTF-8 text file strictly inside user-authorized read-only directories.",
            source: "Built-in",
            scope: .readOnlyFile(directoryPath: "Authorized Roots"),
            isReadOnly: true
        )
    ]

    private static let blockedSensitivePatterns: [String] = [
        "/.ssh/", "/.aws/", "/.gnupg/", "/keychains/", ".env", "id_rsa", "id_ed25519", ".p12", ".pem"
    ]

    private var allowedReadDirectories: [String]
    private var sessionApprovedTools: Set<String> = []
    private var pendingRequests: [UUID: ToolInvocationRequest] = [:]
    private var auditTrail: [ToolInvocationRequest] = []
    private let resourceMonitor: SystemResourceMonitor
    private let knowledgeBase: LocalKnowledgeBaseService
    private let logger: LogStore

    public init(
        allowedReadDirectories: [String] = [],
        resourceMonitor: SystemResourceMonitor,
        knowledgeBase: LocalKnowledgeBaseService,
        logger: LogStore
    ) {
        self.allowedReadDirectories = allowedReadDirectories.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        self.resourceMonitor = resourceMonitor
        self.knowledgeBase = knowledgeBase
        self.logger = logger
    }

    public func currentAllowedDirectories() -> [String] { allowedReadDirectories }
    public func currentPendingRequests() -> [ToolInvocationRequest] {
        pendingRequests.values.sorted { $0.requestedAt > $1.requestedAt }
    }
    public func currentAuditTrail() -> [ToolInvocationRequest] { auditTrail }
    public func currentSessionApprovedTools() -> Set<String> { sessionApprovedTools }

    public func addAllowedReadDirectory(_ path: String) async throws {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/"), !trimmed.contains("..") else {
            throw ToolPermissionError.invalidArguments("Directory path must be an absolute path without '..'.")
        }
        let normalized = URL(fileURLWithPath: trimmed).standardizedFileURL.path
        if !allowedReadDirectories.contains(normalized) {
            allowedReadDirectories.append(normalized)
            await logger.log(.info, category: .security, "Granted read-only tool directory scope: \(normalized)")
        }
    }

    public func removeAllowedReadDirectory(_ path: String) {
        allowedReadDirectories.removeAll { $0 == path }
    }

    public func grantSessionApproval(forToolName name: String) {
        sessionApprovedTools.insert(name)
    }

    public func revokeAllSessionApprovals() {
        sessionApprovedTools.removeAll()
    }

    /// Submits a tool invocation for explicit user approval (ADR-0023).
    public func submitRequest(
        toolName: String,
        source: String,
        scope: ToolCapabilityScope,
        arguments: [String: String]
    ) async -> ToolInvocationRequest {
        let req = ToolInvocationRequest(
            toolName: toolName,
            source: source,
            scope: scope,
            arguments: arguments,
            status: sessionApprovedTools.contains(toolName) ? .approved : .pendingApproval
        )
        pendingRequests[req.id] = req
        await logger.log(.info, category: .security, "Tool request queued: \(toolName) (\(scope.displayLabel)) [status=\(req.status.rawValue)]")
        return req
    }

    public func denyRequest(id: UUID) async {
        guard var req = pendingRequests.removeValue(forKey: id) else { return }
        req.status = .denied
        req.outputSummary = "Denied by user."
        appendAudit(req)
        await logger.log(.info, category: .security, "User denied tool request '\(req.toolName)'.")
    }

    /// Approves and executes a built-in safe read-only tool request cleanly.
    public func approveAndExecuteBuiltIn(
        requestID: UUID,
        rememberForSession: Bool = false
    ) async throws -> ToolInvocationRequest {
        guard var req = pendingRequests.removeValue(forKey: requestID) else {
            throw ToolPermissionError.unknownTool("Request not found")
        }
        if rememberForSession {
            sessionApprovedTools.insert(req.toolName)
        }
        req.status = .approved

        do {
            let output = try await executeBuiltInTool(name: req.toolName, arguments: req.arguments)
            req.status = .executed
            req.outputSummary = output
            appendAudit(req)
            await logger.log(.info, category: .security, "Executed approved tool '\(req.toolName)'.")
            return req
        } catch {
            req.status = .failed
            req.outputSummary = error.localizedDescription
            appendAudit(req)
            throw error
        }
    }

    /// Validates that a file path resides strictly inside an authorized read-only directory
    /// and does not touch protected secret/credential locations.
    public func validateReadableFilePath(_ rawPath: String) throws -> URL {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/"), !trimmed.contains("\0") else {
            throw ToolPermissionError.invalidArguments("File path must be absolute.")
        }
        let resolved = URL(fileURLWithPath: trimmed).resolvingSymlinksInPath().standardizedFileURL
        let lowerPath = resolved.path.lowercased()

        for pattern in Self.blockedSensitivePatterns where lowerPath.contains(pattern) {
            throw ToolPermissionError.sensitivePathBlocked(resolved.path)
        }

        let isInsideAllowedRoot = allowedReadDirectories.contains { root in
            let resolvedRoot = URL(fileURLWithPath: root).resolvingSymlinksInPath().standardizedFileURL.path
            return resolved.path == resolvedRoot || resolved.path.hasPrefix(resolvedRoot + "/")
        }
        guard isInsideAllowedRoot else {
            throw ToolPermissionError.pathOutsideAllowedDirectories(resolved.path)
        }
        return resolved
    }

    private func executeBuiltInTool(name: String, arguments: [String: String]) async throws -> String {
        switch name {
        case "synora_system_snapshot":
            let snap = await resourceMonitor.sampleNow()
            return """
            Unified Memory: \(SynoraFormatter.bytes(snap.usedMemoryBytes)) / \(SynoraFormatter.bytes(snap.totalMemoryBytes))
            Memory Pressure: \(snap.memoryPressure.label)
            Swap Used: \(SynoraFormatter.bytes(snap.swapUsedBytes))
            CPU: \(snap.cpuUtilizationPercent.map(SynoraFormatter.percent) ?? "Sampling")
            GPU: Unavailable (unprivileged API boundary)
            """
        case "synora_kb_search":
            let query = arguments["query"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !query.isEmpty else { throw ToolPermissionError.invalidArguments("Missing 'query' argument.") }
            let hits = try await knowledgeBase.search(query: query, topK: 4)
            if hits.isEmpty {
                return "No matching excerpts found in Local Knowledge Base."
            }
            return LocalKnowledgeBaseService.formatContextBlock(hits: hits)
        case "synora_read_file":
            guard let path = arguments["path"] else {
                throw ToolPermissionError.invalidArguments("Missing 'path' argument.")
            }
            let safeURL = try validateReadableFilePath(path)
            let data = try Data(contentsOf: safeURL)
            guard data.count <= 256 * 1024 else {
                throw ToolPermissionError.invalidArguments("File exceeds 256 KB read tool cap.")
            }
            guard let text = String(data: data, encoding: .utf8) else {
                throw ToolPermissionError.invalidArguments("File is not valid UTF-8 text.")
            }
            return SecretRedactor.redact(text)
        default:
            throw ToolPermissionError.unknownTool(name)
        }
    }

    private func appendAudit(_ req: ToolInvocationRequest) {
        auditTrail.insert(req, at: 0)
        if auditTrail.count > 200 {
            auditTrail.removeLast(auditTrail.count - 200)
        }
    }
}
