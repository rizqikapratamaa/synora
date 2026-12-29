import Foundation
import SQLite3
import Testing
@testable import SynoraCore

@Suite("Conversation Persistence, Migrations & Context")
struct ConversationPersistenceTests {
    @Test("Saves, searches, branches, truncates, exports, and deletes conversations")
    func repositoryLifecycle() async throws {
        let db = try SQLiteDatabase(path: ":memory:")
        #expect(try await db.schemaVersion() == SQLiteDatabase.currentSchemaVersion)

        let repo = ConversationRepository(database: db)
        let convoID = UUID()
        let msg1 = ChatMessage(conversationID: convoID, role: .user, content: "Explain Swift actors")
        let msg2 = ChatMessage(
            conversationID: convoID,
            role: .assistant,
            content: "Actors protect mutable state.",
            reasoningContent: "Recall Swift concurrency isolation",
            providerID: .ollama,
            modelID: ModelID(providerID: .ollama, modelName: "qwen2.5:7b"),
            modelDigest: "sha256:abc"
        )
        let convo = Conversation(
            id: convoID,
            title: "Swift Concurrency",
            selectedProviderID: .ollama,
            selectedModelID: ModelID(providerID: .ollama, modelName: "qwen2.5:7b"),
            selectedModelDigest: "sha256:abc",
            privacyClassification: .localOnly,
            messages: [msg1, msg2]
        )

        try await repo.saveConversation(convo)

        // Search
        let searchHits = try await repo.listConversations(searchQuery: "actors")
        #expect(searchHits.count == 1)
        #expect(searchHits[0].messages.count == 2)
        #expect(searchHits[0].messages[1].reasoningContent == "Recall Swift concurrency isolation")

        // Branching preserves original conversation untouched
        let branch = try await repo.branchConversation(from: convo, atMessageID: msg1.id, editedContent: "Explain Sendable")
        #expect(branch.parentConversationID == convo.id)
        #expect(branch.messages.count == 1)
        #expect(branch.messages[0].content == "Explain Sendable")

        let originalReloaded = try await repo.fetchConversation(id: convo.id)
        #expect(originalReloaded?.messages.count == 2)

        // Confirmed truncation updates message and deletes subsequent messages
        let truncated = try await repo.truncateMessages(in: convo.id, afterMessageID: msg1.id, updatedContent: "Explain TaskGroup")
        #expect(truncated?.messages.count == 1)
        #expect(truncated?.messages[0].content == "Explain TaskGroup")

        // Export Markdown & JSON
        let md = repo.exportMarkdown(for: originalReloaded!)
        #expect(md.contains("# Swift Concurrency"))
        #expect(md.contains("Actors protect mutable state."))
        let jsonData = try repo.exportJSON(for: originalReloaded!)
        #expect(!jsonData.isEmpty)

        // Delete
        try await repo.deleteConversation(id: convo.id)
        #expect(try await repo.fetchConversation(id: convo.id) == nil)
    }

    @Test("Migrates an existing v1 SQLite database to v2 without losing conversation data")
    func v1ToV2MigrationPreservesData() async throws {
        let tempDir = FileManager.default.temporaryDirectory
        let dbPath = tempDir.appendingPathComponent("synora-migration-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: dbPath) }

        // Create a raw v1 schema database manually
        var rawDB: OpaquePointer?
        #expect(sqlite3_open(dbPath, &rawDB) == SQLITE_OK)
        let v1SQL = """
        CREATE TABLE conversations (
            id TEXT PRIMARY KEY NOT NULL,
            title TEXT NOT NULL,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            selected_provider_id TEXT NOT NULL,
            selected_model_key TEXT,
            generation_settings_json TEXT NOT NULL
        );
        CREATE TABLE messages (
            id TEXT PRIMARY KEY NOT NULL,
            conversation_id TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
            role TEXT NOT NULL,
            content TEXT NOT NULL,
            reasoning_content TEXT,
            created_at REAL NOT NULL,
            provider_id TEXT,
            model_key TEXT,
            completion_status TEXT NOT NULL,
            error_message TEXT,
            metrics_json TEXT
        );
        CREATE TABLE usage_records (
            id TEXT PRIMARY KEY NOT NULL,
            request_id TEXT NOT NULL,
            conversation_id TEXT,
            provider_id TEXT NOT NULL,
            provider_name TEXT NOT NULL,
            model_key TEXT NOT NULL,
            execution_location TEXT NOT NULL,
            input_tokens INTEGER NOT NULL,
            output_tokens INTEGER NOT NULL,
            cached_tokens INTEGER NOT NULL DEFAULT 0,
            reasoning_tokens INTEGER NOT NULL DEFAULT 0,
            duration_seconds REAL NOT NULL,
            estimated_cost_usd TEXT,
            timestamp REAL NOT NULL,
            status TEXT NOT NULL
        );
        INSERT INTO conversations VALUES ('11111111-1111-1111-1111-111111111111', 'Legacy v1 Chat', 1700000000, 1700000001, 'ollama-local', 'ollama-local::llama3.2:3b', '{}');
        INSERT INTO messages VALUES ('22222222-2222-2222-2222-222222222222', '11111111-1111-1111-1111-111111111111', 'user', 'Hello from v1', NULL, 1700000000, NULL, NULL, 'completed', NULL, NULL);
        PRAGMA user_version = 1;
        """
        #expect(sqlite3_exec(rawDB, v1SQL, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(rawDB)

        // Open with SQLiteDatabase -> should migrate from v1 -> v2 -> v3 and preserve legacy row
        let migratedDB = try SQLiteDatabase(path: dbPath)
        #expect(try await migratedDB.schemaVersion() == SQLiteDatabase.currentSchemaVersion)

        let repo = ConversationRepository(database: migratedDB)
        let loaded = try await repo.fetchConversation(id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!)
        #expect(loaded?.title == "Legacy v1 Chat")
        #expect(loaded?.privacyClassification == .localOnly)
        #expect(loaded?.messages.count == 1)
        #expect(loaded?.messages.first?.content == "Hello from v1")
    }

    @Test("ContextManager estimates tokens and trims transmitted window without mutating stored messages")
    func contextAssessmentAndTrimming() {
        let manager = ContextManager()
        let convoID = UUID()
        let longText = String(repeating: "Swift concurrency ", count: 200) // ~900 est tokens each
        let messages = (0..<6).map { idx in
            ChatMessage(conversationID: convoID, role: idx % 2 == 0 ? .user : .assistant, content: longText)
        }

        let assessment = manager.assess(systemPrompt: "Be concise.", messages: messages, configuredContextLength: 2048)
        #expect(assessment.provenance == .estimated)
        #expect(assessment.isOverBudget)

        let built = manager.buildTransmittedMessages(
            systemPrompt: "Be concise.",
            messages: messages,
            configuredContextLength: 2048,
            allowTrimming: true
        )
        #expect(built.droppedCount > 0)
        #expect(built.messages.count < messages.count)
        #expect(built.messages.last?.content == longText)
        #expect(messages.count == 6) // Original array untouched
    }
}
