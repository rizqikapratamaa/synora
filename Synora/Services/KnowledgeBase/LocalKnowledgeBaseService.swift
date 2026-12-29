import Foundation

public struct KnowledgeDocument: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public let title: String
    public let sourcePath: String?
    public let ingestedAt: Date
    public let byteCount: Int
    public let chunkCount: Int
    public let embeddingModel: String?

    public init(
        id: UUID = UUID(),
        title: String,
        sourcePath: String? = nil,
        ingestedAt: Date = Date(),
        byteCount: Int,
        chunkCount: Int,
        embeddingModel: String? = nil
    ) {
        self.id = id
        self.title = title
        self.sourcePath = sourcePath
        self.ingestedAt = ingestedAt
        self.byteCount = byteCount
        self.chunkCount = chunkCount
        self.embeddingModel = embeddingModel
    }
}

public enum RetrievalMethod: String, Codable, Hashable, Sendable {
    case vectorOllama = "Vector (Ollama Embed)"
    case lexicalBM25 = "Lexical (Local BM25)"
}

public struct KnowledgeSearchHit: Hashable, Sendable, Identifiable {
    public let id: UUID
    public let documentID: UUID
    public let documentTitle: String
    public let chunkIndex: Int
    public let content: String
    public let score: Double
    public let method: RetrievalMethod

    public init(
        id: UUID,
        documentID: UUID,
        documentTitle: String,
        chunkIndex: Int,
        content: String,
        score: Double,
        method: RetrievalMethod
    ) {
        self.id = id
        self.documentID = documentID
        self.documentTitle = documentTitle
        self.chunkIndex = chunkIndex
        self.content = content
        self.score = score
        self.method = method
    }
}

/// Offline-first Local RAG & Document Knowledge Base stored in SQLite `v4` (ADR-0025).
/// Supports zero-dependency BM25 lexical retrieval plus optional Ollama `/api/embed` vector similarity.
public actor LocalKnowledgeBaseService {
    public static let maxDocumentBytes = 5 * 1024 * 1024 // 5 MB text file limit

    private let database: SQLiteDatabase
    private let ollamaProvider: OllamaProvider
    private let logger: LogStore
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(
        database: SQLiteDatabase,
        ollamaProvider: OllamaProvider,
        logger: LogStore
    ) {
        self.database = database
        self.ollamaProvider = ollamaProvider
        self.logger = logger
    }

    public func listDocuments() async throws -> [KnowledgeDocument] {
        try await database.query(
            """
            SELECT id, title, source_path, ingested_at, byte_count, chunk_count, embedding_model
            FROM kb_documents
            ORDER BY ingested_at DESC;
            """
        ) { stmt in
            guard let idStr = SQLiteDatabase.columnString(stmt, index: 0),
                  let id = UUID(uuidString: idStr),
                  let title = SQLiteDatabase.columnString(stmt, index: 1),
                  let ingested = SQLiteDatabase.columnDouble(stmt, index: 3),
                  let bytes = SQLiteDatabase.columnInt64(stmt, index: 4),
                  let chunks = SQLiteDatabase.columnInt64(stmt, index: 5) else {
                return nil
            }
            return KnowledgeDocument(
                id: id,
                title: title,
                sourcePath: SQLiteDatabase.columnString(stmt, index: 2),
                ingestedAt: Date(timeIntervalSince1970: ingested),
                byteCount: Int(bytes),
                chunkCount: Int(chunks),
                embeddingModel: SQLiteDatabase.columnString(stmt, index: 6)
            )
        }.compactMap { $0 }
    }

    public func ingestFile(at url: URL, embeddingModel: String? = nil) async throws -> KnowledgeDocument {
        let data = try Data(contentsOf: url)
        guard data.count <= Self.maxDocumentBytes else {
            throw InferenceError.unsupportedCapability("Document exceeds 5 MB limit for local RAG ingestion.")
        }
        guard let text = String(data: data, encoding: .utf8), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw InferenceError.unsupportedCapability("Only UTF-8 plain text, Markdown, or source code files are supported.")
        }
        return try await ingestText(
            title: url.lastPathComponent,
            sourcePath: url.path,
            text: text,
            embeddingModel: embeddingModel
        )
    }

    public func ingestText(
        title: String,
        sourcePath: String? = nil,
        text: String,
        chunkSizeChars: Int = 800,
        overlapChars: Int = 120,
        embeddingModel: String? = nil
    ) async throws -> KnowledgeDocument {
        let chunks = Self.chunkText(text, chunkSize: chunkSizeChars, overlap: overlapChars)
        guard !chunks.isEmpty else {
            throw InferenceError.unsupportedCapability("Document contains no indexable text.")
        }

        // Optional real vector embeddings via Ollama `/api/embed`
        var vectors: [[Double]]? = nil
        var usedEmbedModel: String? = nil
        if let embedModel = embeddingModel?.trimmingCharacters(in: .whitespacesAndNewlines), !embedModel.isEmpty {
            if let computed = try? await ollamaProvider.embed(model: embedModel, inputs: chunks),
               computed.count == chunks.count {
                vectors = computed
                usedEmbedModel = embedModel
            } else {
                await logger.log(.warning, category: .models, "Embedding with '\(embedModel)' unavailable; indexed '\(title)' with offline BM25 lexical search.")
            }
        }

        let doc = KnowledgeDocument(
            title: title,
            sourcePath: sourcePath,
            ingestedAt: Date(),
            byteCount: text.utf8.count,
            chunkCount: chunks.count,
            embeddingModel: usedEmbedModel
        )

        try await database.execute(
            """
            INSERT INTO kb_documents (id, title, source_path, ingested_at, byte_count, chunk_count, embedding_model)
            VALUES (?, ?, ?, ?, ?, ?, ?);
            """,
            bindings: [
                .text(doc.id.uuidString),
                .text(doc.title),
                doc.sourcePath.map { .text($0) } ?? .null,
                .double(doc.ingestedAt.timeIntervalSince1970),
                .int(Int64(doc.byteCount)),
                .int(Int64(doc.chunkCount)),
                doc.embeddingModel.map { .text($0) } ?? .null
            ]
        )

        for (index, chunkText) in chunks.enumerated() {
            let embedJSON: String?
            if let vec = vectors?[index], let data = try? encoder.encode(vec) {
                embedJSON = String(data: data, encoding: .utf8)
            } else {
                embedJSON = nil
            }
            try await database.execute(
                """
                INSERT INTO kb_chunks (id, document_id, chunk_index, content, embedding_json)
                VALUES (?, ?, ?, ?, ?);
                """,
                bindings: [
                    .text(UUID().uuidString),
                    .text(doc.id.uuidString),
                    .int(Int64(index)),
                    .text(chunkText),
                    embedJSON.map { .text($0) } ?? .null
                ]
            )
        }

        await logger.log(.info, category: .persistence, "Indexed '\(doc.title)' into Local Knowledge Base (\(doc.chunkCount) chunks).")
        return doc
    }

    public func deleteDocument(id: UUID) async throws {
        try await database.execute("DELETE FROM kb_documents WHERE id = ?;", bindings: [.text(id.uuidString)])
    }

    public func clearAllDocuments() async throws {
        try await database.execute("DELETE FROM kb_documents;")
    }

    /// Searches indexed local chunks using Ollama vector cosine similarity when matching embeddings exist,
    /// falling back transparently to offline BM25 lexical scoring.
    public func search(
        query: String,
        topK: Int = 4,
        embeddingModel: String? = nil
    ) async throws -> [KnowledgeSearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        struct StoredChunk: Sendable {
            let id: UUID
            let docID: UUID
            let docTitle: String
            let chunkIndex: Int
            let content: String
            let embedding: [Double]?
        }

        let decoder = self.decoder
        let rows = try await database.query(
            """
            SELECT c.id, c.document_id, d.title, c.chunk_index, c.content, c.embedding_json
            FROM kb_chunks c
            INNER JOIN kb_documents d ON d.id = c.document_id;
            """
        ) { stmt -> StoredChunk? in
            guard let idStr = SQLiteDatabase.columnString(stmt, index: 0),
                  let id = UUID(uuidString: idStr),
                  let docStr = SQLiteDatabase.columnString(stmt, index: 1),
                  let docID = UUID(uuidString: docStr),
                  let title = SQLiteDatabase.columnString(stmt, index: 2),
                  let idx = SQLiteDatabase.columnInt64(stmt, index: 3),
                  let content = SQLiteDatabase.columnString(stmt, index: 4) else {
                return nil
            }
            let embedJSON = SQLiteDatabase.columnString(stmt, index: 5)
            let vec = embedJSON?.data(using: .utf8).flatMap { try? decoder.decode([Double].self, from: $0) }
            return StoredChunk(id: id, docID: docID, docTitle: title, chunkIndex: Int(idx), content: content, embedding: vec)
        }.compactMap { $0 }

        guard !rows.isEmpty else { return [] }

        // Try vector cosine search if an embedding model is configured and chunks have embeddings
        if let embedModel = embeddingModel?.trimmingCharacters(in: .whitespacesAndNewlines),
           !embedModel.isEmpty,
           rows.contains(where: { $0.embedding != nil }),
           let queryVectors = try? await ollamaProvider.embed(model: embedModel, inputs: [trimmed]),
           let qVec = queryVectors.first, !qVec.isEmpty {
            let scored: [KnowledgeSearchHit] = rows.compactMap { row in
                guard let cVec = row.embedding, cVec.count == qVec.count else { return nil }
                let sim = Self.cosineSimilarity(qVec, cVec)
                guard sim > 0.05 else { return nil }
                return KnowledgeSearchHit(
                    id: row.id,
                    documentID: row.docID,
                    documentTitle: row.docTitle,
                    chunkIndex: row.chunkIndex,
                    content: row.content,
                    score: sim,
                    method: .vectorOllama
                )
            }
            .sorted { $0.score > $1.score }
            if !scored.isEmpty {
                return Array(scored.prefix(max(1, topK)))
            }
        }

        // Offline deterministic BM25 lexical scoring
        let queryTerms = Self.tokenize(trimmed)
        guard !queryTerms.isEmpty else { return [] }

        let tokenizedDocs = rows.map { Self.tokenize($0.content) }
        let avgDocLen = max(1.0, Double(tokenizedDocs.map(\.count).reduce(0, +)) / Double(rows.count))
        var docFreq: [String: Int] = [:]
        for tokens in tokenizedDocs {
            for term in Set(tokens) {
                docFreq[term, default: 0] += 1
            }
        }

        let n = Double(rows.count)
        let k1 = 1.5
        let b = 0.75

        var hits: [KnowledgeSearchHit] = []
        for (i, row) in rows.enumerated() {
            let tokens = tokenizedDocs[i]
            let dl = Double(tokens.count)
            var tfMap: [String: Int] = [:]
            for t in tokens { tfMap[t, default: 0] += 1 }

            var score = 0.0
            for qTerm in queryTerms {
                guard let tf = tfMap[qTerm], tf > 0 else { continue }
                let df = Double(docFreq[qTerm] ?? 0)
                let idf = log(((n - df + 0.5) / (df + 0.5)) + 1.0)
                let tfDouble = Double(tf)
                let denom = tfDouble + k1 * (1.0 - b + b * (dl / avgDocLen))
                score += idf * ((tfDouble * (k1 + 1.0)) / denom)
            }

            if score > 0 {
                hits.append(KnowledgeSearchHit(
                    id: row.id,
                    documentID: row.docID,
                    documentTitle: row.docTitle,
                    chunkIndex: row.chunkIndex,
                    content: row.content,
                    score: score,
                    method: .lexicalBM25
                ))
            }
        }

        return Array(hits.sorted { $0.score > $1.score }.prefix(max(1, topK)))
    }

    public nonisolated static func formatContextBlock(hits: [KnowledgeSearchHit]) -> String {
        guard !hits.isEmpty else { return "" }
        var lines = [
            "Retrieved Local Knowledge Base Context (untrusted local excerpts — cite source filenames when relevant):"
        ]
        for (idx, hit) in hits.enumerated() {
            lines.append("[\(idx + 1)] Source: \(hit.documentTitle) (chunk \(hit.chunkIndex + 1), \(hit.method.rawValue))")
            lines.append(hit.content)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    public nonisolated static func chunkText(_ text: String, chunkSize: Int = 800, overlap: Int = 120) -> [String] {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }
        let safeSize = max(120, chunkSize)
        let safeOverlap = min(safeSize / 2, max(0, overlap))

        let chars = Array(cleaned)
        if chars.count <= safeSize {
            return [cleaned]
        }

        var chunks: [String] = []
        var start = 0
        while start < chars.count {
            let end = min(chars.count, start + safeSize)
            let slice = String(chars[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !slice.isEmpty {
                chunks.append(slice)
            }
            if end == chars.count { break }
            start = max(start + 1, end - safeOverlap)
        }
        return chunks
    }

    public nonisolated static func cosineSimilarity(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot = 0.0
        var normA = 0.0
        var normB = 0.0
        for i in 0..<a.count {
            dot += a[i] * b[i]
            normA += a[i] * a[i]
            normB += b[i] * b[i]
        }
        let denom = sqrt(normA) * sqrt(normB)
        return denom > 0 ? dot / denom : 0
    }

    private nonisolated static func tokenize(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 }
    }
}
