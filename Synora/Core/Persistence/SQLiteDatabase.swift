import Foundation
import SQLite3

public enum DatabaseError: LocalizedError, Sendable {
    case openFailed(String)
    case prepareFailed(String)
    case executionFailed(String)
    case migrationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): "Failed to open SQLite database: \(msg)"
        case .prepareFailed(let msg): "Failed to prepare SQLite statement: \(msg)"
        case .executionFailed(let msg): "SQLite execution failed: \(msg)"
        case .migrationFailed(let msg): "Database migration failed: \(msg)"
        }
    }
}

public enum SQLiteValue: Sendable {
    case text(String)
    case int(Int64)
    case double(Double)
    case null
}

/// Actor-isolated native macOS SQLite3 persistence engine with explicit `PRAGMA user_version` migrations (ADR-0010).
/// Stores conversations, messages, and usage records locally—NEVER API credentials or model weight blobs.
public actor SQLiteDatabase {
    public static let currentSchemaVersion: Int32 = 5
    public let path: String
    private nonisolated(unsafe) var db: OpaquePointer?

    public static func defaultDatabaseURL() throws -> URL {
        let appSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let dir = appSupport.appendingPathComponent("Synora", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("synora.sqlite")
    }

    public init(path: String = ":memory:") throws {
        self.path = path
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        let result = sqlite3_open_v2(path, &handle, flags, nil)
        guard result == SQLITE_OK, let opened = handle else {
            let errMsg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unknown SQLite error"
            if let handle { sqlite3_close(handle) }
            throw DatabaseError.openFailed(errMsg)
        }
        self.db = opened

        try Self.execUnchecked(opened, sql: "PRAGMA foreign_keys = ON;")
        if path != ":memory:" {
            try Self.execUnchecked(opened, sql: "PRAGMA journal_mode = WAL;")
        }
        try Self.migrateUnchecked(opened)
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    public func schemaVersion() throws -> Int32 {
        guard let db else { throw DatabaseError.openFailed("Database closed") }
        return try Self.readSchemaVersionUnchecked(db)
    }

    public func execute(_ sql: String, bindings: [SQLiteValue] = []) throws {
        guard let db else { throw DatabaseError.openFailed("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt else {
            throw DatabaseError.prepareFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }

        try Self.bind(bindings, to: statement, db: db)
        let step = sqlite3_step(statement)
        guard step == SQLITE_DONE || step == SQLITE_ROW else {
            throw DatabaseError.executionFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    public func query<T: Sendable>(
        _ sql: String,
        bindings: [SQLiteValue] = [],
        rowMapper: (OpaquePointer) throws -> T
    ) throws -> [T] {
        guard let db else { throw DatabaseError.openFailed("Database closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt else {
            throw DatabaseError.prepareFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }

        try Self.bind(bindings, to: statement, db: db)
        var results: [T] = []
        while true {
            let rc = sqlite3_step(statement)
            if rc == SQLITE_ROW {
                results.append(try rowMapper(statement))
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw DatabaseError.executionFailed(String(cString: sqlite3_errmsg(db)))
            }
        }
        return results
    }

    public func transaction<T: Sendable>(_ block: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE TRANSACTION;")
        do {
            let value = try block()
            try execute("COMMIT;")
            return value
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    /// Flushes and truncates the SQLite WAL journal safely during Stage 3 shutdown (ADR-0046).
    public func checkpointAndFlush() throws {
        guard path != ":memory:" else { return }
        guard let db else { throw DatabaseError.openFailed("Database closed") }
        try Self.execUnchecked(db, sql: "PRAGMA wal_checkpoint(TRUNCATE);")
    }

    // MARK: - Column Readers

    public static func columnString(_ stmt: OpaquePointer, index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let cStr = sqlite3_column_text(stmt, index) else {
            return nil
        }
        return String(cString: cStr)
    }

    public static func columnInt64(_ stmt: OpaquePointer, index: Int32) -> Int64? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
        return sqlite3_column_int64(stmt, index)
    }

    public static func columnDouble(_ stmt: OpaquePointer, index: Int32) -> Double? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
        return sqlite3_column_double(stmt, index)
    }

    // MARK: - Private Helpers & Migrations

    private static let transientDestructor = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private static func bind(_ bindings: [SQLiteValue], to stmt: OpaquePointer, db: OpaquePointer) throws {
        for (idx, value) in bindings.enumerated() {
            let paramIndex = Int32(idx + 1)
            let rc: Int32
            switch value {
            case .text(let str):
                rc = sqlite3_bind_text(stmt, paramIndex, str, -1, transientDestructor)
            case .int(let intVal):
                rc = sqlite3_bind_int64(stmt, paramIndex, intVal)
            case .double(let dblVal):
                rc = sqlite3_bind_double(stmt, paramIndex, dblVal)
            case .null:
                rc = sqlite3_bind_null(stmt, paramIndex)
            }
            guard rc == SQLITE_OK else {
                throw DatabaseError.executionFailed(String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    private static func execUnchecked(_ db: OpaquePointer, sql: String) throws {
        var errPtr: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errPtr)
        if rc != SQLITE_OK {
            let msg = errPtr.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            sqlite3_free(errPtr)
            throw DatabaseError.executionFailed(msg)
        }
    }

    private static func readSchemaVersionUnchecked(_ db: OpaquePointer) throws -> Int32 {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA user_version;", -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
            throw DatabaseError.prepareFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(s) }
        guard sqlite3_step(s) == SQLITE_ROW else { return 0 }
        return sqlite3_column_int(s, 0)
    }

    private static func migrateUnchecked(_ db: OpaquePointer) throws {
        let current = try readSchemaVersionUnchecked(db)
        if current < 1 {
            try execUnchecked(db, sql: """
            BEGIN IMMEDIATE TRANSACTION;
            CREATE TABLE IF NOT EXISTS conversations (
                id TEXT PRIMARY KEY NOT NULL,
                title TEXT NOT NULL,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL,
                selected_provider_id TEXT NOT NULL,
                selected_model_key TEXT,
                generation_settings_json TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS messages (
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
            CREATE INDEX IF NOT EXISTS idx_messages_conversation_created
                ON messages(conversation_id, created_at);
            CREATE TABLE IF NOT EXISTS usage_records (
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
            CREATE INDEX IF NOT EXISTS idx_usage_timestamp ON usage_records(timestamp);
            PRAGMA user_version = 1;
            COMMIT;
            """)
        }

        let afterV1 = try readSchemaVersionUnchecked(db)
        if afterV1 < 2 {
            try execUnchecked(db, sql: """
            BEGIN IMMEDIATE TRANSACTION;
            ALTER TABLE conversations ADD COLUMN selected_model_digest TEXT;
            ALTER TABLE conversations ADD COLUMN privacy_classification TEXT NOT NULL DEFAULT 'localOnly';
            ALTER TABLE conversations ADD COLUMN parent_conversation_id TEXT;
            ALTER TABLE conversations ADD COLUMN branched_from_message_id TEXT;
            ALTER TABLE messages ADD COLUMN model_digest TEXT;
            PRAGMA user_version = 2;
            COMMIT;
            """)
        }

        let afterV2 = try readSchemaVersionUnchecked(db)
        if afterV2 < 3 {
            try execUnchecked(db, sql: """
            BEGIN IMMEDIATE TRANSACTION;
            CREATE TABLE IF NOT EXISTS benchmark_runs (
                id TEXT PRIMARY KEY NOT NULL,
                created_at REAL NOT NULL,
                provider_id TEXT NOT NULL,
                provider_name TEXT NOT NULL,
                model_key TEXT NOT NULL,
                execution_location TEXT NOT NULL,
                prompt_label TEXT NOT NULL,
                iterations INTEGER NOT NULL,
                avg_ttft_seconds REAL,
                avg_tokens_per_second REAL,
                throughput_provenance TEXT NOT NULL,
                avg_total_duration_seconds REAL NOT NULL,
                host_memory_delta_bytes INTEGER,
                details_json TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_benchmark_created ON benchmark_runs(created_at);
            PRAGMA user_version = 3;
            COMMIT;
            """)
        }

        let afterV3 = try readSchemaVersionUnchecked(db)
        if afterV3 < 4 {
            try execUnchecked(db, sql: """
            BEGIN IMMEDIATE TRANSACTION;
            ALTER TABLE messages ADD COLUMN attachments_json TEXT;
            CREATE TABLE IF NOT EXISTS kb_documents (
                id TEXT PRIMARY KEY NOT NULL,
                title TEXT NOT NULL,
                source_path TEXT,
                ingested_at REAL NOT NULL,
                byte_count INTEGER NOT NULL,
                chunk_count INTEGER NOT NULL,
                embedding_model TEXT
            );
            CREATE TABLE IF NOT EXISTS kb_chunks (
                id TEXT PRIMARY KEY NOT NULL,
                document_id TEXT NOT NULL REFERENCES kb_documents(id) ON DELETE CASCADE,
                chunk_index INTEGER NOT NULL,
                content TEXT NOT NULL,
                embedding_json TEXT
            );
            CREATE INDEX IF NOT EXISTS idx_kb_chunks_doc ON kb_chunks(document_id, chunk_index);
            PRAGMA user_version = 4;
            COMMIT;
            """)
        }

        let afterV4 = try readSchemaVersionUnchecked(db)
        if afterV4 < 5 {
            try execUnchecked(db, sql: """
            BEGIN IMMEDIATE TRANSACTION;
            ALTER TABLE messages ADD COLUMN content_parts_json TEXT;
            CREATE TABLE IF NOT EXISTS attachments (
                id TEXT PRIMARY KEY NOT NULL,
                file_name TEXT NOT NULL,
                mime_type TEXT NOT NULL,
                byte_count INTEGER NOT NULL,
                representation TEXT NOT NULL,
                relative_path TEXT NOT NULL,
                original_width INTEGER,
                original_height INTEGER,
                processed_width INTEGER,
                processed_height INTEGER,
                metadata_stripped INTEGER NOT NULL DEFAULT 0,
                was_resized INTEGER NOT NULL DEFAULT 0,
                created_at REAL NOT NULL
            );
            CREATE TABLE IF NOT EXISTS message_attachments (
                message_id TEXT NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
                attachment_id TEXT NOT NULL REFERENCES attachments(id) ON DELETE CASCADE,
                PRIMARY KEY (message_id, attachment_id)
            );
            CREATE INDEX IF NOT EXISTS idx_message_attachments_att ON message_attachments(attachment_id);
            CREATE TABLE IF NOT EXISTS multimodal_usage_records (
                id TEXT PRIMARY KEY NOT NULL,
                provider_id TEXT NOT NULL,
                provider_name TEXT NOT NULL,
                model_name TEXT NOT NULL,
                execution_location TEXT NOT NULL,
                usage_kind TEXT NOT NULL,
                quantity REAL NOT NULL,
                unit_label TEXT NOT NULL,
                estimated_cost_usd TEXT,
                timestamp REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_multimodal_usage_ts ON multimodal_usage_records(timestamp);
            PRAGMA user_version = 5;
            COMMIT;
            """)
        }
    }
}
