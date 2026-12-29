import SwiftUI

/// Facts about the open chat and its latest reply, each group with its source. Its own view,
/// so resource samples do not redraw the messages.
struct ChatInspectorView: View {
    let container: AppContainer
    let viewModel: ChatViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
                target
                latestReply
                vision
                speech
                resources
            }
            .padding(SynoraTokens.Spacing.md)
        }
        .frame(width: SynoraTokens.Size.inspectorWidth)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Inspector")
    }

    private var target: some View {
        let model = viewModel.selectedModelDescriptor
        return InspectorGroup("Next message") {
            InspectorRow("Model", model?.displayName ?? "None")
            InspectorRow("Provider", model?.providerName ?? "None")
            InspectorRow("Location", model?.executionLocation.displayName ?? "Unavailable")
            InspectorRow("Chat privacy", viewModel.activeConversation.privacyClassification.label)
        }
    }

    private var latestReply: some View {
        let metrics = viewModel.lastAssistantMetrics
        return InspectorGroup("Latest reply", provenance: metrics?.throughputProvenance) {
            if viewModel.isGenerating {
                Text("Metrics appear when the reply ends.")
                    .font(SynoraTokens.Typography.caption)
                    .foregroundStyle(.secondary)
            } else if let metrics {
                InspectorRow("Speed", metrics.tokensPerSecond.map(SynoraFormatter.tokensPerSecond))
                InspectorRow("First token (measured)", metrics.timeToFirstTokenSeconds.map(SynoraFormatter.duration))
                InspectorRow("Model load", metrics.modelLoadDurationSeconds.map(SynoraFormatter.duration))
                InspectorRow("Prompt processing", metrics.promptEvalDurationSeconds.map(SynoraFormatter.duration))
                InspectorRow("Generation", metrics.generationDurationSeconds.map(SynoraFormatter.duration))
                InspectorRow("Total time", metrics.totalDurationSeconds.map(SynoraFormatter.duration))
                InspectorRow("Prompt tokens", metrics.usage?.inputTokens.map { $0.formatted() })
                InspectorRow("Reply tokens", metrics.usage?.outputTokens.map { $0.formatted() })
                if let cost = metrics.estimatedCostUSD {
                    InspectorRow("Estimated cost", SynoraFormatter.usd(cost))
                }
            } else {
                Text(viewModel.activeConversation.messages.contains { $0.role == .assistant } ? "This reply has no metrics." : "No reply yet.")
                    .font(SynoraTokens.Typography.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var vision: some View {
        if let metrics = viewModel.lastAssistantMetrics?.visionMetrics ?? viewModel.lastVisionMetrics {
            InspectorGroup("Images", provenance: metrics.provenance) {
                InspectorRow("Count", "\(metrics.imageCount)")
                if let original = metrics.originalDimensions.first { InspectorRow("Original size", original.label) }
                if let processed = metrics.processedDimensions.first { InspectorRow("Sent size", processed.label) }
                InspectorRow("Preparation", SynoraFormatter.duration(metrics.preprocessingDurationSeconds))
                InspectorRow("Photo metadata removed", metrics.metadataStripped ? "Yes" : "No")
            }
        }
    }

    @ViewBuilder
    private var speech: some View {
        if let metrics = viewModel.lastSpeechMetrics ?? container.voiceCoordinator.lastSpeechMetrics {
            InspectorGroup("Speech recognition", provenance: metrics.provenance) {
                InspectorRow("Audio", SynoraFormatter.duration(metrics.audioDurationSeconds))
                InspectorRow("Transcription", SynoraFormatter.duration(metrics.transcriptionDurationSeconds))
                InspectorRow("Real-time factor", metrics.realTimeFactor.map { String(format: "%.2fx", $0) })
                InspectorRow("Language", metrics.detectedLanguage ?? "Automatic")
                InspectorRow("Mode", metrics.mode.rawValue)
            }
        }
        if let metrics = container.speechSynthesisService.lastMetrics {
            InspectorGroup("Read aloud", provenance: metrics.provenance) {
                InspectorRow("Voice", metrics.voiceName)
                InspectorRow("Time to audio", metrics.timeToFirstAudioSeconds.map(SynoraFormatter.duration))
                InspectorRow("Playback", metrics.playbackDurationSeconds.map(SynoraFormatter.duration))
            }
        }
    }

    private var resources: some View {
        InspectorGroup("This Mac", provenance: .measured) {
            if let snapshot = container.latestResourceSnapshot {
                InspectorRow("Memory", "\(SynoraFormatter.bytes(snapshot.usedMemoryBytes)) of \(SynoraFormatter.bytes(snapshot.totalMemoryBytes))")
                InspectorRow("Memory pressure", snapshot.memoryPressure.label)
                InspectorRow("Swap", SynoraFormatter.bytes(snapshot.swapUsedBytes))
                InspectorRow("CPU", snapshot.cpuUtilizationPercent.map(SynoraFormatter.percent) ?? "Sampling")
                InspectorRow("GPU", nil)
            } else {
                Text("Reading system metrics")
                    .font(SynoraTokens.Typography.caption)
                    .foregroundStyle(.secondary)
            }
            if let loaded = container.loadedModels.first(where: { $0.name == viewModel.selectedModelDescriptor?.id.modelName }) {
                InspectorRow("Model memory (estimated)", SynoraFormatter.bytes(loaded.sizeBytes))
            }
        }
    }
}

private struct InspectorGroup<Rows: View>: View {
    let title: String
    let provenance: MetadataProvenance?
    let rows: Rows

    init(_ title: String, provenance: MetadataProvenance? = nil, @ViewBuilder rows: () -> Rows) {
        self.title = title
        self.provenance = provenance
        self.rows = rows()
    }

    var body: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                HStack {
                    Text(title)
                        .font(SynoraTokens.Typography.cardTitle)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    if let provenance { ProvenanceTag(provenance) }
                }
                rows
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A missing value reads "Unavailable" and is never shown as zero.
private struct InspectorRow: View {
    let key: String
    let value: String?

    init(_ key: String, _ value: String?) {
        self.key = key
        self.value = value
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(key)
                .foregroundStyle(.secondary)
            Spacer(minLength: SynoraTokens.Spacing.sm)
            Text(value ?? "Unavailable")
                .monospacedDigit()
                .foregroundStyle(value == nil ? .secondary : .primary)
                .contentTransition(.numericText())
                .multilineTextAlignment(.trailing)
        }
        .font(SynoraTokens.Typography.caption)
        .lineLimit(1)
        .synoraAnimation(.standard, value: value)
        .accessibilityElement(children: .combine)
    }
}
