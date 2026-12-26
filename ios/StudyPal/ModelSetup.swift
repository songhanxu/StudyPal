import CryptoKit
import Security
import SwiftUI
import UniformTypeIdentifiers

enum AIProviderMode: String, CaseIterable, Identifiable {
    case auto
    case official
    case custom
    case local

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return L("智能路由", "Auto")
        case .official: return L("官方试用", "Official")
        case .custom: return L("自定义模型", "Custom")
        case .local: return L("端侧模型", "On-Device")
        }
    }

    var shortLabel: String {
        switch self {
        case .auto: return L("智能", "Auto")
        case .official: return L("官方", "Official")
        case .custom: return L("自定义", "Custom")
        case .local: return L("端侧", "Local")
        }
    }

    var symbol: String {
        switch self {
        case .auto: return "bolt.badge.automatic"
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

    static var all: [CustomModelPreset] {
        [
            CustomModelPreset(id: "deepseek", name: "DeepSeek", baseURL: "https://api.deepseek.com/v1", model: "deepseek-chat"),
            CustomModelPreset(id: "qwen", name: L("通义千问", "Qwen"), baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1", model: "qwen-plus"),
            CustomModelPreset(id: "openai", name: "OpenAI", baseURL: "https://api.openai.com/v1", model: "gpt-4o-mini"),
            CustomModelPreset(id: "ollama", name: L("本地 Ollama", "Local Ollama"), baseURL: "http://127.0.0.1:11434/v1", model: "qwen2.5:7b"),
        ]
    }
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
            throw CoachError.notConfigured(L(
                "请先填写自定义模型的接口地址（Base URL）和模型名称。",
                "Please enter your custom model Base URL and model name first."
            ))
        }

        let endpointString = trimmedBase.hasSuffix("/chat/completions")
            ? trimmedBase
            : "\(trimmedBase)/chat/completions"
        guard let url = URL(string: endpointString),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            throw CoachError.notConfigured(L(
                "自定义模型的接口地址无效，请输入以 https:// 或 http:// 开头的地址。",
                "Invalid Base URL. Please enter a URL starting with https:// or http://."
            ))
        }

        let persona = L(
            "你是「学伴」学习教练，善于用清晰的中文讲解任意学科知识并引导练习。",
            "You are StudyPal AI Coach, skilled at explaining any subject clearly in English and guiding practice."
        )
        let systemPrompt = """
        \(persona)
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
                    throw CoachError.remote(L("自定义模型返回了无效的 HTTP 响应。", "Custom model returned an invalid HTTP response."))
                }
                return (http.statusCode, data)
            } catch let err as CoachError {
                throw err
            } catch {
                throw CoachError.remote(L("无法连接自定义模型：\(error.localizedDescription)", "Could not reach custom model: \(error.localizedDescription)"))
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
                throw CoachError.remote(L("自定义模型调用失败（HTTP \(status)）：\(message)", "Custom model error (HTTP \(status)): \(message)"))
            }
            throw CoachError.remote(L(
                "自定义模型调用失败（HTTP \(status)），请检查接口地址、API Key 和模型名称。",
                "Custom model error (HTTP \(status)). Please check Base URL, API Key, and model name."
            ))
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

    static func generateStream(
        _ request: CoachRequest,
        baseURL: String,
        apiKey: String,
        model: String,
        onDelta: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedBase.isEmpty, !trimmedModel.isEmpty else {
            throw CoachError.notConfigured(L(
                "请先填写自定义模型的接口地址（Base URL）和模型名称。",
                "Please enter your custom model Base URL and model name first."
            ))
        }

        let endpointString = trimmedBase.hasSuffix("/chat/completions")
            ? trimmedBase
            : "\(trimmedBase)/chat/completions"
        guard let url = URL(string: endpointString),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            throw CoachError.notConfigured(L(
                "自定义模型的接口地址无效，请输入以 https:// 或 http:// 开头的地址。",
                "Invalid Base URL. Please enter a URL starting with https:// or http://."
            ))
        }

        let persona = L(
            "你是「学伴」学习教练，善于用清晰的中文讲解任意学科知识并引导练习。",
            "You are StudyPal AI Coach, skilled at explaining any subject clearly in English and guiding practice."
        )
        let systemPrompt = """
        \(persona)
        \(request.instruction)
        """
        let maxTokens = min(max(request.maxOutputTokens ?? 1_500, 128), 4_096)
        let body: [String: Any] = [
            "model": trimmedModel,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": request.input],
            ],
            "temperature": 0.45,
            "max_tokens": maxTokens,
            "stream": true,
        ]

        var urlReq = URLRequest(url: url)
        urlReq.httpMethod = "POST"
        urlReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlReq.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if !trimmedKey.isEmpty {
            urlReq.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        }
        urlReq.httpBody = try JSONSerialization.data(withJSONObject: body)

        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: urlReq)
        } catch {
            throw CoachError.remote(L("无法连接自定义模型：\(error.localizedDescription)", "Could not reach custom model: \(error.localizedDescription)"))
        }

        guard let http = response as? HTTPURLResponse else {
            throw CoachError.remote(L("自定义模型返回了无效的 HTTP 响应。", "Custom model returned an invalid HTTP response."))
        }
        guard (200..<300).contains(http.statusCode) else {
            var errData = Data()
            for try await b in bytes { errData.append(b) }
            if let obj = try? JSONSerialization.jsonObject(with: errData) as? [String: Any],
               let errDict = obj["error"] as? [String: Any],
               let message = errDict["message"] as? String, !message.isEmpty {
                throw CoachError.remote(L("自定义模型调用失败（HTTP \(http.statusCode)）：\(message)", "Custom model error (HTTP \(http.statusCode)): \(message)"))
            }
            throw CoachError.remote(L(
                "自定义模型调用失败（HTTP \(http.statusCode)），请检查接口地址、API Key 和模型名称。",
                "Custom model error (HTTP \(http.statusCode)). Please check Base URL, API Key, and model name."
            ))
        }

        var accumulated = ""
        for try await rawLine in bytes.lines {
            try Task.checkCancellation()
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("data:") else { continue }
            let dataStr = line.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !dataStr.isEmpty, dataStr != "[DONE]",
                  let data = dataStr.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = obj["choices"] as? [[String: Any]],
                  let deltaObj = choices.first?["delta"] as? [String: Any],
                  let delta = deltaObj["content"] as? String, !delta.isEmpty else {
                continue
            }
            accumulated += delta
            await onDelta(delta)
        }

        let cleaned = accumulated.trimmingCharacters(in: .whitespacesAndNewlines)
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

    var isCustomConfigured: Bool {
        !customBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !customModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var isOfficialReady: Bool {
        guard sessionToken != nil else { return false }
        if let status = officialStatus {
            return status.available && (status.isUnlimited || (status.remainingToday ?? 0) > 0)
        }
        return true
    }

    /// Resolves the concrete engine for `.auto` mode (Hybrid Routing):
    /// Custom (if configured) -> Official (if online & quota available) -> On-device Local fallback.
    var resolvedAutoMode: AIProviderMode {
        if isCustomConfigured { return .custom }
        if isOfficialReady { return .official }
        if model != nil { return .local }
        return .official
    }

    var effectiveMode: AIProviderMode {
        mode == .auto ? resolvedAutoMode : mode
    }

    var isReady: Bool {
        switch mode {
        case .auto:
            return isCustomConfigured || isOfficialReady || model != nil
        case .official:
            return isOfficialReady
        case .custom:
            return isCustomConfigured
        case .local:
            return model != nil
        }
    }

    var activeEngineTitle: String {
        switch mode {
        case .auto:
            switch resolvedAutoMode {
            case .custom: return "\(L("智能", "Auto")) · \(customModel.trimmingCharacters(in: .whitespacesAndNewlines))"
            case .official: return "\(L("智能", "Auto")) · \(officialStatus?.modelName ?? L("官方模型", "Official Model"))"
            case .local: return L("智能 · 端侧离线", "Auto · On-Device")
            case .auto: return L("智能路由", "Auto Routing")
            }
        case .official:
            return officialStatus?.modelName ?? L("学伴官方模型（试用）", "StudyPal Official (Trial)")
        case .custom:
            let name = customModel.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? L("自定义模型（未配置）", "Custom Model (Not Set)") : "\(L("自定义", "Custom")) · \(name)"
        case .local:
            return model != nil ? L("端侧 · Qwen2.5-1.5B", "On-Device · Qwen2.5-1.5B") : L("端侧模型（未安装）", "On-Device (Not Installed)")
        }
    }

    var activeEngineSubtitle: String {
        switch mode {
        case .auto:
            let fallback = model != nil ? L(" · 断网自动切端侧", " · Offline fallback ready") : ""
            switch resolvedAutoMode {
            case .custom: return L("优先自定义接口", "Custom endpoint primary") + fallback
            case .official:
                if let status = officialStatus {
                    if status.isUnlimited { return L("管理员不限次", "Admin unlimited") + fallback }
                    return L("官方剩余 \(status.remainingToday ?? 0)/\(status.dailyLimit) 次", "Official \(status.remainingToday ?? 0)/\(status.dailyLimit) left today") + fallback
                }
                return L("优先官方模型", "Official model primary") + fallback
            case .local: return L("当前已自动切至端侧离线运行", "Running offline on-device")
            case .auto: return L("端云协同自动调度", "Hybrid cloud & on-device routing")
            }
        case .official:
            if let status = officialStatus {
                if !status.available {
                    return L("服务端暂未开启，可切换自定义或端侧模型", "Not enabled on server; switch to Custom or On-Device")
                }
                if status.isUnlimited {
                    return L("管理员不限次 · 今日已用 \(status.usedToday) 次", "Admin unlimited · \(status.usedToday) used today")
                }
                return L("今日剩余 \(status.remainingToday ?? 0) / \(status.dailyLimit) 次", "\(status.remainingToday ?? 0) / \(status.dailyLimit) left today")
            }
            return L("免费试用 · 每日自动重置额度", "Free trial · Resets daily")
        case .custom:
            return isReady ? L("OpenAI 兼容接口 · 直连请求", "OpenAI-compatible · Direct connection") : L("点击配置 Base URL、API Key 与模型名", "Tap to configure Base URL, API Key & Model")
        case .local:
            return model != nil ? L("已安装 · 完全离线运行", "Installed · Runs 100% offline") : L("需下载约 1.12 GB 模型文件", "Requires ~1.12 GB download")
        }
    }

    var setupHint: String {
        switch mode {
        case .auto:
            return L("当前没有可用的云端或端侧模型，请登录账号、配置自定义模型或安装端侧模型。", "No cloud or on-device model is ready. Sign in, configure a custom model, or install the on-device model.")
        case .official:
            if sessionToken == nil {
                return L("请先登录账号后再使用官方试用模型。", "Please sign in to use the official trial model.")
            }
            if let status = officialStatus {
                if !status.available {
                    return L("官方试用模型暂未开启，请切换到自定义模型或端侧模型。", "Official trial model is not enabled. Switch to Custom or On-Device model.")
                }
                if !status.isUnlimited && (status.remainingToday ?? 0) <= 0 {
                    return status.isGuest
                        ? L("访客今日免费试用额度已用完，升级正式账号可享每日 30 次，或切换端侧/自定义模型。", "Daily guest quota reached. Upgrade to a registered account for 30/day, or switch to On-Device/Custom.")
                        : L("今日官方模型额度已用完，明日零点重置，也可切换端侧或自定义模型。", "Daily official quota reached. Resets at midnight, or switch to On-Device/Custom.")
                }
            }
            return L("官方试用模型当前不可用，请检查网络或切换其他模型。", "Official trial model is unavailable. Check your network or switch models.")
        case .custom:
            return L("请先在「AI 模型设置」中填写自定义模型的接口地址和模型名称。", "Please configure the Base URL and Model Name in AI Model Settings.")
        case .local:
            return L("请先在「AI 模型设置」中安装端侧模型，或切换到官方试用 / 自定义模型。", "Install the on-device model in AI Model Settings, or switch to Official / Custom.")
        }
    }

    var privacyNotice: String {
        switch effectiveMode {
        case .official, .auto:
            return L("当前使用官方云端模型，本次输入会加密发送至学伴推理代理（服务端仅统计次数，不保存你的简历或作答内容）。", "Using official cloud proxy. Requests are encrypted in transit; the server only counts quota and never stores your inputs.")
        case .custom:
            return L("当前使用自定义云端模型，本次输入将由本机直接发送至你配置的接口地址，不经过学伴服务器。", "Using your custom endpoint. Requests go directly from this device without passing through StudyPal servers.")
        case .local:
            return L("当前使用端侧模型，所有输入与推理均在这台 iPhone 本机离线完成。", "Using on-device model. All processing stays 100% offline on this iPhone.")
        }
    }

    var generateButtonLabel: String {
        switch effectiveMode {
        case .official, .auto: return L("使用官方模型生成", "Generate with Official Model")
        case .custom: return L("使用自定义模型生成", "Generate with Custom Model")
        case .local: return L("在设备上生成", "Generate On-Device")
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
            title: L("连接测试", "Connection Test"),
            instruction: L("请只回复「连接成功」四个字。", "Reply with only: Connected"),
            input: L("测试连接", "Test connection"),
            maxOutputTokens: 32
        )
        do {
            let reply = try await CustomOpenAIClient.generate(
                probe,
                baseURL: customBaseURL,
                apiKey: customAPIKey,
                model: customModel
            )
            customTestMessage = L(
                "连接成功（模型回复：\(reply.prefix(30))）",
                "Connected (Reply: \(reply.prefix(30)))"
            )
        } catch {
            customTestError = error.localizedDescription
        }
    }

    // MARK: - Unified AI Generation (with Hybrid Routing, Streaming & JSON Self-Healing)

    func generate(_ request: CoachRequest) async throws -> String {
        try Task.checkCancellation()
        let trimmedInput = request.input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedInput.isEmpty, trimmedInput.count <= LocalModel.maxInputCharacters else {
            throw CoachError.inputSize
        }

        let target = effectiveMode
        do {
            return try await runGenerate(request, via: target)
        } catch {
            // Hybrid routing: if `.auto` failed on cloud and local model is installed, seamlessly fall back to local
            if mode == .auto, target != .local, !Task.isCancelled, let localModel = model {
                return try await localModel.generate(request)
            }
            throw error
        }
    }

    /// Generates structured JSON with 1 automatic self-healing repair pass if parsing fails.
    func generateJSON<T>(_ request: CoachRequest, parse: (String) throws -> T) async throws -> T {
        let firstRaw = try await generate(request)
        do {
            return try parse(firstRaw)
        } catch {
            try Task.checkCancellation()
            let repair = CoachRequest(
                title: "修复 JSON 格式",
                instruction: """
                你刚才输出的 JSON 格式不合法或缺少字段（错误：\(error.localizedDescription)）。
                请严格按照原指令修复并仅输出一个合法完整的 JSON 对象，不要包含任何 Markdown 代码块或多余文字。
                原指令摘要：
                \(request.instruction.prefix(2_000))
                """,
                input: "待修复内容：\n\(firstRaw.prefix(8_000))",
                maxOutputTokens: request.maxOutputTokens,
                grammar: request.grammar
            )
            let repairedRaw = try await generate(repair)
            return try parse(repairedRaw)
        }
    }

    /// Streams incremental text deltas across Official SSE, Custom OpenAI SSE, and On-device llama.cpp.
    func generateStreaming(
        _ request: CoachRequest,
        onDelta: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        try Task.checkCancellation()
        let trimmedInput = request.input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedInput.isEmpty, trimmedInput.count <= LocalModel.maxInputCharacters else {
            throw CoachError.inputSize
        }

        let target = effectiveMode
        do {
            return try await runStream(request, via: target, onDelta: onDelta)
        } catch {
            if mode == .auto, target != .local, !Task.isCancelled, let localModel = model {
                return try await localModel.generate(request) { delta in
                    Task { @MainActor in onDelta(delta) }
                }
            }
            throw error
        }
    }

    private func localizedRequest(_ request: CoachRequest) -> CoachRequest {
        guard AppLanguageManager.currentResolved == .en else { return request }
        var copy = request
        copy.instruction += "\n\nIMPORTANT LANGUAGE REQUIREMENT: The user's app language is English. Write all natural-language explanations, summaries, questions, answers, examples, and replies in clear, natural English (keep all JSON keys exactly as specified)."
        return copy
    }

    private func runGenerate(_ request: CoachRequest, via target: AIProviderMode) async throws -> String {
        let request = localizedRequest(request)
        switch target {
        case .local:
            guard let localModel = model else {
                throw CoachError.notConfigured(setupHint)
            }
            return try await localModel.generate(request)

        case .official, .auto:
            guard let token = sessionToken, !token.isEmpty else {
                throw CoachError.notConfigured(L("请先登录账号后再使用官方试用模型。", "Please sign in before using Official AI."))
            }
            do {
                let response = try await StudyPalAPIClient.shared.officialAIChat(
                    token: token,
                    instruction: request.instruction,
                    input: request.input,
                    maxOutputTokens: request.maxOutputTokens,
                    jsonMode: request.expectsJSON
                )
                applyOfficialUsage(modelName: response.modelName, usage: response.usage)
                return response.content
            } catch {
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

    private func runStream(
        _ request: CoachRequest,
        via target: AIProviderMode,
        onDelta: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        let request = localizedRequest(request)
        switch target {
        case .local:
            guard let localModel = model else {
                throw CoachError.notConfigured(setupHint)
            }
            return try await localModel.generate(request) { delta in
                Task { @MainActor in onDelta(delta) }
            }

        case .official, .auto:
            guard let token = sessionToken, !token.isEmpty else {
                throw CoachError.notConfigured(L("请先登录账号后再使用官方试用模型。", "Please sign in before using Official AI."))
            }
            do {
                let res = try await StudyPalAPIClient.shared.officialAIChatStream(
                    token: token,
                    instruction: request.instruction,
                    input: request.input,
                    maxOutputTokens: request.maxOutputTokens,
                    jsonMode: request.expectsJSON,
                    onDelta: onDelta
                )
                if let usage = res.usage {
                    applyOfficialUsage(modelName: res.modelName ?? officialStatus?.modelName ?? L("学伴官方模型", "StudyPal Official AI"), usage: usage)
                }
                return res.content
            } catch {
                // Graceful fallback to non-streaming /api/v1/ai/chat if proxy/server hasn't upgraded to /stream yet
                if !Task.isCancelled {
                    let full = try await runGenerate(request, via: .official)
                    onDelta(full)
                    return full
                }
                throw error
            }

        case .custom:
            saveCustomConfig()
            return try await CustomOpenAIClient.generateStream(
                request,
                baseURL: customBaseURL,
                apiKey: customAPIKey,
                model: customModel,
                onDelta: onDelta
            )
        }
    }

    private func applyOfficialUsage(modelName: String, usage: OfficialAIUsageDTO) {
        officialStatus = OfficialAIStatusDTO(
            available: true,
            modelName: modelName,
            role: officialStatus?.role,
            unlimited: usage.unlimited ?? officialStatus?.unlimited,
            dailyLimit: usage.dailyLimit,
            usedToday: usage.usedToday,
            remainingToday: usage.remainingToday,
            isGuest: officialStatus?.isGuest ?? false
        )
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
            case .response: return L("模型下载失败。请稍后重试，或从「文件」导入官方 GGUF。", "Model download failed. Please retry or import the official GGUF from Files.")
            case .weights: return L("模型校验失败。请重新下载官方 Qwen2.5-1.5B-Instruct Q4_K_M GGUF。", "Model verification failed. Please re-download the official Qwen2.5-1.5B-Instruct Q4_K_M GGUF.")
            }
        }
    }

    static let byteCount: Int64 = 1_117_320_736
    private static let name = "qwen2.5-1.5b-instruct-q4_k_m.gguf"
    private static let sha256 = "6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e"
    static var downloadURL: URL {
        if AppLanguageManager.prefersMainlandChinaMirror {
            return URL(string: "https://modelscope.cn/models/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/master/" + name)!
        }
        return URL(string: "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/" + name)!
    }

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
