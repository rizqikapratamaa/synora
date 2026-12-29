import AppKit
import SwiftUI

public struct ProvidersView: View {
    @Bindable var container: AppContainer

    @State private var configuringProvider: ProviderConfiguration?
    @State private var isInstallingProviderMode = false
    @State private var apiKeyDraft = ""
    @State private var customModelsDraft = ""
    @State private var customEndpointDraft = ""

    @State private var providerPendingUninstall: ProviderConfiguration?
    @State private var removeKeychainOnUninstall = true

    @State private var showInstallOllamaSheet = false
    @State private var showUninstallOllamaDialog = false

    @State private var showAddCustomProvider = false
    @State private var newProviderName = ""
    @State private var newProviderBaseURL = "https://"
    @State private var newProviderModels = ""
    @State private var validationError: String?

    public init(container: AppContainer) {
        self.container = container
    }

    private var isOllamaInstalled: Bool {
        container.runtimeState != .notInstalled
    }

    private var installedProviders: [ProviderConfiguration] {
        container.providerConfigs.filter { cfg in
            if cfg.kind == .ollama {
                return isOllamaInstalled
            }
            return cfg.isEnabled
        }
    }

    private var availableProviders: [ProviderConfiguration] {
        container.providerConfigs.filter { cfg in
            if cfg.kind == .ollama {
                return !isOllamaInstalled
            }
            return !cfg.isEnabled
        }
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.lg) {
                SectionHeader(
                    "Providers",
                    subtitle: "Install or uninstall local runtimes and BYOK cloud providers. API keys live exclusively in macOS Keychain."
                ) {
                    HStack(spacing: SynoraTokens.Spacing.sm) {
                        Button("Add OpenAI-Compatible Endpoint") {
                            showAddCustomProvider = true
                        }
                        .buttonStyle(SynoraPrimaryButtonStyle())

                        Button("Refresh") {
                            Task {
                                await container.refreshRuntimeStatus()
                                await container.refreshCatalogAndProviders()
                            }
                        }
                        .buttonStyle(SynoraSecondaryButtonStyle())
                    }
                }

                if container.localOnlyMode {
                    SurfaceCard {
                        HStack(spacing: SynoraTokens.Spacing.sm) {
                            Image(systemName: "lock.shield.fill")
                                .foregroundStyle(SynoraTokens.Colors.localBadge)
                            Text("Strict Local-Only Mode is enabled. Cloud providers are blocked from making network requests until Local-Only Mode is turned off in Settings.")
                                .font(SynoraTokens.Typography.callout)
                            Spacer()
                        }
                    }
                }

                if container.isOllamaInstallerBusy || container.ollamaInstallerStatus != nil {
                    installerStatusCard
                }

                if let err = validationError ?? container.lastErrorBanner {
                    ErrorBanner(title: "Provider Notice", message: err, onDismiss: {
                        validationError = nil
                        container.lastErrorBanner = nil
                    })
                }

                // Installed Providers Section
                VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                    SectionHeader(
                        "Installed Providers (\(installedProviders.count))",
                        subtitle: "Active providers available to your workspace."
                    )

                    if installedProviders.isEmpty {
                        SurfaceCard {
                            Text("No providers are currently installed. Install Ollama for private offline inference or install a cloud provider below.")
                                .font(SynoraTokens.Typography.callout)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        ForEach(installedProviders) { cfg in
                            providerCard(cfg, installed: true)
                        }
                    }
                }

                // Available Providers Catalog Section
                if !availableProviders.isEmpty {
                    VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                        SectionHeader(
                            "Available Providers (\(availableProviders.count))",
                            subtitle: "Install a local runtime or cloud API provider to start using its models."
                        )

                        ForEach(availableProviders) { cfg in
                            providerCard(cfg, installed: false)
                        }
                    }
                }
            }
            .padding(SynoraTokens.Spacing.lg)
        }
        .sheet(item: $configuringProvider) { cfg in
            configureProviderSheet(cfg, isInstallFlow: isInstallingProviderMode)
        }
        .sheet(isPresented: $showInstallOllamaSheet) {
            installOllamaSheet
        }
        .sheet(isPresented: $showAddCustomProvider) {
            addCustomProviderSheet
        }
        .sheet(item: $providerPendingUninstall) { cfg in
            uninstallCloudProviderSheet(cfg)
        }
        .confirmationDialog(
            "Uninstall Ollama?",
            isPresented: $showUninstallOllamaDialog
        ) {
            if let source = container.runtimeInstallation?.source,
               source == .homebrewAppleSilicon || source == .homebrewIntelOrUnix {
                Button("Uninstall via Homebrew", role: .destructive) {
                    Task { await container.uninstallOllamaViaHomebrew() }
                }
            } else if let path = container.runtimeInstallation?.executablePath {
                Button("Reveal in Finder") {
                    let targetURL: URL
                    if path.contains("/Applications/Ollama.app") {
                        targetURL = URL(fileURLWithPath: "/Applications/Ollama.app")
                    } else {
                        targetURL = URL(fileURLWithPath: path)
                    }
                    NSWorkspace.shared.activateFileViewerSelecting([targetURL])
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(ollamaUninstallMessage)
        }
    }

    private var ollamaUninstallMessage: String {
        if container.runtimeState.ownership == .externalAttachOnly {
            return "An externally managed Ollama server is currently running. Stop it first before uninstalling so Synora never interrupts external workloads."
        }
        if let source = container.runtimeInstallation?.source,
           source == .homebrewAppleSilicon || source == .homebrewIntelOrUnix {
            return "Runs `brew uninstall ollama` cleanly (stopping any Synora-managed server first). Downloaded model files in ~/.ollama and your Synora conversation history are preserved."
        }
        let sourceLabel = container.runtimeInstallation?.source.label ?? "External Installer"
        return "Ollama was installed via \(sourceLabel), not Homebrew. Reveal it in Finder to move Ollama.app to Trash or remove it using its original installer."
    }

    private var installerStatusCard: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.xs) {
                HStack {
                    if container.isOllamaInstallerBusy {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(SynoraTokens.Colors.success)
                    }
                    Text(container.ollamaInstallerStatus ?? "Processing…")
                        .font(SynoraTokens.Typography.callout.weight(.medium))
                    Spacer()
                    if container.isOllamaInstallerBusy {
                        Button("Cancel") { container.cancelOllamaInstaller() }
                            .buttonStyle(SynoraSecondaryButtonStyle())
                    } else {
                        SynoraIconButton(systemImage: "xmark", label: "Dismiss") {
                            container.ollamaInstallerStatus = nil
                            container.ollamaInstallerLogs = []
                        }
                    }
                }
                if !container.ollamaInstallerLogs.isEmpty {
                    ScrollView {
                        Text(container.ollamaInstallerLogs.suffix(8).joined(separator: "\n"))
                            .font(SynoraTokens.Typography.micro.monospaced())
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 90)
                }
            }
        }
    }

    private func providerCard(_ cfg: ProviderConfiguration, installed: Bool) -> some View {
        let status = container.providerStatuses[cfg.id] ?? .unconfigured
        let hasKey = container.providerKeyPresence[cfg.id] ?? false

        return SurfaceCard {
            HStack(alignment: .top, spacing: SynoraTokens.Spacing.md) {
                Image(systemName: cfg.kind.symbolName)
                    .font(.system(size: 20))
                    .foregroundStyle(cfg.executionLocation == .local ? SynoraTokens.Colors.localBadge : SynoraTokens.Colors.cloudBadge)
                    .frame(width: 32)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: SynoraTokens.Spacing.xs) {
                        Text(cfg.displayName).font(SynoraTokens.Typography.cardTitle)
                        CapabilityBadge(cfg.executionLocation.displayName, symbol: cfg.executionLocation.symbolName)
                        if cfg.kind == .ollama {
                            StatusBadge(
                                installed ? container.runtimeState.statusText : "Not Installed",
                                tone: container.runtimeState.isRunning ? .positive : (installed ? .warning : .neutral)
                            )
                        } else if installed {
                            StatusBadge(
                                status.label,
                                tone: status.isAvailable ? .positive : .warning
                            )
                        } else {
                            StatusBadge("Not Installed", tone: .neutral)
                        }
                    }

                    Text(cfg.baseURL)
                        .font(SynoraTokens.Typography.micro.monospaced())
                        .foregroundStyle(.secondary)

                    if cfg.kind == .ollama {
                        if let path = container.runtimeInstallation?.executablePath {
                            Text("Native runtime (\(container.runtimeInstallation?.source.label ?? "Detected")): \(path)")
                                .font(SynoraTokens.Typography.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Native Apple Silicon local inference — no Docker, no cloud account, works offline.")
                                .font(SynoraTokens.Typography.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text(hasKey ? "API key stored in macOS Keychain" : "BYOK cloud API — requires your own API key")
                            .font(SynoraTokens.Typography.caption)
                            .foregroundStyle(hasKey ? SynoraTokens.Colors.success : .secondary)
                    }
                }

                Spacer()

                if cfg.kind == .ollama {
                    HStack(spacing: SynoraTokens.Spacing.xs) {
                        if installed {
                            Button("Runtime Settings") {
                                container.selectedDestination = .runtimes
                            }
                            .buttonStyle(SynoraSecondaryButtonStyle())

                            Button("Uninstall") {
                                showUninstallOllamaDialog = true
                            }
                            .buttonStyle(SynoraDestructiveButtonStyle())
                            .disabled(container.isOllamaInstallerBusy)
                        } else {
                            Button("Install") {
                                showInstallOllamaSheet = true
                            }
                            .buttonStyle(SynoraPrimaryButtonStyle())
                            .disabled(container.isOllamaInstallerBusy)
                        }
                    }
                } else {
                    HStack(spacing: SynoraTokens.Spacing.xs) {
                        if installed {
                            Button("Configure") {
                                isInstallingProviderMode = false
                                apiKeyDraft = ""
                                customEndpointDraft = cfg.baseURL
                                customModelsDraft = cfg.customModelIDs.joined(separator: ", ")
                                configuringProvider = cfg
                            }
                            .buttonStyle(SynoraSecondaryButtonStyle())

                            Button("Uninstall") {
                                removeKeychainOnUninstall = true
                                providerPendingUninstall = cfg
                            }
                            .buttonStyle(SynoraDestructiveButtonStyle())
                        } else {
                            Button("Install") {
                                isInstallingProviderMode = true
                                apiKeyDraft = ""
                                customEndpointDraft = cfg.baseURL
                                customModelsDraft = cfg.customModelIDs.joined(separator: ", ")
                                configuringProvider = cfg
                            }
                            .buttonStyle(SynoraPrimaryButtonStyle())
                        }
                    }
                }
            }
        }
    }

    // MARK: - Ollama Installer Sheet

    private var installOllamaSheet: some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
            Text("Install Ollama (Native macOS)").font(SynoraTokens.Typography.sectionTitle)
            Text("Ollama runs natively on Apple Silicon with Metal acceleration and requires no Docker or account. Choose how to install:")
                .font(SynoraTokens.Typography.callout)
                .foregroundStyle(.secondary)

            SurfaceCard {
                VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                    HStack {
                        Label("Install via Homebrew", systemImage: "terminal")
                            .font(SynoraTokens.Typography.cardTitle)
                        Spacer()
                        if container.homebrewPath != nil {
                            StatusBadge("Homebrew Ready", tone: .positive)
                        } else {
                            StatusBadge("Homebrew Not Found", tone: .warning)
                        }
                    }
                    if let brew = container.homebrewPath {
                        Text("Runs `\(brew) install ollama` directly without shell interpolation. Synora can manage its lifecycle and logs cleanly.")
                            .font(SynoraTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Homebrew was not detected in `/opt/homebrew/bin/brew`, `/usr/local/bin/brew`, or `PATH`.")
                            .font(SynoraTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Spacer()
                        Button("Install with Homebrew") {
                            showInstallOllamaSheet = false
                            Task { await container.installOllamaViaHomebrew() }
                        }
                        .buttonStyle(SynoraPrimaryButtonStyle())
                        .disabled(container.homebrewPath == nil || container.isOllamaInstallerBusy)
                    }
                }
            }

            SurfaceCard {
                VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                    Label("Download Official Ollama.app", systemImage: "arrow.down.app")
                        .font(SynoraTokens.Typography.cardTitle)
                    Text("Opens https://ollama.com/download in your browser. Once installed in /Applications, click Refresh in Synora to detect or attach automatically.")
                        .font(SynoraTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Spacer()
                        Button("Open Download Page") {
                            NSWorkspace.shared.open(OllamaInstaller.officialDownloadURL)
                            showInstallOllamaSheet = false
                        }
                        .buttonStyle(SynoraSecondaryButtonStyle())
                    }
                }
            }

            HStack {
                Spacer()
                Button("Cancel") { showInstallOllamaSheet = false }
                    .buttonStyle(SynoraSecondaryButtonStyle())
            }
        }
        .padding(SynoraTokens.Spacing.lg)
        .frame(width: 500)
    }

    // MARK: - Cloud Provider Install / Configure / Uninstall Sheets

    private func configureProviderSheet(_ cfg: ProviderConfiguration, isInstallFlow: Bool) -> some View {
        let hasKey = container.providerKeyPresence[cfg.id] ?? false
        return VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
            Text(isInstallFlow ? "Install \(cfg.displayName)" : "Configure \(cfg.displayName)")
                .font(SynoraTokens.Typography.sectionTitle)
            Text("Consumer AI subscriptions (such as ChatGPT Plus or Claude Pro) do not include API billing credits. Use an official API key.")
                .font(SynoraTokens.Typography.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 4) {
                Text("Base Endpoint URL (HTTPS required for remote hosts)").font(SynoraTokens.Typography.caption)
                TextField("https://…", text: $customEndpointDraft)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(hasKey ? "Replace API Key (stored securely in macOS Keychain)" : "API Key (stored securely in macOS Keychain)")
                    .font(SynoraTokens.Typography.caption)
                SecureField("Paste API key…", text: $apiKeyDraft)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Manual Model IDs (comma-separated, optional fallback)").font(SynoraTokens.Typography.caption)
                TextField("e.g. gpt-4o-mini, custom-model", text: $customModelsDraft)
                    .textFieldStyle(.roundedBorder)
            }

            HStack {
                if hasKey && !isInstallFlow {
                    Button("Delete Key") {
                        Task {
                            try? await container.deleteAPIKey(for: cfg.id)
                            configuringProvider = nil
                        }
                    }
                    .buttonStyle(SynoraDestructiveButtonStyle())
                }
                Spacer()
                Button("Cancel") { configuringProvider = nil }
                    .buttonStyle(SynoraSecondaryButtonStyle())
                Button(isInstallFlow ? "Install Provider" : "Save") {
                    Task {
                        do {
                            _ = try InputValidator.validateEndpointURL(
                                customEndpointDraft,
                                allowLoopbackHTTP: cfg.kind == .openAICompatible
                            )
                            var updated = cfg
                            updated.baseURL = customEndpointDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            updated.customModelIDs = customModelsDraft
                                .split(separator: ",")
                                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                                .filter { !$0.isEmpty }
                            try await container.installCloudProvider(updated, apiKey: apiKeyDraft)
                            validationError = nil
                            configuringProvider = nil
                        } catch {
                            validationError = error.localizedDescription
                        }
                    }
                }
                .buttonStyle(SynoraPrimaryButtonStyle())
            }
        }
        .padding(SynoraTokens.Spacing.lg)
        .frame(width: 500)
    }

    private func uninstallCloudProviderSheet(_ cfg: ProviderConfiguration) -> some View {
        let hasKey = container.providerKeyPresence[cfg.id] ?? false
        return VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
            Text("Uninstall \(cfg.displayName)?").font(SynoraTokens.Typography.sectionTitle)
            Text(cfg.kind == .openAICompatible
                 ? "This removes the custom endpoint from your workspace. Existing conversation history is preserved locally."
                 : "This deactivates \(cfg.displayName) and hides its models from the model selector. You can reinstall it anytime. Existing conversation history is preserved.")
                .font(SynoraTokens.Typography.callout)
                .foregroundStyle(.secondary)

            if hasKey {
                Toggle("Also delete stored API key from macOS Keychain", isOn: $removeKeychainOnUninstall)
                    .toggleStyle(.checkbox)
            }

            HStack {
                Spacer()
                Button("Cancel") { providerPendingUninstall = nil }
                    .buttonStyle(SynoraSecondaryButtonStyle())
                Button("Uninstall Provider") {
                    let id = cfg.id
                    let removeKey = removeKeychainOnUninstall
                    providerPendingUninstall = nil
                    Task { await container.uninstallCloudProvider(id, removeKeychainCredential: removeKey) }
                }
                .buttonStyle(SynoraDestructiveButtonStyle())
            }
        }
        .padding(SynoraTokens.Spacing.lg)
        .frame(width: 440)
    }

    private var addCustomProviderSheet: some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
            Text("Install OpenAI-Compatible Endpoint").font(SynoraTokens.Typography.sectionTitle)
            TextField("Display Name (e.g. Local vLLM / Mistral)", text: $newProviderName)
                .textFieldStyle(.roundedBorder)
            TextField("Base URL (HTTPS or loopback HTTP)", text: $newProviderBaseURL)
                .textFieldStyle(.roundedBorder)
            TextField("Manual Model IDs (comma-separated, optional)", text: $newProviderModels)
                .textFieldStyle(.roundedBorder)

            HStack {
                Spacer()
                Button("Cancel") { showAddCustomProvider = false }
                    .buttonStyle(SynoraSecondaryButtonStyle())
                Button("Install Endpoint") {
                    Task {
                        do {
                            let url = try InputValidator.validateEndpointURL(newProviderBaseURL, allowLoopbackHTTP: true)
                            let name = newProviderName.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !name.isEmpty else { return }
                            let id = ProviderID("custom-\(UUID().uuidString.prefix(8).lowercased())")
                            let models = newProviderModels
                                .split(separator: ",")
                                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                                .filter { !$0.isEmpty }
                            let cfg = ProviderConfiguration(
                                id: id,
                                kind: .openAICompatible,
                                displayName: name,
                                baseURL: url.absoluteString,
                                isEnabled: true,
                                customModelIDs: models,
                                allowsInsecureLoopback: true
                            )
                            try await container.installCloudProvider(cfg)
                            newProviderName = ""
                            newProviderBaseURL = "https://"
                            newProviderModels = ""
                            showAddCustomProvider = false
                        } catch {
                            validationError = error.localizedDescription
                        }
                    }
                }
                .buttonStyle(SynoraPrimaryButtonStyle())
            }
        }
        .padding(SynoraTokens.Spacing.lg)
        .frame(width: 460)
    }
}
