import Foundation

/// Honest result of a metadata-only remote OCI manifest check (ADR-0007 & ADR-0024).
/// Never fabricates "update available" when digest comparison is inconclusive or offline.
public enum RemoteManifestCheckResult: Equatable, Sendable {
    case upToDate(digest: String)
    case updateAvailable(localDigest: String, remoteDigest: String)
    case skippedCustomModel
    case blockedByLocalOnlyMode
    case indeterminate(reason: String)

    public var label: String {
        switch self {
        case .upToDate: "Up to Date"
        case .updateAvailable: "Update Available"
        case .skippedCustomModel: "Custom Model"
        case .blockedByLocalOnlyMode: "Blocked (Local-Only)"
        case .indeterminate: "Check Unavailable"
        }
    }
}

/// Opt-in, zero-weight-download OCI manifest digest checker against `registry.ollama.ai`.
/// Performs only lightweight `HEAD` manifest metadata requests; NEVER downloads model blobs.
public actor OllamaRegistryCheckService {
    public static let defaultRegistryHost = "https://registry.ollama.ai"

    private let httpClient: any HTTPClientProtocol
    private let registryBaseURL: URL
    private let logger: LogStore

    public init(
        httpClient: any HTTPClientProtocol,
        registryBaseURL: URL = URL(string: defaultRegistryHost)!,
        logger: LogStore
    ) {
        self.httpClient = httpClient
        self.registryBaseURL = registryBaseURL
        self.logger = logger
    }

    /// Parses an Ollama model reference into OCI repository path and tag.
    /// Examples: `"llama3.2:3b"` -> `("library/llama3.2", "3b")`, `"mistral"` -> `("library/mistral", "latest")`, `"user/repo:v2"` -> `("user/repo", "v2")`.
    public nonisolated static func parseRepositoryAndTag(from modelName: String) -> (repository: String, tag: String)? {
        let trimmed = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("..") else { return nil }
        let parts = trimmed.split(separator: ":", maxSplits: 1).map(String.init)
        let namePart = parts[0]
        let tagPart = parts.count == 2 && !parts[1].isEmpty ? parts[1] : "latest"
        guard !namePart.isEmpty else { return nil }
        let repo = namePart.contains("/") ? namePart : "library/\(namePart)"
        return (repo, tagPart)
    }

    public func checkUpdate(
        for model: ModelDescriptor,
        localOnlyMode: Bool
    ) async -> RemoteManifestCheckResult {
        if localOnlyMode {
            return .blockedByLocalOnlyMode
        }
        if model.isCustomLocalModel {
            return .skippedCustomModel
        }
        guard let localRaw = model.digest, !localRaw.isEmpty else {
            return .indeterminate(reason: "Local model digest is unavailable.")
        }
        guard let parsed = Self.parseRepositoryAndTag(from: model.id.modelName) else {
            return .indeterminate(reason: "Unsupported model tag syntax.")
        }

        let url = registryBaseURL
            .appendingPathComponent("v2")
            .appendingPathComponent(parsed.repository)
            .appendingPathComponent("manifests")
            .appendingPathComponent(parsed.tag)

        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 8
        req.setValue("application/vnd.docker.distribution.manifest.v2+json", forHTTPHeaderField: "Accept")

        do {
            let response = try await httpClient.data(for: req)
            guard (200...299).contains(response.statusCode) else {
                return .indeterminate(reason: "Registry returned HTTP \(response.statusCode).")
            }
            guard let remoteRaw = response.headers["docker-content-digest"], !remoteRaw.isEmpty else {
                return .indeterminate(reason: "Registry did not supply Docker-Content-Digest header.")
            }

            let localNorm = Self.normalizeDigest(localRaw)
            let remoteNorm = Self.normalizeDigest(remoteRaw)

            if localNorm == remoteNorm {
                return .upToDate(digest: remoteNorm)
            } else {
                return .updateAvailable(localDigest: localNorm, remoteDigest: remoteNorm)
            }
        } catch {
            await logger.log(.debug, category: .models, "Manifest check unavailable for \(model.id.modelName): \(error.localizedDescription)")
            return .indeterminate(reason: "Registry unreachable or offline.")
        }
    }

    private static func normalizeDigest(_ raw: String) -> String {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("sha256:") ? String(lower.dropFirst(7)) : lower
    }
}
