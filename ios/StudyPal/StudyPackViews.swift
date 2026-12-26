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
                    let suffix = pack.isBuiltInTrial ? L("（试用）", " (Starter)") : ""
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
                Label(L("新建学习空间", "New Study Space"), systemImage: "plus")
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
                Section(L("学习主题", "Study Topic")) {
                    TextField(L("例如：英语口语练习、操作系统、PMP 备考", "e.g., Spoken English, Operating Systems, PMP Prep"), text: $title)
                    TextField(L("学习目标或补充说明（可选，例如：日常旅行交流）", "Goal or notes (optional, e.g., everyday travel)"), text: $subtitle)
                }
                Section {
                    Picker(L("学习场景", "Study Mode"), selection: $mode) {
                        ForEach(StudyMode.allCases) { item in
                            Text(item.displayName).tag(item)
                        }
                    }
                    .onChange(of: mode) { _, newValue in
                        selectedIcon = newValue.defaultIcon
                    }
                } footer: {
                    Text(mode.coachHint)
                }
                Section {
                    Toggle(L("创建时由 AI 自动生成课程与练习", "Auto-generate lessons & quizzes with AI"), isOn: $autoGenerateCourse)
                    if autoGenerateCourse {
                        Picker(L("课程节数", "Lessons"), selection: $lessonCount) {
                            ForEach(lessonOptions, id: \.self) { count in
                                Text(L("\(count) 课", "\(count) lessons")).tag(count)
                            }
                        }
                        .pickerStyle(.segmented)

                        Picker(L("单课时长", "Per Lesson"), selection: $minutesPerLesson) {
                            ForEach(minuteOptions, id: \.self) { mins in
                                Text(L("\(mins) 分钟", "\(mins) min")).tag(mins)
                            }
                        }
                        .pickerStyle(.segmented)

                        Picker(L("当前基础", "Current Level"), selection: $difficulty) {
                            ForEach(CourseDifficulty.allCases) { level in
                                Text(level.displayName).tag(level)
                            }
                        }
                    }
                } header: {
                    Text(L("AI 课程规划", "AI Course Plan"))
                } footer: {
                    if autoGenerateCourse {
                        Text(L(
                            "点击后将立刻返回主页并在后台生成课程与练习，完成后自动更新。当前引擎：\(ai.activeEngineTitle)。",
                            "Generation runs in the background after you return to Home and updates automatically. Engine: \(ai.activeEngineTitle)."
                        ))
                    } else {
                        Text(L(
                            "将先创建一个空白空间，进入后可随时让 AI 生成课程。",
                            "Creates an empty space first. You can generate lessons with AI anytime."
                        ))
                    }
                }
                Section(L("图标", "Icon")) {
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
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    Button(autoGenerateCourse ? L("创建并开始后台生成课程", "Create & Generate Course") : L("创建并切换到该空间", "Create & Switch Space")) {
                        createAndOptionallyGenerate()
                    }
                    .buttonStyle(ActionButton())
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle(L("新建学习空间", "New Study Space"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("取消", "Cancel")) { dismiss() }
                }
            }
        }
    }

    private func createAndOptionallyGenerate() {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return }
        guard let created = study.createPack(title: cleanTitle, subtitle: subtitle, mode: mode, icon: selectedIcon) else {
            return
        }
        if autoGenerateCourse {
            study.startCourseGeneration(
                for: created.id,
                subject: cleanTitle,
                goal: subtitle,
                mode: mode,
                lessonCount: lessonCount,
                minutesPerLesson: minutesPerLesson,
                difficulty: difficulty,
                using: ai
            )
        }
        dismiss()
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

    private let lessonOptions = [3, 5, 7]
    private let minuteOptions = [10, 15, 30]

    private var isAlreadyRunning: Bool {
        study.activeCourseGeneration?.isRunning == true
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(L("目标空间", "Target Space")) {
                    LabeledContent(L("学习主题", "Topic"), value: study.activePack.title)
                    LabeledContent(L("学习场景", "Mode"), value: study.activePack.mode.displayName)
                    LabeledContent(L("当前 AI 引擎", "AI Engine"), value: ai.activeEngineTitle)
                }

                Section {
                    Picker(L("课程节数", "Lessons"), selection: $lessonCount) {
                        ForEach(lessonOptions, id: \.self) { count in
                            Text(L("\(count) 课", "\(count) lessons")).tag(count)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker(L("单课时长", "Per Lesson"), selection: $minutesPerLesson) {
                        ForEach(minuteOptions, id: \.self) { mins in
                            Text(L("\(mins) 分钟", "\(mins) min")).tag(mins)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker(L("当前基础", "Current Level"), selection: $difficulty) {
                        ForEach(CourseDifficulty.allCases) { level in
                            Text(level.displayName).tag(level)
                        }
                    }

                    TextField(L("补充侧重点（可选，例如：旅行点餐与酒店沟通）", "Focus areas (optional, e.g., dining & hotel check-in)"), text: $extraNote, axis: .vertical)
                        .lineLimit(2...4)
                } header: {
                    Text(L("定制课时与难度", "Customize Pace & Level"))
                } footer: {
                    Text(L(
                        "点击后将立刻返回主页并在后台生成，完成后课程会自动刷新显示。\(ai.privacyNotice)",
                        "Runs in the background after you return to Home and updates automatically. \(ai.privacyNotice)"
                    ))
                }

                Section {
                    Button(isAlreadyRunning
                           ? L("当前空间正在后台生成课程…", "Generating course in background…")
                           : L("开始生成 \(lessonCount) 节课程", "Generate \(lessonCount) Lessons")) {
                        study.startCourseGeneration(
                            subject: study.activePack.title,
                            goal: study.activePack.subtitle,
                            mode: study.activePack.mode,
                            lessonCount: lessonCount,
                            minutesPerLesson: minutesPerLesson,
                            difficulty: difficulty,
                            extraNote: extraNote,
                            using: ai
                        )
                        dismiss()
                    }
                    .buttonStyle(ActionButton())
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .disabled(isAlreadyRunning)
                }
            }
            .navigationTitle(L("AI 自动生成课程", "Generate Course with AI"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("关闭", "Close")) { dismiss() }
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

    private let countOptions = [3, 5, 8]

    private var isAlreadyRunning: Bool {
        study.activeQuizGeneration?.isRunning == true
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(L("专项练习配置", "Quiz Settings")) {
                    LabeledContent(L("当前空间", "Space"), value: study.activePack.title)
                    TextField(study.activePack.mode.quizFocusPlaceholder, text: $focusTopic)
                    Picker(L("题目数量", "Questions"), selection: $count) {
                        ForEach(countOptions, id: \.self) { n in
                            Text(L("\(n) 题", "\(n) Qs")).tag(n)
                        }
                    }
                    .pickerStyle(.segmented)
                    Picker(L("难度", "Difficulty"), selection: $difficulty) {
                        ForEach(CourseDifficulty.allCases) { level in
                            Text(level.displayName).tag(level)
                        }
                    }
                }

                Section {
                    Button(isAlreadyRunning
                           ? L("正在后台生成专项练习…", "Generating quiz in background…")
                           : L("开始后台生成（\(count) 题）", "Generate \(count) Questions")) {
                        study.startTopicQuizGeneration(
                            subject: study.activePack.title,
                            focusTopic: focusTopic,
                            mode: study.activePack.mode,
                            count: count,
                            difficulty: difficulty,
                            using: ai
                        )
                        dismiss()
                    }
                    .buttonStyle(ActionButton())
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .disabled(isAlreadyRunning)
                } footer: {
                    Text(L(
                        "点击后将立刻返回练习页并在后台生成，完成后会自动出现在练习列表中。\(ai.privacyNotice)",
                        "Runs in the background and appears in Practice once ready. \(ai.privacyNotice)"
                    ))
                }
            }
            .navigationTitle(L("AI 生成专项练习", "Generate Topic Quiz"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("关闭", "Close")) { dismiss() }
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
                TextField(L("资料标题（例如：第 3 章 进程调度）", "Document title (e.g., Ch. 3 Process Scheduling)"), text: $docTitle)
                Button {
                    showImporter = true
                } label: {
                    Label(
                        filename.isEmpty
                            ? L("从「文件」导入 PDF / DOCX / TXT", "Import PDF / DOCX / TXT from Files")
                            : L("已导入：\(filename)", "Imported: \(filename)"),
                        systemImage: "doc.badge.plus"
                    )
                }
                TextField(L("或直接粘贴笔记、教材段落、文章正文…", "Or paste notes, textbook excerpts, or articles…"), text: $content, axis: .vertical)
                    .lineLimit(6...14)
            } header: {
                Text(L("学习资料（当前空间：\(study.activePack.title)）", "Study Material (Space: \(study.activePack.title))"))
            } footer: {
                Text(L(
                    "导入的文档仅保存在当前账号的本机 SQLite 数据库中。若当前处于试用空间，生成内容会自动新建你的专属空间保存。",
                    "Imported files stay in your local SQLite database on this device. If you're in the starter space, generated content is saved into a new personal space."
                ))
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
                    Label(L("仅保存为空间资料", "Save Document Only"), systemImage: "tray.and.arrow.down")
                }
                .disabled(content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isGenerating)

                Button {
                    runGeneration()
                } label: {
                    if isGenerating {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(L("AI 正在提炼要点并出题…", "Extracting key points & generating quiz…"))
                        }
                    } else {
                        Text(L("AI 生成知识卡片与自测题（\(ai.mode.shortLabel)）", "Generate Summary & Quiz (\(ai.mode.shortLabel))"))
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
                Section(L("提示", "Notice")) {
                    Text(genError).font(.footnote).foregroundStyle(.red)
                    NavigationLink(L("AI 模型设置", "AI Model Settings")) { ModelSetupView() }
                }
            }

            if let savedNotice {
                Section {
                    Label(savedNotice, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.wechatInk)
                }
            }

            if let generated {
                Section(L("已生成并保存到空间", "Saved to Space")) {
                    CoachMarkdown(generated.summary)
                    LabeledContent(L("提炼核心要点", "Key Points"), value: L("\(generated.keyPoints.count) 个", "\(generated.keyPoints.count)"))
                    LabeledContent(L("生成自测题目", "Questions"), value: L("\(generated.questions.count) 道", "\(generated.questions.count)"))
                    Button(L("完成并返回", "Done")) { dismiss() }
                }
            }
        }
        .navigationTitle(L("导入资料与自动出题", "Import & Generate Quiz"))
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
            savedNotice = L("已保存到当前空间的「我的资料」", "Saved to My Documents in this space.")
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
            ? (filename.isEmpty ? L("自定义资料", "Custom Document") : filename)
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
                let parsed = try await ai.generateJSON(req, parse: GeneratedStudyMaterial.parse)
                await MainActor.run {
                    study.saveGeneratedStudyMaterial(parsed, sourceTitle: title)
                    generated = parsed
                    savedNotice = L(
                        "已生成课程章节与 \(parsed.questions.count) 道自测题，可在「学习」和「练习」中查看。",
                        "Generated a lesson and \(parsed.questions.count) quiz questions. Check Learn and Practice."
                    )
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
            Section(L("我的学习空间", "My Study Spaces")) {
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
                                        Text(L("试用", "Starter"))
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.wechat.opacity(0.16), in: Capsule())
                                            .foregroundStyle(Color.wechatInk)
                                    }
                                }
                                Text(L(
                                    "\(pack.mode.displayName) · \(pack.totalCourseChapters) 章 · \(pack.totalQuestions.formatted()) 题",
                                    "\(pack.mode.displayName) · \(pack.totalCourseChapters) lessons · \(pack.totalQuestions.formatted()) Qs"
                                ))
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
                            Button(L("删除", "Delete"), role: .destructive) {
                                study.deletePack(pack.id)
                            }
                        }
                    }
                }
                Button {
                    showCreatePack = true
                } label: {
                    Label(L("新建学习空间", "New Study Space"), systemImage: "plus.circle")
                }
            }

            Section(L("内置试用包", "Built-in Starter Space")) {
                if study.isBuiltInTrialHidden {
                    Button(L("恢复内置试用空间", "Restore Built-in Starter Space")) {
                        study.setBuiltInTrialHidden(false)
                    }
                } else {
                    Button(L("隐藏内置试用空间", "Hide Built-in Starter Space")) {
                        study.setBuiltInTrialHidden(true)
                    }
                    .disabled(study.visiblePacks.filter { !$0.isBuiltInTrial }.isEmpty)
                }
            }

            Section {
                Button {
                    showImporter = true
                } label: {
                    Label(L("导入学习包（.json）", "Import Study Pack (.json)"), systemImage: "square.and.arrow.down")
                }
                Button {
                    if let data = study.exportActivePackData() {
                        exportDocument = StudyPackFileDocument(data: data)
                        showExporter = true
                    }
                } label: {
                    Label(L("导出当前空间为学习包", "Export Current Space"), systemImage: "square.and.arrow.up")
                }
            } header: {
                Text(L("学习包导入与导出", "Import & Export"))
            } footer: {
                Text(L(
                    "导出的学习包仅包含课程与题目结构，不包含个人账号与做题记录。",
                    "Exported study packs contain only lessons and questions — no account or progress data."
                ))
            }

            if let notice {
                Section { Text(notice).font(.footnote).foregroundStyle(Color.wechatInk) }
            }
            if let errorMessage {
                Section { Text(errorMessage).font(.footnote).foregroundStyle(.red) }
            }
        }
        .navigationTitle(L("学习空间管理", "Manage Study Spaces"))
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
                    notice = L(
                        "已导入学习包「\(pack.title)」并切换为当前空间。",
                        "Imported \"\(pack.title)\" and switched to it."
                    )
                } catch {
                    errorMessage = L("导入失败：\(error.localizedDescription)", "Import failed: \(error.localizedDescription)")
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
                notice = L("已导出「\(study.activePack.title)」学习包。", "Exported \"\(study.activePack.title)\".")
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
                Section(L("当前账号", "Current Account")) {
                    LabeledContent(L("身份", "Role"), value: user.badgeText)
                    if let username = user.username {
                        LabeledContent(L("账号名", "Username"), value: username)
                    }
                    LabeledContent(L("注册时间", "Created"), value: user.createdAt.formatted(date: .abbreviated, time: .shortened))
                }

                Section(L("修改昵称", "Display Name")) {
                    TextField(L("输入新昵称", "Enter new display name"), text: $displayName)
                    Button(L("保存昵称", "Save Name")) {
                        Task {
                            do {
                                try await auth.updateDisplayName(displayName)
                                message = L("昵称已更新", "Display name updated.")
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
                        TextField(L("设置账号名或邮箱（3–48 位）", "Username or email (3–48 chars)"), text: $upgradeUsername)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField(L("设置密码（至少 6 位）", "Password (6+ characters)"), text: $upgradePassword)
                        Button(L("升级为正式账号（保留全部数据）", "Upgrade to Full Account (Keep All Data)")) {
                            Task {
                                do {
                                    try await auth.upgradeGuest(username: upgradeUsername, displayName: displayName, password: upgradePassword)
                                    message = L(
                                        "已升级为正式账号，你的所有学习空间与记录均已保留并同步云端。",
                                        "Upgraded! All your study spaces and progress are preserved and synced."
                                    )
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
                        Text(L("升级访客账号", "Upgrade Guest Account"))
                    } footer: {
                        Text(L(
                            "升级后可在其他设备使用账号密码登录并自动同步学习数据。",
                            "Sign in on other devices and automatically sync your study progress."
                        ))
                    }
                }

                if let message {
                    Section { Text(message).font(.footnote).foregroundStyle(Color.wechatInk) }
                }
                if let errorMessage {
                    Section { Text(errorMessage).font(.footnote).foregroundStyle(.red) }
                }

                Section {
                    Button(L("退出登录", "Sign Out")) {
                        Task {
                            await auth.signOut()
                            dismiss()
                        }
                    }
                    Button(L("永久注销账号并清除云端与本机数据", "Delete Account & All Data"), role: .destructive) {
                        confirmDelete = true
                    }
                }
            }
        }
        .navigationTitle(L("账号与隔离", "Account"))
        .onAppear {
            displayName = auth.currentUser?.displayName ?? ""
        }
        .alert(L("确认注销账号？", "Delete Account?"), isPresented: $confirmDelete) {
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("永久注销", "Delete Permanently"), role: .destructive) {
                Task {
                    try? await auth.deleteCurrentAccount()
                    dismiss()
                }
            }
        } message: {
            Text(L(
                "该账号在服务端与本机 SQLite 中的所有学习空间、导入资料、做题进度和会话都将永久删除，且无法恢复。",
                "All study spaces, imported documents, progress, and chats for this account on both server and device will be permanently deleted."
            ))
        }
    }
}
