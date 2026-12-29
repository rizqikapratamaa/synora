import Foundation

/// SQLite-backed conversation repository supporting search, branching, truncation, duplication, and Markdown/JSON export.
public actor ConversationRepository {
    private let database: SQLiteDatabase
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(database: SQLiteDatabase) {
        self.database = database
    }

    public func saveConversation(_ conversation: Conversation) async throws {
        guard !conversation.isTemporary else { return }
        let settingsData = try encoder.encode(conversation.generationSettings)
        let settingsJSON = String(data: settingsData, encoding: .utf8) ?? "{}"

        try await database.execute(
            """
            INSERT INTO conversations (
                id, title, created_at, updated_at, selected_provider_id,
                selected_model_key, generation_settings_json, selected_model_digest,
                privacy_classification, parent_conversation_id, branched_from_message_id
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                title = excluded.title,
                updated_at = excluded.updated_at,
                selected_provider_id = excluded.selected_provider_id,
                selected_model_key = excluded.selected_model_key,
                generation_settings_json = excluded.generation_settings_json,
                selected_model_digest = excluded.selected_model_digest,
                privacy_classification = excluded.privacy_classification,
                parent_conversation_id = excluded.parent_conversation_id,
                branched_from_message_id = excluded.branched_from_message_id;
            """,
            bindings: [
                .text(conversation.id.uuidString),
                .text(conversation.title),
                .double(conversation.createdAt.timeIntervalSince1970),
                .double(conversation.updatedAt.timeIntervalSince1970),
                .text(conversation.selectedProviderID.rawValue),
                conversation.selectedModelID.map { .text($0.canonicalKey) } ?? .null,
                .text(settingsJSON),
                conversation.selectedModelDigest.map { .text($0) } ?? .null,
                .text(conversation.privacyClassification.rawValue),
                conversation.parentConversationID.map { .text($0.uuidString) } ?? .null,
                conversation.branchedFromMessageID.map { .text($0.uuidString) } ?? .null
            ]
        )

        for message in conversation.messages {
            try await saveMessage(message)
        }
    }

    public func saveMessage(_ message: ChatMessage) async throws {
        let metricsJSON: String?
        if let metrics = message.metrics, let data = try? encoder.encode(metrics) {
            metricsJSON = String(data: data, encoding: .utf8)
        } else {
            metricsJSON = nil
        }

        let attachmentsJSON: String?
        if !message.attachments.isEmpty, let data = try? encoder.encode(message.attachments) {
            attachmentsJSON = String(data: data, encoding: .utf8)
        } else {
            attachmentsJSON = nil
        }

        let contentPartsJSON: String?
        if !message.contentParts.isEmpty, let data = try? encoder.encode(message.contentParts) {
            contentPartsJSON = String(data: data, encoding: .utf8)
        } else {
            contentPartsJSON = nil
        }

        try await database.execute(
            """
            INSERT INTO messages (
                id, conversation_id, role, content, reasoning_content,
                created_at, provider_id, model_key, completion_status,
                error_message, metrics_json, model_digest, attachments_json, content_parts_json
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                content = excluded.content,
                reasoning_content = excluded.reasoning_content,
                provider_id = excluded.provider_id,
                model_key = excluded.model_key,
                completion_status = excluded.completion_status,
                error_message = excluded.error_message,
                metrics_json = excluded.metrics_json,
                model_digest = excluded.model_digest,
                attachments_json = excluded.attachments_json,
                content_parts_json = excluded.content_parts_json;
            """,
            bindings: [
                .text(message.id.uuidString),
                .text(message.conversationID.uuidString),
                .text(message.role.rawValue),
                .text(message.content),
                message.reasoningContent.map { .text($0) } ?? .null,
                .double(message.createdAt.timeIntervalSince1970),
                message.providerID.map { .text($0.rawValue) } ?? .null,
                message.modelID.map { .text($0.canonicalKey) } ?? .null,
                .text(message.completionStatus.rawValue),
                message.errorMessage.map { .text($0) } ?? .null,
                metricsJSON.map { .text($0) } ?? .null,
                message.modelDigest.map { .text($0) } ?? .null,
                attachmentsJSON.map { .text($0) } ?? .null,
                contentPartsJSON.map { .text($0) } ?? .null
            ]
        )
    }

    public func listConversations(searchQuery: String = "") async throws -> [Conversation] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let sql: String
        let bindings: [SQLiteValue]

        if trimmed.isEmpty {
            sql = """
            SELECT id, title, created_at, updated_at, selected_provider_id, selected_model_key,
                   generation_settings_json, selected_model_digest, privacy_classification,
                   parent_conversation_id, branched_from_message_id
            FROM conversations
            ORDER BY updated_at DESC;
            """
            bindings = []
        } else {
            let pattern = "%\(trimmed)%"
            sql = """
            SELECT DISTINCT c.id, c.title, c.created_at, c.updated_at, c.selected_provider_id, c.selected_model_key,
                   c.generation_settings_json, c.selected_model_digest, c.privacy_classification,
                   c.parent_conversation_id, c.branched_from_message_id
            FROM conversations c
            LEFT JOIN messages m ON m.conversation_id = c.id
            WHERE c.title LIKE ? OR m.content LIKE ?
            ORDER BY c.updated_at DESC;
            """
            bindings = [.text(pattern), .text(pattern)]
        }

        let decoder = self.decoder
        var conversations = try await database.query(sql, bindings: bindings) { stmt in
            Self.decodeConversationRow(stmt, decoder: decoder)
        }.compactMap { $0 }

        for idx in conversations.indices {
            conversations[idx].messages = try await fetchMessages(for: conversations[idx].id)
        }
        return conversations
    }

    public func fetchConversation(id: UUID) async throws -> Conversation? {
        let decoder = self.decoder
        let rows = try await database.query(
            """
            SELECT id, title, created_at, updated_at, selected_provider_id, selected_model_key,
                   generation_settings_json, selected_model_digest, privacy_classification,
                   parent_conversation_id, branched_from_message_id
            FROM conversations WHERE id = ?;
            """,
            bindings: [.text(id.uuidString)]
        ) { stmt in
            Self.decodeConversationRow(stmt, decoder: decoder)
        }.compactMap { $0 }

        guard var convo = rows.first else { return nil }
        convo.messages = try await fetchMessages(for: convo.id)
        return convo
    }

    public func fetchMessages(for conversationID: UUID) async throws -> [ChatMessage] {
        let decoder = self.decoder
        return try await database.query(
            """
            SELECT id, conversation_id, role, content, reasoning_content, created_at,
                   provider_id, model_key, completion_status, error_message, metrics_json, model_digest,
                   attachments_json, content_parts_json
            FROM messages
            WHERE conversation_id = ?
            ORDER BY created_at ASC;
            """,
            bindings: [.text(conversationID.uuidString)]
        ) { stmt in
            Self.decodeMessageRow(stmt, decoder: decoder)
        }.compactMap { $0 }
    }

    public func deleteConversation(id: UUID) async throws {
        try await database.execute("DELETE FROM conversations WHERE id = ?;", bindings: [.text(id.uuidString)])
    }

    public func deleteAllConversations() async throws {
        try await database.execute("DELETE FROM conversations;")
    }

    public func duplicateConversation(_ source: Conversation, newTitle: String? = nil) async throws -> Conversation {
        let newID = UUID()
        let now = Date()
        let clonedMessages = source.messages.map { msg in
            ChatMessage(
                id: UUID(),
                conversationID: newID,
                role: msg.role,
                content: msg.content,
                reasoningContent: msg.reasoningContent,
                createdAt: msg.createdAt,
                providerID: msg.providerID,
                modelID: msg.modelID,
                modelDigest: msg.modelDigest,
                completionStatus: msg.completionStatus,
                errorMessage: msg.errorMessage,
                metrics: msg.metrics
            )
        }
        let copy = Conversation(
            id: newID,
            title: newTitle ?? "\(source.title) (Copy)",
            createdAt: now,
            updatedAt: now,
            selectedProviderID: source.selectedProviderID,
            selectedModelID: source.selectedModelID,
            selectedModelDigest: source.selectedModelDigest,
            generationSettings: source.generationSettings,
            privacyClassification: source.privacyClassification,
            parentConversationID: source.id,
            branchedFromMessageID: nil,
            isTemporary: false,
            messages: clonedMessages
        )
        try await saveConversation(copy)
        return copy
    }

    /// Creates a branched conversation containing all messages up to and including `editedMessageID`,
    /// replacing `editedMessageID`'s content without corrupting the original conversation.
    public func branchConversation(
        from source: Conversation,
        atMessageID messageID: UUID,
        editedContent: String
    ) async throws -> Conversation {
        let newID = UUID()
        let now = Date()
        var branchedMessages: [ChatMessage] = []
        for msg in source.messages {
            let content = (msg.id == messageID) ? editedContent : msg.content
            branchedMessages.append(ChatMessage(
                id: UUID(),
                conversationID: newID,
                role: msg.role,
                content: content,
                reasoningContent: msg.id == messageID ? nil : msg.reasoningContent,
                createdAt: msg.createdAt,
                providerID: msg.providerID,
                modelID: msg.modelID,
                modelDigest: msg.modelDigest,
                completionStatus: msg.completionStatus,
                errorMessage: nil,
                metrics: msg.id == messageID ? nil : msg.metrics
            ))
            if msg.id == messageID { break }
        }

        let branch = Conversation(
            id: newID,
            title: "\(source.title) (Branch)",
            createdAt: now,
            updatedAt: now,
            selectedProviderID: source.selectedProviderID,
            selectedModelID: source.selectedModelID,
            selectedModelDigest: source.selectedModelDigest,
            generationSettings: source.generationSettings,
            privacyClassification: source.privacyClassification,
            parentConversationID: source.id,
            branchedFromMessageID: messageID,
            isTemporary: source.isTemporary,
            messages: branchedMessages
        )
        if !branch.isTemporary {
            try await saveConversation(branch)
        }
        return branch
    }

    /// Truncates messages strictly after `messageID` after explicit user confirmation.
    public func truncateMessages(in conversationID: UUID, afterMessageID: UUID, updatedContent: String) async throws -> Conversation? {
        guard var convo = try await fetchConversation(id: conversationID),
              let idx = convo.messages.firstIndex(where: { $0.id == afterMessageID }) else {
            return nil
        }

        convo.messages[idx].content = updatedContent
        let removedIDs = convo.messages[(idx + 1)...].map(\.id)
        convo.messages = Array(convo.messages[...idx])
        convo.updatedAt = Date()

        for removed in removedIDs {
            try await database.execute("DELETE FROM messages WHERE id = ?;", bindings: [.text(removed.uuidString)])
        }
        try await saveConversation(convo)
        return convo
    }

    // MARK: - Export (Never includes API credentials)

    public nonisolated func exportMarkdown(for conversation: Conversation) -> String {
        let iso = ISO8601DateFormatter()
        var lines: [String] = [
            "# \(conversation.title)",
            "",
            "- **Exported:** \(iso.string(from: Date()))",
            "- **Provider:** \(conversation.selectedProviderID.rawValue)",
            "- **Model:** \(conversation.selectedModelID?.modelName ?? "Unselected")",
            "- **Privacy Classification:** \(conversation.privacyClassification.label)",
            ""
        ]
        if !conversation.generationSettings.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("## System Prompt")
            lines.append("")
            lines.append(conversation.generationSettings.systemPrompt)
            lines.append("")
        }
        lines.append("## Transcript")
        lines.append("")
        for msg in conversation.messages {
            let roleTitle = msg.role.rawValue.capitalized
            let modelTag = msg.modelID.map { " (`\($0.canonicalKey)`)" } ?? ""
            lines.append("### \(roleTitle)\(modelTag)")
            lines.append("")
            if let reasoning = msg.reasoningContent, !reasoning.isEmpty {
                lines.append("<details><summary>Reasoning (Model-Generated)</summary>")
                lines.append("")
                lines.append(reasoning)
                lines.append("")
                lines.append("</details>")
                lines.append("")
            }
            lines.append(msg.content)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    public nonisolated func exportJSON(for conversation: Conversation) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return try enc.encode(conversation)
    }

    // MARK: - Row Decoders

    private static func decodeConversationRow(_ stmt: OpaquePointer, decoder: JSONDecoder) -> Conversation? {
        guard let idStr = SQLiteDatabase.columnString(stmt, index: 0),
              let id = UUID(uuidString: idStr),
              let title = SQLiteDatabase.columnString(stmt, index: 1),
              let created = SQLiteDatabase.columnDouble(stmt, index: 2),
              let updated = SQLiteDatabase.columnDouble(stmt, index: 3),
              let providerStr = SQLiteDatabase.columnString(stmt, index: 4) else {
            return nil
        }

        let modelKey = SQLiteDatabase.columnString(stmt, index: 5)
        let settingsJSON = SQLiteDatabase.columnString(stmt, index: 6) ?? "{}"
        let settings = settingsJSON.data(using: .utf8).flatMap { try? decoder.decode(GenerationSettings.self, from: $0) } ?? GenerationSettings()
        let digest = SQLiteDatabase.columnString(stmt, index: 7)
        let privacyRaw = SQLiteDatabase.columnString(stmt, index: 8) ?? PrivacyClassification.localOnly.rawValue
        let parentID = SQLiteDatabase.columnString(stmt, index: 9).flatMap(UUID.init(uuidString:))
        let branchMsgID = SQLiteDatabase.columnString(stmt, index: 10).flatMap(UUID.init(uuidString:))

        return Conversation(
            id: id,
            title: title,
            createdAt: Date(timeIntervalSince1970: created),
            updatedAt: Date(timeIntervalSince1970: updated),
            selectedProviderID: ProviderID(providerStr),
            selectedModelID: modelKey.flatMap(ModelID.init(canonicalKey:)),
            selectedModelDigest: digest,
            generationSettings: settings,
            privacyClassification: PrivacyClassification(rawValue: privacyRaw) ?? .localOnly,
            parentConversationID: parentID,
            branchedFromMessageID: branchMsgID,
            isTemporary: false,
            messages: []
        )
    }

    private static func decodeMessageRow(_ stmt: OpaquePointer, decoder: JSONDecoder) -> ChatMessage? {
        guard let idStr = SQLiteDatabase.columnString(stmt, index: 0),
              let id = UUID(uuidString: idStr),
              let convoStr = SQLiteDatabase.columnString(stmt, index: 1),
              let convoID = UUID(uuidString: convoStr),
              let roleStr = SQLiteDatabase.columnString(stmt, index: 2),
              let role = MessageRole(rawValue: roleStr),
              let content = SQLiteDatabase.columnString(stmt, index: 3),
              let created = SQLiteDatabase.columnDouble(stmt, index: 5),
              let statusStr = SQLiteDatabase.columnString(stmt, index: 8) else {
            return nil
        }

        let reasoning = SQLiteDatabase.columnString(stmt, index: 4)
        let providerID = SQLiteDatabase.columnString(stmt, index: 6).map { ProviderID($0) }
        let modelID = SQLiteDatabase.columnString(stmt, index: 7).flatMap(ModelID.init(canonicalKey:))
        let errMsg = SQLiteDatabase.columnString(stmt, index: 9)
        let metricsJSON = SQLiteDatabase.columnString(stmt, index: 10)
        let metrics = metricsJSON?.data(using: .utf8).flatMap { try? decoder.decode(InferenceMetrics.self, from: $0) }
        let digest = SQLiteDatabase.columnString(stmt, index: 11)
        let attachJSON = SQLiteDatabase.columnString(stmt, index: 12)
        let attachments = attachJSON?.data(using: .utf8).flatMap { try? decoder.decode([MessageAttachment].self, from: $0) } ?? []
        let partsJSON = SQLiteDatabase.columnString(stmt, index: 13)
        let contentParts = partsJSON?.data(using: .utf8).flatMap { try? decoder.decode([MessageContentPart].self, from: $0) } ?? []

        return ChatMessage(
            id: id,
            conversationID: convoID,
            role: role,
            content: content,
            reasoningContent: reasoning,
            attachments: attachments,
            contentParts: contentParts,
            createdAt: Date(timeIntervalSince1970: created),
            providerID: providerID,
            modelID: modelID,
            modelDigest: digest,
            completionStatus: MessageCompletionStatus(rawValue: statusStr) ?? .completed,
            errorMessage: errMsg,
            metrics: metrics
        )
    }
}
