import SwiftUI

@MainActor
final class InterviewGeneration: ObservableObject {
    enum State {
        case running(String)
        case succeeded(InterviewPractice)
        case failed(Work, String)

        var summary: String {
            switch self {
            case .running: return "正在生成"
            case .succeeded: return "已生成"
            case .failed: return "生成失败"
            }
        }
    }

    struct Work {
        let request: CoachRequest
        var plan: InterviewPlan?
        var questions: [SimulationQuestion] = []

        var title: String {
            request.interviewRole ?? plan?.roleName.trimmingCharacters(in: .whitespacesAndNewlines) ?? "岗位面试"
        }

        var step: String {
            guard let plan else { return "岗位分析" }
            if plan.topics.count < InterviewPlan.questionCount { return "补充面试题" }
            return "第 \(questions.count + 1) / \(plan.topics.count) 题"
        }
    }

    @Published private(set) var activeTitle = "岗位面试"

    private var storage: InterviewStorage?
    private var currentUserID: String?
    private var unreadableFiles: Set<InterviewStorage.File> = []
    @Published private(set) var draftSaveError: String?
    @Published private(set) var historySaveError: String?
    @Published var draft = InterviewDraft() {
        didSet {
            if !suppressDraftSave && oldValue != draft { draftSaveError = save(draft, to: .draft) }
        }
    }
    private var suppressDraftSave = false
    @Published private(set) var history: [InterviewRecord] = []
    @Published private(set) var state: State?

    init(storage: InterviewStorage? = try? .local()) {
        self.storage = storage
        reloadFromStorage()
    }

    func switchUser(_ userID: String?) {
        guard userID != currentUserID else { return }
        currentUserID = userID
        unreadableFiles.removeAll()
        draftSaveError = nil
        historySaveError = nil
        state = nil
        activeTitle = "岗位面试"

        guard let userID, !userID.isEmpty else {
            storage = nil
            suppressDraftSave = true
            draft = InterviewDraft()
            suppressDraftSave = false
            history = []
            return
        }

        storage = try? InterviewStorage.local(forUserID: userID)
        reloadFromStorage()
    }

    private func reloadFromStorage() {
        suppressDraftSave = true
        defer { suppressDraftSave = false }
        guard let storage else {
            draft = InterviewDraft()
            history = []
            draftSaveError = "无法打开本机存储。"
            historySaveError = draftSaveError
            return
        }
        do {
            draft = try storage.load(InterviewDraft.self, from: .draft) ?? InterviewDraft()
        } catch {
            unreadableFiles.insert(.draft)
            draft = InterviewDraft()
            draftSaveError = "无法读取本机面试草稿，原文件已保留。"
        }
        do {
            history = try storage.load([InterviewRecord].self, from: .history) ?? []
            if let latest = history.first {
                activeTitle = latest.result.displayTitle
                state = .succeeded(latest.result)
            } else {
                state = nil
            }
        } catch {
            unreadableFiles.insert(.history)
            history = []
            historySaveError = "无法读取本机出题记录，原文件已保留。"
        }
    }

    private func save<Value: Encodable>(_ value: Value, to file: InterviewStorage.File) -> String? {
        guard let storage else { return "无法打开本机存储。" }
        guard !unreadableFiles.contains(file) else {
            return "本机记录读取失败，当前修改还未保存。"
        }
        do {
            try storage.save(value, to: file)
            return nil
        } catch {
            return "无法保存本机记录，请检查设备存储空间后重试。"
        }
    }

    var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    func start(_ request: CoachRequest, using ai: ModelSetup) {
        resume(Work(request: request), using: ai)
    }

    func resume(_ pending: Work, using ai: ModelSetup) {
        guard !isRunning else { return }
        activeTitle = pending.title
        state = .running(pending.step)
        Task {
            var work = pending
            do {
                if work.plan == nil {
                    work.plan = try await generateStep(work.request, using: ai, parse: InterviewPlan.parse)
                }
                guard var plan = work.plan else { throw CoachError.interviewFormat }
                activeTitle = work.title
                while plan.topics.count < InterviewPlan.questionCount {
                    state = .running(work.step)
                    let request = plan.additionalTopicRequest(original: work.request)
                    plan = try await generateStep(request, using: ai) { response in
                        var updated = plan
                        try updated.appendTopic(response)
                        return updated
                    }
                    work.plan = plan
                }
                while work.questions.count < plan.topics.count {
                    let start = work.questions.count
                    state = .running(work.step)
                    let request = plan.questionRequest(at: start)
                    let question = try await generateStep(request, using: ai) { response in
                        try plan.parseQuestion(response, at: start)
                    }
                    work.questions.append(question)
                }

                let result = InterviewPractice(roleName: work.title, roleAnalysis: plan.roleAnalysis,
                                               directions: plan.directions, preparationOrder: plan.preparationOrder,
                                               questions: work.questions)
                history.insert(InterviewRecord(id: UUID(), createdAt: .now, result: result), at: 0)
                historySaveError = save(history, to: .history)
                state = .succeeded(result)
            } catch {
                state = .failed(work, "\(work.step)：\(error.localizedDescription)")
            }
        }
    }

    private func generateStep<Value>(_ request: CoachRequest, using ai: ModelSetup,
                                     parse: (String) throws -> Value) async throws -> Value {
        do {
            return try parse(await ai.generate(request))
        } catch CoachError.interviewFormat, CoachError.outputLimit, CoachError.inference {
            return try parse(await ai.generate(request))
        }
    }

}

struct InterviewResultView: View {
    var archivedResult: InterviewPractice? = nil
    @EnvironmentObject private var generation: InterviewGeneration
    @EnvironmentObject private var ai: ModelSetup
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                switch archivedResult.map(InterviewGeneration.State.succeeded) ?? generation.state {
                case .running(let step):
                    VStack(alignment: .leading, spacing: 8) {
                        ProgressView("正在生成 · \(step)")
                        Text("可以切换到 App 内其他页面，稍后在「AI 教练」查看结果。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .studyCard()
                case .succeeded(let result):
                    interviewOverview(result)
                    if archivedResult == nil, let error = generation.historySaveError {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                case .failed(let work, let message):
                    Label(message, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.red)
                        .studyCard()
                    if ai.isReady {
                        Button("重试当前步骤") { generation.resume(work, using: ai) }
                            .buttonStyle(ActionButton())
                    }
                    NavigationLink("AI 模型设置") { ModelSetupView() }
                case nil:
                    ContentUnavailableView("暂无模拟面试", systemImage: "doc.text")
                }
            }
            .padding()
        }
        .background(Color.studyBackground)
        .navigationTitle(CoachMarkdown.inline(archivedResult?.displayTitle ?? generation.activeTitle))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
        }
    }

    private func interviewOverview(_ result: InterviewPractice) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("岗位判断").font(.headline)
                CoachMarkdown(result.roleAnalysis)
            }
            .studyCard()

            VStack(alignment: .leading, spacing: 12) {
                Text("考察方向").font(.headline)
                ForEach(result.directions.indices, id: \.self) { index in
                    let direction = result.directions[index]
                    VStack(alignment: .leading, spacing: 5) {
                        CoachMarkdown.inline("\(direction.priority)优先级 · \(direction.name)").font(.subheadline.bold())
                        CoachMarkdown(direction.evidence)
                        CoachMarkdown(direction.resumeFit).foregroundStyle(.secondary)
                    }
                }
                Divider()
                Text("复习顺序").font(.subheadline.bold())
                CoachMarkdown(result.preparationOrder).foregroundStyle(.secondary)
            }
            .studyCard()

            NavigationLink {
                PracticeRoundView(round: PracticeRound(title: result.displayTitle, questions: result.questions.enumerated().map { index, question in
                    Question(id: "simulation-\(index)", title: question.direction, prompt: question.prompt,
                             focus: question.direction, answer: question.answer, followUp: "",
                             interview: nil, simulation: question)
                }))
            } label: {
                Text("开始答题 · \(result.questions.count) 题")
            }
            .buttonStyle(ActionButton())
        }
    }
}
