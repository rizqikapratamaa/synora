import Foundation

/// Versioned reference pricing table with explicit effective dates and provenance (ADR-0017).
/// Missing models return `nil` rather than fabricating costs.
public struct PricingCatalog: Sendable {
    public let version: String
    public let effectiveDate: String
    public var entries: [String: ModelPricing]

    public init(version: String = "2026.12", effectiveDate: String = "2026-12-29", entries: [String: ModelPricing]? = nil) {
        self.version = version
        self.effectiveDate = effectiveDate
        self.entries = entries ?? Self.defaultReferenceEntries(effectiveDate: effectiveDate)
    }

    public func pricing(for modelName: String) -> ModelPricing? {
        let lower = modelName.lowercased()
        if let exact = entries[lower] { return exact }
        // Prefix match for versioned snapshots (e.g. "gpt-4o-2024-11-20")
        for (key, value) in entries where lower.hasPrefix(key) {
            return value
        }
        return nil
    }

    private static func defaultReferenceEntries(effectiveDate: String) -> [String: ModelPricing] {
        let note = "Reference estimate (verify with provider billing)"
        return [
            "gpt-4o-mini": ModelPricing(inputPerMillionUSD: Decimal(string: "0.15")!, outputPerMillionUSD: Decimal(string: "0.60")!, cachedInputPerMillionUSD: Decimal(string: "0.075")!, effectiveDate: effectiveDate, source: note, provenance: .estimated),
            "gpt-4o": ModelPricing(inputPerMillionUSD: Decimal(string: "2.50")!, outputPerMillionUSD: Decimal(string: "10.00")!, cachedInputPerMillionUSD: Decimal(string: "1.25")!, effectiveDate: effectiveDate, source: note, provenance: .estimated),
            "gpt-4.1-mini": ModelPricing(inputPerMillionUSD: Decimal(string: "0.40")!, outputPerMillionUSD: Decimal(string: "1.60")!, cachedInputPerMillionUSD: Decimal(string: "0.10")!, effectiveDate: effectiveDate, source: note, provenance: .estimated),
            "gpt-4.1": ModelPricing(inputPerMillionUSD: Decimal(string: "2.00")!, outputPerMillionUSD: Decimal(string: "8.00")!, cachedInputPerMillionUSD: Decimal(string: "0.50")!, effectiveDate: effectiveDate, source: note, provenance: .estimated),
            "claude-3-5-haiku": ModelPricing(inputPerMillionUSD: Decimal(string: "0.80")!, outputPerMillionUSD: Decimal(string: "4.00")!, cachedInputPerMillionUSD: Decimal(string: "0.08")!, effectiveDate: effectiveDate, source: note, provenance: .estimated),
            "claude-3-7-sonnet": ModelPricing(inputPerMillionUSD: Decimal(string: "3.00")!, outputPerMillionUSD: Decimal(string: "15.00")!, cachedInputPerMillionUSD: Decimal(string: "0.30")!, effectiveDate: effectiveDate, source: note, provenance: .estimated),
            "claude-sonnet-4": ModelPricing(inputPerMillionUSD: Decimal(string: "3.00")!, outputPerMillionUSD: Decimal(string: "15.00")!, cachedInputPerMillionUSD: Decimal(string: "0.30")!, effectiveDate: effectiveDate, source: note, provenance: .estimated),
            "gemini-2.5-flash": ModelPricing(inputPerMillionUSD: Decimal(string: "0.15")!, outputPerMillionUSD: Decimal(string: "0.60")!, effectiveDate: effectiveDate, source: note, provenance: .estimated),
            "gemini-2.5-pro": ModelPricing(inputPerMillionUSD: Decimal(string: "1.25")!, outputPerMillionUSD: Decimal(string: "10.00")!, effectiveDate: effectiveDate, source: note, provenance: .estimated)
        ]
    }
}

public struct UsageSummary: Hashable, Sendable {
    public let totalRequests: Int
    public let totalInputTokens: Int
    public let totalOutputTokens: Int
    public let totalCachedTokens: Int
    public let totalReasoningTokens: Int
    public let estimatedCloudSpendUSD: Decimal
    public let byProvider: [String: ProviderUsageBreakdown]
    public let byModel: [String: ModelUsageBreakdown]
    public let exceedsMonthlyBudget: Bool

    public struct ProviderUsageBreakdown: Hashable, Sendable, Identifiable {
        public var id: String { providerName }
        public let providerName: String
        public let requests: Int
        public let inputTokens: Int
        public let outputTokens: Int
        public let estimatedCostUSD: Decimal
    }

    public struct ModelUsageBreakdown: Hashable, Sendable, Identifiable {
        public var id: String { modelKey }
        public let modelKey: String
        public let providerName: String
        public let requests: Int
        public let inputTokens: Int
        public let outputTokens: Int
        public let estimatedCostUSD: Decimal
    }
}

/// SQLite-backed usage & Decimal cost accounting service (ADR-0017).
public actor UsageAccountingService {
    private let database: SQLiteDatabase
    private var pricingCatalog: PricingCatalog

    public init(database: SQLiteDatabase, pricingCatalog: PricingCatalog = PricingCatalog()) {
        self.database = database
        self.pricingCatalog = pricingCatalog
    }

    public func currentPricingCatalog() -> PricingCatalog { pricingCatalog }

    public func setCustomPricing(_ pricing: ModelPricing, for modelName: String) {
        pricingCatalog.entries[modelName.lowercased()] = pricing
    }

    public func estimateCost(
        for model: ModelDescriptor?,
        modelName: String,
        executionLocation: ExecutionLocation,
        usage: TokenUsage?
    ) -> Decimal? {
        guard executionLocation == .cloud, let usage else { return nil }
        let input = usage.inputTokens ?? 0
        let output = usage.outputTokens ?? 0
        let cached = usage.cachedTokens ?? 0
        guard input > 0 || output > 0 else { return nil }

        let pricing = model?.pricing ?? pricingCatalog.pricing(for: modelName)
        return pricing?.estimateCost(inputTokens: input, outputTokens: output, cachedTokens: cached)
    }

    public func record(_ entry: UsageRecord) async throws {
        try await database.execute(
            """
            INSERT INTO usage_records (
                id, request_id, conversation_id, provider_id, provider_name,
                model_key, execution_location, input_tokens, output_tokens,
                cached_tokens, reasoning_tokens, duration_seconds,
                estimated_cost_usd, timestamp, status
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """,
            bindings: [
                .text(entry.id.uuidString),
                .text(entry.requestID.uuidString),
                entry.conversationID.map { .text($0.uuidString) } ?? .null,
                .text(entry.providerID.rawValue),
                .text(entry.providerName),
                .text(entry.modelID.canonicalKey),
                .text(entry.executionLocation.rawValue),
                .int(Int64(entry.inputTokens)),
                .int(Int64(entry.outputTokens)),
                .int(Int64(entry.cachedTokens)),
                .int(Int64(entry.reasoningTokens)),
                .double(entry.durationSeconds),
                entry.estimatedCostUSD.map { .text("\($0)") } ?? .null,
                .double(entry.timestamp.timeIntervalSince1970),
                .text(entry.status.rawValue)
            ]
        )
    }

    public func fetchRecords(since: Date? = nil) async throws -> [UsageRecord] {
        let sql: String
        let bindings: [SQLiteValue]
        if let since {
            sql = """
            SELECT id, request_id, conversation_id, provider_id, provider_name,
                   model_key, execution_location, input_tokens, output_tokens,
                   cached_tokens, reasoning_tokens, duration_seconds,
                   estimated_cost_usd, timestamp, status
            FROM usage_records WHERE timestamp >= ? ORDER BY timestamp DESC;
            """
            bindings = [.double(since.timeIntervalSince1970)]
        } else {
            sql = """
            SELECT id, request_id, conversation_id, provider_id, provider_name,
                   model_key, execution_location, input_tokens, output_tokens,
                   cached_tokens, reasoning_tokens, duration_seconds,
                   estimated_cost_usd, timestamp, status
            FROM usage_records ORDER BY timestamp DESC;
            """
            bindings = []
        }

        return try await database.query(sql, bindings: bindings) { stmt in
            guard let idStr = SQLiteDatabase.columnString(stmt, index: 0),
                  let id = UUID(uuidString: idStr),
                  let reqStr = SQLiteDatabase.columnString(stmt, index: 1),
                  let reqID = UUID(uuidString: reqStr),
                  let provID = SQLiteDatabase.columnString(stmt, index: 3),
                  let provName = SQLiteDatabase.columnString(stmt, index: 4),
                  let modelKey = SQLiteDatabase.columnString(stmt, index: 5),
                  let modelID = ModelID(canonicalKey: modelKey),
                  let locRaw = SQLiteDatabase.columnString(stmt, index: 6),
                  let inTok = SQLiteDatabase.columnInt64(stmt, index: 7),
                  let outTok = SQLiteDatabase.columnInt64(stmt, index: 8),
                  let cachedTok = SQLiteDatabase.columnInt64(stmt, index: 9),
                  let reasonTok = SQLiteDatabase.columnInt64(stmt, index: 10),
                  let dur = SQLiteDatabase.columnDouble(stmt, index: 11),
                  let ts = SQLiteDatabase.columnDouble(stmt, index: 13),
                  let statusRaw = SQLiteDatabase.columnString(stmt, index: 14) else {
                return nil
            }
            let convoID = SQLiteDatabase.columnString(stmt, index: 2).flatMap(UUID.init(uuidString:))
            let costStr = SQLiteDatabase.columnString(stmt, index: 12)
            let cost = costStr.flatMap { Decimal(string: $0) }
            return UsageRecord(
                id: id,
                requestID: reqID,
                conversationID: convoID,
                providerID: ProviderID(provID),
                providerName: provName,
                modelID: modelID,
                executionLocation: ExecutionLocation(rawValue: locRaw) ?? .cloud,
                inputTokens: Int(inTok),
                outputTokens: Int(outTok),
                cachedTokens: Int(cachedTok),
                reasoningTokens: Int(reasonTok),
                durationSeconds: dur,
                estimatedCostUSD: cost,
                timestamp: Date(timeIntervalSince1970: ts),
                status: MessageCompletionStatus(rawValue: statusRaw) ?? .completed
            )
        }.compactMap { $0 }
    }

    public func summarize(
        records: [UsageRecord],
        monthlyBudgetWarningUSD: Decimal?
    ) -> UsageSummary {
        var totalIn = 0
        var totalOut = 0
        var totalCached = 0
        var totalReason = 0
        var totalCost = Decimal.zero

        var provMap: [String: (req: Int, inp: Int, out: Int, cost: Decimal)] = [:]
        var modelMap: [String: (prov: String, req: Int, inp: Int, out: Int, cost: Decimal)] = [:]

        for rec in records {
            totalIn += rec.inputTokens
            totalOut += rec.outputTokens
            totalCached += rec.cachedTokens
            totalReason += rec.reasoningTokens
            let cost = (rec.executionLocation == .cloud ? rec.estimatedCostUSD : nil) ?? .zero
            totalCost += cost

            var p = provMap[rec.providerName] ?? (0, 0, 0, .zero)
            p.req += 1
            p.inp += rec.inputTokens
            p.out += rec.outputTokens
            p.cost += cost
            provMap[rec.providerName] = p

            var m = modelMap[rec.modelID.canonicalKey] ?? (rec.providerName, 0, 0, 0, .zero)
            m.req += 1
            m.inp += rec.inputTokens
            m.out += rec.outputTokens
            m.cost += cost
            modelMap[rec.modelID.canonicalKey] = m
        }

        let byProvider = provMap.mapValues { keyVal in
            UsageSummary.ProviderUsageBreakdown(
                providerName: "",
                requests: keyVal.req,
                inputTokens: keyVal.inp,
                outputTokens: keyVal.out,
                estimatedCostUSD: keyVal.cost
            )
        }
        var namedProviders: [String: UsageSummary.ProviderUsageBreakdown] = [:]
        for (name, val) in byProvider {
            namedProviders[name] = UsageSummary.ProviderUsageBreakdown(
                providerName: name,
                requests: val.requests,
                inputTokens: val.inputTokens,
                outputTokens: val.outputTokens,
                estimatedCostUSD: val.estimatedCostUSD
            )
        }

        var namedModels: [String: UsageSummary.ModelUsageBreakdown] = [:]
        for (key, val) in modelMap {
            namedModels[key] = UsageSummary.ModelUsageBreakdown(
                modelKey: key,
                providerName: val.prov,
                requests: val.req,
                inputTokens: val.inp,
                outputTokens: val.out,
                estimatedCostUSD: val.cost
            )
        }

        let exceeds = monthlyBudgetWarningUSD.map { totalCost >= $0 } ?? false
        return UsageSummary(
            totalRequests: records.count,
            totalInputTokens: totalIn,
            totalOutputTokens: totalOut,
            totalCachedTokens: totalCached,
            totalReasoningTokens: totalReason,
            estimatedCloudSpendUSD: totalCost,
            byProvider: namedProviders,
            byModel: namedModels,
            exceedsMonthlyBudget: exceeds
        )
    }

    public func clearAllUsage() async throws {
        try await database.execute("DELETE FROM usage_records;")
        try await database.execute("DELETE FROM multimodal_usage_records;")
    }

    /// Records provider-accurate non-token multimodal usage (audio seconds, TTS characters, vision images, ADR-0038).
    public func recordMultimodal(_ entry: MultimodalUsageRecord) async throws {
        try await database.execute(
            """
            INSERT INTO multimodal_usage_records (
                id, provider_id, provider_name, model_name, execution_location,
                usage_kind, quantity, unit_label, estimated_cost_usd, timestamp
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """,
            bindings: [
                .text(entry.id.uuidString),
                .text(entry.providerID.rawValue),
                .text(entry.providerName),
                .text(entry.modelName),
                .text(entry.executionLocation.rawValue),
                .text(entry.kind.rawValue),
                .double(entry.quantity),
                .text(entry.unitLabel),
                entry.estimatedCostUSD.map { .text("\($0)") } ?? .null,
                .double(entry.timestamp.timeIntervalSince1970)
            ]
        )
    }

    public func fetchMultimodalRecords() async throws -> [MultimodalUsageRecord] {
        try await database.query(
            """
            SELECT id, provider_id, provider_name, model_name, execution_location,
                   usage_kind, quantity, unit_label, estimated_cost_usd, timestamp
            FROM multimodal_usage_records
            ORDER BY timestamp DESC;
            """
        ) { stmt in
            guard let idStr = SQLiteDatabase.columnString(stmt, index: 0),
                  let id = UUID(uuidString: idStr),
                  let provID = SQLiteDatabase.columnString(stmt, index: 1),
                  let provName = SQLiteDatabase.columnString(stmt, index: 2),
                  let modelName = SQLiteDatabase.columnString(stmt, index: 3),
                  let locRaw = SQLiteDatabase.columnString(stmt, index: 4),
                  let kindRaw = SQLiteDatabase.columnString(stmt, index: 5),
                  let kind = MultimodalUsageKind(rawValue: kindRaw),
                  let qty = SQLiteDatabase.columnDouble(stmt, index: 6),
                  let unit = SQLiteDatabase.columnString(stmt, index: 7),
                  let ts = SQLiteDatabase.columnDouble(stmt, index: 9) else {
                return nil
            }
            let cost = SQLiteDatabase.columnString(stmt, index: 8).flatMap { Decimal(string: $0) }
            return MultimodalUsageRecord(
                id: id,
                providerID: ProviderID(provID),
                providerName: provName,
                modelName: modelName,
                executionLocation: ExecutionLocation(rawValue: locRaw) ?? .local,
                kind: kind,
                quantity: qty,
                unitLabel: unit,
                estimatedCostUSD: cost,
                timestamp: Date(timeIntervalSince1970: ts)
            )
        }.compactMap { $0 }
    }

    public nonisolated func exportCSV(records: [UsageRecord]) -> String {
        let iso = ISO8601DateFormatter()
        var rows = ["timestamp,provider,model,location,input_tokens,output_tokens,cached_tokens,reasoning_tokens,duration_s,estimated_cost_usd,status"]
        for r in records {
            let cost = r.estimatedCostUSD.map { "\($0)" } ?? ""
            rows.append("\(iso.string(from: r.timestamp)),\"\(r.providerName)\",\"\(r.modelID.modelName)\",\(r.executionLocation.rawValue),\(r.inputTokens),\(r.outputTokens),\(r.cachedTokens),\(r.reasoningTokens),\(String(format: "%.3f", r.durationSeconds)),\(cost),\(r.status.rawValue)")
        }
        return rows.joined(separator: "\n")
    }
}
