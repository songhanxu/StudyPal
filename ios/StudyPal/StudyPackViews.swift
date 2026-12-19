import SwiftUI
import UniformTypeIdentifiers

// MARK: - Reusable Space Switcher Toolbar Button

struct PackSwitcherToolbarMenu: View {
    @EnvironmentObject private var study: StudyStore
    @Binding var showCreatePack: Bool

    var body: some View {
        Menu {
            ForEach(study.visiblePacks) { pack in
                Button {
                    study.selectPack(pack.id)
                } label: {
                    let suffix = pack.isBuiltInTrial ? "（试用）" : ""
                    if pack.id == study.activePack.id {
                        Label("\(pack.title)\(suffix)", systemImage: "checkmark")
                    } else {
                        Label("\(pack.title)\(suffix)", systemImage: pack.icon)
                    }
                }
            }
            Divider()
            Button {
                showCreatePack = true
            } label: {
                Label("新建学习空间", systemImage: "plus")
            }
        } label: {
            HStack(spacing: 4) {
                Text(study.activePack.title)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Color.wechatInk)
        }
    }
}

// MARK: - Create Study Space Sheet

struct CreateStudyPackSheet: View {
    @EnvironmentObject private var study: StudyStore
    @EnvironmentObject private var ai: ModelSetup
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var subtitle = ""
    @State private var mode: StudyMode = .general
    @State private var selectedIcon = "book.closed.fill"
    @State private var autoGenerateCourse = true
    @State private var lessonCount = 5
    @State private var minutesPerLesson = 15
    @State private var difficulty: CourseDifficulty = .beginner
    @State private var isGenerating = false
    @State private var genError: String?
    @State private var createdPackID: String?

    private let iconChoices = [
        "book.closed.fill", "graduationcap.fill", "cpu", "function",
        "globe.asia.australia.fill", "doc.text.magnifyingglass",
        "briefcase.fill", "bubble.left.and.text.bubble.right.fill", "sparkles"
    ]
    private let lessonOptions = [3, 5, 7]
    private let minuteOptions = [10, 15, 30]

    var body: some View {
        NavigationStack {
            Form {
                Section("学习主题") {
                    TextField("例如：英语口语练习、操作系统、PMP 备考", text: $title)
                        .disabled(isGenerating)
                    TextField("学习目标或补充说明（可选，例如：日常旅行交流）", text: $subtitle)
                        .disabled(isGenerating)
                }
                Section {
                    Picker("学习场景", selection: $mode) {
                        ForEach(StudyMode.allCases) { item in
                            Text(item.displayName).tag(item)
                        }
                    }
                    .disabled(isGenerating)
                    .onChange(of: mode) { _, newValue in
                        selectedIcon = newValue.defaultIcon
                    }
                } footer: {
                    Text(mode.coachHint)
                }
                Section {
                    Toggle("创建时由 AI 自动生成课程与练习", isOn: $autoGenerateCourse)
                        .disabled(isGenerating)
                    if autoGenerateCourse {
                        Picker("课程节数", selection: $lessonCount) {
                            ForEach(lessonOptions, id: \.self) { count in
                                Text("\(count) 课").tag(count)
                            }
                        }
                        .pickerStyle(.segmented)
                        .disabled(isGenerating)

                        Picker("单课时长", selection: $minutesPerLesson) {
                            ForEach(minuteOptions, id: \.self) { mins in
                                Text("\(mins) 分钟").tag(mins)
                            }
                        }
                        .pickerStyle(.segmented)
                        .disabled(isGenerating)

                        Picker("当前基础", selection: $difficulty) {
                            ForEach(CourseDifficulty.allCases) { level in
                                Text(level.rawValue).tag(level)
                            }
                        }
                        .disabled(isGenerating)
                    }
                } header: {
                    Text("AI 课程规划")
                } footer: {
                    if autoGenerateCourse {
                        Text("AI 将根据你的主题、课时与时长自动生成完整课程大纲、每课精讲内容和配套练习；后续仍可随时导入个人资料补充。当前引擎：\(ai.activeEngineTitle)。")
                    } else {
                        Text("将先创建一个空白空间，进入后可随时让 AI 生成课程或导入个人资料。")
                    }
                }
                Section("图标") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 48))], spacing: 10) {
                        ForEach(iconChoices, id: \.self) { symbol in
                            Button {
                                selectedIcon = symbol
                            } label: {
                                Image(systemName: symbol)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(selectedIcon == symbol ? Color.black.opacity(0.85) : Color.wechatInk)
                                    .frame(width: 42, height: 42)
                                    .background(
                                        selectedIcon == symbol ? Color.wechat : Color.wechat.opacity(0.14),
                                        in: RoundedRectangle(cornerRadius: 10)
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(isGenerating)
                        }
                    }
                    .padding(.vertical, 4)
                }

                if let genError {
                    Section("提示") {
                        Text(genError).font(.footnote).foregroundStyle(.red)
                        if createdPackID != nil {
                            Button("先进入该学习空间") { dismiss() }
                        }
                    }
                }

                Section {
                    Button {
                        createAndOptionallyGenerate()
                    } label: {
                        if isGenerating {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("AI 正在生成 \(lessonCount) 节课程与练习…")
                            }
                        } else {
                            Text(autoGenerateCourse ? "创建并由 AI 生成课程" : "创建并切换到该空间")
                        }
                    }
                    .buttonStyle(ActionButton())
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isGenerating)
                }
            }
            .navigationTitle("新建学习空间")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(isGenerating)
                }
            }
        }
    }

    private func createAndOptionallyGenerate() {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return }
        genError = nil

        let targetPackID: String
        if let existing = createdPackID {
            targetPackID = existing
        } else if let created = study.createPack(title: cleanTitle, subtitle: subtitle, mode: mode, icon: selectedIcon) {
            targetPackID = created.id
            createdPackID = created.id
        } else {
            return
        }

        guard autoGenerateCourse else {
            dismiss()
            return
        }

        guard ai.isReady else {
            genError = "空间已创建，但当前 AI 引擎不可用（\(ai.setupHint)）。你可以先进入空间，配置好模型后一键生成课程。"
            return
        }

        isGenerating = true
        let req = CoachRequest.generateCoursePlan(
            subject: cleanTitle,
            goal: subtitle,
            mode: mode,
            lessonCount: lessonCount,
            minutesPerLesson: minutesPerLesson,
            difficulty: difficulty
        )
        Task {
            do {
                let raw = try await ai.generate(req)
                let plan = try GeneratedCoursePlan.parse(raw)
                await MainActor.run {
                    study.saveGeneratedCoursePlan(plan, into: targetPackID)
                    isGenerating = false
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    genError = "空间已创建，但自动生成课程失败：\(error.localizedDescription)"
                    isGenerating = false
                }
            }
        }
    }
}

// MARK: - AI Course Generator Sheet (For Existing Space)

struct CourseGeneratorSheet: View {
    @EnvironmentObject private var study: StudyStore
    @EnvironmentObject private var ai: ModelSetup
    @Environment(\.dismiss) private var dismiss

    @State private var lessonCount = 5
    @State private var minutesPerLesson = 15
    @State private var difficulty: CourseDifficulty = .beginner
    @State private var extraNote = ""
    @State private var isGenerating = false
    @State private var genError: String?

    private let lessonOptions = [3, 5, 7]
    private let minuteOptions = [10, 15, 30]

    var body: some View {
        NavigationStack {
            Form {
                Section("目标空间") {
                    LabeledContent("学习主题", value: study.activePack.title)
                    LabeledContent("学习场景", value: study.activePack.mode.displayName)
                    LabeledContent("当前 AI 引擎", value: ai.activeEngineTitle)
                }

                Section {
                    Picker("课程节数", selection: $lessonCount) {
                        ForEach(lessonOptions, id: \.self) { count in
                            Text("\(count) 课").tag(count)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(isGenerating)

                    Picker("单课时长", selection: $minutesPerLesson) {
                        ForEach(minuteOptions, id: \.self) { mins in
                            Text("\(mins) 分钟").tag(mins)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(isGenerating)

                    Picker("当前基础", selection: $difficulty) {
                        ForEach(CourseDifficulty.allCases) { level in
                            Text(level.rawValue).tag(level)
                        }
                    }
                    .disabled(isGenerating)

                    TextField("补充侧重点（可选，例如：旅行点餐与酒店沟通）", text: $extraNote, axis: .vertical)
                        .lineLimit(2...4)
                        .disabled(isGenerating)
                } header: {
                    Text("定制课时与难度")
                } footer: {
                    Text(ai.privacyNotice)
                }

                if let genError {
                    Section("提示") {
                        Text(genError).font(.footnote).foregroundStyle(.red)
                        NavigationLink("AI 模型设置") { ModelSetupView() }
                    }
                }

                Section {
                    Button {
                        generate()
                    } label: {
                        if isGenerating {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("AI 正在编写 \(lessonCount) 节课程与配套练习…")
                            }
                        } else {
                            Text("立即生成 \(lessonCount) 节课程")
                        }
                    }
                    .buttonStyle(ActionButton())
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .disabled(isGenerating)
                }
            }
            .navigationTitle("AI 自动生成课程")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .disabled(isGenerating)
                }
            }
        }
    }

    private func generate() {
        guard ai.isReady else {
            genError = ai.setupHint
            return
        }
        isGenerating = true
        genError = nil
        let req = CoachRequest.generateCoursePlan(
            subject: study.activePack.title,
            goal: study.activePack.subtitle,
            mode: study.activePack.mode,
            lessonCount: lessonCount,
            minutesPerLesson: minutesPerLesson,
            difficulty: difficulty,
            extraNote: extraNote
        )
        Task {
            do {
                let raw = try await ai.generate(req)
                let plan = try GeneratedCoursePlan.parse(raw)
                await MainActor.run {
                    study.saveGeneratedCoursePlan(plan)
                    isGenerating = false
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    genError = error.localizedDescription
                    isGenerating = false
                }
            }
        }
    }
}

// MARK: - AI Topic Quiz Generator Sheet (No Document Required)

struct TopicQuizGeneratorSheet: View {
    var onStartRound: ((PracticeRound) -> Void)? = nil
    @EnvironmentObject private var study: StudyStore
    @EnvironmentObject private var ai: ModelSetup
    @Environment(\.dismiss) private var dismiss

    @State private var focusTopic = ""
    @State private var count = 5
    @State private var difficulty: CourseDifficulty = .intermediate
    @State private var isGenerating = false
    @State private var genError: String?
    @State private var createdChapter: Chapter?

    private let countOptions = [3, 5, 8]

    var body: some View {
        NavigationStack {
            Form {
                Section("专项练习配置") {
                    LabeledContent("当前空间", value: study.activePack.title)
                    TextField(study.activePack.mode.quizFocusPlaceholder, text: $focusTopic)
                        .disabled(isGenerating)
                    Picker("题目数量", selection: $count) {
                        ForEach(countOptions, id: \.self) { n in
                            Text("\(n) 题").tag(n)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(isGenerating)
                    Picker("难度", selection: $difficulty) {
                        ForEach(CourseDifficulty.allCases) { level in
                            Text(level.rawValue).tag(level)
                        }
                    }
                    .disabled(isGenerating)
                }

                Section {
                    Button {
                        generate()
                    } label: {
                        if isGenerating {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("AI 正在定制 \(count) 道专项练习…")
                            }
                        } else {
                            Text("AI 生成专项练习（\(ai.mode.shortLabel)）")
                        }
                    }
                    .buttonStyle(ActionButton())
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .disabled(isGenerating)
                } footer: {
                    Text(ai.privacyNotice)
                }

                if let genError {
                    Section("提示") {
                        Text(genError).font(.footnote).foregroundStyle(.red)
                        NavigationLink("AI 模型设置") { ModelSetupView() }
                    }
                }

                if let chapter = createdChapter {
                    Section("已生成并加入练习库") {
                        Text(chapter.title).font(.headline)
                        Text(chapter.summary).font(.subheadline).foregroundStyle(.secondary)
                        if let onStartRound {
                            Button("立刻开始练习（\(chapter.questions.count) 题）") {
                                let round = PracticeRound(title: chapter.title, questions: chapter.questions)
                                dismiss()
                                onStartRound(round)
                            }
                            .buttonStyle(ActionButton())
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                        } else {
                            Button("完成并返回") { dismiss() }
                        }
                    }
                }
            }
            .navigationTitle("AI 生成专项练习")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .disabled(isGenerating)
                }
            }
        }
    }

    private func generate() {
        guard ai.isReady else {
            genError = ai.setupHint
            return
        }
        isGenerating = true
        genError = nil
        createdChapter = nil
        let req = CoachRequest.topicQuiz(
            subject: study.activePack.title,
            focusTopic: focusTopic,
            mode: study.activePack.mode,
            count: count,
            difficulty: difficulty
        )
        Task {
            do {
                let raw = try await ai.generate(req)
                let quiz = try GeneratedTopicQuiz.parse(raw)
                await MainActor.run {
                    createdChapter = study.saveGeneratedTopicQuiz(quiz)
                    isGenerating = false
                }
            } catch {
                await MainActor.run {
                    genError = error.localizedDescription
                    isGenerating = false
                }
            }
        }
    }
}

// MARK: - Document-to-Course & Quiz Generator (On-Device AI)

struct DocumentQuizGeneratorView: View {
    @EnvironmentObject private var study: StudyStore
    @EnvironmentObject private var ai: ModelSetup
    @Environment(\.dismiss) private var dismiss

    @State private var docTitle = ""
    @State private var filename = ""
    @State private var content = ""
    @State private var showImporter = false
    @State private var importError: String?
    @State private var isGenerating = false
    @State private var generated: GeneratedStudyMaterial?
    @State private var genError: String?
    @State private var savedNotice: String?

    var body: some View {
        Form {
            Section {
                TextField("资料标题（例如：第 3 章 进程调度）", text: $docTitle)
                Button {
                    showImporter = true
                } label: {
                    Label(filename.isEmpty ? "从「文件」导入 PDF / DOCX / TXT" : "已导入：\(filename)", systemImage: "doc.badge.plus")
                }
                TextField("或直接粘贴笔记、教材段落、文章正文…", text: $content, axis: .vertical)
                    .lineLimit(6...14)
            } header: {
                Text("学习资料（当前空间：\(study.activePack.title)）")
            } footer: {
                Text("导入的文档仅保存在当前账号的本机 SQLite 数据库中。若当前处于「Agent 试用包」，生成内容会自动新建你的专属空间保存。")
            }

            if let importError {
                Section {
                    Text(importError).font(.footnote).foregroundStyle(.red)
                }
            }

            Section {
                Button {
                    saveDocumentOnly()
                } label: {
                    Label("仅保存为空间资料", systemImage: "tray.and.arrow.down")
                }
                .disabled(content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isGenerating)

                Button {
                    runGeneration()
                } label: {
                    if isGenerating {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("AI 正在提炼要点并出题…")
                        }
                    } else {
                        Text("AI 生成知识卡片与自测题（\(ai.mode.shortLabel)）")
                    }
                }
                .buttonStyle(ActionButton())
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .disabled(content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isGenerating)
            } footer: {
                Text(ai.privacyNotice)
            }

            if let genError {
                Section("提示") {
                    Text(genError).font(.footnote).foregroundStyle(.red)
                    NavigationLink("AI 模型设置") { ModelSetupView() }
                }
            }

            if let savedNotice {
                Section {
                    Label(savedNotice, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.wechatInk)
                }
            }

            if let generated {
                Section("已生成并保存到空间") {
                    Text(generated.summary).font(.subheadline)
                    LabeledContent("提炼核心要点", value: "\(generated.keyPoints.count) 个")
                    LabeledContent("生成自测题目", value: "\(generated.questions.count) 道")
                    Button("完成并返回") { dismiss() }
                }
            }
        }
        .navigationTitle("导入资料与自动出题")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: ResumeDocument.allowedTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                importError = nil
                Task {
                    do {
                        let extracted = try await Task.detached(priority: .userInitiated) {
                            try ResumeDocument.read(url)
                        }.value
                        await MainActor.run {
                            filename = url.lastPathComponent
                            if docTitle.isEmpty {
                                docTitle = url.deletingPathExtension().lastPathComponent
                            }
                            content = extracted
                        }
                    } catch {
                        await MainActor.run {
                            importError = error.localizedDescription
                        }
                    }
                }
            case .failure(let error):
                importError = error.localizedDescription
            }
        }
    }

    private func saveDocumentOnly() {
        let title = docTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if study.addDocument(title: title, filename: filename, content: content) != nil {
            savedNotice = "已保存到当前空间的「我的资料」"
        }
    }

    private func runGeneration() {
        guard ai.isReady else {
            genError = ai.setupHint
            return
        }
        let cleanContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanContent.isEmpty else { return }
        let title = docTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (filename.isEmpty ? "自定义资料" : filename)
            : docTitle.trimmingCharacters(in: .whitespacesAndNewlines)

        _ = study.addDocument(title: title, filename: filename, content: cleanContent)

        isGenerating = true
        genError = nil
        savedNotice = nil

        let req = CoachRequest.studyMaterialQuiz(
            title: title,
            content: cleanContent,
            subject: study.activePack.title,
            mode: study.activePack.mode
        )
        Task {
            do {
                let output = try await ai.generate(req)
                let parsed = try GeneratedStudyMaterial.parse(output)
                await MainActor.run {
                    study.saveGeneratedStudyMaterial(parsed, sourceTitle: title)
                    generated = parsed
                    savedNotice = "已生成课程章节与 \(parsed.questions.count) 道自测题，可在「学习」和「练习」中查看。"
                    isGenerating = false
                }
            } catch {
                await MainActor.run {
                    genError = error.localizedDescription
                    isGenerating = false
                }
            }
        }
    }
}

// MARK: - Study Pack Management View (Profile)

struct StudyPackManagementView: View {
    @EnvironmentObject private var study: StudyStore
    @State private var showCreatePack = false
    @State private var showImporter = false
    @State private var showExporter = false
    @State private var exportDocument: StudyPackFileDocument?
    @State private var notice: String?
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section("我的学习空间") {
                ForEach(study.visiblePacks) { pack in
                    Button {
                        study.selectPack(pack.id)
                    } label: {
                        HStack(spacing: 12) {
                            IconTile(symbol: pack.icon)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(pack.title).font(.headline).foregroundStyle(.primary)
                                    if pack.isBuiltInTrial {
                                        Text("试用")
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.wechat.opacity(0.16), in: Capsule())
                                            .foregroundStyle(Color.wechatInk)
                                    }
                                }
                                Text("\(pack.mode.displayName) · \(pack.totalCourseChapters) 章 · \(pack.totalQuestions.formatted()) 题")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if pack.id == study.activePack.id {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Color.wechatInk)
                                    .font(.body.weight(.semibold))
                            }
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        if !pack.isBuiltInTrial {
                            Button("删除", role: .destructive) {
                                study.deletePack(pack.id)
                            }
                        }
                    }
                }
                Button {
                    showCreatePack = true
                } label: {
                    Label("新建学习空间", systemImage: "plus.circle")
                }
            }

            Section("内置试用包") {
                if study.isBuiltInTrialHidden {
                    Button("恢复「Agent 求职与面试（试用）」") {
                        study.setBuiltInTrialHidden(false)
                    }
                } else {
                    Button("隐藏「Agent 求职与面试（试用）」") {
                        study.setBuiltInTrialHidden(true)
                    }
                    .disabled(study.visiblePacks.filter { !$0.isBuiltInTrial }.isEmpty)
                }
            }

            Section {
                Button {
                    showImporter = true
                } label: {
                    Label("导入学习包（.json）", systemImage: "square.and.arrow.down")
                }
                Button {
                    if let data = study.exportActivePackData() {
                        exportDocument = StudyPackFileDocument(data: data)
                        showExporter = true
                    }
                } label: {
                    Label("导出当前空间为学习包", systemImage: "square.and.arrow.up")
                }
            } header: {
                Text("学习包导入与导出")
            } footer: {
                Text("导出的学习包仅包含课程与题目结构，不包含个人账号与做题记录。")
            }

            if let notice {
                Section { Text(notice).font(.footnote).foregroundStyle(Color.wechatInk) }
            }
            if let errorMessage {
                Section { Text(errorMessage).font(.footnote).foregroundStyle(.red) }
            }
        }
        .navigationTitle("学习空间管理")
        .sheet(isPresented: $showCreatePack) {
            CreateStudyPackSheet()
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
            errorMessage = nil
            notice = nil
            switch result {
            case .success(let url):
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                do {
                    let data = try Data(contentsOf: url)
                    let pack = try study.importStudyPack(from: data)
                    notice = "已导入学习包「\(pack.title)」并切换为当前空间。"
                } catch {
                    errorMessage = "导入失败：\(error.localizedDescription)"
                }
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
        .fileExporter(
            isPresented: $showExporter,
            document: exportDocument,
            contentType: .json,
            defaultFilename: "\(study.activePack.title).studypack"
        ) { result in
            if case .success = result {
                notice = "已导出「\(study.activePack.title)」学习包。"
            }
        }
    }
}

// MARK: - Account Management View (Upgrade Guest, Switch, Delete)

struct AccountManagementView: View {
    @EnvironmentObject private var auth: AuthManager
    @Environment(\.dismiss) private var dismiss
    @State private var displayName = ""
    @State private var upgradeUsername = ""
    @State private var upgradePassword = ""
    @State private var message: String?
    @State private var errorMessage: String?
    @State private var confirmDelete = false

    var body: some View {
        Form {
            if let user = auth.currentUser {
                Section("当前账号") {
                    LabeledContent("身份", value: user.badgeText)
                    if let username = user.username {
                        LabeledContent("账号名", value: username)
                    }
                    LabeledContent("注册时间", value: user.createdAt.formatted(date: .abbreviated, time: .shortened))
                }

                Section("修改昵称") {
                    TextField("输入新昵称", text: $displayName)
                    Button("保存昵称") {
                        Task {
                            do {
                                try await auth.updateDisplayName(displayName)
                                message = "昵称已更新"
                                errorMessage = nil
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        }
                    }
                    .disabled(auth.isBusy || displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if user.isGuest {
                    Section {
                        TextField("设置账号名或邮箱（3–48 位）", text: $upgradeUsername)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("设置密码（至少 6 位）", text: $upgradePassword)
                        Button("升级为正式账号（保留全部数据）") {
                            Task {
                                do {
                                    try await auth.upgradeGuest(username: upgradeUsername, displayName: displayName, password: upgradePassword)
                                    message = "已升级为正式账号，你的所有学习空间与记录均已保留并同步云端。"
                                    errorMessage = nil
                                } catch {
                                    errorMessage = error.localizedDescription
                                }
                            }
                        }
                        .buttonStyle(ActionButton())
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                        .disabled(auth.isBusy)
                    } header: {
                        Text("升级访客账号")
                    } footer: {
                        Text("升级后可在其他设备使用账号密码登录并自动同步学习数据。")
                    }
                }

                if let message {
                    Section { Text(message).font(.footnote).foregroundStyle(Color.wechatInk) }
                }
                if let errorMessage {
                    Section { Text(errorMessage).font(.footnote).foregroundStyle(.red) }
                }

                Section {
                    Button("退出登录") {
                        Task {
                            await auth.signOut()
                            dismiss()
                        }
                    }
                    Button("永久注销账号并清除云端与本机数据", role: .destructive) {
                        confirmDelete = true
                    }
                }
            }
        }
        .navigationTitle("账号与隔离")
        .onAppear {
            displayName = auth.currentUser?.displayName ?? ""
        }
        .alert("确认注销账号？", isPresented: $confirmDelete) {
            Button("取消", role: .cancel) {}
            Button("永久注销", role: .destructive) {
                Task {
                    try? await auth.deleteCurrentAccount()
                    dismiss()
                }
            }
        } message: {
            Text("该账号在服务端与本机 SQLite 中的所有学习空间、导入资料、做题进度和会话都将永久删除，且无法恢复。")
        }
    }
}
