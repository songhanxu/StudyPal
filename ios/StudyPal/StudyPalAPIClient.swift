import Foundation

enum StudyPalAPIError: LocalizedError {
    case invalidURL
    case unauthorized
    case server(String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return L("服务器地址无效。", "Invalid server URL.")
        case .unauthorized: return L("登录已失效，请重新登录。", "Session expired. Please sign in again.")
        case .server(let msg): return msg
        case .network(let msg): return L("无法连接服务器：\(msg)", "Unable to reach server: \(msg)")
        }
    }
}

struct AuthResponsePayload: Decodable {
    let token: String
    let user: UserAccount
}

struct MeResponsePayload: Decodable {
    let user: UserAccount
}

struct SyncPackDTO: Codable {
    let id: String
    let title: String
    let subtitle: String
    let mode: String
    let icon: String
    let isBuiltInTrial: Bool
    let isHidden: Bool
    let payloadJSON: String
    let createdAt: Double
    let updatedAt: Double
}

struct SyncProgressDTO: Codable {
    let packID: String
    let progressJSON: String
    let updatedAt: Double
}

struct SyncDocumentDTO: Codable {
    let id: String
    let packID: String
    let title: String
    let filename: String
    let content: String
    let createdAt: Double
}

struct SyncSnapshotDTO: Decodable {
    let packs: [SyncPackDTO]
    let progress: [SyncProgressDTO]
    let documents: [SyncDocumentDTO]
}

struct OfficialAIStatusDTO: Decodable, Equatable {
    let available: Bool
    let modelName: String
    let role: String?
    let unlimited: Bool?
    let dailyLimit: Int
    let usedToday: Int
    let remainingToday: Int?
    let isGuest: Bool

    var isUnlimited: Bool { unlimited == true || role == "admin" }
}

struct OfficialAIUsageDTO: Decodable, Equatable {
    let dailyLimit: Int
    let usedToday: Int
    let remainingToday: Int?
    let unlimited: Bool?
}

struct OfficialAIChatResponseDTO: Decodable {
    let content: String
    let modelName: String
    let usage: OfficialAIUsageDTO
}

final class StudyPalAPIClient {
    static let shared = StudyPalAPIClient()

    private static let baseURLDefaultsKey = "studypal.serverBaseURL"
    private let session: URLSession
    private let aiSession: URLSession
    private let decoder: JSONDecoder

    var baseURL: String {
        get {
            #if DEBUG
            if let override = UserDefaults.standard.string(forKey: Self.baseURLDefaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !override.isEmpty {
                return override.replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
            }
            #endif
            #if targetEnvironment(simulator)
            return "http://127.0.0.1:8788"
            #else
            return "https://hanxusong.asia/studypal"
            #endif
        }
        set {
            #if DEBUG
            UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.baseURLDefaultsKey)
            #endif
        }
    }

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 30
        self.session = URLSession(configuration: cfg)

        let aiCfg = URLSessionConfiguration.default
        aiCfg.timeoutIntervalForRequest = 90
        aiCfg.timeoutIntervalForResource = 120
        self.aiSession = URLSession(configuration: aiCfg)

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let str = try container.decode(String.self)
            let isoFrac = ISO8601DateFormatter()
            isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = isoFrac.date(from: str) { return d }
            let iso = ISO8601DateFormatter()
            if let d = iso.date(from: str) { return d }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO8601 date: \(str)")
        }
        self.decoder = dec
    }

    // MARK: - Auth Endpoints

    func register(username: String, displayName: String, password: String, agreedPolicy: Bool) async throws -> AuthResponsePayload {
        try await request(
            path: "/api/v1/auth/register",
            method: "POST",
            body: ["username": username, "displayName": displayName, "password": password, "agreedPolicy": agreedPolicy]
        )
    }

    func login(username: String, password: String) async throws -> AuthResponsePayload {
        try await request(
            path: "/api/v1/auth/login",
            method: "POST",
            body: ["username": username, "password": password]
        )
    }

    func createGuest(agreedPolicy: Bool) async throws -> AuthResponsePayload {
        try await request(
            path: "/api/v1/auth/guest",
            method: "POST",
            body: ["agreedPolicy": agreedPolicy]
        )
    }

    func upgradeGuest(token: String, username: String, displayName: String, password: String) async throws -> AuthResponsePayload {
        try await request(
            path: "/api/v1/auth/upgrade",
            method: "POST",
            token: token,
            body: ["username": username, "displayName": displayName, "password": password]
        )
    }

    func fetchMe(token: String) async throws -> UserAccount {
        let resp: MeResponsePayload = try await request(path: "/api/v1/auth/me", method: "GET", token: token)
        return resp.user
    }

    func updateDisplayName(token: String, displayName: String) async throws -> UserAccount {
        let resp: MeResponsePayload = try await request(
            path: "/api/v1/auth/me",
            method: "PATCH",
            token: token,
            body: ["displayName": displayName]
        )
        return resp.user
    }

    func logout(token: String) async {
        let _: [String: Bool]? = try? await request(path: "/api/v1/auth/logout", method: "POST", token: token)
    }

    func deleteAccount(token: String) async throws {
        let _: [String: Bool] = try await request(path: "/api/v1/auth/me", method: "DELETE", token: token)
    }

    // MARK: - Cloud Sync Endpoints

    func fetchSnapshot(token: String) async throws -> SyncSnapshotDTO {
        try await request(path: "/api/v1/sync/snapshot", method: "GET", token: token)
    }

    func upsertPack(token: String, pack: SyncPackDTO) async throws {
        let encodedID = pack.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? pack.id
        let _: [String: Bool] = try await requestEncodable(path: "/api/v1/sync/packs/\(encodedID)", method: "PUT", token: token, body: pack)
    }

    func deletePack(token: String, packID: String) async throws {
        let encodedID = packID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? packID
        let _: [String: Bool] = try await request(path: "/api/v1/sync/packs/\(encodedID)", method: "DELETE", token: token)
    }

    func upsertProgress(token: String, packID: String, progressJSON: String) async throws {
        let encodedID = packID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? packID
        let _: [String: Bool] = try await request(
            path: "/api/v1/sync/progress/\(encodedID)",
            method: "PUT",
            token: token,
            body: ["progressJSON": progressJSON]
        )
    }

    func upsertDocument(token: String, doc: SyncDocumentDTO) async throws {
        let encodedID = doc.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? doc.id
        let _: [String: Bool] = try await requestEncodable(path: "/api/v1/sync/documents/\(encodedID)", method: "PUT", token: token, body: doc)
    }

    func deleteDocument(token: String, docID: String) async throws {
        let encodedID = docID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? docID
        let _: [String: Bool] = try await request(path: "/api/v1/sync/documents/\(encodedID)", method: "DELETE", token: token)
    }

    // MARK: - Official AI Proxy Endpoints

    func fetchOfficialAIStatus(token: String) async throws -> OfficialAIStatusDTO {
        try await request(path: "/api/v1/ai/status", method: "GET", token: token)
    }

    func officialAIChat(
        token: String,
        instruction: String,
        input: String,
        maxOutputTokens: Int?,
        jsonMode: Bool
    ) async throws -> OfficialAIChatResponseDTO {
        var payload: [String: Any] = [
            "instruction": instruction,
            "input": input,
            "jsonMode": jsonMode,
        ]
        if let maxOutputTokens {
            payload["maxOutputTokens"] = maxOutputTokens
        }
        let bodyData = try JSONSerialization.data(withJSONObject: payload)
        return try await perform(
            path: "/api/v1/ai/chat",
            method: "POST",
            token: token,
            bodyData: bodyData,
            using: aiSession
        )
    }

    func officialAIChatStream(
        token: String,
        instruction: String,
        input: String,
        maxOutputTokens: Int?,
        jsonMode: Bool,
        onDelta: @escaping @MainActor (String) -> Void
    ) async throws -> (content: String, modelName: String?, usage: OfficialAIUsageDTO?) {
        guard let url = URL(string: "\(baseURL)/api/v1/ai/chat/stream") else {
            throw StudyPalAPIError.invalidURL
        }
        var payload: [String: Any] = [
            "instruction": instruction,
            "input": input,
            "jsonMode": jsonMode,
            "stream": true,
        ]
        if let maxOutputTokens {
            payload["maxOutputTokens"] = maxOutputTokens
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue(AppLanguageManager.currentResolved.acceptLanguageHeader, forHTTPHeaderField: "Accept-Language")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await aiSession.bytes(for: req)
        } catch {
            throw StudyPalAPIError.network(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw StudyPalAPIError.network(L("无效的服务器响应", "Invalid server response"))
        }
        guard (200..<300).contains(http.statusCode) else {
            var errBytes = Data()
            for try await b in bytes { errBytes.append(b) }
            if let errObj = try? JSONSerialization.jsonObject(with: errBytes) as? [String: Any],
               let msg = errObj["error"] as? String {
                throw StudyPalAPIError.server(msg)
            }
            if http.statusCode == 401 { throw StudyPalAPIError.unauthorized }
            throw StudyPalAPIError.server(L("请求失败（HTTP \(http.statusCode)）", "Request failed (HTTP \(http.statusCode))"))
        }

        var accumulated = ""
        var modelName: String?
        var usage: OfficialAIUsageDTO?

        for try await rawLine in bytes.lines {
            try Task.checkCancellation()
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("data:") else { continue }
            let dataStr = line.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !dataStr.isEmpty, dataStr != "[DONE]",
                  let data = dataStr.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            if let errMsg = obj["error"] as? String, !errMsg.isEmpty {
                throw StudyPalAPIError.server(errMsg)
            }
            if let delta = obj["delta"] as? String, !delta.isEmpty {
                accumulated += delta
                await onDelta(delta)
            }
            if let name = obj["modelName"] as? String {
                modelName = name
            }
            if let usageObj = obj["usage"],
               let usageData = try? JSONSerialization.data(withJSONObject: usageObj),
               let decodedUsage = try? decoder.decode(OfficialAIUsageDTO.self, from: usageData) {
                usage = decodedUsage
            }
        }

        let cleaned = accumulated.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            throw StudyPalAPIError.server(L("官方模型未返回有效文本，请重试。", "Official AI returned empty text. Please try again."))
        }
        return (cleaned, modelName, usage)
    }

    // MARK: - Core HTTP

    private func request<T: Decodable>(
        path: String,
        method: String,
        token: String? = nil,
        body: [String: Any]? = nil
    ) async throws -> T {
        let bodyData = try body.map { try JSONSerialization.data(withJSONObject: $0) }
        return try await perform(path: path, method: method, token: token, bodyData: bodyData, using: session)
    }

    private func requestEncodable<T: Decodable, B: Encodable>(
        path: String,
        method: String,
        token: String? = nil,
        body: B
    ) async throws -> T {
        let bodyData = try JSONEncoder().encode(body)
        return try await perform(path: path, method: method, token: token, bodyData: bodyData, using: session)
    }

    private func perform<T: Decodable>(
        path: String,
        method: String,
        token: String?,
        bodyData: Data?,
        using targetSession: URLSession
    ) async throws -> T {
        guard let url = URL(string: "\(baseURL)\(path)") else {
            throw StudyPalAPIError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(AppLanguageManager.currentResolved.acceptLanguageHeader, forHTTPHeaderField: "Accept-Language")
        if let token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let bodyData {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = bodyData
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await targetSession.data(for: req)
        } catch {
            throw StudyPalAPIError.network(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw StudyPalAPIError.network(L("无效的服务器响应", "Invalid server response"))
        }

        if http.statusCode == 401 {
            if let errObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let msg = errObj["error"] as? String {
                throw StudyPalAPIError.server(msg)
            }
            throw StudyPalAPIError.unauthorized
        }

        guard (200..<300).contains(http.statusCode) else {
            if let errObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let msg = errObj["error"] as? String {
                throw StudyPalAPIError.server(msg)
            }
            throw StudyPalAPIError.server(L("请求失败（HTTP \(http.statusCode)）", "Request failed (HTTP \(http.statusCode))"))
        }

        return try decoder.decode(T.self, from: data)
    }
}
