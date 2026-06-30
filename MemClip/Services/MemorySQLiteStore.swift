import Foundation
import SQLite3

nonisolated final class MemorySQLiteStore {
    private let schemaVersion = 3
    private let databaseURL: URL
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(storeDirectory: URL, fileManager: FileManager = .default) {
        self.databaseURL = storeDirectory.appendingPathComponent("MemClip.sqlite")
        self.fileManager = fileManager
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
    }

    func loadItems() throws -> [MemoryItem] {
        try withDatabase { database in
            let rows = try fetchRows(
                database,
                sql: "SELECT payload FROM memories ORDER BY updatedAt DESC"
            ) { statement in
                try columnData(statement, index: 0)
            }

            return rows.compactMap { try? decoder.decode(MemoryItem.self, from: $0) }
        }
    }

    func saveItems(_ items: [MemoryItem]) throws {
        try withDatabase { database in
            try transaction(database) {
                // `saveItems` rewrites the whole table (DELETE + re-INSERT). Embeddings live
                // in a separate column that is NOT part of MemoryItem, so snapshot and restore
                // them here, otherwise every save would wipe previously computed vectors.
                let preservedEmbeddings = (try? loadEmbeddingBlobs(database)) ?? [:]

                try execute(database, sql: "DELETE FROM memory_fts")
                try execute(database, sql: "DELETE FROM memories")

                for item in items {
                    try insert(item, into: database)
                }

                guard !preservedEmbeddings.isEmpty else { return }
                for item in items {
                    if let blob = preservedEmbeddings[item.id.uuidString] {
                        try updateEmbeddingBlob(blob, for: item.id.uuidString, in: database)
                    }
                }
            }
        }
    }

    /// Stores (or overwrites) the embedding vector for a single memory.
    func saveEmbedding(_ embedding: [Float], for id: UUID) throws {
        guard !embedding.isEmpty else { return }
        let blob = Self.data(from: embedding)
        try withDatabase { database in
            try updateEmbeddingBlob(blob, for: id.uuidString, in: database)
        }
    }

    /// Loads every non-NULL embedding together with its memory id, for in-memory similarity.
    func loadEmbeddingsForSearch() throws -> [(UUID, [Float])] {
        try withDatabase { database in
            try loadEmbeddingVectors(database)
        }
    }

    /// Returns the ids of memories that already have an embedding (used to skip backfill work).
    func loadEmbeddedItemIDs() throws -> [UUID] {
        try withDatabase { database in
            try fetchRows(
                database,
                sql: "SELECT id FROM memories WHERE embedding IS NOT NULL"
            ) { statement in
                try columnUUID(statement, index: 0)
            }
        }
    }

    /// Returns memory ids matching `rawQuery`.
    ///
    /// When `queryEmbedding` is provided, a vector similarity pass (cosine over all stored
    /// embeddings, threshold 0.4, top-20) is fused with the lexical FTS5/LIKE pass using
    /// Reciprocal Rank Fusion (k = 60). When it is `nil` (no API key / offline / not yet
    /// computed), the result is lexical-only, preserving the original behaviour.
    func searchItemIDs(
        matching rawQuery: String,
        queryEmbedding: [Float]? = nil
    ) throws -> [MemoryItem.ID] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }

        return try withDatabase { database in
            let lexicalIDs = try lexicalSearch(database, query: query)

            guard let queryEmbedding, !queryEmbedding.isEmpty else {
                return lexicalIDs
            }

            let vectorIDs = (try? vectorSearch(database, queryEmbedding: queryEmbedding)) ?? []
            guard !vectorIDs.isEmpty else { return lexicalIDs }
            guard !lexicalIDs.isEmpty else { return vectorIDs }

            return Self.reciprocalRankFusion([lexicalIDs, vectorIDs])
        }
    }

    private func lexicalSearch(_ database: OpaquePointer, query: String) throws -> [MemoryItem.ID] {
        let ids = (try? searchFTS(database, query: query)) ?? []
        if !ids.isEmpty, query.count >= 3 {
            return ids
        }

        let fallbackIDs = try searchLike(database, query: query)
        return fallbackIDs.isEmpty ? ids : fallbackIDs
    }

    private func vectorSearch(
        _ database: OpaquePointer,
        queryEmbedding: [Float]
    ) throws -> [MemoryItem.ID] {
        let queryNorm = Self.norm(queryEmbedding)
        guard queryNorm > 0 else { return [] }

        let scored: [(id: UUID, score: Float)] = try loadEmbeddingVectors(database).compactMap { entry in
            let similarity = Self.cosineSimilarity(queryEmbedding, entry.1, lhsNorm: queryNorm)
            return similarity >= 0.4 ? (id: entry.0, score: similarity) : nil
        }

        return scored
            .sorted { $0.score > $1.score }
            .prefix(20)
            .map(\.id)
    }

    private func insert(_ item: MemoryItem, into database: OpaquePointer) throws {
        let payload = try encoder.encode(item)
        let searchDocument = SearchDocument(item: item)

        try withStatement(
            database,
            sql: """
            INSERT OR REPLACE INTO memories (id, createdAt, updatedAt, title, tags, payload)
            VALUES (?, ?, ?, ?, ?, ?)
            """
        ) { statement in
            try bind(item.id.uuidString, to: statement, at: 1)
            try bind(item.createdAt.timeIntervalSince1970, to: statement, at: 2)
            try bind(item.updatedAt.timeIntervalSince1970, to: statement, at: 3)
            try bind(item.title, to: statement, at: 4)
            try bind(item.insight.tags.joined(separator: " "), to: statement, at: 5)
            try bind(payload, to: statement, at: 6)
            try stepDone(statement, database: database)
        }

        try withStatement(
            database,
            sql: """
            INSERT INTO memory_fts (id, title, summary, body, tags, entities)
            VALUES (?, ?, ?, ?, ?, ?)
            """
        ) { statement in
            try bind(item.id.uuidString, to: statement, at: 1)
            try bind(searchDocument.title, to: statement, at: 2)
            try bind(searchDocument.summary, to: statement, at: 3)
            try bind(searchDocument.body, to: statement, at: 4)
            try bind(searchDocument.tags, to: statement, at: 5)
            try bind(searchDocument.entities, to: statement, at: 6)
            try stepDone(statement, database: database)
        }
    }

    // MARK: - Embedding storage

    private func updateEmbeddingBlob(
        _ blob: Data,
        for id: String,
        in database: OpaquePointer
    ) throws {
        try withStatement(
            database,
            sql: "UPDATE memories SET embedding = ? WHERE id = ?"
        ) { statement in
            try bind(blob, to: statement, at: 1)
            try bind(id, to: statement, at: 2)
            try stepDone(statement, database: database)
        }
    }

    private func loadEmbeddingBlobs(_ database: OpaquePointer) throws -> [String: Data] {
        let rows = try fetchRows(
            database,
            sql: "SELECT id, embedding FROM memories WHERE embedding IS NOT NULL"
        ) { statement -> (String, Data) in
            let id = columnText(statement, index: 0)
            let blob = try columnData(statement, index: 1)
            return (id, blob)
        }

        return Dictionary(rows, uniquingKeysWith: { _, latest in latest })
    }

    private func loadEmbeddingVectors(_ database: OpaquePointer) throws -> [(UUID, [Float])] {
        try fetchRows(
            database,
            sql: "SELECT id, embedding FROM memories WHERE embedding IS NOT NULL"
        ) { statement -> (UUID, [Float])? in
            guard let id = try? columnUUID(statement, index: 0) else { return nil }
            let blob = try columnData(statement, index: 1)
            let vector = Self.floats(from: blob)
            return vector.isEmpty ? nil : (id, vector)
        }
        .compactMap { $0 }
    }

    // MARK: - Vector math

    private static func data(from floats: [Float]) -> Data {
        floats.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    private static func floats(from data: Data) -> [Float] {
        let count = data.count / MemoryLayout<Float>.stride
        guard count > 0 else { return [] }
        // Copy bytes into a properly aligned [Float] buffer; the source Data may not be
        // 4-byte aligned, so an unaligned reinterpret-cast would be undefined behaviour.
        var values = [Float](repeating: 0, count: count)
        values.withUnsafeMutableBytes { destination in
            data.copyBytes(to: destination, count: count * MemoryLayout<Float>.stride)
        }
        return values
    }

    private static func norm(_ vector: [Float]) -> Float {
        var sum: Float = 0
        for value in vector { sum += value * value }
        return sum.squareRoot()
    }

    /// Cosine similarity. `lhsNorm` is the precomputed L2 norm of `lhs` (the query vector),
    /// reused across every candidate to avoid recomputing it per comparison.
    private static func cosineSimilarity(_ lhs: [Float], _ rhs: [Float], lhsNorm: Float) -> Float {
        guard lhs.count == rhs.count, lhsNorm > 0 else { return 0 }
        var dot: Float = 0
        var rhsSquared: Float = 0
        for index in 0..<lhs.count {
            dot += lhs[index] * rhs[index]
            rhsSquared += rhs[index] * rhs[index]
        }
        let denominator = lhsNorm * rhsSquared.squareRoot()
        return denominator > 0 ? dot / denominator : 0
    }

    /// Reciprocal Rank Fusion over several ranked id lists. Score for an id is the sum over
    /// lists of 1 / (k + rank). Ties break by best (earliest) rank, then by id for determinism.
    static func reciprocalRankFusion(_ rankings: [[UUID]], k: Double = 60) -> [UUID] {
        var scores: [UUID: Double] = [:]
        var bestRank: [UUID: Int] = [:]

        for ranking in rankings {
            for (index, id) in ranking.enumerated() {
                scores[id, default: 0] += 1.0 / (k + Double(index + 1))
                bestRank[id] = min(bestRank[id] ?? Int.max, index)
            }
        }

        return scores.keys.sorted { lhs, rhs in
            let lhsScore = scores[lhs] ?? 0
            let rhsScore = scores[rhs] ?? 0
            if lhsScore != rhsScore { return lhsScore > rhsScore }
            let lhsRank = bestRank[lhs] ?? Int.max
            let rhsRank = bestRank[rhs] ?? Int.max
            if lhsRank != rhsRank { return lhsRank < rhsRank }
            return lhs.uuidString < rhs.uuidString
        }
    }

    private func searchFTS(_ database: OpaquePointer, query: String) throws -> [MemoryItem.ID] {
        let matchQuery = ftsMatchQuery(for: query)
        guard !matchQuery.isEmpty else { return [] }

        return try fetchRows(
            database,
            sql: "SELECT id FROM memory_fts WHERE memory_fts MATCH ? ORDER BY rank LIMIT 200",
            bindings: [.text(matchQuery)]
        ) { statement in
            try columnUUID(statement, index: 0)
        }
    }

    private func searchLike(_ database: OpaquePointer, query: String) throws -> [MemoryItem.ID] {
        let pattern = "%\(escapedLikePattern(query))%"
        let bindings = Array(repeating: SQLiteBinding.text(pattern), count: 5)

        return try fetchRows(
            database,
            sql: """
            SELECT id FROM memory_fts
            WHERE title LIKE ? ESCAPE '\\'
               OR summary LIKE ? ESCAPE '\\'
               OR body LIKE ? ESCAPE '\\'
               OR tags LIKE ? ESCAPE '\\'
               OR entities LIKE ? ESCAPE '\\'
            LIMIT 200
            """,
            bindings: bindings
        ) { statement in
            try columnUUID(statement, index: 0)
        }
    }

    private func ftsMatchQuery(for query: String) -> String {
        query
            .split(whereSeparator: \.isWhitespace)
            .map { "\"\(String($0).replacingOccurrences(of: "\"", with: "\"\""))\"" }
            .joined(separator: " AND ")
    }

    private func escapedLikePattern(_ query: String) -> String {
        query
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    private func withDatabase<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
        try fileManager.createDirectory(
            at: databaseURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        var database: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(databaseURL.path, &database, flags, nil) == SQLITE_OK, let database else {
            let message = database.map(sqliteMessage) ?? "unknown SQLite open failure"
            if let database {
                sqlite3_close(database)
            }
            throw MemorySQLiteStoreError.openFailed(message)
        }

        do {
            try prepareSchema(database)
            let value = try body(database)
            sqlite3_close(database)
            return value
        } catch {
            sqlite3_close(database)
            throw error
        }
    }

    private func prepareSchema(_ database: OpaquePointer) throws {
        try execute(database, sql: "PRAGMA foreign_keys = ON")
        try execute(database, sql: "PRAGMA journal_mode = WAL")
        try resetOutdatedSchemaIfNeeded(database)
        try execute(
            database,
            sql: """
            CREATE TABLE IF NOT EXISTS memories (
                id TEXT PRIMARY KEY,
                createdAt REAL NOT NULL,
                updatedAt REAL NOT NULL,
                title TEXT NOT NULL,
                tags TEXT NOT NULL,
                payload BLOB NOT NULL,
                embedding BLOB
            )
            """
        )
        try execute(
            database,
            sql: "CREATE INDEX IF NOT EXISTS idx_memories_updatedAt ON memories(updatedAt DESC)"
        )

        if !tableExists("memory_fts", in: database) {
            let trigramSQL = """
            CREATE VIRTUAL TABLE memory_fts USING fts5(
                id UNINDEXED,
                title,
                summary,
                body,
                tags,
                entities,
                tokenize = 'trigram'
            )
            """
            let unicodeSQL = """
            CREATE VIRTUAL TABLE memory_fts USING fts5(
                id UNINDEXED,
                title,
                summary,
                body,
                tags,
                entities,
                tokenize = 'unicode61'
            )
            """
            if sqlite3_exec(database, trigramSQL, nil, nil, nil) != SQLITE_OK {
                try execute(database, sql: unicodeSQL)
            }
        }
    }

    private func resetOutdatedSchemaIfNeeded(_ database: OpaquePointer) throws {
        guard try databaseUserVersion(database) < schemaVersion else { return }
        try execute(database, sql: "DROP TABLE IF EXISTS memory_fts")
        try execute(database, sql: "DROP TABLE IF EXISTS memories")
        try execute(database, sql: "PRAGMA user_version = \(schemaVersion)")
    }

    private func databaseUserVersion(_ database: OpaquePointer) throws -> Int {
        try fetchRows(database, sql: "PRAGMA user_version") { statement in
            Int(sqlite3_column_int(statement, 0))
        }
        .first ?? 0
    }

    private func tableExists(_ tableName: String, in database: OpaquePointer) -> Bool {
        let rows = try? fetchRows(
            database,
            sql: "SELECT name FROM sqlite_master WHERE type IN ('table', 'virtual table') AND name = ? LIMIT 1",
            bindings: [.text(tableName)]
        ) { statement in
            columnText(statement, index: 0)
        }
        return rows?.isEmpty == false
    }

    private func transaction(_ database: OpaquePointer, body: () throws -> Void) throws {
        try execute(database, sql: "BEGIN IMMEDIATE TRANSACTION")
        do {
            try body()
            try execute(database, sql: "COMMIT")
        } catch {
            try? execute(database, sql: "ROLLBACK")
            throw error
        }
    }

    private func execute(_ database: OpaquePointer, sql: String) throws {
        guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else {
            throw MemorySQLiteStoreError.executeFailed(sqliteMessage(database))
        }
    }

    private func fetchRows<T>(
        _ database: OpaquePointer,
        sql: String,
        bindings: [SQLiteBinding] = [],
        row: (OpaquePointer) throws -> T
    ) throws -> [T] {
        try withStatement(database, sql: sql) { statement in
            for (index, binding) in bindings.enumerated() {
                try bind(binding, to: statement, at: Int32(index + 1))
            }

            var rows: [T] = []
            while true {
                let result = sqlite3_step(statement)
                if result == SQLITE_ROW {
                    rows.append(try row(statement))
                } else if result == SQLITE_DONE {
                    return rows
                } else {
                    throw MemorySQLiteStoreError.queryFailed(sqliteMessage(database))
                }
            }
        }
    }

    private func withStatement<T>(
        _ database: OpaquePointer,
        sql: String,
        body: (OpaquePointer) throws -> T
    ) throws -> T {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw MemorySQLiteStoreError.prepareFailed(sqliteMessage(database))
        }
        defer { sqlite3_finalize(statement) }
        return try body(statement)
    }

    private func bind(_ binding: SQLiteBinding, to statement: OpaquePointer, at index: Int32) throws {
        let result: Int32
        switch binding {
        case .text(let value):
            result = sqlite3_bind_text(statement, index, value, -1, SQLITE_TRANSIENT)
        case .double(let value):
            result = sqlite3_bind_double(statement, index, value)
        case .data(let value):
            result = value.withUnsafeBytes { buffer in
                sqlite3_bind_blob(statement, index, buffer.baseAddress, Int32(value.count), SQLITE_TRANSIENT)
            }
        }
        guard result == SQLITE_OK else {
            throw MemorySQLiteStoreError.bindFailed("SQLite bind failed at index \(index)")
        }
    }

    private func bind(_ value: String, to statement: OpaquePointer, at index: Int32) throws {
        try bind(.text(value), to: statement, at: index)
    }

    private func bind(_ value: Double, to statement: OpaquePointer, at index: Int32) throws {
        try bind(.double(value), to: statement, at: index)
    }

    private func bind(_ value: Data, to statement: OpaquePointer, at index: Int32) throws {
        try bind(.data(value), to: statement, at: index)
    }

    private func stepDone(_ statement: OpaquePointer, database: OpaquePointer) throws {
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw MemorySQLiteStoreError.queryFailed(sqliteMessage(database))
        }
    }

    private func columnData(_ statement: OpaquePointer, index: Int32) throws -> Data {
        guard let bytes = sqlite3_column_blob(statement, index) else { return Data() }
        let count = Int(sqlite3_column_bytes(statement, index))
        return Data(bytes: bytes, count: count)
    }

    private func columnText(_ statement: OpaquePointer, index: Int32) -> String {
        guard let text = sqlite3_column_text(statement, index) else { return "" }
        return String(cString: text)
    }

    private func columnUUID(_ statement: OpaquePointer, index: Int32) throws -> UUID {
        let value = columnText(statement, index: index)
        guard let id = UUID(uuidString: value) else {
            throw MemorySQLiteStoreError.queryFailed("Invalid UUID in SQLite row: \(value)")
        }
        return id
    }

    private func sqliteMessage(_ database: OpaquePointer) -> String {
        guard let message = sqlite3_errmsg(database) else { return "unknown SQLite error" }
        return String(cString: message)
    }
}

private enum SQLiteBinding {
    case text(String)
    case double(Double)
    case data(Data)
}

private enum MemorySQLiteStoreError: LocalizedError {
    case openFailed(String)
    case prepareFailed(String)
    case executeFailed(String)
    case bindFailed(String)
    case queryFailed(String)

    var errorDescription: String? {
        switch self {
        case .openFailed(let message),
             .prepareFailed(let message),
             .executeFailed(let message),
             .bindFailed(let message),
             .queryFailed(let message):
            message
        }
    }
}

nonisolated private struct SearchDocument {
    let title: String
    let summary: String
    let body: String
    let tags: String
    let entities: String

    init(item: MemoryItem) {
        title = item.title
        summary = item.insight.summary
        body = [
            item.rawText,
            item.normalizedText,
            item.insight.structuredMarkdown ?? "",
            item.userNotes,
            item.sourceURL?.absoluteString ?? "",
            item.followUps.flatMap { [$0.question, $0.answer] }.joined(separator: " "),
            item.attachments.map { [$0.filename, $0.extractedText ?? ""].joined(separator: " ") }.joined(separator: " ")
        ]
        .filter { !$0.isEmpty }
        .joined(separator: " ")
        tags = item.insight.tags.joined(separator: " ")
        entities = item.insight.entities.joined(separator: " ")
    }
}

nonisolated private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
