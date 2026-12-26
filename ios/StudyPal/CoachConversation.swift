import Foundation
import SQLite3
import Combine

/// Shared by both chat entry points. Only free-chat messages belong to this history.
@MainActor
final class CoachConversation: ObservableObject {
    @Published private(set) var messages: [CoachChatMessage] = []
    @Published private(set) var isSending = false
    @Published private(set) var streamingText = ""
    @Published var lastActionNotice: String?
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
            errorMessage = L("无法读取本机聊天记录。", "Unable to load local chat history.")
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
            errorMessage = L("无法保存消息，请检查本机存储后重试。", "Unable to save message. Please check device storage.")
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

    func sendStreaming(
        _ text: String,
        stream: @escaping @MainActor (@escaping @MainActor (String) -> Void) async throws -> String,
        onActions: (@MainActor ([CoachAgentAction]) -> String?)? = nil
    ) -> Bool {
        guard !isSending else { return false }
        do {
            try append(.init(role: .user, text: text))
        } catch {
            errorMessage = L("无法保存消息，请检查本机存储后重试。", "Unable to save message. Please check device storage.")
            return false
        }
        errorMessage = nil
        lastActionNotice = nil
        streamingText = ""
        isSending = true

        pending = Task { [weak self] in
            guard let self else { return }
            var rawBuffer = ""
            do {
                try Task.checkCancellation()
                let finalRaw = try await stream { [weak self] delta in
                    guard let self else { return }
                    rawBuffer += delta
                    self.streamingText = CoachActionParser.visibleText(from: rawBuffer)
                }
                try Task.checkCancellation()
                let parsed = CoachActionParser.parse(finalRaw)
                let visible = parsed.text.isEmpty ? finalRaw.trimmingCharacters(in: .whitespacesAndNewlines) : parsed.text
                self.streamingText = ""
                try self.append(.init(role: .assistant, text: visible))
                if !parsed.actions.isEmpty, let notice = onActions?(parsed.actions) {
                    self.lastActionNotice = notice
                }
            } catch {
                self.streamingText = ""
                guard !Task.isCancelled else { return }
                self.errorMessage = error.localizedDescription
            }
            self.isSending = false
            self.pending = nil
        }
        return true
    }

    func cancel() {
        pending?.cancel()
        pending = nil
        isSending = false
        streamingText = ""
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
            errorMessage = L("清空失败，聊天记录已保留。", "Failed to clear chat history.")
        }
    }
}
