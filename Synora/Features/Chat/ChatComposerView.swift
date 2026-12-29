import SwiftUI

/// Floating composer: notices, attachments, text, and the controls for the next message.
struct ChatComposerView: View {
    @Bindable var container: AppContainer
    @Bindable var viewModel: ChatViewModel
    let onPickImages: () -> Void
    let onPickPDF: () -> Void

    @State private var showsSettings = false
    @FocusState private var isFocused: Bool

    private var canSend: Bool {
        !viewModel.composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !viewModel.pendingAttachments.isEmpty
    }

    var body: some View {
        VStack(spacing: SynoraTokens.Spacing.sm) {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                ContextNotice(viewModel: viewModel)
                if let warning = viewModel.modalityWarning {
                    SynoraNotice(warning, symbol: "photo.badge.exclamationmark", tone: .warning)
                }
                DictationStrip(container: container, viewModel: viewModel)
                if !viewModel.pendingAttachments.isEmpty {
                    PendingAttachmentsStrip(viewModel: viewModel)
                        .synoraTransition(.rise)
                }
                SynoraGrowingTextEditor(text: $viewModel.composerText, prompt: prompt)
                    .focused($isFocused)
                controls
            }
            .synoraComposerSurface(isFocused: isFocused)
            .synoraAnimation(.standard, value: viewModel.pendingAttachments.count)
            .synoraAnimation(.quick, value: viewModel.composerText.count(where: \.isNewline))

            ComposerStatusLine(container: container, viewModel: viewModel)
        }
        .frame(maxWidth: SynoraTokens.Size.readingWidth + SynoraTokens.Spacing.xxl)
        .padding(.horizontal, SynoraTokens.Spacing.md)
        .padding(.bottom, SynoraTokens.Spacing.sm)
        .padding(.top, SynoraTokens.Spacing.xs)
        .onAppear { isFocused = true }
        .onChange(of: viewModel.activeConversationID) { isFocused = true }
        .onChange(of: container.isCommandPaletteVisible) { _, visible in if !visible { isFocused = true } }
    }

    private var prompt: String {
        viewModel.selectedModelDescriptor.map { "Message \($0.displayName)" } ?? "Choose a model to start"
    }

    private var controls: some View {
        HStack(spacing: SynoraTokens.Spacing.xxs) {
            attachMenu
            MicrophoneControlButton(
                isRecording: container.audioCaptureService.state.isRecording,
                isBusy: viewModel.isTranscribingDictation,
                label: "Dictate with \(container.activeSpeechRecognitionProvider().displayName)"
            ) {
                Task { await viewModel.toggleVoiceDictation() }
            }
            .disabled(viewModel.isGenerating || viewModel.isTranscribingDictation)
            settingsButton
            if viewModel.useLocalKnowledgeBase {
                SynoraIconButton(systemImage: "books.vertical.fill", label: "Using the local knowledge base. Click to stop.") {
                    viewModel.useLocalKnowledgeBase = false
                }
                .foregroundStyle(SynoraTokens.Colors.accent)
                .synoraTransition(.fade)
            }
            Spacer(minLength: SynoraTokens.Spacing.xs)
            ModelPickerButton(container: container, model: viewModel.selectedModelDescriptor) {
                viewModel.requestModelSelection($0)
            }
            SynoraSendButton(isGenerating: viewModel.isGenerating) {
                if viewModel.isGenerating { viewModel.stopGeneration() } else { viewModel.sendCurrentComposer() }
            }
            .disabled(!viewModel.isGenerating && !canSend)
            .keyboardShortcut(sendShortcut)
        }
        .synoraAnimation(.quick, value: viewModel.useLocalKnowledgeBase)
    }

    /// Esc must close the Command Palette first, not stop the reply behind it.
    private var sendShortcut: KeyboardShortcut? {
        guard viewModel.isGenerating else { return KeyboardShortcut(.return, modifiers: .command) }
        return container.isCommandPaletteVisible ? nil : KeyboardShortcut(.escape, modifiers: [])
    }

    private var attachMenu: some View {
        Menu {
            Button("Add Images…", systemImage: "photo", action: onPickImages)
            Button("Paste Image", systemImage: "doc.on.clipboard") { viewModel.pasteImageFromClipboard() }
            Button("Add PDF…", systemImage: "doc.text.viewfinder", action: onPickPDF)
            Divider()
            Toggle("Use Local Knowledge Base (\(container.kbDocuments.count))", isOn: $viewModel.useLocalKnowledgeBase)
                .disabled(container.kbDocuments.isEmpty)
        } label: {
            Image(systemName: "plus")
                .font(SynoraTokens.Typography.icon(SynoraTokens.Size.iconMedium))
                .frame(width: SynoraTokens.Size.iconButton, height: SynoraTokens.Size.iconButton)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(SynoraGhostButtonStyle())
        .fixedSize()
        .disabled(viewModel.isGenerating)
        .help("Add images, a PDF or your knowledge base")
        .accessibilityLabel("Add to message")
    }

    private var settingsButton: some View {
        Button {
            showsSettings.toggle()
        } label: {
            HStack(spacing: SynoraTokens.Spacing.xs) {
                Image(systemName: "slider.horizontal.3")
                    .font(SynoraTokens.Typography.icon(SynoraTokens.Size.iconRow))
                Text(viewModel.activeConversation.generationSettings.presetName)
                    .font(SynoraTokens.Typography.callout)
                    .lineLimit(1)
            }
            .padding(.horizontal, SynoraTokens.Spacing.sm)
            .frame(height: SynoraTokens.Size.iconButton)
            .contentShape(Rectangle())
        }
        .buttonStyle(SynoraGhostButtonStyle())
        .help("Preset and generation settings")
        .accessibilityLabel("Generation settings, preset \(viewModel.activeConversation.generationSettings.presetName)")
        .popover(isPresented: $showsSettings, arrowEdge: .top) {
            GenerationSettingsPopover(viewModel: viewModel)
        }
    }
}

// MARK: - Notices

/// Kept apart from the text field, so typing does not recount the whole conversation.
private struct ContextNotice: View {
    @Bindable var viewModel: ChatViewModel

    var body: some View {
        let assessment = viewModel.contextAssessment
        switch assessment.status {
        case .healthy:
            EmptyView()
        case .warning(let percent):
            SynoraNotice("This chat fills about \(Int(percent))% of the model's context.", symbol: "exclamationmark.triangle", tone: .warning) {
                Toggle("Trim oldest messages", isOn: $viewModel.allowContextTrimming)
                    .toggleStyle(.checkbox)
            }
        case .critical(let percent):
            SynoraNotice("This chat needs about \(Int(percent))% of the model's context. Your full history stays saved.", symbol: "exclamationmark.octagon.fill", tone: .critical) {
                Toggle("Trim oldest messages", isOn: $viewModel.allowContextTrimming)
                    .toggleStyle(.checkbox)
                Button("New Chat") { viewModel.startNewConversation(temporary: false) }
                    .buttonStyle(SynoraSecondaryButtonStyle())
            }
        }
    }
}

/// Kept apart because the microphone level changes many times per second.
private struct DictationStrip: View {
    let container: AppContainer
    let viewModel: ChatViewModel

    var body: some View {
        if container.audioCaptureService.state.isRecording {
            RecordingIndicatorBadge(
                durationSeconds: container.audioCaptureService.elapsedSeconds,
                level: container.audioCaptureService.currentInputLevel
            ) {
                viewModel.cancelVoiceDictation()
            }
            .synoraTransition(.rise)
        } else if viewModel.isTranscribingDictation {
            StreamingIndicator(viewModel.dictationStatusText ?? "Transcribing")
                .synoraTransition(.fade)
        }
    }
}

private struct PendingAttachmentsStrip: View {
    let viewModel: ChatViewModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: SynoraTokens.Spacing.sm) {
                ForEach(viewModel.pendingAttachments) { attachment in
                    HStack(spacing: SynoraTokens.Spacing.xs) {
                        Image(systemName: "photo")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(attachment.fileName)
                                .font(SynoraTokens.Typography.caption.weight(.medium))
                            Text(Self.detail(attachment))
                                .font(SynoraTokens.Typography.micro)
                                .foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                        SynoraIconButton(systemImage: "text.viewfinder", label: "Extract text on this Mac", isCompact: true) {
                            Task { await viewModel.runOCROnAttachment(attachment, removeImageAfter: false) }
                        }
                        SynoraIconButton(systemImage: "xmark", label: "Remove \(attachment.fileName)", isCompact: true) {
                            viewModel.removeAttachment(id: attachment.id)
                        }
                    }
                    .padding(.leading, SynoraTokens.Spacing.sm)
                    .padding(.trailing, SynoraTokens.Spacing.xxs)
                    .padding(.vertical, SynoraTokens.Spacing.xxs)
                    .background(
                        RoundedRectangle(cornerRadius: SynoraTokens.Radius.control, style: .continuous)
                            .fill(SynoraTokens.Colors.subtleFill)
                    )
                }
            }
        }
    }

    private static func detail(_ attachment: MessageAttachment) -> String {
        [
            SynoraFormatter.diskBytes(Int64(attachment.byteCount)),
            attachment.processedDimensions.map { "\($0.label)\(attachment.wasResized ? " resized" : "")" },
            attachment.metadataStripped ? "photo metadata removed" : nil
        ].compactMap { $0 }.joined(separator: ", ")
    }
}

// MARK: - Status line

/// Under the composer: where the next message goes, and how full the context is.
private struct ComposerStatusLine: View {
    let container: AppContainer
    let viewModel: ChatViewModel

    var body: some View {
        let assessment = viewModel.contextAssessment
        HStack(spacing: SynoraTokens.Spacing.sm) {
            destination
            if !viewModel.lastRetrievedHits.isEmpty {
                CapabilityBadge("\(viewModel.lastRetrievedHits.count) from knowledge base", symbol: "books.vertical", tint: SynoraTokens.Colors.info)
            }
            if viewModel.lastDroppedContextCount > 0 {
                CapabilityBadge("\(viewModel.lastDroppedContextCount) older messages trimmed", tint: SynoraTokens.Colors.warning)
            }
            Spacer(minLength: SynoraTokens.Spacing.xs)
            Text("\(assessment.estimatedPromptTokens.formatted()) of \(assessment.configuredContextCapacity.formatted()) tokens")
                .font(SynoraTokens.Typography.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .contentTransition(.numericText())
                .synoraAnimation(.standard, value: assessment.estimatedPromptTokens)
            ProvenanceTag(.estimated)
        }
        .padding(.horizontal, SynoraTokens.Spacing.md)
        .frame(height: SynoraTokens.Size.compactButtonHeight)
    }

    @ViewBuilder
    private var destination: some View {
        if let model = viewModel.selectedModelDescriptor {
            if model.executionLocation == .local {
                let runtime = container.runtime(for: model.providerKind)
                if let runtime, !runtime.state.isRunning {
                    Button {
                        container.selectedDestination = .runtimes
                    } label: {
                        StatusBadge(runtime.state.composerProblem(runtime.name), tone: .warning, symbol: "exclamationmark.triangle.fill")
                    }
                    .buttonStyle(SynoraGhostButtonStyle(radius: SynoraTokens.Radius.control))
                    .help("Open Runtimes")
                } else {
                    LocationLabel(isLocal: true, destination: "")
                }
            } else if container.localOnlyMode {
                StatusBadge("Blocked by Local-Only Mode", tone: .critical, symbol: "lock.shield.fill")
            } else {
                LocationLabel(isLocal: false, destination: model.providerName)
            }
        }
    }
}

extension AppContainer {
    /// The local runtime that serves a provider, or nil for cloud providers.
    func runtime(for kind: ProviderKind) -> (name: String, state: RuntimeLifecycleState)? {
        switch kind {
        case .ollama: ("Ollama", runtimeState)
        case .llamaCpp: ("llama.cpp", llamaCppState)
        case .mlx: ("MLX", mlxState)
        case .openAI, .anthropic, .gemini, .openRouter, .openAICompatible: nil
        }
    }
}

private extension RuntimeLifecycleState {
    func composerProblem(_ name: String) -> String {
        switch self {
        case .starting: "\(name) is starting"
        case .stopping: "\(name) is stopping"
        case .failed: "\(name) has a problem"
        case .notInstalled: "\(name) is not installed"
        case .stopped, .running: "\(name) is not running"
        }
    }
}
