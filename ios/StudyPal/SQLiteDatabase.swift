import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

enum DatabaseError: LocalizedError {
    case openFailed(String)
    case executeFailed(String)
    case prepareFailed(String)

    var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return L("无法打开本地数据库：\(msg)", "Could not open local database: \(msg)")
        case .executeFailed(let msg): return L("数据库写入失败：\(msg)", "Database write failed: \(msg)")
        case .prepareFailed(let msg): return L("数据库查询准备失败：\(msg)", "Database query failed: \(msg)")
        }
    }
}

/// Lightweight, zero-dependency SQLite persistence layer for 学伴.
/// Uses WAL mode, foreign-key enforcement, and strict per-user (`owner_id`) isolation.
final class SQLiteDatabase {
    static let shared: SQLiteDatabase = {
        do {
            return try SQLiteDatabase()
        } catch {
            // Fallback to in-memory database rather than crashing on launch if disk is full.
            return (try? SQLiteDatabase(path: ":memory:"))!
        }
    }()

    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "com.xueban.sqlite", qos: .userInitiated)
    let fileURL: URL?

    init(path: String? = nil) throws {
        let dbPath: String
        if let path {
            dbPath = path
            fileURL = path == ":memory:" ? nil : URL(fileURLWithPath: path)
        } else {
            let support = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let dir = support.appendingPathComponent("XueBan", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent("xueban.sqlite")
            dbPath = url.path
            fileURL = url
        }

        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        if sqlite3_open_v2(dbPath, &db, flags, nil) != SQLITE_OK {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            sqlite3_close(db)
            db = nil
            throw DatabaseError.openFailed(msg)
        }

        if let url = fileURL {
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: url.path
            )
        }

        try migrate()
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    // MARK: - Schema & Migrations

    private func migrate() throws {
        try execute("PRAGMA journal_mode = WAL;")
        try execute("PRAGMA foreign_keys = ON;")

        try execute("""
            CREATE TABLE IF NOT EXISTS users (
                id TEXT PRIMARY KEY,
                username TEXT UNIQUE,
                display_name TEXT NOT NULL,
                email TEXT,
                password_salt TEXT NOT NULL,
                password_hash TEXT NOT NULL,
                is_guest INTEGER NOT NULL DEFAULT 0,
                agreed_policy_version TEXT NOT NULL DEFAULT '1.0',
                created_at REAL NOT NULL,
                last_login_at REAL NOT NULL
            );
            """)

        try execute("""
            CREATE TABLE IF NOT EXISTS study_packs (
                id TEXT NOT NULL,
                owner_id TEXT NOT NULL,
                title TEXT NOT NULL,
                subtitle TEXT NOT NULL,
                mode TEXT NOT NULL,
                icon TEXT NOT NULL,
                is_builtin_trial INTEGER NOT NULL DEFAULT 0,
                is_hidden INTEGER NOT NULL DEFAULT 0,
                payload_json BLOB NOT NULL,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL,
                PRIMARY KEY (owner_id, id),
                FOREIGN KEY (owner_id) REFERENCES users(id) ON DELETE CASCADE
            );
            """)

        try execute("""
            CREATE TABLE IF NOT EXISTS study_progress (
                owner_id TEXT NOT NULL,
                pack_id TEXT NOT NULL,
                progress_json BLOB NOT NULL,
                updated_at REAL NOT NULL,
                PRIMARY KEY (owner_id, pack_id),
                FOREIGN KEY (owner_id) REFERENCES users(id) ON DELETE CASCADE
            );
            """)

        try execute("""
            CREATE TABLE IF NOT EXISTS study_documents (
                id TEXT PRIMARY KEY,
                owner_id TEXT NOT NULL,
                pack_id TEXT NOT NULL,
                title TEXT NOT NULL,
                filename TEXT NOT NULL,
                content TEXT NOT NULL,
                created_at REAL NOT NULL,
                FOREIGN KEY (owner_id) REFERENCES users(id) ON DELETE CASCADE
            );
            """)

        try execute("""
            CREATE TABLE IF NOT EXISTS coach_history (
                id TEXT PRIMARY KEY,
                owner_id TEXT NOT NULL,
                pack_id TEXT NOT NULL,
                kind TEXT NOT NULL,
                title TEXT NOT NULL,
                payload_json BLOB NOT NULL,
                created_at REAL NOT NULL,
                FOREIGN KEY (owner_id) REFERENCES users(id) ON DELETE CASCADE
            );
            """)

        try execute("""
            CREATE TABLE IF NOT EXISTS document_chunks (
                id TEXT PRIMARY KEY,
                doc_id TEXT NOT NULL,
                owner_id TEXT NOT NULL,
                pack_id TEXT NOT NULL,
                title TEXT NOT NULL,
                chunk_index INTEGER NOT NULL,
                content TEXT NOT NULL,
                created_at REAL NOT NULL,
                FOREIGN KEY (owner_id) REFERENCES users(id) ON DELETE CASCADE
            );
            """)

        try execute("""
            CREATE TABLE IF NOT EXISTS learner_memory (
                id TEXT PRIMARY KEY,
                owner_id TEXT NOT NULL,
                pack_id TEXT NOT NULL,
                kind TEXT NOT NULL,
                content TEXT NOT NULL,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL,
                FOREIGN KEY (owner_id) REFERENCES users(id) ON DELETE CASCADE
            );
            """)

        try execute("CREATE INDEX IF NOT EXISTS idx_packs_owner ON study_packs(owner_id);")
        try execute("CREATE INDEX IF NOT EXISTS idx_docs_owner_pack ON study_documents(owner_id, pack_id);")
        try execute("CREATE INDEX IF NOT EXISTS idx_coach_owner_pack ON coach_history(owner_id, pack_id);")
        try execute("CREATE INDEX IF NOT EXISTS idx_chunks_owner_pack ON document_chunks(owner_id, pack_id);")
        try execute("CREATE INDEX IF NOT EXISTS idx_chunks_doc ON document_chunks(doc_id);")
        try execute("CREATE INDEX IF NOT EXISTS idx_memory_owner_pack ON learner_memory(owner_id, pack_id);")
    }

    // MARK: - Low-level helpers

    func execute(_ sql: String) throws {
        try queue.sync {
            var errMsg: UnsafeMutablePointer<CChar>?
            if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
                let message = errMsg.map { String(cString: $0) } ?? "SQLite error"
                sqlite3_free(errMsg)
                throw DatabaseError.executeFailed(message)
            }
        }
    }

    func run(_ sql: String, bind: (OpaquePointer) -> Void) throws {
        try queue.sync { try runOnQueue(sql, bind: bind) }
    }

    typealias Statement = (sql: String, bind: (OpaquePointer) -> Void)

    func transaction(_ statements: [Statement]) throws {
        try queue.sync {
            try runOnQueue("BEGIN IMMEDIATE;") { _ in }
            do {
                for statement in statements {
                    try runOnQueue(statement.sql, bind: statement.bind)
                }
                try runOnQueue("COMMIT;") { _ in }
            } catch {
                try? runOnQueue("ROLLBACK;") { _ in }
                throw error
            }
        }
    }

    private func runOnQueue(_ sql: String, bind: (OpaquePointer) -> Void) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "prepare error"
            throw DatabaseError.prepareFailed(msg)
        }
        defer { sqlite3_finalize(stmt) }
        bind(stmt)
        let rc = sqlite3_step(stmt)
        if rc != SQLITE_DONE && rc != SQLITE_ROW {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "step error"
            throw DatabaseError.executeFailed(msg)
        }
    }

    func query<T>(_ sql: String, bind: (OpaquePointer) -> Void = { _ in }, row: (OpaquePointer) -> T?) throws -> [T] {
        try queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "prepare error"
                throw DatabaseError.prepareFailed(msg)
            }
            defer { sqlite3_finalize(stmt) }
            bind(stmt)
            var results: [T] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let item = row(stmt) {
                    results.append(item)
                }
            }
            return results
        }
    }

    // MARK: - Column Binding & Reading Helpers

    static func bindText(_ stmt: OpaquePointer, _ index: Int32, _ value: String?) {
        if let value {
            sqlite3_bind_text(stmt, index, value, -1, SQLITE_TRANSIENT)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    static func bindBlob(_ stmt: OpaquePointer, _ index: Int32, _ data: Data) {
        data.withUnsafeBytes { ptr in
            sqlite3_bind_blob(stmt, index, ptr.baseAddress, Int32(data.count), SQLITE_TRANSIENT)
        }
    }

    static func readText(_ stmt: OpaquePointer, _ index: Int32) -> String? {
        guard let cstr = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: cstr)
    }

    static func readBlob(_ stmt: OpaquePointer, _ index: Int32) -> Data {
        guard let ptr = sqlite3_column_blob(stmt, index) else { return Data() }
        let count = Int(sqlite3_column_bytes(stmt, index))
        return Data(bytes: ptr, count: count)
    }
}
