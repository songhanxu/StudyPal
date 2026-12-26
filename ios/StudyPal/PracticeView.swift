import SwiftUI

struct PracticeRound: Identifiable {
    let id = UUID()
    let title: String
    let questions: [Question]
}

struct PracticeView: View {
    @EnvironmentObject private var study: StudyStore
    @State private var round: PracticeRound?
    @State private var showCreatePack = false
    @State private var showTopicQuizGenerator = false
    @State private var showDocGenerator = false

    var body: some View {
        let interviewCandidates = study.randomCandidates(in: study.interviewQuestions)
        let dueQuestions = study.dueReviewQuestions
        NavigationStack {
            List {
                if let status = study.activeQuizGeneration {
                    Section(L("生成进度", "Generation Status")) {
                        switch status {
                        case .running(let title, let detail):
                            HStack(spacing: 12) {
                                ProgressView()
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(title).font(.headline)
                                    Text(detail).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)

                        case .succeeded(let title, let detail):
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Label(title, systemImage: "checkmark.circle.fill")
                                        .font(.headline)
                                        .foregroundStyle(Color.wechatInk)
                                    Spacer()
                                    Button {
                                        study.dismissQuizGenerationStatus()
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                Text(detail).font(.caption).foregroundStyle(.secondary)
                                if let latest = study.latestGeneratedQuizChapter {
                                    Button(L("立刻开始练习（\(latest.questions.count) 题）", "Start Now (\(latest.questions.count) Qs)")) {
                                        round = PracticeRound(title: latest.title, questions: latest.questions)
                                        study.dismissQuizGenerationStatus()
                                    }
                                    .buttonStyle(ActionButton())
                                }
                            }
                            .padding(.vertical, 4)

                        case .failed(let title, let message):
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Label(title, systemImage: "exclamationmark.circle.fill")
                                        .font(.headline)
                                        .foregroundStyle(.red)
                                    Spacer()
                                    Button {
                                        study.dismissQuizGenerationStatus()
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                Text(message).font(.caption).foregroundStyle(.secondary)
                                Button(L("重新生成", "Regenerate")) {
                                    study.dismissQuizGenerationStatus()
                                    showTopicQuizGenerator = true
                                }
                                .font(.subheadline)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                Section {
                    Button {
                        showTopicQuizGenerator = true
                    } label: {
                        HStack(spacing: 12) {
                            IconTile(symbol: "sparkles")
                            VStack(alignment: .leading, spacing: 3) {
                                Text(L("AI 定制专项练习", "Generate Topic Quiz"))
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                Text(L("无需导入资料，按「\(study.activePack.title)」主题随时生成互动练习", "Create custom interactive questions for \"\(study.activePack.title)\" anytime"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    NavigationLink {
                        CoachChatView()
                    } label: {
                        HStack(spacing: 12) {
                            IconTile(symbol: "bubble.left.and.bubble.right.fill")
                            VStack(alignment: .leading, spacing: 3) {
                                Text(study.activePack.mode.chatTitle)
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                Text(study.activePack.mode.chatSubtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    Text("\(L("互动训练", "Interactive Training")) · \(study.activePack.title)")
                }

                Section {
                    Button {
                        round = PracticeRound(title: L("今日间隔复习", "Today's Spaced Review"), questions: dueQuestions)
                    } label: {
                        LabeledContent {
                            Text(dueQuestions.count.formatted())
                                .foregroundStyle(dueQuestions.isEmpty ? Color.secondary : Color.wechatInk)
                                .fontWeight(.semibold)
                        } label: {
                            Label(L("今日待复习（间隔记忆）", "Due Today (Spaced Review)"), systemImage: "clock.arrow.circlepath")
                        }
                    }
                    .disabled(dueQuestions.isEmpty)

                    Button {
                        let questions = study.randomQuestions.shuffled().prefix(5)
                        round = PracticeRound(title: L("随机练习", "Quick 5-Question Drill"), questions: Array(questions))
                    } label: {
                        Label(L("随机练习 · 5 题", "Random Drill · 5 Qs"), systemImage: "shuffle")
                    }
                    .disabled(study.randomQuestions.isEmpty)

                    Button {
                        round = PracticeRound(title: L("待复习题", "To Review"), questions: study.mistakes)
                    } label: {
                        LabeledContent {
                            Text(study.mistakes.count.formatted())
                        } label: {
                            Label(L("错题与待复习", "Mistakes & Review"), systemImage: "arrow.counterclockwise")
                        }
                    }
                    .disabled(study.mistakes.isEmpty)
                } header: {
                    Text(L("记忆巩固", "Retention"))
                } footer: {
                    Text(L("作答后可让 AI 点评追问，并按「忘了 / 模糊 / 已掌握」自评，系统自动安排下次复习时间。", "Answer by voice or text for AI feedback, then rate Again / Hard / Mastered to schedule your next review."))
                }

                if !study.interviewQuestions.isEmpty {
                    Section(study.activePack.isBuiltInTrial ? L("面试题库（试用包内置）", "Interview Bank (Starter)") : L("扩展题库", "Extended Bank")) {
                        NavigationLink {
                            NowcoderView()
                        } label: {
                            LabeledContent {
                                Text(L("\(study.availableInterviewQuestions.count.formatted()) 条", "\(study.availableInterviewQuestions.count.formatted())"))
                            } label: {
                                Label(study.activePack.isBuiltInTrial ? L("牛客面经", "Interview Questions") : L("全部扩展题", "All Extended Questions"), systemImage: "text.book.closed")
                            }
                        }
                        Button {
                            let questions = interviewCandidates.shuffled().prefix(5)
                            round = PracticeRound(title: L("扩展随机练习", "Extended Random Drill"), questions: Array(questions))
                        } label: {
                            Label(L("随机抽取 · 5 题", "Random 5 Questions"), systemImage: "shuffle")
                        }
                        .disabled(interviewCandidates.isEmpty)
                    }
                }

                Section(study.activePack.mode.quizSectionTitle) {
                    if study.chapters.isEmpty {
                        Button {
                            showTopicQuizGenerator = true
                        } label: {
                            Label(L("让 AI 为「\(study.activePack.title)」生成第一组练习", "Generate First Quiz for \"\(study.activePack.title)\""), systemImage: "sparkles")
                        }
                        Button {
                            showDocGenerator = true
                        } label: {
                            Label(L("或导入个人资料生成自测题", "Or Import Documents to Generate Quizzes"), systemImage: "doc.badge.plus")
                        }
                    } else {
                        ForEach(study.chapters) { chapter in
                            Button {
                                round = PracticeRound(title: chapter.title, questions: chapter.questions.shuffled())
                            } label: {
                                LabeledContent {
                                    Text(L("\(chapter.questions.count) 题", "\(chapter.questions.count) Qs"))
                                } label: {
                                    Label { CoachMarkdown.inline(chapter.title) } icon: { Image(systemName: chapter.icon) }
                                        .foregroundStyle(.primary)
                                }
                            }
                            .disabled(chapter.questions.isEmpty)
                        }
                        Button {
                            showDocGenerator = true
                        } label: {
                            Label(L("导入个人资料补充练习（可选）", "Import Documents for More Quizzes (Optional)"), systemImage: "doc.badge.plus")
                        }
                    }
                }
            }
            .navigationTitle(L("练习", "Practice"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    PackSwitcherToolbarMenu(showCreatePack: $showCreatePack)
                }
            }
            .sheet(item: $round) { round in
                NavigationStack { PracticeRoundView(round: round) }
            }
            .sheet(isPresented: $showCreatePack) {
                CreateStudyPackSheet()
            }
            .sheet(isPresented: $showTopicQuizGenerator) {
                TopicQuizGeneratorSheet { generatedRound in
                    round = generatedRound
                }
            }
            .sheet(isPresented: $showDocGenerator) {
                NavigationStack { DocumentQuizGeneratorView() }
            }
        }
    }
}

struct PracticeRoundView: View {
    private enum ReviewState {
        case loading
        case result(ReviewReply)
        case failure(String)
        case needsConfiguration
    }

    let round: PracticeRound
    @EnvironmentObject private var study: StudyStore
    @EnvironmentObject private var ai: ModelSetup
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var answerFocused: Bool
    @StateObject private var speech = SpeechRecognizer()
    @State private var index = 0
    @State private var roundMarks: [String: Bool] = [:]
    @State private var deletedCount = 0
    @State private var showDeleteConfirmation = false
    @State private var revealed = false
    @State private var draft = ""
    @State private var submittedAnswer = ""
    @State private var review: ReviewState?
    @State private var reviewJob: Task<Void, Never>?
    @State private var followUps: [(question: String, reply: ReviewReply)] = []
    @State private var followUpError: String?

    private var currentQuestion: Question? {
        round.questions.indices.contains(index) ? round.questions[index] : nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let question = currentQuestion {
                    questionView(question)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        IconTile(symbol: "checkmark.seal")
                        Text(L("本轮完成", "Round Complete")).font(.title2.bold())
                        Text(L("已掌握 \(roundMarks.values.filter { $0 }.count) 题", "Mastered: \(roundMarks.values.filter { $0 }.count)"))
                        Text(L("待复习 \(roundMarks.values.filter { !$0 }.count) 题", "To review: \(roundMarks.values.filter { !$0 }.count)"))
                            .foregroundStyle(.secondary)
                        let skipped = round.questions.count - roundMarks.count - deletedCount
                        if skipped > 0 {
                            Text(L("跳过 \(skipped) 题", "Skipped: \(skipped)")).foregroundStyle(.secondary)
                        }
                        if deletedCount > 0 {
                            Text(L("已删除 \(deletedCount) 题", "Deleted: \(deletedCount)")).foregroundStyle(.secondary)
                        }
                    }
                    .studyCard()
                    Button(round.questions.first?.simulation == nil ? L("返回题库", "Back to Practice") : L("返回面试分析", "Back to Interview Prep")) {
                        dismiss()
                    }
                    .buttonStyle(ActionButton())
                }
            }
            .padding()
            .padding(.bottom, 12)
        }
        .id(index)
        .scrollDismissesKeyboard(.interactively)
        .dismissKeyboardOnTap()
        .background(Color.studyBackground)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let question = currentQuestion, question.interview?.isStandalone != false {
                ChatComposer(
                    placeholder: L("轻点输入或按住口述你的回答…", "Type or hold mic to answer…"),
                    input: $draft,
                    busy: reviewJob != nil,
                    speech: speech,
                    backgroundColor: .studyBackground
                ) { text in
                    let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !clean.isEmpty else { return }
                    submittedAnswer = clean
                    draft = ""
                    startReview(question, answer: clean)
                }
            }
        }
        .navigationTitle(CoachMarkdown.inline(round.title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(L("关闭", "Close")) { dismiss() } }
        }
        .alert(L("删除这道题？", "Delete This Question?"), isPresented: $showDeleteConfirmation) {
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("删除", "Delete"), role: .destructive) { deleteCurrentQuestion() }
        } message: {
            Text(L("删除后将跳到下一题。你可以在「我的 → 已删除牛客题」恢复。", "You'll move to the next question. You can restore it later in Profile."))
        }
        .onDisappear {
            speech.cancel()
            resetReview()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { speech.cancel() }
        }
    }

    @ViewBuilder
    private func questionView(_ question: Question) -> some View {
        Text(L("第 \(index + 1) 题 / 共 \(round.questions.count) 题", "Question \(index + 1) of \(round.questions.count)"))
            .font(.subheadline).foregroundStyle(.secondary)
        ProgressView(value: Double(index), total: Double(round.questions.count))
        VStack(alignment: .leading, spacing: 10) {
            if let interview = question.interview {
                Text(interview.companies.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(Color.wechatInk)
                Text(question.prompt).font(.title3.bold())
                Text(question.focus).font(.subheadline).foregroundStyle(.secondary)
            } else {
                CoachMarkdown.inline(question.title).font(.title2.bold())
                CoachMarkdown(question.prompt)
            }
        }
        .studyCard()
        if !submittedAnswer.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("我的作答", "My Answer"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(submittedAnswer)
                    .textSelection(.enabled)
            }
            .studyCard()
        }

        questionActions(for: question)
        reviewPanel(for: question)

        if revealed {
            referenceAnswer(for: question)
        }
    }

    private func questionActions(for question: Question) -> some View {
        let row = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        return VStack(spacing: 8) {
            if question.interview?.isStandalone != false {
                row {
                    reviewButton(for: question)
                    mistakeButton(for: question)
                }
            }
            row {
                actionButtons(for: question)
            }
        }
    }

    @ViewBuilder
    private func actionButtons(for question: Question) -> some View {
        if question.interview != nil {
            Button(L("删除", "Delete"), role: .destructive) {
                answerFocused = false
                showDeleteConfirmation = true
            }
            .buttonStyle(PracticeActionStyle(.red))
            .accessibilityLabel(L("删除本题", "Delete question"))
        }
        Button(referenceTitle(for: question)) {
            answerFocused = false
            revealed.toggle()
        }
        .buttonStyle(PracticeActionStyle())
        if revealed, question.interview?.isStandalone != false {
            let mastered = question.simulation == nil ? study.isMastered(question) : roundMarks[question.id] == true
            Button(L("模糊 · 3天", "Hard · 3d")) {
                markQuality(question, quality: .hard)
            }
            .buttonStyle(PracticeActionStyle(.orange))
            Button(mastered ? L("已掌握 ✓", "Mastered ✓") : L("已掌握", "Mastered")) {
                markQuality(question, quality: .good)
            }
            .buttonStyle(PracticeActionStyle())
            .disabled(mastered)
        }
        Button(L("下一题", "Next")) { advance() }
            .buttonStyle(PracticeActionStyle(.wechatInk))
    }

    private func mistakeButton(for question: Question) -> some View {
        let pending = question.simulation == nil ? study.isPendingReview(question) : roundMarks[question.id] == false
        return Button {
            if pending {
                if question.simulation == nil { study.removeFromReview(question) }
                roundMarks.removeValue(forKey: question.id)
            } else {
                mark(question, mastered: false)
            }
        } label: {
            Text(pending ? L("移出待复习", "Remove Review") : L("加入待复习", "Mark for Review"))
        }
        .buttonStyle(PracticeActionStyle(.red))
    }

    private func referenceTitle(for question: Question) -> String {
        if revealed { return L("收起解析", "Hide Answer") }
        return question.interview?.isStandalone == false ? L("查看原文", "View Source") : L("查看解析", "Show Answer")
    }

    private func referenceAnswer(for question: Question) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let simulation = question.simulation {
                Text(L("题目解读", "Question Breakdown")).font(.headline)
                CoachMarkdown(simulation.interpretation)
                Divider()
            }
            Text(question.interview?.isStandalone == false ? L("原文说明", "Original Note") : L("参考回答", "Reference Answer"))
                .font(.headline)
            if question.interview?.isStandalone == false {
                Text(verbatim: question.answer).textSelection(.enabled)
            } else {
                CoachMarkdown(question.answer)
            }
            if let simulation = question.simulation {
                ForEach(simulation.followUps.indices, id: \.self) { index in
                    let followUp = simulation.followUps[index]
                    Divider()
                    Text(L("追问 \(index + 1)", "Follow-up \(index + 1)")).font(.headline)
                    CoachMarkdown(followUp.prompt)
                    DisclosureGroup(L("查看追问答案", "Show Follow-up Answer")) {
                        CoachMarkdown(followUp.answer)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 8)
                    }
                }
            }
            if !question.followUp.isEmpty {
                Divider()
                Text(L("可能追问", "Likely Follow-up")).font(.headline)
                CoachMarkdown(question.followUp)
            }
            if let interview = question.interview {
                Divider()
                Text(L("牛客原帖", "Original Post")).font(.headline)
                ForEach(interview.sources) { source in
                    Link(source.title, destination: source.url)
                }
            }
        }
        .studyCard()
    }

    private func reviewButton(for question: Question) -> some View {
        let answer = (draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? submittedAnswer : draft)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Button {
            answerFocused = false
            submittedAnswer = answer
            draft = ""
            startReview(question, answer: answer)
        } label: {
            Label(L("AI 解析我的回答", "Review My Answer"), systemImage: "sparkles")
        }
        .buttonStyle(PracticeActionStyle(.wechat, prominent: true))
        .disabled(answer.isEmpty || reviewJob != nil)
    }

    @ViewBuilder
    private func reviewPanel(for question: Question) -> some View {
        if let review {
            VStack(alignment: .leading, spacing: 10) {
                Text(L("AI 作答解析", "AI Answer Review"))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                switch review {
                case .loading:
                    ProgressView(L("正在解析…", "Reviewing…"))
                case .result(let reply):
                    CoachMarkdown(reply.answer)
                    followUpThread(for: question, first: reply.followUp)
                case .failure(let message):
                    Label(message, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.red)
                    NavigationLink(L("切换或配置 AI 模型", "Configure AI Model")) { ModelSetupView() }
                case .needsConfiguration:
                    Text(ai.setupHint)
                        .foregroundStyle(.secondary)
                    NavigationLink(L("AI 模型设置", "AI Model Settings")) { ModelSetupView() }
                }
            }
            .studyCard()
        }
    }

    private func followUpThread(for question: Question, first: String) -> some View {
        let next = followUps.last?.reply.followUp ?? first
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(followUps.indices, id: \.self) { index in
                Divider()
                Text(L("追问 \(index + 1)", "Follow-up \(index + 1)")).font(.headline)
                CoachMarkdown(followUps[index].question)
                Text(L("参考答案", "Reference Answer")).font(.subheadline.weight(.semibold))
                CoachMarkdown(followUps[index].reply.answer)
            }

            Divider()
            Text(L("追问 \(followUps.count + 1)", "Follow-up \(followUps.count + 1)")).font(.headline)
            CoachMarkdown(next)
            if let followUpError {
                Label(followUpError, systemImage: "exclamationmark.circle").foregroundStyle(.red)
            }
            if reviewJob != nil {
                ProgressView(L("正在生成追问答案…", "Generating follow-up answer…"))
            } else {
                Button(followUpError == nil ? L("查看答案", "Show Answer") : L("重试生成答案", "Retry")) {
                    answerFollowUp(next, for: question)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func answerFollowUp(_ prompt: String, for question: Question) {
        guard reviewJob == nil else { return }
        guard ai.isReady else {
            followUpError = ai.setupHint
            return
        }

        followUpError = nil
        let request = CoachRequest.answerFollowUp(
            original: question.prompt,
            candidateAnswer: submittedAnswer.isEmpty ? draft : submittedAnswer,
            question: prompt,
            previous: followUps.map { ($0.question, $0.reply.answer) }
        )
        reviewJob = Task {
            do {
                let reply = try ReviewReply.parse(await ai.generate(request))
                guard !Task.isCancelled else { return }
                guard reply.followUp != prompt, !followUps.contains(where: { $0.question == reply.followUp }) else {
                    throw CoachError.followUpFormat
                }
                followUps.append((prompt, reply))
            } catch {
                guard !Task.isCancelled else { return }
                followUpError = error.localizedDescription
            }
            reviewJob = nil
        }
    }

    private func startReview(_ question: Question, answer: String) {
        guard reviewJob == nil else { return }
        guard ai.isReady else {
            review = .needsConfiguration
            return
        }

        let request = CoachRequest.review(
            question: question.prompt,
            answer: answer,
            reference: question.answer,
            subject: study.activePack.title,
            mode: study.activePack.mode
        )
        resetReview()
        review = .loading
        reviewJob = Task {
            do {
                let output = try ReviewReply.parse(await ai.generate(request))
                guard !Task.isCancelled else { return }
                review = .result(output)
            } catch {
                guard !Task.isCancelled else { return }
                review = .failure(error.localizedDescription)
            }
            reviewJob = nil
        }
    }

    private func resetReview() {
        reviewJob?.cancel()
        reviewJob = nil
        review = nil
        followUps = []
        followUpError = nil
    }

    private func mark(_ question: Question, mastered: Bool) {
        markQuality(question, quality: mastered ? .good : .again)
    }

    private func markQuality(_ question: Question, quality: ReviewQuality) {
        answerFocused = false
        if question.simulation == nil { study.recordReview(question, quality: quality) }
        roundMarks[question.id] = quality.isMastered
    }

    private func deleteCurrentQuestion() {
        guard round.questions.indices.contains(index) else { return }
        let question = round.questions[index]
        guard question.interview != nil else { return }
        study.deleteInterviewQuestion(question)
        roundMarks.removeValue(forKey: question.id)
        deletedCount += 1
        advance()
    }

    private func advance() {
        answerFocused = false
        resetReview()
        speech.cancel()
        draft = ""
        submittedAnswer = ""
        revealed = false
        index += 1
    }
}

private struct PracticeActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    let tint: Color?
    let prominent: Bool

    init(_ tint: Color? = nil, prominent: Bool = false) {
        self.tint = tint
        self.prominent = prominent
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(isEnabled ? (prominent ? Color.black.opacity(0.82) : tint ?? .primary) : .secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(fill, in: RoundedRectangle(cornerRadius: 10))
            .opacity(configuration.isPressed ? 0.72 : 1)
    }

    private var fill: Color {
        guard isEnabled, let tint else { return .studyCard }
        return prominent ? tint : tint.opacity(0.12)
    }
}
