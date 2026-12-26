import SwiftUI

struct CoachView: View {
    @EnvironmentObject private var study: StudyStore
    @EnvironmentObject private var ai: ModelSetup
    @EnvironmentObject private var generation: InterviewGeneration
    @State private var showInterviewResult = false
    @State private var request: CoachRequest?
    @State private var archivedInterview: InterviewRecord?
    @State private var showCreatePack = false
    @State private var showCourseGenerator = false
    @State private var showTopicQuizGenerator = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        ModelSetupView()
                    } label: {
                        HStack(spacing: 12) {
                            IconTile(symbol: ai.mode.symbol)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(ai.activeEngineTitle)
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    Text(ai.mode.title)
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.wechat.opacity(0.16), in: Capsule())
                                        .foregroundStyle(Color.wechatInk)
                                }
                                Text(ai.activeEngineSubtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    Text(L("当前 AI 引擎", "Active AI Engine"))
                } footer: {
                    Text(ai.privacyNotice)
                }

                if let status = study.activeCourseGeneration, status.isRunning {
                    Section(L("后台任务", "Background Tasks")) {
                        if case .running(let title, let detail) = status {
                            HStack(spacing: 12) {
                                ProgressView()
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(title).font(.headline)
                                    Text(detail).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                } else if let status = study.activeQuizGeneration, status.isRunning {
                    Section(L("后台任务", "Background Tasks")) {
                        if case .running(let title, let detail) = status {
                            HStack(spacing: 12) {
                                ProgressView()
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(title).font(.headline)
                                    Text(detail).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                Section {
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
                    Text("\(L("实时陪练", "Live Coaching")) · \(study.activePack.title)")
                }

                Section {
                    Button {
                        showCourseGenerator = true
                    } label: {
                        Label(L("AI 按课时生成课程与练习", "Generate Lessons & Quizzes with AI"), systemImage: "wand.and.stars")
                    }
                    Button {
                        showTopicQuizGenerator = true
                    } label: {
                        Label(L("AI 生成专项练习题", "Generate Topic Quiz"), systemImage: "sparkles")
                    }
                    NavigationLink {
                        CoachInputView(mode: .explanation)
                    } label: {
                        Label(L("知识点精讲", "Explain a Concept"), systemImage: "lightbulb")
                    }
                    NavigationLink {
                        DocumentQuizGeneratorView()
                    } label: {
                        Label(L("导入个人资料生成课程（可选）", "Import Notes to Course (Optional)"), systemImage: "doc.text.magnifyingglass")
                    }
                    NavigationLink {
                        LearnerMemoryView()
                    } label: {
                        LabeledContent {
                            Text(L("\(study.memories.count) 条", "\(study.memories.count)"))
                        } label: {
                            Label(L("学习记忆库", "Learner Memory"), systemImage: "brain.head.profile")
                        }
                    }
                    Button {
                        request = .plan(mistakes: study.dueReviewQuestions.isEmpty ? study.mistakes : study.dueReviewQuestions, subject: study.activePack.title)
                    } label: {
                        Label(L("制定 3 天复习计划", "Build 3-Day Review Plan"), systemImage: "calendar")
                    }
                    .disabled(study.mistakes.isEmpty && study.dueReviewQuestions.isEmpty)
                } header: {
                    Text(L("课程与学习工具", "Courses & Study Tools"))
                } footer: {
                    Text(L("所有 AI 功能都会自动适配「\(study.activePack.mode.displayName)」场景，无需局限于导入文档。", "All AI tools automatically adapt to your \"\(study.activePack.mode.displayName)\" space."))
                }

                if study.activePack.mode == .interview {
                    Section(L("求职面试专项", "Interview Prep")) {
                        NavigationLink {
                            CoachInputView(mode: .interview)
                        } label: {
                            Label(L("根据简历出面试题", "Generate Questions from Resume"), systemImage: "person.text.rectangle")
                        }
                        if let state = generation.state {
                            switch state {
                            case .running, .failed:
                                Button {
                                    showInterviewResult = true
                                } label: {
                                    LabeledContent(generation.activeTitle, value: state.summary)
                                }
                            case .succeeded:
                                EmptyView()
                            }
                        }
                    }
                    if !generation.history.isEmpty || generation.historySaveError != nil {
                        Section(L("模拟面试记录（仅当前账号可见）", "Mock Interview History (This Account)")) {
                            ForEach(generation.history) { record in
                                Button {
                                    archivedInterview = record
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        CoachMarkdown.inline(record.result.displayTitle)
                                        Text(record.createdAt.formatted(date: .abbreviated, time: .shortened))
                                            .font(.footnote)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            if let error = generation.historySaveError {
                                Text(error).font(.footnote).foregroundStyle(.red)
                            }
                        }
                    }
                }
            }
            .navigationTitle(L("AI 教练", "AI Coach"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    PackSwitcherToolbarMenu(showCreatePack: $showCreatePack)
                }
            }
            .sheet(isPresented: $showCreatePack) {
                CreateStudyPackSheet()
            }
            .sheet(isPresented: $showCourseGenerator) {
                CourseGeneratorSheet()
            }
            .sheet(isPresented: $showTopicQuizGenerator) {
                TopicQuizGeneratorSheet()
            }
            .sheet(isPresented: $showInterviewResult) {
                NavigationStack { InterviewResultView() }
            }
            .sheet(item: $archivedInterview) { record in
                NavigationStack { InterviewResultView(archivedResult: record.result) }
            }
            .sheet(item: $request) { request in
                NavigationStack { CoachResultView(request: request) }
            }
        }
    }
}

// MARK: - Multi-Turn Adaptive AI Coach Chat

struct CoachChatView: View {
    @EnvironmentObject private var study: StudyStore
    var body: some View {
        if let chat = study.conversation(for: study.activePack.id) {
            CoachChatThread(chat: chat).id(ObjectIdentifier(chat))
        }
    }
}

private struct CoachChatThread: View {
    @ObservedObject var chat: CoachConversation
    @EnvironmentObject private var study: StudyStore
    @EnvironmentObject private var ai: ModelSetup
    @Environment(\.scenePhase) private var scenePhase

    @StateObject private var speech = SpeechRecognizer()
    private var messages: [CoachChatMessage] { chat.messages }
    @State private var draft = ""
    private var isSending: Bool { chat.isSending }
    @State private var confirmClear = false

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if messages.isEmpty {
                        emptyWelcome
                    } else {
                        ForEach(messages) { msg in
                            bubble(for: msg)
                                .id(msg.id)
                        }
                    }

                    if isSending {
                        if !chat.streamingText.isEmpty {
                            HStack {
                                CoachMarkdown(chat.streamingText)
                                    .textSelection(.enabled)
                                    .font(.body)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .background(Color.studyCard, in: RoundedRectangle(cornerRadius: 14))
                                Spacer(minLength: 40)
                            }
                            .id("typing")
                        } else {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text(L("AI 教练思考中…", "AI Coach is thinking…"))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(12)
                            .background(Color.chatCard, in: RoundedRectangle(cornerRadius: 12))
                            .id("typing")
                        }
                    }

                    if let actionNotice = chat.lastActionNotice {
                        HStack(spacing: 8) {
                            Image(systemName: "sparkles")
                                .foregroundStyle(Color.wechatInk)
                            Text(actionNotice)
                                .font(.footnote)
                                .foregroundStyle(.primary)
                            Spacer()
                            Button {
                                chat.lastActionNotice = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(12)
                        .background(Color.wechat.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    }

                    if let errorMessage = chat.errorMessage {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(errorMessage, systemImage: "exclamationmark.circle")
                                .font(.footnote)
                                .foregroundStyle(.red)
                            NavigationLink(L("切换或配置 AI 模型", "Configure AI Model")) { ModelSetupView() }
                                .font(.footnote)
                        }
                        .studyCard()
                    }
                }
                .padding()
                .padding(.bottom, 12)
            }
            .background(Color.chatBg)
            .scrollDismissesKeyboard(.interactively)
            .dismissKeyboardOnTap()
            .onAppear {
                if isSending { proxy.scrollTo("typing", anchor: .bottom) }
                else if let last = messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
            .onChange(of: messages.count) { _, _ in
                if let last = messages.last {
                    withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            .onChange(of: isSending) { _, sending in
                if sending {
                    withAnimation { proxy.scrollTo("typing", anchor: .bottom) }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ChatComposer(
                placeholder: L("向「\(study.activePack.title)」教练提问或直接开始对话…", "Ask your \"\(study.activePack.title)\" coach anything…"),
                input: $draft,
                busy: isSending,
                speech: speech,
                backgroundColor: .chatBg,
                onSend: send
            )
        }
        .toolbar(.hidden, for: .tabBar)
        .navigationTitle(study.activePack.mode.chatTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !messages.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("清空", "Clear")) { confirmClear = true }
                }
            }
        }
        .alert(L("清空当前对话？", "Clear Conversation?"), isPresented: $confirmClear) {
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("清空", "Clear"), role: .destructive) { chat.clear() }
        } message: {
            Text(L(
                "将删除本机「\(study.activePack.title)」的陪练聊天记录，其他学习空间不受影响。",
                "This clears local chat history for \"\(study.activePack.title)\". Other study spaces are not affected."
            ))
        }
        .onDisappear { speech.cancel() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { speech.cancel() }
        }
    }

    private var emptyWelcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            IconTile(symbol: study.activePack.icon)
            Text(L("欢迎来到「\(study.activePack.title)」陪练室", "Welcome to \"\(study.activePack.title)\" Coach"))
                .font(.headline)
            Text(study.activePack.mode.chatSubtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 8) {
                Text(L("试试这样开始：", "Try starting with:"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(study.activePack.mode.chatStarters, id: \.self) { starter in
                    Button {
                        send(starter)
                    } label: {
                        HStack {
                            Text(starter)
                                .font(.subheadline)
                                .multilineTextAlignment(.leading)
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption)
                                .foregroundStyle(Color.wechatInk)
                        }
                        .padding(12)
                        .background(Color.studyBackground, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .disabled(isSending)
                }
            }

            Text(L("对话按学习空间保存在本机，可在右上角清空。", "Chat history is saved locally per space and can be cleared anytime."))
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(ai.privacyNotice)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .studyCard()
    }

    private func bubble(for message: CoachChatMessage) -> some View {
        HStack {
            if message.role == .user { Spacer(minLength: 40) }
            Group {
                if message.role == .assistant {
                    CoachMarkdown(message.text)
                } else {
                    Text(verbatim: message.text)
                }
            }
                .textSelection(.enabled)
                .font(.body)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    message.role == .user ? Color.wechat.opacity(0.24) : Color.studyCard,
                    in: RoundedRectangle(cornerRadius: 14)
                )
            if message.role == .assistant { Spacer(minLength: 40) }
        }
    }

    private func send(_ rawText: String) {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isSending else { return }
        guard ai.isReady else {
            chat.errorMessage = ai.setupHint
            return
        }

        let contextSummary = study.buildCoachContext(for: text)
        let req = CoachRequest.freeChat(
            subject: study.activePack.title,
            mode: study.activePack.mode,
            history: messages,
            userMessage: text,
            contextSummary: contextSummary,
            enableTools: true
        )
        let model = ai
        let activeStudy = study
        let pack = study.activePack
        let accepted = chat.sendStreaming(
            text,
            stream: { onDelta in
                try await model.generateStreaming(req, onDelta: onDelta)
            },
            onActions: { actions in
                var executed: [String] = []
                for action in actions {
                    switch action.tool {
                    case "create_quiz":
                        let focus = action.focusTopic?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        let count = min(max(action.count ?? 3, 3), 8)
                        activeStudy.startTopicQuizGeneration(
                            subject: pack.title,
                            focusTopic: focus,
                            mode: pack.mode,
                            count: count,
                            difficulty: .intermediate,
                            using: model
                        )
                        executed.append(L(
                            "已触发后台生成 \(count) 道专项练习（前往「练习」页查看）",
                            "Started generating \(count) quiz questions in the background (see Practice)."
                        ))

                    case "add_lesson":
                        let topic = action.topic?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        let mins = action.minutes ?? 15
                        activeStudy.startCourseGeneration(
                            subject: pack.title,
                            goal: pack.subtitle,
                            mode: pack.mode,
                            lessonCount: 1,
                            minutesPerLesson: mins,
                            difficulty: .intermediate,
                            extraNote: topic,
                            using: model
                        )
                        executed.append(L(
                            "已触发后台新增 1 节课程（前往「学习」页查看）",
                            "Started adding 1 new lesson in the background (see Learn)."
                        ))

                    case "save_memory":
                        if let content = action.content?.trimmingCharacters(in: .whitespacesAndNewlines), !content.isEmpty {
                            let kind = action.kind.flatMap(LearnerMemoryItem.Kind.init(rawValue:)) ?? .weakness
                            activeStudy.addMemory(kind: kind, content: content, packID: pack.id)
                            executed.append(L(
                                "已记住[\(kind.label)]：\(content)",
                                "Saved [\(kind.label)]: \(content)"
                            ))
                        }

                    default:
                        break
                    }
                }
                return executed.isEmpty ? nil : executed.joined(separator: L("；", "; "))
            }
        )
        if accepted {
            draft = ""
        }
    }
}

private struct CoachInputView: View {
    enum Mode { case interview, explanation }
    private enum DocumentTarget { case resume, job }
    let mode: Mode
    @EnvironmentObject private var study: StudyStore
    @EnvironmentObject private var ai: ModelSetup
    @EnvironmentObject private var generation: InterviewGeneration
    @Environment(\.dismiss) private var dismiss
    @StateObject private var speech = SpeechRecognizer()
    @State private var input = ""
    @State private var request: CoachRequest?
    @State private var showImporter = false
    @State private var importJob: Task<Void, Never>?
    @State private var importTarget: DocumentTarget = .resume
    @State private var inputError: String?

    private var interview: Bool { mode == .interview }
    private var text: String { interview ? generation.draft.resume : input }

    var body: some View {
        Group {
            if interview {
                interviewForm
            } else {
                explanationComposerView
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: ResumeDocument.allowedTypes, onCompletion: importDocument)
        .onDisappear {
            importJob?.cancel()
            importJob = nil
            speech.cancel()
        }
        .navigationTitle(interview ? L("简历出题", "Resume Questions") : L("知识点讲解", "Concept Explainer"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $request) { request in
            NavigationStack { CoachResultView(request: request) }
        }
    }

    private var explanationComposerView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                IconTile(symbol: "lightbulb")
                Text(L("想学什么知识点？", "What concept would you like to learn?"))
                    .font(.headline)
                Text(L(
                    "针对「\(study.activePack.title)」输入或按住说出任意概念，AI 将给出直观定义、贴近实际的例子、常见误区及随堂小练习。",
                    "Type or speak any concept for \"\(study.activePack.title)\". AI will give a clear definition, practical examples, common pitfalls, and a quick check."
                ))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let inputError {
                    Text(inputError).font(.footnote).foregroundStyle(.red)
                }
                Text(ai.privacyNotice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .studyCard()
            .padding()
        }
        .background(Color.chatBg)
        .scrollDismissesKeyboard(.interactively)
        .dismissKeyboardOnTap()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ChatComposer(
                placeholder: L("输入或说出想学的知识点…", "Type or speak a concept…"),
                input: $input,
                speech: speech,
                backgroundColor: .chatBg
            ) { submitted in
                let clean = submitted.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty else { return }
                let next = CoachRequest.explain(topic: clean, subject: study.activePack.title, mode: study.activePack.mode)
                guard next.input.count <= LocalModel.maxInputCharacters else {
                    inputError = L("内容超过 18,000 字符，请精简后再继续。", "Input exceeds 18,000 characters. Please shorten it first.")
                    return
                }
                inputError = nil
                input = ""
                request = next
            }
        }
        .toolbar(.hidden, for: .tabBar)
    }

    private var interviewForm: some View {
        Form {
            Section {
                TextField(L("岗位名称（可选）", "Target role (optional)"), text: $generation.draft.role)
                documentButton(.job, filename: generation.draft.jobFilename)
                TextField(L("粘贴岗位职责、任职要求或业务背景", "Paste job responsibilities, requirements, or context"), text: $generation.draft.jobDescription, axis: .vertical)
                    .lineLimit(4...10)
                    .disabled(importJob != nil)
            } header: {
                Text(L("目标岗位", "Target Role"))
            } footer: {
                Text(L(
                    "岗位描述可选。提供具体职责和要求，AI 可以据此判断可能的面试重点。",
                    "Optional. Providing a job description helps AI focus on likely interview topics."
                ))
            }
            Section {
                documentButton(.resume, filename: generation.draft.resumeFilename)
                TextField(L("粘贴项目经历和技能", "Paste project experience and skills"), text: $generation.draft.resume, axis: .vertical)
                    .lineLimit(8...15)
                    .disabled(importJob != nil)
            } header: {
                Text(L("简历正文", "Resume"))
            } footer: {
                Text(L(
                    "支持 PDF、DOCX 和 TXT。导入会替换对应正文，可编辑后再提交。",
                    "Supports PDF, DOCX, and TXT. Importing replaces the field text and can be edited before submitting."
                ))
            }
            Section {
                Button(L("生成面试题", "Generate Interview Questions")) {
                    let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let target = generation.draft.role.trimmingCharacters(in: .whitespacesAndNewlines)
                    let next: CoachRequest = .interview(
                        resume: clean,
                        role: target,
                        jobDescription: generation.draft.jobDescription.trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                    guard next.input.count <= LocalModel.maxInputCharacters else {
                        inputError = L(
                            "岗位描述与简历合计超过 18,000 字符，请精简后再继续。",
                            "Job description and resume combined exceed 18,000 characters. Please shorten them."
                        )
                        return
                    }
                    inputError = nil
                    guard ai.isReady else {
                        inputError = ai.setupHint
                        return
                    }
                    generation.start(next, using: ai)
                    dismiss()
                }
                .disabled(importJob != nil || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || generation.isRunning)
                if generation.isRunning {
                    Button(L("返回 AI 教练查看进度", "Back to AI Coach for Progress")) { dismiss() }
                }
                if !ai.isReady {
                    NavigationLink(L("AI 模型设置", "AI Model Settings")) { ModelSetupView() }
                }
                if let inputError {
                    Text(inputError).font(.footnote).foregroundStyle(.red)
                }
                if let saveError = generation.draftSaveError {
                    Text(saveError).font(.footnote).foregroundStyle(.red)
                }
            } footer: {
                Text(ai.privacyNotice)
            }
        }
    }

    private func documentButton(_ target: DocumentTarget, filename: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                importTarget = target
                showImporter = true
            } label: {
                Label(
                    target == .job
                        ? L("导入岗位描述", "Import Job Description")
                        : L("导入简历文档", "Import Resume"),
                    systemImage: "doc.badge.plus"
                )
            }
            .disabled(importJob != nil)
            if importJob != nil, importTarget == target {
                ProgressView(L("正在提取文字…", "Extracting text…"))
            } else if let filename {
                LabeledContent(L("已导入", "Imported"), value: filename)
            }
        }
    }

    private func importDocument(_ result: Result<URL, Error>) {
        inputError = nil
        switch result {
        case .failure(let error):
            inputError = error.localizedDescription
        case .success(let url):
            let target = importTarget
            importJob = Task {
                let read = Task.detached(priority: .userInitiated) { try ResumeDocument.read(url) }
                do {
                    let text = try await read.value
                    guard !Task.isCancelled else { return }
                    var draft = generation.draft
                    switch target {
                    case .job:
                        draft.jobDescription = text
                        draft.jobFilename = url.lastPathComponent
                    case .resume:
                        draft.resume = text
                        draft.resumeFilename = url.lastPathComponent
                    }
                    generation.draft = draft
                } catch {
                    guard !Task.isCancelled else { return }
                    inputError = error.localizedDescription
                }
                importJob = nil
            }
        }
    }
}

struct CoachResultView: View {
    let request: CoachRequest
    @EnvironmentObject private var ai: ModelSetup
    @Environment(\.dismiss) private var dismiss
    @State private var job: Task<Void, Never>?
    @State private var output: String?
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let output, !output.isEmpty {
                    CoachMarkdown(output).studyCard()
                    if job != nil {
                        ProgressView(L("正在持续生成…", "Generating…"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ShareLink(item: output) { Label(L("分享结果", "Share"), systemImage: "square.and.arrow.up") }
                    }
                } else if job != nil {
                    ProgressView(L("正在生成…", "Generating…")).studyCard()
                } else if ai.isReady {
                    if let error {
                        Label(error, systemImage: "exclamationmark.circle")
                            .foregroundStyle(.red)
                            .studyCard()
                    }
                    Button(error == nil ? ai.generateButtonLabel : L("重试", "Retry")) { generate() }
                        .buttonStyle(ActionButton())
                    Text(ai.privacyNotice)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(ai.setupHint)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        NavigationLink(L("前往 AI 模型设置", "Open AI Model Settings")) { ModelSetupView() }
                    }
                    .studyCard()
                }
            }
            .padding()
        }
        .background(Color.studyBackground)
        .navigationTitle(request.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(L("关闭", "Close")) { dismiss() } }
        }
        .onDisappear { job?.cancel() }
    }

    private func generate() {
        error = nil
        output = nil
        job = Task {
            defer { job = nil }
            var buffer = ""
            do {
                let final = try await ai.generateStreaming(request) { delta in
                    buffer += delta
                    output = buffer
                }
                output = final
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}

struct ModelSetupView: View {
    @EnvironmentObject private var ai: ModelSetup
    @EnvironmentObject private var auth: AuthManager
    @State private var showingFilePicker = false
    @State private var customSavedNotice = false

    var body: some View {
        Form {
            Section {
                Picker(L("AI 引擎模式", "AI Engine Mode"), selection: $ai.mode) {
                    ForEach(AIProviderMode.allCases) { mode in
                        Text(mode.shortLabel).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text(L("选择 AI 模型来源", "Choose AI Engine"))
            } footer: {
                Text(ai.privacyNotice)
            }

            switch ai.mode {
            case .auto:
                autoRoutingSection
                officialSection
                localSection
            case .official:
                officialSection
            case .custom:
                customSection
            case .local:
                localSection
            }
        }
        .navigationTitle(L("AI 模型设置", "AI Model Settings"))
        .onAppear {
            if ai.mode == .official || ai.mode == .auto {
                Task { await ai.refreshOfficialStatus() }
            }
        }
        .fileImporter(isPresented: $showingFilePicker, allowedContentTypes: [ModelSetup.fileType],
                      onCompletion: ai.importFile)
    }

    @ViewBuilder
    private var autoRoutingSection: some View {
        Section {
            LabeledContent(L("当前自动选择", "Active Route"), value: ai.resolvedAutoMode.title)
            LabeledContent(
                L("云端回退保障", "Offline Fallback"),
                value: ai.model != nil
                    ? L("已安装端侧离线模型", "On-device model installed")
                    : L("未安装端侧模型", "Not installed")
            )
        } header: {
            Text(L("端云智能路由", "Smart Cloud/Local Routing"))
        } footer: {
            Text(L(
                "智能路由策略：若已配置自定义模型则优先使用；否则优先使用官方试用模型；当断网、额度用完或网络波动时，如本机已安装端侧模型将自动无缝回退离线推理。",
                "Uses your custom API if configured, otherwise Official AI. Automatically falls back to the on-device model when offline or out of quota."
            ))
        }
    }

    @ViewBuilder
    private var officialSection: some View {
        Section {
            if let status = ai.officialStatus {
                LabeledContent(L("服务状态", "Status"), value: status.available ? L("可用", "Available") : L("暂未开启", "Unavailable"))
                LabeledContent(L("当前模型", "Model"), value: status.modelName)
                if status.isUnlimited {
                    LabeledContent(
                        L("今日额度", "Daily Quota"),
                        value: L("无限制（管理员 · 已用 \(status.usedToday) 次）", "Unlimited (Admin · \(status.usedToday) used)")
                    )
                } else {
                    LabeledContent(
                        L("今日剩余额度", "Remaining Today"),
                        value: L("\(status.remainingToday ?? 0) / \(status.dailyLimit) 次", "\(status.remainingToday ?? 0) / \(status.dailyLimit)")
                    )
                }
                if status.isGuest {
                    Text(L(
                        "访客账号每日可免费试用 \(status.dailyLimit) 次；在「我的 -> 账号」升级正式账号后可享每日 30 次免费额度。",
                        "Guests get \(status.dailyLimit) free requests/day. Upgrade to a full account in Profile -> Account for 30 free requests/day."
                    ))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else if ai.isRefreshingOfficial {
                ProgressView(L("正在查询官方模型状态…", "Checking Official AI status…"))
            } else {
                LabeledContent(L("当前模型", "Model"), value: L("学伴官方模型（试用）", "StudyPal Official AI (Trial)"))
                Text(L("每日零点（北京时间）自动重置免费额度。", "Free daily quota resets automatically every midnight (UTC+8)."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if let err = ai.officialStatusError {
                Text(err)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            Button {
                Task { await ai.refreshOfficialStatus() }
            } label: {
                Label(L("刷新额度与状态", "Refresh Status & Quota"), systemImage: "arrow.clockwise")
            }
            .disabled(ai.isRefreshingOfficial || !auth.isAuthenticated)
        } header: {
            Text(L("官方试用模型", "Official Cloud Trial"))
        } footer: {
            Text(L(
                "由学伴后端代理转发，零配置即可体验高质量云端模型。服务端仅统计每日调用次数，不落盘保存你的简历、作答或聊天内容。",
                "Zero-setup cloud model proxied by StudyPal. The server only tracks daily usage count and never stores your resumes, answers, or chats."
            ))
        }
    }

    @ViewBuilder
    private var customSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(CustomModelPreset.all) { preset in
                        Button(preset.name) {
                            ai.applyPreset(preset)
                            customSavedNotice = false
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.vertical, 2)
            }
            TextField(L("接口地址（Base URL，例如 https://api.deepseek.com/v1）", "Base URL (e.g., https://api.openai.com/v1)"), text: $ai.customBaseURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            TextField(L("模型名称（例如 deepseek-chat / qwen-plus）", "Model name (e.g., gpt-4o-mini / deepseek-chat)"), text: $ai.customModel)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField(L("API Key（本地模型如 Ollama 可留空）", "API Key (leave blank for local Ollama)"), text: $ai.customAPIKey)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            Button(L("保存配置", "Save Configuration")) {
                ai.saveCustomConfig()
                customSavedNotice = true
            }
            .disabled(ai.customBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                      ai.customModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            Button {
                customSavedNotice = false
                Task { await ai.testCustomConnection() }
            } label: {
                if ai.isTestingCustom {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(L("正在测试连接…", "Testing connection…"))
                    }
                } else {
                    Label(L("测试连接", "Test Connection"), systemImage: "checkmark.shield")
                }
            }
            .disabled(ai.isTestingCustom || !ai.isReady)

            if customSavedNotice {
                Label(L("已保存（API Key 已加密存于本机钥匙串）", "Saved (API Key stored securely in iOS Keychain)"), systemImage: "checkmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(Color.wechatInk)
            }
            if let msg = ai.customTestMessage {
                Label(msg, systemImage: "checkmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(Color.wechatInk)
            }
            if let err = ai.customTestError {
                Text(err)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } header: {
            Text(L("自定义 OpenAI 兼容模型", "Custom OpenAI-Compatible API"))
        } footer: {
            Text(L(
                "支持任意 OpenAI 兼容接口（DeepSeek、通义千问、OpenAI、中转站或局域网 Ollama）。你的 API Key 仅加密保存在本机 Keychain，不会上传至学伴服务器。",
                "Works with any OpenAI-compatible endpoint (OpenAI, DeepSeek, Qwen, OpenRouter, or local Ollama). Your API Key stays encrypted in iOS Keychain."
            ))
        }
    }

    @ViewBuilder
    private var localSection: some View {
        Section {
            LabeledContent(L("模型", "Model"), value: ModelSetup.modelName)
            if ai.model != nil {
                Label(L("已安装，可离线运行", "Installed · Ready for offline use"), systemImage: "checkmark.circle")
            } else {
                modelActions
            }
            if let error = ai.error {
                Text(error).foregroundStyle(.red)
            }
        } header: {
            Text(L("端侧离线模型", "On-Device Offline Model"))
        } footer: {
            Text(L(
                "模型文件约 1.12 GB。安装后，AI 教练直接在这台 iPhone 上完全离线处理简历、作答和其他输入，不消耗任何云端额度。",
                "~1.12 GB download. Once installed, AI Coach runs 100% offline on your iPhone without using cloud quota."
            ))
        }
    }

    @ViewBuilder
    private var modelActions: some View {
        switch ai.activity {
        case .downloading:
            if let progress = ai.progress {
                ProgressView(value: progress) { Text(L("正在下载模型", "Downloading model")) }
            } else {
                ProgressView(L("正在下载模型…", "Downloading model…"))
            }
            Button(L("取消下载", "Cancel Download")) { ai.cancelDownload() }
        case .installing:
            ProgressView(L("正在校验和安装模型…", "Verifying and installing model…"))
        case nil:
            Button(L("下载模型（魔搭）", "Download Model (Hugging Face)")) { ai.download() }
            Button(L("从「文件」导入官方 GGUF", "Import GGUF from Files")) { showingFilePicker = true }
        }
    }
}

// MARK: - Learner Long-Term Memory Management

struct LearnerMemoryView: View {
    @EnvironmentObject private var study: StudyStore
    @State private var newKind: LearnerMemoryItem.Kind = .preference
    @State private var newContent = ""
    @State private var confirmClear = false

    var body: some View {
        List {
            Section {
                Picker(L("记忆类型", "Category"), selection: $newKind) {
                    ForEach(LearnerMemoryItem.Kind.allCases) { kind in
                        Text(kind.label).tag(kind)
                    }
                }
                TextField(L("例如：希望优先练美式日常口语 / 容易混淆虚拟语气", "e.g., Focus on daily conversation / Often mix up conditionals"), text: $newContent)
                Button(L("添加学习记忆", "Add Memory")) {
                    study.addMemory(kind: newKind, content: newContent)
                    newContent = ""
                }
                .disabled(newContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } header: {
                Text(L("手动补充（当前空间：\(study.activePack.title)）", "Add Manually (Space: \(study.activePack.title))"))
            } footer: {
                Text(L(
                    "AI 教练在陪练对话中也会自动沉淀你的薄弱点与偏好，并按空间隔离保存在本机 SQLite 中，供后续对话个性化参考。",
                    "AI Coach also automatically saves your weaknesses and preferences during chats, isolated per space in local SQLite."
                ))
            }

            Section(L("已记录的学习记忆（\(study.memories.count) 条）", "Saved Memories (\(study.memories.count))")) {
                if study.memories.isEmpty {
                    Text(L(
                        "暂无记忆。和 AI 教练多聊几句，或在上方手动添加你的学习偏好与薄弱点。",
                        "No memories yet. Chat with AI Coach or add your preferences and weak spots above."
                    ))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(study.memories) { item in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: item.kind.symbol)
                                .foregroundStyle(Color.wechatInk)
                                .frame(width: 22)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.kind.label)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.wechatInk)
                                Text(item.content)
                                    .font(.subheadline)
                            }
                        }
                        .padding(.vertical, 2)
                        .swipeActions(edge: .trailing) {
                            Button(L("删除", "Delete"), role: .destructive) {
                                study.deleteMemory(item.id)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(L("学习记忆库", "Learner Memory"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !study.memories.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("清空", "Clear")) { confirmClear = true }
                }
            }
        }
        .alert(L("清空当前空间的学习记忆？", "Clear Space Memories?"), isPresented: $confirmClear) {
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("清空", "Clear"), role: .destructive) { study.clearMemories() }
        } message: {
            Text(L(
                "将删除「\(study.activePack.title)」的全部本机记忆条目，其他学习空间不受影响。",
                "Deletes all local memory entries for \"\(study.activePack.title)\". Other spaces are unaffected."
            ))
        }
    }
}
