import Foundation
import SQLite3
import Combine

/// Shared by both chat entry points. Only free-chat messages belong to this history.
@MainActor
final class CoachConversation: ObservableObject {
    @Published private(set) var messages: [CoachChatMessage] = []
    @Published private(set) var isSending = false
    @Published var errorMessage: String?
    private let db: SQLiteDatabase
    private let ownerID: String
    private let packID: String
    private var pending: Task<Void, Never>?

    init(db: SQLiteDatabase, ownerID: String, packID: String) {
        self.db = db
        self.ownerID = ownerID
        self.packID = packID
        do {
            messages = try db.query("""
                SELECT payload_json FROM coach_history
                WHERE owner_id = ? AND pack_id = ? AND kind = 'freeChat'
                ORDER BY rowid;
                """, bind: { stmt in
                SQLiteDatabase.bindText(stmt, 1, ownerID)
                SQLiteDatabase.bindText(stmt, 2, packID)
            }) { stmt in
                try? JSONDecoder().decode(CoachChatMessage.self, from: SQLiteDatabase.readBlob(stmt, 0))
            }
        } catch {
            errorMessage = "无法读取本机聊天记录。"
        }
    }

    private func append(_ message: CoachChatMessage) throws {
        let data = try JSONEncoder().encode(message)
        try db.run("""
            INSERT INTO coach_history (id, owner_id, pack_id, kind, title, payload_json, created_at)
            VALUES (?, ?, ?, 'freeChat', '', ?, ?);
            """) { stmt in
            SQLiteDatabase.bindText(stmt, 1, message.id.uuidString)
            SQLiteDatabase.bindText(stmt, 2, ownerID)
            SQLiteDatabase.bindText(stmt, 3, packID)
            SQLiteDatabase.bindBlob(stmt, 4, data)
            sqlite3_bind_double(stmt, 5, Date().timeIntervalSince1970)
        }
        messages.append(message)
    }

    func send(_ text: String, generate: @escaping @MainActor () async throws -> String) -> Bool {
        guard !isSending else { return false }
        do {
            try append(.init(role: .user, text: text))
        } catch {
            errorMessage = "无法保存消息，请检查本机存储后重试。"
            return false
        }
        errorMessage = nil
        isSending = true
        pending = Task { [weak self] in
            do {
                try Task.checkCancellation()
                let reply = try await generate()
                try Task.checkCancellation()
                try self?.append(.init(role: .assistant, text: reply))
            } catch {
                guard !Task.isCancelled else { return }
                self?.errorMessage = error.localizedDescription
            }
            self?.isSending = false
            self?.pending = nil
        }
        return true
    }

    func cancel() {
        pending?.cancel()
        pending = nil
        isSending = false
    }

    static func eraseHistory(db: SQLiteDatabase, ownerID: String, packID: String) throws {
        try db.run("DELETE FROM coach_history WHERE owner_id = ? AND pack_id = ? AND kind = 'freeChat';") { stmt in
            SQLiteDatabase.bindText(stmt, 1, ownerID)
            SQLiteDatabase.bindText(stmt, 2, packID)
        }
    }

    func clear() {
        do {
            try Self.eraseHistory(db: db, ownerID: ownerID, packID: packID)
            cancel()
            messages.removeAll()
            errorMessage = nil
        } catch {
            errorMessage = "清空失败，聊天记录已保留。"
        }
    }
}
