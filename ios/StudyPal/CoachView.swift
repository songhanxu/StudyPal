import SwiftUI

struct CoachView: View {
    @EnvironmentObject private var study: StudyStore
    @EnvironmentObject private var ai: ModelSetup
    @EnvironmentObject private var generation: InterviewGeneration
    @State private var showInterviewResult = false
    @State private var request: CoachRequest?
    @State private var archivedInterview: InterviewRecord?
    @State private var showCreatePack = false

    var body: some View {
        NavigationStack {
            List {
                if ai.model == nil {
                    Section {
                        NavigationLink("安装端侧模型") { ModelSetupView() }
                    } footer: {
                        Text("安装端侧模型后即可完全离线使用 AI 教练。课程和题库无需模型即可离线学习。")
                    }
                }

                Section {
                    NavigationLink {
                        DocumentQuizGeneratorView()
                    } label: {
                        Label("导入资料生成课程与自测题", systemImage: "doc.text.magnifyingglass")
                    }
                    NavigationLink {
                        CoachInputView(mode: .explanation)
                    } label: {
                        Label("知识点精讲", systemImage: "lightbulb")
                    }
                    Button {
                        request = .plan(mistakes: study.dueReviewQuestions.isEmpty ? study.mistakes : study.dueReviewQuestions, subject: study.activePack.title)
                    } label: {
                        Label("制定 3 天复习计划", systemImage: "calendar")
                    }
                    .disabled(study.mistakes.isEmpty && study.dueReviewQuestions.isEmpty)
                } header: {
                    Text("通用学习教练 · \(study.activePack.title)")
                } footer: {
                    Text("在练习时输入或口述回答，可请 AI 按当前学科场景做费曼点评与深挖追问。")
                }

                Section(study.activePack.mode == .interview ? "求职面试专项" : "求职面试模式（可选）") {
                    NavigationLink {
                        CoachInputView(mode: .interview)
                    } label: {
                        Label("根据简历出面试题", systemImage: "person.text.rectangle")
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
                    Section("模拟面试记录（仅当前账号可见）") {
                        ForEach(generation.history) { record in
                            Button {
                                archivedInterview = record
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(record.result.displayTitle)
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
            .navigationTitle("AI 教练")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    PackSwitcherToolbarMenu(showCreatePack: $showCreatePack)
                }
            }
            .sheet(isPresented: $showCreatePack) {
                CreateStudyPackSheet()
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

private struct CoachInputView: View {
    enum Mode { case interview, explanation }
    private enum DocumentTarget { case resume, job }
    let mode: Mode
    @EnvironmentObject private var study: StudyStore
    @EnvironmentObject private var ai: ModelSetup
    @EnvironmentObject private var generation: InterviewGeneration
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var request: CoachRequest?
    @State private var showImporter = false
    @State private var importJob: Task<Void, Never>?
    @State private var importTarget: DocumentTarget = .resume
    @State private var inputError: String?

    private var interview: Bool { mode == .interview }
    private var text: String { interview ? generation.draft.resume : input }

    var body: some View {
        Form {
            if interview {
                Section {
                    TextField("岗位名称（可选）", text: $generation.draft.role)
                    documentButton(.job, filename: generation.draft.jobFilename)
                    TextField("粘贴岗位职责、任职要求或业务背景", text: $generation.draft.jobDescription, axis: .vertical)
                        .lineLimit(4...10)
                        .disabled(importJob != nil)
                } header: {
                    Text("目标岗位")
                } footer: {
                    Text("岗位描述可选。提供具体职责和要求，AI 可以据此判断可能的面试重点。")
                }
                Section {
                    documentButton(.resume, filename: generation.draft.resumeFilename)
                    TextField("粘贴项目经历和技能", text: $generation.draft.resume, axis: .vertical)
                        .lineLimit(8...15)
                        .disabled(importJob != nil)
                } header: {
                    Text("简历正文")
                } footer: {
                    Text("支持 PDF、DOCX 和 TXT。导入会替换对应正文，可编辑后再提交。")
                }
            } else {
                Section("想学的知识点（\(study.activePack.title)）") {
                    TextField("输入任意概念，例如：进程调度、英语从句、或 Agent 记忆", text: $input, axis: .vertical)
                        .lineLimit(3...8)
                }
            }
            Section {
                Button(interview ? "生成面试题" : "查看讲解") {
                    let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let target = generation.draft.role.trimmingCharacters(in: .whitespacesAndNewlines)
                    let next: CoachRequest = interview
                        ? .interview(resume: clean, role: target, jobDescription: generation.draft.jobDescription.trimmingCharacters(in: .whitespacesAndNewlines))
                        : .explain(topic: clean, subject: study.activePack.title, mode: study.activePack.mode)
                    guard next.input.count <= LocalModel.maxInputCharacters else {
                        inputError = interview ? "岗位描述与简历合计超过 18,000 字符，请精简后再继续。"
                                               : "内容超过 18,000 字符，请精简后再继续。"
                        return
                    }
                    inputError = nil
                    if interview {
                        guard let model = ai.model else {
                            inputError = "请安装端侧模型。"
                            return
                        }
                        generation.start(next, using: model)
                        dismiss()
                    } else {
                        request = next
                    }
                }
                .disabled(importJob != nil || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || (interview && generation.isRunning))
                if interview && generation.isRunning {
                    Button("返回 AI 教练查看进度") { dismiss() }
                }
                if interview && ai.model == nil {
                    NavigationLink("端侧模型") { ModelSetupView() }
                }
                if let inputError {
                    Text(inputError).font(.footnote).foregroundStyle(.red)
                }
                if interview, let saveError = generation.draftSaveError {
                    Text(saveError).font(.footnote).foregroundStyle(.red)
                }
            } footer: {
                if interview, ai.model != nil {
                    Text("简历和岗位描述会在这台 iPhone 上处理。")
                }
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: ResumeDocument.allowedTypes, onCompletion: importDocument)
        .onDisappear {
            importJob?.cancel()
            importJob = nil
        }
        .navigationTitle(interview ? "简历出题" : "知识点讲解")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $request) { request in
            NavigationStack { CoachResultView(request: request) }
        }
    }

    private func documentButton(_ target: DocumentTarget, filename: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                importTarget = target
                showImporter = true
            } label: {
                Label(target == .job ? "导入岗位描述" : "导入简历文档", systemImage: "doc.badge.plus")
            }
            .disabled(importJob != nil)
            if importJob != nil, importTarget == target {
                ProgressView("正在提取文字…")
            } else if let filename {
                LabeledContent("已导入", value: filename)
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
                if let output {
                    Text(output).textSelection(.enabled).studyCard()
                    ShareLink(item: output) { Label("分享结果", systemImage: "square.and.arrow.up") }
                } else if job != nil {
                    ProgressView("正在生成…").studyCard()
                } else if let model = ai.model {
                    if let error {
                        Label(error, systemImage: "exclamationmark.circle")
                            .foregroundStyle(.red)
                            .studyCard()
                    }
                    Button(error == nil ? "在设备上生成" : "重试") { generate(model) }
                        .buttonStyle(ActionButton())
                } else {
                    NavigationLink("安装端侧模型") { ModelSetupView() }
                        .studyCard()
                }
            }
            .padding()
        }
        .background(Color.studyBackground)
        .navigationTitle(request.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
        }
        .onDisappear { job?.cancel() }
    }

    private func generate(_ model: LocalModel) {
        error = nil
        job = Task {
            defer { job = nil }
            do {
                output = try await model.generate(request)
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}

struct ModelSetupView: View {
    @EnvironmentObject private var ai: ModelSetup
    @State private var showingFilePicker = false

    var body: some View {
        Form {
            Section {
                LabeledContent("模型", value: ModelSetup.modelName)
                if ai.model != nil {
                    Label("已安装，可离线运行", systemImage: "checkmark.circle")
                } else {
                    modelActions
                }
                if let error = ai.error {
                    Text(error).foregroundStyle(.red)
                }
            } footer: {
                Text("模型文件约 1.12 GB。安装后，AI 教练直接在这台 iPhone 上处理简历、作答和其他输入。")
            }
        }
        .navigationTitle("端侧模型")
        .fileImporter(isPresented: $showingFilePicker, allowedContentTypes: [ModelSetup.fileType],
                      onCompletion: ai.importFile)
    }

    @ViewBuilder
    private var modelActions: some View {
        switch ai.activity {
        case .downloading:
            if let progress = ai.progress {
                ProgressView(value: progress) { Text("正在下载模型") }
            } else {
                ProgressView("正在下载模型…")
            }
            Button("取消下载") { ai.cancelDownload() }
        case .installing:
            ProgressView("正在校验和安装模型…")
        case nil:
            Button("下载模型（魔搭）") { ai.download() }
            Button("从「文件」导入官方 GGUF") { showingFilePicker = true }
        }
    }
}
