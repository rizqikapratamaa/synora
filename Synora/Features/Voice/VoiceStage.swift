import Foundation

/// What the Voice screen says and offers in each session state.
struct VoiceStage: Equatable {
    enum Action: Equatable {
        /// Open the microphone. During a spoken reply this interrupts it first.
        case talk
        case send
        case stop
        case none
    }

    let title: String
    let hint: String
    let symbol: String
    let action: Action

    init(state: VoiceSessionState, modelName: String?, isMuted: Bool, stopsOnSilence: Bool) {
        let talk: (String, String) = switch (modelName, isMuted) {
        case (nil, _): ("Choose a model to start", "Voice needs a model to answer you")
        case (_, true): ("Microphone muted", "Unmute to talk")
        default: ("Ready to talk", "Press Return or click the microphone")
        }
        let canTalk = modelName != nil && !isMuted

        switch state {
        case .idle:
            self.init(talk.0, talk.1, isMuted ? "mic.slash.fill" : "mic.fill", canTalk ? .talk : .none)
        case .requestingPermission:
            self.init("Waiting for the microphone", "macOS may ask for access", "mic.fill", .none)
        case .listening, .recording:
            self.init("Listening", stopsOnSilence ? "Sends when you stop talking, or press Return" : "Press Return to send", "arrow.up", .send)
        case .transcribing:
            self.init("Turning speech into text", "Press Esc to stop", "stop.fill", .stop)
        case .preparingInference, .generating:
            self.init("\(modelName ?? "The model") is answering", "Press Esc to stop", "stop.fill", .stop)
        case .speaking:
            self.init("Speaking", canTalk ? "Press Return to interrupt and talk" : "Press Esc to stop", isMuted ? "speaker.wave.2.fill" : "mic.fill", canTalk ? .talk : .stop)
        case .completed:
            self.init(canTalk ? "Your turn" : talk.0, talk.1, isMuted ? "mic.slash.fill" : "mic.fill", canTalk ? .talk : .none)
        case .interrupted:
            self.init(canTalk ? "Stopped" : talk.0, talk.1, isMuted ? "mic.slash.fill" : "mic.fill", canTalk ? .talk : .none)
        case .failed:
            self.init(canTalk ? "That didn't work" : talk.0, canTalk ? "Press Return to try again" : talk.1, isMuted ? "mic.slash.fill" : "mic.fill", canTalk ? .talk : .none)
        }
    }

    private init(_ title: String, _ hint: String, _ symbol: String, _ action: Action) {
        self.title = title
        self.hint = hint
        self.symbol = symbol
        self.action = action
    }

    /// The last spoken question in a chat and the reply to it, if there is one.
    static func lastTurn(in messages: [ChatMessage]) -> [ChatMessage] {
        guard let start = messages.lastIndex(where: { message in
            message.role == .user && message.contentParts.contains { if case .transcription = $0 { true } else { false } }
        }) else { return [] }
        let next = messages.index(after: start)
        return messages.indices.contains(next) && messages[next].role == .assistant ? [messages[start], messages[next]] : [messages[start]]
    }
}

/// Where one voice turn goes: the recording and the text can take different routes.
enum VoiceRoute {
    static func labels(engine: SpeechEngine, model: ModelDescriptor?) -> [(isLocal: Bool, text: String)] {
        var labels: [(isLocal: Bool, text: String)] = []
        if !engine.isLocal { labels.append((false, "Sends audio to OpenAI")) }
        if let model, model.executionLocation == .cloud { labels.append((false, "Sends text to \(model.providerName)")) }
        return labels.isEmpty ? [(true, "Stays on this Mac")] : labels
    }
}
