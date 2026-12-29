import Foundation

public struct MultimodalSchedulerPolicy: Codable, Hashable, Sendable {
    /// Limits concurrent heavy inference workloads (Language, Vision-Language, Speech Recognition).
    public var maxConcurrentHeavyWorkloads: Int
    /// Memory-Constrained Multimodal Mode enforces sequential STT -> LLM -> TTS execution on 16 GB Macs.
    public var sequentialMultimodalMode: Bool
    /// Optional release of idle speech models after transcription when memory pressure is elevated.
    public var releaseSpeechModelAfterTranscription: Bool
    /// Memory utilization fraction above which new heavy workloads emit a pressure warning.
    public var warningMemoryFraction: Double

    public init(
        maxConcurrentHeavyWorkloads: Int = 1,
        sequentialMultimodalMode: Bool = true,
        releaseSpeechModelAfterTranscription: Bool = true,
        warningMemoryFraction: Double = 0.85
    ) {
        self.maxConcurrentHeavyWorkloads = max(1, min(4, maxConcurrentHeavyWorkloads))
        self.sequentialMultimodalMode = sequentialMultimodalMode
        self.releaseSpeechModelAfterTranscription = releaseSpeechModelAfterTranscription
        self.warningMemoryFraction = max(0.5, min(0.95, warningMemoryFraction))
    }

    public static let conservative16GB = MultimodalSchedulerPolicy(
        maxConcurrentHeavyWorkloads: 1,
        sequentialMultimodalMode: true,
        releaseSpeechModelAfterTranscription: true,
        warningMemoryFraction: 0.85
    )
}

public enum ResourceSchedulerError: LocalizedError, Equatable, Sendable {
    case heavySlotBusy(activeLabel: String)

    public var errorDescription: String? {
        switch self {
        case .heavySlotBusy(let label):
            "Memory-constrained multimodal mode allows one heavy workload at a time (currently running: \(label)). Wait or cancel the active task first."
        }
    }
}

/// Centralized capability-aware multimodal resource scheduler (ADR-0036).
/// Coordinates language, vision, speech recognition, speech synthesis, OCR, and downloads without ever
/// interrupting active inference silently or hardcoding machine RAM assumptions.
public actor MultimodalResourceScheduler: ResourceScheduler {
    private var policy: MultimodalSchedulerPolicy
    private var active: [UUID: ResourceSlotTicket] = [:]
    private let logger: LogStore

    public init(policy: MultimodalSchedulerPolicy = .conservative16GB, logger: LogStore) {
        self.policy = policy
        self.logger = logger
    }

    public func currentPolicy() -> MultimodalSchedulerPolicy { policy }

    public func updatePolicy(_ newPolicy: MultimodalSchedulerPolicy) {
        self.policy = newPolicy
    }

    public func acquireSlot(kind: ScheduledWorkloadKind, modelLabel: String) async throws -> ResourceSlotTicket {
        let isHeavy = Self.isHeavyWorkload(kind)
        if isHeavy {
            let activeHeavy = active.values.filter { Self.isHeavyWorkload($0.kind) }
            let limit = policy.sequentialMultimodalMode ? 1 : policy.maxConcurrentHeavyWorkloads
            if activeHeavy.count >= limit, let first = activeHeavy.first {
                await logger.log(.warning, category: .resources, "Scheduler deferred \(kind.rawValue) (\(modelLabel)): heavy slot occupied by \(first.modelLabel).")
                throw ResourceSchedulerError.heavySlotBusy(activeLabel: first.modelLabel)
            }
        }
        let ticket = ResourceSlotTicket(kind: kind, modelLabel: modelLabel)
        active[ticket.id] = ticket
        return ticket
    }

    public func releaseSlot(_ ticket: ResourceSlotTicket) async {
        active.removeValue(forKey: ticket.id)
    }

    public func activeTickets() async -> [ResourceSlotTicket] {
        active.values.sorted { $0.acquiredAt < $1.acquiredAt }
    }

    public func hasActiveInference() -> Bool {
        active.values.contains { Self.isHeavyWorkload($0.kind) }
    }

    /// Releases all tracked scheduler slot reservations during shutdown or manual stop-all (Stage 4).
    public func releaseAllSlots() {
        active.removeAll()
    }

    private static func isHeavyWorkload(_ kind: ScheduledWorkloadKind) -> Bool {
        switch kind {
        case .languageInference, .visionInference, .speechRecognition:
            true
        case .speechSynthesis, .ocr, .artifactDownload:
            false
        }
    }
}
