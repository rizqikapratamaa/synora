import SwiftUI

public struct OverviewView: View {
    @Bindable var container: AppContainer

    public init(container: AppContainer) {
        self.container = container
    }

    private var totalLocalLogicalStorage: Int64 {
        container.catalogModels
            .filter { $0.executionLocation == .local }
            .compactMap(\.logicalSizeBytes)
            .reduce(0, +)
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.xl) {
                SectionHeader(
                    "Overview",
                    subtitle: "\(container.hardwareProfile.cpuBrand) · \(SynoraFormatter.bytes(container.hardwareProfile.totalUnifiedMemoryBytes)) Unified Memory · \(container.hardwareProfile.macOSVersion)"
                ) {
                    HStack(spacing: SynoraTokens.Spacing.sm) {
                        Button("New Chat") {
                            container.chatViewModel.startNewConversation(temporary: false)
                            container.selectedDestination = .chat
                        }
                        .buttonStyle(SynoraPrimaryButtonStyle())

                        Button("Refresh") {
                            Task {
                                await container.refreshRuntimeStatus()
                                await container.refreshCatalogAndProviders()
                                await container.sampleResourcesNow()
                            }
                        }
                        .buttonStyle(SynoraSecondaryButtonStyle())
                    }
                }

                if let warn = container.resourceWarningBanner {
                    ErrorBanner(title: "Resource Policy Notice", message: warn, onDismiss: { container.resourceWarningBanner = nil })
                }

                if let err = container.lastErrorBanner {
                    ErrorBanner(title: "Runtime / Model Error", message: err, onDismiss: { container.lastErrorBanner = nil })
                }

                // Primary KPI Grid
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200))], spacing: SynoraTokens.Spacing.md) {
                    MetricCard(
                        title: "Ollama Runtime",
                        value: container.runtimeState.isRunning ? "Running" : container.runtimeState.statusText,
                        subtitle: container.runtimeState.ownership.label,
                        symbol: "desktopcomputer",
                        tone: container.runtimeState.isRunning ? .positive : .warning,
                        provenance: .measured
                    )

                    if let snap = container.latestResourceSnapshot {
                        MetricCard(
                            title: "Unified Memory",
                            value: "\(SynoraFormatter.bytes(snap.usedMemoryBytes)) / \(SynoraFormatter.bytes(snap.totalMemoryBytes))",
                            subtitle: "Pressure: \(snap.memoryPressure.label) · Swap: \(SynoraFormatter.bytes(snap.swapUsedBytes))",
                            symbol: "memorychip",
                            tone: snap.memoryPressure == .critical ? .critical : (snap.memoryPressure == .warning ? .warning : .positive),
                            provenance: .measured
                        )
                    } else {
                        MetricCard(title: "Unified Memory", value: "Sampling…", symbol: "memorychip", provenance: .measured)
                    }

                    MetricCard(
                        title: "Loaded Models",
                        value: "\(container.loadedModels.count)",
                        subtitle: container.loadedModels.first?.name ?? "None loaded in memory",
                        symbol: "cube.box.fill",
                        tone: container.loadedModels.isEmpty ? .neutral : .info,
                        provenance: .runtimeReported
                    )

                    MetricCard(
                        title: "Active Requests",
                        value: "\(container.activeSessions.count)",
                        subtitle: "Synora-originated requests",
                        symbol: "waveform.path.ecg",
                        tone: container.activeSessions.isEmpty ? .neutral : .info,
                        provenance: .measured
                    )

                    MetricCard(
                        title: "Local Model Storage",
                        value: SynoraFormatter.diskBytes(totalLocalLogicalStorage),
                        subtitle: "Logical sum (shared blobs may use less disk)",
                        symbol: "internaldrive",
                        provenance: .runtimeReported
                    )

                    MetricCard(
                        title: "Cloud Spend (Est.)",
                        value: SynoraFormatter.usd(container.usageSummary?.estimatedCloudSpendUSD ?? .zero),
                        subtitle: "\(container.usageSummary?.totalRequests ?? 0) logged requests",
                        symbol: "dollarsign.circle",
                        tone: (container.usageSummary?.exceedsMonthlyBudget == true) ? .warning : .neutral,
                        provenance: .estimated
                    )
                }

                // Loaded Models & Quick Controls
                HStack(alignment: .top, spacing: SynoraTokens.Spacing.md) {
                    SurfaceCard {
                        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                            SectionHeader("Loaded Local Models", subtitle: "Reported by Ollama /api/ps") {
                                Button("Manage Models") { container.selectedDestination = .models }
                                    .buttonStyle(.link)
                            }
                            if container.loadedModels.isEmpty {
                                Text("No local models are currently loaded in unified memory.")
                                    .font(SynoraTokens.Typography.callout)
                                    .foregroundStyle(.secondary)
                                    .padding(.vertical, 8)
                            } else {
                                ForEach(container.loadedModels) { model in
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(model.name).font(SynoraTokens.Typography.callout.weight(.medium))
                                            Text("Est. memory: \(SynoraFormatter.bytes(model.sizeBytes))")
                                                .font(SynoraTokens.Typography.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Button("Unload") {
                                            Task { await container.unloadLocalModel(model.name) }
                                        }
                                        .buttonStyle(SynoraSecondaryButtonStyle())
                                    }
                                    Divider()
                                }
                            }
                        }
                    }

                    SurfaceCard {
                        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                            SectionHeader("Provider Connectivity") {
                                Button("Providers") { container.selectedDestination = .providers }
                                    .buttonStyle(.link)
                            }
                            ForEach(container.providerConfigs) { cfg in
                                let status = container.providerStatuses[cfg.id] ?? .unconfigured
                                HStack {
                                    Label(cfg.displayName, systemImage: cfg.kind.symbolName)
                                        .font(SynoraTokens.Typography.callout)
                                    Spacer()
                                    StatusBadge(
                                        status.label,
                                        tone: status.isAvailable ? .positive : (cfg.isEnabled ? .warning : .neutral)
                                    )
                                }
                            }
                        }
                    }
                }

                // Recent Events
                SurfaceCard {
                    VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                        SectionHeader("Recent Events", subtitle: "Redacted operational log") {
                            Button("View All Logs") { container.selectedDestination = .logs }
                                .buttonStyle(.link)
                        }
                        let recent = Array(container.logs.suffix(6).reversed())
                        if recent.isEmpty {
                            Text("No operational events recorded yet.")
                                .font(SynoraTokens.Typography.callout)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(recent) { entry in
                                HStack(alignment: .top, spacing: SynoraTokens.Spacing.sm) {
                                    Text(entry.timestamp, style: .time)
                                        .font(SynoraTokens.Typography.micro.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    CapabilityBadge(entry.category.rawValue)
                                    Text(entry.message)
                                        .font(SynoraTokens.Typography.caption)
                                        .lineLimit(2)
                                    Spacer()
                                }
                            }
                        }
                    }
                }
            }
            .padding(SynoraTokens.Spacing.lg)
        }
    }
}
