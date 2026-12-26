import SwiftUI
import UIKit

@main
struct StudyPalApp: App {
    var body: some Scene {
        WindowGroup { LaunchRoot() }
    }
}

private struct LaunchRoot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var study: StudyStore?
    @State private var finishedFlipping = false
    @State private var showSplash = true

    var body: some View {
        ZStack {
            if finishedFlipping, let study {
                StudyHome(study: study)
                    .task {
                        guard showSplash else { return }
                        if !reduceMotion {
                            do { try await Task.sleep(for: .milliseconds(450)) }
                            catch { return }
                        }
                        withAnimation(.easeOut(duration: reduceMotion ? 0.15 : 0.35)) {
                            showSplash = false
                        }
                    }
            }
            if showSplash {
                SplashView { finishedFlipping = true }
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .task {
            guard study == nil else { return }
            let library = await Task.detached(priority: .userInitiated) {
                let chapters = (try? Curriculum.load()) ?? []
                let tracks = (try? AgentCourse.load()) ?? []
                let questions = (try? NowcoderBank.load()) ?? []
                return (chapters, tracks, questions)
            }.value
            guard !Task.isCancelled else { return }
            study = StudyStore(chapters: library.0, courseTracks: library.1,
                               interviewQuestions: library.2)
        }
    }
}

private struct StudyHome: View {
    @ObservedObject var study: StudyStore
    @StateObject private var auth = AuthManager()
    @StateObject private var ai = ModelSetup()
    @StateObject private var interviewGeneration = InterviewGeneration(storage: nil)
    @StateObject private var language = AppLanguageManager()

    var body: some View {
        Group {
            if let user = auth.currentUser {
                TabView {
                    LearnView().tabItem { Label(L("学习", "Learn"), systemImage: "book") }
                    PracticeView().tabItem { Label(L("练习", "Practice"), systemImage: "checklist") }
                    CoachView().tabItem { Label(L("AI 教练", "Coach"), systemImage: "sparkles") }
                    ProfileView().tabItem { Label(L("我的", "Me"), systemImage: "person") }
                }
                .id("\(user.id)-\(language.resolved.rawValue)")
            } else {
                AuthView()
                    .id("auth-\(language.resolved.rawValue)")
            }
        }
        .environmentObject(auth)
        .environmentObject(study)
        .environmentObject(ai)
        .environmentObject(interviewGeneration)
        .environmentObject(language)
        .environment(\.locale, language.locale)
        .tint(.wechatInk)
        .onAppear {
            syncUserScope(auth.currentUser?.id, token: auth.sessionToken)
        }
        .onChange(of: auth.currentUser?.id) { _, newUserID in
            syncUserScope(newUserID, token: auth.sessionToken)
        }
        .onChange(of: auth.sessionToken) { _, newToken in
            syncUserScope(auth.currentUser?.id, token: newToken)
        }
        .onChange(of: language.resolved) { _, _ in
            study.refreshBuiltInLanguage()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            guard let model = ai.model else { return }
            Task { await model.unload() }
        }
    }

    private func syncUserScope(_ userID: String?, token: String?) {
        study.switchUser(userID, token: token)
        interviewGeneration.switchUser(userID)
        ai.updateAuthToken(token)
    }
}

struct ProfileView: View {
    @EnvironmentObject private var auth: AuthManager
    @EnvironmentObject private var study: StudyStore
    @EnvironmentObject private var ai: ModelSetup
    @EnvironmentObject private var language: AppLanguageManager
    @State private var showPolicy = false

    var body: some View {
        NavigationStack {
            List {
                if let user = auth.currentUser {
                    Section {
                        NavigationLink {
                            AccountManagementView()
                        } label: {
                            HStack(spacing: 12) {
                                IconTile(symbol: user.isGuest ? "person.crop.circle.badge.clock" : "person.crop.circle.fill")
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(user.displayName).font(.headline)
                                        Text(user.badgeText)
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.wechat.opacity(0.16), in: Capsule())
                                            .foregroundStyle(Color.wechatInk)
                                    }
                                    Text(user.username ?? L("点击升级正式账号或切换账号", "Tap to upgrade or switch account"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                Section(L("学习空间", "Study Space")) {
                    NavigationLink {
                        StudyPackManagementView()
                    } label: {
                        LabeledContent(L("当前空间", "Active Space"), value: study.activePack.title)
                    }
                    LabeledContent(L("空间模式", "Mode"), value: study.activePack.mode.displayName)
                    LabeledContent(L("已导入资料", "Documents"), value: L("\(study.documents.count) 份", "\(study.documents.count)"))
                }

                Section(L("当前空间学习记录", "Progress")) {
                    LabeledContent(L("经验值", "XP"), value: "\(study.progress.xp) XP")
                    LabeledContent(L("连续学习", "Streak"), value: L("\(study.progress.streak) 天", "\(study.progress.streak) d"))
                    LabeledContent(L("已完成章节", "Lessons Done"), value: "\(study.completedCourseCount) / \(study.courseChapters.count)")
                    LabeledContent(L("今日待复习", "Due Today"), value: "\(study.dueReviewQuestions.count)")
                    questionShelfLink(.mistakes, count: study.mistakes.count)
                    questionShelfLink(.mastered, count: study.masteredQuestions.count)
                }

                Section(L("AI 与偏好", "AI & Preferences")) {
                    NavigationLink {
                        ModelSetupView()
                    } label: {
                        LabeledContent(L("AI 模型设置", "AI Model Settings"), value: ai.mode.title)
                    }
                    LabeledContent(L("当前引擎", "Active Engine"), value: ai.activeEngineTitle)
                    NavigationLink {
                        LanguageSettingsView()
                    } label: {
                        LabeledContent(L("语言 / Language", "Language"), value: language.option.shortName)
                    }
                }

                Section(L("空间题库", "Question Bank")) {
                    LabeledContent(L("专题题库", "Topic Sets"), value: L("\(study.chapters.count) 个专题 · \(study.questions.count) 题", "\(study.chapters.count) sets · \(study.questions.count) Qs"))
                    if !study.interviewQuestions.isEmpty {
                        LabeledContent(study.activePack.isBuiltInTrial ? L("牛客面经（试用）", "Sample Bank (Trial)") : L("扩展题库", "Extended Bank"), value: L("\(study.availableInterviewQuestions.count.formatted()) 条", "\(study.availableInterviewQuestions.count.formatted())"))
                        questionShelfLink(.deleted, count: study.deletedInterviewQuestions.count)
                    }
                }

                Section(L("隐私与协议", "Legal & Privacy")) {
                    Button(L("用户协议与隐私政策", "Terms of Service & Privacy Policy")) {
                        showPolicy = true
                    }
                }
            }
            .navigationTitle(L("我的", "Me"))
            .sheet(isPresented: $showPolicy) {
                NavigationStack { LegalPolicyView() }
            }
        }
    }
}

struct LanguageSettingsView: View {
    @EnvironmentObject private var language: AppLanguageManager

    var body: some View {
        Form {
            Section {
                ForEach(AppLanguageOption.allCases) { option in
                    Button {
                        language.option = option
                    } label: {
                        HStack {
                            Text(option.displayName)
                                .foregroundStyle(.primary)
                            Spacer()
                            if language.option == option {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Color.wechatInk)
                                    .fontWeight(.semibold)
                            }
                        }
                    }
                }
            } header: {
                Text(L("显示与 AI 输出语言", "Display & AI Language"))
            } footer: {
                Text(L(
                    "首次启动会根据你的系统语言和地区自动选择简体中文或英文。随时切换后，界面、AI 教练回复、课程生成、语音识别和服务端提示都会立即生效。",
                    "On first launch, StudyPal automatically selects Chinese or English based on your device language and region. Changing this immediately updates UI, AI coach output, speech recognition, and server messages."
                ))
            }
        }
        .navigationTitle(L("语言设置", "Language"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private enum QuestionShelf {
    case mistakes
    case mastered
    case deleted

    var title: String {
        switch self {
        case .mistakes: return L("待复习题", "To Review")
        case .mastered: return L("已掌握的题", "Mastered")
        case .deleted: return L("已隐藏扩展题", "Hidden Questions")
        }
    }

    @MainActor
    func questions(in study: StudyStore) -> [Question] {
        switch self {
        case .mistakes: return study.mistakes
        case .mastered: return study.masteredQuestions
        case .deleted: return study.deletedInterviewQuestions
        }
    }
}

private extension ProfileView {
    func questionShelfLink(_ shelf: QuestionShelf, count: Int) -> some View {
        NavigationLink {
            QuestionShelfView(shelf: shelf)
        } label: {
            LabeledContent(shelf.title, value: count.formatted())
        }
    }
}

private struct QuestionShelfView: View {
    let shelf: QuestionShelf
    @EnvironmentObject private var study: StudyStore
    @State private var round: PracticeRound?

    var body: some View {
        let questions = shelf.questions(in: study)
        List {
            if questions.isEmpty {
                ContentUnavailableView(L("暂无\(shelf.title)", "No \(shelf.title)"), systemImage: "tray")
            }
            ForEach(questions) { question in
                if shelf == .deleted {
                    HStack(spacing: 12) {
                        questionText(question)
                        Spacer()
                        Button(L("恢复", "Restore")) { study.restoreInterviewQuestion(question) }
                            .buttonStyle(.bordered)
                    }
                } else {
                    HStack(spacing: 12) {
                        Button {
                            round = PracticeRound(title: shelf.title, questions: Array(questions.drop(while: { $0.id != question.id })))
                        } label: {
                            questionText(question)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.borderless)
                        if shelf == .mistakes {
                            Button(L("移出", "Remove")) { study.removeFromReview(question) }
                                .buttonStyle(.bordered)
                                .accessibilityLabel(L("移出待复习", "Remove from review"))
                        }
                    }
                }
            }
        }
        .navigationTitle(shelf.title)
        .sheet(item: $round) { round in
            NavigationStack { PracticeRoundView(round: round) }
        }
    }

    private func questionText(_ question: Question) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            CoachMarkdown.inline(question.title)
                .font(.headline)
                .foregroundStyle(.primary)
            CoachMarkdown.inline(question.prompt)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.vertical, 4)
    }
}
