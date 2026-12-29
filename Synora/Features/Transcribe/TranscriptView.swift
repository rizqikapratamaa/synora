import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// A finished transcript: editable text, or timestamped segments that follow the audio.
struct TranscriptView: View {
    @Bindable var viewModel: TranscribeViewModel
    let result: TranscriptionResult
    let onSummarize: () -> Void

    @State private var mode = Mode.text
    @State private var query = ""

    private enum Mode: String, CaseIterable, Identifiable {
        case text = "Text"
        case segments = "Timestamps"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
            HStack(spacing: SynoraTokens.Spacing.sm) {
                if !result.segments.isEmpty {
                    Picker("Show", selection: $mode) {
                        ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                if mode == .segments {
                    SynoraSearchField("Search transcript", text: $query)
                        .frame(maxWidth: SynoraTokens.Size.popoverWidth)
                        .synoraTransition(.fade)
                }
                Spacer(minLength: 0)
                SynoraCopyButton(label: "Copy transcript") { viewModel.text }
                Button("Summarize in Chat", action: onSummarize)
                    .buttonStyle(SynoraSecondaryButtonStyle())
                exportMenu
            }
            .synoraAnimation(.quick, value: mode)

            Text(summary)
                .font(SynoraTokens.Typography.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            if mode == .text || result.segments.isEmpty {
                TextEditor(text: $viewModel.text)
                    .font(SynoraTokens.Typography.reading)
                    .lineSpacing(SynoraTokens.Spacing.xxs)
                    .scrollContentBackground(.hidden)
                    // Lines up with the text above, past the inset the editor adds.
                    .padding(.horizontal, -SynoraTokens.Spacing.xxs)
                    .accessibilityLabel("Transcript text")
            } else {
                segments
            }
        }
        .frame(maxWidth: SynoraTokens.Size.readingWidth)
        .padding(.horizontal, SynoraTokens.Spacing.xxl)
        .padding(.top, SynoraTokens.Spacing.lg)
        .frame(maxWidth: .infinity)
    }

    private var summary: String {
        [
            result.providerName,
            result.detectedLanguage,
            "\(SynoraFormatter.clock(result.metrics.audioDurationSeconds)) of audio read in \(SynoraFormatter.duration(result.metrics.transcriptionDurationSeconds))",
            result.metrics.realTimeFactor.map { String(format: "%.2f× real time", $0) },
            result.segments.isEmpty ? nil : "\(result.segments.count) segments",
            viewModel.hasEdits ? "edited" : nil
        ].compactMap { $0 }.joined(separator: ", ")
    }

    private var segments: some View {
        let matches = TranscriptSearch.matches(result.segments, query: query)
        return Group {
            if matches.isEmpty {
                EmptyStateView(symbol: "magnifyingglass", title: "No matches", message: "Nothing in this transcript contains “\(query)”.")
            } else {
                SegmentList(segments: matches, viewModel: viewModel)
            }
        }
    }

    // MARK: Export

    private var exportMenu: some View {
        Menu("Export") {
            if viewModel.hasEdits {
                let kept = TranscriptExportFormat.allCases.filter { $0.includesEdits(to: result) }.map(\.rawValue)
                Section("Your edits are included only in \(kept.joined(separator: " and "))") { formats }
            } else {
                formats
            }
        }
        .menuStyle(.button)
        .buttonStyle(SynoraSecondaryButtonStyle())
        .fixedSize()
    }

    private var formats: some View {
        ForEach(TranscriptExportFormat.allCases) { format in
            Button("\(format.rawValue)…") { export(format) }
                .disabled(!format.isAvailable(for: result))
        }
    }

    private func export(_ format: TranscriptExportFormat) {
        let panel = NSSavePanel()
        let name = viewModel.audioURL?.deletingPathExtension().lastPathComponent ?? "transcript"
        panel.nameFieldStringValue = "\(name).\(format.fileExtension)"
        panel.allowedContentTypes = [UTType(filenameExtension: format.fileExtension) ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let content = try TranscriptExporter.export(result: result, editedFullText: viewModel.text, format: format)
            try content.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }
}

enum TranscriptSearch {
    static func matches(_ segments: [TranscriptionSegment], query: String) -> [TranscriptionSegment] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? segments : segments.filter { $0.text.localizedStandardContains(query) }
    }

    /// The segment being spoken at a position, or nil during silence and before playback starts.
    static func current(in segments: [TranscriptionSegment], at seconds: Double) -> UUID? {
        seconds > 0 ? segments.last { $0.startSeconds <= seconds && seconds < $0.endSeconds }?.id : nil
    }
}

private struct SegmentList: View {
    let segments: [TranscriptionSegment]
    let viewModel: TranscribeViewModel
    @State private var current: UUID?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: SynoraTokens.Spacing.xxxs) {
                ForEach(segments) { segment in
                    SegmentRow(segment: segment, isCurrent: current == segment.id) {
                        viewModel.play(from: segment.startSeconds)
                    }
                }
            }
            .padding(.bottom, SynoraTokens.Spacing.lg)
        }
        // Lines up the times with the text above, past the row's own padding.
        .padding(.horizontal, -SynoraTokens.Spacing.sm)
        .background { CurrentSegmentTracker(segments: segments, playback: viewModel.playback, current: $current).accessibilityHidden(true) }
    }
}

/// Reads the position on its own, so the list redraws only when another segment begins.
private struct CurrentSegmentTracker: View {
    let segments: [TranscriptionSegment]
    let playback: AudioPlayback
    @Binding var current: UUID?

    var body: some View {
        Color.clear.onChange(of: TranscriptSearch.current(in: segments, at: playback.position), initial: true) { _, id in
            current = id
        }
    }
}

private struct SegmentRow: View {
    let segment: TranscriptionSegment
    let isCurrent: Bool
    let onPlay: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: SynoraTokens.Spacing.sm) {
            Button(action: onPlay) {
                Text(SynoraFormatter.clock(segment.startSeconds))
                    .font(SynoraTokens.Typography.callout.monospacedDigit())
                    .foregroundStyle(SynoraTokens.Colors.accent)
                    .padding(.horizontal, SynoraTokens.Spacing.sm)
                    .frame(height: SynoraTokens.Size.compactButtonHeight)
            }
            .buttonStyle(SynoraGhostButtonStyle())
            .frame(width: SynoraTokens.Size.timestampColumn, alignment: .leading)
            .help("Play from \(SynoraFormatter.clock(segment.startSeconds)) to hear this part")
            .accessibilityLabel("Play from \(SynoraFormatter.clock(segment.startSeconds))")
            Text(segment.text)
                .font(SynoraTokens.Typography.reading)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, SynoraTokens.Spacing.xxs)
        .background { if isCurrent { SynoraSelectionHighlight() } }
        .synoraAnimation(.quick, value: isCurrent)
        .accessibilityElement(children: .contain)
    }
}
