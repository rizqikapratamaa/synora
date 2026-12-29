@preconcurrency import AVFoundation
import Foundation
import Observation

/// Native macOS Text-to-Speech service built on `AVSpeechSynthesizer` (ADR-0031).
/// Only marks voices as verified offline when present in local system speech voices.
@MainActor
@Observable
public final class NativeSpeechSynthesisService: NSObject, SpeechSynthesisProvider, @unchecked Sendable {
    public nonisolated let providerID: ProviderID = .appleTTS
    public nonisolated let displayName = "Apple Speech (AVSpeechSynthesizer)"
    public nonisolated let executionLocation: ExecutionLocation = .nativeOS

    public var playbackState: SpeechPlaybackState = .idle
    public var voices: [SpeechSynthesisVoiceInfo] = []
    public var lastMetrics: SpeechSynthesisMetrics?

    private let synthesizer = AVSpeechSynthesizer()
    private var activeMessageID: UUID?
    private var currentUtteranceLength: Int = 1
    private var speakStartClock: ContinuousClock.Instant?
    private var firstAudioClock: ContinuousClock.Instant?
    private var activeVoiceName: String = "System Voice"
    private var completionContinuation: CheckedContinuation<SpeechSynthesisMetrics, Error>?

    public override init() {
        super.init()
        synthesizer.delegate = self
        refreshVoices()
    }

    public func refreshVoices() {
        let systemVoices = AVSpeechSynthesisVoice.speechVoices()
        voices = systemVoices.map { voice in
            let quality: String
            switch voice.quality {
            case .premium: quality = "Premium"
            case .enhanced: quality = "Enhanced"
            default: quality = "Default"
            }
            // AVSpeechSynthesisVoice.speechVoices() lists locally installed macOS voices;
            // we still surface quality clearly rather than assuming downloadable novelty voices exist offline.
            let offlineVerified = !voice.identifier.isEmpty
            return SpeechSynthesisVoiceInfo(
                id: voice.identifier,
                name: voice.name,
                languageCode: voice.language,
                providerID: providerID,
                executionLocation: .nativeOS,
                isVerifiedOffline: offlineVerified,
                qualityLabel: quality
            )
        }
        .sorted { lhs, rhs in
            if lhs.languageCode != rhs.languageCode {
                return lhs.languageCode < rhs.languageCode
            }
            return lhs.name < rhs.name
        }
    }

    public func availableVoices() async -> [SpeechSynthesisVoiceInfo] {
        if voices.isEmpty { refreshVoices() }
        return voices
    }

    public func speak(
        text: String,
        messageID: UUID? = nil,
        options: SpeechSynthesisOptions
    ) async throws -> SpeechSynthesisMetrics {
        let cleaned = Self.stripMarkdownForSpeech(text)
        guard !cleaned.isEmpty else {
            return SpeechSynthesisMetrics(
                synthesisDurationSeconds: 0,
                voiceName: "None",
                audioFormat: "AVSpeechSynthesizer PCM",
                characterCount: 0
            )
        }

        if synthesizer.isSpeaking || synthesizer.isPaused {
            stopSync()
        }

        let utterance = AVSpeechUtterance(string: cleaned)
        if let voiceID = options.voiceID, let selected = AVSpeechSynthesisVoice(identifier: voiceID) {
            utterance.voice = selected
            activeVoiceName = selected.name
        } else if let langVoice = AVSpeechSynthesisVoice(language: options.languageCode) {
            utterance.voice = langVoice
            activeVoiceName = langVoice.name
        } else {
            activeVoiceName = "System Default"
        }

        let baseRate = AVSpeechUtteranceDefaultSpeechRate
        utterance.rate = max(AVSpeechUtteranceMinimumSpeechRate, min(AVSpeechUtteranceMaximumSpeechRate, baseRate * Float(options.rateMultiplier)))
        utterance.pitchMultiplier = Float(options.pitchMultiplier)
        utterance.volume = Float(options.volume)

        activeMessageID = messageID
        currentUtteranceLength = max(1, cleaned.count)
        speakStartClock = ContinuousClock.now
        firstAudioClock = nil
        playbackState = .speaking(messageID: messageID, progress: 0)

        return try await withCheckedThrowingContinuation { continuation in
            self.completionContinuation = continuation
            self.synthesizer.speak(utterance)
        }
    }

    public func pause() async {
        guard synthesizer.isSpeaking else { return }
        _ = synthesizer.pauseSpeaking(at: .word)
        if case .speaking(let id, let progress) = playbackState {
            playbackState = .paused(messageID: id, progress: progress)
        }
    }

    public func resume() async {
        guard synthesizer.isPaused else { return }
        _ = synthesizer.continueSpeaking()
        if case .paused(let id, let progress) = playbackState {
            playbackState = .speaking(messageID: id, progress: progress)
        }
    }

    public func stop() async {
        stopSync()
    }

    private func stopSync() {
        synthesizer.stopSpeaking(at: .immediate)
        let metrics = buildFinalMetrics()
        activeMessageID = nil
        playbackState = .idle
        if let cont = completionContinuation {
            completionContinuation = nil
            cont.resume(returning: metrics)
        }
    }

    private func buildFinalMetrics() -> SpeechSynthesisMetrics {
        let total = speakStartClock.map { Self.seconds(from: $0.duration(to: .now)) } ?? 0
        let ttfa = (speakStartClock != nil && firstAudioClock != nil)
            ? Self.seconds(from: speakStartClock!.duration(to: firstAudioClock!))
            : nil
        let metrics = SpeechSynthesisMetrics(
            synthesisDurationSeconds: total,
            timeToFirstAudioSeconds: ttfa,
            playbackDurationSeconds: total,
            voiceName: activeVoiceName,
            audioFormat: "Native AVSpeechSynthesizer",
            characterCount: currentUtteranceLength,
            provenance: .measured
        )
        lastMetrics = metrics
        return metrics
    }

    /// Strips raw Markdown formatting symbols so read-aloud sounds natural.
    public nonisolated static func stripMarkdownForSpeech(_ raw: String) -> String {
        var text = raw
        // Remove fenced code block markers while keeping concise reference
        text = text.replacingOccurrences(of: "```[a-zA-Z0-9_-]*", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "[#*_`>]", with: "", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private nonisolated static func seconds(from duration: Duration) -> Double {
        let (sec, atto) = duration.components
        return Double(sec) + Double(atto) / 1e18
    }
}

extension NativeSpeechSynthesisService: AVSpeechSynthesizerDelegate {
    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        Task { @MainActor in
            if self.firstAudioClock == nil {
                self.firstAudioClock = ContinuousClock.now
            }
        }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        let progress = Double(characterRange.location + characterRange.length) / Double(max(1, utterance.speechString.count))
        Task { @MainActor in
            if case .speaking(let id, _) = self.playbackState {
                self.playbackState = .speaking(messageID: id, progress: min(1.0, max(0.0, progress)))
            }
        }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            let metrics = self.buildFinalMetrics()
            self.activeMessageID = nil
            self.playbackState = .idle
            if let cont = self.completionContinuation {
                self.completionContinuation = nil
                cont.resume(returning: metrics)
            }
        }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in
            let metrics = self.buildFinalMetrics()
            self.activeMessageID = nil
            self.playbackState = .idle
            if let cont = self.completionContinuation {
                self.completionContinuation = nil
                cont.resume(returning: metrics)
            }
        }
    }
}
