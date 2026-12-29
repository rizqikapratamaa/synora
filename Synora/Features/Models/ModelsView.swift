import SwiftUI

public struct ModelsView: View {
    @Bindable var container: AppContainer

    @State private var selectedTab: ModelsTab = .local
    @State private var selectedCategory: LocalCatalogCategory = .all
    @State private var customTagInput = ""
    @State private var showCustomTagInstaller = false
    @State private var searchQuery = ""
    @State private var modelPendingUninstall: ModelDescriptor?
    @State private var speechArtifactPendingDelete: InstalledArtifactInfo?
    @State private var inspectedModelName: String?
    @State private var inspectedDetails: OllamaShowResponse?
    @State private var statusBanner: String?
    @State private var isBatchUpdating = false

    private enum ModelsTab: String, CaseIterable, Identifiable {
        case local = "Local (Ollama)"
        case speech = "Speech Models"
        case cloud = "Cloud Catalog"
        var id: String { rawValue }
    }

    public init(container: AppContainer) {
        self.container = container
    }

    private var installedLocalModels: [ModelDescriptor] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return container.catalogModels
            .filter { $0.executionLocation == .local }
            .filter { q.isEmpty || $0.displayName.lowercased().contains(q) || ($0.family?.lowercased().contains(q) ?? false) }
    }

    private var allInstalledLocalModels: [ModelDescriptor] {
        container.catalogModels.filter { $0.executionLocation == .local }
    }

    private var filteredLocalCatalog: [LocalCatalogEntry] {
        LocalModelCatalog.filter(category: selectedCategory, searchQuery: searchQuery)
    }

    private var cloudModels: [ModelDescriptor] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return container.catalogModels
            .filter { $0.executionLocation == .cloud }
            .filter { q.isEmpty || $0.displayName.lowercased().contains(q) || $0.providerName.lowercased().contains(q) }
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.lg) {
                SectionHeader("Models", subtitle: "Browse the local model catalog to install, update, load, or uninstall models, and inspect cloud catalogs.") {
                    HStack(spacing: SynoraTokens.Spacing.sm) {
                        Button("Refresh") {
                            Task {
                                await container.refreshRuntimeStatus()
                                await container.refreshCatalogAndProviders()
                            }
                        }
                        .buttonStyle(SynoraSecondaryButtonStyle())

                        if selectedTab == .local && !allInstalledLocalModels.isEmpty {
                            Button(container.isCheckingManifests ? "Checking…" : "Check Updates") {
                                Task {
                                    await container.checkLocalModelUpdates()
                                    let avail = container.manifestCheckResults.values.filter {
                                        if case .updateAvailable = $0 { return true }
                                        return false
                                    }.count
                                    statusBanner = container.localOnlyMode
                                        ? "Remote manifest checks are blocked while Local-Only Mode is active."
                                        : "Metadata-only manifest check complete (no weights downloaded): \(avail) update(s) detected."
                                }
                            }
                            .buttonStyle(SynoraSecondaryButtonStyle())
                            .disabled(container.isCheckingManifests || container.localOnlyMode)
                            .help("Opt-in metadata-only HEAD check against registry.ollama.ai (never downloads weights)")

                            Button(isBatchUpdating ? "Updating…" : "Update Eligible Models") {
                                Task {
                                    isBatchUpdating = true
                                    let results = await container.batchRefreshEligibleModels()
                                    let updated = results.values.filter { if case .updated = $0 { return true }; return false }.count
                                    let upToDate = results.values.filter { if case .upToDate = $0 { return true }; return false }.count
                                    let skipped = results.values.filter { if case .skipped = $0 { return true }; return false }.count
                                    statusBanner = "Batch update complete: \(updated) updated, \(upToDate) already up to date, \(skipped) skipped."
                                    isBatchUpdating = false
                                }
                            }
                            .buttonStyle(SynoraSecondaryButtonStyle())
                            .disabled(isBatchUpdating || !container.runtimeState.isRunning)
                        }
                    }
                }

                HStack {
                    Picker("Catalog", selection: $selectedTab) {
                        ForEach(ModelsTab.allCases) { tab in
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 390)

                    Spacer()

                    TextField("Search models…", text: $searchQuery)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 240)
                }

                if let banner = statusBanner {
                    SurfaceCard {
                        HStack {
                            Image(systemName: "info.circle.fill").foregroundStyle(SynoraTokens.Colors.info)
                            Text(banner).font(SynoraTokens.Typography.callout)
                            Spacer()
                            SynoraIconButton(systemImage: "xmark", label: "Dismiss") { statusBanner = nil }
                        }
                    }
                }

                if let err = container.lastErrorBanner {
                    ErrorBanner(title: "Model Operation Notice", message: err, onDismiss: { container.lastErrorBanner = nil })
                }

                if selectedTab == .local {
                    localModelsSection
                } else if selectedTab == .speech {
                    speechModelsSection
                } else {
                    cloudModelsSection
                }
            }
            .padding(SynoraTokens.Spacing.lg)
        }
        .confirmationDialog(
            "Uninstall Local Model?",
            isPresented: Binding(
                get: { modelPendingUninstall != nil },
                set: { if !$0 { modelPendingUninstall = nil } }
            ),
            presenting: modelPendingUninstall
        ) { model in
            Button("Uninstall \(model.displayName)", role: .destructive) {
                Task { await container.deleteLocalModel(model.id.modelName) }
                modelPendingUninstall = nil
            }
            Button("Cancel", role: .cancel) { modelPendingUninstall = nil }
        } message: { model in
            Text("This invokes Ollama's supported delete API for '\(model.displayName)'. Shared underlying blobs used by other tags are managed safely by Ollama. Conversation history is preserved.")
        }
        .confirmationDialog(
            "Delete Speech Model Artifact?",
            isPresented: Binding(
                get: { speechArtifactPendingDelete != nil },
                set: { if !$0 { speechArtifactPendingDelete = nil } }
            ),
            presenting: speechArtifactPendingDelete
        ) { artifact in
            Button("Uninstall \(artifact.descriptor.displayName)", role: .destructive) {
                Task { await container.deleteSpeechArtifact(id: artifact.id) }
                speechArtifactPendingDelete = nil
            }
            Button("Cancel", role: .cancel) { speechArtifactPendingDelete = nil }
        } message: { artifact in
            Text("Removes \(artifact.descriptor.fileName) from \(artifact.fileURL.deletingLastPathComponent().path).")
        }
        .sheet(isPresented: Binding(
            get: { inspectedModelName != nil },
            set: { if !$0 { inspectedModelName = nil; inspectedDetails = nil } }
        )) {
            modelInspectionSheet
        }
    }

    // MARK: - Local Models & Curated Catalog

    private var localModelsSection: some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.lg) {
            // Runtime readiness callout
            if container.runtimeState == .notInstalled {
                SurfaceCard {
                    HStack(spacing: SynoraTokens.Spacing.md) {
                        Image(systemName: "desktopcomputer.trianglebadge.exclamationmark")
                            .font(.system(size: 22))
                            .foregroundStyle(SynoraTokens.Colors.warning)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Ollama Is Not Installed")
                                .font(SynoraTokens.Typography.cardTitle)
                            Text("Install Ollama from Providers to download and run local models offline on Apple Silicon.")
                                .font(SynoraTokens.Typography.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Install Ollama") {
                            container.selectedDestination = .providers
                        }
                        .buttonStyle(SynoraPrimaryButtonStyle())
                    }
                }
            } else if !container.runtimeState.isRunning {
                SurfaceCard {
                    HStack(spacing: SynoraTokens.Spacing.md) {
                        Image(systemName: "power.circle")
                            .font(.system(size: 22))
                            .foregroundStyle(SynoraTokens.Colors.info)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Ollama Runtime Is Stopped")
                                .font(SynoraTokens.Typography.cardTitle)
                            Text("Start the Ollama runtime to install, update, load, or uninstall local models.")
                                .font(SynoraTokens.Typography.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Start Ollama") {
                            Task { await container.startRuntime() }
                        }
                        .buttonStyle(SynoraPrimaryButtonStyle())
                    }
                }
            }

            // Active Downloads / Updates Card
            if !container.activePullProgress.isEmpty {
                SurfaceCard {
                    VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                        Text("Active Downloads & Updates").font(SynoraTokens.Typography.cardTitle)
                        ForEach(Array(container.activePullProgress.values).sorted(by: { $0.modelName < $1.modelName }), id: \.modelName) { prog in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(prog.modelName).font(SynoraTokens.Typography.callout.weight(.medium))
                                    Text("· \(prog.status)").font(SynoraTokens.Typography.caption).foregroundStyle(.secondary)
                                    Spacer()
                                    if let completed = prog.completedBytes, let total = prog.totalBytes, total > 0 {
                                        Text("\(SynoraFormatter.diskBytes(completed)) / \(SynoraFormatter.diskBytes(total))")
                                            .font(SynoraTokens.Typography.micro.monospacedDigit())
                                    }
                                    Button("Cancel") { container.cancelPull(for: prog.modelName) }
                                        .buttonStyle(SynoraSecondaryButtonStyle())
                                }
                                if let frac = prog.fractionCompleted {
                                    ProgressView(value: frac)
                                } else {
                                    ProgressView().controlSize(.small)
                                }
                            }
                        }
                    }
                }
            }

            // Installed Local Models Section
            if !installedLocalModels.isEmpty {
                VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                    SectionHeader(
                        "Installed Local Models (\(installedLocalModels.count))",
                        subtitle: "Available offline. Update compares SHA-256 digests before and after pulling."
                    )
                    ForEach(installedLocalModels) { model in
                        installedModelRow(model)
                    }
                }
            }

            // Local Model Catalog Section
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
                HStack(alignment: .center) {
                    SectionHeader(
                        "Local Model Catalog",
                        subtitle: "Select a model to install, update, or uninstall directly via Ollama. Sizes are reference estimates."
                    )
                    ProvenanceTag(.estimated)
                }

                Picker("Category", selection: $selectedCategory) {
                    ForEach(LocalCatalogCategory.allCases) { category in
                        Text(category.rawValue).tag(category)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 460)

                if filteredLocalCatalog.isEmpty {
                    EmptyStateView(
                        symbol: "magnifyingglass",
                        title: "No Matching Catalog Models",
                        message: "Try another search query or category filter, or use Install Custom Tag below."
                    )
                } else {
                    ForEach(filteredLocalCatalog) { entry in
                        catalogModelRow(entry)
                    }
                }
            }

            // Secondary Advanced Custom Tag Installer
            SurfaceCard {
                DisclosureGroup("Install Custom Ollama Tag (Advanced)", isExpanded: $showCustomTagInstaller) {
                    VStack(alignment: .leading, spacing: SynoraTokens.Spacing.xs) {
                        HStack(spacing: SynoraTokens.Spacing.sm) {
                            TextField("e.g. llama3.2:1b, nomic-embed-text:latest", text: $customTagInput)
                                .textFieldStyle(.roundedBorder)
                            Button("Install") {
                                let tag = customTagInput
                                customTagInput = ""
                                container.pullLocalModel(named: tag)
                            }
                            .buttonStyle(SynoraPrimaryButtonStyle())
                            .disabled(!container.runtimeState.isRunning || customTagInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        Text("For unlisted or custom registry tags. Downloads only start when you click Install.")
                            .font(SynoraTokens.Typography.micro)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, SynoraTokens.Spacing.xs)
                }
                .font(SynoraTokens.Typography.callout.weight(.medium))
            }
        }
    }

    private func installedModelRow(_ model: ModelDescriptor) -> some View {
        let loaded = container.loadedModels.first(where: { $0.name == model.id.modelName })
        let isPulling = container.activePullProgress[model.id.modelName] != nil

        return SurfaceCard {
            HStack(alignment: .top, spacing: SynoraTokens.Spacing.md) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: SynoraTokens.Spacing.xs) {
                        Text(model.displayName).font(SynoraTokens.Typography.cardTitle)
                        StatusBadge(
                            loaded != nil ? "Loaded" : "Installed",
                            tone: loaded != nil ? .positive : .neutral
                        )
                        if model.isCustomLocalModel {
                            CapabilityBadge("Custom", tint: .purple)
                        }
                        if let manifestStatus = container.manifestCheckResults[model.id.modelName] {
                            switch manifestStatus {
                            case .updateAvailable:
                                StatusBadge("Update Available", tone: .warning, symbol: "arrow.down.circle")
                            case .upToDate:
                                StatusBadge("Up to Date", tone: .positive, symbol: "checkmark.circle")
                            case .indeterminate:
                                CapabilityBadge("Check Unavailable", tint: .secondary)
                            case .skippedCustomModel, .blockedByLocalOnlyMode:
                                EmptyView()
                            }
                        }
                    }

                    HStack(spacing: SynoraTokens.Spacing.sm) {
                        if let fam = model.family { CapabilityBadge(fam) }
                        if let param = model.parameterSize { CapabilityBadge(param) }
                        if let quant = model.quantization { CapabilityBadge(quant) }
                        if let size = model.logicalSizeBytes {
                            Text("Logical size: \(SynoraFormatter.diskBytes(size))")
                                .font(SynoraTokens.Typography.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let loaded {
                            Text("Loaded mem: \(SynoraFormatter.bytes(loaded.sizeBytes))")
                                .font(SynoraTokens.Typography.caption)
                                .foregroundStyle(SynoraTokens.Colors.info)
                        }
                    }

                    HStack(spacing: SynoraTokens.Spacing.sm) {
                        if let digest = model.digest {
                            Text("Digest: \(String(digest.prefix(12)))")
                                .font(SynoraTokens.Typography.micro.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        if let refreshed = model.lastRefreshedAt {
                            Text("Checked: \(refreshed, style: .relative) ago")
                                .font(SynoraTokens.Typography.micro)
                                .foregroundStyle(.secondary)
                        }
                        if let expires = loaded?.expiresAt {
                            Text("Keep-alive until: \(expires, style: .time)")
                                .font(SynoraTokens.Typography.micro)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Spacer()

                HStack(spacing: SynoraTokens.Spacing.xs) {
                    Button("Chat") {
                        container.chatViewModel.requestModelSelection(model)
                        container.selectedDestination = .chat
                    }
                    .buttonStyle(SynoraPrimaryButtonStyle())

                    if loaded != nil {
                        Button("Unload") {
                            Task { await container.unloadLocalModel(model.id.modelName) }
                        }
                        .buttonStyle(SynoraSecondaryButtonStyle())
                    } else {
                        Button("Load") {
                            Task { await container.loadLocalModel(model.id.modelName) }
                        }
                        .buttonStyle(SynoraSecondaryButtonStyle())
                    }

                    Button("Update") {
                        Task {
                            let outcome = await container.refreshSingleModel(named: model.id.modelName)
                            statusBanner = "\(model.displayName): \(outcome.summary)"
                        }
                    }
                    .buttonStyle(SynoraSecondaryButtonStyle())
                    .disabled(isPulling)

                    SynoraIconButton(systemImage: "info.circle", label: "Inspect Metadata") {
                        inspectedModelName = model.id.modelName
                        Task {
                            inspectedDetails = try? await container.modelService.inspectLocalModel(name: model.id.modelName)
                        }
                    }

                    Button("Uninstall") {
                        modelPendingUninstall = model
                    }
                    .buttonStyle(SynoraDestructiveButtonStyle())
                    .disabled(isPulling)
                }
            }
        }
    }

    private func catalogModelRow(_ entry: LocalCatalogEntry) -> some View {
        let installed = LocalModelCatalog.matchingInstalledModel(for: entry, in: allInstalledLocalModels)
        let activeProgress = container.activePullProgress[entry.tag]
            ?? installed.flatMap { container.activePullProgress[$0.id.modelName] }
        let fit = entry.hardwareFit(totalUnifiedMemoryBytes: container.hardwareProfile.totalUnifiedMemoryBytes)
        let fitTone: StatusTone = switch fit {
        case .comfortable: .positive
        case .tight: .warning
        case .exceedsMemory: .critical
        }

        return SurfaceCard {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                HStack(alignment: .top, spacing: SynoraTokens.Spacing.md) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: SynoraTokens.Spacing.xs) {
                            Text(entry.displayName).font(SynoraTokens.Typography.cardTitle)
                            Text(entry.tag)
                                .font(SynoraTokens.Typography.micro.monospaced())
                                .foregroundStyle(.secondary)
                            if installed != nil {
                                StatusBadge("Installed", tone: .positive)
                            }
                            StatusBadge(fit.label, tone: fitTone)
                        }

                        Text(entry.summary)
                            .font(SynoraTokens.Typography.caption)
                            .foregroundStyle(.secondary)

                        HStack(spacing: SynoraTokens.Spacing.xs) {
                            CapabilityBadge(entry.category.rawValue)
                            CapabilityBadge(entry.parameterSize)
                            CapabilityBadge(entry.quantization)
                            if entry.supportsVision {
                                CapabilityBadge("Vision", symbol: "eye", tint: .blue)
                            }
                            if entry.supportsReasoning {
                                CapabilityBadge("Reasoning", symbol: "brain", tint: .purple)
                            }
                            if entry.supportsToolCalling {
                                CapabilityBadge("Tools", symbol: "wrench", tint: .blue)
                            }
                            Text("Est. download: ~\(SynoraFormatter.diskBytes(entry.approxDownloadBytes)) · RAM: ~\(SynoraFormatter.bytes(entry.estimatedMemoryBytes))")
                                .font(SynoraTokens.Typography.micro)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer()

                    HStack(spacing: SynoraTokens.Spacing.xs) {
                        if let activeProgress {
                            Button("Cancel") {
                                container.cancelPull(for: activeProgress.modelName)
                            }
                            .buttonStyle(SynoraSecondaryButtonStyle())
                        } else if let installed {
                            Button("Chat") {
                                container.chatViewModel.requestModelSelection(installed)
                                container.selectedDestination = .chat
                            }
                            .buttonStyle(SynoraPrimaryButtonStyle())

                            Button("Update") {
                                Task {
                                    let outcome = await container.refreshSingleModel(named: installed.id.modelName)
                                    statusBanner = "\(installed.displayName): \(outcome.summary)"
                                }
                            }
                            .buttonStyle(SynoraSecondaryButtonStyle())
                            .disabled(!container.runtimeState.isRunning)

                            Button("Uninstall") {
                                modelPendingUninstall = installed
                            }
                            .buttonStyle(SynoraDestructiveButtonStyle())
                            .disabled(!container.runtimeState.isRunning)
                        } else {
                            Button("Install") {
                                container.pullLocalModel(named: entry.tag)
                            }
                            .buttonStyle(SynoraPrimaryButtonStyle())
                            .disabled(!container.runtimeState.isRunning)
                            .help(container.runtimeState.isRunning ? "Download \(entry.tag) via Ollama" : "Start Ollama runtime first to install models")
                        }
                    }
                }

                if let activeProgress {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(activeProgress.status)
                                .font(SynoraTokens.Typography.micro)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let done = activeProgress.completedBytes, let total = activeProgress.totalBytes, total > 0 {
                                Text("\(SynoraFormatter.diskBytes(done)) / \(SynoraFormatter.diskBytes(total))")
                                    .font(SynoraTokens.Typography.micro.monospacedDigit())
                            }
                        }
                        if let frac = activeProgress.fractionCompleted {
                            ProgressView(value: frac)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Speech Recognition Models & Artifacts (ADR-0029 & ADR-0030)

    private var speechModelsSection: some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
            // Native OS Service (clearly distinguished from downloadable model artifacts)
            SurfaceCard {
                HStack(alignment: .top, spacing: SynoraTokens.Spacing.md) {
                    Image(systemName: "apple.logo")
                        .font(.system(size: 20))
                        .foregroundStyle(SynoraTokens.Colors.localBadge)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text("Apple Speech Recognition (macOS On-Device)").font(SynoraTokens.Typography.cardTitle)
                            StatusBadge("Built-in OS Service", tone: .positive)
                            CapabilityBadge("Multilingual (ID + EN)", symbol: "globe")
                        }
                        Text("Uses macOS Speech.framework (`requiresOnDeviceRecognition = true`). Requires no separate model artifact download.")
                            .font(SynoraTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(container.selectedSpeechProviderID == .appleSpeech ? "Active" : "Use Default") {
                        container.selectedSpeechProviderID = .appleSpeech
                        container.selectedSpeechModelID = "apple-on-device"
                    }
                    .buttonStyle(SynoraSecondaryButtonStyle())
                }
            }

            if let mgr = container.speechArtifactManager {
                SectionHeader(
                    "Local Multilingual Whisper Artifacts (whisper.cpp)",
                    subtitle: "Storage: \(mgr.storageDirectory.path) · Supports Indonesian, English & 90+ languages."
                )

                ForEach(mgr.catalog()) { desc in
                    let installed = container.installedSpeechArtifacts.first(where: { $0.id == desc.id })
                    let download = container.activeArtifactDownloads[desc.id]
                    SurfaceCard {
                        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.xs) {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(desc.displayName).font(SynoraTokens.Typography.cardTitle)
                                        if installed != nil {
                                            StatusBadge("Installed", tone: .positive)
                                        }
                                        CapabilityBadge("Multilingual", symbol: "globe", tint: .teal)
                                        CapabilityBadge(desc.license)
                                    }
                                    Text(desc.summary)
                                        .font(SynoraTokens.Typography.caption)
                                        .foregroundStyle(.secondary)
                                    Text("File: \(desc.fileName) · Size: ~\(SynoraFormatter.diskBytes(installed?.actualSizeBytes ?? desc.approxSizeBytes)) · Est. RAM: ~\(SynoraFormatter.bytes(desc.estimatedMemoryBytes))")
                                        .font(SynoraTokens.Typography.micro)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                HStack(spacing: SynoraTokens.Spacing.xs) {
                                    if download != nil {
                                        Button("Cancel") { container.cancelSpeechArtifactDownload(id: desc.id) }
                                            .buttonStyle(SynoraSecondaryButtonStyle())
                                    } else if let installed {
                                        Button(container.selectedSpeechModelID == desc.id && container.selectedSpeechProviderID == .whisperCpp ? "Active" : "Use") {
                                            container.selectedSpeechProviderID = .whisperCpp
                                            container.selectedSpeechModelID = desc.id
                                        }
                                        .buttonStyle(SynoraSecondaryButtonStyle())

                                        Button("Uninstall") {
                                            speechArtifactPendingDelete = installed
                                        }
                                        .buttonStyle(SynoraDestructiveButtonStyle())
                                    } else {
                                        Button("Install") {
                                            container.downloadSpeechArtifact(id: desc.id)
                                        }
                                        .buttonStyle(SynoraPrimaryButtonStyle())
                                        .disabled(container.localOnlyMode)
                                        .help(container.localOnlyMode ? "Disable Local-Only Mode to download speech weights" : "Download \(desc.fileName)")
                                    }
                                }
                            }
                            if let download {
                                if let frac = download.fractionCompleted {
                                    ProgressView(value: frac)
                                } else {
                                    ProgressView().controlSize(.small)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Cloud Catalog

    private var cloudModelsSection: some View {
        Group {
            if container.localOnlyMode {
                EmptyStateView(
                    symbol: "lock.shield.fill",
                    title: "Strict Local-Only Mode Active",
                    message: "Cloud model discovery and cloud inference are disabled while Local-Only Mode is active in Settings."
                )
            } else if cloudModels.isEmpty {
                EmptyStateView(
                    symbol: "cloud",
                    title: "No Cloud Models Discovered",
                    message: "Install OpenAI, Anthropic, Google Gemini, OpenRouter, or a custom OpenAI-compatible provider in Providers.",
                    actionTitle: "Go to Providers",
                    action: { container.selectedDestination = .providers }
                )
            } else {
                ForEach(cloudModels) { model in
                    SurfaceCard {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(model.displayName).font(SynoraTokens.Typography.cardTitle)
                                    CapabilityBadge(model.providerName, tint: SynoraTokens.Colors.cloudBadge)
                                    if model.capabilities.supportsReasoning {
                                        CapabilityBadge("Reasoning", symbol: "brain", tint: .purple)
                                    }
                                }
                                HStack(spacing: SynoraTokens.Spacing.sm) {
                                    Text(model.id.canonicalKey)
                                        .font(SynoraTokens.Typography.micro.monospaced())
                                        .foregroundStyle(.secondary)
                                    if let ctx = model.contextCapacity {
                                        Text("Context: \(ctx) tok").font(SynoraTokens.Typography.micro).foregroundStyle(.secondary)
                                    }
                                    if let p = model.pricing {
                                        Text("In: \(SynoraFormatter.usd(p.inputPerMillionUSD))/1M · Out: \(SynoraFormatter.usd(p.outputPerMillionUSD))/1M")
                                            .font(SynoraTokens.Typography.micro)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            Spacer()
                            Button("Use in Chat") {
                                container.chatViewModel.requestModelSelection(model)
                                container.selectedDestination = .chat
                            }
                            .buttonStyle(SynoraSecondaryButtonStyle())
                        }
                    }
                }
            }
        }
    }

    private var modelInspectionSheet: some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
            HStack {
                Text("Model Metadata: \(inspectedModelName ?? "")").font(SynoraTokens.Typography.sectionTitle)
                Spacer()
                Button("Close") {
                    inspectedModelName = nil
                    inspectedDetails = nil
                }
                .buttonStyle(SynoraSecondaryButtonStyle())
            }
            if let details = inspectedDetails {
                ScrollView {
                    VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                        if let ctx = details.discoveredContextLength {
                            Text("Context Length: \(ctx) tokens").font(SynoraTokens.Typography.callout.weight(.medium))
                        }
                        if let caps = details.capabilities, !caps.isEmpty {
                            Text("Declared Capabilities: \(caps.joined(separator: ", "))")
                                .font(SynoraTokens.Typography.callout)
                        }
                        if let params = details.parameters, !params.isEmpty {
                            Text("Parameters").font(SynoraTokens.Typography.cardTitle)
                            CodeBlockView(language: "text", code: params)
                        }
                        if let template = details.template, !template.isEmpty {
                            Text("Prompt Template").font(SynoraTokens.Typography.cardTitle)
                            CodeBlockView(language: "text", code: template)
                        }
                    }
                }
            } else {
                ProgressView("Loading /api/show metadata…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(SynoraTokens.Spacing.lg)
        .frame(width: 560, height: 420)
    }
}
