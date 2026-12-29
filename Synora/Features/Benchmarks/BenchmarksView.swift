import AppKit
import Charts
import SwiftUI
import UniformTypeIdentifiers

public struct BenchmarksView: View {
    @Bindable var container: AppContainer

    @State private var selectedModelID: ModelID?
    @State private var selectedPresetID: String = BenchmarkPromptPreset.builtIn[0].id
    @State private var iterations: Int = 2
    @State private var showCloudBenchmarkConfirm = false
    @State private var showClearConfirm = false

    public init(container: AppContainer) {
        self.container = container
    }

    private var selectableModels: [ModelDescriptor] {
        container.localOnlyMode
            ? container.catalogModels.filter { $0.executionLocation == .local }
            : container.catalogModels
    }

    private var selectedModel: ModelDescriptor? {
        if let id = selectedModelID {
            return selectableModels.first(where: { $0.id == id })
        }
        return selectableModels.first
    }

    private var selectedPreset: BenchmarkPromptPreset {
        BenchmarkPromptPreset.builtIn.first(where: { $0.id == selectedPresetID }) ?? BenchmarkPromptPreset.builtIn[0]
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.lg) {
                SectionHeader(
                    "Inference Benchmarks",
                    subtitle: "Repeatable TTFT, throughput, and host-level unified memory delta runs stored locally in SQLite."
                ) {
                    HStack(spacing: SynoraTokens.Spacing.sm) {
                        Button("Export Markdown…") { exportReport() }
                            .buttonStyle(SynoraSecondaryButtonStyle())
                            .disabled(container.benchmarkRuns.isEmpty)
                        Button("Clear History") { showClearConfirm = true }
                            .buttonStyle(SynoraDestructiveButtonStyle())
                            .disabled(container.benchmarkRuns.isEmpty)
                    }
                }

                if let err = container.lastErrorBanner {
                    ErrorBanner(title: "Benchmark Notice", message: err, onDismiss: { container.lastErrorBanner = nil })
                }

                // Runner configuration card
                SurfaceCard {
                    VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
                        Text("Run Benchmark").font(SynoraTokens.Typography.cardTitle)

                        HStack(spacing: SynoraTokens.Spacing.md) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Target Model").font(SynoraTokens.Typography.caption).foregroundStyle(.secondary)
                                Picker("Model", selection: Binding(
                                    get: { selectedModel?.id },
                                    set: { selectedModelID = $0 }
                                )) {
                                    if selectableModels.isEmpty {
                                        Text("No models available").tag(Optional<ModelID>.none)
                                    }
                                    ForEach(selectableModels) { model in
                                        Text("\(model.displayName) (\(model.providerName))").tag(Optional(model.id))
                                    }
                                }
                                .labelsHidden()
                                .frame(minWidth: 240)
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Prompt Workload").font(SynoraTokens.Typography.caption).foregroundStyle(.secondary)
                                Picker("Workload", selection: $selectedPresetID) {
                                    ForEach(BenchmarkPromptPreset.builtIn) { preset in
                                        Text(preset.label).tag(preset.id)
                                    }
                                }
                                .labelsHidden()
                                .frame(minWidth: 190)
                            }

                            Stepper("Iterations: \(iterations)", value: $iterations, in: 1...5)
                                .frame(width: 145)

                            Spacer()

                            if container.isRunningBenchmark {
                                Button("Cancel") { container.cancelBenchmark() }
                                    .buttonStyle(SynoraDestructiveButtonStyle())
                            } else {
                                Button("Run Benchmark") {
                                    guard let model = selectedModel else { return }
                                    if model.executionLocation == .cloud {
                                        showCloudBenchmarkConfirm = true
                                    } else {
                                        container.startBenchmark(model: model, preset: selectedPreset, iterations: iterations)
                                    }
                                }
                                .buttonStyle(SynoraPrimaryButtonStyle())
                                .disabled(selectedModel == nil)
                            }
                        }

                        if container.isRunningBenchmark, let status = container.benchmarkProgressText {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(status).font(SynoraTokens.Typography.caption).foregroundStyle(.secondary)
                            }
                        }

                        Text("Methodology: TTFT and wall-clock time are measured client-side; tok/s uses runtime/provider-reported token counts when available. Memory delta reflects host-level unified memory change, not isolated per-request VRAM.")
                            .font(SynoraTokens.Typography.micro)
                            .foregroundStyle(.secondary)
                    }
                }

                // Throughput Comparison Chart
                let chartable = container.benchmarkRuns.filter { $0.averageTokensPerSecond != nil }.prefix(10)
                if !chartable.isEmpty {
                    SurfaceCard {
                        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                            SectionHeader("Average Throughput (tok/s)", subtitle: "Latest \(chartable.count) benchmark runs with reported throughput")
                            Chart(Array(chartable)) { run in
                                BarMark(
                                    x: .value("Throughput", run.averageTokensPerSecond ?? 0),
                                    y: .value("Model", "\(run.modelID.modelName) · \(run.promptLabel)")
                                )
                                .foregroundStyle(run.executionLocation == .local ? SynoraTokens.Colors.localBadge : SynoraTokens.Colors.cloudBadge)
                                .annotation(position: .trailing) {
                                    Text(SynoraFormatter.tokensPerSecond(run.averageTokensPerSecond ?? 0))
                                        .font(SynoraTokens.Typography.micro.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(height: CGFloat(max(120, chartable.count * 34)))
                        }
                    }
                }

                // Historical Runs List
                if container.benchmarkRuns.isEmpty {
                    EmptyStateView(
                        symbol: "speedometer",
                        title: "No Benchmarks Recorded Yet",
                        message: "Select an installed local model or configured cloud model above and click Run Benchmark to record real TTFT and throughput metrics."
                    )
                } else {
                    VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                        SectionHeader("Recorded Runs (\(container.benchmarkRuns.count))")
                        ForEach(container.benchmarkRuns) { run in
                            SurfaceCard {
                                HStack(alignment: .top, spacing: SynoraTokens.Spacing.md) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Text(run.modelID.modelName).font(SynoraTokens.Typography.cardTitle)
                                            CapabilityBadge(run.providerName)
                                            CapabilityBadge(run.promptLabel)
                                            ProvenanceTag(run.throughputProvenance)
                                        }
                                        HStack(spacing: 12) {
                                            Text("\(run.iterations.count) run(s)")
                                            Text("Avg TTFT: \(run.averageTTFTSeconds.map(SynoraFormatter.duration) ?? "—")")
                                            Text("Avg Speed: \(run.averageTokensPerSecond.map(SynoraFormatter.tokensPerSecond) ?? "Unavailable")")
                                            Text("Avg Total: \(SynoraFormatter.duration(run.averageTotalDurationSeconds))")
                                            if let delta = run.hostMemoryDeltaBytes {
                                                let sign = delta >= 0 ? "+" : ""
                                                Text("Host RAM Δ: \(sign)\(SynoraFormatter.bytes(abs(delta)))")
                                            }
                                        }
                                        .font(SynoraTokens.Typography.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(run.createdAt, style: .relative)
                                        .font(SynoraTokens.Typography.micro)
                                        .foregroundStyle(.secondary)
                                    SynoraIconButton(systemImage: "trash", label: "Delete Benchmark Run", role: .destructive) {
                                        Task { await container.deleteBenchmarkRun(id: run.id) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(SynoraTokens.Spacing.lg)
        }
        .alert("Run Cloud API Benchmark?", isPresented: $showCloudBenchmarkConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Authorize & Run") {
                if let model = selectedModel {
                    container.startBenchmark(model: model, preset: selectedPreset, iterations: iterations)
                }
            }
        } message: {
            Text("Benchmarking \(selectedModel?.displayName ?? "this cloud model") for \(iterations) iteration(s) will send billable API requests to \(selectedModel?.providerName ?? "the provider").")
        }
        .confirmationDialog("Clear All Benchmark History?", isPresented: $showClearConfirm) {
            Button("Clear All Runs", role: .destructive) {
                Task { await container.clearBenchmarkRuns() }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func exportReport() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "synora-benchmarks.md"
        panel.allowedContentTypes = [.plainText]
        if panel.runModal() == .OK, let url = panel.url {
            let md = container.benchmarkService.exportMarkdown(runs: container.benchmarkRuns)
            try? md.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
