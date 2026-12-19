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

    var body: some View {
        Group {
            if let user = auth.currentUser {
                TabView {
                    LearnView().tabItem { Label("学习", systemImage: "book") }
                    PracticeView().tabItem { Label("练习", systemImage: "checklist") }
                    CoachView().tabItem { Label("AI 教练", systemImage: "sparkles") }
                    ProfileView().tabItem { Label("我的", systemImage: "person") }
                }
                .id(user.id)
            } else {
                AuthView()
            }
        }
        .environmentObject(auth)
        .environmentObject(study)
        .environmentObject(ai)
        .environmentObject(interviewGeneration)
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
                                    Text(user.username ?? "点击升级正式账号或切换账号")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                Section("学习空间") {
                    NavigationLink {
                        StudyPackManagementView()
                    } label: {
                        LabeledContent("当前空间", value: study.activePack.title)
                    }
                    LabeledContent("空间模式", value: study.activePack.mode.displayName)
                    LabeledContent("已导入资料", value: "\(study.documents.count) 份")
                }

                Section("当前空间学习记录") {
                    LabeledContent("经验值", value: "\(study.progress.xp) XP")
                    LabeledContent("连续学习", value: "\(study.progress.streak) 天")
                    LabeledContent("已完成章节", value: "\(study.completedCourseCount) / \(study.courseChapters.count)")
                    LabeledContent("今日待复习", value: "\(study.dueReviewQuestions.count)")
                    questionShelfLink(.mistakes, count: study.mistakes.count)
                    questionShelfLink(.mastered, count: study.masteredQuestions.count)
                }

                Section("AI 引擎") {
                    NavigationLink {
                        ModelSetupView()
                    } label: {
                        LabeledContent("AI 模型设置", value: ai.mode.title)
                    }
                    LabeledContent("当前引擎", value: ai.activeEngineTitle)
                }

                Section("空间题库") {
                    LabeledContent("专题题库", value: "\(study.chapters.count) 个专题 · \(study.questions.count) 题")
                    if !study.interviewQuestions.isEmpty {
                        LabeledContent(study.activePack.isBuiltInTrial ? "牛客面经（试用）" : "扩展题库", value: "\(study.availableInterviewQuestions.count.formatted()) 条")
                        questionShelfLink(.deleted, count: study.deletedInterviewQuestions.count)
                    }
                }

                Section("隐私与协议") {
                    Button("用户协议与隐私政策") {
                        showPolicy = true
                    }
                }
            }
            .navigationTitle("我的")
            .sheet(isPresented: $showPolicy) {
                NavigationStack { LegalPolicyView() }
            }
        }
    }
}

private enum QuestionShelf: String {
    case mistakes = "待复习题"
    case mastered = "已掌握的题"
    case deleted = "已隐藏扩展题"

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
            LabeledContent(shelf.rawValue, value: count.formatted())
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
                ContentUnavailableView("暂无\(shelf.rawValue)", systemImage: "tray")
            }
            ForEach(questions) { question in
                if shelf == .deleted {
                    HStack(spacing: 12) {
                        questionText(question)
                        Spacer()
                        Button("恢复") { study.restoreInterviewQuestion(question) }
                            .buttonStyle(.bordered)
                    }
                } else {
                    HStack(spacing: 12) {
                        Button {
                            round = PracticeRound(title: shelf.rawValue, questions: Array(questions.drop(while: { $0.id != question.id })))
                        } label: {
                            questionText(question)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.borderless)
                        if shelf == .mistakes {
                            Button("移出") { study.removeFromReview(question) }
                                .buttonStyle(.bordered)
                                .accessibilityLabel("移出待复习")
                        }
                    }
                }
            }
        }
        .navigationTitle(shelf.rawValue)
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
