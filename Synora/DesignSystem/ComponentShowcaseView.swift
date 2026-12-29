import SwiftUI

/// Interactive catalog of Synora's design system (ADR-0020, ADR-0051).
/// Every value shown here is sample content and is labeled as such.
public struct ComponentShowcaseView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.xxl) {
                SectionHeader(
                    "Design system",
                    subtitle: "The shared colors, type, motion and controls behind every screen. Values on this page are samples."
                )

                ShowcaseSection("Color", note: "Teal and blue only ever mean where a model runs.") {
                    ColorShowcase()
                }
                ShowcaseSection("Type") {
                    TypeShowcase()
                }
                ShowcaseSection("Buttons", note: "One primary action per view.") {
                    ButtonShowcase()
                }
                ShowcaseSection("Location and status") {
                    StatusShowcase()
                }
                ShowcaseSection(
                    "Motion",
                    note: reduceMotion
                        ? "Reduce Motion is on, so movement is replaced with a short fade."
                        : "Turn on Reduce Motion in System Settings to see the fade versions."
                ) {
                    MotionShowcase()
                }
                ShowcaseSection("Metrics") {
                    MetricShowcase()
                }
                ShowcaseSection("Activity", note: "These loop only while something is in progress and the window is visible.") {
                    ActivityShowcase()
                }
                ShowcaseSection("Voice", note: "In Voice, the ring shows real microphone levels and real speech progress.") {
                    VoiceShowcase()
                }
                ShowcaseSection("Messages") {
                    MessageShowcase()
                }
                ShowcaseSection("Feedback") {
                    FeedbackShowcase()
                }
            }
            .frame(maxWidth: SynoraTokens.Size.readingWidth, alignment: .leading)
            .padding(SynoraTokens.Spacing.xxl)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct VoiceShowcase: View {
    private let samples: [(name: String, symbol: String, ring: VoiceOrb.Ring)] = [
        ("Ready", "mic.fill", .rest),
        ("Listening", "arrow.up", .levels((0..<VoiceOrb.levelCount).map { 0.5 + 0.4 * sin(Double($0) / 2) })),
        ("Working", "stop.fill", .working),
        ("Speaking", "mic.fill", .progress(0.4))
    ]

    var body: some View {
        HStack(spacing: SynoraTokens.Spacing.lg) {
            ForEach(samples, id: \.name) { sample in
                VStack(spacing: SynoraTokens.Spacing.xs) {
                    VoiceOrb(symbol: sample.symbol, ring: sample.ring, isProminent: sample.name == "Listening", size: SynoraTokens.Size.orbCompact)
                        .accessibilityHidden(true)
                    Text(sample.name)
                        .font(SynoraTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct ShowcaseSection<Content: View>: View {
    let title: String
    let note: String?
    let content: Content

    init(_ title: String, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
            SectionHeader(title, subtitle: note)
            content
        }
    }
}

private struct ColorShowcase: View {
    private struct Entry: Identifiable {
        let name: String
        let swatch: SynoraSwatch
        var id: String { name }
    }

    private let entries = [
        Entry(name: "Accent", swatch: SynoraPalette.accent),
        Entry(name: "Local", swatch: SynoraPalette.local),
        Entry(name: "Cloud", swatch: SynoraPalette.cloud),
        Entry(name: "Success", swatch: SynoraPalette.success),
        Entry(name: "Warning", swatch: SynoraPalette.warning),
        Entry(name: "Danger", swatch: SynoraPalette.danger),
        Entry(name: "Info", swatch: SynoraPalette.info),
        Entry(name: "Sunken surface", swatch: SynoraPalette.sunken)
    ]

    var body: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 150), spacing: SynoraTokens.Spacing.md)],
            alignment: .leading,
            spacing: SynoraTokens.Spacing.md
        ) {
            ForEach(entries) { entry in
                HStack(spacing: SynoraTokens.Spacing.sm) {
                    RoundedRectangle(cornerRadius: SynoraTokens.Radius.control, style: .continuous)
                        .fill(entry.swatch.color)
                        .frame(width: SynoraTokens.Size.iconHero, height: SynoraTokens.Size.iconHero)
                    VStack(alignment: .leading, spacing: SynoraTokens.Spacing.xxxs) {
                        Text(entry.name).font(SynoraTokens.Typography.cardTitle)
                        Text(String(format: "%06X / %06X", entry.swatch.light, entry.swatch.dark))
                            .font(SynoraTokens.Typography.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct TypeShowcase: View {
    var body: some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
            Text("Display").font(SynoraTokens.Typography.display)
            Text("Page title").font(SynoraTokens.Typography.pageTitle)
            Text("Section title").font(SynoraTokens.Typography.sectionTitle)
            Text("Reading text for messages, kept to a comfortable line length.").font(SynoraTokens.Typography.reading)
            Text("Caption for supporting detail").font(SynoraTokens.Typography.caption).foregroundStyle(.secondary)
            Text("1,284 tokens").font(SynoraTokens.Typography.metricValue)
        }
    }
}

private struct ButtonShowcase: View {
    @State private var isMuted = false

    var body: some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
            HStack(spacing: SynoraTokens.Spacing.sm) {
                Button("Primary") {}.buttonStyle(SynoraPrimaryButtonStyle())
                Button("Secondary") {}.buttonStyle(SynoraSecondaryButtonStyle())
                Button("Delete") {}.buttonStyle(SynoraDestructiveButtonStyle())
                SynoraIconButton(
                    systemImage: isMuted ? "speaker.slash" : "speaker.wave.2",
                    label: isMuted ? "Unmute" : "Mute"
                ) {
                    isMuted.toggle()
                }
            }
            HStack(spacing: SynoraTokens.Spacing.sm) {
                Button("Primary") {}.buttonStyle(SynoraPrimaryButtonStyle())
                Button("Secondary") {}.buttonStyle(SynoraSecondaryButtonStyle())
                Button("Delete") {}.buttonStyle(SynoraDestructiveButtonStyle())
            }
            .disabled(true)
        }
    }
}

private struct StatusShowcase: View {
    var body: some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
            HStack(spacing: SynoraTokens.Spacing.xl) {
                LocationLabel(isLocal: true, destination: "")
                LocationLabel(isLocal: false, destination: "Anthropic")
            }
            HStack(spacing: SynoraTokens.Spacing.sm) {
                StatusBadge("Running", tone: .positive)
                StatusBadge("Elevated", tone: .warning)
                StatusBadge("Offline", tone: .critical)
                StatusBadge("Local-only", tone: .info, symbol: "lock.shield")
                StatusBadge("Idle", tone: .neutral)
            }
            HStack(spacing: SynoraTokens.Spacing.sm) {
                ProvenanceTag(.measured)
                ProvenanceTag(.runtimeReported)
                ProvenanceTag(.providerReported)
                ProvenanceTag(.estimated)
                ProvenanceTag(.unavailable)
            }
            SynoraNotice("Sample notice about something that needs a decision", symbol: "exclamationmark.triangle.fill", tone: .warning)
        }
    }
}

private struct MotionShowcase: View {
    @State private var isGenerating = false
    @State private var showsPanel = false
    @State private var draft = ""
    @State private var selection = 0
    @State private var items = [0, 1]
    @Namespace private var namespace

    private let tabs = ["Chat", "Voice", "Compare"]

    var body: some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.lg) {
            row("Standard", detail: "Selection slides to the row you pick") {
                HStack(spacing: SynoraTokens.Spacing.xxs) {
                    ForEach(tabs.indices, id: \.self) { index in
                        Button {
                            withSynoraAnimation { selection = index }
                        } label: {
                            Text(tabs[index])
                                .font(SynoraTokens.Typography.control)
                                .padding(.horizontal, SynoraTokens.Spacing.md)
                                .frame(height: SynoraTokens.Size.iconButton)
                                .background {
                                    if selection == index {
                                        RoundedRectangle(cornerRadius: SynoraTokens.Radius.control, style: .continuous)
                                            .fill(SynoraTokens.Colors.selectionFill)
                                            .matchedGeometryEffect(id: "selection", in: namespace)
                                    }
                                }
                        }
                        .buttonStyle(SynoraGhostButtonStyle())
                        .accessibilityAddTraits(selection == index ? .isSelected : [])
                    }
                }
            }

            row("Emphasized", detail: "Send becomes Stop") {
                SynoraSendButton(isGenerating: isGenerating) { isGenerating.toggle() }
            }

            row("Growing editor", detail: "Grows with its text, then scrolls") {
                SynoraGrowingTextEditor(text: $draft, prompt: "Type several lines")
                    .padding(SynoraTokens.Spacing.md)
                    .synoraPanel()
            }

            row("Rise", detail: "New content settles in from below") {
                VStack(alignment: .leading, spacing: SynoraTokens.Spacing.xs) {
                    HStack(spacing: SynoraTokens.Spacing.sm) {
                        Button("Add row") {
                            withSynoraAnimation { items.append((items.last ?? 0) + 1) }
                        }
                        .disabled(items.count >= 4)
                        Button("Remove row") {
                            withSynoraAnimation { _ = items.popLast() }
                        }
                        .disabled(items.isEmpty)
                    }
                    .buttonStyle(SynoraSecondaryButtonStyle())
                    ForEach(items, id: \.self) { item in
                        Text("Sample row \(item + 1)")
                            .font(SynoraTokens.Typography.callout)
                            .synoraTransition(.rise)
                    }
                }
            }

            row("Overlay", detail: "Panels grow from their top edge") {
                VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
                    Button(showsPanel ? "Hide panel" : "Show panel") {
                        withSynoraAnimation { showsPanel.toggle() }
                    }
                    .buttonStyle(SynoraSecondaryButtonStyle())
                    if showsPanel {
                        Text("Sample panel")
                            .font(SynoraTokens.Typography.callout)
                            .padding(SynoraTokens.Spacing.lg)
                            .synoraPanel()
                            .synoraTransition(.overlay)
                    }
                }
            }
        }
    }

    private func row<Demo: View>(_ title: String, detail: String, @ViewBuilder demo: () -> Demo) -> some View {
        HStack(alignment: .top, spacing: SynoraTokens.Spacing.lg) {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.xxxs) {
                Text(title).font(SynoraTokens.Typography.cardTitle)
                Text(detail)
                    .font(SynoraTokens.Typography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 200, alignment: .leading)
            demo()
            Spacer(minLength: 0)
        }
    }
}

private struct MetricShowcase: View {
    @State private var throughput = 42.3

    var body: some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: SynoraTokens.Spacing.md)], spacing: SynoraTokens.Spacing.md) {
                MetricCard(title: "Unified memory", value: "9.4 / 16 GB", subtitle: "Sample value", symbol: "memorychip", tone: .positive, provenance: .measured)
                MetricCard(title: "Throughput", value: String(format: "%.1f tok/s", throughput), subtitle: "Sample value", symbol: "bolt", tone: .info, provenance: .runtimeReported)
                MetricCard(title: "GPU", value: "Unavailable", subtitle: "Shown when macOS offers no reading", symbol: "cpu", tone: .neutral, provenance: .unavailable)
            }
            Button("Change sample value") {
                throughput = throughput == 42.3 ? 57.8 : 42.3
            }
            .buttonStyle(SynoraSecondaryButtonStyle())
        }
    }
}

private struct ActivityShowcase: View {
    @State private var level = 0.4

    var body: some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.lg) {
            StreamingIndicator("Writing")
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                SkeletonBlock(width: 260)
                SkeletonBlock(width: 340)
                SkeletonBlock(width: 180)
            }
            HStack(spacing: SynoraTokens.Spacing.lg) {
                AudioLevelMeterView(level: Float(level))
                Slider(value: $level, in: 0...1) { Text("Sample audio level") }
                    .labelsHidden()
                    .frame(width: 180)
            }
        }
    }
}

private struct MessageShowcase: View {
    var body: some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
            ReasoningDisclosureView(reasoning: "Sample reasoning text, collapsed until you open it.")
            MarkdownMessageView(content: """
            ### Sample reply
            Replies support **bold**, `inline code` and lists:
            - First point
            - Second point

            > Quoted text stays quiet.

            ```swift
            let model = ModelID(providerID: .ollama, modelName: "qwen2.5:7b")
            ```
            """)
        }
    }
}

private struct FeedbackShowcase: View {
    var body: some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.lg) {
            ErrorBanner(message: "Sample error: Ollama isn't running. Start it from Runtimes.")
            EmptyStateView(
                symbol: "bubble.left.and.bubble.right",
                title: "No conversations yet",
                message: "Start a chat and it will appear here."
            )
            .frame(height: 200)
        }
    }
}
