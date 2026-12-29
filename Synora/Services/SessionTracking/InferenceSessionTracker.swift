import Foundation

public enum InferenceSessionStatus: String, Codable, Hashable, Sendable {
    case active
    case completed
    case cancelled
    case failed

    public var label: String {
        switch self {
        case .active: "Running"
        case .completed: "Completed"
        case .cancelled: "Cancelled"
        case .failed: "Failed"
        }
    }
}

/// Observable inference request (ADR-0014 & ADR-0024).
/// Explicitly distinguishes Synora-originated requests from opt-in proxy-routed external clients.
public struct InferenceSessionRecord: Hashable, Sendable, Identifiable {
    public let id: UUID
    public let conversationID: UUID?
    public let providerID: ProviderID
    public let providerName: String
    public let modelID: ModelID
    public let executionLocation: ExecutionLocation
    public let clientLabel: String
    public let isExternalProxy: Bool
    public let startedAt: Date
    public var endedAt: Date?
    public var status: InferenceSessionStatus
    public var timeToFirstTokenSeconds: Double?
    public var tokensPerSecond: Double?
    public var inputTokens: Int?
    public var outputTokens: Int?
    public var errorSummary: String?

    public var durationSeconds: Double {
        (endedAt ?? Date()).timeIntervalSince(startedAt)
    }

    public init(
        id: UUID,
        conversationID: UUID?,
        providerID: ProviderID,
        providerName: String,
        modelID: ModelID,
        executionLocation: ExecutionLocation,
        clientLabel: String = "Synora",
        isExternalProxy: Bool = false,
        startedAt: Date = Date(),
        endedAt: Date? = nil,
        status: InferenceSessionStatus = .active,
        timeToFirstTokenSeconds: Double? = nil,
        tokensPerSecond: Double? = nil,
        inputTokens: Int? = nil,
        outputTokens: Int? = nil,
        errorSummary: String? = nil
    ) {
        self.id = id
        self.conversationID = conversationID
        self.providerID = providerID
        self.providerName = providerName
        self.modelID = modelID
        self.executionLocation = executionLocation
        self.clientLabel = clientLabel
        self.isExternalProxy = isExternalProxy
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.status = status
        self.timeToFirstTokenSeconds = timeToFirstTokenSeconds
        self.tokensPerSecond = tokensPerSecond
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.errorSummary = errorSummary
    }
}

/// Tracks Synora-originated active and recent historical inference requests with bounded retention.
public actor InferenceSessionTracker {
    public let historyLimit: Int
    private var active: [UUID: InferenceSessionRecord] = [:]
    private var cancelHandlers: [UUID: @Sendable () -> Void] = [:]
    private var history: [InferenceSessionRecord] = []

    public init(historyLimit: Int = 200) {
        self.historyLimit = max(20, historyLimit)
    }

    public func beginSession(
        requestID: UUID,
        conversationID: UUID?,
        providerID: ProviderID,
        providerName: String,
        modelID: ModelID,
        executionLocation: ExecutionLocation,
        clientLabel: String = "Synora",
        isExternalProxy: Bool = false,
        onCancel: @escaping @Sendable () -> Void
    ) {
        let record = InferenceSessionRecord(
            id: requestID,
            conversationID: conversationID,
            providerID: providerID,
            providerName: providerName,
            modelID: modelID,
            executionLocation: executionLocation,
            clientLabel: clientLabel,
            isExternalProxy: isExternalProxy,
            startedAt: Date(),
            status: .active
        )
        active[requestID] = record
        cancelHandlers[requestID] = onCancel
    }

    public func finishSession(
        requestID: UUID,
        status: InferenceSessionStatus,
        metrics: InferenceMetrics? = nil,
        errorSummary: String? = nil
    ) {
        cancelHandlers.removeValue(forKey: requestID)
        guard var record = active.removeValue(forKey: requestID) else { return }
        record.endedAt = Date()
        record.status = status
        record.timeToFirstTokenSeconds = metrics?.timeToFirstTokenSeconds
        record.tokensPerSecond = metrics?.tokensPerSecond
        record.inputTokens = metrics?.usage?.inputTokens
        record.outputTokens = metrics?.usage?.outputTokens
        record.errorSummary = errorSummary

        history.insert(record, at: 0)
        if history.count > historyLimit {
            history.removeLast(history.count - historyLimit)
        }
    }

    public func cancelSession(requestID: UUID) {
        if let handler = cancelHandlers[requestID] {
            handler()
        }
    }

    /// Cancels all currently active Synora-originated and proxy-tracked inference sessions (Stage 2 shutdown).
    public func cancelAllActiveSessions() {
        let handlers = Array(cancelHandlers.values)
        for handler in handlers {
            handler()
        }
    }

    public func activeSessions() -> [InferenceSessionRecord] {
        active.values.sorted { $0.startedAt > $1.startedAt }
    }

    public func historicalSessions() -> [InferenceSessionRecord] {
        history
    }

    public func activeModelNames() -> Set<String> {
        Set(active.values.map(\.modelID.modelName))
    }

    public func clearHistory() {
        history.removeAll(keepingCapacity: true)
    }
}
