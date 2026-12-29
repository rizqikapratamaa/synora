import Foundation

public enum ContextBudgetStatus: Equatable, Sendable {
    case healthy
    case warning(percentUsed: Double)
    case critical(percentUsed: Double)
}

public struct ContextAssessment: Equatable, Sendable {
    public let estimatedPromptTokens: Int
    public let configuredContextCapacity: Int
    public let utilizationFraction: Double
    public let status: ContextBudgetStatus
    public let provenance: MetadataProvenance
    public let droppedMessageCount: Int

    public var isOverBudget: Bool {
        estimatedPromptTokens > configuredContextCapacity
    }
}

/// Manages context window accounting and explicit trimming without ever mutating persisted history (ADR-0011).
public struct ContextManager: Sendable {
    public init() {}

    public func assess(
        systemPrompt: String,
        messages: [ChatMessage],
        configuredContextLength: Int
    ) -> ContextAssessment {
        let capacity = max(512, configuredContextLength)
        let inferenceMessages = messages
            .filter { $0.completionStatus == .completed || $0.role == .user }
            .map { InferenceMessage(role: $0.role, content: $0.content, attachments: $0.attachments) }

        let estimated = TokenEstimator.estimateConversationTokens(
            systemPrompt: systemPrompt,
            messages: inferenceMessages
        )
        let fraction = Double(estimated) / Double(capacity)
        let status: ContextBudgetStatus
        if fraction >= 0.95 {
            status = .critical(percentUsed: fraction * 100)
        } else if fraction >= 0.80 {
            status = .warning(percentUsed: fraction * 100)
        } else {
            status = .healthy
        }

        return ContextAssessment(
            estimatedPromptTokens: estimated,
            configuredContextCapacity: capacity,
            utilizationFraction: fraction,
            status: status,
            provenance: .estimated,
            droppedMessageCount: 0
        )
    }

    /// Explicitly trims oldest non-system turns to fit within `targetTokenBudget`,
    /// preserving full persisted history in `Conversation.messages`.
    public func buildTransmittedMessages(
        systemPrompt: String,
        messages: [ChatMessage],
        configuredContextLength: Int,
        allowTrimming: Bool
    ) -> (messages: [InferenceMessage], droppedCount: Int, estimatedTokens: Int) {
        let all = messages
            .filter { ($0.completionStatus == .completed || $0.role == .user) && (!$0.content.isEmpty || !$0.attachments.isEmpty) }
            .map { InferenceMessage(role: $0.role, content: $0.content, attachments: $0.attachments) }

        let fullEstimate = TokenEstimator.estimateConversationTokens(systemPrompt: systemPrompt, messages: all)
        guard allowTrimming, fullEstimate > configuredContextLength, all.count > 1 else {
            return (all, 0, fullEstimate)
        }

        // Reserve ~15% headroom for assistant generation while preserving at least the most recent user turn.
        let promptBudget = max(256, Int(Double(configuredContextLength) * 0.85))
        var kept: [InferenceMessage] = []
        var running = TokenEstimator.basePromptOverheadTokens
        if !systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            running += TokenEstimator.estimateTokens(for: systemPrompt) + TokenEstimator.perMessageOverheadTokens
        }

        for msg in all.reversed() {
            let cost = TokenEstimator.estimateTokens(for: msg.content) + TokenEstimator.perMessageOverheadTokens
            if kept.isEmpty || (running + cost) <= promptBudget {
                kept.insert(msg, at: 0)
                running += cost
            } else {
                break
            }
        }

        let dropped = max(0, all.count - kept.count)
        return (kept, dropped, running)
    }
}
