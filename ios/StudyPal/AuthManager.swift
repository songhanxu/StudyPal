import CryptoKit
import Foundation
import Security
import SQLite3

struct UserAccount: Codable, Identifiable, Equatable {
    let id: String
    var username: String?
    var displayName: String
    var email: String?
    var isGuest: Bool
    var createdAt: Date
    var lastLoginAt: Date

    var badgeText: String {
        isGuest ? "访客试用" : "正式账号"
    }
}

enum AuthError: LocalizedError {
    case invalidUsername
    case weakPassword
    case usernameTaken
    case invalidCredentials
    case policyNotAgreed
    case notSignedIn

    var errorDescription: String? {
        switch self {
        case .invalidUsername: return "账号名需为 3–24 位字母、数字、下划线或邮箱。"
        case .weakPassword: return "密码至少需要 6 位字符。"
        case .usernameTaken: return "该账号名已被注册，请直接登录或更换账号名。"
        case .invalidCredentials: return "账号名或密码不正确。"
        case .policyNotAgreed: return "请先阅读并同意用户协议与隐私政策。"
        case .notSignedIn: return "当前未登录账号。"
        }
    }
}

private enum AuthKeychain {
    private static let service = "com.xueban.localstudy.auth"
    private static let activeUserKey = "active_user_id"

    static func saveActiveUserID(_ userID: String) {
        guard let data = userID.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: activeUserKey,
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attrs as CFDictionary, nil)
    }

    static func loadActiveUserID() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: activeUserKey,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func clearActiveUserID() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: activeUserKey,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

@MainActor
final class AuthManager: ObservableObject {
    @Published private(set) var currentUser: UserAccount?
    @Published private(set) var savedAccounts: [UserAccount] = []

    private let db: SQLiteDatabase
    private let persistKeychain: Bool

    init(db: SQLiteDatabase = .shared, persistKeychain: Bool = true) {
        self.db = db
        self.persistKeychain = persistKeychain
        refreshAccounts()
        restoreSession()
    }

    var isAuthenticated: Bool { currentUser != nil }

    // MARK: - Registration / Sign In / Guest

    func register(username rawUsername: String, displayName rawDisplay: String, password: String, agreedPolicy: Bool) throws {
        guard agreedPolicy else { throw AuthError.policyNotAgreed }
        let username = rawUsername.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard Self.isValidUsername(username) else { throw AuthError.invalidUsername }
        guard password.count >= 6 else { throw AuthError.weakPassword }

        if try fetchUserRow(byUsername: username) != nil {
            throw AuthError.usernameTaken
        }

        let displayName = rawDisplay.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalDisplay = displayName.isEmpty ? username : displayName
        let salt = Self.randomSalt()
        let hash = Self.hashPassword(password, salt: salt)
        let now = Date()
        let user = UserAccount(
            id: UUID().uuidString,
            username: username,
            displayName: finalDisplay,
            email: username.contains("@") ? username : nil,
            isGuest: false,
            createdAt: now,
            lastLoginAt: now
        )

        try db.run("""
            INSERT INTO users (id, username, display_name, email, password_salt, password_hash, is_guest, created_at, last_login_at)
            VALUES (?, ?, ?, ?, ?, ?, 0, ?, ?);
            """) { stmt in
            SQLiteDatabase.bindText(stmt, 1, user.id)
            SQLiteDatabase.bindText(stmt, 2, user.username)
            SQLiteDatabase.bindText(stmt, 3, user.displayName)
            SQLiteDatabase.bindText(stmt, 4, user.email)
            SQLiteDatabase.bindText(stmt, 5, salt)
            SQLiteDatabase.bindText(stmt, 6, hash)
            sqlite3_bind_double(stmt, 7, now.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 8, now.timeIntervalSince1970)
        }

        activate(user)
    }

    func signIn(username rawUsername: String, password: String) throws {
        let username = rawUsername.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !username.isEmpty, !password.isEmpty else { throw AuthError.invalidCredentials }
        guard let row = try fetchUserRow(byUsername: username) else {
            throw AuthError.invalidCredentials
        }
        let candidate = Self.hashPassword(password, salt: row.salt)
        guard Self.constantTimeEqual(candidate, row.hash) else {
            throw AuthError.invalidCredentials
        }

        let now = Date()
        try db.run("UPDATE users SET last_login_at = ? WHERE id = ?;") { stmt in
            sqlite3_bind_double(stmt, 1, now.timeIntervalSince1970)
            SQLiteDatabase.bindText(stmt, 2, row.account.id)
        }

        var account = row.account
        account.lastLoginAt = now
        activate(account)
    }

    func startGuestSession(agreedPolicy: Bool) throws {
        guard agreedPolicy else { throw AuthError.policyNotAgreed }
        // Reuse existing guest account if present so guest progress is preserved on re-entry.
        if let existing = savedAccounts.first(where: { $0.isGuest }) {
            activate(existing)
            return
        }
        let now = Date()
        let guest = UserAccount(
            id: "guest-\(UUID().uuidString)",
            username: nil,
            displayName: "访客同学",
            email: nil,
            isGuest: true,
            createdAt: now,
            lastLoginAt: now
        )
        try db.run("""
            INSERT INTO users (id, username, display_name, email, password_salt, password_hash, is_guest, created_at, last_login_at)
            VALUES (?, NULL, ?, NULL, '', '', 1, ?, ?);
            """) { stmt in
            SQLiteDatabase.bindText(stmt, 1, guest.id)
            SQLiteDatabase.bindText(stmt, 2, guest.displayName)
            sqlite3_bind_double(stmt, 3, now.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 4, now.timeIntervalSince1970)
        }
        activate(guest)
    }

    /// Seamlessly upgrades a guest account to a full registered account while keeping all packs, docs, and progress.
    func upgradeGuest(username rawUsername: String, displayName rawDisplay: String, password: String) throws {
        guard var user = currentUser, user.isGuest else { throw AuthError.notSignedIn }
        let username = rawUsername.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard Self.isValidUsername(username) else { throw AuthError.invalidUsername }
        guard password.count >= 6 else { throw AuthError.weakPassword }
        if try fetchUserRow(byUsername: username) != nil {
            throw AuthError.usernameTaken
        }

        let finalDisplay = rawDisplay.trimmingCharacters(in: .whitespacesAndNewlines)
        let display = finalDisplay.isEmpty ? username : finalDisplay
        let salt = Self.randomSalt()
        let hash = Self.hashPassword(password, salt: salt)
        let email = username.contains("@") ? username : nil

        try db.run("""
            UPDATE users
            SET username = ?, display_name = ?, email = ?, password_salt = ?, password_hash = ?, is_guest = 0
            WHERE id = ?;
            """) { stmt in
            SQLiteDatabase.bindText(stmt, 1, username)
            SQLiteDatabase.bindText(stmt, 2, display)
            SQLiteDatabase.bindText(stmt, 3, email)
            SQLiteDatabase.bindText(stmt, 4, salt)
            SQLiteDatabase.bindText(stmt, 5, hash)
            SQLiteDatabase.bindText(stmt, 6, user.id)
        }

        user.username = username
        user.displayName = display
        user.email = email
        user.isGuest = false
        activate(user)
    }

    func updateDisplayName(_ newName: String) throws {
        guard var user = currentUser else { throw AuthError.notSignedIn }
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        try db.run("UPDATE users SET display_name = ? WHERE id = ?;") { stmt in
            SQLiteDatabase.bindText(stmt, 1, clean)
            SQLiteDatabase.bindText(stmt, 2, user.id)
        }
        user.displayName = clean
        currentUser = user
        refreshAccounts()
    }

    func switchAccount(to account: UserAccount) {
        activate(account)
    }

    func signOut() {
        currentUser = nil
        if persistKeychain {
            AuthKeychain.clearActiveUserID()
        }
    }

    /// Permanently deletes the current user and cascades deletion of all owned packs, documents, progress, and history.
    func deleteCurrentAccount() throws {
        guard let user = currentUser else { throw AuthError.notSignedIn }
        try db.run("DELETE FROM users WHERE id = ?;") { stmt in
            SQLiteDatabase.bindText(stmt, 1, user.id)
        }
        signOut()
        refreshAccounts()
    }

    // MARK: - Internal

    private func activate(_ user: UserAccount) {
        currentUser = user
        if persistKeychain {
            AuthKeychain.saveActiveUserID(user.id)
        }
        refreshAccounts()
    }

    private func restoreSession() {
        guard persistKeychain, let userID = AuthKeychain.loadActiveUserID() else { return }
        currentUser = savedAccounts.first(where: { $0.id == userID })
    }

    func refreshAccounts() {
        let rows = (try? db.query("""
            SELECT id, username, display_name, email, is_guest, created_at, last_login_at
            FROM users
            ORDER BY last_login_at DESC;
            """) { stmt -> UserAccount? in
            guard let id = SQLiteDatabase.readText(stmt, 0),
                  let displayName = SQLiteDatabase.readText(stmt, 2) else { return nil }
            return UserAccount(
                id: id,
                username: SQLiteDatabase.readText(stmt, 1),
                displayName: displayName,
                email: SQLiteDatabase.readText(stmt, 3),
                isGuest: sqlite3_column_int(stmt, 4) != 0,
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5)),
                lastLoginAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 6))
            )
        }) ?? []
        savedAccounts = rows
    }

    private struct UserCredentialRow {
        let account: UserAccount
        let salt: String
        let hash: String
    }

    private func fetchUserRow(byUsername username: String) throws -> UserCredentialRow? {
        let rows = try db.query("""
            SELECT id, username, display_name, email, is_guest, created_at, last_login_at, password_salt, password_hash
            FROM users WHERE username = ? LIMIT 1;
            """, bind: { stmt in
            SQLiteDatabase.bindText(stmt, 1, username)
        }) { stmt -> UserCredentialRow? in
            guard let id = SQLiteDatabase.readText(stmt, 0),
                  let displayName = SQLiteDatabase.readText(stmt, 2),
                  let salt = SQLiteDatabase.readText(stmt, 7),
                  let hash = SQLiteDatabase.readText(stmt, 8) else { return nil }
            let account = UserAccount(
                id: id,
                username: SQLiteDatabase.readText(stmt, 1),
                displayName: displayName,
                email: SQLiteDatabase.readText(stmt, 3),
                isGuest: sqlite3_column_int(stmt, 4) != 0,
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5)),
                lastLoginAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 6))
            )
            return UserCredentialRow(account: account, salt: salt, hash: hash)
        }
        return rows.first
    }

    // MARK: - Password Hashing (Salted Stretched SHA-256)

    static func isValidUsername(_ username: String) -> Bool {
        guard username.count >= 3 && username.count <= 48 else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._@-"))
        return username.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private static func randomSalt() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func hashPassword(_ password: String, salt: String) -> String {
        var data = Data("\(salt):\(password)".utf8)
        for _ in 0..<20_000 {
            let digest = SHA256.hash(data: data)
            data = Data(digest)
        }
        return data.map { String(format: "%02x", $0) }.joined()
    }

    private static func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count { diff |= a[i] ^ b[i] }
        return diff == 0
    }
}
