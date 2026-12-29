import SwiftUI

/// Half-duplex voice conversation (ADR-0032): the orb, the last exchange, and how each turn is handled.
public struct VoiceModeView: View {
    @Bindable var container: AppContainer

    @State private var asksForCloudAudio = false
    /// Asked again on each visit, because the engine can change on other screens.
    @State private var allowsCloudAudio = false

    public init(container: AppContainer) {
        self.container = container
    }

    private var coordinator: VoiceSessionCoordinator { container.voiceCoordinator }
    private var chat: ChatViewModel { container.chatViewModel }

    private var stage: VoiceStage {
        VoiceStage(
            state: coordinator.state,
            modelName: chat.selectedModelDescriptor?.displayName,
            isMuted: coordinator.isMuted,
            stopsOnSilence: coordinator.useVADAutoStop
        )
    }

    public var body: some View {
        let turn = VoiceStage.lastTurn(in: chat.activeConversation.messages)
        VStack(spacing: 0) {
            errorBanner
            stageView(isCompact: !turn.isEmpty)
            if !turn.isEmpty {
                Divider()
                VoiceExchangeView(container: container, turn: turn)
                    .synoraTransition(.rise)
            }
            VoiceSetupBar(container: container)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .synoraAnimation(.standard, value: turn.map(\.id))
        .synoraAnimation(.standard, value: coordinator.errorMessage ?? chat.errorMessage)
        .background { MicrophoneWatch(container: container).accessibilityHidden(true) }
        .navigationTitle("Voice")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if coordinator.state != .idle {
                    Button("End Session") {
                        Task { await coordinator.endSession(chatViewModel: chat) }
                    }
                    .help("Stop everything and reset Voice. The chat stays saved.")
                }
                Button {
                    container.selectedDestination = .chat
                } label: {
                    Label("Open this chat", systemImage: "bubble.left.and.text.bubble.right")
                }
                .help("Open this chat")
            }
        }
        .cloudTransferConsent(chat)
        .alert("Authorize Cloud Audio Upload?", isPresented: $asksForCloudAudio) {
            Button("Cancel", role: .cancel) {}
            Button("Authorize & Talk") {
                allowsCloudAudio = true
                talk()
            }
        } message: {
            Text("Your voice recordings will be uploaded to OpenAI to turn them into text, which may incur API charges. This applies until you leave Voice.")
        }
        .onChange(of: container.speechEngine) { allowsCloudAudio = false }
    }

    @ViewBuilder
    private var errorBanner: some View {
        if let message = coordinator.errorMessage ?? chat.errorMessage {
            ErrorBanner(title: "Something needs your attention", message: message) {
                coordinator.errorMessage = nil
                chat.errorMessage = nil
            }
            .frame(maxWidth: SynoraTokens.Size.readingWidth)
            .padding(.horizontal, SynoraTokens.Spacing.xxl)
            .padding(.top, SynoraTokens.Spacing.sm)
        }
    }

    // MARK: Stage

    private func stageView(isCompact: Bool) -> some View {
        let layout = stageLayout(isCompact: isCompact)
        return layout {
            orbButton(size: isCompact ? SynoraTokens.Size.orbCompact : SynoraTokens.Size.orb)
            VStack(alignment: isCompact ? .leading : .center, spacing: SynoraTokens.Spacing.lg) {
                caption(alignment: isCompact ? .leading : .center)
                turnControls
            }
            .frame(maxWidth: SynoraTokens.Size.bubbleMaxWidth, alignment: isCompact ? .leading : .center)
        }
        .frame(maxWidth: SynoraTokens.Size.readingWidth)
        .padding(.horizontal, SynoraTokens.Spacing.xxl)
        .padding(.vertical, SynoraTokens.Spacing.md)
        .frame(maxHeight: isCompact ? nil : .infinity)
    }

    private func orbButton(size: CGFloat) -> some View {
        let stage = stage
        return Button(action: performAction) {
            LiveVoiceOrb(container: container, symbol: stage.symbol, size: size)
        }
        .buttonStyle(SynoraGhostButtonStyle(radius: size / 2))
        .disabled(stage.action == .none)
        // Return belongs to the Command Palette while it is open.
        .keyboardShortcut(stage.action == .stop || container.isCommandPaletteVisible ? nil : .defaultAction)
        .accessibilityLabel(actionLabel)
        .accessibilityValue(stage.title)
        .help(actionLabel)
    }

    private var actionLabel: String {
        switch stage.action {
        case .talk: coordinator.state == .speaking ? "Interrupt and talk" : "Start talking"
        case .send: "Send what you said"
        case .stop: "Stop"
        case .none: stage.title
        }
    }

    /// Centered on an empty page, and beside its caption once there is a conversation to read.
    private func stageLayout(isCompact: Bool) -> AnyLayout {
        isCompact
            ? AnyLayout(HStackLayout(spacing: SynoraTokens.Spacing.xxl))
            : AnyLayout(VStackLayout(spacing: SynoraTokens.Spacing.lg))
    }

    private func caption(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: SynoraTokens.Spacing.xxs) {
            Text(stage.title)
                .font(SynoraTokens.Typography.pageTitle)
                .contentTransition(.opacity)
                .accessibilityAddTraits(.isHeader)
            Group {
                if coordinator.state == .transcribing, !coordinator.lastTranscript.isEmpty {
                    Text(coordinator.lastTranscript).lineLimit(2)
                } else {
                    Text(stage.hint)
                }
            }
            .font(SynoraTokens.Typography.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(alignment == .center ? .center : .leading)
            .contentTransition(.opacity)
        }
        .synoraAnimation(.quick, value: stage)
    }

    /// Keeps its height while empty, so the orb does not jump between states.
    private var turnControls: some View {
        HStack(spacing: SynoraTokens.Spacing.sm) {
            if coordinator.state.isMicrophoneActive { RecordingClock(container: container) }
            if coordinator.state.isActive {
                Button(coordinator.state.isMicrophoneActive ? "Cancel" : "Stop") {
                    Task { await coordinator.cancelCurrentTurn(chatViewModel: chat) }
                }
                .buttonStyle(SynoraSecondaryButtonStyle())
                .keyboardShortcut(container.isCommandPaletteVisible ? nil : .cancelAction)
            }
        }
        .frame(height: SynoraTokens.Size.buttonHeight)
        .synoraAnimation(.quick, value: coordinator.state)
    }

    // MARK: Actions

    private func performAction() {
        switch stage.action {
        case .talk:
            if container.speechEngine.isLocal || allowsCloudAudio { talk() } else { asksForCloudAudio = true }
        case .send: send()
        case .stop: Task { await coordinator.cancelCurrentTurn(chatViewModel: chat) }
        case .none: break
        }
    }

    private func talk() {
        guard !container.speechIsBlocked else {
            coordinator.errorMessage = SpeechRecognitionError.cloudBlockedByLocalOnlyMode.localizedDescription
            return
        }
        chat.errorMessage = nil
        coordinator.lastTranscript = ""
        let provider = container.activeSpeechRecognitionProvider()
        let options = container.currentSpeechOptions()
        Task { await coordinator.beginPushToTalkRecording(speechProvider: provider, speechOptions: options) { send() } }
    }

    private func send() {
        coordinator.finishRecordingAndRespond(
            ttsOptions: container.speechSynthesisOptions,
            chatViewModel: chat
        )
    }
}

// MARK: - Live parts

/// The only view that follows the microphone level and speech position, which change many times per second.
private struct LiveVoiceOrb: View {
    let container: AppContainer
    let symbol: String
    let size: CGFloat
    @State private var levels = Array(repeating: 0.0, count: VoiceOrb.levelCount)

    var body: some View {
        let state = container.voiceCoordinator.state
        VoiceOrb(symbol: symbol, ring: ring(for: state), isProminent: state.isMicrophoneActive, size: size)
            .onChange(of: state.isMicrophoneActive) { levels = Array(repeating: 0, count: VoiceOrb.levelCount) }
            .background { if state.isMicrophoneActive { sampler } }
    }

    private var sampler: some View {
        Color.clear.onChange(of: container.audioCaptureService.elapsedSeconds) {
            // The square root gives quiet speech a visible movement. Zero stays zero.
            levels.insert(Double(container.audioCaptureService.currentInputLevel).squareRoot(), at: 0)
            levels.removeLast()
        }
    }

    private func ring(for state: VoiceSessionState) -> VoiceOrb.Ring {
        switch state {
        case .listening, .recording: .levels(levels)
        case .transcribing, .preparingInference, .generating: .working
        case .speaking:
            if case .speaking(_, let progress) = container.speechSynthesisService.playbackState { .progress(progress) } else { .progress(0) }
        case .idle, .requestingPermission, .interrupted, .completed, .failed: .rest
        }
    }
}

private struct RecordingClock: View {
    let container: AppContainer

    var body: some View {
        RecordingIndicatorBadge(
            durationSeconds: container.audioCaptureService.elapsedSeconds,
            level: container.audioCaptureService.currentInputLevel
        )
    }
}

/// The microphone can stop by itself when a device disappears.
/// Without this the screen would keep saying "Listening".
private struct MicrophoneWatch: View {
    let container: AppContainer

    var body: some View {
        Color.clear.onChange(of: container.audioCaptureService.state.isRecording) { _, isRecording in
            let coordinator = container.voiceCoordinator
            let microphone = container.audioCaptureService
            guard !isRecording, coordinator.state == .recording else { return }
            // Cancelling also closes the microphone just before the session state changes, so only
            // a failure counts as stopping by itself.
            guard case .failed(let reason) = microphone.state else { return }
            Task {
                await coordinator.cancelCurrentTurn(chatViewModel: container.chatViewModel)
                coordinator.errorMessage = reason
            }
        }
    }
}

// MARK: - Last exchange

private struct VoiceExchangeView: View {
    let container: AppContainer
    let turn: [ChatMessage]

    var body: some View {
        let chat = container.chatViewModel
        ScrollView {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                ForEach(turn) { message in
                    ChatMessageRow(
                        message: message,
                        reply: chat.streamingReply?.messageID == message.id ? chat.streamingReply : nil,
                        isLast: message.id == turn.last?.id,
                        canChange: false,
                        container: container,
                        viewModel: chat,
                        onEdit: { _ in }
                    )
                    .equatable()
                }
                if let detail {
                    Text(detail)
                        .font(SynoraTokens.Typography.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: SynoraTokens.Size.readingWidth)
            .padding(.horizontal, SynoraTokens.Spacing.xxl)
            .padding(.vertical, SynoraTokens.Spacing.lg)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.bottom)
        .scrollBounceBehavior(.basedOnSize)
    }

    private var detail: String? {
        guard !container.voiceCoordinator.state.isActive else { return nil }
        let parts = [
            container.voiceCoordinator.lastSpeechMetrics.map {
                "\(SynoraFormatter.duration($0.audioDurationSeconds)) of speech read in \(SynoraFormatter.duration($0.transcriptionDurationSeconds))"
            },
            container.voiceCoordinator.lastSynthesisMetrics.map { "spoken by \($0.voiceName)" }
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
