import Foundation

/// Lightweight typed `UserDefaults` store for non-secret user preferences.
/// API keys are NEVER stored here (always stored in `CredentialStore` / Keychain).
public final class PreferencesStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private enum Keys {
        static let localOnlyMode = "synora.privacy.localOnlyMode"
        static let runtimeConfig = "synora.runtime.ollamaConfig"
        static let resourcePolicy = "synora.resources.policy"
        static let providerConfigs = "synora.providers.configurations"
        static let favoriteModelKeys = "synora.models.favorites"
        static let recentModelKeys = "synora.models.recents"
        static let defaultModelKey = "synora.models.default"
        static let monthlyBudgetWarningUSD = "synora.usage.monthlyBudgetWarningUSD"
        static let customPresets = "synora.generation.customPresets"
        static let showInferenceInspector = "synora.chat.showInspector"
        static let expandedNavigationGroups = "synora.sidebar.expandedGroups"
        static let optInAutoRouting = "synora.routing.optInAuto"
        static let localProxyConfig = "synora.proxy.localConfig"
        static let allowRemoteManifestChecks = "synora.models.allowRemoteManifestChecks"
        static let llamaCppConfig = "synora.runtime.llamaCppConfig"
        static let mlxConfig = "synora.runtime.mlxConfig"
        static let mcpServers = "synora.tools.mcpServers"
        static let allowedToolDirs = "synora.tools.allowedDirectories"
        static let kbEmbeddingModel = "synora.kb.embeddingModel"
        static let speechProviderID = "synora.speech.providerID"
        static let speechModelID = "synora.speech.modelID"
        static let speechLanguage = "synora.speech.language"
        static let speechSynthesisOptions = "synora.speech.synthesisOptions"
        static let imageProcessingOptions = "synora.vision.imageOptions"
        static let autoSendDictation = "synora.speech.autoSendDictation"
        static let vadConfig = "synora.speech.vadConfig"
        static let multimodalSchedulerPolicy = "synora.resources.multimodalPolicy"
    }

    public var localOnlyMode: Bool {
        get { defaults.bool(forKey: Keys.localOnlyMode) }
        set { defaults.set(newValue, forKey: Keys.localOnlyMode) }
    }

    public var showInferenceInspector: Bool {
        get {
            if defaults.object(forKey: Keys.showInferenceInspector) == nil {
                return true
            }
            return defaults.bool(forKey: Keys.showInferenceInspector)
        }
        set { defaults.set(newValue, forKey: Keys.showInferenceInspector) }
    }

    /// Nil until the user opens or closes a sidebar group.
    public var expandedNavigationGroups: [String]? {
        get { defaults.stringArray(forKey: Keys.expandedNavigationGroups) }
        set { defaults.set(newValue, forKey: Keys.expandedNavigationGroups) }
    }

    public var optInAutoRouting: Bool {
        get { defaults.bool(forKey: Keys.optInAutoRouting) }
        set { defaults.set(newValue, forKey: Keys.optInAutoRouting) }
    }

    public var localProxyConfig: LocalProxyConfig {
        get { decode(LocalProxyConfig.self, forKey: Keys.localProxyConfig) ?? LocalProxyConfig() }
        set { encode(newValue, forKey: Keys.localProxyConfig) }
    }

    public var allowRemoteManifestChecks: Bool {
        get { defaults.bool(forKey: Keys.allowRemoteManifestChecks) }
        set { defaults.set(newValue, forKey: Keys.allowRemoteManifestChecks) }
    }

    public var llamaCppConfig: LocalOpenAIRuntimeConfig {
        get { decode(LocalOpenAIRuntimeConfig.self, forKey: Keys.llamaCppConfig) ?? LocalOpenAIRuntimeConfig(kind: .llamaCpp) }
        set { encode(newValue, forKey: Keys.llamaCppConfig) }
    }

    public var mlxConfig: LocalOpenAIRuntimeConfig {
        get { decode(LocalOpenAIRuntimeConfig.self, forKey: Keys.mlxConfig) ?? LocalOpenAIRuntimeConfig(kind: .mlx) }
        set { encode(newValue, forKey: Keys.mlxConfig) }
    }

    public var mcpServers: [MCPServerConfig] {
        get { decode([MCPServerConfig].self, forKey: Keys.mcpServers) ?? [] }
        set { encode(newValue, forKey: Keys.mcpServers) }
    }

    public var allowedToolDirectories: [String] {
        get { defaults.stringArray(forKey: Keys.allowedToolDirs) ?? [] }
        set { defaults.set(newValue, forKey: Keys.allowedToolDirs) }
    }

    public var kbEmbeddingModel: String {
        get { defaults.string(forKey: Keys.kbEmbeddingModel) ?? "" }
        set { defaults.set(newValue, forKey: Keys.kbEmbeddingModel) }
    }

    public var selectedSpeechProviderID: ProviderID {
        get { defaults.string(forKey: Keys.speechProviderID).map { ProviderID($0) } ?? .appleSpeech }
        set { defaults.set(newValue.rawValue, forKey: Keys.speechProviderID) }
    }

    public var selectedSpeechModelID: String {
        get { defaults.string(forKey: Keys.speechModelID) ?? "apple-on-device" }
        set { defaults.set(newValue, forKey: Keys.speechModelID) }
    }

    public var selectedSpeechLanguage: String {
        get { defaults.string(forKey: Keys.speechLanguage) ?? "auto" }
        set { defaults.set(newValue, forKey: Keys.speechLanguage) }
    }

    public var autoSendDictation: Bool {
        get { defaults.bool(forKey: Keys.autoSendDictation) }
        set { defaults.set(newValue, forKey: Keys.autoSendDictation) }
    }

    public var speechSynthesisOptions: SpeechSynthesisOptions {
        get { decode(SpeechSynthesisOptions.self, forKey: Keys.speechSynthesisOptions) ?? SpeechSynthesisOptions() }
        set { encode(newValue, forKey: Keys.speechSynthesisOptions) }
    }

    public var imageProcessingOptions: ImageProcessingOptions {
        get { decode(ImageProcessingOptions.self, forKey: Keys.imageProcessingOptions) ?? ImageProcessingOptions() }
        set { encode(newValue, forKey: Keys.imageProcessingOptions) }
    }

    public var vadConfig: VADConfig {
        get { decode(VADConfig.self, forKey: Keys.vadConfig) ?? VADConfig() }
        set { encode(newValue, forKey: Keys.vadConfig) }
    }

    public var multimodalSchedulerPolicy: MultimodalSchedulerPolicy {
        get { decode(MultimodalSchedulerPolicy.self, forKey: Keys.multimodalSchedulerPolicy) ?? .conservative16GB }
        set { encode(newValue, forKey: Keys.multimodalSchedulerPolicy) }
    }

    public var ollamaRuntimeConfig: OllamaRuntimeConfig {
        get { decode(OllamaRuntimeConfig.self, forKey: Keys.runtimeConfig) ?? OllamaRuntimeConfig() }
        set { encode(newValue, forKey: Keys.runtimeConfig) }
    }

    public var resourcePolicy: ResourcePolicyConfig {
        get { decode(ResourcePolicyConfig.self, forKey: Keys.resourcePolicy) ?? .conservative16GB }
        set { encode(newValue, forKey: Keys.resourcePolicy) }
    }

    public var providerConfigurations: [ProviderConfiguration] {
        get { decode([ProviderConfiguration].self, forKey: Keys.providerConfigs) ?? ProviderConfiguration.defaults }
        set { encode(newValue, forKey: Keys.providerConfigs) }
    }

    public var favoriteModelKeys: [String] {
        get { defaults.stringArray(forKey: Keys.favoriteModelKeys) ?? [] }
        set { defaults.set(newValue, forKey: Keys.favoriteModelKeys) }
    }

    public var recentModelKeys: [String] {
        get { defaults.stringArray(forKey: Keys.recentModelKeys) ?? [] }
        set { defaults.set(Array(newValue.prefix(15)), forKey: Keys.recentModelKeys) }
    }

    public var defaultModelKey: String? {
        get { defaults.string(forKey: Keys.defaultModelKey) }
        set { defaults.set(newValue, forKey: Keys.defaultModelKey) }
    }

    public var monthlyBudgetWarningUSD: Decimal? {
        get {
            guard let str = defaults.string(forKey: Keys.monthlyBudgetWarningUSD) else { return nil }
            return Decimal(string: str)
        }
        set {
            defaults.set(newValue.map { "\($0)" }, forKey: Keys.monthlyBudgetWarningUSD)
        }
    }

    public var customPresets: [GenerationPreset] {
        get { decode([GenerationPreset].self, forKey: Keys.customPresets) ?? [] }
        set { encode(newValue, forKey: Keys.customPresets) }
    }

    public func toggleFavorite(_ modelID: ModelID) -> [String] {
        var current = favoriteModelKeys
        if let idx = current.firstIndex(of: modelID.canonicalKey) {
            current.remove(at: idx)
        } else {
            current.append(modelID.canonicalKey)
        }
        favoriteModelKeys = current
        return current
    }

    public func recordRecentModel(_ modelID: ModelID) {
        var current = recentModelKeys.filter { $0 != modelID.canonicalKey }
        current.insert(modelID.canonicalKey, at: 0)
        recentModelKeys = current
    }

    private func encode<T: Encodable>(_ value: T, forKey key: String) {
        if let data = try? encoder.encode(value) {
            defaults.set(data, forKey: key)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? decoder.decode(type, from: data)
    }
}
