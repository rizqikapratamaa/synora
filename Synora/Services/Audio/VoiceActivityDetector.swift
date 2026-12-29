import Foundation

public struct VADConfig: Codable, Hashable, Sendable {
    public var isEnabled: Bool
    /// Normalized RMS speech onset threshold (0.01...0.50).
    public var speechThreshold: Float
    /// Trailing silence duration before signaling speech end (seconds).
    public var silenceDurationSeconds: TimeInterval
    /// Minimum speech duration required before silence can end a turn (seconds).
    public var minSpeechDurationSeconds: TimeInterval
    /// Hard safety cap on a single auto-detected utterance (seconds).
    public var maxUtteranceDurationSeconds: TimeInterval

    public init(
        isEnabled: Bool = false,
        speechThreshold: Float = 0.08,
        silenceDurationSeconds: TimeInterval = 1.4,
        minSpeechDurationSeconds: TimeInterval = 0.5,
        maxUtteranceDurationSeconds: TimeInterval = 60
    ) {
        self.isEnabled = isEnabled
        self.speechThreshold = max(0.01, min(0.50, speechThreshold))
        self.silenceDurationSeconds = max(0.4, min(5.0, silenceDurationSeconds))
        self.minSpeechDurationSeconds = max(0.2, min(3.0, minSpeechDurationSeconds))
        self.maxUtteranceDurationSeconds = max(5.0, min(180.0, maxUtteranceDurationSeconds))
    }
}

/// Lightweight native RMS/energy Voice Activity Detector (Section 11).
/// Strictly suppresses triggers while assistant speech synthesis is playing to prevent feedback loops.
/// Limitation: Energy-based VAD can false-trigger in loud ambient noise; users can always override manually.
public actor EnergyVoiceActivityDetector: VoiceActivityDetectionProvider {
    private var config: VADConfig
    private var isInSpeech = false
    private var speechStartTime: Date?
    private var silenceStartTime: Date?

    public init(config: VADConfig = VADConfig()) {
        self.config = config
    }

    public func updateConfig(_ newConfig: VADConfig) {
        self.config = newConfig
    }

    public func reset() {
        isInSpeech = false
        speechStartTime = nil
        silenceStartTime = nil
    }

    public func evaluate(
        rmsLevel: Float,
        timestamp: Date = Date(),
        isAssistantSpeaking: Bool
    ) -> VADDecision {
        // Prevent assistant playback from re-triggering recording (ADR-0032)
        if isAssistantSpeaking {
            reset()
            return .suppressedDuringPlayback
        }

        let aboveThreshold = rmsLevel >= config.speechThreshold

        if !isInSpeech {
            if aboveThreshold {
                isInSpeech = true
                speechStartTime = timestamp
                silenceStartTime = nil
                return .speechStarted
            }
            return .silence
        }

        // Currently in speech
        let speechElapsed = speechStartTime.map { timestamp.timeIntervalSince($0) } ?? 0
        if speechElapsed >= config.maxUtteranceDurationSeconds {
            reset()
            return .speechEnded
        }

        if aboveThreshold {
            silenceStartTime = nil
            return .speechContinuing
        }

        // Below threshold -> accumulate trailing silence
        if silenceStartTime == nil {
            silenceStartTime = timestamp
        }
        let silentElapsed = silenceStartTime.map { timestamp.timeIntervalSince($0) } ?? 0
        if speechElapsed >= config.minSpeechDurationSeconds && silentElapsed >= config.silenceDurationSeconds {
            reset()
            return .speechEnded
        }
        return .speechContinuing
    }
}
