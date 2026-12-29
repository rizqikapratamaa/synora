import AppKit
import Foundation
import Observation

/// Top-level workspace destinations. Every destination here has a complete, implemented view.
public enum WorkspaceDestination: String, CaseIterable, Hashable, Sendable, Identifiable {
    case chat = "Chat"
    case voice = "Voice"
    case transcribe = "Transcribe"
    case compare = "Compare"
    case overview = "Overview"
    case models = "Models"
    case providers = "Providers"
    case runtimes = "Runtimes"
    case sessions = "Sessions"
    case benchmarks = "Benchmarks"
    case orchestrate = "Orchestrate"
    case resources = "Resources"
    case usage = "Usage"
    case logs = "Logs"
    case settings = "Settings"

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .chat: "bubble.left.and.bubble.right"
        case .voice: "waveform.circle"
        case .transcribe: "waveform.and.mic"
        case .compare: "square.split.2x1"
        case .overview: "square.grid.2x2"
        case .models: "cube.box"
        case .providers: "key.horizontal"
        case .runtimes: "cpu"
        case .sessions: "waveform.path.ecg"
        case .benchmarks: "speedometer"
        case .orchestrate: "wand.and.stars"
        case .resources: "gauge.with.dots.needle.33percent"
        case .usage: "chart.bar.doc.horizontal"
        case .logs: "doc.text.magnifyingglass"
        case .settings: "gearshape"
        }
    }
}

/// Central dependency-injection container and reactive application state coordinator.
@MainActor
@Observable
public final class AppContainer {
    // MARK: - Core Services
    public let database: SQLiteDatabase
    public let preferences: PreferencesStore
    public let credentialStore: any CredentialStore
    public let httpClient: any HTTPClientProtocol
    public let logStore: LogStore
    public let providerRegistry: ProviderRegistry
    public let processInspector: any ProcessInspecting
    public let processRegistry: ManagedProcessRegistry
    public let lifecycleCoordinator: ApplicationLifecycleCoordinator
    public let ollamaProvider: OllamaProvider
    public let runtimeManager: OllamaRuntimeManager
    public let ollamaInstaller: OllamaInstaller
    public let conversationRepository: ConversationRepository
    public let contextManager: ContextManager
    public let modelService: ModelManagementService
    public let resourceMonitor: SystemResourceMonitor
    public let sessionTracker: InferenceSessionTracker
    public let usageService: UsageAccountingService
    public let modelRouter: ModelRouter
    public let localProxy: LocalInferenceProxy
    public let benchmarkService: BenchmarkService
    public let registryCheckService: OllamaRegistryCheckService
    public let llamaCppRuntimeManager: LocalOpenAIRuntimeManager
    public let mlxRuntimeManager: LocalOpenAIRuntimeManager
    public let knowledgeBaseService: LocalKnowledgeBaseService
    public let toolPermissionEngine: ToolPermissionEngine
    public let mcpClient: MCPStdioClient
    public let attachmentStore: AttachmentStore?
    public let resourceScheduler: MultimodalResourceScheduler
    public let audioCaptureService: NativeAudioCaptureService
    public let speechArtifactManager: SpeechModelArtifactManager?
    public let appleSpeechProvider: AppleSpeechRecognitionProvider
    public let whisperCppSpeechProvider: WhisperCppSpeechProvider?
    public let openAISpeechProvider: OpenAISpeechProvider
    public let speechSynthesisService: NativeSpeechSynthesisService
    public let voiceCoordinator: VoiceSessionCoordinator
    public let ocrService: NativeOCRService
    public let documentService: DocumentUnderstandingService

    // MARK: - Feature ViewModels
    public let chatViewModel: ChatViewModel
    public let compareViewModel: CompareViewModel
    public let transcribeViewModel: TranscribeViewModel

    // MARK: - Live Observable State
    public var selectedDestination: WorkspaceDestination = .chat {
        didSet {
            isCommandPaletteVisible = false
            // Keep the current screen visible in the sidebar, wherever navigation came from.
            if selectedDestination != oldValue { expandedNavigationGroups.insert(selectedDestination.group) }
        }
    }
    public var isCommandPaletteVisible = false
    public var expandedNavigationGroups: Set<NavigationGroup> {
        didSet {
            guard expandedNavigationGroups != oldValue else { return }
            preferences.expandedNavigationGroups = expandedNavigationGroups.map(\.rawValue).sorted()
        }
    }
    public var hardwareProfile: HardwareProfile
    public var runtimeState: RuntimeLifecycleState = .stopped
    public var runtimeInstallation: RuntimeInstallation?
    public var runtimeHealth: RuntimeHealth?
    public var runtimeRequiresRestart: Bool = false

    public var catalogModels: [ModelDescriptor] = []
    public var loadedModels: [LoadedModelInfo] = []
    public var providerConfigs: [ProviderConfiguration] = []
    public var providerStatuses: [ProviderID: ProviderConnectionStatus] = [:]
    public var providerKeyPresence: [ProviderID: Bool] = [:]

    public var latestResourceSnapshot: SystemResourceSnapshot?
    public var resourceHistory: [SystemResourceSnapshot] = []
    public var resourceWarningBanner: String?

    public var activeSessions: [InferenceSessionRecord] = []
    public var historicalSessions: [InferenceSessionRecord] = []
    public var usageRecords: [UsageRecord] = []
    public var usageSummary: UsageSummary?
    public var logs: [LogEntry] = []

    public var localOnlyMode: Bool {
        didSet {
            preferences.localOnlyMode = localOnlyMode
            Task { await refreshCatalogAndProviders() }
        }
    }

    public var runtimeConfig: OllamaRuntimeConfig {
        didSet {
            preferences.ollamaRuntimeConfig = runtimeConfig
            Task {
                try? await runtimeManager.updateConfig(runtimeConfig)
                runtimeRequiresRestart = await runtimeManager.requiresRestartForConfig()
            }
        }
    }

    public var resourcePolicy: ResourcePolicyConfig {
        didSet {
            preferences.resourcePolicy = resourcePolicy
        }
    }

    public var monthlyBudgetWarningUSD: Decimal? {
        didSet {
            preferences.monthlyBudgetWarningUSD = monthlyBudgetWarningUSD
            Task { await refreshUsage() }
        }
    }

    public var activePullProgress: [String: ModelDownloadProgress] = [:]
    public var isOllamaInstallerBusy: Bool = false
    public var ollamaInstallerStatus: String?
    public var ollamaInstallerLogs: [String] = []
    public var homebrewPath: String?
    public var proxyState: LocalProxyState = .stopped
    public var proxyConfig: LocalProxyConfig {
        didSet {
            preferences.localProxyConfig = proxyConfig
            Task { try? await localProxy.updateConfig(proxyConfig) }
        }
    }
    public var benchmarkRuns: [BenchmarkRun] = []
    public var isRunningBenchmark: Bool = false
    public var benchmarkProgressText: String?
    public var manifestCheckResults: [String: RemoteManifestCheckResult] = [:]
    public var isCheckingManifests: Bool = false
    public var llamaCppState: RuntimeLifecycleState = .stopped
    public var llamaCppInstallation: RuntimeInstallation?
    public var llamaCppConfig: LocalOpenAIRuntimeConfig {
        didSet {
            preferences.llamaCppConfig = llamaCppConfig
            Task { try? await llamaCppRuntimeManager.updateConfig(llamaCppConfig) }
        }
    }
    public var mlxState: RuntimeLifecycleState = .stopped
    public var mlxInstallation: RuntimeInstallation?
    public var mlxConfig: LocalOpenAIRuntimeConfig {
        didSet {
            preferences.mlxConfig = mlxConfig
            Task { try? await mlxRuntimeManager.updateConfig(mlxConfig) }
        }
    }
    public var kbDocuments: [KnowledgeDocument] = []
    public var kbEmbeddingModel: String {
        didSet { preferences.kbEmbeddingModel = kbEmbeddingModel }
    }
    public var mcpServers: [MCPServerConfig] = []
    public var discoveredMCPTools: [MCPDiscoveredTool] = []
    public var pendingToolRequests: [ToolInvocationRequest] = []
    public var toolAuditTrail: [ToolInvocationRequest] = []
    public var allowedToolDirectories: [String] = []
    public var optInAutoRouting: Bool {
        didSet { preferences.optInAutoRouting = optInAutoRouting }
    }
    public var installedSpeechArtifacts: [InstalledArtifactInfo] = []
    public var activeArtifactDownloads: [String: ModelDownloadProgress] = [:]
    public var multimodalUsageRecords: [MultimodalUsageRecord] = []
    public var selectedSpeechProviderID: ProviderID {
        didSet { preferences.selectedSpeechProviderID = selectedSpeechProviderID }
    }
    public var selectedSpeechModelID: String {
        didSet { preferences.selectedSpeechModelID = selectedSpeechModelID }
    }
    public var selectedSpeechLanguage: String {
        didSet { preferences.selectedSpeechLanguage = selectedSpeechLanguage }
    }
    public var autoSendDictation: Bool {
        didSet { preferences.autoSendDictation = autoSendDictation }
    }
    public var speechSynthesisOptions: SpeechSynthesisOptions {
        didSet { preferences.speechSynthesisOptions = speechSynthesisOptions }
    }
    public var imageProcessingOptions: ImageProcessingOptions {
        didSet { preferences.imageProcessingOptions = imageProcessingOptions }
    }
    public var multimodalSchedulerPolicy: MultimodalSchedulerPolicy {
        didSet {
            preferences.multimodalSchedulerPolicy = multimodalSchedulerPolicy
            Task { await resourceScheduler.updatePolicy(multimodalSchedulerPolicy) }
        }
    }
    public var lastErrorBanner: String?
    public var lifecyclePhase: AppLifecyclePhase = .launching
    public var shutdownStageMessage: String?
    public var lastShutdownReport: ShutdownReport?
    public var lastOrphanRecoveryReport: OrphanRecoveryReport?
    public var managedProcessRecords: [ManagedProcessRecord] = []

    public var isTerminating: Bool { lifecyclePhase.isTerminatingOrTerminated }
    public var isStoppingManagedResources: Bool { lifecyclePhase.isBusyStopping }

    public var hasActiveOperationsRequiringQuitConfirmation: Bool {
        chatViewModel.isGenerating
            || compareViewModel.isAnyGenerating
            || transcribeViewModel.isTranscribing
            || !activePullProgress.isEmpty
            || !activeArtifactDownloads.isEmpty
            || isRunningBenchmark
            || audioCaptureService.state.isRecording
            || voiceCoordinator.state.isActive
            || isOllamaInstallerBusy
    }

    private let processLauncher: any ProcessLauncher
    private var policyEngine = ResourcePolicyEngine()
    private var monitorLoopTask: Task<Void, Never>?
    private var pullTasks: [String: Task<Void, Never>] = [:]
    private var activeBenchmarkTask: Task<Void, Never>?
    private var isAppActive = true

    public init(
        database: SQLiteDatabase,
        preferences: PreferencesStore = PreferencesStore(),
        credentialStore: any CredentialStore = KeychainCredentialStore(),
        httpClient: any HTTPClientProtocol = URLSessionHTTPClient(),
        processLauncher: any ProcessLauncher = FoundationProcessLauncher(),
        discovery: OllamaDiscovery = OllamaDiscovery(),
        processInspector: any ProcessInspecting = SystemProcessIdentityInspector(),
        processRegistryStorageURL: URL? = try? ManagedProcessRegistry.defaultStorageURL(),
        shutdownTimeouts: ShutdownTimeouts = .default
    ) {
        self.database = database
        self.preferences = preferences
        self.credentialStore = credentialStore
        self.httpClient = httpClient
        self.processLauncher = processLauncher
        self.logStore = LogStore(capacity: 500)
        self.providerRegistry = ProviderRegistry()
        self.processInspector = processInspector
        self.processRegistry = ManagedProcessRegistry(
            inspector: processInspector,
            storageURL: processRegistryStorageURL,
            logger: logStore
        )
        self.lifecycleCoordinator = ApplicationLifecycleCoordinator(
            processRegistry: processRegistry,
            timeouts: shutdownTimeouts,
            logger: logStore
        )
        self.contextManager = ContextManager()
        self.resourceMonitor = SystemResourceMonitor(historyCapacity: 120)
        self.sessionTracker = InferenceSessionTracker(historyLimit: 200)
        self.usageService = UsageAccountingService(database: database)
        self.modelRouter = ModelRouter()
        self.conversationRepository = ConversationRepository(database: database)

        let initialRuntimeConfig = preferences.ollamaRuntimeConfig
        self.runtimeConfig = initialRuntimeConfig
        self.proxyConfig = preferences.localProxyConfig
        self.llamaCppConfig = preferences.llamaCppConfig
        self.mlxConfig = preferences.mlxConfig
        self.kbEmbeddingModel = preferences.kbEmbeddingModel
        self.mcpServers = preferences.mcpServers
        self.allowedToolDirectories = preferences.allowedToolDirectories
        self.optInAutoRouting = preferences.optInAutoRouting
        self.selectedSpeechProviderID = preferences.selectedSpeechProviderID
        self.selectedSpeechModelID = preferences.selectedSpeechModelID
        self.selectedSpeechLanguage = preferences.selectedSpeechLanguage
        self.autoSendDictation = preferences.autoSendDictation
        self.speechSynthesisOptions = preferences.speechSynthesisOptions
        self.imageProcessingOptions = preferences.imageProcessingOptions
        self.multimodalSchedulerPolicy = preferences.multimodalSchedulerPolicy
        self.resourcePolicy = preferences.resourcePolicy
        self.localOnlyMode = preferences.localOnlyMode
        self.expandedNavigationGroups = preferences.expandedNavigationGroups
            .map { Set($0.compactMap(NavigationGroup.init(rawValue:))) } ?? [.create]
        self.monthlyBudgetWarningUSD = preferences.monthlyBudgetWarningUSD
        self.providerConfigs = preferences.providerConfigurations
        self.hardwareProfile = resourceMonitor.discoverHardwareProfile()

        let prefsForEndpoint = preferences
        self.ollamaProvider = OllamaProvider(
            endpointProvider: {
                URL(string: prefsForEndpoint.ollamaRuntimeConfig.endpointURLString)
                    ?? URL(string: "http://127.0.0.1:11434")!
            },
            httpClient: httpClient,
            logger: logStore
        )

        self.runtimeManager = OllamaRuntimeManager(
            config: initialRuntimeConfig,
            discovery: discovery,
            processLauncher: processLauncher,
            httpClient: httpClient,
            logger: logStore,
            processRegistry: processRegistry
        )

        self.ollamaInstaller = OllamaInstaller(
            processLauncher: processLauncher,
            logger: logStore,
            processRegistry: processRegistry
        )
        self.homebrewPath = ollamaInstaller.discoverHomebrewPath()

        self.modelService = ModelManagementService(
            ollamaProvider: ollamaProvider,
            providerRegistry: providerRegistry,
            logger: logStore
        )

        self.chatViewModel = ChatViewModel(
            conversationRepository: conversationRepository,
            providerRegistry: providerRegistry,
            contextManager: contextManager,
            sessionTracker: sessionTracker,
            usageService: usageService,
            modelRouter: modelRouter,
            preferences: preferences,
            logStore: logStore
        )

        self.localProxy = LocalInferenceProxy(
            config: preferences.localProxyConfig,
            upstreamBaseURLProvider: {
                URL(string: prefsForEndpoint.ollamaRuntimeConfig.endpointURLString)
                    ?? URL(string: "http://127.0.0.1:11434")!
            },
            httpClient: httpClient,
            sessionTracker: sessionTracker,
            logger: logStore
        )

        self.benchmarkService = BenchmarkService(
            database: database,
            providerRegistry: providerRegistry,
            resourceMonitor: resourceMonitor,
            sessionTracker: sessionTracker,
            usageService: usageService,
            logger: logStore
        )

        self.registryCheckService = OllamaRegistryCheckService(
            httpClient: httpClient,
            logger: logStore
        )

        self.llamaCppRuntimeManager = LocalOpenAIRuntimeManager(
            config: preferences.llamaCppConfig,
            processLauncher: processLauncher,
            httpClient: httpClient,
            logger: logStore,
            processRegistry: processRegistry
        )

        self.mlxRuntimeManager = LocalOpenAIRuntimeManager(
            config: preferences.mlxConfig,
            processLauncher: processLauncher,
            httpClient: httpClient,
            logger: logStore,
            processRegistry: processRegistry
        )

        self.knowledgeBaseService = LocalKnowledgeBaseService(
            database: database,
            ollamaProvider: ollamaProvider,
            logger: logStore
        )

        self.toolPermissionEngine = ToolPermissionEngine(
            allowedReadDirectories: preferences.allowedToolDirectories,
            resourceMonitor: resourceMonitor,
            knowledgeBase: knowledgeBaseService,
            logger: logStore
        )

        self.mcpClient = MCPStdioClient(logger: logStore, processRegistry: processRegistry)
        self.resourceScheduler = MultimodalResourceScheduler(policy: preferences.multimodalSchedulerPolicy, logger: logStore)
        self.audioCaptureService = NativeAudioCaptureService()
        self.appleSpeechProvider = AppleSpeechRecognitionProvider(logger: logStore)
        self.speechSynthesisService = NativeSpeechSynthesisService()
        self.ocrService = NativeOCRService()
        self.documentService = DocumentUnderstandingService(ocrService: ocrService)

        if let attachDir = try? AttachmentStore.defaultDirectory() {
            self.attachmentStore = try? AttachmentStore(database: database, baseDirectory: attachDir)
        } else {
            self.attachmentStore = nil
        }

        if let whisperDir = try? SpeechModelArtifactManager.defaultStorageDirectory(),
           let mgr = try? SpeechModelArtifactManager(storageDirectory: whisperDir, httpClient: httpClient, logger: logStore) {
            self.speechArtifactManager = mgr
            self.whisperCppSpeechProvider = WhisperCppSpeechProvider(
                artifactManager: mgr,
                processLauncher: processLauncher,
                logger: logStore,
                processRegistry: processRegistry
            )
        } else {
            self.speechArtifactManager = nil
            self.whisperCppSpeechProvider = nil
        }

        let prefsForLocalOnly = preferences
        self.openAISpeechProvider = OpenAISpeechProvider(
            credentialStore: credentialStore,
            httpClient: httpClient,
            localOnlyModeProvider: { prefsForLocalOnly.localOnlyMode }
        )

        self.voiceCoordinator = VoiceSessionCoordinator(
            audioCapture: audioCaptureService,
            vad: EnergyVoiceActivityDetector(config: preferences.vadConfig),
            speechSynthesizer: speechSynthesisService,
            resourceScheduler: resourceScheduler,
            logger: logStore
        )

        self.compareViewModel = CompareViewModel(
            providerRegistry: providerRegistry,
            sessionTracker: sessionTracker,
            usageService: usageService,
            preferences: preferences
        )
        self.transcribeViewModel = TranscribeViewModel(
            resourceScheduler: resourceScheduler,
            usageService: usageService,
            isLocalOnly: { [preferences] in preferences.localOnlyMode }
        )

        self.chatViewModel.knowledgeBaseService = knowledgeBaseService
        self.chatViewModel.ocrService = ocrService
        self.chatViewModel.documentService = documentService
        self.chatViewModel.attachmentStore = attachmentStore
        self.chatViewModel.audioCaptureService = audioCaptureService
        self.chatViewModel.speechSynthesisService = speechSynthesisService
        self.chatViewModel.speechProviderResolver = { [weak self] in
            self?.activeSpeechRecognitionProvider() ?? AppleSpeechRecognitionProvider(logger: LogStore())
        }

        self.chatViewModel.onStateMutated = { [weak self] in
            Task { @MainActor [weak self] in
                await self?.refreshSessionsAndUsage()
            }
        }
        self.transcribeViewModel.speechProvider = { [weak self] in
            self?.activeSpeechRecognitionProvider() ?? AppleSpeechRecognitionProvider(logger: LogStore())
        }
        self.transcribeViewModel.speechOptions = { [weak self] in
            self?.currentSpeechOptions() ?? SpeechRecognitionOptions()
        }
        self.transcribeViewModel.onUsageRecorded = { [weak self] in
            await self?.refreshUsage()
        }
        self.compareViewModel.onStateMutated = { [weak self] in
            Task { @MainActor [weak self] in
                await self?.refreshSessionsAndUsage()
            }
        }
    }

    public static func makeLive() -> AppContainer {
        let db: SQLiteDatabase
        do {
            let url = try SQLiteDatabase.defaultDatabaseURL()
            db = try SQLiteDatabase(path: url.path)
        } catch {
            // Fall back to in-memory database if filesystem fails, and log clearly
            db = (try? SQLiteDatabase(path: ":memory:"))!
        }
        return AppContainer(database: db)
    }

    // MARK: - Lifecycle Bootstrap & Complete Shutdown (ADR-0041–ADR-0047)

    public func bootstrap() async {
        await logStore.log(
            .info,
            category: .app,
            "Synora started on \(hardwareProfile.architecture) (\(SynoraFormatter.bytes(hardwareProfile.totalUnifiedMemoryBytes)) unified memory, \(hardwareProfile.macOSVersion))."
        )
        // Best-effort crash recovery for confirmed orphaned Synora-owned processes from interrupted runs (ADR-0047)
        lastOrphanRecoveryReport = await processRegistry.recoverOrphanedProcessesOnLaunch()
        await lifecycleCoordinator.markRunning()
        lifecyclePhase = await lifecycleCoordinator.currentPhase()

        await rebuildProviderRegistry()
        await chatViewModel.loadConversations()
        await refreshRuntimeStatus()
        await refreshCatalogAndProviders()
        await refreshUsage()
        await refreshBenchmarks()
        await refreshKnowledgeBase()
        await refreshToolPermissionsState()
        await refreshSpeechArtifacts()
        if proxyConfig.isEnabled {
            await startLocalProxy()
        }
        await sampleResourcesNow()
        await refreshManagedProcessRecords()
        await refreshLogs()
        startAdaptiveMonitoringLoop()
    }

    public func setApplicationActive(_ active: Bool) {
        isAppActive = active
    }

    public func refreshManagedProcessRecords() async {
        managedProcessRecords = await processRegistry.activeRecords()
    }

    /// Unified Resource Ownership Inventory displayed in ResourcesView (Section 16, ADR-0049).
    public var resourceOwnershipInventory: [ResourceInventoryEntry] {
        var items: [ResourceInventoryEntry] = []

        // 1. Ollama Runtime
        switch runtimeState {
        case .running(let ownership, let pid, let version):
            let isOwned = (ownership == .managedBySynora)
            items.append(ResourceInventoryEntry(
                id: "runtime-ollama",
                name: "Ollama Runtime\(version.map { " v\($0)" } ?? "")",
                resourceType: .runtimeServer,
                ownership: isOwned ? .synoraOwned : .externalRuntime,
                lifecycleState: runtimeState.statusText,
                pid: pid,
                endpoint: runtimeConfig.endpointURLString,
                estimatedMemoryBytes: loadedModels.isEmpty ? nil : loadedModels.reduce(0) { $0 + $1.sizeBytes },
                shutdownBehavior: isOwned
                    ? "Stopped automatically on Quit (⌘Q) or Stop All Managed Resources"
                    : "External runtime — remains active after Synora quits (attach-only)",
                detail: isOwned ? "\(loadedModels.count) loaded model(s)" : "Managed externally (Homebrew, Ollama.app, or terminal)"
            ))
        default:
            items.append(ResourceInventoryEntry(
                id: "runtime-ollama",
                name: "Ollama Runtime",
                resourceType: .runtimeServer,
                ownership: .synoraOwned,
                lifecycleState: runtimeState.statusText,
                endpoint: runtimeConfig.endpointURLString,
                shutdownBehavior: "Lazy startup on demand; stopped on Quit (⌘Q)"
            ))
        }

        // 2. llama.cpp & MLX
        for (id, label, st, cfg) in [
            ("runtime-llamacpp", "llama.cpp (llama-server)", llamaCppState, llamaCppConfig),
            ("runtime-mlx", "MLX (mlx_lm.server)", mlxState, mlxConfig)
        ] where st.isRunning {
            let isOwned = (st.ownership == .managedBySynora)
            let pid: Int32? = if case .running(_, let p, _) = st { p } else { nil }
            items.append(ResourceInventoryEntry(
                id: id,
                name: label,
                resourceType: .runtimeServer,
                ownership: isOwned ? .synoraOwned : .externalRuntime,
                lifecycleState: st.statusText,
                pid: pid,
                endpoint: cfg.baseURLString,
                shutdownBehavior: isOwned
                    ? "Stopped automatically on Quit (⌘Q) or Stop All Managed Resources"
                    : "External runtime — remains active after Synora quits"
            ))
        }

        // 3. Opt-In Local Proxy
        if proxyState.isListening {
            items.append(ResourceInventoryEntry(
                id: "local-proxy",
                name: "Local Inference Proxy",
                resourceType: .localProxy,
                ownership: .synoraOwned,
                lifecycleState: proxyState.label,
                endpoint: proxyConfig.listenAddress,
                shutdownBehavior: "Loopback socket closed automatically on Quit (⌘Q) or Stop All"
            ))
        }

        // 4. Active Audio Capture / Voice / TTS
        if audioCaptureService.state.isRecording || voiceCoordinator.state.isActive {
            items.append(ResourceInventoryEntry(
                id: "audio-capture",
                name: "Microphone & Voice Pipeline",
                resourceType: .audioCapture,
                ownership: .synoraOwned,
                lifecycleState: voiceCoordinator.state.isActive ? voiceCoordinator.state.label : audioCaptureService.state.label,
                shutdownBehavior: "Microphone released & temp audio deleted on Quit (⌘Q) or Stop All"
            ))
        }

        if speechSynthesisService.playbackState.isActive {
            items.append(ResourceInventoryEntry(
                id: "speech-synthesis",
                name: "Apple Speech Synthesis (AVSpeechSynthesizer)",
                resourceType: .speechSynthesis,
                ownership: .nativeOSService,
                lifecycleState: speechSynthesisService.playbackState.label,
                shutdownBehavior: "Playback stopped immediately on Quit (⌘Q) or Stop All"
            ))
        }

        // 5. Active Synora Inference Requests & Downloads
        if !activeSessions.isEmpty {
            items.append(ResourceInventoryEntry(
                id: "active-inference",
                name: "Active Inference Requests (\(activeSessions.count))",
                resourceType: .inferenceSession,
                ownership: .synoraOwned,
                lifecycleState: "Running",
                shutdownBehavior: "Cancelled safely; partial replies persisted as Interrupted on Quit"
            ))
        }

        let downloadCount = activePullProgress.count + activeArtifactDownloads.count
        if downloadCount > 0 {
            items.append(ResourceInventoryEntry(
                id: "active-downloads",
                name: "Active Model Downloads (\(downloadCount))",
                resourceType: .modelDownload,
                ownership: .synoraOwned,
                lifecycleState: "Downloading",
                shutdownBehavior: "Cancelled & partial files cleaned up on Quit (⌘Q) or Stop All"
            ))
        }

        // 6. Registered Additional Subprocesses (MCP, whisper-cli, brew installer)
        for rec in managedProcessRecords where rec.resourceType != .runtimeServer {
            items.append(ResourceInventoryEntry(
                id: "proc-\(rec.id.uuidString)",
                name: "\(rec.resourceType.label) (\(rec.runtimeID))",
                resourceType: rec.resourceType,
                ownership: .synoraOwned,
                lifecycleState: rec.state.capitalized,
                pid: rec.pid,
                shutdownBehavior: "Verified SIGTERM → SIGKILL escalation on Quit (⌘Q) or Stop All",
                detail: rec.executablePath
            ))
        }

        // 7. Enabled Cloud Providers (Remote — clearly separated)
        let enabledCloud = providerConfigs.filter { $0.isEnabled && $0.kind.executionLocation == .cloud }
        if !enabledCloud.isEmpty {
            items.append(ResourceInventoryEntry(
                id: "cloud-providers",
                name: "Configured Cloud APIs (\(enabledCloud.map(\.displayName).joined(separator: ", ")))",
                resourceType: .inferenceSession,
                ownership: .remoteCloudService,
                lifecycleState: localOnlyMode ? "Blocked (Local-Only Mode)" : "Ready (BYOK)",
                shutdownBehavior: "Local streams closed on Quit; remote provider billing follows provider rules"
            ))
        }

        // 8. Native macOS Services (OCR & On-Device Speech)
        items.append(ResourceInventoryEntry(
            id: "native-os-services",
            name: "Apple Vision OCR & On-Device Speech",
            resourceType: .speechWorker,
            ownership: .nativeOSService,
            lifecycleState: "On-Demand (Zero Background Daemons)",
            shutdownBehavior: "Active tasks cancelled on Quit; macOS frameworks stay managed by OS"
        ))

        return items
    }

    /// Strict 8-stage idempotent application shutdown executed on Command + Q / Menu Quit / Dock Quit (ADR-0042, ADR-0046).
    @discardableResult
    public func performApplicationShutdown() async -> ShutdownReport {
        let hooks = makeShutdownHooks()
        let report = await lifecycleCoordinator.initiateApplicationShutdown(hooks: hooks)
        lastShutdownReport = report
        lifecyclePhase = await lifecycleCoordinator.currentPhase()
        shutdownStageMessage = nil
        await refreshManagedProcessRecords()
        return report
    }

    /// Backward-compatible alias delegating to the full 8-stage shutdown sequence.
    public func shutdownOnQuit() async {
        _ = await performApplicationShutdown()
    }

    /// Manual "Stop All Managed Resources" action (Section 17): stops all Synora-owned runtimes,
    /// active workloads, proxy, and audio engines while keeping Synora open for lazy re-initialization.
    /// Does NOT delete installed models or conversation history and NEVER terminates external runtimes.
    @discardableResult
    public func stopAllManagedResources() async -> ShutdownReport {
        let hooks = makeShutdownHooks()
        let report = await lifecycleCoordinator.stopAllManagedResources(hooks: hooks)
        lastShutdownReport = report
        lifecyclePhase = await lifecycleCoordinator.currentPhase()
        shutdownStageMessage = nil

        // Re-open admission gates so the user can lazily start runtimes/inference again while Synora stays running
        if !lifecyclePhase.isTerminatingOrTerminated {
            chatViewModel.isShuttingDown = false
            compareViewModel.isShuttingDown = false
            transcribeViewModel.isShuttingDown = false
            await runtimeManager.resumeAcceptingStarts()
            await llamaCppRuntimeManager.resumeAcceptingStarts()
            await mlxRuntimeManager.resumeAcceptingStarts()
            await refreshRuntimeStatus()
            await refreshManagedProcessRecords()
            await refreshSessionsAndUsage()
            await sampleResourcesNow()
            await refreshLogs()
        }
        return report
    }

    private func makeShutdownHooks() -> LifecycleShutdownHooks {
        LifecycleShutdownHooks(
            onEnterShutdown: { [weak self] isAppQuit in
                guard let self else { return }
                await MainActor.run {
                    self.chatViewModel.isShuttingDown = true
                    self.compareViewModel.isShuttingDown = true
                    self.transcribeViewModel.isShuttingDown = true
                }
                await self.runtimeManager.beginShutdownMode()
                await self.llamaCppRuntimeManager.beginShutdownMode()
                await self.mlxRuntimeManager.beginShutdownMode()
                if isAppQuit {
                    await MainActor.run {
                        self.monitorLoopTask?.cancel()
                        self.monitorLoopTask = nil
                    }
                }
            },
            onCancelActiveOperations: { [weak self] in
                guard let self else { return }
                await self.sessionTracker.cancelAllActiveSessions()
                await MainActor.run {
                    self.compareViewModel.stopAll()
                    self.transcribeViewModel.stopForShutdown()
                    self.chatViewModel.cancelVoiceDictation()
                    self.activeBenchmarkTask?.cancel()
                    self.activeBenchmarkTask = nil
                    self.isRunningBenchmark = false
                    self.benchmarkProgressText = nil
                    for (_, task) in self.pullTasks { task.cancel() }
                    self.pullTasks.removeAll()
                    self.activePullProgress.removeAll()
                    self.activeArtifactDownloads.removeAll()
                }
                await self.voiceCoordinator.endSession(chatViewModel: self.chatViewModel)
                await self.speechArtifactManager?.cancelAllDownloads()
                await self.appleSpeechProvider.cancelTranscription()
                await self.whisperCppSpeechProvider?.cancelTranscription()
                await self.ollamaInstaller.cancelActiveOperation()
                await self.mcpClient.cancelAllActiveProcesses()
                await self.httpClient.cancelAllActiveRequests()
            },
            onPersistState: { [weak self] in
                guard let self else { return false }
                await self.chatViewModel.cancelAndFlushForShutdown()
                try await self.database.checkpointAndFlush()
                return true
            },
            onReleaseInferenceResources: { [weak self] in
                guard let self else { return }
                await self.resourceScheduler.releaseAllSlots()
                await self.speechArtifactManager?.releaseLoadedState()
                await MainActor.run {
                    self.loadedModels = []
                }
            },
            onStopManagedServices: { [weak self] in
                guard let self else { return [] }
                var errors: [String] = []

                // Stop dependent local proxy first so external clients cannot route new requests during runtime stop
                let stoppedProxy = await self.localProxy.stop()
                await MainActor.run {
                    self.proxyState = stoppedProxy
                }

                // Stop Synora-owned runtimes (external attach-only runtimes are untouched)
                let llamaState = await self.llamaCppRuntimeManager.currentState()
                if llamaState.ownership == .managedBySynora {
                    do {
                        let st = try await self.llamaCppRuntimeManager.stop()
                        await MainActor.run { self.llamaCppState = st }
                    } catch {
                        errors.append("llama.cpp stop error: \(error.localizedDescription)")
                    }
                }

                let mlxCurrent = await self.mlxRuntimeManager.currentState()
                if mlxCurrent.ownership == .managedBySynora {
                    do {
                        let st = try await self.mlxRuntimeManager.stop()
                        await MainActor.run { self.mlxState = st }
                    } catch {
                        errors.append("MLX stop error: \(error.localizedDescription)")
                    }
                }

                let ollamaCurrent = await self.runtimeManager.currentState()
                if ollamaCurrent.ownership == .managedBySynora {
                    await self.runtimeManager.handleApplicationWillTerminate()
                    let st = await self.runtimeManager.currentState()
                    await MainActor.run { self.runtimeState = st }
                }

                return errors
            },
            onReleaseNativeResources: { [weak self] isAppQuit in
                guard let self else { return }
                await MainActor.run {
                    self.audioCaptureService.cancelRecording()
                    if isAppQuit {
                        self.monitorLoopTask?.cancel()
                        self.monitorLoopTask = nil
                    }
                }
                await self.speechSynthesisService.stop()
            },
            onVerifyOwnedPortsClosed: { [weak self] in
                guard let self else { return [] }
                var remainingPorts: [Int] = []
                if let proxyPort = await self.localProxy.listeningPortIfActive() {
                    remainingPorts.append(proxyPort)
                }
                if let ollamaPort = await self.runtimeManager.managedListeningPortIfOwned(),
                   self.processLauncher.isPortListening(host: "127.0.0.1", port: ollamaPort) {
                    remainingPorts.append(ollamaPort)
                }
                if let llamaPort = await self.llamaCppRuntimeManager.managedListeningPortIfOwned(),
                   self.processLauncher.isPortListening(host: "127.0.0.1", port: llamaPort) {
                    remainingPorts.append(llamaPort)
                }
                if let mlxPort = await self.mlxRuntimeManager.managedListeningPortIfOwned(),
                   self.processLauncher.isPortListening(host: "127.0.0.1", port: mlxPort) {
                    remainingPorts.append(mlxPort)
                }
                return remainingPorts
            },
            onStageChanged: { [weak self] stage in
                await MainActor.run {
                    guard let self else { return }
                    self.shutdownStageMessage = stage.userFacingStatus
                }
            }
        )
    }

    // MARK: - Provider Registry Management

    public func rebuildProviderRegistry() async {
        let existing = await providerRegistry.allInferenceProviders()
        for p in existing {
            await providerRegistry.unregister(providerID: p.providerID)
        }

        await providerRegistry.register(inference: ollamaProvider, catalog: ollamaProvider)

        for cfg in providerConfigs where cfg.id != .ollama {
            let hasKey = await credentialStore.hasAPIKey(for: cfg.id)
            providerKeyPresence[cfg.id] = hasKey
            guard cfg.isEnabled else { continue }

            switch cfg.kind {
            case .ollama:
                break
            case .llamaCpp, .mlx, .openAI, .openRouter, .openAICompatible:
                let adapter = OpenAICompatibleProvider(
                    configuration: cfg,
                    credentialStore: credentialStore,
                    httpClient: httpClient,
                    logger: logStore
                )
                await providerRegistry.register(inference: adapter, catalog: adapter)
            case .anthropic:
                let adapter = AnthropicProvider(
                    configuration: cfg,
                    credentialStore: credentialStore,
                    httpClient: httpClient,
                    logger: logStore
                )
                await providerRegistry.register(inference: adapter, catalog: adapter)
            case .gemini:
                let adapter = GeminiProvider(
                    configuration: cfg,
                    credentialStore: credentialStore,
                    httpClient: httpClient,
                    logger: logStore
                )
                await providerRegistry.register(inference: adapter, catalog: adapter)
            }
        }
    }

    public func saveProviderConfiguration(_ config: ProviderConfiguration) async {
        if let idx = providerConfigs.firstIndex(where: { $0.id == config.id }) {
            providerConfigs[idx] = config
        } else {
            providerConfigs.append(config)
        }
        preferences.providerConfigurations = providerConfigs
        await rebuildProviderRegistry()
        await refreshCatalogAndProviders()
    }

    public func deleteCustomProvider(_ providerID: ProviderID) async {
        providerConfigs.removeAll { $0.id == providerID }
        preferences.providerConfigurations = providerConfigs
        try? await credentialStore.deleteAPIKey(for: providerID)
        providerKeyPresence[providerID] = false
        await rebuildProviderRegistry()
        await refreshCatalogAndProviders()
    }

    /// Installs (activates) a cloud or custom provider into the workspace and optionally saves its Keychain API key.
    public func installCloudProvider(_ config: ProviderConfiguration, apiKey: String? = nil) async throws {
        var updated = config
        updated.isEnabled = true
        if let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            try await credentialStore.saveAPIKey(key, for: updated.id)
            providerKeyPresence[updated.id] = true
            await logStore.log(.info, category: .security, "Stored API credential in macOS Keychain for provider '\(updated.id.rawValue)'.")
        }
        await saveProviderConfiguration(updated)
        await logStore.log(.info, category: .app, "Installed provider '\(updated.displayName)' into workspace.")
    }

    /// Uninstalls a cloud or custom provider from the active workspace and optionally removes its stored Keychain key.
    public func uninstallCloudProvider(_ providerID: ProviderID, removeKeychainCredential: Bool = true) async {
        if removeKeychainCredential {
            try? await credentialStore.deleteAPIKey(for: providerID)
            providerKeyPresence[providerID] = false
            await logStore.log(.info, category: .security, "Removed API credential from macOS Keychain for provider '\(providerID.rawValue)'.")
        }
        if let idx = providerConfigs.firstIndex(where: { $0.id == providerID }) {
            if providerConfigs[idx].kind == .openAICompatible {
                providerConfigs.remove(at: idx)
            } else {
                providerConfigs[idx].isEnabled = false
            }
            preferences.providerConfigurations = providerConfigs
        }
        await rebuildProviderRegistry()
        await refreshCatalogAndProviders()
        await logStore.log(.info, category: .app, "Uninstalled provider '\(providerID.rawValue)' from workspace.")
    }

    /// Installs native Ollama via Homebrew (`brew install ollama`) after explicit user confirmation.
    public func installOllamaViaHomebrew() async {
        guard !isOllamaInstallerBusy else { return }
        lastErrorBanner = nil
        isOllamaInstallerBusy = true
        ollamaInstallerStatus = "Installing Ollama via Homebrew…"
        ollamaInstallerLogs = []

        do {
            try await ollamaInstaller.installViaHomebrew { [weak self] line in
                Task { @MainActor in
                    guard let self else { return }
                    self.ollamaInstallerLogs.append(line)
                    if self.ollamaInstallerLogs.count > 40 {
                        self.ollamaInstallerLogs.removeFirst(self.ollamaInstallerLogs.count - 40)
                    }
                    self.ollamaInstallerStatus = line
                }
            }
            ollamaInstallerStatus = "Ollama installed successfully."
            await refreshRuntimeStatus()
            await refreshCatalogAndProviders()
        } catch {
            lastErrorBanner = error.localizedDescription
            ollamaInstallerStatus = nil
        }

        isOllamaInstallerBusy = false
        await refreshLogs()
    }

    /// Uninstalls Homebrew-managed Ollama after stopping any Synora-managed server.
    /// Never silently terminates externally managed Ollama servers.
    public func uninstallOllamaViaHomebrew() async {
        guard !isOllamaInstallerBusy else { return }
        lastErrorBanner = nil
        isOllamaInstallerBusy = true
        ollamaInstallerStatus = "Uninstalling Ollama via Homebrew…"
        ollamaInstallerLogs = []

        do {
            if runtimeState.ownership == .managedBySynora {
                ollamaInstallerStatus = "Stopping Synora-managed Ollama server…"
                _ = try await runtimeManager.stop()
            }
            let currentInstall = await runtimeManager.currentInstallation()
            let currentOwnership = await runtimeManager.currentState().ownership

            try await ollamaInstaller.uninstallViaHomebrew(
                installation: currentInstall,
                ownership: currentOwnership
            ) { [weak self] line in
                Task { @MainActor in
                    guard let self else { return }
                    self.ollamaInstallerLogs.append(line)
                    if self.ollamaInstallerLogs.count > 40 {
                        self.ollamaInstallerLogs.removeFirst(self.ollamaInstallerLogs.count - 40)
                    }
                    self.ollamaInstallerStatus = line
                }
            }
            ollamaInstallerStatus = "Ollama uninstalled."
            loadedModels = []
            await refreshRuntimeStatus()
            await refreshCatalogAndProviders()
        } catch {
            lastErrorBanner = error.localizedDescription
            ollamaInstallerStatus = nil
        }

        isOllamaInstallerBusy = false
        await refreshLogs()
    }

    public func cancelOllamaInstaller() {
        Task {
            await ollamaInstaller.cancelActiveOperation()
        }
        isOllamaInstallerBusy = false
        ollamaInstallerStatus = nil
    }

    public func saveAPIKey(_ key: String, for providerID: ProviderID) async throws {
        try await credentialStore.saveAPIKey(key, for: providerID)
        providerKeyPresence[providerID] = true
        await logStore.log(.info, category: .security, "Stored API credential in macOS Keychain for provider '\(providerID.rawValue)'.")
        await rebuildProviderRegistry()
        await refreshCatalogAndProviders()
    }

    public func deleteAPIKey(for providerID: ProviderID) async throws {
        try await credentialStore.deleteAPIKey(for: providerID)
        providerKeyPresence[providerID] = false
        await logStore.log(.info, category: .security, "Deleted API credential from macOS Keychain for provider '\(providerID.rawValue)'.")
        await rebuildProviderRegistry()
        await refreshCatalogAndProviders()
    }

    // MARK: - Runtime Controls

    public func refreshRuntimeStatus() async {
        runtimeState = await runtimeManager.refreshStatus()
        runtimeInstallation = await runtimeManager.currentInstallation()
        runtimeHealth = await runtimeManager.currentHealth()
        runtimeRequiresRestart = await runtimeManager.requiresRestartForConfig()
        llamaCppState = await llamaCppRuntimeManager.refreshStatus()
        llamaCppInstallation = await llamaCppRuntimeManager.currentInstallation()
        mlxState = await mlxRuntimeManager.refreshStatus()
        mlxInstallation = await mlxRuntimeManager.currentInstallation()
        loadedModels = await modelService.refreshLoadedModels()
        await refreshLogs()
    }

    // MARK: - Additional Local Runtimes (llama.cpp & MLX)

    public func startLlamaCpp() async {
        guard !lifecyclePhase.isTerminatingOrTerminated else {
            lastErrorBanner = LifecycleRejectionError.shuttingDown(operation: "llama.cpp runtime").localizedDescription
            return
        }
        lastErrorBanner = nil
        do {
            try await llamaCppRuntimeManager.updateConfig(llamaCppConfig)
            llamaCppState = try await llamaCppRuntimeManager.start()
            await refreshManagedProcessRecords()
            await ensureLocalProviderEnabled(.llamaCpp, baseURL: llamaCppConfig.baseURLString)
        } catch {
            lastErrorBanner = error.localizedDescription
            llamaCppState = await llamaCppRuntimeManager.currentState()
        }
        await refreshLogs()
    }

    public func stopLlamaCpp() async {
        do {
            llamaCppState = try await llamaCppRuntimeManager.stop()
            await refreshCatalogAndProviders()
        } catch {
            lastErrorBanner = error.localizedDescription
        }
    }

    public func startMLX() async {
        guard !lifecyclePhase.isTerminatingOrTerminated else {
            lastErrorBanner = LifecycleRejectionError.shuttingDown(operation: "MLX runtime").localizedDescription
            return
        }
        lastErrorBanner = nil
        do {
            try await mlxRuntimeManager.updateConfig(mlxConfig)
            mlxState = try await mlxRuntimeManager.start()
            await refreshManagedProcessRecords()
            await ensureLocalProviderEnabled(.mlx, baseURL: mlxConfig.baseURLString)
        } catch {
            lastErrorBanner = error.localizedDescription
            mlxState = await mlxRuntimeManager.currentState()
        }
        await refreshLogs()
    }

    public func stopMLX() async {
        do {
            mlxState = try await mlxRuntimeManager.stop()
            await refreshCatalogAndProviders()
        } catch {
            lastErrorBanner = error.localizedDescription
        }
    }

    private func ensureLocalProviderEnabled(_ id: ProviderID, baseURL: String) async {
        if let idx = providerConfigs.firstIndex(where: { $0.id == id }) {
            providerConfigs[idx].baseURL = baseURL
            providerConfigs[idx].isEnabled = true
            preferences.providerConfigurations = providerConfigs
        }
        await rebuildProviderRegistry()
        await refreshCatalogAndProviders()
    }

    // MARK: - Local Knowledge Base (RAG) & Tools / MCP (Phase 5)

    public func refreshKnowledgeBase() async {
        kbDocuments = (try? await knowledgeBaseService.listDocuments()) ?? []
    }

    public func ingestKnowledgeFile(url: URL) async {
        lastErrorBanner = nil
        do {
            _ = try await knowledgeBaseService.ingestFile(
                at: url,
                embeddingModel: kbEmbeddingModel.isEmpty ? nil : kbEmbeddingModel
            )
            await refreshKnowledgeBase()
        } catch {
            lastErrorBanner = error.localizedDescription
        }
        await refreshLogs()
    }

    public func deleteKnowledgeDocument(id: UUID) async {
        try? await knowledgeBaseService.deleteDocument(id: id)
        await refreshKnowledgeBase()
    }

    public func refreshToolPermissionsState() async {
        allowedToolDirectories = await toolPermissionEngine.currentAllowedDirectories()
        pendingToolRequests = await toolPermissionEngine.currentPendingRequests()
        toolAuditTrail = await toolPermissionEngine.currentAuditTrail()
    }

    public func addAllowedToolDirectory(_ path: String) async {
        do {
            try await toolPermissionEngine.addAllowedReadDirectory(path)
            allowedToolDirectories = await toolPermissionEngine.currentAllowedDirectories()
            preferences.allowedToolDirectories = allowedToolDirectories
        } catch {
            lastErrorBanner = error.localizedDescription
        }
    }

    public func removeAllowedToolDirectory(_ path: String) async {
        await toolPermissionEngine.removeAllowedReadDirectory(path)
        allowedToolDirectories = await toolPermissionEngine.currentAllowedDirectories()
        preferences.allowedToolDirectories = allowedToolDirectories
    }

    public func queueBuiltInToolRequest(tool: ToolDefinition, arguments: [String: String]) async {
        _ = await toolPermissionEngine.submitRequest(
            toolName: tool.name,
            source: tool.source,
            scope: tool.scope,
            arguments: arguments
        )
        await refreshToolPermissionsState()
    }

    public func approveToolRequest(id: UUID, rememberForSession: Bool = false) async {
        do {
            _ = try await toolPermissionEngine.approveAndExecuteBuiltIn(requestID: id, rememberForSession: rememberForSession)
        } catch {
            lastErrorBanner = error.localizedDescription
        }
        await refreshToolPermissionsState()
        await refreshLogs()
    }

    public func denyToolRequest(id: UUID) async {
        await toolPermissionEngine.denyRequest(id: id)
        await refreshToolPermissionsState()
        await refreshLogs()
    }

    public func addMCPServer(_ server: MCPServerConfig) {
        mcpServers.append(server)
        preferences.mcpServers = mcpServers
    }

    public func removeMCPServer(id: String) {
        mcpServers.removeAll { $0.id == id }
        discoveredMCPTools.removeAll { $0.serverID == id }
        preferences.mcpServers = mcpServers
    }

    public func discoverMCPTools(for server: MCPServerConfig) async {
        lastErrorBanner = nil
        do {
            let tools = try await mcpClient.discoverTools(for: server)
            discoveredMCPTools.removeAll { $0.serverID == server.id }
            discoveredMCPTools.append(contentsOf: tools)
        } catch {
            lastErrorBanner = error.localizedDescription
        }
        await refreshLogs()
    }

    public func startRuntime() async {
        guard !lifecyclePhase.isTerminatingOrTerminated else {
            lastErrorBanner = LifecycleRejectionError.shuttingDown(operation: "Ollama runtime").localizedDescription
            return
        }
        lastErrorBanner = nil
        do {
            runtimeState = .starting(progress: "Starting Ollama runtime…")
            runtimeState = try await runtimeManager.start()
            runtimeInstallation = await runtimeManager.currentInstallation()
            runtimeHealth = await runtimeManager.currentHealth()
            runtimeRequiresRestart = false
            await refreshManagedProcessRecords()
            await refreshCatalogAndProviders()
        } catch {
            lastErrorBanner = error.localizedDescription
            runtimeState = await runtimeManager.currentState()
        }
        await refreshLogs()
    }

    public func stopRuntime() async {
        lastErrorBanner = nil
        do {
            runtimeState = try await runtimeManager.stop()
            runtimeHealth = await runtimeManager.checkHealth()
            loadedModels = []
            await refreshCatalogAndProviders()
        } catch {
            lastErrorBanner = error.localizedDescription
        }
        await refreshLogs()
    }

    public func restartRuntime() async {
        lastErrorBanner = nil
        do {
            runtimeState = .starting(progress: "Restarting Ollama runtime…")
            runtimeState = try await runtimeManager.restart()
            runtimeHealth = await runtimeManager.currentHealth()
            runtimeRequiresRestart = false
            await refreshCatalogAndProviders()
        } catch {
            lastErrorBanner = error.localizedDescription
        }
        await refreshLogs()
    }

    // MARK: - Catalog & Local Model Actions

    public func refreshCatalogAndProviders() async {
        let providers = await providerRegistry.allInferenceProviders()
        var statusMap: [ProviderID: ProviderConnectionStatus] = [:]

        for provider in providers {
            if localOnlyMode && provider.executionLocation == .cloud {
                statusMap[provider.providerID] = .blockedByLocalOnlyMode
            } else {
                statusMap[provider.providerID] = await provider.checkHealth()
            }
        }
        for cfg in providerConfigs where statusMap[cfg.id] == nil {
            statusMap[cfg.id] = .unconfigured
        }
        providerStatuses = statusMap

        catalogModels = await modelService.refreshCatalog(localOnlyMode: localOnlyMode)
        loadedModels = await modelService.loadedLocalModels()
        chatViewModel.updateAvailableModels(catalogModels)
        compareViewModel.updateAvailableModels(catalogModels)
        await refreshLogs()
    }

    // MARK: - Opt-In Local Proxy Controls (Phase 4)

    public func startLocalProxy() async {
        guard !lifecyclePhase.isTerminatingOrTerminated else {
            lastErrorBanner = LifecycleRejectionError.shuttingDown(operation: "local proxy").localizedDescription
            return
        }
        lastErrorBanner = nil
        do {
            try await localProxy.updateConfig(proxyConfig)
            proxyState = try await localProxy.start()
            proxyConfig.isEnabled = true
        } catch {
            lastErrorBanner = error.localizedDescription
            proxyState = await localProxy.currentState()
            proxyConfig.isEnabled = false
        }
        await refreshLogs()
    }

    public func stopLocalProxy() async {
        proxyState = await localProxy.stop()
        proxyConfig.isEnabled = false
        await refreshLogs()
    }

    // MARK: - Benchmarking (Phase 4)

    public func refreshBenchmarks() async {
        benchmarkRuns = (try? await benchmarkService.fetchRuns()) ?? []
    }

    public func startBenchmark(model: ModelDescriptor, preset: BenchmarkPromptPreset, iterations: Int) {
        guard !isRunningBenchmark else { return }
        lastErrorBanner = nil
        isRunningBenchmark = true
        benchmarkProgressText = "Preparing benchmark for \(model.displayName)…"

        activeBenchmarkTask = Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await self.benchmarkService.runBenchmark(
                    model: model,
                    preset: preset,
                    iterations: iterations,
                    localOnlyMode: self.localOnlyMode
                ) { [weak self] current, total in
                    Task { @MainActor in
                        self?.benchmarkProgressText = "Running iteration \(current) of \(total) on \(model.displayName)…"
                    }
                }
                await self.refreshBenchmarks()
                await self.refreshSessionsAndUsage()
            } catch is CancellationError {
                self.benchmarkProgressText = nil
            } catch {
                self.lastErrorBanner = error.localizedDescription
            }
            self.isRunningBenchmark = false
            self.benchmarkProgressText = nil
            self.activeBenchmarkTask = nil
        }
    }

    public func cancelBenchmark() {
        activeBenchmarkTask?.cancel()
        activeBenchmarkTask = nil
        isRunningBenchmark = false
        benchmarkProgressText = nil
    }

    public func deleteBenchmarkRun(id: UUID) async {
        try? await benchmarkService.deleteRun(id: id)
        await refreshBenchmarks()
    }

    public func clearBenchmarkRuns() async {
        try? await benchmarkService.clearAllRuns()
        await refreshBenchmarks()
    }

    // MARK: - Opt-In Remote Manifest Checks (Phase 4)

    public func checkLocalModelUpdates() async {
        guard !isCheckingManifests else { return }
        isCheckingManifests = true
        var results: [String: RemoteManifestCheckResult] = [:]
        let locals = catalogModels.filter { $0.executionLocation == .local && $0.providerKind == .ollama }
        for model in locals {
            results[model.id.modelName] = await registryCheckService.checkUpdate(
                for: model,
                localOnlyMode: localOnlyMode
            )
        }
        manifestCheckResults = results
        isCheckingManifests = false
        await refreshLogs()
    }

    public func pullLocalModel(named rawName: String) {
        guard !lifecyclePhase.isTerminatingOrTerminated else {
            lastErrorBanner = LifecycleRejectionError.shuttingDown(operation: "model download").localizedDescription
            return
        }
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        pullTasks[trimmed]?.cancel()
        activePullProgress[trimmed] = ModelDownloadProgress(modelName: trimmed, status: "Starting download…")

        let task = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.modelService.pullLocalModel(name: trimmed) { progress in
                    Task { @MainActor in
                        self.activePullProgress[trimmed] = progress
                    }
                }
                self.activePullProgress.removeValue(forKey: trimmed)
                self.pullTasks.removeValue(forKey: trimmed)
                await self.refreshCatalogAndProviders()
            } catch let err as InferenceError where err == .cancelled {
                self.activePullProgress.removeValue(forKey: trimmed)
                self.pullTasks.removeValue(forKey: trimmed)
            } catch {
                self.activePullProgress.removeValue(forKey: trimmed)
                self.pullTasks.removeValue(forKey: trimmed)
                self.lastErrorBanner = error.localizedDescription
            }
            await self.refreshLogs()
        }
        pullTasks[trimmed] = task
    }

    public func cancelPull(for modelName: String) {
        pullTasks[modelName]?.cancel()
        pullTasks.removeValue(forKey: modelName)
        activePullProgress.removeValue(forKey: modelName)
    }

    public func refreshSingleModel(named modelName: String) async -> ModelRefreshOutcome {
        let activeNames = await sessionTracker.activeModelNames()
        activePullProgress[modelName] = ModelDownloadProgress(modelName: modelName, status: "Refreshing digest…")
        let outcome = await modelService.refreshLocalModel(name: modelName, activeModelNames: activeNames) { [weak self] progress in
            Task { @MainActor in
                self?.activePullProgress[modelName] = progress
            }
        }
        activePullProgress.removeValue(forKey: modelName)
        await refreshCatalogAndProviders()
        return outcome
    }

    public func batchRefreshEligibleModels() async -> [String: ModelRefreshOutcome] {
        let activeNames = await sessionTracker.activeModelNames()
        let results = await modelService.batchRefreshEligibleModels(
            models: catalogModels,
            activeModelNames: activeNames
        ) { [weak self] name, progress in
            Task { @MainActor in
                self?.activePullProgress[name] = progress
            }
        }
        for key in results.keys {
            activePullProgress.removeValue(forKey: key)
        }
        await refreshCatalogAndProviders()
        return results
    }

    public func loadLocalModel(_ name: String) async {
        do {
            try await modelService.loadLocalModel(name: name, keepAlive: runtimeConfig.defaultKeepAlive)
            loadedModels = await modelService.loadedLocalModels()
            await refreshCatalogAndProviders()
        } catch {
            lastErrorBanner = error.localizedDescription
        }
    }

    public func unloadLocalModel(_ name: String) async {
        do {
            try await modelService.unloadLocalModel(name: name)
            loadedModels = await modelService.loadedLocalModels()
            await refreshCatalogAndProviders()
        } catch {
            lastErrorBanner = error.localizedDescription
        }
    }

    public func deleteLocalModel(_ name: String) async {
        do {
            try await modelService.deleteLocalModel(name: name)
            await refreshCatalogAndProviders()
        } catch {
            lastErrorBanner = error.localizedDescription
        }
    }

    // MARK: - Resource Monitoring & Sessions & Usage

    public func sampleResourcesNow() async {
        let snap = await resourceMonitor.sampleNow()
        latestResourceSnapshot = snap
        resourceHistory = await resourceMonitor.recentHistory()

        let activeModelNames = await sessionTracker.activeModelNames()
        let action = policyEngine.evaluate(
            snapshot: snap,
            policy: resourcePolicy,
            loadedModels: loadedModels,
            activeInferenceModels: activeModelNames
        )

        switch action {
        case .none:
            resourceWarningBanner = nil
        case .warnHighMemoryPressure(let message):
            resourceWarningBanner = message
        case .unloadIdleModels(let names, let reason):
            resourceWarningBanner = "Auto-unloading idle model(s) (\(names.joined(separator: ", "))): \(reason)"
            await logStore.log(.warning, category: .resources, "Resource policy unloading idle models \(names.joined(separator: ", ")): \(reason)")
            for name in names {
                try? await modelService.unloadLocalModel(name: name)
            }
            loadedModels = await modelService.loadedLocalModels()
        }
    }

    public func refreshSessionsAndUsage() async {
        activeSessions = await sessionTracker.activeSessions()
        historicalSessions = await sessionTracker.historicalSessions()
        await refreshUsage()
        await refreshLogs()
    }

    public func refreshUsage() async {
        let records = (try? await usageService.fetchRecords()) ?? []
        usageRecords = records
        multimodalUsageRecords = (try? await usageService.fetchMultimodalRecords()) ?? []
        usageSummary = await usageService.summarize(
            records: records,
            monthlyBudgetWarningUSD: monthlyBudgetWarningUSD
        )
    }

    // MARK: - Multimodal Speech Artifacts & Active STT Resolver

    public func activeSpeechRecognitionProvider() -> any SpeechRecognitionProvider {
        switch selectedSpeechProviderID {
        case .whisperCpp:
            return whisperCppSpeechProvider ?? appleSpeechProvider
        case .openAI:
            return openAISpeechProvider
        default:
            return appleSpeechProvider
        }
    }

    public func currentSpeechOptions() -> SpeechRecognitionOptions {
        SpeechRecognitionOptions(
            modelID: selectedSpeechModelID,
            languageCode: selectedSpeechLanguage
        )
    }

    public func refreshSpeechArtifacts() async {
        if let mgr = speechArtifactManager {
            installedSpeechArtifacts = await mgr.listInstalled()
        }
    }

    public func downloadSpeechArtifact(id: String) {
        guard !lifecyclePhase.isTerminatingOrTerminated else {
            lastErrorBanner = LifecycleRejectionError.shuttingDown(operation: "speech model download").localizedDescription
            return
        }
        guard let mgr = speechArtifactManager else { return }
        activeArtifactDownloads[id] = ModelDownloadProgress(modelName: id, status: "Starting download…")
        Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await mgr.download(artifactID: id) { [weak self] progress in
                    Task { @MainActor in
                        self?.activeArtifactDownloads[id] = progress
                    }
                }
                self.activeArtifactDownloads.removeValue(forKey: id)
                await self.refreshSpeechArtifacts()
            } catch let err as ArtifactManagerError where err == .cancelled {
                self.activeArtifactDownloads.removeValue(forKey: id)
            } catch {
                self.activeArtifactDownloads.removeValue(forKey: id)
                self.lastErrorBanner = error.localizedDescription
            }
            await self.refreshLogs()
        }
    }

    public func cancelSpeechArtifactDownload(id: String) {
        Task {
            await speechArtifactManager?.cancelDownload(artifactID: id)
            activeArtifactDownloads.removeValue(forKey: id)
        }
    }

    public func deleteSpeechArtifact(id: String) async {
        do {
            try await speechArtifactManager?.delete(artifactID: id)
            await refreshSpeechArtifacts()
        } catch {
            lastErrorBanner = error.localizedDescription
        }
    }

    public func refreshLogs() async {
        logs = await logStore.entries()
    }

    public func applyResourceProfile(_ preset: ResourceProfilePreset) {
        switch preset {
        case .conservative16GB:
            resourcePolicy = .conservative16GB
            runtimeConfig.maxLoadedModels = 1
            runtimeConfig.numParallel = 1
            runtimeConfig.defaultContextLength = 4096
            runtimeConfig.defaultKeepAlive = "60s"
        case .balanced:
            resourcePolicy = .balanced
            runtimeConfig.maxLoadedModels = 2
            runtimeConfig.numParallel = 2
            runtimeConfig.defaultContextLength = 8192
            runtimeConfig.defaultKeepAlive = "5m"
        case .custom:
            resourcePolicy.preset = .custom
        }
    }

    private func startAdaptiveMonitoringLoop() {
        monitorLoopTask?.cancel()
        monitorLoopTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                let intervalSeconds: Int
                if !self.isAppActive {
                    intervalSeconds = 15
                } else if self.selectedDestination == .resources || self.selectedDestination == .overview {
                    intervalSeconds = 2
                } else {
                    intervalSeconds = 5
                }
                try? await Task.sleep(for: .seconds(intervalSeconds))
                guard !Task.isCancelled else { break }
                await self.sampleResourcesNow()
                if self.runtimeState.isRunning {
                    self.loadedModels = await self.modelService.refreshLoadedModels()
                }
                self.activeSessions = await self.sessionTracker.activeSessions()
            }
        }
    }
}
