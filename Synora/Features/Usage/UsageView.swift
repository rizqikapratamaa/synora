import AppKit
import Charts
import SwiftUI
import UniformTypeIdentifiers

public struct UsageView: View {
    @Bindable var container: AppContainer
    @State private var budgetInput: String = ""
    @State private var showClearConfirmation = false

    public init(container: AppContainer) {
        self.container = container
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.lg) {
                SectionHeader(
                    "Usage & Cost Accounting",
                    subtitle: "Local Decimal token & estimated spend tracking (ADR-0017)."
                ) {
                    HStack(spacing: SynoraTokens.Spacing.sm) {
                        Button("Export CSV…") { exportCSV() }
                            .buttonStyle(SynoraSecondaryButtonStyle())
                            .disabled(container.usageRecords.isEmpty)
                        Button("Clear Records") { showClearConfirmation = true }
                            .buttonStyle(SynoraDestructiveButtonStyle())
                            .disabled(container.usageRecords.isEmpty)
                    }
                }

                // Mandatory transparency notice
                SurfaceCard {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Estimation & Billing Disclosure", systemImage: "info.circle")
                            .font(SynoraTokens.Typography.cardTitle)
                        Text("Cloud spend totals are local estimates calculated with Decimal arithmetic from versioned reference or provider-reported pricing. Client-side budget warnings cannot enforce hard provider-side spending caps. Local inference avoids external API charges, though it still consumes local hardware, electricity, and battery.")
                            .font(SynoraTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let summary = container.usageSummary {
                    if summary.exceedsMonthlyBudget, let budget = container.monthlyBudgetWarningUSD {
                        ErrorBanner(
                            title: "Budget Warning Threshold Reached",
                            message: "Estimated cloud spend (\(SynoraFormatter.usd(summary.estimatedCloudSpendUSD))) has reached your local warning threshold (\(SynoraFormatter.usd(budget)))."
                        )
                    }

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 185))], spacing: SynoraTokens.Spacing.md) {
                        MetricCard(
                            title: "Estimated Cloud Spend",
                            value: SynoraFormatter.usd(summary.estimatedCloudSpendUSD),
                            subtitle: "Decimal reference estimate",
                            symbol: "dollarsign.circle",
                            tone: summary.exceedsMonthlyBudget ? .warning : .neutral,
                            provenance: .estimated
                        )
                        MetricCard(
                            title: "Total Requests",
                            value: "\(summary.totalRequests)",
                            symbol: "arrow.up.arrow.down.circle",
                            provenance: .measured
                        )
                        MetricCard(
                            title: "Input Tokens",
                            value: "\(summary.totalInputTokens)",
                            subtitle: summary.totalCachedTokens > 0 ? "Cached: \(summary.totalCachedTokens)" : nil,
                            symbol: "arrow.down.doc",
                            provenance: .providerReported
                        )
                        MetricCard(
                            title: "Output Tokens",
                            value: "\(summary.totalOutputTokens)",
                            subtitle: summary.totalReasoningTokens > 0 ? "Reasoning: \(summary.totalReasoningTokens)" : nil,
                            symbol: "arrow.up.doc",
                            provenance: .providerReported
                        )
                    }

                    // Budget configuration
                    SurfaceCard {
                        HStack(spacing: SynoraTokens.Spacing.sm) {
                            Text("Local Budget Warning Threshold (USD):")
                                .font(SynoraTokens.Typography.callout)
                            TextField("e.g. 20.00", text: $budgetInput)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 110)
                            Button("Save Threshold") {
                                let trimmed = budgetInput.trimmingCharacters(in: .whitespacesAndNewlines)
                                container.monthlyBudgetWarningUSD = trimmed.isEmpty ? nil : Decimal(string: trimmed)
                            }
                            .buttonStyle(SynoraSecondaryButtonStyle())
                            Spacer()
                            if let active = container.monthlyBudgetWarningUSD {
                                StatusBadge("Active: \(SynoraFormatter.usd(active))", tone: .info)
                            }
                        }
                    }

                    // Breakdown by Provider
                    let providers = Array(summary.byProvider.values).sorted { $0.estimatedCostUSD > $1.estimatedCostUSD }
                    if !providers.isEmpty {
                        SurfaceCard {
                            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                                SectionHeader("By Provider")
                                ForEach(providers) { p in
                                    HStack {
                                        Text(p.providerName).font(SynoraTokens.Typography.callout.weight(.medium))
                                        Spacer()
                                        Text("\(p.requests) req · \(p.inputTokens) in / \(p.outputTokens) out")
                                            .font(SynoraTokens.Typography.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                        Text(SynoraFormatter.usd(p.estimatedCostUSD))
                                            .font(SynoraTokens.Typography.callout.monospacedDigit().weight(.semibold))
                                            .frame(width: 90, alignment: .trailing)
                                    }
                                    Divider()
                                }
                            }
                        }
                    }

                    // Breakdown by Model
                    let models = Array(summary.byModel.values).sorted { $0.requests > $1.requests }
                    if !models.isEmpty {
                        SurfaceCard {
                            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                                SectionHeader("By Model")
                                ForEach(models) { m in
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(m.modelKey).font(SynoraTokens.Typography.callout.monospaced())
                                            Text(m.providerName).font(SynoraTokens.Typography.micro).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Text("\(m.requests) req · \(m.inputTokens + m.outputTokens) tok")
                                            .font(SynoraTokens.Typography.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                        Text(SynoraFormatter.usd(m.estimatedCostUSD))
                                            .font(SynoraTokens.Typography.callout.monospacedDigit())
                                            .frame(width: 90, alignment: .trailing)
                                    }
                                    Divider()
                                }
                            }
                        }
                    }
                } else {
                    EmptyStateView(
                        symbol: "chart.bar.doc.horizontal",
                        title: "No Usage Recorded Yet",
                        message: "Token counts and estimated cloud API costs appear here after inference requests complete."
                    )
                }
            }
            .padding(SynoraTokens.Spacing.lg)
        }
        .onAppear {
            if let budget = container.monthlyBudgetWarningUSD {
                budgetInput = "\(budget)"
            }
        }
        .confirmationDialog("Clear All Usage Records?", isPresented: $showClearConfirmation) {
            Button("Clear Usage History", role: .destructive) {
                Task {
                    try? await container.usageService.clearAllUsage()
                    await container.refreshUsage()
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func exportCSV() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "synora-usage.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        if panel.runModal() == .OK, let url = panel.url {
            let csv = container.usageService.exportCSV(records: container.usageRecords)
            try? csv.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
