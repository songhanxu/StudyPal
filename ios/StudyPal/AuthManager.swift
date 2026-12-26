import Foundation
import Security
import SQLite3

struct UserAccount: Codable, Identifiable, Equatable {
    let id: String
    var username: String?
    var displayName: String
    var email: String?
    var isGuest: Bool
    var role: String?
    var createdAt: Date
    var lastLoginAt: Date

    var isAdmin: Bool { role == "admin" }

    var badgeText: String {
        if isAdmin { return L("管理员", "Admin") }
        return isGuest ? L("访客试用", "Guest") : L("正式账号", "Member")
    }
}

enum AuthError: LocalizedError {
    case invalidUsername
    case weakPassword
    case policyNotAgreed
    case notSignedIn

    var errorDescription: String? {
        switch self {
        case .invalidUsername: return L("账号名需为 3–48 位字母、数字、下划线或邮箱。", "Username must be 3–48 characters (letters, numbers, underscore, or email).")
        case .weakPassword: return L("密码至少需要 6 位字符。", "Password must be at least 6 characters.")
        case .policyNotAgreed: return L("请先阅读并同意用户协议与隐私政策。", "Please read and agree to the Terms of Service and Privacy Policy first.")
        case .notSignedIn: return L("当前未登录账号。", "You are not signed in.")
        }
    }
}

private enum AuthKeychain {
    private static let service = "com.hanxusong.studypal.auth"
    private static let tokenKey = "session_token"
    private static let userKey = "cached_user"

    static func save(_ data: Data, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attrs as CFDictionary, nil)
    }

    static func load(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return data
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func saveSession(token: String, user: UserAccount) {
        save(Data(token.utf8), account: tokenKey)
        if let userData = try? JSONEncoder().encode(user) {
            save(userData, account: userKey)
        }
    }

    static func loadSession() -> (token: String, user: UserAccount)? {
        guard let tokenData = load(account: tokenKey),
              let token = String(data: tokenData, encoding: .utf8),
              !token.isEmpty,
              let userData = load(account: userKey),
              let user = try? JSONDecoder().decode(UserAccount.self, from: userData) else {
            return nil
        }
        return (token, user)
    }

    static func clearSession() {
        delete(account: tokenKey)
        delete(account: userKey)
    }
}

/// Manages server-verified authentication (registration, login, guest upgrade, logout, deletion)
/// with Keychain session persistence and local SQLite cache user binding.
@MainActor
final class AuthManager: ObservableObject {
    @Published private(set) var currentUser: UserAccount?
    @Published private(set) var sessionToken: String?
    @Published private(set) var isBusy = false

    private let api: StudyPalAPIClient
    private let db: SQLiteDatabase

    init(api: StudyPalAPIClient = .shared, db: SQLiteDatabase = .shared) {
        self.api = api
        self.db = db
        restoreSession()
    }

    var isAuthenticated: Bool { currentUser != nil && sessionToken != nil }

    // MARK: - Server-Verified Auth Flows

    func register(username rawUsername: String, displayName rawDisplay: String, password: String, agreedPolicy: Bool) async throws {
        guard agreedPolicy else { throw AuthError.policyNotAgreed }
        let username = rawUsername.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard Self.isValidUsername(username) else { throw AuthError.invalidUsername }
        guard password.count >= 6 else { throw AuthError.weakPassword }

        isBusy = true
        defer { isBusy = false }

        let resp = try await api.register(
            username: username,
            displayName: rawDisplay.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password,
            agreedPolicy: agreedPolicy
        )
        activate(token: resp.token, user: resp.user)
    }

    func signIn(username rawUsername: String, password: String) async throws {
        let username = rawUsername.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !username.isEmpty, !password.isEmpty else {
            throw StudyPalAPIError.server(L("请输入账号名和密码", "Please enter username and password."))
        }

        isBusy = true
        defer { isBusy = false }

        let resp = try await api.login(username: username, password: password)
        activate(token: resp.token, user: resp.user)
    }

    func startGuestSession(agreedPolicy: Bool) async throws {
        guard agreedPolicy else { throw AuthError.policyNotAgreed }
        isBusy = true
        defer { isBusy = false }

        let resp = try await api.createGuest(agreedPolicy: agreedPolicy)
        activate(token: resp.token, user: resp.user)
    }

    func upgradeGuest(username rawUsername: String, displayName rawDisplay: String, password: String) async throws {
        guard let token = sessionToken, let user = currentUser, user.isGuest else {
            throw AuthError.notSignedIn
        }
        let username = rawUsername.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard Self.isValidUsername(username) else { throw AuthError.invalidUsername }
        guard password.count >= 6 else { throw AuthError.weakPassword }

        isBusy = true
        defer { isBusy = false }

        let resp = try await api.upgradeGuest(
            token: token,
            username: username,
            displayName: rawDisplay.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password
        )
        activate(token: resp.token, user: resp.user)
    }

    func updateDisplayName(_ newName: String) async throws {
        guard let token = sessionToken else { throw AuthError.notSignedIn }
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }

        isBusy = true
        defer { isBusy = false }

        let updated = try await api.updateDisplayName(token: token, displayName: clean)
        activate(token: token, user: updated)
    }

    func signOut() async {
        let token = sessionToken
        currentUser = nil
        sessionToken = nil
        AuthKeychain.clearSession()
        if let token {
            await api.logout(token: token)
        }
    }

    func deleteCurrentAccount() async throws {
        guard let token = sessionToken, let user = currentUser else { throw AuthError.notSignedIn }
        isBusy = true
        defer { isBusy = false }

        try await api.deleteAccount(token: token)
        // Also wipe local SQLite cache for this user.
        try? db.run("DELETE FROM users WHERE id = ?;") { stmt in
            SQLiteDatabase.bindText(stmt, 1, user.id)
        }
        currentUser = nil
        sessionToken = nil
        AuthKeychain.clearSession()
    }

    // MARK: - Session Restore & Server Verification

    private func restoreSession() {
        guard let saved = AuthKeychain.loadSession() else { return }
        ensureLocalCacheUserRow(saved.user)
        sessionToken = saved.token
        currentUser = saved.user

        // Background verification against the server; revoke local session only on explicit 401.
        Task {
            do {
                let fresh = try await api.fetchMe(token: saved.token)
                activate(token: saved.token, user: fresh)
            } catch StudyPalAPIError.unauthorized {
                currentUser = nil
                sessionToken = nil
                AuthKeychain.clearSession()
            } catch {
                // Keep cached session when offline so local study & on-device AI remain usable.
            }
        }
    }

    private func activate(token: String, user: UserAccount) {
        ensureLocalCacheUserRow(user)
        sessionToken = token
        currentUser = user
        AuthKeychain.saveSession(token: token, user: user)
    }

    /// Ensures a shadow row exists in the local SQLite cache so foreign keys (`owner_id`) stay valid.
    /// Passwords are never stored locally.
    private func ensureLocalCacheUserRow(_ user: UserAccount) {
        try? db.run("""
            INSERT INTO users (id, username, display_name, email, password_salt, password_hash, is_guest, created_at, last_login_at)
            VALUES (?, ?, ?, ?, '', '', ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                username = excluded.username,
                display_name = excluded.display_name,
                email = excluded.email,
                is_guest = excluded.is_guest,
                last_login_at = excluded.last_login_at;
            """) { stmt in
            SQLiteDatabase.bindText(stmt, 1, user.id)
            SQLiteDatabase.bindText(stmt, 2, user.username)
            SQLiteDatabase.bindText(stmt, 3, user.displayName)
            SQLiteDatabase.bindText(stmt, 4, user.email)
            sqlite3_bind_int(stmt, 5, user.isGuest ? 1 : 0)
            sqlite3_bind_double(stmt, 6, user.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 7, user.lastLoginAt.timeIntervalSince1970)
        }
    }

    static func isValidUsername(_ username: String) -> Bool {
        guard username.count >= 3 && username.count <= 48 else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._@-"))
        return username.unicodeScalars.allSatisfy { allowed.contains($0) }
    }
}
