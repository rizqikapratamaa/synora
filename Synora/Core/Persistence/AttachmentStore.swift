import Foundation

/// Stores multimodal attachment binaries externally on disk while tracking ownership and reference counts
/// inside SQLite `v5` (`attachments` + `message_attachments`) so shared branch attachments are never orphaned
/// or prematurely deleted (ADR-0027).
public actor AttachmentStore {
    public let baseDirectory: URL
    private let database: SQLiteDatabase
    private let fileManager = FileManager.default

    public static func defaultDirectory() throws -> URL {
        let appSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let dir = appSupport.appendingPathComponent("Synora/Attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public init(database: SQLiteDatabase, baseDirectory: URL) throws {
        self.database = database
        self.baseDirectory = baseDirectory
        try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
    }

    /// Saves binary data to external storage and registers its metadata row in SQLite.
    public func store(
        data: Data,
        reference: StoredAttachmentReference
    ) async throws -> StoredAttachmentReference {
        let safeExt = Self.extensionForMIME(reference.mimeType)
        let relativeName = "\(reference.id.uuidString).\(safeExt)"
        let fileURL = baseDirectory.appendingPathComponent(relativeName)
        try data.write(to: fileURL, options: .atomic)

        try await database.execute(
            """
            INSERT OR REPLACE INTO attachments (
                id, file_name, mime_type, byte_count, representation, relative_path,
                original_width, original_height, processed_width, processed_height,
                metadata_stripped, was_resized, created_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """,
            bindings: [
                .text(reference.id.uuidString),
                .text(reference.fileName),
                .text(reference.mimeType),
                .int(Int64(data.count)),
                .text(reference.representation.rawValue),
                .text(relativeName),
                reference.originalDimensions.map { .int(Int64($0.width)) } ?? .null,
                reference.originalDimensions.map { .int(Int64($0.height)) } ?? .null,
                reference.processedDimensions.map { .int(Int64($0.width)) } ?? .null,
                reference.processedDimensions.map { .int(Int64($0.height)) } ?? .null,
                .int(reference.metadataStripped ? 1 : 0),
                .int(reference.wasResized ? 1 : 0),
                .double(Date().timeIntervalSince1970)
            ]
        )
        return reference
    }

    /// Links an attachment to a persisted message (supports multi-branch reference sharing).
    public func link(attachmentID: UUID, toMessageID messageID: UUID) async throws {
        try await database.execute(
            "INSERT OR IGNORE INTO message_attachments (message_id, attachment_id) VALUES (?, ?);",
            bindings: [.text(messageID.uuidString), .text(attachmentID.uuidString)]
        )
    }

    public func referenceCount(for attachmentID: UUID) async throws -> Int {
        let rows = try await database.query(
            "SELECT COUNT(*) FROM message_attachments WHERE attachment_id = ?;",
            bindings: [.text(attachmentID.uuidString)]
        ) { stmt in
            Int(SQLiteDatabase.columnInt64(stmt, index: 0) ?? 0)
        }
        return rows.first ?? 0
    }

    public func loadData(for attachmentID: UUID) async throws -> Data? {
        let paths = try await database.query(
            "SELECT relative_path FROM attachments WHERE id = ?;",
            bindings: [.text(attachmentID.uuidString)]
        ) { stmt in
            SQLiteDatabase.columnString(stmt, index: 0)
        }.compactMap { $0 }

        guard let rel = paths.first else { return nil }
        let url = baseDirectory.appendingPathComponent(rel)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    /// Prunes ONLY attachments with zero remaining message references so shared branch attachments remain intact.
    public func pruneOrphanedAttachments() async throws -> Int {
        let orphans = try await database.query(
            """
            SELECT a.id, a.relative_path
            FROM attachments a
            LEFT JOIN message_attachments ma ON ma.attachment_id = a.id
            WHERE ma.attachment_id IS NULL;
            """
        ) { stmt -> (String, String)? in
            guard let id = SQLiteDatabase.columnString(stmt, index: 0),
                  let path = SQLiteDatabase.columnString(stmt, index: 1) else { return nil }
            return (id, path)
        }.compactMap { $0 }

        for (id, rel) in orphans {
            let url = baseDirectory.appendingPathComponent(rel)
            try? fileManager.removeItem(at: url)
            try await database.execute("DELETE FROM attachments WHERE id = ?;", bindings: [.text(id)])
        }
        return orphans.count
    }

    public func totalStorageBytes() -> Int64 {
        guard let items = try? fileManager.contentsOfDirectory(
            at: baseDirectory,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else {
            return 0
        }
        return items.reduce(Int64(0)) { sum, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            return sum + size
        }
    }

    private static func extensionForMIME(_ mime: String) -> String {
        switch mime.lowercased() {
        case "image/png": "png"
        case "image/jpeg": "jpg"
        case "image/webp": "webp"
        case "image/heic": "heic"
        case "image/gif": "gif"
        case "audio/wav", "audio/x-wav": "wav"
        case "audio/mpeg": "mp3"
        case "audio/mp4", "audio/m4a": "m4a"
        case "application/pdf": "pdf"
        default: "bin"
        }
    }
}
