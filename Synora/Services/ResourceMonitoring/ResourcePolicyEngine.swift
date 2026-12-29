import Foundation

/// Recommended action produced by `ResourcePolicyEngine` (ADR-0015).
public enum ResourcePolicyAction: Equatable, Sendable {
    case none
    case warnHighMemoryPressure(message: String)
    case unloadIdleModels(modelNames: [String], reason: String)
}

/// Evaluates system resource snapshots against user-configured memory policies with
/// hysteresis, cooldown enforcement, active-request protection, and opt-in guardrails.
public struct ResourcePolicyEngine: Sendable {
    public private(set) var consecutiveHighPressureSamples: Int = 0
    public private(set) var lastUnloadActionDate: Date?

    public init() {}

    public mutating func evaluate(
        snapshot: SystemResourceSnapshot,
        policy: ResourcePolicyConfig,
        loadedModels: [LoadedModelInfo],
        activeInferenceModels: Set<String>,
        now: Date = Date()
    ) -> ResourcePolicyAction {
        let isHighPressure = snapshot.memoryPressure == .critical
            || snapshot.memoryPressure == .warning
            || snapshot.memoryUtilizationFraction >= 0.88

        if isHighPressure {
            consecutiveHighPressureSamples += 1
        } else {
            consecutiveHighPressureSamples = 0
            return .none
        }

        // Only consider automatic unloading if explicitly opted in by the user
        if policy.autoUnloadIdleOnSustainedPressure,
           consecutiveHighPressureSamples >= max(1, policy.sustainedPressureSampleCount) {
            // Respect cooldown window to prevent thrashing
            if let lastUnload = lastUnloadActionDate,
               now.timeIntervalSince(lastUnload) < policy.unloadCooldownSeconds {
                if policy.notifyOnHighMemoryPressure {
                    return .warnHighMemoryPressure(
                        message: "Memory pressure remains \(snapshot.memoryPressure.label.lowercased()) (cooldown active)."
                    )
                }
                return .none
            }

            // NEVER interrupt models with active inference requests
            let idleLoaded = loadedModels
                .map(\.name)
                .filter { !activeInferenceModels.contains($0) }

            if !idleLoaded.isEmpty {
                lastUnloadActionDate = now
                consecutiveHighPressureSamples = 0
                return .unloadIdleModels(
                    modelNames: idleLoaded,
                    reason: "Sustained \(snapshot.memoryPressure.label.lowercased()) memory pressure across \(policy.sustainedPressureSampleCount) samples."
                )
            }
        }

        if policy.notifyOnHighMemoryPressure {
            let pct = Int(snapshot.memoryUtilizationFraction * 100)
            return .warnHighMemoryPressure(
                message: "Unified memory pressure is \(snapshot.memoryPressure.label.lowercased()) (\(pct)% used)."
            )
        }

        return .none
    }
}
