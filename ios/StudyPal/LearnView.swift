import SwiftUI

private enum LearnPage: Hashable {
    case contents(String)
    case article(String, Int)
}

private struct CourseGroup<Content: View>: View {
    @EnvironmentObject private var study: StudyStore
    @AppStorage private var savedExpansion: Bool?
    let newest: Bool
    private var expanded: Bool { savedExpansion ?? newest }
    @State private var confirmDeletion = false
    @State private var deletionFailed = false
    let track: CourseTrack
    let packID: String
    let ownerID: String
    let content: () -> Content

    init(track: CourseTrack, packID: String, ownerID: String, newest: Bool,
         @ViewBuilder content: @escaping () -> Content) {
        self.track = track
        self.packID = packID
        self.ownerID = ownerID
        self.content = content
        self.newest = newest
        _savedExpansion = AppStorage("course.expanded.\(ownerID).\(packID).\(track.id)")
    }

    var body: some View {
        let done = track.chapters.filter { study.progress.lessons.contains($0.progressID) }.count
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { savedExpansion = !expanded }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "chevron.right")
                            .font(.caption.bold())
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                            .foregroundStyle(Color.wechatInk)
                        VStack(alignment: .leading, spacing: 4) {
                            CoachMarkdown.inline(track.title).font(.headline).multilineTextAlignment(.leading)
                            Text(L("已完成 \(done) / \(track.chapters.count) 课", "\(done) / \(track.chapters.count) completed"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(expanded ? L("已展开", "Expanded") : L("已折叠", "Collapsed"))
                Menu {
                    Button(L("删除整套课程", "Delete Course Set"), systemImage: "trash", role: .destructive) {
                        confirmDeletion = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3).foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(L("\(track.title)的更多操作", "More actions for \(track.title)"))
            }
            .padding(.leading, 12)
            .padding(.vertical, 6)
            .background(Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
            if expanded { content() }
        }
        .alert(L("删除「\(track.title)」？", "Delete \"\(track.title)\"?"), isPresented: $confirmDeletion) {
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("删除", "Delete"), role: .destructive) {
                do {
                    try study.deleteCourse(track.id, packID: packID, ownerID: ownerID)
                } catch {
                    deletionFailed = true
                }
            }
        } message: {
            Text(L("将删除这套课程的 \(track.chapters.count) 节课、配套练习、相关进度和积分。其他课程及原始资料会保留。此操作无法撤销。", "This deletes \(track.chapters.count) lessons, quizzes, and related progress. Other courses and documents stay intact. This cannot be undone."))
        }
        .alert(L("未能删除课程", "Could Not Delete Course"), isPresented: $deletionFailed) {
            Button(L("好", "OK"), role: .cancel) {}
        } message: {
            Text(L("请检查当前学习空间和设备存储后重试。", "Please check your storage and try again."))
        }
    }
}

struct LearnView: View {
    @EnvironmentObject private var study: StudyStore
    @State private var path: [LearnPage] = []
    @State private var showCreatePack = false
    @State private var showCourseGenerator = false
    @State private var showDocGenerator = false

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    overview
                    if study.activePack.isBuiltInTrial {
                        trialBanner
                    }
                    if let status = study.activeCourseGeneration {
                        courseGenerationStatusCard(status)
                    }
                    if study.courseTracks.isEmpty {
                        if study.activeCourseGeneration?.isRunning != true {
                            emptyCourseCard
                        }
                    } else if study.activePack.isBuiltInTrial {
                        ForEach(study.courseTracks) { track in
                            CoachMarkdown.inline(track.title).font(.headline).accessibilityAddTraits(.isHeader)
                            chapterLinks(track)
                        }
                    } else {
                        VStack(spacing: 12) {
                            HStack {
                                Text(L("我的课程", "My Courses")).font(.headline)
                                Spacer()
                                Button { showCourseGenerator = true } label: {
                                    Label(L("AI 加课", "Add Lessons"), systemImage: "sparkles")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(Color.wechatInk)
                                }
                            }
                            ForEach(study.courseTracks.reversed()) { track in
                                CourseGroup(track: track, packID: study.activePackID,
                                            ownerID: study.currentUserID ?? "",
                                            newest: track.id == study.courseTracks.last?.id) {
                                    chapterLinks(track)
                                }
                            }
                        }
                    }
                    documentsSection
                }
                .padding()
            }
            .background(Color.studyBackground)
            .navigationTitle(L("学习", "Learn"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    PackSwitcherToolbarMenu(showCreatePack: $showCreatePack)
                }
            }
            .navigationDestination(for: LearnPage.self, destination: destination)
            .sheet(isPresented: $showCreatePack) {
                CreateStudyPackSheet()
            }
            .sheet(isPresented: $showCourseGenerator) {
                CourseGeneratorSheet()
            }
            .sheet(isPresented: $showDocGenerator) {
                NavigationStack { DocumentQuizGeneratorView() }
            }
        }
    }

    private func chapterLinks(_ track: CourseTrack) -> some View {
        ForEach(track.chapters) { chapter in
            NavigationLink(value: LearnPage.contents(chapter.id)) {
                chapterRow(chapter)
            }
            .buttonStyle(.plain)
        }
    }

    private var trialBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles")
                .foregroundStyle(Color.wechatInk)
            Text(L(
                "当前为内置「Agent 求职与面试」试用学习包。点击右上角可新建任意学科空间并由 AI 自动定制课程。",
                "You are viewing the built-in starter space. Tap top-right to create a study space for any subject and auto-generate lessons."
            ))
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(12)
        .background(Color.wechat.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private func courseGenerationStatusCard(_ status: BackgroundGenerationState) -> some View {
        switch status {
        case .running(let title, let detail):
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(title).font(.headline)
                }
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .studyCard()

        case .succeeded(let title, let detail):
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    Label(title, systemImage: "checkmark.circle.fill")
                        .font(.headline)
                        .foregroundStyle(Color.wechatInk)
                    Spacer()
                    Button {
                        study.dismissCourseGenerationStatus()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .studyCard()

        case .failed(let title, let message):
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    Label(title, systemImage: "exclamationmark.circle.fill")
                        .font(.headline)
                        .foregroundStyle(.red)
                    Spacer()
                    Button {
                        study.dismissCourseGenerationStatus()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Button(L("重新生成", "Regenerate")) {
                        study.dismissCourseGenerationStatus()
                        showCourseGenerator = true
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.wechat)
                    NavigationLink(L("AI 模型设置", "AI Model Settings")) { ModelSetupView() }
                        .font(.subheadline)
                }
            }
            .studyCard()
        }
    }

    private var emptyCourseCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            IconTile(symbol: "sparkles")
            Text(L("开始定制「\(study.activePack.title)」课程", "Generate Lessons for \"\(study.activePack.title)\"")).font(.headline)
            Text(L("选择想学的课时数、单课时长与当前水平，AI 自动为你规划完整课程和配套练习。", "Choose lesson count, duration, and level — AI builds a tailored course and practice quizzes for you."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button(L("AI 按课时自动生成课程", "Generate Course with AI")) {
                showCourseGenerator = true
            }
            .buttonStyle(ActionButton())
        }
        .studyCard()
    }

    private var documentsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("个人资料库（可选补充）", "My Documents (Optional)"))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    showDocGenerator = true
                } label: {
                    Label(L("导入资料", "Import"), systemImage: "plus")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.wechatInk)
                }
            }
            if study.documents.isEmpty {
                HStack(spacing: 12) {
                    IconTile(symbol: "doc.badge.plus")
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("有自己的笔记、教材或文档？", "Have your own notes or textbooks?")).font(.subheadline.weight(.medium))
                        Text(L("支持导入 PDF / DOCX / TXT，让 AI 提炼要点与自测题", "Import PDF / DOCX / TXT for AI summaries, RAG search & quizzes"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .studyCard()
                .onTapGesture { showDocGenerator = true }
            } else {
                ForEach(study.documents) { doc in
                    HStack(spacing: 12) {
                        IconTile(symbol: "doc.text")
                        VStack(alignment: .leading, spacing: 3) {
                            Text(doc.title).font(.headline).lineLimit(1)
                            Text(L(
                                "\(doc.content.count.formatted()) 字 · \(doc.createdAt.formatted(date: .abbreviated, time: .shortened))",
                                "\(doc.content.count.formatted()) chars · \(doc.createdAt.formatted(date: .abbreviated, time: .shortened))"
                            ))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            study.deleteDocument(doc.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .studyCard()
                }
            }
        }
    }

    @ViewBuilder
    private func destination(_ page: LearnPage) -> some View {
        switch page {
        case .contents(let id):
            if let chapter = study.courseChapters.first(where: { $0.id == id }) {
                CourseContents(chapter: chapter)
            }
        case .article(let id, let index):
            if let chapter = study.courseChapters.first(where: { $0.id == id }),
               (0...chapter.practiceIndex).contains(index) {
                CourseArticle(chapter: chapter, index: index) {
                    guard path.last == page else { return }
                    if index < chapter.practiceIndex {
                        path[path.count - 1] = .article(id, index + 1)
                    } else {
                        study.complete(chapter)
                        path.removeLast()
                    }
                }
                .id(page)
            }
        }
    }

    private var overview: some View {
        let chapters = study.courseChapters
        let completed = study.completedCourseCount
        let remaining = chapters.filter { !study.progress.lessons.contains($0.progressID) }
        let next = remaining.first { study.progress.lessonSteps[$0.progressID] != nil } ?? remaining.first
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(study.activePack.title, systemImage: study.activePack.icon)
                    .font(.headline)
                if study.activePack.isBuiltInTrial {
                    Text(L("试用", "Starter"))
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.wechat.opacity(0.16), in: Capsule())
                        .foregroundStyle(Color.wechatInk)
                }
                Spacer()
                Label(L("\(study.progress.streak) 天", "\(study.progress.streak) d"), systemImage: "flame.fill")
                    .foregroundStyle(Color.wechatInk)
                    .font(.subheadline.weight(.semibold))
            }
            Text(L(
                "\(study.activePack.mode.displayName) · 已完成 \(completed) / \(chapters.count) 章 · 今日待复习 \(study.dueReviewQuestions.count) 题",
                "\(study.activePack.mode.displayName) · \(completed)/\(chapters.count) lessons · \(study.dueReviewQuestions.count) due today"
            ))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            ProgressView(value: Double(completed), total: Double(max(1, chapters.count)))
            if let next {
                let saved = study.progress.lessonSteps[next.progressID]
                Button(saved == nil ? L("开始下一章", "Start Next Lesson") : L("继续阅读", "Continue Reading")) {
                    path.append(.contents(next.id))
                    if let saved, (0...next.practiceIndex).contains(saved) {
                        path.append(.article(next.id, saved))
                    }
                }
                .buttonStyle(ActionButton())
            }
        }
        .studyCard()
    }

    private func chapterRow(_ chapter: CourseChapter) -> some View {
        let done = study.progress.lessons.contains(chapter.progressID)
        return HStack(spacing: 12) {
            IconTile(symbol: done ? "checkmark" : chapter.icon)
            VStack(alignment: .leading, spacing: 4) {
                CoachMarkdown.inline(chapter.title).font(.headline)
                CoachMarkdown.inline(chapter.summary).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .studyCard()
        .accessibilityValue(done ? L("已完成", "Completed") : L("待学习", "Not started"))
    }
}

private struct CourseContents: View {
    let chapter: CourseChapter
    @EnvironmentObject private var study: StudyStore

    var body: some View {
        List {
            Section {
                CoachMarkdown(chapter.summary)
            }
            Section(L("本章目录", "Lesson Outline")) {
                ForEach(chapter.sections.indices, id: \.self) { index in
                    NavigationLink(value: LearnPage.article(chapter.id, index)) {
                        VStack(alignment: .leading, spacing: 5) {
                            CoachMarkdown.inline(chapter.sections[index].title).font(.headline)
                            if let topics = chapter.sections[index].topics {
                                Text(topics).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                NavigationLink(value: LearnPage.article(chapter.id, chapter.practiceIndex)) {
                    Label(
                        study.activePack.isBuiltInTrial && AppLanguageManager.currentResolved == .zhHans
                            ? "章末实践与牛客练习"
                            : L("课后实践与配套练习", "Hands-on Exercise & Quiz"),
                        systemImage: "hammer"
                    )
                }
            }
            if let reference = chapter.reference {
                Section(L("参考资料", "Reference")) {
                    Link(reference.title, destination: reference.url)
                }
            }
        }
        .navigationTitle(CoachMarkdown.inline(chapter.title))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct CourseArticle: View {
    let chapter: CourseChapter
    let index: Int
    let onNext: () -> Void
    @EnvironmentObject private var study: StudyStore
    @State private var round: PracticeRound?

    private var section: CourseChapter.Section? {
        chapter.sections.indices.contains(index) ? chapter.sections[index] : nil
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(section == nil
                         ? L("章末实践", "End-of-Lesson Practice")
                         : L("第 \(index + 1) 节 · 共 \(chapter.sections.count) 节", "Section \(index + 1) of \(chapter.sections.count)"))
                        .font(.subheadline)
                        .foregroundStyle(Color.wechatInk)
                    CoachMarkdown.inline(section?.title ?? L("把本章知识用起来", "Put What You Learned to Work"))
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                }

                if let section {
                    CoachMarkdown(section.explanation)
                    if let details = section.details {
                        ForEach(details.indices, id: \.self) { part in
                            articleBlock(details[part].title, text: details[part].text)
                        }
                    }
                    if !section.example.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        articleBlock(study.activePack.mode.exampleSectionTitle, text: section.example)
                    }
                    if let code = section.code {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(L("实现示例", "Code Example")).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                            ScrollView(.horizontal) {
                                Text(code)
                                    .font(.system(.footnote, design: .monospaced))
                                    .fixedSize()
                                    .textSelection(.enabled)
                            }
                            .padding(12)
                            .background(Color.studyBackground, in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    if let takeaway = section.takeaway {
                        articleBlock(study.activePack.mode.takeawaySectionTitle, text: takeaway)
                    }
                } else {
                    articleBlock(L("动手实践", "Hands-on Exercise"), text: chapter.exercise)
                    articleBlock(L("验收标准", "Success Criteria"), text: chapter.criteria)
                    relatedQuestions
                }

                Divider()
                Button(action: onNext) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(footerTitle).font(.headline)
                        if index + 1 < chapter.sections.count {
                            CoachMarkdown.inline(chapter.sections[index + 1].title)
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.wechatInk)
                .accessibilityIdentifier("course.article.footer")
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 20)
            .frame(maxWidth: 660)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemBackground))
        .navigationTitle(CoachMarkdown.inline(chapter.title))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { study.advance(chapter, to: index) }
        .sheet(item: $round) { round in
            NavigationStack { PracticeRoundView(round: round) }
        }
    }

    private var footerTitle: String {
        if index == chapter.practiceIndex {
            return study.progress.lessons.contains(chapter.progressID)
                ? L("返回目录", "Back to Outline")
                : L("完成本章", "Complete Lesson")
        }
        return index + 1 == chapter.practiceIndex
            ? L("章末实践 →", "Practice Exercise →")
            : L("下一节 →", "Next Section →")
    }

    @ViewBuilder
    private var relatedQuestions: some View {
        let matchedChapter = study.chapters.first(where: { $0.id == chapter.id })
        let questions = study.courseQuestions(for: chapter)
        if let matchedChapter, !matchedChapter.questions.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(L("本课配套练习", "Lesson Quiz")).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Button(L("开始本课练习（\(matchedChapter.questions.count) 题）", "Start Quiz (\(matchedChapter.questions.count) Qs)")) {
                    round = PracticeRound(title: chapter.title, questions: matchedChapter.questions)
                }
                .buttonStyle(ActionButton())
            }
        } else if !questions.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text(L("牛客对应题", "Related Interview Questions")).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                ForEach(questions) { question in
                    Button {
                        round = PracticeRound(title: L("牛客面经", "Interview Bank"), questions: [question])
                    } label: {
                        Label(question.prompt, systemImage: "arrow.up.right")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.wechatInk)
                }
            }
        }
    }

    private func articleBlock(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CoachMarkdown.inline(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
            CoachMarkdown(text)
        }
    }
}
