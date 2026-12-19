import SwiftUI

struct AuthView: View {
    private enum Mode: String, CaseIterable {
        case login = "登录"
        case register = "注册"
    }

    @EnvironmentObject private var auth: AuthManager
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
            .sheet(isPresented: $showPolicy) {
                NavigationStack { LegalPolicyView() }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            IconTile(symbol: "books.vertical.fill")
            Text("学伴")
                .font(.largeTitle.bold())
            Text("通用 AI 学习助手 · 云端账号验证与跨设备同步，支持任意学科资料自动出题、间隔复习与离线端侧 AI 教练。内置「Agent 求职与面试」试用包。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 8)
    }

    private var formCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("认证方式", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 6) {
                Text("账号名 / 邮箱").font(.footnote).foregroundStyle(.secondary)
                TextField("请输入 3–48 位账号名或邮箱", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(Color.studyBackground, in: RoundedRectangle(cornerRadius: 10))
            }

            if mode == .register {
                VStack(alignment: .leading, spacing: 6) {
                    Text("昵称（可选）").font(.footnote).foregroundStyle(.secondary)
                    TextField("例如：小王", text: $displayName)
                        .padding(12)
                        .background(Color.studyBackground, in: RoundedRectangle(cornerRadius: 10))
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("密码").font(.footnote).foregroundStyle(.secondary)
                SecureField("至少 6 位字符", text: $password)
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
                Text("我已阅读并同意《用户协议与隐私政策》")
                    .font(.footnote)
                Button("查看全文（服务端验证账号 + 本地离线缓存）") {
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
                    Text(mode == .login ? "登录学伴" : "创建账号并进入")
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
                Text("访客快速试用（稍后可升级为正式账号）")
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
                Text("学伴用户协议与隐私政策（v1.0）").font(.title3.bold())
                Text("1. 账号验证与云端同步")
                    .font(.headline)
                Text("学伴在服务端使用高强度加盐哈希（scrypt）验证您的账号与密码，不保存明文密码；学习空间、导入资料与复习进度按账号严格隔离并同步至云端，同时在手机本地 SQLite 缓存以支持断网离线学习。")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text("2. 端侧大模型与语音权限")
                    .font(.headline)
                Text("端侧模型（GGUF）在您主动下载或导入后保存在本机运行。语音作答仅在您点击录音时请求麦克风与本机语音识别权限。")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text("3. 账号注销与数据导出")
                    .font(.headline)
                Text("您可随时在「我的 → 账号与隔离」中注销账号，服务端与本机关联的所有学习空间、资料、进度与会话都将被永久清除。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .padding()
        }
        .background(Color.studyBackground)
        .navigationTitle("协议与隐私")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") { dismiss() }
            }
        }
    }
}
