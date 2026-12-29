import SwiftUI

public struct SettingsView: View {
    @Bindable var container: AppContainer
    @State private var selectedTab: SettingsTab = .privacy
    @State private var showClearAllHistoryConfirm = false

    private enum SettingsTab: String, CaseIterable, Identifiable {
        case privacy = "Privacy & Security"
        case runtime = "Runtime & Resources"
        case data = "Storage & Data"
        case designSystem = "Design System"
        var id: String { rawValue }
    }

    public init(container: AppContainer) {
        self.container = container
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                SectionHeader("Settings", subtitle: "Local-first privacy, runtime policies, storage, and UI showcase.")
                Picker("Section", selection: $selectedTab) {
                    ForEach(SettingsTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 460)
            }
            .padding(SynoraTokens.Spacing.lg)

            Divider()

            switch selectedTab {
            case .privacy:
                privacySettings
            case .runtime:
                runtimeSettings
            case .data:
                dataSettings
            case .designSystem:
                ComponentShowcaseView()
            }
        }
        .confirmationDialog("Clear All Saved Conversations?", isPresented: $showClearAllHistoryConfirm) {
            Button("Delete All Conversations", role: .destructive) {
                Task { await container.chatViewModel.clearAllHistory() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently deletes all saved local conversations and messages from SQLite. Downloaded models and Keychain API keys are not affected.")
        }
    }

    private var privacySettings: some View {
        Form {
            Section("Privacy & Network Boundaries") {
                Toggle("Strict Local-Only Mode (block all cloud inference and cloud model discovery)", isOn: $container.localOnlyMode)
                Text("When enabled, Synora will not send prompts or model-list requests to external cloud APIs.")
                    .font(SynoraTokens.Typography.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Telemetry & Accounts") {
                LabeledContent("Telemetry", value: "Disabled (No mandatory telemetry)")
                LabeledContent("Synora Account", value: "Not Required")
                LabeledContent("Credential Storage", value: "macOS Keychain (dev.synora.app.credentials)")
                LabeledContent("Default Runtime Binding", value: "Loopback only (127.0.0.1)")
            }

            Section("Model Output Safety") {
                Text("Synora treats all model outputs as untrusted text. HTML, JavaScript, and shell commands inside model responses are never executed automatically.")
                    .font(SynoraTokens.Typography.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var runtimeSettings: some View {
        Form {
            Section("Application-Owned Lifecycle & Complete Shutdown (ADR-0042)") {
                Picker("When Synora quits (⌘Q)", selection: $container.runtimeConfig.shutdownPolicy) {
                    ForEach(RuntimeShutdownPolicy.allCases) { policy in
                        Text(policy.label).tag(policy)
                    }
                }
                Text("Quitting Synora ALWAYS stops all Synora-owned runtimes, model runners, local proxies, audio capture, and background tasks. Closing a window (⌘W) keeps Synora available in the menu bar. Externally attached runtimes are never terminated.")
                    .font(SynoraTokens.Typography.caption)
                    .foregroundStyle(.secondary)
                Toggle("Automatically recover managed Ollama after unexpected exit (disabled during shutdown)", isOn: $container.runtimeConfig.autoRestartOnCrash)
                Button("Stop All Managed Resources Now") {
                    Task { _ = await container.stopAllManagedResources() }
                }
                .buttonStyle(SynoraDestructiveButtonStyle())
                .disabled(container.isStoppingManagedResources)
            }

            Section("Resource Profile") {
                Picker("Profile", selection: Binding(
                    get: { container.resourcePolicy.preset },
                    set: { container.applyResourceProfile($0) }
                )) {
                    ForEach(ResourceProfilePreset.allCases) { p in
                        Text(p.label).tag(p)
                    }
                }
                Toggle("Memory-Constrained Sequential Multimodal Mode (1 heavy model at a time)", isOn: $container.multimodalSchedulerPolicy.sequentialMultimodalMode)
                Toggle("Notify on elevated/critical memory pressure", isOn: $container.resourcePolicy.notifyOnHighMemoryPressure)
                Toggle("Opt-in automatic unloading of idle models under sustained high pressure", isOn: $container.resourcePolicy.autoUnloadIdleOnSustainedPressure)
                Stepper("Sustained pressure samples (hysteresis): \(container.resourcePolicy.sustainedPressureSampleCount)", value: $container.resourcePolicy.sustainedPressureSampleCount, in: 2...10)
            }

            Section("Voice & Vision Defaults") {
                Toggle("Auto-send voice dictation immediately (off by default so you can review/edit first)", isOn: $container.autoSendDictation)
                Toggle("Preserve original image resolution (higher memory & token usage)", isOn: $container.imageProcessingOptions.preserveOriginalResolution)
                Toggle("Strip EXIF/GPS metadata from cloud-bound images by default", isOn: $container.imageProcessingOptions.stripMetadataForCloud)
            }
        }
        .formStyle(.grouped)
    }

    private var dataSettings: some View {
        Form {
            Section("Local Persistence Locations") {
                LabeledContent("SQLite Database", value: container.database.path)
                LabeledContent("Schema Version", value: "v\(SQLiteDatabase.currentSchemaVersion)")
                LabeledContent("Saved Conversations", value: "\(container.chatViewModel.conversations.count)")
                Text("API keys and model weights are never stored in the conversation database.")
                    .font(SynoraTokens.Typography.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Hardware Discovered") {
                LabeledContent("Architecture", value: container.hardwareProfile.architecture)
                LabeledContent("Unified Memory", value: SynoraFormatter.bytes(container.hardwareProfile.totalUnifiedMemoryBytes))
                LabeledContent("OS Version", value: container.hardwareProfile.macOSVersion)
            }

            Section("Destructive Maintenance") {
                Button("Clear All Conversation History…", role: .destructive) {
                    showClearAllHistoryConfirm = true
                }
                .buttonStyle(SynoraDestructiveButtonStyle())
            }
        }
        .formStyle(.grouped)
    }
}
