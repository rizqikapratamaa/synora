import Foundation

public struct BenchmarkPromptPreset: Hashable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let prompt: String
    public let maxTokens: Int

    public init(id: String, label: String, prompt: String, maxTokens: Int = 256) {
        self.id = id
        self.label = label
        self.prompt = prompt
        self.maxTokens = maxTokens
    }

    public static let builtIn: [BenchmarkPromptPreset] = [
        BenchmarkPromptPreset(
            id: "concise-explain",
            label: "Technical Explanation",
            prompt: "Explain how Apple Silicon unified memory benefits local LLM inference in 4 concise bullet points.",
            maxTokens: 256
        ),
        BenchmarkPromptPreset(
            id: "swift-coding",
            label: "Swift Coding",
            prompt: "Write a Swift 6 Sendable ring buffer struct with push and elements() methods and brief usage comments.",
            maxTokens: 384
        ),
        BenchmarkPromptPreset(
            id: "reasoning-logic",
            label: "Structured Reasoning",
            prompt: "Compare three trade-offs between 4-bit and 8-bit model quantization on a 16 GB laptop in a short Markdown table.",
            maxTokens: 320
        )
    ]
}

public struct BenchmarkIterationResult: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public let iterationIndex: Int
    public let timeToFirstTokenSeconds: Double?
    public let totalDurationSeconds: Double
    public let modelLoadDurationSeconds: Double?
    public let tokensPerSecond: Double?
    public let throughputProvenance: MetadataProvenance
    public let inputTokens: Int?
    public let outputTokens: Int?
    public let estimatedCostUSD: Decimal?

    public init(
        id: UUID = UUID(),
        iterationIndex: Int,
        timeToFirstTokenSeconds: Double?,
        totalDurationSeconds: Double,
        modelLoadDurationSeconds: Double?,
        tokensPerSecond: Double?,
        throughputProvenance: MetadataProvenance,
        inputTokens: Int?,
        outputTokens: Int?,
        estimatedCostUSD: Decimal?
    ) {
        self.id = id
        self.iterationIndex = iterationIndex
        self.timeToFirstTokenSeconds = timeToFirstTokenSeconds
        self.totalDurationSeconds = totalDurationSeconds
        self.modelLoadDurationSeconds = modelLoadDurationSeconds
        self.tokensPerSecond = tokensPerSecond
        self.throughputProvenance = throughputProvenance
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.estimatedCostUSD = estimatedCostUSD
    }
}

public struct BenchmarkRun: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public let createdAt: Date
    public let providerID: ProviderID
    public let providerName: String
    public let modelID: ModelID
    public let executionLocation: ExecutionLocation
    public let promptLabel: String
    public let iterations: [BenchmarkIterationResult]
    public let averageTTFTSeconds: Double?
    public let averageTokensPerSecond: Double?
    public let throughputProvenance: MetadataProvenance
    public let averageTotalDurationSeconds: Double
    /// Host-level unified memory delta (after - before). Explicitly host-level, not isolated per-request VRAM.
    public let hostMemoryDeltaBytes: Int64?

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        providerID: ProviderID,
        providerName: String,
        modelID: ModelID,
        executionLocation: ExecutionLocation,
        promptLabel: String,
        iterations: [BenchmarkIterationResult],
        averageTTFTSeconds: Double?,
        averageTokensPerSecond: Double?,
        throughputProvenance: MetadataProvenance,
        averageTotalDurationSeconds: Double,
        hostMemoryDeltaBytes: Int64?
    ) {
        self.id = id
        self.createdAt = createdAt
        self.providerID = providerID
        self.providerName = providerName
        self.modelID = modelID
        self.executionLocation = executionLocation
        self.promptLabel = promptLabel
        self.iterations = iterations
        self.averageTTFTSeconds = averageTTFTSeconds
        self.averageTokensPerSecond = averageTokensPerSecond
        self.throughputProvenance = throughputProvenance
        self.averageTotalDurationSeconds = averageTotalDurationSeconds
        self.hostMemoryDeltaBytes = hostMemoryDeltaBytes
    }
}

/// Executes repeatable, user-initiated inference benchmarks and persists results in SQLite (ADR-0024).
public actor BenchmarkService {
    private let database: SQLiteDatabase
    private let providerRegistry: ProviderRegistry
    private let resourceMonitor: SystemResourceMonitor
    private let sessionTracker: InferenceSessionTracker
    private let usageService: UsageAccountingService
    private let logger: LogStore
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(
        database: SQLiteDatabase,
        providerRegistry: ProviderRegistry,
        resourceMonitor: SystemResourceMonitor,
        sessionTracker: InferenceSessionTracker,
        usageService: UsageAccountingService,
        logger: LogStore
    ) {
        self.database = database
        self.providerRegistry = providerRegistry
        self.resourceMonitor = resourceMonitor
        self.sessionTracker = sessionTracker
        self.usageService = usageService
        self.logger = logger
    }

    public func runBenchmark(
        model: ModelDescriptor,
        preset: BenchmarkPromptPreset,
        iterations: Int,
        localOnlyMode: Bool,
        onIterationProgress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }
    ) async throws -> BenchmarkRun {
        if localOnlyMode && model.executionLocation == .cloud {
            throw InferenceError.localOnlyModeBlocked(providerName: model.providerName)
        }
        guard let provider = await providerRegistry.provider(for: model.id.providerID) else {
            throw InferenceError.providerNotConfigured(providerName: model.providerName)
        }

        let count = max(1, min(5, iterations))
        let beforeSnap = await resourceMonitor.sampleNow()
        var results: [BenchmarkIterationResult] = []
        var settings = GenerationSettings(
            temperature: 0.2,
            topP: 0.9,
            maxTokens: preset.maxTokens,
            contextLength: 4096,
            seed: 42,
            presetName: "Benchmark"
        )
        settings.thinkingMode = .disabled

        for idx in 1...count {
            try Task.checkCancellation()
            onIterationProgress(idx, count)
            let reqID = UUID()
            let request = InferenceRequest(
                requestID: reqID,
                conversationID: nil,
                modelID: model.id,
                messages: [InferenceMessage(role: .user, content: preset.prompt)],
                settings: settings
            )

            let clock = ContinuousClock.now
            var metrics: InferenceMetrics?

            await sessionTracker.beginSession(
                requestID: reqID,
                conversationID: nil,
                providerID: provider.providerID,
                providerName: provider.displayName,
                modelID: model.id,
                executionLocation: provider.executionLocation,
                clientLabel: "Synora Benchmark"
            ) {}

            do {
                for try await event in provider.stream(request: request) {
                    try Task.checkCancellation()
                    if case .completed(let m) = event {
                        metrics = m
                    }
                }
            } catch {
                await sessionTracker.finishSession(requestID: reqID, status: .failed, errorSummary: error.localizedDescription)
                throw error
            }

            let wallSec = Self.seconds(from: clock.duration(to: .now))
            let cost = await usageService.estimateCost(
                for: model,
                modelName: model.id.modelName,
                executionLocation: provider.executionLocation,
                usage: metrics?.usage
            )

            await sessionTracker.finishSession(requestID: reqID, status: .completed, metrics: metrics)

            if let usage = metrics?.usage {
                let usageRec = UsageRecord(
                    requestID: reqID,
                    conversationID: nil,
                    providerID: provider.providerID,
                    providerName: provider.displayName,
                    modelID: model.id,
                    executionLocation: provider.executionLocation,
                    inputTokens: usage.inputTokens ?? 0,
                    outputTokens: usage.outputTokens ?? 0,
                    cachedTokens: usage.cachedTokens ?? 0,
                    reasoningTokens: usage.reasoningTokens ?? 0,
                    durationSeconds: metrics?.totalDurationSeconds ?? wallSec,
                    estimatedCostUSD: cost,
                    status: .completed
                )
                try? await usageService.record(usageRec)
            }

            results.append(BenchmarkIterationResult(
                iterationIndex: idx,
                timeToFirstTokenSeconds: metrics?.timeToFirstTokenSeconds,
                totalDurationSeconds: metrics?.totalDurationSeconds ?? wallSec,
                modelLoadDurationSeconds: metrics?.modelLoadDurationSeconds,
                tokensPerSecond: metrics?.tokensPerSecond,
                throughputProvenance: metrics?.throughputProvenance ?? .unavailable,
                inputTokens: metrics?.usage?.inputTokens,
                outputTokens: metrics?.usage?.outputTokens,
                estimatedCostUSD: cost
            ))
        }

        let afterSnap = await resourceMonitor.sampleNow()
        let memDelta = Int64(afterSnap.usedMemoryBytes) - Int64(beforeSnap.usedMemoryBytes)

        let ttfts = results.compactMap(\.timeToFirstTokenSeconds)
        let avgTTFT = ttfts.isEmpty ? nil : ttfts.reduce(0, +) / Double(ttfts.count)

        let tpsList = results.compactMap(\.tokensPerSecond)
        let avgTPS = tpsList.isEmpty ? nil : tpsList.reduce(0, +) / Double(tpsList.count)
        let prov = results.first(where: { $0.throughputProvenance != .unavailable })?.throughputProvenance ?? .unavailable
        let avgDur = results.map(\.totalDurationSeconds).reduce(0, +) / Double(results.count)

        let run = BenchmarkRun(
            providerID: provider.providerID,
            providerName: provider.displayName,
            modelID: model.id,
            executionLocation: provider.executionLocation,
            promptLabel: preset.label,
            iterations: results,
            averageTTFTSeconds: avgTTFT,
            averageTokensPerSecond: avgTPS,
            throughputProvenance: prov,
            averageTotalDurationSeconds: avgDur,
            hostMemoryDeltaBytes: memDelta
        )

        try await saveRun(run)
        await logger.log(.info, category: .inference, "Completed benchmark on \(model.id.canonicalKey) (\(count) iteration(s), avg \(avgTPS.map(SynoraFormatter.tokensPerSecond) ?? "n/a")).")
        return run
    }

    public func saveRun(_ run: BenchmarkRun) async throws {
        let detailsData = try encoder.encode(run.iterations)
        let detailsJSON = String(data: detailsData, encoding: .utf8) ?? "[]"
        try await database.execute(
            """
            INSERT INTO benchmark_runs (
                id, created_at, provider_id, provider_name, model_key,
                execution_location, prompt_label, iterations, avg_ttft_seconds,
                avg_tokens_per_second, throughput_provenance, avg_total_duration_seconds,
                host_memory_delta_bytes, details_json
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """,
            bindings: [
                .text(run.id.uuidString),
                .double(run.createdAt.timeIntervalSince1970),
                .text(run.providerID.rawValue),
                .text(run.providerName),
                .text(run.modelID.canonicalKey),
                .text(run.executionLocation.rawValue),
                .text(run.promptLabel),
                .int(Int64(run.iterations.count)),
                run.averageTTFTSeconds.map { .double($0) } ?? .null,
                run.averageTokensPerSecond.map { .double($0) } ?? .null,
                .text(run.throughputProvenance.rawValue),
                .double(run.averageTotalDurationSeconds),
                run.hostMemoryDeltaBytes.map { .int($0) } ?? .null,
                .text(detailsJSON)
            ]
        )
    }

    public func fetchRuns() async throws -> [BenchmarkRun] {
        let decoder = self.decoder
        return try await database.query(
            """
            SELECT id, created_at, provider_id, provider_name, model_key,
                   execution_location, prompt_label, avg_ttft_seconds,
                   avg_tokens_per_second, throughput_provenance, avg_total_duration_seconds,
                   host_memory_delta_bytes, details_json
            FROM benchmark_runs
            ORDER BY created_at DESC;
            """
        ) { stmt in
            guard let idStr = SQLiteDatabase.columnString(stmt, index: 0),
                  let id = UUID(uuidString: idStr),
                  let created = SQLiteDatabase.columnDouble(stmt, index: 1),
                  let provID = SQLiteDatabase.columnString(stmt, index: 2),
                  let provName = SQLiteDatabase.columnString(stmt, index: 3),
                  let modelKey = SQLiteDatabase.columnString(stmt, index: 4),
                  let modelID = ModelID(canonicalKey: modelKey),
                  let locRaw = SQLiteDatabase.columnString(stmt, index: 5),
                  let label = SQLiteDatabase.columnString(stmt, index: 6),
                  let provRaw = SQLiteDatabase.columnString(stmt, index: 9),
                  let avgDur = SQLiteDatabase.columnDouble(stmt, index: 10) else {
                return nil
            }
            let avgTTFT = SQLiteDatabase.columnDouble(stmt, index: 7)
            let avgTPS = SQLiteDatabase.columnDouble(stmt, index: 8)
            let memDelta = SQLiteDatabase.columnInt64(stmt, index: 11)
            let detailsJSON = SQLiteDatabase.columnString(stmt, index: 12) ?? "[]"
            let iterations = detailsJSON.data(using: .utf8).flatMap { try? decoder.decode([BenchmarkIterationResult].self, from: $0) } ?? []

            return BenchmarkRun(
                id: id,
                createdAt: Date(timeIntervalSince1970: created),
                providerID: ProviderID(provID),
                providerName: provName,
                modelID: modelID,
                executionLocation: ExecutionLocation(rawValue: locRaw) ?? .local,
                promptLabel: label,
                iterations: iterations,
                averageTTFTSeconds: avgTTFT,
                averageTokensPerSecond: avgTPS,
                throughputProvenance: MetadataProvenance(rawValue: provRaw) ?? .unavailable,
                averageTotalDurationSeconds: avgDur,
                hostMemoryDeltaBytes: memDelta
            )
        }.compactMap { $0 }
    }

    public func deleteRun(id: UUID) async throws {
        try await database.execute("DELETE FROM benchmark_runs WHERE id = ?;", bindings: [.text(id.uuidString)])
    }

    public func clearAllRuns() async throws {
        try await database.execute("DELETE FROM benchmark_runs;")
    }

    public nonisolated func exportMarkdown(runs: [BenchmarkRun]) -> String {
        var lines = [
            "# Synora Inference Benchmark Report",
            "",
            "| Model | Provider | Prompt | Runs | Avg TTFT | Avg Throughput | Provenance | Avg Total |",
            "| --- | --- | --- | --- | --- | --- | --- | --- |"
        ]
        for r in runs {
            let ttft = r.averageTTFTSeconds.map(SynoraFormatter.duration) ?? "—"
            let tps = r.averageTokensPerSecond.map(SynoraFormatter.tokensPerSecond) ?? "Unavailable"
            let dur = SynoraFormatter.duration(r.averageTotalDurationSeconds)
            lines.append("| `\(r.modelID.modelName)` | \(r.providerName) | \(r.promptLabel) | \(r.iterations.count) | \(ttft) | \(tps) | \(r.throughputProvenance.label) | \(dur) |")
        }
        return lines.joined(separator: "\n")
    }

    private static func seconds(from duration: Duration) -> Double {
        let (sec, atto) = duration.components
        return Double(sec) + Double(atto) / 1e18
    }
}
