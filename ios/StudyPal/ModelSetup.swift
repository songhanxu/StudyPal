import CryptoKit
import Security
import SwiftUI
import UniformTypeIdentifiers

enum AIProviderMode: String, CaseIterable, Identifiable {
    case official
    case custom
    case local

    var id: String { rawValue }

    var title: String {
        switch self {
        case .official: return "官方试用"
        case .custom: return "自定义模型"
        case .local: return "端侧模型"
        }
    }

    var shortLabel: String {
        switch self {
        case .official: return "官方"
        case .custom: return "自定义"
        case .local: return "端侧"
        }
    }

    var symbol: String {
        switch self {
        case .official: return "sparkles"
        case .custom: return "slider.horizontal.3"
        case .local: return "iphone"
        }
    }

    var isCloud: Bool {
        self != .local
    }
}

struct CustomModelPreset: Identifiable, Hashable {
    let id: String
    let name: String
    let baseURL: String
    let model: String

    static let all: [CustomModelPreset] = [
        CustomModelPreset(id: "deepseek", name: "DeepSeek", baseURL: "https://api.deepseek.com/v1", model: "deepseek-chat"),
        CustomModelPreset(id: "qwen", name: "通义千问", baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1", model: "qwen-plus"),
        CustomModelPreset(id: "openai", name: "OpenAI", baseURL: "https://api.openai.com/v1", model: "gpt-4o-mini"),
        CustomModelPreset(id: "ollama", name: "本地 Ollama", baseURL: "http://127.0.0.1:11434/v1", model: "qwen2.5:7b"),
    ]
}

private enum CustomAIKeychain {
    private static let service = "com.hanxusong.studypal.ai"
    private static let apiKeyAccount = "custom_model_api_key"

    static func saveAPIKey(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: apiKeyAccount,
        ]
        SecItemDelete(query as CFDictionary)
        guard !trimmed.isEmpty else { return }
        var attrs = query
        attrs[kSecValueData as String] = Data(trimmed.utf8)
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attrs as CFDictionary, nil)
    }

    static func loadAPIKey() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: apiKeyAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let str = String(data: data, encoding: .utf8) else {
            return ""
        }
        return str
    }
}

private enum CustomOpenAIClient {
    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 90
        cfg.timeoutIntervalForResource = 120
        return URLSession(configuration: cfg)
    }()

    static func generate(
        _ request: CoachRequest,
        baseURL: String,
        apiKey: String,
        model: String
    ) async throws -> String {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedBase.isEmpty, !trimmedModel.isEmpty else {
            throw CoachError.notConfigured("请先填写自定义模型的接口地址（Base URL）和模型名称。")
        }

        let endpointString = trimmedBase.hasSuffix("/chat/completions")
            ? trimmedBase
            : "\(trimmedBase)/chat/completions"
        guard let url = URL(string: endpointString),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            throw CoachError.notConfigured("自定义模型的接口地址无效，请输入以 https:// 或 http:// 开头的地址。")
        }

        let systemPrompt = """
        你是「学伴」学习教练，善于用清晰的中文讲解任意学科知识并引导练习。
        \(request.instruction)
        """
        let maxTokens = min(max(request.maxOutputTokens ?? 1_500, 128), 4_096)

        func sendOnce(useJSONFormat: Bool) async throws -> (Int, Data) {
            var body: [String: Any] = [
                "model": trimmedModel,
                "messages": [
                    ["role": "system", "content": systemPrompt],
                    ["role": "user", "content": request.input],
                ],
                "temperature": 0.45,
                "max_tokens": maxTokens,
            ]
            if useJSONFormat {
                body["response_format"] = ["type": "json_object"]
            }

            var urlReq = URLRequest(url: url)
            urlReq.httpMethod = "POST"
            urlReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if !trimmedKey.isEmpty {
                urlReq.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
            }
            urlReq.httpBody = try JSONSerialization.data(withJSONObject: body)

            do {
                let (data, response) = try await session.data(for: urlReq)
                guard let http = response as? HTTPURLResponse else {
                    throw CoachError.remote("自定义模型返回了无效的 HTTP 响应。")
                }
                return (http.statusCode, data)
            } catch let err as CoachError {
                throw err
            } catch {
                throw CoachError.remote("无法连接自定义模型：\(error.localizedDescription)")
            }
        }

        var (status, data) = try await sendOnce(useJSONFormat: request.expectsJSON)
        if status == 400 && request.expectsJSON {
            (status, data) = try await sendOnce(useJSONFormat: false)
        }

        guard (200..<300).contains(status) else {
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let errDict = obj["error"] as? [String: Any],
               let message = errDict["message"] as? String, !message.isEmpty {
                throw CoachError.remote("自定义模型调用失败（HTTP \(status)）：\(message)")
            }
            throw CoachError.remote("自定义模型调用失败（HTTP \(status)），请检查接口地址、API Key 和模型名称。")
        }

        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw CoachError.response
        }
        let cleaned = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { throw CoachError.response }
        return cleaned
    }
}

@MainActor
final class ModelSetup: ObservableObject {
    enum Activity: Equatable {
        case downloading, installing
    }

    static let modelName = "Qwen2.5-1.5B-Instruct · Q4_K_M"
    static let fileType = UTType(filenameExtension: "gguf") ?? .data

    private static let modeDefaultsKey = "studypal.ai.providerMode"
    private static let customBaseURLKey = "studypal.ai.customBaseURL"
    private static let customModelKey = "studypal.ai.customModel"

    // MARK: - Provider Selection
    @Published var mode: AIProviderMode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: Self.modeDefaultsKey)
            if mode == .official {
                Task { await refreshOfficialStatus() }
            }
        }
    }

    // MARK: - Official Model State
    @Published private(set) var officialStatus: OfficialAIStatusDTO?
    @Published private(set) var officialStatusError: String?
    @Published private(set) var isRefreshingOfficial = false
    private var sessionToken: String?

    // MARK: - Custom Model Configuration
    @Published var customBaseURL: String
    @Published var customModel: String
    @Published var customAPIKey: String
    @Published private(set) var isTestingCustom = false
    @Published private(set) var customTestMessage: String?
    @Published private(set) var customTestError: String?

    // MARK: - On-Device Local Model State
    @Published private(set) var model: LocalModel?
    @Published private(set) var activity: Activity?
    @Published private(set) var progress: Double?
    @Published private(set) var error: String?
    private var task: Task<Void, Never>?

    init() {
        if let saved = UserDefaults.standard.string(forKey: Self.modeDefaultsKey),
           let parsed = AIProviderMode(rawValue: saved) {
            self.mode = parsed
        } else {
            self.mode = .official
        }

        self.customBaseURL = UserDefaults.standard.string(forKey: Self.customBaseURLKey) ?? ""
        self.customModel = UserDefaults.standard.string(forKey: Self.customModelKey) ?? ""
        self.customAPIKey = CustomAIKeychain.loadAPIKey()

        if let file = try? ModelFile.destination(), FileManager.default.fileExists(atPath: file.path) {
            self.model = LocalModel(file: file)
        }
    }

    // MARK: - Derived Status

    var isReady: Bool {
        switch mode {
        case .official:
            guard sessionToken != nil else { return false }
            if let status = officialStatus {
                return status.available && (status.isUnlimited || (status.remainingToday ?? 0) > 0)
            }
            return true
        case .custom:
            return !customBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                   !customModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .local:
            return model != nil
        }
    }

    var activeEngineTitle: String {
        switch mode {
        case .official:
            return officialStatus?.modelName ?? "学伴官方模型（试用）"
        case .custom:
            let name = customModel.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? "自定义模型（未配置）" : "自定义 · \(name)"
        case .local:
            return model != nil ? "端侧 · Qwen2.5-1.5B" : "端侧模型（未安装）"
        }
    }

    var activeEngineSubtitle: String {
        switch mode {
        case .official:
            if let status = officialStatus {
                if !status.available {
                    return "服务端暂未开启，可切换自定义或端侧模型"
                }
                if status.isUnlimited {
                    return "管理员不限次 · 今日已用 \(status.usedToday) 次"
                }
                return "今日剩余 \(status.remainingToday ?? 0) / \(status.dailyLimit) 次"
            }
            return "免费试用 · 每日自动重置额度"
        case .custom:
            return isReady ? "OpenAI 兼容接口 · 直连请求" : "点击配置 Base URL、API Key 与模型名"
        case .local:
            return model != nil ? "已安装 · 完全离线运行" : "需下载约 1.12 GB 模型文件"
        }
    }

    var setupHint: String {
        switch mode {
        case .official:
            if sessionToken == nil {
                return "请先登录账号后再使用官方试用模型。"
            }
            if let status = officialStatus {
                if !status.available {
                    return "官方试用模型暂未开启，请切换到自定义模型或端侧模型。"
                }
                if !status.isUnlimited && (status.remainingToday ?? 0) <= 0 {
                    return status.isGuest
                        ? "访客今日免费试用额度已用完，升级正式账号可享每日 30 次，或切换端侧/自定义模型。"
                        : "今日官方模型额度已用完，明日零点重置，也可切换端侧或自定义模型。"
                }
            }
            return "官方试用模型当前不可用，请检查网络或切换其他模型。"
        case .custom:
            return "请先在「AI 模型设置」中填写自定义模型的接口地址和模型名称。"
        case .local:
            return "请先在「AI 模型设置」中安装端侧模型，或切换到官方试用 / 自定义模型。"
        }
    }

    var privacyNotice: String {
        switch mode {
        case .official:
            return "当前使用官方云端模型，本次输入会加密发送至学伴推理代理（服务端仅统计次数，不保存你的简历或作答内容）。"
        case .custom:
            return "当前使用自定义云端模型，本次输入将由本机直接发送至你配置的接口地址，不经过学伴服务器。"
        case .local:
            return "当前使用端侧模型，所有输入与推理均在这台 iPhone 本机离线完成。"
        }
    }

    var generateButtonLabel: String {
        switch mode {
        case .official: return "使用官方模型生成"
        case .custom: return "使用自定义模型生成"
        case .local: return "在设备上生成"
        }
    }

    // MARK: - Auth & Official Status Sync

    func updateAuthToken(_ token: String?) {
        let changed = sessionToken != token
        sessionToken = token
        if token == nil {
            officialStatus = nil
            officialStatusError = nil
        } else if changed || officialStatus == nil {
            Task { await refreshOfficialStatus() }
        }
    }

    func refreshOfficialStatus() async {
        guard let token = sessionToken, !token.isEmpty else {
            officialStatus = nil
            return
        }
        isRefreshingOfficial = true
        officialStatusError = nil
        defer { isRefreshingOfficial = false }
        do {
            officialStatus = try await StudyPalAPIClient.shared.fetchOfficialAIStatus(token: token)
        } catch {
            officialStatusError = error.localizedDescription
        }
    }

    // MARK: - Custom Model Configuration

    func applyPreset(_ preset: CustomModelPreset) {
        customBaseURL = preset.baseURL
        customModel = preset.model
        saveCustomConfig()
        customTestMessage = nil
        customTestError = nil
    }

    func saveCustomConfig() {
        let cleanURL = customBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanModel = customModel.trimmingCharacters(in: .whitespacesAndNewlines)
        customBaseURL = cleanURL
        customModel = cleanModel
        UserDefaults.standard.set(cleanURL, forKey: Self.customBaseURLKey)
        UserDefaults.standard.set(cleanModel, forKey: Self.customModelKey)
        CustomAIKeychain.saveAPIKey(customAPIKey)
    }

    func testCustomConnection() async {
        saveCustomConfig()
        isTestingCustom = true
        customTestMessage = nil
        customTestError = nil
        defer { isTestingCustom = false }

        let probe = CoachRequest(
            title: "连接测试",
            instruction: "请只回复「连接成功」四个字。",
            input: "测试连接",
            maxOutputTokens: 32
        )
        do {
            let reply = try await CustomOpenAIClient.generate(
                probe,
                baseURL: customBaseURL,
                apiKey: customAPIKey,
                model: customModel
            )
            customTestMessage = "连接成功（模型回复：\(reply.prefix(30))）"
        } catch {
            customTestError = error.localizedDescription
        }
    }

    // MARK: - Unified AI Generation

    func generate(_ request: CoachRequest) async throws -> String {
        try Task.checkCancellation()
        let trimmedInput = request.input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedInput.isEmpty, trimmedInput.count <= LocalModel.maxInputCharacters else {
            throw CoachError.inputSize
        }

        switch mode {
        case .local:
            guard let localModel = model else {
                throw CoachError.notConfigured(setupHint)
            }
            return try await localModel.generate(request)

        case .official:
            guard let token = sessionToken, !token.isEmpty else {
                throw CoachError.notConfigured("请先登录账号后再使用官方试用模型。")
            }
            do {
                let response = try await StudyPalAPIClient.shared.officialAIChat(
                    token: token,
                    instruction: request.instruction,
                    input: request.input,
                    maxOutputTokens: request.maxOutputTokens,
                    jsonMode: request.expectsJSON
                )
                officialStatus = OfficialAIStatusDTO(
                    available: true,
                    modelName: response.modelName,
                    role: officialStatus?.role,
                    unlimited: response.usage.unlimited ?? officialStatus?.unlimited,
                    dailyLimit: response.usage.dailyLimit,
                    usedToday: response.usage.usedToday,
                    remainingToday: response.usage.remainingToday,
                    isGuest: officialStatus?.isGuest ?? false
                )
                return response.content
            } catch {
                // Refresh quota snapshot in case it just hit limit
                Task { await refreshOfficialStatus() }
                throw CoachError.remote(error.localizedDescription)
            }

        case .custom:
            saveCustomConfig()
            return try await CustomOpenAIClient.generate(
                request,
                baseURL: customBaseURL,
                apiKey: customAPIKey,
                model: customModel
            )
        }
    }

    // MARK: - Local Model Download & Install

    func download() {
        start(.downloading) {
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            let delegate = DownloadProgress { [weak self] progress in
                Task { @MainActor in
                    if self?.activity == .downloading { self?.progress = progress }
                }
            }
            let (temporaryFile, response) = try await session.download(from: ModelFile.downloadURL, delegate: delegate)
            defer { try? FileManager.default.removeItem(at: temporaryFile) }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ModelFile.DownloadError.response }
            try Task.checkCancellation()
            self.activity = .installing
            return try await self.install(temporaryFile, imported: false)
        }
    }

    func importFile(_ result: Result<URL, Error>) {
        start(.installing) {
            try await self.install(result.get(), imported: true)
        }
    }

    func cancelDownload() {
        if activity == .downloading { task?.cancel() }
    }

    private func start(_ phase: Activity, operation: @escaping @MainActor () async throws -> URL) {
        guard model == nil, task == nil else { return }
        error = nil
        progress = nil
        activity = phase
        task = Task {
            defer {
                activity = nil
                progress = nil
                task = nil
            }
            do {
                model = LocalModel(file: try await operation())
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    private func install(_ file: URL, imported: Bool) async throws -> URL {
        try await Task.detached(priority: .utility) {
            let scoped = imported && file.startAccessingSecurityScopedResource()
            defer { if scoped { file.stopAccessingSecurityScopedResource() } }
            return try ModelFile.install(file, imported: imported)
        }.value
    }
}

private final class DownloadProgress: NSObject, URLSessionDownloadDelegate {
    private let update: @Sendable (Double) -> Void

    init(update: @escaping @Sendable (Double) -> Void) {
        self.update = update
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {}

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        update(min(1, Double(totalBytesWritten) / Double(ModelFile.byteCount)))
    }
}

private enum ModelFile {
    enum DownloadError: LocalizedError {
        case response, weights

        var errorDescription: String? {
            switch self {
            case .response: return "模型下载失败。请稍后重试，或从「文件」导入官方 GGUF。"
            case .weights: return "模型校验失败。请重新下载官方 Qwen2.5-1.5B-Instruct Q4_K_M GGUF。"
            }
        }
    }

    static let byteCount: Int64 = 1_117_320_736
    private static let name = "qwen2.5-1.5b-instruct-q4_k_m.gguf"
    private static let sha256 = "6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e"
    static let downloadURL = URL(string: "https://modelscope.cn/models/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/master/" + name)!

    static func destination() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: false)
        return support.appendingPathComponent("Models", isDirectory: true).appendingPathComponent(name)
    }

    static func install(_ source: URL, imported: Bool) throws -> URL {
        let info = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, info.fileSize.map(Int64.init) == byteCount else {
            throw DownloadError.weights
        }
        let manager = FileManager.default
        let target = try destination()
        var folder = target.deletingLastPathComponent()
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try folder.setResourceValues(attributes)

        let candidate = folder.appendingPathComponent("installing.gguf")
        if manager.fileExists(atPath: candidate.path) { try manager.removeItem(at: candidate) }
        defer { try? manager.removeItem(at: candidate) }
        if imported {
            try manager.copyItem(at: source, to: candidate)
        } else {
            try manager.moveItem(at: source, to: candidate)
        }
        let handle = try FileHandle(forReadingFrom: candidate)
        defer { try? handle.close() }
        var hash = SHA256()
        while let bytes = try handle.read(upToCount: 1_048_576), !bytes.isEmpty {
            hash.update(data: bytes)
        }
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard digest == sha256 else { throw DownloadError.weights }
        try manager.moveItem(at: candidate, to: target)
        return target
    }
}
