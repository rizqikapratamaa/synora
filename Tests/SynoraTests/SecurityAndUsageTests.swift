import Foundation
import Testing
@testable import SynoraCore

@Suite("Security, Privacy & Usage Accounting")
struct SecurityAndUsageTests {
    @Test("CredentialStore abstraction creates, loads, replaces, and deletes keys cleanly")
    func credentialLifecycle() async throws {
        let store = InMemoryCredentialStore()
        #expect(await store.hasAPIKey(for: .openAI) == false)

        await #expect(throws: CredentialStoreError.emptyCredential) {
            try await store.saveAPIKey("   ", for: .openAI)
        }

        try await store.saveAPIKey("sk-first-1234567890", for: .openAI)
        #expect(try await store.loadAPIKey(for: .openAI) == "sk-first-1234567890")

        try await store.saveAPIKey("sk-replaced-1234567890", for: .openAI)
        #expect(try await store.loadAPIKey(for: .openAI) == "sk-replaced-1234567890")

        try await store.deleteAPIKey(for: .openAI)
        #expect(await store.hasAPIKey(for: .openAI) == false)
    }

    @Test("InputValidator rejects shell injection, path traversal, non-HTTPS cloud endpoints, and bad ports")
    func inputValidationBoundaries() throws {
        #expect(try InputValidator.validateModelName("qwen2.5:7b") == "qwen2.5:7b")
        #expect(throws: ValidationError.self) { _ = try InputValidator.validateModelName("llama; rm -rf /") }
        #expect(throws: ValidationError.self) { _ = try InputValidator.validateModelName("../evil") }

        #expect(throws: ValidationError.self) { _ = try InputValidator.validatePort(80) }
        #expect(try InputValidator.validatePort(11434) == 11434)

        #expect(throws: ValidationError.self) { _ = try InputValidator.validateRuntimeHost("0.0.0.0") }
        #expect(try InputValidator.validateRuntimeHost("127.0.0.1") == "127.0.0.1")

        #expect(throws: ValidationError.self) { _ = try InputValidator.validateEndpointURL("http://api.openai.com/v1") }
        #expect(throws: ValidationError.self) { _ = try InputValidator.validateEndpointURL("https://user:pass@api.openai.com/v1") }
        #expect(try InputValidator.validateEndpointURL("https://api.openai.com/v1").scheme == "https")
        #expect(try InputValidator.validateEndpointURL("http://127.0.0.1:11434", allowLoopbackHTTP: true).host == "127.0.0.1")
    }

    @Test("SecretRedactor strips Bearer tokens, OpenAI/Anthropic/Gemini keys, and headers before logging")
    func logSecretRedaction() async {
        let store = LogStore()
        await store.log(.info, category: .security, "Authorization: Bearer sk-proj-abc1234567890xyz and x-api-key: sk-ant-secret987654321 and AIzaSyD1234567890abcdefghij12345")
        let entries = await store.entries()
        #expect(entries.count == 1)
        let msg = entries[0].message
        #expect(!msg.contains("sk-proj-abc"))
        #expect(!msg.contains("sk-ant-secret"))
        #expect(!msg.contains("AIzaSyD12345"))
        #expect(msg.contains("[REDACTED"))
    }

    @Test("UsageAccountingService uses exact Decimal arithmetic and triggers budget warnings")
    func decimalCostAndBudget() async throws {
        let db = try SQLiteDatabase(path: ":memory:")
        let service = UsageAccountingService(database: db)

        let pricing = ModelPricing(
            inputPerMillionUSD: Decimal(string: "2.50")!,
            outputPerMillionUSD: Decimal(string: "10.00")!,
            cachedInputPerMillionUSD: Decimal(string: "1.25")!,
            effectiveDate: "2026-12-29",
            source: "Test"
        )
        // 500k input (100k cached -> 400k billable @ $2.50 = $1.00, 100k cached @ $1.25 = $0.125)
        // + 200k output @ $10.00 = $2.00 -> Exact total = $3.125
        let cost = pricing.estimateCost(inputTokens: 500_000, outputTokens: 200_000, cachedTokens: 100_000)
        #expect(cost == Decimal(string: "3.125")!)

        let rec = UsageRecord(
            requestID: UUID(),
            conversationID: nil,
            providerID: .openAI,
            providerName: "OpenAI",
            modelID: ModelID(providerID: .openAI, modelName: "gpt-4o"),
            executionLocation: .cloud,
            inputTokens: 500_000,
            outputTokens: 200_000,
            cachedTokens: 100_000,
            durationSeconds: 3.5,
            estimatedCostUSD: cost,
            status: .completed
        )
        try await service.record(rec)

        let fetched = try await service.fetchRecords()
        #expect(fetched.count == 1)

        let summaryUnder = await service.summarize(records: fetched, monthlyBudgetWarningUSD: Decimal(string: "5.00"))
        #expect(summaryUnder.estimatedCloudSpendUSD == Decimal(string: "3.125")!)
        #expect(summaryUnder.exceedsMonthlyBudget == false)

        let summaryOver = await service.summarize(records: fetched, monthlyBudgetWarningUSD: Decimal(string: "3.00"))
        #expect(summaryOver.exceedsMonthlyBudget == true)
    }

    @Test("ModelRouter enforces strict Local-Only Mode and local-to-cloud consent gate")
    func privacyRoutingGuardrails() {
        let router = ModelRouter()
        let convoID = UUID()
        let localConvo = Conversation(
            id: convoID,
            title: "Private Notes",
            privacyClassification: .localOnly,
            messages: [ChatMessage(conversationID: convoID, role: .user, content: "Local secret note")]
        )
        let cloudModel = ModelDescriptor(
            id: ModelID(providerID: .openAI, modelName: "gpt-4o"),
            providerName: "OpenAI",
            providerKind: .openAI,
            executionLocation: .cloud,
            installStatus: .cloudAvailable
        )
        let localModel = ModelDescriptor(
            id: ModelID(providerID: .ollama, modelName: "qwen2.5:7b"),
            providerName: "Ollama",
            providerKind: .ollama,
            executionLocation: .local,
            installStatus: .installed
        )

        // Strict Local-Only Mode blocks cloud unconditionally
        let blocked = router.evaluateDispatch(conversation: localConvo, targetModel: cloudModel, localOnlyMode: true)
        if case .blocked = blocked {} else { Issue.record("Expected cloud request to be blocked in Local-Only Mode") }

        // Even with Local-Only Mode off, existing local conversation requires explicit consent before cloud transfer
        let consent = router.evaluateDispatch(conversation: localConvo, targetModel: cloudModel, localOnlyMode: false)
        if case .requiresLocalToCloudConsent = consent {} else { Issue.record("Expected local-to-cloud consent requirement") }

        // Local model stays allowed
        let localAllowed = router.evaluateDispatch(conversation: localConvo, targetModel: localModel, localOnlyMode: true)
        if case .allowed = localAllowed {} else { Issue.record("Expected local model to be allowed in Local-Only Mode") }
    }
}
