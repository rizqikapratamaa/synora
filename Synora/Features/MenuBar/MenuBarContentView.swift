import AppKit
import SwiftUI

/// Native macOS `MenuBarExtra` panel (Section 29).
public struct MenuBarContentView: View {
    @Bindable var container: AppContainer
    @Environment(\.openWindow) private var openWindow

    public init(container: AppContainer) {
        self.container = container
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Synora")
                        .font(SynoraTokens.Typography.cardTitle)
                    Text("Intelligence, in sync.")
                        .font(SynoraTokens.Typography.micro)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                StatusBadge(
                    container.runtimeState.isRunning ? "Running" : "Stopped",
                    tone: container.runtimeState.isRunning ? .positive : .neutral
                )
            }

            Divider()

            // Memory Pressure & Active Requests
            if let snap = container.latestResourceSnapshot {
                HStack {
                    Label("Unified Memory", systemImage: "memorychip")
                        .font(SynoraTokens.Typography.caption)
                    Spacer()
                    Text("\(SynoraFormatter.bytes(snap.usedMemoryBytes)) / \(SynoraFormatter.bytes(snap.totalMemoryBytes))")
                        .font(SynoraTokens.Typography.caption.monospacedDigit())
                }
                HStack {
                    Text("Memory Pressure").font(SynoraTokens.Typography.caption).foregroundStyle(.secondary)
                    Spacer()
                    StatusBadge(
                        snap.memoryPressure.label,
                        tone: snap.memoryPressure == .critical ? .critical : (snap.memoryPressure == .warning ? .warning : .positive)
                    )
                }
            }

            HStack {
                Text("Active Synora Requests").font(SynoraTokens.Typography.caption).foregroundStyle(.secondary)
                Spacer()
                Text("\(container.activeSessions.count)")
                    .font(SynoraTokens.Typography.caption.monospacedDigit().weight(.medium))
            }

            Divider()

            // Loaded Models Quick Unload
            Text("Loaded Local Models")
                .font(SynoraTokens.Typography.micro.weight(.semibold))
                .foregroundStyle(.secondary)

            if container.loadedModels.isEmpty {
                Text("None loaded in memory")
                    .font(SynoraTokens.Typography.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(container.loadedModels) { model in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(model.name).font(SynoraTokens.Typography.caption.weight(.medium)).lineLimit(1)
                            Text(SynoraFormatter.bytes(model.sizeBytes))
                                .font(SynoraTokens.Typography.micro)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Unload") {
                            Task { await container.unloadLocalModel(model.name) }
                        }
                        .buttonStyle(SynoraSecondaryButtonStyle())
                    }
                }
            }

            Divider()

            // Quick Runtime Actions
            HStack(spacing: SynoraTokens.Spacing.xs) {
                if container.runtimeState.ownership == .managedBySynora {
                    Button("Stop Ollama") {
                        Task { await container.stopRuntime() }
                    }
                    .buttonStyle(SynoraDestructiveButtonStyle())
                } else if container.runtimeState.ownership == .externalAttachOnly {
                    Text("External Ollama (Attach-Only)")
                        .font(SynoraTokens.Typography.micro)
                        .foregroundStyle(.secondary)
                } else {
                    Button("Start Ollama") {
                        Task { await container.startRuntime() }
                    }
                    .buttonStyle(SynoraPrimaryButtonStyle())
                    .disabled(container.runtimeState == .notInstalled)
                }

                Button("Stop All Managed") {
                    Task { _ = await container.stopAllManagedResources() }
                }
                .buttonStyle(SynoraSecondaryButtonStyle())
                .disabled(container.isStoppingManagedResources)
                .help("Stop all Synora-managed runtimes, proxy, and audio while keeping Synora open")

                Spacer()

                Toggle("Local-Only", isOn: $container.localOnlyMode)
                    .toggleStyle(.checkbox)
                    .font(SynoraTokens.Typography.caption)
            }

            Divider()

            // Window & App Controls
            HStack {
                Button("Open Synora") {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main-workspace")
                }
                .buttonStyle(SynoraPrimaryButtonStyle())

                Button("Settings") {
                    container.selectedDestination = .settings
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main-workspace")
                }
                .buttonStyle(SynoraSecondaryButtonStyle())

                Spacer()

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }
        }
        .padding(SynoraTokens.Spacing.md)
        .frame(width: 320)
    }
}
