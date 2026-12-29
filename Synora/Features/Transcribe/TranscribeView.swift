import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Turns an audio file into text: the file and its player, the transcript, and the engine to use.
public struct TranscribeView: View {
    @Bindable var container: AppContainer
    @Bindable var viewModel: TranscribeViewModel

    @State private var isDropTargeted = false
    @State private var asksForCloudAudio = false
    @State private var asksForCloudSummary = false
    @State private var replacement: Replacement?

    /// Something that would discard edits made to the transcript.
    private enum Replacement: Equatable {
        case file(URL)
        case transcript
    }

    public init(container: AppContainer, viewModel: TranscribeViewModel) {
        self.container = container
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let message = viewModel.errorMessage {
                ErrorBanner(title: "Something needs your attention", message: message) { viewModel.errorMessage = nil }
                    .frame(maxWidth: SynoraTokens.Size.readingWidth)
                    .padding(.horizontal, SynoraTokens.Spacing.xxl)
                    .padding(.top, SynoraTokens.Spacing.sm)
            }
            if let url = viewModel.audioURL {
                AudioFileBar(viewModel: viewModel, url: url, onChangeFile: pickFile)
                    .synoraTransition(.rise)
            }
            page
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            TranscribeControls(container: container, viewModel: viewModel, onStart: requestStart)
        }
        .synoraAnimation(.standard, value: viewModel.audioURL)
        .synoraAnimation(.standard, value: viewModel.isTranscribing)
        .synoraAnimation(.standard, value: viewModel.errorMessage)
        .synoraDropHint("Drop an audio file", isVisible: isDropTargeted)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: handleDrop)
        .onDisappear { viewModel.playback.pause() }
        .navigationTitle("Transcribe")
        .alert("Authorize Cloud Audio Upload?", isPresented: $asksForCloudAudio) {
            Button("Cancel", role: .cancel) {}
            Button("Authorize & Transcribe") { viewModel.start() }
        } message: {
            Text("This will upload your local audio file externally to OpenAI Audio API and may incur cloud API charges.")
        }
        .alert("Send Local Transcript to Cloud Model?", isPresented: $asksForCloudSummary) {
            Button("Cancel", role: .cancel) {}
            Button("Authorize & Summarize") { summarize() }
        } message: {
            Text("Your selected chat model is a cloud provider. Authorize transmitting this local transcript externally for summarization?")
        }
        .confirmationDialog(
            "Replace your edited transcript?",
            isPresented: Binding(get: { replacement != nil }, set: { if !$0 { replacement = nil } }),
            presenting: replacement
        ) { replacement in
            Button("Replace", role: .destructive) { apply(replacement) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Your edits are not saved anywhere else. Copy or export them first to keep them.")
        }
    }

    @ViewBuilder
    private var page: some View {
        if let startedAt = viewModel.startedAt {
            TranscriptionProgressView(startedAt: startedAt, note: viewModel.progressNote)
                .synoraTransition(.fade)
        } else if let result = viewModel.result {
            TranscriptView(viewModel: viewModel, result: result, onSummarize: requestSummary)
                .synoraTransition(.rise)
        } else if viewModel.audioURL == nil {
            EmptyStateView(
                symbol: "waveform.and.mic",
                title: "Drop an audio file here",
                message: "WAV, MP3, M4A, AAC, FLAC, AIFF or CAF. You can edit the transcript and export it as text or subtitles.",
                actionTitle: "Choose Audio File…",
                action: pickFile
            )
        } else {
            EmptyStateView(
                symbol: "text.quote",
                title: "Ready to transcribe",
                message: "Choose an engine and the spoken language below, then press ⌘↩."
            )
        }
    }

    // MARK: Actions

    private func requestStart() {
        if viewModel.hasEdits { replacement = .transcript } else { start() }
    }

    private func start() {
        if container.activeSpeechRecognitionProvider().executionLocation == .cloud, !container.localOnlyMode {
            asksForCloudAudio = true
        } else {
            viewModel.start()
        }
    }

    private func requestOpen(_ url: URL) {
        if viewModel.hasEdits { replacement = .file(url) } else { viewModel.open(url) }
    }

    private func apply(_ replacement: Replacement) {
        switch replacement {
        case .file(let url): viewModel.open(url)
        case .transcript: start()
        }
    }

    private func pickFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.wav, .mp3, .mpeg4Audio, .audio]
        if panel.runModal() == .OK, let url = panel.url { requestOpen(url) }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let first = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else { return false }
        first.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            guard let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
            Task { @MainActor in requestOpen(url) }
        }
        return true
    }

    private func requestSummary() {
        if container.chatViewModel.selectedModelDescriptor?.executionLocation == .cloud {
            asksForCloudSummary = true
        } else {
            summarize()
        }
    }

    private func summarize() {
        guard !viewModel.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        container.chatViewModel.composerText = "Please summarize the following transcript clearly with key takeaways:\n\n\(viewModel.text)"
        container.selectedDestination = .chat
    }
}

// MARK: - File and player

private struct AudioFileBar: View {
    let viewModel: TranscribeViewModel
    let url: URL
    let onChangeFile: () -> Void

    var body: some View {
        HStack(spacing: SynoraTokens.Spacing.md) {
            SynoraIconButton(
                systemImage: viewModel.playback.isPlaying ? "pause.fill" : "play.fill",
                label: viewModel.playback.isPlaying ? "Pause" : "Play"
            ) {
                viewModel.togglePlayback()
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(url.lastPathComponent)
                    .font(SynoraTokens.Typography.cardTitle)
                    .lineLimit(1)
                    .truncationMode(.middle)
                PlaybackPosition(playback: viewModel.playback, duration: viewModel.audioDuration)
            }
            Button("Change File…", action: onChangeFile)
                .buttonStyle(SynoraSecondaryButtonStyle())
                .disabled(viewModel.isTranscribing)
        }
        .padding(.horizontal, SynoraTokens.Spacing.md)
        .padding(.vertical, SynoraTokens.Spacing.sm)
        .background(
            RoundedRectangle(cornerRadius: SynoraTokens.Radius.card, style: .continuous)
                .fill(SynoraTokens.Colors.surface)
        )
        .frame(maxWidth: SynoraTokens.Size.readingWidth)
        .padding(.horizontal, SynoraTokens.Spacing.xxl)
        .padding(.top, SynoraTokens.Spacing.md)
    }
}

/// Separate because the position changes several times per second during playback.
private struct PlaybackPosition: View {
    let playback: AudioPlayback
    let duration: Double

    var body: some View {
        HStack(spacing: SynoraTokens.Spacing.sm) {
            Text(SynoraFormatter.clock(playback.position))
            Slider(
                value: Binding(get: { min(playback.position, max(duration, 0.1)) }, set: { playback.seek(to: $0) }),
                in: 0...max(duration, 0.1)
            )
            .labelsHidden()
            .controlSize(.mini)
            .disabled(duration <= 0)
            .accessibilityLabel("Playback position")
            .accessibilityValue("\(SynoraFormatter.clock(playback.position)) of \(SynoraFormatter.clock(duration))")
            Text(SynoraFormatter.clock(duration))
        }
        .font(SynoraTokens.Typography.caption.monospacedDigit())
        .foregroundStyle(.secondary)
    }
}

// MARK: - Running

/// No percentage: the speech engines do not report one.
private struct TranscriptionProgressView: View {
    let startedAt: Date
    let note: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
                HStack(spacing: SynoraTokens.Spacing.md) {
                    StreamingIndicator("Transcribing")
                    TimelineView(.periodic(from: startedAt, by: 1)) { context in
                        Text(SynoraFormatter.clock(context.date.timeIntervalSince(startedAt)))
                            .font(SynoraTokens.Typography.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Elapsed time")
                            .accessibilityValue(SynoraFormatter.clock(context.date.timeIntervalSince(startedAt)))
                    }
                }
                if let note {
                    Text(note)
                        .font(SynoraTokens.Typography.reading)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: SynoraTokens.Size.readingWidth, alignment: .leading)
            .padding(SynoraTokens.Spacing.xxl)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Engine and start

private struct TranscribeControls: View {
    @Bindable var container: AppContainer
    @Bindable var viewModel: TranscribeViewModel
    let onStart: () -> Void

    var body: some View {
        VStack(spacing: SynoraTokens.Spacing.sm) {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                SpeechEngineNotice(container: container)
                HStack(spacing: SynoraTokens.Spacing.xxs) {
                    Group {
                        Menu {
                            SpeechEnginePicker(container: container)
                        } label: {
                            SynoraChoiceLabel(container.speechEngine.title, isLocal: container.speechEngine.isLocal)
                        }
                        .accessibilityLabel("Speech recognition: \(container.speechEngine.title)")
                        Menu {
                            SpeechLanguagePicker(container: container)
                        } label: {
                            SynoraChoiceLabel(language)
                        }
                        .accessibilityLabel("Spoken language: \(language)")
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .buttonStyle(SynoraGhostButtonStyle())
                    .fixedSize()
                    .disabled(viewModel.isTranscribing)
                    if container.speechEngine == .whisper {
                        Toggle("Translate to English", isOn: $viewModel.translateToEnglish)
                            .toggleStyle(.checkbox)
                            .font(SynoraTokens.Typography.callout)
                            .disabled(viewModel.isTranscribing)
                            .synoraTransition(.fade)
                    }
                    Spacer(minLength: 0)
                    actionButton
                }
                .synoraAnimation(.quick, value: container.speechEngine)
            }
            .synoraComposerSurface()
            HStack {
                if container.speechIsBlocked {
                    StatusBadge("Blocked by Local-Only Mode", tone: .critical, symbol: "lock.shield.fill")
                } else {
                    LocationLabel(
                        isLocal: container.speechEngine.isLocal,
                        text: container.speechEngine.isLocal ? "Audio stays on this Mac" : "Sends audio to OpenAI"
                    )
                }
                Spacer()
            }
            .padding(.horizontal, SynoraTokens.Spacing.md)
            .frame(height: SynoraTokens.Size.compactButtonHeight)
        }
        .frame(maxWidth: SynoraTokens.Size.readingWidth + SynoraTokens.Spacing.xxl)
        .padding(.horizontal, SynoraTokens.Spacing.md)
        .padding(.bottom, SynoraTokens.Spacing.sm)
        .padding(.top, SynoraTokens.Spacing.xs)
    }

    private var language: String {
        SpeechLanguageOption.common.first { $0.code == container.selectedSpeechLanguage }?.displayName ?? container.selectedSpeechLanguage
    }

    @ViewBuilder
    private var actionButton: some View {
        if viewModel.isTranscribing {
            Button("Stop") { viewModel.cancel() }
                .buttonStyle(SynoraSecondaryButtonStyle())
                .keyboardShortcut(container.isCommandPaletteVisible ? nil : .cancelAction)
        } else {
            Button(viewModel.result == nil ? "Transcribe" : "Transcribe Again", action: onStart)
                .buttonStyle(SynoraPrimaryButtonStyle())
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(viewModel.audioURL == nil || container.speechIsBlocked)
        }
    }
}
