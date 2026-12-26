import SwiftUI

struct AuthView: View {
    private enum Mode: CaseIterable {
        case login
        case register

        var title: String {
            switch self {
            case .login: return L("登录", "Sign In")
            case .register: return L("注册", "Sign Up")
            }
        }
    }

    @EnvironmentObject private var auth: AuthManager
    @EnvironmentObject private var language: AppLanguageManager
    @State private var mode: Mode = .login
    @State private var username = ""
    @State private var displayName = ""
    @State private var password = ""
    @State private var agreedPolicy = true
    @State private var errorMessage: String?
    @State private var showPolicy = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    formCard
                    policyRow
                    submitActions
                }
                .padding()
            }
            .background(Color.studyBackground)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ForEach(AppLanguageOption.allCases) { opt in
                            Button {
                                language.option = opt
                            } label: {
                                if language.option == opt {
                                    Label(opt.displayName, systemImage: "checkmark")
                                } else {
                                    Text(opt.displayName)
                                }
                            }
                        }
                    } label: {
                        Label(language.option.shortName, systemImage: "globe")
                            .font(.subheadline)
                            .foregroundStyle(Color.wechatInk)
                    }
                }
            }
            .sheet(isPresented: $showPolicy) {
                NavigationStack { LegalPolicyView() }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            IconTile(symbol: "books.vertical.fill")
            Text(L("学伴", "StudyPal"))
                .font(.largeTitle.bold())
            Text(L(
                "通用 AI 学习助手 · 支持任意学科 AI 定制课程、专项练习、间隔复习与多引擎（官方/自定义/端侧离线）AI 教练。",
                "Your universal AI study coach — auto-generate lessons and quizzes for any subject, practice with spaced repetition, and switch seamlessly between Official, Custom, and On-Device AI."
            ))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 8)
    }

    private var formCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker(L("认证方式", "Auth Mode"), selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 6) {
                Text(L("账号名 / 邮箱", "Username or Email")).font(.footnote).foregroundStyle(.secondary)
                TextField(L("请输入 3–48 位账号名或邮箱", "3–48 characters or email"), text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(Color.studyBackground, in: RoundedRectangle(cornerRadius: 10))
            }

            if mode == .register {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("昵称（可选）", "Display Name (Optional)")).font(.footnote).foregroundStyle(.secondary)
                    TextField(L("例如：小王", "e.g. Alex"), text: $displayName)
                        .padding(12)
                        .background(Color.studyBackground, in: RoundedRectangle(cornerRadius: 10))
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(L("密码", "Password")).font(.footnote).foregroundStyle(.secondary)
                SecureField(L("至少 6 位字符", "At least 6 characters"), text: $password)
                    .padding(12)
                    .background(Color.studyBackground, in: RoundedRectangle(cornerRadius: 10))
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
        .studyCard()
    }

    private var policyRow: some View {
        HStack(alignment: .top, spacing: 10) {
            Button {
                agreedPolicy.toggle()
            } label: {
                Image(systemName: agreedPolicy ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(agreedPolicy ? Color.wechatInk : .secondary)
                    .font(.title3)
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("我已阅读并同意《用户协议与隐私政策》", "I have read and agree to the Terms & Privacy Policy"))
                    .font(.footnote)
                Button(L("查看全文（服务端验证账号 + 本地离线缓存）", "Read full policy (account sync & local privacy)")) {
                    showPolicy = true
                }
                .font(.caption)
                .foregroundStyle(Color.wechatInk)
            }
        }
        .padding(.horizontal, 4)
    }

    private var submitActions: some View {
        VStack(spacing: 12) {
            Button {
                submit()
            } label: {
                if auth.isBusy {
                    ProgressView()
                } else {
                    Text(mode == .login ? L("登录学伴", "Sign In") : L("创建账号并进入", "Create Account"))
                }
            }
            .buttonStyle(ActionButton())
            .disabled(auth.isBusy)

            Button {
                Task {
                    errorMessage = nil
                    do {
                        try await auth.startGuestSession(agreedPolicy: agreedPolicy)
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            } label: {
                Text(L("访客快速试用（稍后可升级为正式账号）", "Try as Guest (Upgrade Anytime)"))
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .padding(12)
                    .background(Color.studyCard, in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .disabled(auth.isBusy)
        }
    }

    private func submit() {
        errorMessage = nil
        Task {
            do {
                switch mode {
                case .login:
                    try await auth.signIn(username: username, password: password)
                case .register:
                    try await auth.register(username: username, displayName: displayName, password: password, agreedPolicy: agreedPolicy)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

struct LegalPolicyView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(L("学伴用户协议与隐私政策（v1.0）", "StudyPal Terms of Service & Privacy Policy (v1.0)")).font(.title3.bold())
                Text(L("1. 账号验证与云端同步", "1. Account Security & Cloud Sync"))
                    .font(.headline)
                Text(L(
                    "学伴在服务端使用高强度加盐哈希（scrypt）验证您的账号与密码，不保存明文密码；学习空间、导入资料与复习进度按账号严格隔离并同步至云端，同时在手机本地 SQLite 缓存以支持断网离线学习。",
                    "StudyPal verifies passwords using salted scrypt hashing and never stores plaintext passwords. Your study spaces, documents, and progress are strictly isolated per account, cached locally in SQLite for offline access, and synced securely."
                ))
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(L("2. 多引擎 AI 与语音权限", "2. AI Engines & Speech Permissions"))
                    .font(.headline)
                Text(L(
                    "官方试用模型通过加密通道转发，服务端仅统计调用次数，不落盘保存您的聊天、作答或简历内容；自定义模型的 API Key 仅加密存储在您的本机钥匙串并直连您指定的接口；端侧模型（GGUF）完全在您的设备本地离线运行。语音作答仅在您按住说话时请求麦克风与语音识别权限。",
                    "Official trial requests are encrypted in transit; our server only tracks daily quota counts and never persists your prompts, answers, or resumes. Custom API keys are stored solely in your device Keychain and sent directly to your configured endpoint. On-device GGUF models run 100% offline. Microphone and Speech Recognition permissions are requested only when you use voice input."
                ))
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(L("3. 账号注销与数据删除", "3. Account Deletion & Data Control"))
                    .font(.headline)
                Text(L(
                    "您可随时在「我的 → 账号与隔离」中永久注销账号，服务端与本机关联的所有学习空间、资料、进度、记忆与会话都将被彻底清除。",
                    "You may permanently delete your account at any time under Me → Account. All associated study spaces, documents, progress, memories, and sessions on both server and device will be permanently erased."
                ))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .padding()
        }
        .background(Color.studyBackground)
        .navigationTitle(L("协议与隐私", "Terms & Privacy"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(L("完成", "Done")) { dismiss() }
            }
        }
    }
}
