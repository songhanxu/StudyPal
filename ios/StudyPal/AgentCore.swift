import Foundation
import SQLite3

// MARK: - Learner Long-Term Memory

struct LearnerMemoryItem: Codable, Identifiable, Equatable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case weakness   // 薄弱点
        case preference // 学习/表达偏好
        case mastered   // 已掌握概念
        case goal       // 阶段目标

        var id: String { rawValue }

        var label: String {
            switch self {
            case .weakness: return L("薄弱点", "Weak Spot")
            case .preference: return L("学习偏好", "Preference")
            case .mastered: return L("已掌握", "Mastered")
            case .goal: return L("学习目标", "Goal")
            }
        }

        var symbol: String {
            switch self {
            case .weakness: return "exclamationmark.triangle"
            case .preference: return "slider.horizontal.3"
            case .mastered: return "checkmark.seal"
            case .goal: return "flag"
            }
        }
    }

    let id: String
    let packID: String
    let kind: Kind
    let content: String
    let createdAt: Date
}

enum LearnerMemoryStore {
    static let maxItemsPerPack = 30

    static func load(db: SQLiteDatabase, ownerID: String, packID: String) -> [LearnerMemoryItem] {
        (try? db.query("""
            SELECT id, pack_id, kind, content, created_at
            FROM learner_memory
            WHERE owner_id = ? AND pack_id = ?
            ORDER BY updated_at DESC
            LIMIT ?;
            """, bind: { stmt in
            SQLiteDatabase.bindText(stmt, 1, ownerID)
            SQLiteDatabase.bindText(stmt, 2, packID)
            sqlite3_bind_int(stmt, 3, Int32(maxItemsPerPack))
        }) { stmt in
            guard let id = SQLiteDatabase.readText(stmt, 0),
                  let pid = SQLiteDatabase.readText(stmt, 1),
                  let kindRaw = SQLiteDatabase.readText(stmt, 2),
                  let content = SQLiteDatabase.readText(stmt, 3) else { return nil }
            let kind = LearnerMemoryItem.Kind(rawValue: kindRaw) ?? .weakness
            let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4))
            return LearnerMemoryItem(id: id, packID: pid, kind: kind, content: content, createdAt: createdAt)
        }) ?? []
    }

    @discardableResult
    static func add(
        db: SQLiteDatabase,
        ownerID: String,
        packID: String,
        kind: LearnerMemoryItem.Kind,
        content: String
    ) -> LearnerMemoryItem? {
        let clean = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let clipped = String(clean.prefix(160))

        // Avoid near-duplicate entries in the same pack
        let existing = load(db: db, ownerID: ownerID, packID: packID)
        if let dup = existing.first(where: { $0.content.lowercased() == clipped.lowercased() && $0.kind == kind }) {
            let now = Date().timeIntervalSince1970
            try? db.run("UPDATE learner_memory SET updated_at = ? WHERE id = ? AND owner_id = ?;") { stmt in
                sqlite3_bind_double(stmt, 1, now)
                SQLiteDatabase.bindText(stmt, 2, dup.id)
                SQLiteDatabase.bindText(stmt, 3, ownerID)
            }
            return dup
        }

        let item = LearnerMemoryItem(
            id: "mem-\(UUID().uuidString.prefix(8))",
            packID: packID,
            kind: kind,
            content: clipped,
            createdAt: Date()
        )
        let ts = item.createdAt.timeIntervalSince1970
        try? db.run("""
            INSERT INTO learner_memory (id, owner_id, pack_id, kind, content, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?);
            """) { stmt in
            SQLiteDatabase.bindText(stmt, 1, item.id)
            SQLiteDatabase.bindText(stmt, 2, ownerID)
            SQLiteDatabase.bindText(stmt, 3, packID)
            SQLiteDatabase.bindText(stmt, 4, kind.rawValue)
            SQLiteDatabase.bindText(stmt, 5, item.content)
            sqlite3_bind_double(stmt, 6, ts)
            sqlite3_bind_double(stmt, 7, ts)
        }

        // Trim oldest beyond cap
        if existing.count >= maxItemsPerPack {
            for overflow in existing.dropFirst(maxItemsPerPack - 1) {
                delete(db: db, ownerID: ownerID, id: overflow.id)
            }
        }
        return item
    }

    static func delete(db: SQLiteDatabase, ownerID: String, id: String) {
        try? db.run("DELETE FROM learner_memory WHERE owner_id = ? AND id = ?;") { stmt in
            SQLiteDatabase.bindText(stmt, 1, ownerID)
            SQLiteDatabase.bindText(stmt, 2, id)
        }
    }

    static func clear(db: SQLiteDatabase, ownerID: String, packID: String) {
        try? db.run("DELETE FROM learner_memory WHERE owner_id = ? AND pack_id = ?;") { stmt in
            SQLiteDatabase.bindText(stmt, 1, ownerID)
            SQLiteDatabase.bindText(stmt, 2, packID)
        }
    }
}

// MARK: - Zero-Dependency Local Document RAG (Chunking + Chinese/English Hybrid Scoring)

struct RetrievedDocumentChunk: Equatable {
    let docTitle: String
    let chunkIndex: Int
    let content: String
    let score: Double
}

enum LocalDocumentRAG {
    static let targetChunkChars = 520
    static let overlapChars = 80

    static func splitIntoChunks(_ text: String) -> [String] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return [] }
        if normalized.count <= targetChunkChars { return [normalized] }

        let paragraphs = normalized
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var chunks: [String] = []
        var current = ""

        func flushCurrent() {
            let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { chunks.append(trimmed) }
            current = ""
        }

        for para in paragraphs {
            if para.count > targetChunkChars {
                flushCurrent()
                var start = para.startIndex
                while start < para.endIndex {
                    let end = para.index(start, offsetBy: targetChunkChars, limitedBy: para.endIndex) ?? para.endIndex
                    let slice = String(para[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !slice.isEmpty { chunks.append(slice) }
                    if end == para.endIndex { break }
                    start = para.index(end, offsetBy: -overlapChars, limitedBy: start) ?? end
                }
            } else if current.isEmpty {
                current = para
            } else if current.count + para.count + 2 <= targetChunkChars {
                current += "\n\n" + para
            } else {
                flushCurrent()
                current = para
            }
        }
        flushCurrent()
        return chunks
    }

    static func indexDocument(db: SQLiteDatabase, doc: StudyDocument, ownerID: String) {
        deleteChunks(db: db, docID: doc.id, ownerID: ownerID)
        let pieces = splitIntoChunks(doc.content)
        let ts = doc.createdAt.timeIntervalSince1970
        for (idx, piece) in pieces.enumerated() {
            let chunkID = "\(doc.id)#\(idx)"
            try? db.run("""
                INSERT OR REPLACE INTO document_chunks (id, doc_id, owner_id, pack_id, title, chunk_index, content, created_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?);
                """) { stmt in
                SQLiteDatabase.bindText(stmt, 1, chunkID)
                SQLiteDatabase.bindText(stmt, 2, doc.id)
                SQLiteDatabase.bindText(stmt, 3, ownerID)
                SQLiteDatabase.bindText(stmt, 4, doc.packID)
                SQLiteDatabase.bindText(stmt, 5, doc.title)
                sqlite3_bind_int(stmt, 6, Int32(idx))
                SQLiteDatabase.bindText(stmt, 7, piece)
                sqlite3_bind_double(stmt, 8, ts)
            }
        }
    }

    static func deleteChunks(db: SQLiteDatabase, docID: String, ownerID: String) {
        try? db.run("DELETE FROM document_chunks WHERE owner_id = ? AND doc_id = ?;") { stmt in
            SQLiteDatabase.bindText(stmt, 1, ownerID)
            SQLiteDatabase.bindText(stmt, 2, docID)
        }
    }

    static func retrieve(
        db: SQLiteDatabase,
        ownerID: String,
        packID: String,
        query: String,
        limit: Int = 3
    ) -> [RetrievedDocumentChunk] {
        let terms = tokenizeForSearch(query)
        guard !terms.isEmpty else { return [] }

        let rows: [(title: String, index: Int, content: String)] = (try? db.query("""
            SELECT title, chunk_index, content
            FROM document_chunks
            WHERE owner_id = ? AND pack_id = ?
            ORDER BY created_at DESC
            LIMIT 250;
            """, bind: { stmt in
            SQLiteDatabase.bindText(stmt, 1, ownerID)
            SQLiteDatabase.bindText(stmt, 2, packID)
        }) { stmt in
            guard let title = SQLiteDatabase.readText(stmt, 0),
                  let content = SQLiteDatabase.readText(stmt, 2) else { return nil }
            return (title, Int(sqlite3_column_int(stmt, 1)), content)
        }) ?? []

        guard !rows.isEmpty else { return [] }

        var scored: [RetrievedDocumentChunk] = []
        for row in rows {
            let haystack = (row.title + "\n" + row.content).lowercased()
            var hits = 0.0
            for term in terms {
                if haystack.contains(term) {
                    hits += term.count >= 3 ? 2.0 : 1.0
                }
            }
            if hits > 0 {
                let norm = hits / Double(max(1, terms.count))
                scored.append(RetrievedDocumentChunk(
                    docTitle: row.title,
                    chunkIndex: row.index,
                    content: row.content,
                    score: norm
                ))
            }
        }

        return scored
            .sorted { $0.score > $1.score }
            .prefix(limit)
            .map { $0 }
    }

    /// Extracts English words + Chinese 2-grams for zero-dependency bilingual retrieval.
    static func tokenizeForSearch(_ text: String) -> [String] {
        let lower = text.lowercased()
        var tokens = Set<String>()

        // ASCII/English words (length >= 2)
        var asciiBuf = ""
        var cjkChars: [Character] = []

        func flushASCII() {
            if asciiBuf.count >= 2 { tokens.insert(asciiBuf) }
            asciiBuf = ""
        }
        func flushCJK() {
            if cjkChars.count == 1 {
                tokens.insert(String(cjkChars[0]))
            } else if cjkChars.count >= 2 {
                for i in 0 ..< (cjkChars.count - 1) {
                    tokens.insert(String(cjkChars[i]) + String(cjkChars[i + 1]))
                }
            }
            cjkChars.removeAll()
        }

        for ch in lower {
            if ch.isASCII && (ch.isLetter || ch.isNumber) {
                flushCJK()
                asciiBuf.append(ch)
            } else if ch.unicodeScalars.first.map({ (0x4E00...0x9FFF).contains($0.value) }) == true {
                flushASCII()
                cjkChars.append(ch)
            } else {
                flushASCII()
                flushCJK()
            }
        }
        flushASCII()
        flushCJK()
        return Array(tokens)
    }
}

// MARK: - Streaming-Friendly Coach Agent Tool Calling Protocol

struct CoachAgentAction: Codable, Equatable {
    let tool: String
    let focusTopic: String?
    let topic: String?
    let count: Int?
    let minutes: Int?
    let kind: String?
    let content: String?
}

enum CoachActionParser {
    private static let marker = "<!--ACTION:"

    /// Strips any trailing `<!--ACTION:...-->` marker so the user only sees clean prose while streaming.
    static func visibleText(from raw: String) -> String {
        if let range = raw.range(of: marker) {
            return String(raw[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // Also hide partial marker prefix while streaming the last few tokens
        if let partial = raw.range(of: "<!--ACT", options: .backwards),
           raw.distance(from: partial.lowerBound, to: raw.endIndex) < 20 {
            return String(raw[..<partial.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return raw
    }

    /// Extracts visible prose + any structured tool calls emitted at the end of an assistant reply.
    static func parse(_ raw: String) -> (text: String, actions: [CoachAgentAction]) {
        var actions: [CoachAgentAction] = []
        var searchStart = raw.startIndex
        var firstMarkerStart: String.Index?

        while let start = raw.range(of: marker, range: searchStart..<raw.endIndex) {
            if firstMarkerStart == nil { firstMarkerStart = start.lowerBound }
            let jsonStart = start.upperBound
            guard let end = raw.range(of: "-->", range: jsonStart..<raw.endIndex) else { break }
            let jsonStr = String(raw[jsonStart..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let data = jsonStr.data(using: .utf8),
               let action = try? JSONDecoder().decode(CoachAgentAction.self, from: data) {
                actions.append(action)
            }
            searchStart = end.upperBound
        }

        let cleanText: String
        if let cut = firstMarkerStart {
            cleanText = String(raw[..<cut]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            cleanText = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return (cleanText, actions)
    }
}
