import SwiftUI

public struct SessionsView: View {
    @Bindable var container: AppContainer

    public init(container: AppContainer) {
        self.container = container
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.lg) {
                SectionHeader(
                    "Inference Sessions",
                    subtitle: "Tracks Synora-originated requests and—when enabled—external clients routed through Synora's loopback proxy."
                ) {
                    Button("Clear History") {
                        Task {
                            await container.sessionTracker.clearHistory()
                            await container.refreshSessionsAndUsage()
                        }
                    }
                    .buttonStyle(SynoraSecondaryButtonStyle())
                }

                // Opt-in Local Inference Proxy Card (ADR-0024)
                SurfaceCard {
                    VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: SynoraTokens.Spacing.xs) {
                                    Text("Opt-In Local Inference Proxy").font(SynoraTokens.Typography.cardTitle)
                                    StatusBadge(
                                        container.proxyState.label,
                                        tone: container.proxyState.isListening ? .positive : .neutral
                                    )
                                }
                                Text("Disabled by default · Loopback only (127.0.0.1) · Prompts and responses are never logged.")
                                    .font(SynoraTokens.Typography.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if container.proxyState.isListening {
                                Button("Stop Proxy") {
                                    Task { await container.stopLocalProxy() }
                                }
                                .buttonStyle(SynoraDestructiveButtonStyle())
                            } else {
                                Button("Enable Proxy") {
                                    Task { await container.startLocalProxy() }
                                }
                                .buttonStyle(SynoraPrimaryButtonStyle())
                            }
                        }

                        HStack(spacing: SynoraTokens.Spacing.md) {
                            HStack(spacing: 6) {
                                Text("Proxy Port:").font(SynoraTokens.Typography.caption).foregroundStyle(.secondary)
                                TextField("11435", value: $container.proxyConfig.port, format: .number)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 80)
                                    .disabled(container.proxyState.isListening)
                            }
                            Stepper("Max Concurrent: \(container.proxyConfig.maxConcurrentRequests)", value: $container.proxyConfig.maxConcurrentRequests, in: 1...16)
                                .font(SynoraTokens.Typography.caption)
                                .frame(width: 195)
                            Spacer()
                        }

                        if container.proxyState.isListening {
                            CodeBlockView(
                                language: "bash",
                                code: "OLLAMA_HOST=\(container.proxyConfig.listenAddress) ollama run llama3.2:3b\n# Optional client tag header: -H \"X-Synora-Client: MyCLI\""
                            )
                        }

                        Text("Scope disclosure: Synora can only observe external clients explicitly routed to \(container.proxyConfig.listenAddress). Clients communicating directly with Ollama on port \(container.runtimeConfig.port) remain private and invisible.")
                            .font(SynoraTokens.Typography.micro)
                            .foregroundStyle(.secondary)
                    }
                }

                // Active requests
                SurfaceCard {
                    VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                        SectionHeader("Active Requests (\(container.activeSessions.count))")
                        if container.activeSessions.isEmpty {
                            Text("No active inference requests.")
                                .font(SynoraTokens.Typography.callout)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(container.activeSessions) { session in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text("\(session.modelID.modelName) · \(session.providerName)")
                                                .font(SynoraTokens.Typography.callout.weight(.medium))
                                            CapabilityBadge(
                                                session.clientLabel,
                                                symbol: session.isExternalProxy ? "network" : "app",
                                                tint: session.isExternalProxy ? .purple : SynoraTokens.Colors.accent
                                            )
                                        }
                                        Text("Request \(session.id.uuidString.prefix(8)) · Started \(session.startedAt, style: .relative) ago")
                                            .font(SynoraTokens.Typography.micro.monospaced())
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    StatusBadge("Running", tone: .info)
                                    Button("Cancel") {
                                        Task {
                                            await container.sessionTracker.cancelSession(requestID: session.id)
                                            await container.refreshSessionsAndUsage()
                                        }
                                    }
                                    .buttonStyle(SynoraDestructiveButtonStyle())
                                }
                                Divider()
                            }
                        }
                    }
                }

                // Historical requests
                SurfaceCard {
                    VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                        SectionHeader("Recent Requests (\(container.historicalSessions.count))")
                        if container.historicalSessions.isEmpty {
                            Text("Completed, cancelled, and failed requests will appear here.")
                                .font(SynoraTokens.Typography.callout)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(container.historicalSessions) { session in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(session.modelID.modelName)
                                                .font(SynoraTokens.Typography.callout.weight(.medium))
                                            CapabilityBadge(session.providerName)
                                            CapabilityBadge(
                                                session.clientLabel,
                                                tint: session.isExternalProxy ? .purple : .secondary
                                            )
                                            StatusBadge(
                                                session.status.label,
                                                tone: session.status == .completed ? .positive : (session.status == .cancelled ? .warning : .critical)
                                            )
                                        }
                                        HStack(spacing: 10) {
                                            Text(session.startedAt, style: .time)
                                            Text("Duration: \(SynoraFormatter.duration(session.durationSeconds))")
                                            if let ttft = session.timeToFirstTokenSeconds {
                                                Text("TTFT: \(SynoraFormatter.duration(ttft))")
                                            }
                                            if let tps = session.tokensPerSecond {
                                                Text(SynoraFormatter.tokensPerSecond(tps))
                                            }
                                            if let out = session.outputTokens {
                                                Text("\(out) out tok")
                                            }
                                        }
                                        .font(SynoraTokens.Typography.micro.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                                Divider()
                            }
                        }
                    }
                }
            }
            .padding(SynoraTokens.Spacing.lg)
        }
    }
}
