import SwiftUI

/// The three steps of a voice turn, in order, each with its own choice.
struct VoiceSetupBar: View {
    @Bindable var container: AppContainer
    @State private var showsListening = false
    @State private var showsSpeaking = false

    private var coordinator: VoiceSessionCoordinator { container.voiceCoordinator }
    private var chat: ChatViewModel { container.chatViewModel }

    var body: some View {
        VStack(spacing: SynoraTokens.Spacing.sm) {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                SpeechEngineNotice(container: container)
                HStack(spacing: SynoraTokens.Spacing.sm) {
                    step("Listens with") {
                        settingButton(
                            SynoraChoiceLabel(container.speechEngine.title, isLocal: container.speechEngine.isLocal),
                            isPresented: $showsListening
                        ) { listeningSettings }
                    }
                    arrow
                    step("Answers with") {
                        ModelPickerButton(container: container, model: chat.selectedModelDescriptor) { chat.requestModelSelection($0) }
                    }
                    arrow
                    step("Speaks with") {
                        settingButton(
                            SynoraChoiceLabel(voiceName, isLocal: true),
                            isPresented: $showsSpeaking
                        ) { speakingSettings }
                    }
                    Spacer(minLength: 0)
                    muteButton
                }
            }
            .synoraComposerSurface()
            statusLine
        }
        .frame(maxWidth: SynoraTokens.Size.readingWidth + SynoraTokens.Spacing.xxl)
        .padding(.horizontal, SynoraTokens.Spacing.md)
        .padding(.bottom, SynoraTokens.Spacing.sm)
        .padding(.top, SynoraTokens.Spacing.xs)
        .disabled(coordinator.state == .requestingPermission)
    }

    private var arrow: some View {
        Image(systemName: "chevron.right")
            .font(SynoraTokens.Typography.icon(SynoraTokens.Size.iconSmall))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }

    private func step<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(SynoraTokens.Typography.caption)
                .foregroundStyle(.secondary)
                .padding(.leading, SynoraTokens.Spacing.sm)
                .accessibilityHidden(true)
            control()
        }
    }

    private func settingButton<Settings: View>(
        _ label: SynoraChoiceLabel,
        isPresented: Binding<Bool>,
        @ViewBuilder settings: @escaping () -> Settings
    ) -> some View {
        Button {
            isPresented.wrappedValue.toggle()
        } label: {
            label
        }
        .buttonStyle(SynoraGhostButtonStyle())
        .popover(isPresented: isPresented, arrowEdge: .top) {
            Form { settings() }
                .formStyle(.grouped)
                .scrollDisabled(true)
                .frame(width: SynoraTokens.Size.modelPickerWidth)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Listening

    private var listeningSettings: some View {
        Section("Listening") {
            SpeechEnginePicker(container: container)
            SpeechLanguagePicker(container: container)
            Toggle(isOn: Binding(get: { coordinator.useVADAutoStop }, set: { coordinator.useVADAutoStop = $0 })) {
                Text("Send when I stop talking")
                Text("Background noise can trigger this early or keep it from working.")
            }
        }
    }

    private var muteButton: some View {
        SynoraIconButton(
            systemImage: coordinator.isMuted ? "mic.slash.fill" : "mic",
            label: coordinator.isMuted ? "Unmute microphone" : "Mute microphone"
        ) {
            coordinator.isMuted.toggle()
            if coordinator.isMuted && coordinator.state == .recording {
                container.audioCaptureService.cancelRecording()
                coordinator.transition(to: .interrupted)
            }
        }
        .foregroundStyle(coordinator.isMuted ? SynoraTokens.Colors.warning : Color.primary)
    }

    // MARK: Speaking

    private var voiceName: String {
        guard let id = container.speechSynthesisOptions.voiceID else { return "Default voice" }
        return container.speechSynthesisService.voices.first { $0.id == id }?.name ?? "Default voice"
    }

    private var speakingSettings: some View {
        let voices = container.speechSynthesisService.voices
        let language = container.speechSynthesisOptions.voiceID.flatMap { id in voices.first { $0.id == id }?.languageCode }
            ?? container.speechSynthesisOptions.languageCode
        return Section("Speaking") {
            Picker("Language", selection: Binding(
                get: { language },
                set: { code in
                    container.speechSynthesisOptions.voiceID = nil
                    container.speechSynthesisOptions.languageCode = code
                }
            )) {
                ForEach(VoiceLanguages.list(voices: voices, including: language), id: \.code) { Text($0.name).tag($0.code) }
            }
            Picker("Voice", selection: $container.speechSynthesisOptions.voiceID) {
                Text("Default voice").tag(String?.none)
                ForEach(voices.filter { $0.languageCode == language }) { voice in
                    Text(voice.qualityLabel == "Default" ? voice.name : "\(voice.name), \(voice.qualityLabel)").tag(String?.some(voice.id))
                }
            }
            LabeledContent("Speed") {
                HStack {
                    Slider(value: $container.speechSynthesisOptions.rateMultiplier, in: 0.6...1.6, step: 0.1)
                        .labelsHidden()
                        .frame(width: SynoraTokens.Size.slider)
                        .accessibilityLabel("Speaking speed")
                    Text(String(format: "%.1f×", container.speechSynthesisOptions.rateMultiplier))
                        .font(SynoraTokens.Typography.callout.monospacedDigit())
                }
            }
        }
    }

    // MARK: Status

    private var statusLine: some View {
        HStack(spacing: SynoraTokens.Spacing.md) {
            if container.speechIsBlocked || (container.localOnlyMode && chat.selectedModelDescriptor?.executionLocation == .cloud) {
                StatusBadge("Blocked by Local-Only Mode", tone: .critical, symbol: "lock.shield.fill")
            } else {
                ForEach(VoiceRoute.labels(engine: container.speechEngine, model: chat.selectedModelDescriptor), id: \.text) {
                    LocationLabel(isLocal: $0.isLocal, text: $0.text)
                }
            }
            Spacer(minLength: SynoraTokens.Spacing.xs)
            Text(chat.activeConversation.isTemporary ? "Temporary chat, not saved" : "Saved in \(chat.activeConversation.title)")
                .font(SynoraTokens.Typography.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, SynoraTokens.Spacing.md)
        .frame(height: SynoraTokens.Size.compactButtonHeight)
    }
}

/// Installed voice languages by name, so every voice can be reached.
enum VoiceLanguages {
    static func list(voices: [SpeechSynthesisVoiceInfo], including code: String) -> [(code: String, name: String)] {
        Set(voices.map(\.languageCode)).union([code])
            .map { (code: $0, name: Locale.current.localizedString(forIdentifier: $0) ?? $0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
