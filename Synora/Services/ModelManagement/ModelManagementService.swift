import Foundation

/// Coordinates unified model catalog aggregation and local Ollama model lifecycle operations
/// (list installed, list loaded, inspect details, pull with progress/cancel, refresh with digest diff, load/unload, delete).
public actor ModelManagementService {
    private let ollamaProvider: OllamaProvider
    private let providerRegistry: ProviderRegistry
    private let logger: LogStore

    private var cachedModels: [ModelDescriptor] = []
    private var cachedLoadedModels: [LoadedModelInfo] = []
    private var lastRefreshTimestamps: [String: Date] = [:]
    private var activePullTasks: [String: Task<Void, Never>] = [:]

    public init(
        ollamaProvider: OllamaProvider,
        providerRegistry: ProviderRegistry,
        logger: LogStore
    ) {
        self.ollamaProvider = ollamaProvider
        self.providerRegistry = providerRegistry
        self.logger = logger
    }

    public func allModels() -> [ModelDescriptor] { cachedModels }
    public func loadedLocalModels() -> [LoadedModelInfo] { cachedLoadedModels }

    /// Refreshes local + cloud model catalog, strictly blocking cloud catalog requests in Local-Only Mode.
    public func refreshCatalog(localOnlyMode: Bool) async -> [ModelDescriptor] {
        var aggregated: [ModelDescriptor] = []

        // Refresh loaded local models first
        if let loaded = try? await ollamaProvider.fetchLoadedModels() {
            cachedLoadedModels = loaded
        } else {
            cachedLoadedModels = []
        }

        let providers = await providerRegistry.allInferenceProviders()
        let catalogProviders = await providerRegistry.allCatalogProviders()
        let locationByID = Dictionary(uniqueKeysWithValues: providers.map { ($0.providerID, $0.executionLocation) })

        for catalog in catalogProviders {
            let location = locationByID[catalog.providerID] ?? .cloud
            if localOnlyMode && location == .cloud {
                continue
            }
            do {
                var models = try await catalog.fetchModels()
                for idx in models.indices {
                    if let refreshed = lastRefreshTimestamps[models[idx].id.canonicalKey] {
                        models[idx].lastRefreshedAt = refreshed
                    }
                }
                aggregated.append(contentsOf: models)
            } catch {
                await logger.log(.debug, category: .models, "Model discovery skipped/failed for \(catalog.providerID.rawValue): \(error.localizedDescription)")
            }
        }

        cachedModels = aggregated
        return aggregated
    }

    public func refreshLoadedModels() async -> [LoadedModelInfo] {
        if let loaded = try? await ollamaProvider.fetchLoadedModels() {
            cachedLoadedModels = loaded
        }
        return cachedLoadedModels
    }

    public func inspectLocalModel(name: String) async throws -> OllamaShowResponse {
        try await ollamaProvider.showModelDetails(name: name)
    }

    public func loadLocalModel(name: String, keepAlive: String = "5m") async throws {
        await logger.log(.info, category: .models, "Loading local model '\(name)' (keep_alive=\(keepAlive))")
        try await ollamaProvider.setModelLoaded(name: name, keepAlive: .string(keepAlive))
        _ = await refreshLoadedModels()
    }

    public func unloadLocalModel(name: String) async throws {
        await logger.log(.info, category: .models, "Unloading local model '\(name)'")
        try await ollamaProvider.setModelLoaded(name: name, keepAlive: .number(0))
        _ = await refreshLoadedModels()
    }

    public func deleteLocalModel(name: String) async throws {
        await logger.log(.info, category: .models, "Deleting local model '\(name)' via Ollama API")
        try await ollamaProvider.deleteModel(name: name)
        cachedModels.removeAll { $0.id.providerID == ollamaProvider.providerID && $0.id.modelName == name }
        cachedLoadedModels.removeAll { $0.name == name }
    }

    /// Streams real download progress from Ollama `POST /api/pull` with cancellation support.
    public func pullLocalModel(
        name: String,
        onProgress: @escaping @Sendable (ModelDownloadProgress) -> Void
    ) async throws {
        let valid = try InputValidator.validateModelName(name)
        await logger.log(.info, category: .models, "Pulling local model '\(valid)'")
        let stream = ollamaProvider.pullModel(name: valid)
        for try await update in stream {
            try Task.checkCancellation()
            onProgress(update)
        }
        lastRefreshTimestamps[ModelID(providerID: ollamaProvider.providerID, modelName: valid).canonicalKey] = Date()
        await logger.log(.info, category: .models, "Finished pulling '\(valid)'")
    }

    /// Refreshes a single installed Ollama model by comparing pre-refresh and post-refresh digests (ADR-0007).
    /// Does not claim update availability prior to refresh and never fabricates rollback support.
    public func refreshLocalModel(
        name: String,
        activeModelNames: Set<String> = [],
        onProgress: @escaping @Sendable (ModelDownloadProgress) -> Void = { _ in }
    ) async -> ModelRefreshOutcome {
        if activeModelNames.contains(name) {
            return .skipped(reason: "Model is currently in active inference.")
        }
        do {
            let beforeTags = try await ollamaProvider.fetchInstalledTags()
            let beforeDigest = beforeTags.first(where: { $0.name == name })?.digest

            try await pullLocalModel(name: name, onProgress: onProgress)

            let afterTags = try await ollamaProvider.fetchInstalledTags()
            let afterDigest = afterTags.first(where: { $0.name == name })?.digest

            if let beforeDigest, let afterDigest, beforeDigest == afterDigest {
                return .upToDate(digest: afterDigest)
            }
            return .updated(previousDigest: beforeDigest, newDigest: afterDigest)
        } catch let err as InferenceError where err == .cancelled {
            return .skipped(reason: "Cancelled by user.")
        } catch {
            return .failed(message: error.localizedDescription)
        }
    }

    /// Refreshes eligible non-custom local models in sequence, excluding custom/local-only models and active models (ADR-0007).
    public func batchRefreshEligibleModels(
        models: [ModelDescriptor],
        activeModelNames: Set<String>,
        onProgress: @escaping @Sendable (String, ModelDownloadProgress) -> Void = { _, _ in }
    ) async -> [String: ModelRefreshOutcome] {
        var results: [String: ModelRefreshOutcome] = [:]
        let localModels = models.filter { $0.providerKind == .ollama && $0.executionLocation == .local }

        for model in localModels {
            if model.isCustomLocalModel {
                results[model.id.modelName] = .skipped(reason: "Custom/local-only model excluded from batch refresh.")
                continue
            }
            if activeModelNames.contains(model.id.modelName) {
                results[model.id.modelName] = .skipped(reason: "Active inference in progress.")
                continue
            }
            let outcome = await refreshLocalModel(
                name: model.id.modelName,
                activeModelNames: activeModelNames
            ) { progress in
                onProgress(model.id.modelName, progress)
            }
            results[model.id.modelName] = outcome
        }
        return results
    }
}
