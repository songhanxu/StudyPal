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
                    if !auth.savedAccounts.isEmpty {
                        quickSwitchCard
                    }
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
            Text("端侧离线 AI 学习助手 · 支持任意学科资料出题、间隔复习与语音费曼教练。内置「Agent 求职面试」试用学习包。")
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
                TextField("请输入 3–24 位账号名或邮箱", text: $username)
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
                Button("查看全文（数据仅保存在本机 SQLite 数据库）") {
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
            Button(mode == .login ? "登录学伴" : "创建账号并进入") {
                submit()
            }
            .buttonStyle(ActionButton())

            Button {
                do {
                    errorMessage = nil
                    try auth.startGuestSession(agreedPolicy: agreedPolicy)
                } catch {
                    errorMessage = error.localizedDescription
                }
            } label: {
                Text("访客快速试用（稍后可升级为正式账号）")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .padding(12)
                    .background(Color.studyCard, in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
        }
    }

    private var quickSwitchCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("本机已有账号").font(.footnote).foregroundStyle(.secondary)
            ForEach(auth.savedAccounts) { account in
                Button {
                    auth.switchAccount(to: account)
                } label: {
                    HStack(spacing: 12) {
                        IconTile(symbol: account.isGuest ? "person.crop.circle.badge.clock" : "person.crop.circle.fill")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(account.displayName).font(.headline)
                            Text(account.username ?? account.badgeText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("进入")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.wechatInk)
                    }
                    .studyCard()
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func submit() {
        errorMessage = nil
        do {
            switch mode {
            case .login:
                try auth.signIn(username: username, password: password)
            case .register:
                try auth.register(username: username, displayName: displayName, password: password, agreedPolicy: agreedPolicy)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct LegalPolicyView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("学伴用户协议与隐私政策（v1.0）").font(.title3.bold())
                Text("1. 本地优先与数据隔离")
                    .font(.headline)
                Text("学伴采用端侧离线架构。您的账号信息、学习空间、导入文档、练习进度与 AI 教练记录全部保存在本机 SQLite 数据库中，并按账号严格隔离，不会上传至第三方服务器。")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text("2. 端侧大模型与语音权限")
                    .font(.headline)
                Text("端侧模型（GGUF）在您主动点击下载或导入后保存在本机。语音作答仅在您点击录音时请求麦克风与本机语音识别权限。")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text("3. 账号注销与数据导出")
                    .font(.headline)
                Text("您可随时在「我的 → 账号与数据」中导出学习包备份，或永久注销账号并彻底清除本机关联的所有数据。")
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
