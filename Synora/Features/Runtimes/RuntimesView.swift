import SwiftUI

public struct RuntimesView: View {
    @Bindable var container: AppContainer
    @State private var showStopAllConfirm = false

    public init(container: AppContainer) {
        self.container = container
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.lg) {
                SectionHeader(
                    "Runtimes",
                    subtitle: "Native Apple Silicon local inference runtime discovery, ownership, and lifecycle."
                ) {
                    HStack(spacing: SynoraTokens.Spacing.xs) {
                        Button("Stop All Managed") {
                            if container.hasActiveOperationsRequiringQuitConfirmation {
                                showStopAllConfirm = true
                            } else {
                                Task { _ = await container.stopAllManagedResources() }
                            }
                        }
                        .buttonStyle(SynoraDestructiveButtonStyle())
                        .disabled(container.isStoppingManagedResources)

                        Button("Re-Scan Runtime") {
                            Task { await container.refreshRuntimeStatus() }
                        }
                        .buttonStyle(SynoraSecondaryButtonStyle())
                    }
                }

                if let err = container.lastErrorBanner {
                    ErrorBanner(title: "Runtime Lifecycle Error", message: err, onDismiss: { container.lastErrorBanner = nil })
                }

                // Ollama Status Card
                SurfaceCard {
                    VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: SynoraTokens.Spacing.xs) {
                                    Text("Ollama (Native macOS)").font(SynoraTokens.Typography.sectionTitle)
                                    StatusBadge(
                                        container.runtimeState.statusText,
                                        tone: container.runtimeState.isRunning ? .positive : (container.runtimeState == .notInstalled ? .warning : .neutral)
                                    )
                                }
                                Text("Endpoint: \(container.runtimeConfig.endpointURLString) · Loopback-only default")
                                    .font(SynoraTokens.Typography.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            lifecycleButtons
                        }

                        if container.runtimeState.ownership == .externalAttachOnly {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    Image(systemName: "link.circle.fill").foregroundStyle(SynoraTokens.Colors.info)
                                    Text("Attached to External Ollama Server (Will Remain Running After Synora Quits)")
                                        .font(SynoraTokens.Typography.callout.weight(.medium))
                                }
                                Text("Synora will never silently stop, adopt, or modify an externally managed runtime. To switch to Synora-managed mode so Command + Q stops Ollama automatically:")
                                    .font(SynoraTokens.Typography.caption)
                                    .foregroundStyle(.secondary)
                                Text("1. Stop the external server using its supported mechanism: quit Ollama.app, run `brew services stop ollama`, or press Ctrl+C in its terminal.\n2. Click \"Re-Scan & Start Managed\" below once port \(container.runtimeConfig.port) is free.")
                                    .font(SynoraTokens.Typography.micro.monospaced())
                                    .foregroundStyle(.secondary)
                                HStack {
                                    Button("Re-Scan & Start Synora-Managed") {
                                        Task {
                                            await container.refreshRuntimeStatus()
                                            if container.runtimeState == .stopped {
                                                await container.startRuntime()
                                            }
                                        }
                                    }
                                    .buttonStyle(SynoraSecondaryButtonStyle())
                                }
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: SynoraTokens.Radius.control).fill(SynoraTokens.Colors.info.opacity(0.08)))
                        }

                        if container.runtimeRequiresRestart {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.triangle.2.circlepath.circle.fill").foregroundStyle(SynoraTokens.Colors.warning)
                                Text("Environment configuration changed. Restart the Synora-managed runtime to apply new server environment variables.")
                                    .font(SynoraTokens.Typography.caption)
                                Spacer()
                                Button("Restart Now") {
                                    Task { await container.restartRuntime() }
                                }
                                .buttonStyle(SynoraSecondaryButtonStyle())
                            }
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: SynoraTokens.Radius.control).fill(SynoraTokens.Colors.warning.opacity(0.10)))
                        }

                        Divider()

                        Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 6) {
                            GridRow {
                                Text("Discovery Source").font(SynoraTokens.Typography.caption).foregroundStyle(.secondary)
                                Text(container.runtimeInstallation?.source.label ?? "Not Detected").font(SynoraTokens.Typography.callout)
                            }
                            GridRow {
                                Text("Executable Path").font(SynoraTokens.Typography.caption).foregroundStyle(.secondary)
                                Text(container.runtimeInstallation?.executablePath ?? "None").font(SynoraTokens.Typography.caption.monospaced())
                            }
                            GridRow {
                                Text("Ownership").font(SynoraTokens.Typography.caption).foregroundStyle(.secondary)
                                Text(container.runtimeState.ownership.label).font(SynoraTokens.Typography.callout)
                            }
                            GridRow {
                                Text("Health Check").font(SynoraTokens.Typography.caption).foregroundStyle(.secondary)
                                if let health = container.runtimeHealth {
                                    let latency = health.latencyMilliseconds.map { String(format: " (%.1f ms)", $0) } ?? ""
                                    Text("\(health.detail)\(latency)").font(SynoraTokens.Typography.callout)
                                } else {
                                    Text("Not checked yet").font(SynoraTokens.Typography.callout).foregroundStyle(.secondary)
                                }
                            }
                        }

                        if container.runtimeState == .notInstalled {
                            Divider()
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Install Ollama Natively (No Docker Required)").font(SynoraTokens.Typography.cardTitle)
                                Text("Synora does not automatically download inference engines. Install Ollama natively via Homebrew (`brew install ollama`) or from https://ollama.com, then click Re-Scan Runtime.")
                                    .font(SynoraTokens.Typography.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                // Managed Configuration Card
                SurfaceCard {
                    VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
                        SectionHeader(
                            "Managed Runtime Configuration",
                            subtitle: "Applied only when Synora starts a managed server (requires restart when changed)."
                        )

                        Form {
                            TextField("Custom Executable Path (optional)", text: Binding(
                                get: { container.runtimeConfig.customExecutablePath ?? "" },
                                set: { container.runtimeConfig.customExecutablePath = $0.isEmpty ? nil : $0 }
                            ))
                            TextField("Bind Host (loopback required)", text: $container.runtimeConfig.host)
                            TextField("Port", value: $container.runtimeConfig.port, format: .number)
                            Stepper("Max Loaded Models (`OLLAMA_MAX_LOADED_MODELS`): \(container.runtimeConfig.maxLoadedModels)", value: $container.runtimeConfig.maxLoadedModels, in: 1...8)
                            Stepper("Parallel Requests (`OLLAMA_NUM_PARALLEL`): \(container.runtimeConfig.numParallel)", value: $container.runtimeConfig.numParallel, in: 1...8)
                            Picker("Default Context (`OLLAMA_CONTEXT_LENGTH`)", selection: $container.runtimeConfig.defaultContextLength) {
                                Text("2,048").tag(2048)
                                Text("4,096 (Recommended 16 GB)").tag(4096)
                                Text("8,192").tag(8192)
                                Text("16,384").tag(16384)
                            }
                            TextField("Default Keep-Alive (`OLLAMA_KEEP_ALIVE`)", text: $container.runtimeConfig.defaultKeepAlive)
                            Toggle("Auto-recover managed server on unexpected exit", isOn: $container.runtimeConfig.autoRestartOnCrash)
                            Picker("Quit Shutdown Policy", selection: $container.runtimeConfig.shutdownPolicy) {
                                ForEach(RuntimeShutdownPolicy.allCases) { policy in
                                    Text(policy.label).tag(policy)
                                }
                            }
                        }
                        .formStyle(.grouped)
                    }
                }

                // Additional Native Local Runtimes: llama.cpp & MLX (Phase 5)
                SectionHeader(
                    "Additional Native Local Runtimes",
                    subtitle: "Connect or launch native llama.cpp (`llama-server`) and Apple Silicon MLX (`mlx_lm.server`) over loopback HTTP."
                )

                localOpenAIRuntimeCard(
                    title: "llama.cpp (llama-server)",
                    subtitle: "Native Metal GGUF inference server (`brew install llama.cpp`).",
                    state: container.llamaCppState,
                    installation: container.llamaCppInstallation,
                    config: $container.llamaCppConfig,
                    modelFieldLabel: "Local .gguf Model Path",
                    modelPlaceholder: "/path/to/model.Q4_K_M.gguf",
                    onStart: { Task { await container.startLlamaCpp() } },
                    onStop: { Task { await container.stopLlamaCpp() } }
                )

                localOpenAIRuntimeCard(
                    title: "MLX (mlx_lm.server)",
                    subtitle: "Apple Silicon native unified-memory MLX server (`pip install mlx-lm`).",
                    state: container.mlxState,
                    installation: container.mlxInstallation,
                    config: $container.mlxConfig,
                    modelFieldLabel: "MLX Model ID or Local Directory",
                    modelPlaceholder: "mlx-community/Qwen2.5-7B-Instruct-4bit",
                    onStart: { Task { await container.startMLX() } },
                    onStop: { Task { await container.stopMLX() } }
                )
            }
            .padding(SynoraTokens.Spacing.lg)
        }
        .confirmationDialog("Stop All Managed Resources?", isPresented: $showStopAllConfirm) {
            Button("Stop All Managed Resources", role: .destructive) {
                Task { _ = await container.stopAllManagedResources() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Stops all Synora-managed runtimes, proxies, active downloads, and audio sessions while keeping Synora open. External runtimes, installed models, and saved conversations are untouched.")
        }
    }

    private func localOpenAIRuntimeCard(
        title: String,
        subtitle: String,
        state: RuntimeLifecycleState,
        installation: RuntimeInstallation?,
        config: Binding<LocalOpenAIRuntimeConfig>,
        modelFieldLabel: String,
        modelPlaceholder: String,
        onStart: @escaping () -> Void,
        onStop: @escaping () -> Void
    ) -> some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: SynoraTokens.Spacing.xs) {
                            Text(title).font(SynoraTokens.Typography.cardTitle)
                            StatusBadge(
                                state.statusText,
                                tone: state.isRunning ? .positive : (state == .notInstalled ? .warning : .neutral)
                            )
                        }
                        Text(subtitle).font(SynoraTokens.Typography.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if state.ownership == .managedBySynora {
                        Button("Stop Managed", action: onStop)
                            .buttonStyle(SynoraDestructiveButtonStyle())
                    } else if state.ownership == .externalAttachOnly {
                        StatusBadge("Attach-Only", tone: .info)
                    } else {
                        Button("Start Managed", action: onStart)
                            .buttonStyle(SynoraPrimaryButtonStyle())
                            .disabled(state == .notInstalled)
                    }
                }

                Text("Endpoint: \(config.wrappedValue.baseURLString) · Binary: \(installation?.executablePath ?? "Not Detected")")
                    .font(SynoraTokens.Typography.micro.monospaced())
                    .foregroundStyle(.secondary)

                HStack(spacing: SynoraTokens.Spacing.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(modelFieldLabel).font(SynoraTokens.Typography.micro).foregroundStyle(.secondary)
                        TextField(modelPlaceholder, text: config.modelPathOrID)
                            .textFieldStyle(.roundedBorder)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Port").font(SynoraTokens.Typography.micro).foregroundStyle(.secondary)
                        TextField("Port", value: config.port, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 80)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var lifecycleButtons: some View {
        HStack(spacing: SynoraTokens.Spacing.xs) {
            if container.runtimeState.ownership == .managedBySynora {
                Button("Restart") {
                    Task { await container.restartRuntime() }
                }
                .buttonStyle(SynoraSecondaryButtonStyle())

                Button("Stop Managed") {
                    Task { await container.stopRuntime() }
                }
                .buttonStyle(SynoraDestructiveButtonStyle())
            } else if container.runtimeState.ownership == .externalAttachOnly {
                StatusBadge("Attach-Only", tone: .info)
            } else {
                Button("Start Managed Server") {
                    Task { await container.startRuntime() }
                }
                .buttonStyle(SynoraPrimaryButtonStyle())
                .disabled(container.runtimeState == .notInstalled)
            }
        }
    }
}
