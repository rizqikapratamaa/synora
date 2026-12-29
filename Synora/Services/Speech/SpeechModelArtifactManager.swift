import CryptoKit
import Foundation

public enum ArtifactManagerError: LocalizedError, Equatable, Sendable {
    case unknownArtifact(String)
    case downloadAlreadyInProgress(String)
    case checksumMismatch(expected: String, actual: String)
    case invalidDownloadURL(String)
    case httpError(Int)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .unknownArtifact(let id): "Unknown speech model artifact '\(id)'."
        case .downloadAlreadyInProgress(let id): "A download for '\(id)' is already running."
        case .checksumMismatch(let exp, let act): "SHA-256 verification failed (expected \(exp.prefix(12)), got \(act.prefix(12)))."
        case .invalidDownloadURL(let url): "Invalid artifact URL: \(url)"
        case .httpError(let code): "Model artifact download returned HTTP \(code)."
        case .cancelled: "Model artifact download was cancelled."
        }
    }
}

/// Manages local multilingual Whisper GGML model artifacts under `~/Library/Application Support/Synora/Models/Whisper/` (ADR-0030).
/// Prioritizes multilingual models supporting Indonesian (`id`) and English (`en`); NEVER defaults to English-only `.en` models.
public actor SpeechModelArtifactManager: ModelArtifactManager {
    public nonisolated let storageDirectory: URL
    private let httpClient: any HTTPClientProtocol
    private let logger: LogStore
    private let fileManager = FileManager.default

    private var activeDownloads: [String: Task<InstalledArtifactInfo, Error>] = [:]
    private var loadedArtifactID: String?

    public static func defaultStorageDirectory() throws -> URL {
        let appSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let dir = appSupport.appendingPathComponent("Synora/Models/Whisper", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public init(
        storageDirectory: URL,
        httpClient: any HTTPClientProtocol,
        logger: LogStore
    ) throws {
        self.storageDirectory = storageDirectory
        self.httpClient = httpClient
        self.logger = logger
        try FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
    }

    /// Multilingual Whisper GGML catalog (Indonesian, English, and 90+ languages).
    public nonisolated func catalog() -> [ModelArtifactDescriptor] {
        let langs = ["auto", "id", "en", "ja", "zh", "es", "fr", "de", "ko"]
        let base = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main"
        return [
            ModelArtifactDescriptor(
                id: "whisper-tiny",
                displayName: "Whisper Tiny (Multilingual)",
                family: "whisper",
                category: .speechRecognition,
                fileName: "ggml-tiny.bin",
                downloadURLString: "\(base)/ggml-tiny.bin",
                approxSizeBytes: 77_700_000,
                estimatedMemoryBytes: 273_000_000,
                supportedLanguages: langs,
                isMultilingual: true,
                license: "MIT",
                summary: "Ultra-fast multilingual speech recognition (~78 MB). Great for quick dictation on tight RAM."
            ),
            ModelArtifactDescriptor(
                id: "whisper-base",
                displayName: "Whisper Base (Multilingual)",
                family: "whisper",
                category: .speechRecognition,
                fileName: "ggml-base.bin",
                downloadURLString: "\(base)/ggml-base.bin",
                approxSizeBytes: 148_000_000,
                estimatedMemoryBytes: 388_000_000,
                supportedLanguages: langs,
                isMultilingual: true,
                license: "MIT",
                summary: "Fast multilingual model (~148 MB) balancing speed and accuracy for English & Indonesian."
            ),
            ModelArtifactDescriptor(
                id: "whisper-small",
                displayName: "Whisper Small (Multilingual)",
                family: "whisper",
                category: .speechRecognition,
                fileName: "ggml-small.bin",
                downloadURLString: "\(base)/ggml-small.bin",
                approxSizeBytes: 488_000_000,
                estimatedMemoryBytes: 852_000_000,
                supportedLanguages: langs,
                isMultilingual: true,
                license: "MIT",
                summary: "Recommended everyday multilingual accuracy for Indonesian & English (~488 MB)."
            ),
            ModelArtifactDescriptor(
                id: "whisper-medium",
                displayName: "Whisper Medium (Multilingual)",
                family: "whisper",
                category: .speechRecognition,
                fileName: "ggml-medium.bin",
                downloadURLString: "\(base)/ggml-medium.bin",
                approxSizeBytes: 1_530_000_000,
                estimatedMemoryBytes: 2_100_000_000,
                supportedLanguages: langs,
                isMultilingual: true,
                license: "MIT",
                summary: "High-accuracy multilingual transcription for longer audio files (~1.53 GB)."
            ),
            ModelArtifactDescriptor(
                id: "whisper-large-v3-turbo",
                displayName: "Whisper Large v3 Turbo (Multilingual)",
                family: "whisper",
                category: .speechRecognition,
                fileName: "ggml-large-v3-turbo.bin",
                downloadURLString: "\(base)/ggml-large-v3-turbo.bin",
                approxSizeBytes: 1_620_000_000,
                estimatedMemoryBytes: 2_400_000_000,
                supportedLanguages: langs,
                isMultilingual: true,
                license: "MIT",
                summary: "Top-tier multilingual quality optimized for Apple Silicon speed (~1.62 GB)."
            )
        ]
    }

    public func listInstalled() -> [InstalledArtifactInfo] {
        var results: [InstalledArtifactInfo] = []
        for desc in catalog() {
            let fileURL = storageDirectory.appendingPathComponent(desc.fileName)
            guard fileManager.fileExists(atPath: fileURL.path),
                  let attrs = try? fileManager.attributesOfItem(atPath: fileURL.path) else {
                continue
            }
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            let modDate = (attrs[.modificationDate] as? Date) ?? Date()
            results.append(InstalledArtifactInfo(
                descriptor: desc,
                fileURL: fileURL,
                actualSizeBytes: size,
                installedAt: modDate,
                verifiedSHA256: nil,
                isLoaded: loadedArtifactID == desc.id
            ))
        }
        return results
    }

    public func installedArtifact(id: String) -> InstalledArtifactInfo? {
        listInstalled().first { $0.id == id }
    }

    public func markLoaded(_ artifactID: String?) {
        loadedArtifactID = artifactID
    }

    public func totalStorageBytes() -> Int64 {
        listInstalled().reduce(0) { $0 + $1.actualSizeBytes }
    }

    /// Downloads a model artifact atomically using a `.part` temp file, deduplicating concurrent requests
    /// and computing SHA-256 checksum on completion (ADR-0030).
    public func download(
        artifactID: String,
        onProgress: @escaping @Sendable (ModelDownloadProgress) -> Void
    ) async throws -> InstalledArtifactInfo {
        guard let desc = catalog().first(where: { $0.id == artifactID }) else {
            throw ArtifactManagerError.unknownArtifact(artifactID)
        }
        if activeDownloads[artifactID] != nil {
            throw ArtifactManagerError.downloadAlreadyInProgress(artifactID)
        }
        guard let url = try? InputValidator.validateEndpointURL(desc.downloadURLString, allowLoopbackHTTP: false) else {
            throw ArtifactManagerError.invalidDownloadURL(desc.downloadURLString)
        }

        let destURL = storageDirectory.appendingPathComponent(desc.fileName)
        let partURL = storageDirectory.appendingPathComponent("\(desc.fileName).part")
        let client = self.httpClient
        let logger = self.logger

        let task = Task<InstalledArtifactInfo, Error> {
            await logger.log(.info, category: .models, "Downloading speech artifact '\(desc.displayName)' to \(destURL.path)")
            try? FileManager.default.removeItem(at: partURL)
            FileManager.default.createFile(atPath: partURL.path, contents: nil)
            let handle = try FileHandle(forWritingTo: partURL)
            var hasher = SHA256()
            var downloaded: Int64 = 0

            do {
                var req = URLRequest(url: url)
                req.httpMethod = "GET"
                let response = try await client.stream(for: req)
                guard (200...299).contains(response.statusCode) else {
                    throw ArtifactManagerError.httpError(response.statusCode)
                }
                let expectedTotal = response.headers["content-length"].flatMap(Int64.init) ?? desc.approxSizeBytes

                for try await chunk in response.chunks {
                    try Task.checkCancellation()
                    try handle.write(contentsOf: chunk)
                    hasher.update(data: chunk)
                    downloaded += Int64(chunk.count)
                    onProgress(ModelDownloadProgress(
                        modelName: desc.displayName,
                        status: "Downloading \(desc.fileName)…",
                        totalBytes: expectedTotal,
                        completedBytes: downloaded
                    ))
                }
                try handle.close()

                let digestHex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
                if let expected = desc.expectedSHA256?.lowercased(), !expected.isEmpty, digestHex != expected {
                    try? FileManager.default.removeItem(at: partURL)
                    throw ArtifactManagerError.checksumMismatch(expected: expected, actual: digestHex)
                }

                if FileManager.default.fileExists(atPath: destURL.path) {
                    try FileManager.default.removeItem(at: destURL)
                }
                try FileManager.default.moveItem(at: partURL, to: destURL)
                await logger.log(.info, category: .models, "Installed speech artifact '\(desc.id)' (\(SynoraFormatter.diskBytes(downloaded)), sha256:\(digestHex.prefix(12))).")

                return InstalledArtifactInfo(
                    descriptor: desc,
                    fileURL: destURL,
                    actualSizeBytes: downloaded,
                    installedAt: Date(),
                    verifiedSHA256: digestHex,
                    isLoaded: false
                )
            } catch is CancellationError {
                try? handle.close()
                try? FileManager.default.removeItem(at: partURL)
                throw ArtifactManagerError.cancelled
            } catch {
                try? handle.close()
                try? FileManager.default.removeItem(at: partURL)
                throw error
            }
        }

        activeDownloads[artifactID] = task
        defer { activeDownloads.removeValue(forKey: artifactID) }
        return try await task.value
    }

    public func cancelDownload(artifactID: String) {
        activeDownloads[artifactID]?.cancel()
        activeDownloads.removeValue(forKey: artifactID)
    }

    /// Cancels all in-flight speech model artifact downloads and cleans up `.part` files (Stage 2 shutdown).
    public func cancelAllDownloads() {
        for (_, task) in activeDownloads {
            task.cancel()
        }
        activeDownloads.removeAll()
    }

    /// Releases loaded speech artifact state during Stage 4 shutdown without deleting installed weights.
    public func releaseLoadedState() {
        loadedArtifactID = nil
    }

    public func delete(artifactID: String) throws {
        guard let desc = catalog().first(where: { $0.id == artifactID }) else {
            throw ArtifactManagerError.unknownArtifact(artifactID)
        }
        let fileURL = storageDirectory.appendingPathComponent(desc.fileName)
        if fileManager.fileExists(atPath: fileURL.path) {
            try fileManager.removeItem(at: fileURL)
        }
        if loadedArtifactID == artifactID {
            loadedArtifactID = nil
        }
    }
}
