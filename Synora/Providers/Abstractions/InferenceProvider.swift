import Foundation

/// Provider-agnostic inference contract (ADR-0003 & ADR-0004).
/// Cloud providers implement ONLY inference & catalog protocols, never `RuntimeManager`.
public protocol InferenceProvider: Sendable {
    var providerID: ProviderID { get }
    var kind: ProviderKind { get }
    var displayName: String { get }
    var executionLocation: ExecutionLocation { get }
    var capabilities: ProviderCapabilities { get }

    func checkHealth() async -> ProviderConnectionStatus
    func stream(request: InferenceRequest) -> AsyncThrowingStream<InferenceEvent, Error>
}

/// Separate capability protocol for discovering available models from a provider.
public protocol ModelCatalogProvider: Sendable {
    var providerID: ProviderID { get }
    func fetchModels() async throws -> [ModelDescriptor]
}

/// Thread-safe registry of active inference and catalog providers.
public actor ProviderRegistry {
    private var inferenceProviders: [ProviderID: any InferenceProvider] = [:]
    private var catalogProviders: [ProviderID: any ModelCatalogProvider] = [:]

    public init() {}

    public func register(
        inference: any InferenceProvider,
        catalog: (any ModelCatalogProvider)? = nil
    ) {
        inferenceProviders[inference.providerID] = inference
        if let catalog {
            catalogProviders[catalog.providerID] = catalog
        } else if let asCatalog = inference as? any ModelCatalogProvider {
            catalogProviders[inference.providerID] = asCatalog
        }
    }

    public func unregister(providerID: ProviderID) {
        inferenceProviders.removeValue(forKey: providerID)
        catalogProviders.removeValue(forKey: providerID)
    }

    public func provider(for id: ProviderID) -> (any InferenceProvider)? {
        inferenceProviders[id]
    }

    public func allInferenceProviders() -> [any InferenceProvider] {
        Array(inferenceProviders.values).sorted { lhs, rhs in
            if lhs.executionLocation != rhs.executionLocation {
                return lhs.executionLocation == .local
            }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    public func allCatalogProviders() -> [any ModelCatalogProvider] {
        Array(catalogProviders.values)
    }
}
