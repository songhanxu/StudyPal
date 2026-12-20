import Foundation
import SQLite3
import SwiftUI

struct Question: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let prompt: String
    let focus: String
    let answer: String
    let followUp: String
    let interview: Interview?
    var simulation: SimulationQuestion? = nil
}

struct Interview: Codable, Hashable {
    struct Source: Codable, Identifiable, Hashable {
        let id: String
        let title: String
        let url: URL
    }

    let companies: [String]
    let topics: [String]
    let sources: [Source]
    let isAgent: Bool
    let isStandalone: Bool
}

enum NowcoderBank {
    static func load(_ bundle: Bundle = .main) throws -> [Question] {
        guard let url = bundle.url(forResource: "Nowcoder", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode([Question].self, from: Data(contentsOf: url))
    }
}

struct Chapter: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let icon: String
    let summary: String
    let questions: [Question]
}

enum Curriculum {
    static func load(_ bundle: Bundle = .main) throws -> [Chapter] {
        guard let url = bundle.url(forResource: "Curriculum", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode([Chapter].self, from: Data(contentsOf: url))
    }
}

struct StudyProgress: Codable {
    var lessons: Set<String> = []
    var lessonSteps: [String: Int] = [:]
    var attempts: [String: Bool] = [:]
    var reviews: [String: ReviewRecord]? = nil
    var activity: Set<Date> = []
    var creditedQuestions: Set<String> = []
    var deletedInterviewIDs: Set<String>?
    var dismissedReviewIDs: Set<String>?

    var xp: Int { lessons.count * 20 + creditedQuestions.count * 5 }
    var streak: Int {
        let calendar = Calendar.current
        var day = calendar.startOfDay(for: .now)
        let activeDays = Set(activity.map { calendar.startOfDay(for: $0) })
        if !activeDays.contains(day), let yesterday = calendar.date(byAdding: .day, value: -1, to: day) {
            day = yesterday
        }
        var count = 0
        while activeDays.contains(day) {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return count
    }
}

enum BackgroundGenerationState: Equatable {
    case running(title: String, detail: String)
    case succeeded(title: String, detail: String)
    case failed(title: String, message: String)

    var isRunning: Bool {
        if case .running = self { return true }
        return false
    }
}

@MainActor
final class StudyStore: ObservableObject {
    private let builtInChapters: [Chapter]
    private let builtInTracks: [CourseTrack]
    private let builtInExternalBank: [Question]
    private let db: SQLiteDatabase
    private let defaults: UserDefaults
    private static let legacyKey = "studyProgress.v1"

    private(set) var currentUserID: String?
    private var sessionToken: String?
    private let api: StudyPalAPIClient
    @Published private(set) var packs: [StudyPack] = []
    @Published private(set) var activePackID: String = StudyPack.builtInAgentTrialID
    @Published private(set) var progress: StudyProgress = StudyProgress()
    @Published private(set) var documents: [StudyDocument] = []
    @Published private(set) var memories: [LearnerMemoryItem] = []
    @Published private(set) var courseGenerationByPack: [String: BackgroundGenerationState] = [:]
    @Published private(set) var quizGenerationByPack: [String: BackgroundGenerationState] = [:]
    @Published private(set) var latestGeneratedQuizChapterByPack: [String: Chapter] = [:]
    private var courseGenerationTasks: [String: Task<Void, Never>] = [:]
    private var quizGenerationTasks: [String: Task<Void, Never>] = [:]
    private var conversations: [String: CoachConversation] = [:]

    func conversation(for packID: String) -> CoachConversation? {
        guard let ownerID = currentUserID else { return nil }
        if let existing = conversations[packID] { return existing }
        let chat = CoachConversation(db: db, ownerID: ownerID, packID: packID)
        conversations[packID] = chat
        return chat
    }

    private var interviewByID: [String: Question] = [:]

    init(chapters: [Chapter],
         courseTracks: [CourseTrack],
         interviewQuestions: [Question],
         db: SQLiteDatabase = .shared,
         api: StudyPalAPIClient = .shared,
         defaults: UserDefaults = .standard) {
        self.builtInChapters = chapters
        self.builtInTracks = courseTracks
        self.builtInExternalBank = interviewQuestions
        self.db = db
        self.api = api
        self.defaults = defaults
    }

    // MARK: - User Session & Strict Account Isolation

    func switchUser(_ userID: String?, token: String? = nil) {
        let userChanged = userID != currentUserID
        currentUserID = userID
        sessionToken = token
        if userChanged {
            for chat in conversations.values { chat.cancel() }
            conversations.removeAll()
            cancelAllBackgroundGenerations()
        }
        guard let userID, !userID.isEmpty else {
            packs = []
            documents = []
            progress = StudyProgress()
            interviewByID = [:]
            activePackID = StudyPack.builtInAgentTrialID
            return
        }

        if userChanged || packs.isEmpty {
            migrateLegacyProgressIfNeeded(for: userID)
            loadPacks(for: userID)

            let savedActive = defaults.string(forKey: activePackDefaultsKey(for: userID))
            if let savedActive, visiblePacks.contains(where: { $0.id == savedActive }) {
                activePackID = savedActive
            } else {
                activePackID = visiblePacks.first?.id ?? StudyPack.builtInAgentTrialID
            }
            reloadActivePackState()
        }

        if let token, !token.isEmpty {
            Task { await pullCloudSnapshot(ownerID: userID, token: token) }
        }
    }

    private func pullCloudSnapshot(ownerID: String, token: String) async {
        guard let snapshot = try? await api.fetchSnapshot(token: token) else { return }
        guard currentUserID == ownerID else { return }

        for dto in snapshot.packs {
            let payloadData = Data(dto.payloadJSON.utf8)
            try? db.run("""
                INSERT INTO study_packs (id, owner_id, title, subtitle, mode, icon, is_builtin_trial, is_hidden, payload_json, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(owner_id, id) DO UPDATE SET
                    title = excluded.title,
                    subtitle = excluded.subtitle,
                    mode = excluded.mode,
                    icon = excluded.icon,
                    is_hidden = excluded.is_hidden,
                    payload_json = excluded.payload_json,
                    updated_at = excluded.updated_at
                WHERE excluded.updated_at >= study_packs.updated_at;
                """) { stmt in
                SQLiteDatabase.bindText(stmt, 1, dto.id)
                SQLiteDatabase.bindText(stmt, 2, ownerID)
                SQLiteDatabase.bindText(stmt, 3, dto.title)
                SQLiteDatabase.bindText(stmt, 4, dto.subtitle)
                SQLiteDatabase.bindText(stmt, 5, dto.mode)
                SQLiteDatabase.bindText(stmt, 6, dto.icon)
                sqlite3_bind_int(stmt, 7, dto.isBuiltInTrial ? 1 : 0)
                sqlite3_bind_int(stmt, 8, dto.isHidden ? 1 : 0)
                SQLiteDatabase.bindBlob(stmt, 9, payloadData)
                sqlite3_bind_double(stmt, 10, dto.createdAt / 1000.0)
                sqlite3_bind_double(stmt, 11, dto.updatedAt / 1000.0)
            }
        }

        for dto in snapshot.progress {
            let data = Data(dto.progressJSON.utf8)
            try? db.run("""
                INSERT INTO study_progress (owner_id, pack_id, progress_json, updated_at)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(owner_id, pack_id) DO UPDATE SET
                    progress_json = excluded.progress_json,
                    updated_at = excluded.updated_at
                WHERE excluded.updated_at >= study_progress.updated_at;
                """) { stmt in
                SQLiteDatabase.bindText(stmt, 1, ownerID)
                SQLiteDatabase.bindText(stmt, 2, dto.packID)
                SQLiteDatabase.bindBlob(stmt, 3, data)
                sqlite3_bind_double(stmt, 4, dto.updatedAt / 1000.0)
            }
        }

        for dto in snapshot.documents {
            try? db.run("""
                INSERT INTO study_documents (id, owner_id, pack_id, title, filename, content, created_at)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO NOTHING;
                """) { stmt in
                SQLiteDatabase.bindText(stmt, 1, dto.id)
                SQLiteDatabase.bindText(stmt, 2, ownerID)
                SQLiteDatabase.bindText(stmt, 3, dto.packID)
                SQLiteDatabase.bindText(stmt, 4, dto.title)
                SQLiteDatabase.bindText(stmt, 5, dto.filename)
                SQLiteDatabase.bindText(stmt, 6, dto.content)
                sqlite3_bind_double(stmt, 7, dto.createdAt / 1000.0)
            }
        }

        loadPacks(for: ownerID)
        reloadActivePackState()
    }

    private func activePackDefaultsKey(for userID: String) -> String {
        "xueban.activePack.\(userID)"
    }

    private func migrateLegacyProgressIfNeeded(for userID: String) {
        guard let legacyData = defaults.data(forKey: Self.legacyKey),
              let legacy = try? JSONDecoder().decode(StudyProgress.self, from: legacyData) else { return }
        let existing = loadProgressFromDB(ownerID: userID, packID: StudyPack.builtInAgentTrialID)
        if existing.lessons.isEmpty && existing.attempts.isEmpty {
            saveProgressToDB(legacy, ownerID: userID, packID: StudyPack.builtInAgentTrialID)
        }
        defaults.removeObject(forKey: Self.legacyKey)
    }

    // MARK: - Pack Management

    var visiblePacks: [StudyPack] {
        packs.filter { !$0.isHidden }
    }

    var activePack: StudyPack {
        packs.first(where: { $0.id == activePackID })
            ?? visiblePacks.first
            ?? makeBuiltInTrialPack(isHidden: false)
    }

    var isBuiltInTrialHidden: Bool {
        packs.first(where: { $0.id == StudyPack.builtInAgentTrialID })?.isHidden ?? false
    }

    func selectPack(_ packID: String) {
        guard packs.contains(where: { $0.id == packID }) else { return }
        activePackID = packID
        if let userID = currentUserID {
            defaults.set(packID, forKey: activePackDefaultsKey(for: userID))
        }
        reloadActivePackState()
    }

    @discardableResult
    func createPack(title: String, subtitle: String, mode: StudyMode, icon: String? = nil) -> StudyPack? {
        guard let userID = currentUserID else { return nil }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return nil }
        let cleanSubtitle = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date()
        let pack = StudyPack(
            id: "pack-\(UUID().uuidString)",
            title: cleanTitle,
            subtitle: cleanSubtitle.isEmpty ? mode.coachHint : cleanSubtitle,
            mode: mode,
            icon: icon ?? mode.defaultIcon,
            isBuiltInTrial: false,
            isHidden: false,
            tracks: [],
            chapters: [],
            externalBank: [],
            createdAt: now,
            updatedAt: now
        )
        saveCustomPackToDB(pack, ownerID: userID)
        loadPacks(for: userID)
        selectPack(pack.id)
        return pack
    }

    func deletePack(_ packID: String) {
        guard let userID = currentUserID, packID != StudyPack.builtInAgentTrialID else { return }
        conversations.removeValue(forKey: packID)?.cancel()
        try? CoachConversation.eraseHistory(db: db, ownerID: userID, packID: packID)
        try? db.run("DELETE FROM study_packs WHERE owner_id = ? AND id = ?;") { stmt in
            SQLiteDatabase.bindText(stmt, 1, userID)
            SQLiteDatabase.bindText(stmt, 2, packID)
        }
        try? db.run("DELETE FROM study_progress WHERE owner_id = ? AND pack_id = ?;") { stmt in
            SQLiteDatabase.bindText(stmt, 1, userID)
            SQLiteDatabase.bindText(stmt, 2, packID)
        }
        try? db.run("DELETE FROM study_documents WHERE owner_id = ? AND pack_id = ?;") { stmt in
            SQLiteDatabase.bindText(stmt, 1, userID)
            SQLiteDatabase.bindText(stmt, 2, packID)
        }
        if let token = sessionToken {
            let api = self.api
            Task { try? await api.deletePack(token: token, packID: packID) }
        }
        loadPacks(for: userID)
        if activePackID == packID {
            selectPack(visiblePacks.first?.id ?? StudyPack.builtInAgentTrialID)
        }
    }

    func setBuiltInTrialHidden(_ hidden: Bool) {
        guard let userID = currentUserID else { return }
        // Keep at least one visible pack so the UI never becomes empty.
        if hidden && visiblePacks.filter({ $0.id != StudyPack.builtInAgentTrialID }).isEmpty {
            return
        }
        let now = Date().timeIntervalSince1970
        let emptyPayload = (try? JSONEncoder().encode(StudyPackPayload(tracks: [], chapters: [], externalBank: []))) ?? Data()
        try? db.run("""
            INSERT INTO study_packs (id, owner_id, title, subtitle, mode, icon, is_builtin_trial, is_hidden, payload_json, created_at, updated_at)
            VALUES (?, ?, 'Agent 求职与面试', '内置试用学习包', 'interview', 'point.3.connected.trianglepath.dotted', 1, ?, ?, ?, ?)
            ON CONFLICT(owner_id, id) DO UPDATE SET is_hidden = excluded.is_hidden, updated_at = excluded.updated_at;
            """) { stmt in
            SQLiteDatabase.bindText(stmt, 1, StudyPack.builtInAgentTrialID)
            SQLiteDatabase.bindText(stmt, 2, userID)
            sqlite3_bind_int(stmt, 3, hidden ? 1 : 0)
            SQLiteDatabase.bindBlob(stmt, 4, emptyPayload)
            sqlite3_bind_double(stmt, 5, now)
            sqlite3_bind_double(stmt, 6, now)
        }
        loadPacks(for: userID)
        if hidden && activePackID == StudyPack.builtInAgentTrialID, let first = visiblePacks.first {
            selectPack(first.id)
        }
    }

    // MARK: - Study Pack Import / Export

    func exportActivePackData() -> Data? {
        let pack = activePack
        let exportable = ExportableStudyPack(
            title: pack.title,
            subtitle: pack.subtitle,
            mode: pack.mode,
            icon: pack.icon,
            tracks: pack.tracks,
            chapters: pack.chapters,
            externalBank: pack.isBuiltInTrial ? [] : pack.externalBank
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(exportable)
    }

    @discardableResult
    func importStudyPack(from data: Data) throws -> StudyPack {
        guard let userID = currentUserID else { throw AuthError.notSignedIn }
        let imported = try JSONDecoder().decode(ExportableStudyPack.self, from: data)
        let now = Date()
        let pack = StudyPack(
            id: "pack-\(UUID().uuidString)",
            title: imported.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "导入的学习包" : imported.title,
            subtitle: imported.subtitle,
            mode: imported.mode,
            icon: imported.icon.isEmpty ? imported.mode.defaultIcon : imported.icon,
            isBuiltInTrial: false,
            isHidden: false,
            tracks: imported.tracks,
            chapters: imported.chapters,
            externalBank: imported.externalBank,
            createdAt: now,
            updatedAt: now
        )
        saveCustomPackToDB(pack, ownerID: userID)
        loadPacks(for: userID)
        selectPack(pack.id)
        return pack
    }

    // MARK: - Documents & AI-Generated Content

    @discardableResult
    func addDocument(title: String, filename: String, content: String) -> StudyDocument? {
        guard let userID = currentUserID else { return nil }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanContent.isEmpty else { return nil }
        let doc = StudyDocument(
            id: UUID().uuidString,
            packID: activePackID,
            title: cleanTitle.isEmpty ? (filename.isEmpty ? "学习资料" : filename) : cleanTitle,
            filename: filename,
            content: cleanContent,
            createdAt: Date()
        )
        try? db.run("""
            INSERT INTO study_documents (id, owner_id, pack_id, title, filename, content, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?);
            """) { stmt in
            SQLiteDatabase.bindText(stmt, 1, doc.id)
            SQLiteDatabase.bindText(stmt, 2, userID)
            SQLiteDatabase.bindText(stmt, 3, doc.packID)
            SQLiteDatabase.bindText(stmt, 4, doc.title)
            SQLiteDatabase.bindText(stmt, 5, doc.filename)
            SQLiteDatabase.bindText(stmt, 6, doc.content)
            sqlite3_bind_double(stmt, 7, doc.createdAt.timeIntervalSince1970)
        }
        LocalDocumentRAG.indexDocument(db: db, doc: doc, ownerID: userID)
        if let token = sessionToken {
            let dto = SyncDocumentDTO(
                id: doc.id,
                packID: doc.packID,
                title: doc.title,
                filename: doc.filename,
                content: doc.content,
                createdAt: doc.createdAt.timeIntervalSince1970 * 1000.0
            )
            let api = self.api
            Task { try? await api.upsertDocument(token: token, doc: dto) }
        }
        loadDocuments(ownerID: userID, packID: activePackID)
        return doc
    }

    func deleteDocument(_ docID: String) {
        guard let userID = currentUserID else { return }
        try? db.run("DELETE FROM study_documents WHERE owner_id = ? AND id = ?;") { stmt in
            SQLiteDatabase.bindText(stmt, 1, userID)
            SQLiteDatabase.bindText(stmt, 2, docID)
        }
        LocalDocumentRAG.deleteChunks(db: db, docID: docID, ownerID: userID)
        if let token = sessionToken {
            let api = self.api
            Task { try? await api.deleteDocument(token: token, docID: docID) }
        }
        loadDocuments(ownerID: userID, packID: activePackID)
    }

    // MARK: - Learner Long-Term Memory & Context Assembly (RAG + Progress)

    func addMemory(kind: LearnerMemoryItem.Kind, content: String, packID: String? = nil) {
        guard let userID = currentUserID else { return }
        let targetPackID = packID ?? activePackID
        _ = LearnerMemoryStore.add(db: db, ownerID: userID, packID: targetPackID, kind: kind, content: content)
        if targetPackID == activePackID {
            memories = LearnerMemoryStore.load(db: db, ownerID: userID, packID: activePackID)
        }
    }

    func deleteMemory(_ id: String) {
        guard let userID = currentUserID else { return }
        LearnerMemoryStore.delete(db: db, ownerID: userID, id: id)
        memories = LearnerMemoryStore.load(db: db, ownerID: userID, packID: activePackID)
    }

    func clearMemories() {
        guard let userID = currentUserID else { return }
        LearnerMemoryStore.clear(db: db, ownerID: userID, packID: activePackID)
        memories = []
    }

    /// Builds a compact, high-signal context block for the AI Coach combining:
    /// 1) active study pack progress, 2) recent weak/mistake topics, 3) learner long-term memory, 4) local RAG document snippets.
    func buildCoachContext(for query: String) -> String {
        var lines: [String] = []
        lines.append("- 学习空间：\(activePack.title)（\(activePack.mode.displayName)），课程进度 \(completedCourseCount)/\(courseChapters.count) 章，待复习 \(dueReviewQuestions.count) 题。")

        let weakTopics = (dueReviewQuestions.isEmpty ? mistakes : dueReviewQuestions)
            .prefix(5)
            .map { $0.title }
        if !weakTopics.isEmpty {
            lines.append("- 近期薄弱/待复习主题：\(weakTopics.joined(separator: "、"))")
        }

        if !memories.isEmpty {
            let memLines = memories.prefix(8).map { "[\($0.kind.label)] \($0.content)" }
            lines.append("- 学习者长期记忆：\n  " + memLines.joined(separator: "\n  "))
        }

        if let userID = currentUserID {
            // Ensure existing docs are indexed if added before RAG migration
            for doc in documents {
                let existing = LocalDocumentRAG.retrieve(db: db, ownerID: userID, packID: activePackID, query: doc.title, limit: 1)
                if existing.isEmpty {
                    LocalDocumentRAG.indexDocument(db: db, doc: doc, ownerID: userID)
                }
            }
            let retrieved = LocalDocumentRAG.retrieve(
                db: db,
                ownerID: userID,
                packID: activePackID,
                query: query,
                limit: 3
            )
            if !retrieved.isEmpty {
                let snippets = retrieved.map { chunk in
                    "《\(chunk.docTitle)》片段：\(chunk.content.prefix(380))"
                }
                lines.append("- 资料库相关参考片段（回答时可引用）：\n  " + snippets.joined(separator: "\n  "))
            } else if !documents.isEmpty {
                let titles = documents.prefix(5).map(\.title).joined(separator: "、")
                lines.append("- 空间已导入资料：\(titles)")
            }
        }

        return lines.joined(separator: "\n")
    }

    /// Saves an AI-generated course chapter and quiz chapter into the active pack.
    /// If the active pack is the read-only built-in trial, automatically creates a personal custom pack for the user.
    func saveGeneratedStudyMaterial(_ material: GeneratedStudyMaterial, sourceTitle: String) {
        guard let userID = currentUserID else { return }
        var targetPack = activePack
        if targetPack.isBuiltInTrial {
            if let created = createPack(
                title: sourceTitle.isEmpty ? "我的学习笔记" : sourceTitle,
                subtitle: "由本地资料通过端侧 AI 生成",
                mode: .general
            ) {
                targetPack = created
            } else {
                return
            }
        }

        let chapterID = "gen-\(UUID().uuidString.prefix(8))"
        let sections = material.keyPoints.enumerated().map { idx, point in
            CourseChapter.Section(
                title: point.title.isEmpty ? "要点 \(idx + 1)" : point.title,
                explanation: point.detail,
                example: point.example,
                code: nil,
                topics: nil,
                details: nil,
                takeaway: nil
            )
        }
        let courseChapter = CourseChapter(
            id: chapterID,
            title: sourceTitle.isEmpty ? "AI 精讲章节" : sourceTitle,
            icon: "sparkles",
            summary: material.summary,
            sections: sections.isEmpty ? [CourseChapter.Section(title: "核心摘要", explanation: material.summary, example: "", code: nil, topics: nil, details: nil, takeaway: nil)] : sections,
            exercise: "合上资料，用自己的话复述本章的 \(max(1, material.keyPoints.count)) 个核心要点，并完成配套自测题。",
            criteria: "能够不看笔记讲清核心原理，并正确回答配套自测题。",
            reference: nil,
            nowcoderIDs: nil
        )

        let quizQuestions = material.questions.enumerated().map { idx, item in
            Question(
                id: "\(chapterID)-q\(idx + 1)",
                title: item.title.isEmpty ? "自测题 \(idx + 1)" : item.title,
                prompt: item.prompt,
                focus: item.focus,
                answer: item.answer,
                followUp: item.followUp,
                interview: nil
            )
        }
        let quizChapter = Chapter(
            id: chapterID,
            title: sourceTitle.isEmpty ? "AI 自测题集" : sourceTitle,
            icon: "sparkles",
            summary: material.summary,
            questions: quizQuestions
        )

        targetPack.tracks.append(CourseTrack(id: "doc-\(chapterID)", title: courseChapter.title, chapters: [courseChapter]))
        targetPack.chapters.append(quizChapter)
        targetPack.updatedAt = Date()

        saveCustomPackToDB(targetPack, ownerID: userID)
        loadPacks(for: userID)
        reloadActivePackState()
    }

    /// Saves an AI-generated multi-lesson course plan (with sections & per-lesson quiz questions) into the target/active pack.
    func saveGeneratedCoursePlan(_ plan: GeneratedCoursePlan, into packID: String? = nil) {
        guard let userID = currentUserID else { return }
        var targetPack: StudyPack
        if let packID, let found = packs.first(where: { $0.id == packID }) {
            targetPack = found
        } else {
            targetPack = activePack
        }
        if targetPack.isBuiltInTrial {
            let title = plan.trackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let created = createPack(
                title: title.isEmpty ? "AI 定制课程" : title,
                subtitle: "由 AI 自动规划生成",
                mode: .general
            ) else { return }
            targetPack = created
        }

        let batchID = UUID().uuidString.prefix(6)
        var newCourseChapters: [CourseChapter] = []
        var newQuizChapters: [Chapter] = []

        for (lessonIdx, lesson) in plan.lessons.enumerated() {
            let cid = "ai-\(batchID)-l\(lessonIdx + 1)"
            let sections = lesson.sections.enumerated().map { sIdx, sec in
                CourseChapter.Section(
                    title: sec.title.isEmpty ? "第 \(sIdx + 1) 节" : sec.title,
                    explanation: sec.explanation,
                    example: sec.example,
                    code: nil,
                    topics: nil,
                    details: nil,
                    takeaway: sec.takeaway?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? sec.takeaway : nil
                )
            }
            let fallbackSection = CourseChapter.Section(
                title: "核心精讲",
                explanation: lesson.summary,
                example: "",
                code: nil,
                topics: nil,
                details: nil,
                takeaway: nil
            )
            let courseChapter = CourseChapter(
                id: cid,
                title: lesson.title.isEmpty ? "第 \(lessonIdx + 1) 课" : lesson.title,
                icon: targetPack.icon,
                summary: lesson.summary,
                sections: sections.isEmpty ? [fallbackSection] : sections,
                exercise: (lesson.exercise?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                    ? lesson.exercise!
                    : "合上笔记，用自己的话复述本课核心要点并完成配套练习。",
                criteria: (lesson.criteria?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                    ? lesson.criteria!
                    : "能够清晰表达本课要点，并独立完成全部课后练习题。",
                reference: nil,
                nowcoderIDs: nil
            )
            newCourseChapters.append(courseChapter)

            if let items = lesson.questions, !items.isEmpty {
                let qs = items.enumerated().map { qIdx, item in
                    Question(
                        id: "\(cid)-q\(qIdx + 1)",
                        title: item.title ?? "练习 \(qIdx + 1)",
                        prompt: item.prompt,
                        focus: item.focus ?? lesson.title,
                        answer: item.answer,
                        followUp: item.followUp ?? "",
                        interview: nil
                    )
                }
                newQuizChapters.append(
                    Chapter(
                        id: cid,
                        title: courseChapter.title,
                        icon: targetPack.icon,
                        summary: lesson.summary,
                        questions: qs
                    )
                )
            }
        }

        let trackTitle = plan.trackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let track = CourseTrack(
            id: "track-\(batchID)",
            title: trackTitle.isEmpty ? "\(targetPack.title) · AI 课程" : trackTitle,
            chapters: newCourseChapters
        )
        targetPack.tracks.append(track)
        targetPack.chapters.append(contentsOf: newQuizChapters)
        targetPack.updatedAt = Date()

        saveCustomPackToDB(targetPack, ownerID: userID)
        loadPacks(for: userID)
        activePackID = targetPack.id
        reloadActivePackState()
    }

    /// Saves an AI-generated topic quiz set into the active pack and returns the newly created Chapter.
    @discardableResult
    func saveGeneratedTopicQuiz(_ quiz: GeneratedTopicQuiz) -> Chapter? {
        guard let userID = currentUserID else { return nil }
        var targetPack = activePack
        if targetPack.isBuiltInTrial {
            let title = quiz.chapterTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let created = createPack(
                title: title.isEmpty ? "AI 专项练习" : title,
                subtitle: "由 AI 自动生成",
                mode: .general
            ) else { return nil }
            targetPack = created
        }

        let cid = "quiz-\(UUID().uuidString.prefix(8))"
        let questions = quiz.questions.enumerated().map { idx, item in
            Question(
                id: "\(cid)-q\(idx + 1)",
                title: item.title.isEmpty ? "练习 \(idx + 1)" : item.title,
                prompt: item.prompt,
                focus: item.focus,
                answer: item.answer,
                followUp: item.followUp,
                interview: nil
            )
        }
        let chapter = Chapter(
            id: cid,
            title: quiz.chapterTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "AI 专项练习" : quiz.chapterTitle,
            icon: targetPack.icon,
            summary: quiz.summary,
            questions: questions
        )
        targetPack.chapters.append(chapter)
        targetPack.updatedAt = Date()

        saveCustomPackToDB(targetPack, ownerID: userID)
        loadPacks(for: userID)
        reloadActivePackState()
        return chapter
    }

    // MARK: - Background AI Course & Quiz Generation

    var activeCourseGeneration: BackgroundGenerationState? {
        courseGenerationByPack[activePack.id]
    }

    var activeQuizGeneration: BackgroundGenerationState? {
        quizGenerationByPack[activePack.id]
    }

    var latestGeneratedQuizChapter: Chapter? {
        latestGeneratedQuizChapterByPack[activePack.id]
    }

    func dismissCourseGenerationStatus(for packID: String? = nil) {
        let key = packID ?? activePack.id
        if courseGenerationByPack[key]?.isRunning != true {
            courseGenerationByPack.removeValue(forKey: key)
        }
    }

    func dismissQuizGenerationStatus(for packID: String? = nil) {
        let key = packID ?? activePack.id
        if quizGenerationByPack[key]?.isRunning != true {
            quizGenerationByPack.removeValue(forKey: key)
            latestGeneratedQuizChapterByPack.removeValue(forKey: key)
        }
    }

    private func cancelAllBackgroundGenerations() {
        for task in courseGenerationTasks.values { task.cancel() }
        for task in quizGenerationTasks.values { task.cancel() }
        courseGenerationTasks.removeAll()
        quizGenerationTasks.removeAll()
        courseGenerationByPack.removeAll()
        quizGenerationByPack.removeAll()
        latestGeneratedQuizChapterByPack.removeAll()
    }

    func startCourseGeneration(
        for packID: String? = nil,
        subject: String,
        goal: String,
        mode: StudyMode,
        lessonCount: Int,
        minutesPerLesson: Int,
        difficulty: CourseDifficulty,
        extraNote: String = "",
        using ai: ModelSetup
    ) {
        let targetID = packID ?? activePack.id
        guard courseGenerationByPack[targetID]?.isRunning != true else { return }

        guard ai.isReady else {
            courseGenerationByPack[targetID] = .failed(
                title: "课程生成未启动",
                message: ai.setupHint
            )
            return
        }

        let ownerAtStart = currentUserID
        courseGenerationByPack[targetID] = .running(
            title: "正在规划 \(lessonCount) 节课程大纲…",
            detail: "「\(subject)」· \(difficulty.rawValue) · 约 \(minutesPerLesson) 分钟/课，完成后将逐课实时落库，第 1 课生成好就能立刻开始学。"
        )

        let provider = ai.mode
        courseGenerationTasks[targetID]?.cancel()
        courseGenerationTasks[targetID] = Task { [weak self] in
            guard let self else { return }
            defer { self.courseGenerationTasks.removeValue(forKey: targetID) }

            // Phase 1 (Plan): fast outline generation
            let outlineReq = CoachRequest.generateCourseOutline(
                subject: subject,
                goal: goal,
                mode: mode,
                lessonCount: lessonCount,
                minutesPerLesson: minutesPerLesson,
                difficulty: difficulty,
                extraNote: extraNote
            )

            let outline: GeneratedCourseOutline
            do {
                try Task.checkCancellation()
                outline = try await ai.generateJSON(outlineReq, parse: GeneratedCourseOutline.parse)
            } catch is CancellationError {
                if self.currentUserID == ownerAtStart {
                    self.courseGenerationByPack.removeValue(forKey: targetID)
                }
                return
            } catch {
                guard self.currentUserID == ownerAtStart else { return }
                self.courseGenerationByPack[targetID] = .failed(
                    title: "课程大纲规划失败",
                    message: error.localizedDescription
                )
                return
            }

            let trackTitle = outline.trackTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? subject
                : outline.trackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let plannedLessons = Array(outline.lessons.prefix(lessonCount))
            let trackID = "track-\(UUID().uuidString.prefix(6))"
            var savedLessons = 0
            var savedQuestions = 0
            var issue: String?

            // Phase 2 (Progressive Execute): generate & persist each lesson immediately so the user can start reading lesson 1 right away.
            for (idx, brief) in plannedLessons.enumerated() {
                do {
                    try Task.checkCancellation()
                    guard self.currentUserID == ownerAtStart, ai.mode == provider else {
                        throw CancellationError()
                    }
                    self.courseGenerationByPack[targetID] = .running(
                        title: savedLessons == 0
                            ? "正在编写第 1 / \(plannedLessons.count) 课…"
                            : "已就绪 \(savedLessons) / \(plannedLessons.count) 课，正在编写第 \(idx + 1) 课…",
                        detail: "「\(brief.title)」· 已生成的课程已出现在下方，可直接点开学习。"
                    )

                    let lessonReq = CoachRequest.generateSingleLesson(
                        subject: subject,
                        trackTitle: trackTitle,
                        lessonTitle: brief.title,
                        lessonSummary: brief.summary,
                        lessonIndex: idx + 1,
                        totalLessons: plannedLessons.count,
                        mode: mode,
                        minutesPerLesson: minutesPerLesson,
                        difficulty: difficulty
                    )
                    let lesson = try await ai.generateJSON(lessonReq, parse: GeneratedCoursePlan.LessonItem.parseSingle)
                    try Task.checkCancellation()
                    guard self.currentUserID == ownerAtStart,
                          self.packs.contains(where: { $0.id == targetID }) else { return }

                    self.appendProgressiveLesson(
                        lesson,
                        trackID: trackID,
                        trackTitle: trackTitle,
                        lessonNumber: idx + 1,
                        into: targetID
                    )
                    savedLessons += 1
                    savedQuestions += lesson.questions?.count ?? 0
                } catch is CancellationError {
                    if self.currentUserID == ownerAtStart {
                        self.courseGenerationByPack.removeValue(forKey: targetID)
                    }
                    return
                } catch {
                    issue = error.localizedDescription
                    break
                }
            }

            guard !Task.isCancelled, self.currentUserID == ownerAtStart,
                  self.packs.contains(where: { $0.id == targetID }) else { return }

            if savedLessons == 0 {
                self.courseGenerationByPack[targetID] = .failed(
                    title: "课程生成失败",
                    message: issue ?? CoachError.courseFormat.localizedDescription
                )
            } else if savedLessons < plannedLessons.count {
                self.courseGenerationByPack[targetID] = .failed(
                    title: "已保存 \(savedLessons) / \(plannedLessons.count) 课及 \(savedQuestions) 道练习",
                    message: (issue ?? "后续课时生成中断。") + " 已保存的课程可直接学习。"
                )
            } else {
                self.courseGenerationByPack[targetID] = .succeeded(
                    title: "课程已全部生成：\(trackTitle)",
                    detail: "已新增 \(savedLessons) 节课程与 \(savedQuestions) 道配套练习，点击下方章节即可开始学习。"
                )
            }
        }
    }

    private func appendProgressiveLesson(
        _ lesson: GeneratedCoursePlan.LessonItem,
        trackID: String,
        trackTitle: String,
        lessonNumber: Int,
        into packID: String
    ) {
        guard let userID = currentUserID else { return }
        guard var targetPack = packs.first(where: { $0.id == packID }) else { return }
        if targetPack.isBuiltInTrial {
            guard let created = createPack(
                title: trackTitle.isEmpty ? "AI 定制课程" : trackTitle,
                subtitle: "由 AI 渐进式规划生成",
                mode: .general
            ) else { return }
            targetPack = created
        }

        let cid = "ai-\(trackID.suffix(6))-l\(lessonNumber)-\(UUID().uuidString.prefix(4))"
        let sections = lesson.sections.enumerated().map { sIdx, sec in
            CourseChapter.Section(
                title: sec.title.isEmpty ? "第 \(sIdx + 1) 节" : sec.title,
                explanation: sec.explanation,
                example: sec.example,
                code: nil,
                topics: nil,
                details: nil,
                takeaway: sec.takeaway?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? sec.takeaway : nil
            )
        }
        let fallbackSection = CourseChapter.Section(
            title: "核心精讲",
            explanation: lesson.summary,
            example: "",
            code: nil,
            topics: nil,
            details: nil,
            takeaway: nil
        )
        let courseChapter = CourseChapter(
            id: cid,
            title: lesson.title.isEmpty ? "第 \(lessonNumber) 课" : lesson.title,
            icon: targetPack.icon,
            summary: lesson.summary,
            sections: sections.isEmpty ? [fallbackSection] : sections,
            exercise: (lesson.exercise?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? lesson.exercise!
                : "合上笔记，用自己的话复述本课核心要点并完成配套练习。",
            criteria: (lesson.criteria?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? lesson.criteria!
                : "能够清晰表达本课要点，并独立完成全部课后练习题。",
            reference: nil,
            nowcoderIDs: nil
        )

        if let existingTrackIdx = targetPack.tracks.firstIndex(where: { $0.id == trackID }) {
            let existing = targetPack.tracks[existingTrackIdx]
            targetPack.tracks[existingTrackIdx] = CourseTrack(
                id: existing.id,
                title: existing.title,
                chapters: existing.chapters + [courseChapter]
            )
        } else {
            targetPack.tracks.append(CourseTrack(
                id: trackID,
                title: trackTitle,
                chapters: [courseChapter]
            ))
        }

        if let items = lesson.questions, !items.isEmpty {
            let qs = items.enumerated().map { qIdx, item in
                let qTitle = item.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return Question(
                    id: "\(cid)-q\(qIdx + 1)",
                    title: qTitle.isEmpty ? "练习 \(qIdx + 1)" : qTitle,
                    prompt: item.prompt,
                    focus: item.focus?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? item.focus! : courseChapter.title,
                    answer: item.answer,
                    followUp: item.followUp ?? "",
                    interview: nil
                )
            }
            targetPack.chapters.append(
                Chapter(
                    id: cid,
                    title: courseChapter.title,
                    icon: targetPack.icon,
                    summary: lesson.summary,
                    questions: qs
                )
            )
        }

        targetPack.updatedAt = Date()
        saveCustomPackToDB(targetPack, ownerID: userID)
        loadPacks(for: userID)
        reloadActivePackState()
    }

    func startTopicQuizGeneration(
        for packID: String? = nil,
        subject: String,
        focusTopic: String,
        mode: StudyMode,
        count: Int,
        difficulty: CourseDifficulty,
        using ai: ModelSetup
    ) {
        let targetID = packID ?? activePack.id
        guard quizGenerationByPack[targetID]?.isRunning != true else { return }

        guard ai.isReady else {
            quizGenerationByPack[targetID] = .failed(
                title: "专项练习生成未启动",
                message: ai.setupHint
            )
            return
        }

        let ownerAtStart = currentUserID
        let focusDesc = focusTopic.trimmingCharacters(in: .whitespacesAndNewlines)
        quizGenerationByPack[targetID] = .running(
            title: "正在定制 \(count) 道专项练习…",
            detail: focusDesc.isEmpty
                ? "围绕「\(subject)」生成中，可自由切换页面，完成后自动更新。"
                : "围绕「\(subject) · \(focusDesc)」生成中，完成后自动更新。"
        )

        let req = CoachRequest.topicQuiz(
            subject: subject,
            focusTopic: focusTopic,
            mode: mode,
            count: count,
            difficulty: difficulty
        )

        quizGenerationTasks[targetID]?.cancel()
        quizGenerationTasks[targetID] = Task { [weak self] in
            guard let self else { return }
            defer { self.quizGenerationTasks.removeValue(forKey: targetID) }
            do {
                let quiz = try await ai.generateJSON(req, parse: GeneratedTopicQuiz.parse)
                try Task.checkCancellation()
                guard self.currentUserID == ownerAtStart else { return }
                if let chapter = self.saveGeneratedTopicQuiz(quiz) {
                    self.latestGeneratedQuizChapterByPack[targetID] = chapter
                    self.quizGenerationByPack[targetID] = .succeeded(
                        title: "专项练习已就绪：\(chapter.title)",
                        detail: "已生成 \(chapter.questions.count) 道题并加入题库。"
                    )
                }
            } catch is CancellationError {
                self.quizGenerationByPack.removeValue(forKey: targetID)
            } catch {
                guard self.currentUserID == ownerAtStart else { return }
                self.quizGenerationByPack[targetID] = .failed(
                    title: "专项练习生成失败",
                    message: error.localizedDescription
                )
            }
        }
    }

    // MARK: - Active Pack Computed Properties (Backward-Compatible API)

    var chapters: [Chapter] { activePack.chapters }
    var courseTracks: [CourseTrack] { activePack.tracks }
    var interviewQuestions: [Question] { activePack.externalBank }

    var questions: [Question] { chapters.flatMap(\.questions) }
    var availableInterviewQuestions: [Question] { interviewQuestions.filter { !isDeleted($0) } }
    var deletedInterviewQuestions: [Question] { interviewQuestions.filter { isDeleted($0) } }
    var randomQuestions: [Question] { randomCandidates(in: questions) }

    func randomCandidates(in candidates: [Question]) -> [Question] {
        candidates.filter {
            $0.interview?.isStandalone != false && !isDeleted($0) && !isMastered($0)
        }
    }

    var allActiveQuestions: [Question] {
        questions + availableInterviewQuestions
    }

    /// Questions due for spaced-repetition review today (or marked pending review).
    var dueReviewQuestions: [Question] {
        let now = Date()
        return allActiveQuestions.filter { question in
            if progress.dismissedReviewIDs?.contains(question.id) == true { return false }
            if let rec = progress.reviews?[question.id] {
                return rec.nextReviewAt <= now || rec.mastery != .good
            }
            return progress.attempts[question.id] == false
        }
    }

    var mistakes: [Question] {
        allActiveQuestions.filter { isPendingReview($0) }
    }

    var masteredQuestions: [Question] {
        allActiveQuestions.filter { isMastered($0) }
    }

    func reviewRecord(for question: Question) -> ReviewRecord? {
        progress.reviews?[question.id]
    }

    func isPendingReview(_ question: Question) -> Bool {
        if progress.dismissedReviewIDs?.contains(question.id) == true { return false }
        if let rec = progress.reviews?[question.id] {
            return rec.mastery != .good
        }
        return progress.attempts[question.id] == false
    }

    func removeFromReview(_ question: Question) {
        guard isPendingReview(question) else { return }
        var ids = progress.dismissedReviewIDs ?? []
        ids.insert(question.id)
        progress.dismissedReviewIDs = ids
        persist()
    }

    func isMastered(_ question: Question) -> Bool {
        if let rec = progress.reviews?[question.id] {
            return rec.mastery == .good
        }
        return progress.attempts[question.id] == true
    }

    func isDeleted(_ question: Question) -> Bool {
        progress.deletedInterviewIDs?.contains(question.id) == true
    }

    func deleteInterviewQuestion(_ question: Question) {
        guard interviewByID[question.id] != nil else { return }
        var ids = progress.deletedInterviewIDs ?? []
        if ids.insert(question.id).inserted {
            progress.deletedInterviewIDs = ids
            persist()
        }
    }

    func restoreInterviewQuestion(_ question: Question) {
        guard var ids = progress.deletedInterviewIDs, ids.remove(question.id) != nil else { return }
        progress.deletedInterviewIDs = ids.isEmpty ? nil : ids
        persist()
    }

    var courseChapters: [CourseChapter] { courseTracks.flatMap(\.chapters) }
    var completedCourseCount: Int {
        courseChapters.filter { progress.lessons.contains($0.progressID) }.count
    }

    func courseQuestions(for chapter: CourseChapter) -> [Question] {
        (chapter.nowcoderIDs ?? []).compactMap { interviewByID[$0] }.filter { !isDeleted($0) }
    }

    func advance(_ chapter: CourseChapter, to step: Int) {
        guard !progress.lessons.contains(chapter.progressID) else { return }
        progress.lessonSteps[chapter.progressID] = step
        persist()
    }

    func complete(_ chapter: CourseChapter) {
        progress.lessons.insert(chapter.progressID)
        progress.lessonSteps.removeValue(forKey: chapter.progressID)
        saveActivity()
    }

    func record(_ question: Question, correct: Bool) {
        recordReview(question, quality: correct ? .good : .again)
    }

    func recordReview(_ question: Question, quality: ReviewQuality) {
        progress.attempts[question.id] = quality.isMastered
        var reviews = progress.reviews ?? [:]
        reviews[question.id] = ReviewRecord.next(from: reviews[question.id], quality: quality)
        progress.reviews = reviews
        progress.dismissedReviewIDs?.remove(question.id)
        if quality.isMastered { progress.creditedQuestions.insert(question.id) }
        saveActivity()
    }

    private func saveActivity() {
        progress.activity.insert(Calendar.current.startOfDay(for: .now))
        persist()
    }

    private func persist() {
        guard let userID = currentUserID else { return }
        saveProgressToDB(progress, ownerID: userID, packID: activePackID)
    }

    // MARK: - SQLite Persistence Helpers

    private func makeBuiltInTrialPack(isHidden: Bool) -> StudyPack {
        StudyPack(
            id: StudyPack.builtInAgentTrialID,
            title: "Agent 求职与面试",
            subtitle: "内置试用学习包 · 25 章路线、84 题与 3,832 条面经",
            mode: .interview,
            icon: "point.3.connected.trianglepath.dotted",
            isBuiltInTrial: true,
            isHidden: isHidden,
            tracks: builtInTracks,
            chapters: builtInChapters,
            externalBank: builtInExternalBank,
            createdAt: Date(timeIntervalSince1970: 0),
            updatedAt: Date(timeIntervalSince1970: 0)
        )
    }

    private func loadPacks(for ownerID: String) {
        var builtInHidden = false
        var customPacks: [StudyPack] = []

        let rows = (try? db.query("""
            SELECT id, title, subtitle, mode, icon, is_builtin_trial, is_hidden, payload_json, created_at, updated_at
            FROM study_packs
            WHERE owner_id = ?
            ORDER BY updated_at DESC;
            """, bind: { stmt in
            SQLiteDatabase.bindText(stmt, 1, ownerID)
        }) { stmt -> StudyPack? in
            guard let id = SQLiteDatabase.readText(stmt, 0),
                  let title = SQLiteDatabase.readText(stmt, 1),
                  let subtitle = SQLiteDatabase.readText(stmt, 2),
                  let modeRaw = SQLiteDatabase.readText(stmt, 3),
                  let icon = SQLiteDatabase.readText(stmt, 4) else { return nil }
            let isBuiltIn = sqlite3_column_int(stmt, 5) != 0
            let isHidden = sqlite3_column_int(stmt, 6) != 0
            if isBuiltIn && id == StudyPack.builtInAgentTrialID {
                builtInHidden = isHidden
                return nil
            }
            let payloadData = SQLiteDatabase.readBlob(stmt, 7)
            let payload = (try? JSONDecoder().decode(StudyPackPayload.self, from: payloadData))
                ?? StudyPackPayload(tracks: [], chapters: [], externalBank: [])
            return StudyPack(
                id: id,
                title: title,
                subtitle: subtitle,
                mode: StudyMode(rawValue: modeRaw) ?? .general,
                icon: icon,
                isBuiltInTrial: false,
                isHidden: isHidden,
                tracks: CourseTrack.separateDocuments(payload.tracks),
                chapters: payload.chapters,
                externalBank: payload.externalBank,
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 8)),
                updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 9))
            )
        }) ?? []

        customPacks = rows
        packs = customPacks + [makeBuiltInTrialPack(isHidden: builtInHidden)]
    }

    func deleteCourse(_ trackID: String, packID: String, ownerID: String) throws {
        guard currentUserID == ownerID, activePackID == packID,
              let index = packs.firstIndex(where: { $0.id == packID }) else {
            throw CocoaError(.fileNoSuchFile)
        }
        var pack = packs[index]
        var updated = progress
        try pack.removeCourse(trackID, progress: &updated)
        let payload = StudyPackPayload(tracks: pack.tracks, chapters: pack.chapters, externalBank: pack.externalBank)
        let packData = try JSONEncoder().encode(payload)
        let progressData = try JSONEncoder().encode(updated)
        try db.transaction([
            packStatement(pack, ownerID: ownerID, data: packData),
            progressStatement(ownerID: ownerID, packID: packID, data: progressData)
        ])
        packs[index] = pack
        progress = updated
        dismissCourseGenerationStatus(for: packID)
        syncPack(pack, data: packData)
        syncProgress(packID: packID, data: progressData)
    }

    private func saveCustomPackToDB(_ pack: StudyPack, ownerID: String) {
        let payload = StudyPackPayload(tracks: pack.tracks, chapters: pack.chapters, externalBank: pack.externalBank)
        guard let data = try? JSONEncoder().encode(payload) else { return }
        let statement = packStatement(pack, ownerID: ownerID, data: data)
        guard (try? db.run(statement.sql, bind: statement.bind)) != nil else { return }
        syncPack(pack, data: data)
    }

    private func packStatement(_ pack: StudyPack, ownerID: String, data: Data) -> SQLiteDatabase.Statement {
        return ("""
            INSERT INTO study_packs (id, owner_id, title, subtitle, mode, icon, is_builtin_trial, is_hidden, payload_json, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, 0, ?, ?, ?, ?)
            ON CONFLICT(owner_id, id) DO UPDATE SET
                title = excluded.title,
                subtitle = excluded.subtitle,
                mode = excluded.mode,
                icon = excluded.icon,
                is_hidden = excluded.is_hidden,
                payload_json = excluded.payload_json,
                updated_at = excluded.updated_at;
            """, { stmt in
            SQLiteDatabase.bindText(stmt, 1, pack.id)
            SQLiteDatabase.bindText(stmt, 2, ownerID)
            SQLiteDatabase.bindText(stmt, 3, pack.title)
            SQLiteDatabase.bindText(stmt, 4, pack.subtitle)
            SQLiteDatabase.bindText(stmt, 5, pack.mode.rawValue)
            SQLiteDatabase.bindText(stmt, 6, pack.icon)
            sqlite3_bind_int(stmt, 7, pack.isHidden ? 1 : 0)
            SQLiteDatabase.bindBlob(stmt, 8, data)
            sqlite3_bind_double(stmt, 9, pack.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 10, pack.updatedAt.timeIntervalSince1970)
        })
    }

    private func syncPack(_ pack: StudyPack, data: Data) {
        if let token = sessionToken, let payloadJSON = String(data: data, encoding: .utf8) {
            let dto = SyncPackDTO(
                id: pack.id,
                title: pack.title,
                subtitle: pack.subtitle,
                mode: pack.mode.rawValue,
                icon: pack.icon,
                isBuiltInTrial: pack.isBuiltInTrial,
                isHidden: pack.isHidden,
                payloadJSON: payloadJSON,
                createdAt: pack.createdAt.timeIntervalSince1970 * 1000.0,
                updatedAt: pack.updatedAt.timeIntervalSince1970 * 1000.0
            )
            let api = self.api
            Task { try? await api.upsertPack(token: token, pack: dto) }
        }
    }

    private func reloadActivePackState() {
        let bank = activePack.externalBank
        interviewByID = Dictionary(bank.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard let userID = currentUserID else {
            progress = StudyProgress()
            documents = []
            return
        }
        progress = loadProgressFromDB(ownerID: userID, packID: activePackID)
        loadDocuments(ownerID: userID, packID: activePackID)
        memories = LearnerMemoryStore.load(db: db, ownerID: userID, packID: activePackID)
    }

    private func loadProgressFromDB(ownerID: String, packID: String) -> StudyProgress {
        let rows = (try? db.query("""
            SELECT progress_json FROM study_progress WHERE owner_id = ? AND pack_id = ? LIMIT 1;
            """, bind: { stmt in
            SQLiteDatabase.bindText(stmt, 1, ownerID)
            SQLiteDatabase.bindText(stmt, 2, packID)
        }) { stmt -> StudyProgress? in
            let data = SQLiteDatabase.readBlob(stmt, 0)
            return try? JSONDecoder().decode(StudyProgress.self, from: data)
        }) ?? []
        return rows.first ?? StudyProgress()
    }

    private func saveProgressToDB(_ progress: StudyProgress, ownerID: String, packID: String) {
        guard let data = try? JSONEncoder().encode(progress) else { return }
        let statement = progressStatement(ownerID: ownerID, packID: packID, data: data)
        guard (try? db.run(statement.sql, bind: statement.bind)) != nil else { return }
        syncProgress(packID: packID, data: data)
    }

    private func progressStatement(ownerID: String, packID: String, data: Data) -> SQLiteDatabase.Statement {
        return ("""
            INSERT INTO study_progress (owner_id, pack_id, progress_json, updated_at)
            VALUES (?, ?, ?, ?)
            ON CONFLICT(owner_id, pack_id) DO UPDATE SET
                progress_json = excluded.progress_json,
                updated_at = excluded.updated_at;
            """, { stmt in
            SQLiteDatabase.bindText(stmt, 1, ownerID)
            SQLiteDatabase.bindText(stmt, 2, packID)
            SQLiteDatabase.bindBlob(stmt, 3, data)
            sqlite3_bind_double(stmt, 4, Date().timeIntervalSince1970)
        })
    }

    private func syncProgress(packID: String, data: Data) {
        if let token = sessionToken, let json = String(data: data, encoding: .utf8) {
            let api = self.api
            Task { try? await api.upsertProgress(token: token, packID: packID, progressJSON: json) }
        }
    }

    private func loadDocuments(ownerID: String, packID: String) {
        documents = (try? db.query("""
            SELECT id, pack_id, title, filename, content, created_at
            FROM study_documents
            WHERE owner_id = ? AND pack_id = ?
            ORDER BY created_at DESC;
            """, bind: { stmt in
            SQLiteDatabase.bindText(stmt, 1, ownerID)
            SQLiteDatabase.bindText(stmt, 2, packID)
        }) { stmt -> StudyDocument? in
            guard let id = SQLiteDatabase.readText(stmt, 0),
                  let pack = SQLiteDatabase.readText(stmt, 1),
                  let title = SQLiteDatabase.readText(stmt, 2),
                  let filename = SQLiteDatabase.readText(stmt, 3),
                  let content = SQLiteDatabase.readText(stmt, 4) else { return nil }
            return StudyDocument(
                id: id,
                packID: pack,
                title: title,
                filename: filename,
                content: content,
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5))
            )
        }) ?? []
    }
}
