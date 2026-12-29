import Foundation

public enum RoutingDecision: Equatable, Sendable {
    case allowed(modelID: ModelID, explanation: String)
    case requiresLocalToCloudConsent(targetModel: ModelID, targetProviderName: String, explanation: String)
    case blocked(reason: String)
}

/// Privacy-aware model routing and transfer authorization gate (ADR-0018 & ADR-0019).
/// Manual selection is always the default; never silently routes local content to billable cloud providers.
public struct ModelRouter: Sendable {
    public init() {}

    /// Validates whether a conversation may execute inference on `targetModel`.
    public func evaluateDispatch(
        conversation: Conversation,
        targetModel: ModelDescriptor,
        localOnlyMode: Bool
    ) -> RoutingDecision {
        // 1. Strict Local-Only Mode unconditionally blocks cloud transmission.
        if localOnlyMode && targetModel.executionLocation == .cloud {
            return .blocked(
                reason: "Strict Local-Only Mode is enabled. Requests to \(targetModel.providerName) (\(targetModel.displayName)) are blocked."
            )
        }

        // 2. Switching a local conversation with existing messages to a cloud model requires explicit consent.
        if targetModel.executionLocation == .cloud
            && conversation.privacyClassification == .localOnly
            && !conversation.messages.isEmpty {
            return .requiresLocalToCloudConsent(
                targetModel: targetModel.id,
                targetProviderName: targetModel.providerName,
                explanation: "This conversation contains local-only messages. Explicit authorization is required before transmitting conversation history to \(targetModel.providerName)."
            )
        }

        return .allowed(
            modelID: targetModel.id,
            explanation: "Dispatched to \(targetModel.displayName) via \(targetModel.providerName) (\(targetModel.executionLocation.displayName))."
        )
    }

    /// Opt-in advisory recommendation that respects privacy, local-only mode, memory pressure, and context capacity.
    /// Never silently upgrades to a billable cloud provider without explicit authorization.
    public func recommendModel(
        availableModels: [ModelDescriptor],
        conversation: Conversation,
        localOnlyMode: Bool,
        memoryPressure: MemoryPressureLevel,
        requiredContextTokens: Int,
        allowCloudRecommendations: Bool
    ) -> (model: ModelDescriptor, reason: String)? {
        let localCandidates = availableModels.filter { $0.executionLocation == .local && $0.isAvailable }

        // Prefer already-loaded local model if memory pressure is elevated or it fits context
        if let loaded = localCandidates.first(where: { $0.installStatus == .loaded }) {
            let ctxOk = loaded.contextCapacity.map { $0 >= requiredContextTokens } ?? true
            if ctxOk {
                return (loaded, "Already loaded in unified memory (\(loaded.displayName)); avoids model reload overhead.")
            }
        }

        if let local = localCandidates.first {
            if memoryPressure == .critical {
                return (local, "Local model selected to preserve privacy; warning: unified memory pressure is critical.")
            }
            return (local, "Local model selected first to preserve privacy and avoid external API charges.")
        }

        // Only recommend cloud if user explicitly opted in and Local-Only Mode is off
        guard !localOnlyMode, allowCloudRecommendations else { return nil }
        if let cloud = availableModels.first(where: { $0.executionLocation == .cloud && $0.isAvailable }) {
            return (cloud, "No local model available; cloud model recommended (explicit consent required if conversation has local history).")
        }
        return nil
    }
}
