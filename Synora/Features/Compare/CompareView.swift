import SwiftUI

/// One prompt, two models, side by side.
public struct CompareView: View {
    @Bindable var container: AppContainer
    @Bindable var viewModel: CompareViewModel

    public init(container: AppContainer, viewModel: CompareViewModel) {
        self.container = container
        self.viewModel = viewModel
    }

    private var hasModels: Bool {
        viewModel.availableModels.contains { !container.localOnlyMode || $0.executionLocation == .local }
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let message = viewModel.errorBanner {
                ErrorBanner(title: "Something needs your attention", message: message) { viewModel.errorBanner = nil }
                    .frame(maxWidth: SynoraTokens.Size.readingWidth)
                    .padding(.horizontal, SynoraTokens.Spacing.xxl)
                    .padding(.top, SynoraTokens.Spacing.sm)
            }
            if hasModels {
                HStack(spacing: 0) {
                    CompareColumn(container: container, viewModel: viewModel, side: .left)
                    Divider()
                    CompareColumn(container: container, viewModel: viewModel, side: .right)
                }
                .frame(maxHeight: .infinity)
                CompareComposer(container: container, viewModel: viewModel)
            } else {
                EmptyStateView(
                    symbol: "square.split.2x1",
                    title: "No models to compare",
                    message: "Install a local model, or connect a cloud provider in Providers.",
                    actionTitle: "Open Models",
                    action: { container.selectedDestination = .models }
                )
            }
        }
        .synoraAnimation(.standard, value: viewModel.errorBanner)
        .navigationTitle("Compare")
        .alert(
            "Authorize Cloud Comparison?",
            isPresented: $viewModel.requiresCloudConfirmation
        ) {
            Button("Cancel", role: .cancel) {}
            Button("Authorize & Compare") {
                viewModel.confirmCloudComparison()
            }
        } message: {
            Text("This comparison will transmit your prompt externally to \(viewModel.pendingCloudTargetsSummary) and may incur cloud API charges.")
        }
    }
}

// MARK: - Column

/// Reads only its own side, so text arriving on one side does not redraw the other.
private struct CompareColumn: View {
    let container: AppContainer
    @Bindable var viewModel: CompareViewModel
    let side: ComparisonMetric.Side

    private var name: String { side == .left ? "Model A" : "Model B" }
    private var state: ComparisonSideState { side == .left ? viewModel.left : viewModel.right }

    var body: some View {
        let state = state
        VStack(spacing: 0) {
            header(state)
            ScrollView {
                reply(state)
                    .frame(maxWidth: SynoraTokens.Size.readingWidth, alignment: .leading)
                    .padding(.horizontal, SynoraTokens.Spacing.lg)
                    .padding(.vertical, SynoraTokens.Spacing.md)
                    .frame(maxWidth: .infinity)
            }
            CompareMetricsView(viewModel: viewModel, side: side)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }

    private func header(_ state: ComparisonSideState) -> some View {
        HStack(spacing: SynoraTokens.Spacing.sm) {
            ModelPickerButton(container: container, model: viewModel.model(for: state.selectedModelID), label: name, arrowEdge: .bottom) { model in
                if side == .left { viewModel.left.selectedModelID = model.id } else { viewModel.right.selectedModelID = model.id }
            }
            .disabled(state.isGenerating)
            Spacer(minLength: 0)
            if state.isGenerating {
                SynoraIconButton(systemImage: "stop.circle", label: "Stop \(name)") {
                    if side == .left { viewModel.stopLeft() } else { viewModel.stopRight() }
                }
                .synoraTransition(.fade)
            } else if state.resultModelID != nil {
                switch state.status {
                case .cancelled: StatusBadge("Stopped", tone: .warning)
                case .failed: StatusBadge("Failed", tone: .critical)
                case .completed, .streaming:
                    if !state.content.isEmpty { SynoraCopyButton(label: "Copy reply") { self.state.content } }
                }
            }
        }
        .padding(.horizontal, SynoraTokens.Spacing.sm)
        .frame(height: SynoraTokens.Size.paletteRow + SynoraTokens.Spacing.sm)
        .synoraAnimation(.quick, value: state.isGenerating)
    }

    @ViewBuilder
    private func reply(_ state: ComparisonSideState) -> some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
            if let author = state.resultModelID, author != state.selectedModelID {
                Text("Reply from \(author.modelName)")
                    .font(SynoraTokens.Typography.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            if !state.reasoning.isEmpty {
                ReasoningDisclosureView(reasoning: state.reasoning, isStreaming: state.isGenerating && state.content.isEmpty)
            }
            if !state.content.isEmpty { MarkdownMessageView(content: state.content) }
            if state.isGenerating {
                StreamingIndicator(
                    !state.content.isEmpty ? "Writing" : !state.reasoning.isEmpty ? "Thinking" : "Waiting for \(state.resultModelID?.modelName ?? "the model")",
                    isAnimated: state.content.isEmpty
                )
            }
            if let error = state.errorMessage {
                SynoraNotice(error, symbol: "exclamationmark.triangle.fill", tone: .critical)
            }
            if state.resultModelID == nil {
                Text("The reply appears here.")
                    .font(SynoraTokens.Typography.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Measured values under each reply, on the same rows in both columns.
private struct CompareMetricsView: View {
    let viewModel: CompareViewModel
    let side: ComparisonMetric.Side

    var body: some View {
        let rows = ComparisonMetric.rows(left: viewModel.left.metrics, right: viewModel.right.metrics)
        if !rows.isEmpty {
            VStack(spacing: SynoraTokens.Spacing.xxs) {
                ForEach(rows) { row in
                    HStack(spacing: SynoraTokens.Spacing.xs) {
                        Text(row.name)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: SynoraTokens.Spacing.xs)
                        if row.better == side {
                            Text("Faster")
                                .foregroundStyle(SynoraTokens.Colors.success)
                                .synoraTransition(.fade)
                        }
                        Text(row.value(for: side) ?? "–")
                            .fontWeight(row.better == side ? .semibold : .regular)
                            .contentTransition(.numericText())
                            .accessibilityLabel(row.value(for: side) ?? "Not available")
                    }
                    .accessibilityElement(children: .combine)
                }
                HStack {
                    Spacer()
                    if let metrics = side == .left ? viewModel.left.metrics : viewModel.right.metrics {
                        ProvenanceTag(metrics.throughputProvenance)
                    }
                }
                .frame(height: SynoraTokens.Spacing.xl)
            }
            .font(SynoraTokens.Typography.caption.monospacedDigit())
            .lineLimit(1)
            .padding(SynoraTokens.Spacing.md)
            .background(
                RoundedRectangle(cornerRadius: SynoraTokens.Radius.card, style: .continuous)
                    .fill(SynoraTokens.Colors.surface)
            )
            .padding(SynoraTokens.Spacing.md)
            .synoraAnimation(.standard, value: rows)
            .synoraTransition(.rise)
        }
    }
}

// MARK: - Composer

private struct CompareComposer: View {
    let container: AppContainer
    @Bindable var viewModel: CompareViewModel
    @State private var showsTemperature = false
    @FocusState private var isFocused: Bool

    private var canCompare: Bool {
        !viewModel.promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let isGenerating = viewModel.isAnyGenerating
        VStack(spacing: SynoraTokens.Spacing.sm) {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                SynoraGrowingTextEditor(text: $viewModel.promptText, prompt: "Ask both models the same thing")
                    .focused($isFocused)
                HStack(spacing: SynoraTokens.Spacing.xxs) {
                    temperatureButton
                    Spacer(minLength: SynoraTokens.Spacing.xs)
                    SynoraSendButton(isGenerating: isGenerating) {
                        if isGenerating { viewModel.stopAll() } else { viewModel.requestComparisonRun() }
                    }
                    .disabled(!isGenerating && !canCompare)
                    .keyboardShortcut(shortcut(isGenerating: isGenerating))
                    .help(isGenerating ? "Stop both (Esc)" : "Compare (⌘↩)")
                    .accessibilityLabel(isGenerating ? "Stop both" : "Compare")
                }
            }
            .synoraComposerSurface(isFocused: isFocused)
            .synoraAnimation(.quick, value: viewModel.promptText.count(where: \.isNewline))
            statusLine
        }
        .frame(maxWidth: SynoraTokens.Size.readingWidth + SynoraTokens.Spacing.xxl)
        .padding(.horizontal, SynoraTokens.Spacing.md)
        .padding(.bottom, SynoraTokens.Spacing.sm)
        .padding(.top, SynoraTokens.Spacing.xs)
        .onAppear { isFocused = true }
        .onChange(of: container.isCommandPaletteVisible) { _, visible in if !visible { isFocused = true } }
    }

    private func shortcut(isGenerating: Bool) -> KeyboardShortcut? {
        guard isGenerating else { return KeyboardShortcut(.return, modifiers: .command) }
        return container.isCommandPaletteVisible ? nil : KeyboardShortcut(.escape, modifiers: [])
    }

    private var temperatureButton: some View {
        Button {
            showsTemperature.toggle()
        } label: {
            HStack(spacing: SynoraTokens.Spacing.xs) {
                Image(systemName: "slider.horizontal.3")
                    .font(SynoraTokens.Typography.icon(SynoraTokens.Size.iconRow))
                Text("Temperature \(viewModel.temperature, format: .number.precision(.fractionLength(1)))")
                    .font(SynoraTokens.Typography.callout.monospacedDigit())
            }
            .padding(.horizontal, SynoraTokens.Spacing.sm)
            .frame(height: SynoraTokens.Size.iconButton)
            .contentShape(Rectangle())
        }
        .buttonStyle(SynoraGhostButtonStyle())
        .help("Used for both models")
        .popover(isPresented: $showsTemperature, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                LabeledContent("Temperature") {
                    Text(viewModel.temperature, format: .number.precision(.fractionLength(1))).monospacedDigit()
                }
                Slider(value: $viewModel.temperature, in: 0...1.5, step: 0.1)
                    .labelsHidden()
                    .accessibilityLabel("Temperature")
                Text("Lower is more predictable, higher is more varied. Both models use it.")
                    .font(SynoraTokens.Typography.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(SynoraTokens.Spacing.lg)
            .frame(width: SynoraTokens.Size.popoverWidth)
        }
    }

    private var statusLine: some View {
        let cloud = [viewModel.left.selectedModelID, viewModel.right.selectedModelID]
            .compactMap(viewModel.model(for:))
            .filter { $0.executionLocation == .cloud }
            .map(\.providerName)
        return HStack {
            if cloud.isEmpty {
                LocationLabel(isLocal: true, destination: "")
            } else if container.localOnlyMode {
                StatusBadge("Blocked by Local-Only Mode", tone: .critical, symbol: "lock.shield.fill")
            } else {
                LocationLabel(isLocal: false, destination: cloud.count == 2 && cloud[0] != cloud[1] ? "\(cloud[0]) and \(cloud[1])" : cloud[0])
            }
            Spacer()
        }
        .padding(.horizontal, SynoraTokens.Spacing.md)
        .frame(height: SynoraTokens.Size.compactButtonHeight)
    }
}
