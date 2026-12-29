import Charts
import SwiftUI

public struct ResourcesView: View {
    @Bindable var container: AppContainer
    @State private var showStopAllConfirm = false

    public init(container: AppContainer) {
        self.container = container
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.lg) {
                SectionHeader(
                    "System Resources",
                    subtitle: "Unified Apple Silicon memory, process telemetry, and Synora resource ownership (ADR-0041–ADR-0049)."
                ) {
                    HStack(spacing: SynoraTokens.Spacing.xs) {
                        Button("Stop All Managed Resources") {
                            if container.hasActiveOperationsRequiringQuitConfirmation {
                                showStopAllConfirm = true
                            } else {
                                Task { _ = await container.stopAllManagedResources() }
                            }
                        }
                        .buttonStyle(SynoraDestructiveButtonStyle())
                        .disabled(container.isStoppingManagedResources)

                        Button("Sample Now") {
                            Task { await container.sampleResourcesNow() }
                        }
                        .buttonStyle(SynoraSecondaryButtonStyle())
                    }
                }

                if let stage = container.shutdownStageMessage {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(stage).font(SynoraTokens.Typography.callout)
                    }
                    .padding(SynoraTokens.Spacing.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: SynoraTokens.Radius.control).fill(SynoraTokens.Colors.accent.opacity(0.10)))
                }

                if let report = container.lastShutdownReport, report.mode == .manualStopAll {
                    HStack(spacing: 8) {
                        Image(systemName: report.isClean ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(report.isClean ? SynoraTokens.Colors.success : SynoraTokens.Colors.warning)
                        Text(
                            report.isClean
                                ? "Stopped all Synora-managed resources in \(String(format: "%.2fs", report.durationSeconds)). Installed models and conversation history are preserved."
                                : "Stop-All completed in \(String(format: "%.2fs", report.durationSeconds)) with \(report.errors.count) warning(s)."
                        )
                        .font(SynoraTokens.Typography.caption)
                        Spacer()
                    }
                    .padding(SynoraTokens.Spacing.sm)
                    .background(RoundedRectangle(cornerRadius: SynoraTokens.Radius.control).fill(SynoraTokens.Colors.surface))
                }

                if let recovery = container.lastOrphanRecoveryReport, !recovery.recoveredOrphans.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.triangle.2.circlepath.circle.fill").foregroundStyle(SynoraTokens.Colors.warning)
                        Text("Recovered \(recovery.recoveredOrphans.count) orphaned Synora-owned process(es) from a previous interrupted session.")
                            .font(SynoraTokens.Typography.caption)
                    }
                    .padding(SynoraTokens.Spacing.sm)
                    .background(RoundedRectangle(cornerRadius: SynoraTokens.Radius.control).fill(SynoraTokens.Colors.warning.opacity(0.10)))
                }

                if let snap = container.latestResourceSnapshot {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 195))], spacing: SynoraTokens.Spacing.md) {
                        MetricCard(
                            title: "Unified Memory Used",
                            value: "\(SynoraFormatter.bytes(snap.usedMemoryBytes)) / \(SynoraFormatter.bytes(snap.totalMemoryBytes))",
                            subtitle: "Available est.: \(SynoraFormatter.bytes(snap.availableMemoryEstimateBytes))",
                            symbol: "memorychip",
                            tone: snap.memoryPressure == .critical ? .critical : (snap.memoryPressure == .warning ? .warning : .positive),
                            provenance: .measured
                        )

                        MetricCard(
                            title: "Memory Pressure",
                            value: snap.memoryPressure.label,
                            subtitle: "Compressed: \(SynoraFormatter.bytes(snap.compressedMemoryBytes)) · Wired: \(SynoraFormatter.bytes(snap.wiredMemoryBytes))",
                            symbol: "gauge.with.dots.needle.67percent",
                            tone: snap.memoryPressure == .critical ? .critical : (snap.memoryPressure == .warning ? .warning : .positive),
                            provenance: .measured
                        )

                        MetricCard(
                            title: "Swap Usage",
                            value: SynoraFormatter.bytes(snap.swapUsedBytes),
                            subtitle: "Allocated swap: \(SynoraFormatter.bytes(snap.swapTotalBytes))",
                            symbol: "arrow.left.arrow.right.square",
                            tone: snap.swapUsedBytes > 2 * 1024 * 1024 * 1024 ? .warning : .neutral,
                            provenance: .measured
                        )

                        MetricCard(
                            title: "CPU Utilization",
                            value: snap.cpuUtilizationPercent.map(SynoraFormatter.percent) ?? "Sampling…",
                            subtitle: "\(container.hardwareProfile.logicalCPUCount) logical cores",
                            symbol: "cpu",
                            provenance: .measured
                        )

                        MetricCard(
                            title: "GPU Utilization",
                            value: "Unavailable",
                            subtitle: snap.gpuStatusNote,
                            symbol: "cube.transparent",
                            provenance: .unavailable
                        )

                        MetricCard(
                            title: "Available Disk",
                            value: snap.availableDiskBytes.map(SynoraFormatter.diskBytes) ?? "Unavailable",
                            subtitle: snap.totalDiskBytes.map { "Total: \(SynoraFormatter.diskBytes($0))" },
                            symbol: "internaldrive",
                            provenance: .measured
                        )
                    }

                    // Bounded Historical Charts
                    if container.resourceHistory.count >= 2 {
                        SurfaceCard {
                            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                                SectionHeader("Unified Memory History", subtitle: "Bounded to last \(container.resourceHistory.count) samples")
                                Chart(container.resourceHistory) { point in
                                    AreaMark(
                                        x: .value("Time", point.timestamp),
                                        y: .value("Used %", point.memoryUtilizationFraction * 100.0)
                                    )
                                    .foregroundStyle(SynoraTokens.Colors.accent.opacity(0.2))
                                    LineMark(
                                        x: .value("Time", point.timestamp),
                                        y: .value("Used %", point.memoryUtilizationFraction * 100.0)
                                    )
                                    .foregroundStyle(SynoraTokens.Colors.accent)
                                }
                                .chartYScale(domain: 0...100)
                                .frame(height: 170)
                            }
                        }
                    }

                    // Resource Ownership & Shutdown Inventory (Section 16, ADR-0044, ADR-0049)
                    SurfaceCard {
                        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                            SectionHeader(
                                "Resource Ownership & Quit Behavior",
                                subtitle: "Command + Q stops every Synora-owned runtime, runner, proxy, and audio session. External runtimes stay running unless you stop them externally."
                            )

                            if container.runtimeState.ownership == .externalAttachOnly
                                || container.llamaCppState.ownership == .externalAttachOnly
                                || container.mlxState.ownership == .externalAttachOnly {
                                HStack(spacing: 8) {
                                    Image(systemName: "info.circle.fill").foregroundStyle(SynoraTokens.Colors.info)
                                    Text("An attached external runtime is active and will continue running after Synora quits. Switch to Synora-managed mode in Runtimes to enable automatic quit-to-zero cleanup.")
                                        .font(SynoraTokens.Typography.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(8)
                                .background(RoundedRectangle(cornerRadius: SynoraTokens.Radius.control).fill(SynoraTokens.Colors.info.opacity(0.08)))
                            }

                            ForEach(container.resourceOwnershipInventory) { item in
                                HStack(alignment: .top, spacing: SynoraTokens.Spacing.sm) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(item.name).font(SynoraTokens.Typography.callout.weight(.medium))
                                            StatusBadge(
                                                item.ownership.label,
                                                tone: ownershipTone(item.ownership)
                                            )
                                            if let pid = item.pid {
                                                Text("PID \(pid)")
                                                    .font(SynoraTokens.Typography.micro.monospacedDigit())
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                        Text(item.shutdownBehavior)
                                            .font(SynoraTokens.Typography.caption)
                                            .foregroundStyle(.secondary)
                                        if let endpoint = item.endpoint {
                                            Text(endpoint)
                                                .font(SynoraTokens.Typography.micro.monospaced())
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    VStack(alignment: .trailing, spacing: 2) {
                                        Text(item.lifecycleState)
                                            .font(SynoraTokens.Typography.caption.weight(.medium))
                                        if let mem = item.estimatedMemoryBytes, mem > 0 {
                                            Text("Est. \(SynoraFormatter.bytes(mem))")
                                                .font(SynoraTokens.Typography.micro.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                Divider()
                            }

                            Text("Unified Memory Note (ADR-0048): Quitting Synora releases all Synora-owned inference allocations and processes. macOS may still retain reclaimable OS file caches in Activity Monitor until needed.")
                                .font(SynoraTokens.Typography.micro)
                                .foregroundStyle(.secondary)
                        }
                    }

                    // Observed Processes (Synora, Ollama Server, Model Runners)
                    SurfaceCard {
                        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                            SectionHeader("Observed Processes", subtitle: "Measured separately via libproc (Synora vs. runtime & model runners)")
                            if snap.processes.isEmpty {
                                Text("No matching processes observed.")
                                    .font(SynoraTokens.Typography.callout)
                                    .foregroundStyle(.secondary)
                            } else {
                                ForEach(snap.processes) { proc in
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(proc.name).font(SynoraTokens.Typography.callout.weight(.medium))
                                                CapabilityBadge(proc.role.rawValue, tint: proc.role == .synoraApp ? SynoraTokens.Colors.accent : SynoraTokens.Colors.info)
                                                Text("PID \(proc.pid)")
                                                    .font(SynoraTokens.Typography.micro.monospacedDigit())
                                                    .foregroundStyle(.secondary)
                                            }
                                            if let path = proc.executablePath {
                                                Text(path).font(SynoraTokens.Typography.micro.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                                            }
                                        }
                                        Spacer()
                                        Text(SynoraFormatter.bytes(proc.residentMemoryBytes))
                                            .font(SynoraTokens.Typography.callout.monospacedDigit())
                                    }
                                    Divider()
                                }
                            }
                        }
                    }
                } else {
                    ProgressView("Sampling macOS system telemetry…")
                }

                // Resource Policy Card
                SurfaceCard {
                    VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
                        SectionHeader("Resource Management Profile", subtitle: "Apple Silicon unified memory guardrails (ADR-0015)")
                        Picker("Profile Preset", selection: Binding(
                            get: { container.resourcePolicy.preset },
                            set: { container.applyResourceProfile($0) }
                        )) {
                            ForEach(ResourceProfilePreset.allCases) { preset in
                                Text(preset.label).tag(preset)
                            }
                        }
                        .pickerStyle(.segmented)

                        Toggle("Warn on elevated/critical memory pressure", isOn: $container.resourcePolicy.notifyOnHighMemoryPressure)
                        Toggle("Opt-in: automatically unload idle models under sustained high memory pressure (never interrupts active requests)", isOn: $container.resourcePolicy.autoUnloadIdleOnSustainedPressure)
                    }
                }
            }
            .padding(SynoraTokens.Spacing.lg)
        }
        .confirmationDialog("Stop All Managed Resources?", isPresented: $showStopAllConfirm) {
            Button("Stop All Managed Resources", role: .destructive) {
                Task { _ = await container.stopAllManagedResources() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Active inference requests, downloads, or recordings will be safely cancelled, partial responses saved as interrupted, and all Synora-managed runtimes and proxies stopped. Synora stays open, and installed models and conversation history are never deleted.")
        }
    }

    private func ownershipTone(_ ownership: ManagedResourceOwnership) -> StatusTone {
        switch ownership {
        case .synoraOwned: .positive
        case .externalRuntime: .info
        case .nativeOSService: .neutral
        case .remoteCloudService: .warning
        }
    }
}
