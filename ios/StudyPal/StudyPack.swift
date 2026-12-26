import Foundation
import SwiftUI
import UniformTypeIdentifiers

enum StudyMode: String, Codable, CaseIterable, Identifiable {
    case general
    case exam
    case interview
    case language

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .general: return L("通用知识学习", "General Learning")
        case .exam: return L("考试刷题", "Exam Prep")
        case .interview: return L("求职面试", "Interview Prep")
        case .language: return L("语言与表达", "Language & Speaking")
        }
    }

    var shortBadge: String {
        switch self {
        case .general: return L("通用", "General")
        case .exam: return L("备考", "Exam")
        case .interview: return L("面试", "Interview")
        case .language: return L("语言", "Language")
        }
    }

    var defaultIcon: String {
        switch self {
        case .general: return "book.closed.fill"
        case .exam: return "doc.text.magnifyingglass"
        case .interview: return "briefcase.fill"
        case .language: return "bubble.left.and.text.bubble.right.fill"
        }
    }

    var coachHint: String {
        switch self {
        case .general: return L("适合专业课、阅读笔记与技术体系化学习", "Ideal for coursework, reading notes, and structured subjects")
        case .exam: return L("适合考研、考证、刷题与错题间隔复习", "Ideal for certifications, exams, and spaced-repetition drills")
        case .interview: return L("适合求职备考、简历模拟面试与真题追问", "Ideal for job prep, resume mock interviews, and follow-up drills")
        case .language: return L("适合英语/外语情景口语、表达润色与听力复盘", "Ideal for roleplay speaking practice, phrasing polish, and review")
        }
    }

    var exampleSectionTitle: String {
        switch self {
        case .general: return L("应用案例", "Practical Example")
        case .exam: return L("典型例题", "Worked Example")
        case .interview: return L("工程案例", "Engineering Case")
        case .language: return L("情景对话与例句", "Dialogue & Examples")
        }
    }

    var takeawaySectionTitle: String {
        switch self {
        case .general: return L("核心记忆点", "Key Takeaway")
        case .exam: return L("高频得分点", "Exam Scoring Point")
        case .interview: return L("面试里怎么讲", "How to Explain in Interviews")
        case .language: return L("地道表达要点", "Natural Phrasing Tip")
        }
    }

    var chatTitle: String {
        switch self {
        case .general: return L("AI 自由答疑与费曼互问", "AI Q&A & Feynman Coach")
        case .exam: return L("AI 考点答疑与举一反三", "AI Exam Tutor")
        case .interview: return L("AI 模拟追问与思路打磨", "AI Mock Interview Coach")
        case .language: return L("AI 情景口语陪练与润色", "AI Speaking & Roleplay Coach")
        }
    }

    var chatSubtitle: String {
        switch self {
        case .general: return L("随时提问、用自己的话复述概念，AI 引导你把知识学透", "Ask anything or explain concepts in your own words to master them")
        case .exam: return L("贴入难题或薄弱考点，AI 拆解思路并出变式题巩固", "Paste tricky questions or weak topics for step-by-step breakdowns")
        case .interview: return L("围绕技术方案或项目经历进行多轮追问与表达打磨", "Practice multi-turn technical follow-ups and sharpen your answers")
        case .language: return L("沉浸式情景对话练习，实时纠错并给出更地道的表达", "Roleplay real scenarios with instant phrasing feedback and polish")
        }
    }

    var chatStarters: [String] {
        switch self {
        case .general:
            return [
                L("用通俗的例子给我讲一个核心概念", "Explain a core concept with an everyday analogy"),
                L("出个小场景考考我是否真的理解了", "Quiz me with a quick scenario to test my understanding"),
                L("帮我梳理这个学科的知识脉络", "Map out the big picture of this subject for me"),
            ]
        case .exam:
            return [
                L("帮我梳理最容易丢分的 3 个高频考点", "List 3 high-frequency exam traps to watch out for"),
                L("给我出一道中等难度的综合题并逐步提示", "Give me a medium practice problem with step-by-step hints"),
                L("教我怎么快速区分易混淆概念", "Help me distinguish commonly confused concepts"),
            ]
        case .interview:
            return [
                L("模拟面试官对我进行一轮深挖追问", "Act as an interviewer and drill me with follow-up questions"),
                L("帮我优化一段项目经历的 STAR 表达", "Help me polish a project story using the STAR framework"),
                L("给我出一道系统设计或工程权衡题", "Give me a system design or trade-off question"),
            ]
        case .language:
            return [
                L("开始一段日常情景对话（你先开口，并纠正我的表达）", "Start a casual roleplay conversation and correct my phrasing"),
                L("帮我把一句话改写成 3 种不同地道程度的表达", "Rewrite one sentence in 3 levels of naturalness"),
                L("给我出 3 个高频实用句型并带我造句", "Teach me 3 practical patterns and practice making sentences"),
            ]
        }
    }

    var quizSectionTitle: String {
        switch self {
        case .general: return L("主题自测题", "Topic Quizzes")
        case .exam: return L("考点刷题集", "Exam Drills")
        case .interview: return L("专题题库", "Question Bank")
        case .language: return L("情景表达练习", "Expression Drills")
        }
    }

    var quizFocusPlaceholder: String {
        switch self {
        case .general: return L("可选：指定想练的子主题，例如「核心原理对比」", "Optional: focus topic, e.g. Core Trade-offs")
        case .exam: return L("可选：指定考点，例如「高频易错题」「计算与推导」", "Optional: exam focus, e.g. Common Traps")
        case .interview: return L("可选：指定考察方向，例如「高并发」「异常处理」", "Optional: focus area, e.g. Concurrency, Reliability")
        case .language: return L("可选：指定情景，例如「咖啡厅点单」「商务会议」「机场值机」", "Optional: scenario, e.g. Ordering Coffee, Team Standup")
        }
    }
}

struct StudyDocument: Codable, Identifiable, Equatable {
    let id: String
    let packID: String
    var title: String
    var filename: String
    var content: String
    let createdAt: Date
}

struct StudyPackPayload: Codable {
    var tracks: [CourseTrack]
    var chapters: [Chapter]
    var externalBank: [Question]
}

struct StudyPack: Identifiable {
    static let builtInAgentTrialID = "builtin.agent-interview"

    let id: String
    var title: String
    var subtitle: String
    var mode: StudyMode
    var icon: String
    var isBuiltInTrial: Bool
    var isHidden: Bool
    var tracks: [CourseTrack]
    var chapters: [Chapter]
    var externalBank: [Question]
    var createdAt: Date
    var updatedAt: Date

    var totalCourseChapters: Int {
        tracks.reduce(0) { $0 + $1.chapters.count }
    }

    var totalQuestions: Int {
        chapters.reduce(0) { $0 + $1.questions.count } + externalBank.count
    }
}

/// Portable `.studypack.json` format for exporting/importing user-created packs.
struct ExportableStudyPack: Codable {
    var formatVersion: Int = 1
    var title: String
    var subtitle: String
    var mode: StudyMode
    var icon: String
    var tracks: [CourseTrack]
    var chapters: [Chapter]
    var externalBank: [Question]
}

struct StudyPackFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

// MARK: - Spaced Repetition (Lightweight SM-2)

enum ReviewQuality: Int, Codable {
    case again = 0   // 忘了：1 天后再复习
    case hard = 1    // 模糊：3 天后再复习
    case good = 2    // 掌握：按遗忘曲线拉长间隔

    var label: String {
        switch self {
        case .again: return L("忘了", "Again")
        case .hard: return L("模糊", "Hard")
        case .good: return L("已掌握", "Mastered")
        }
    }

    var isMastered: Bool {
        self == .good
    }
}

struct ReviewRecord: Codable, Equatable {
    var mastery: ReviewQuality
    var intervalDays: Int
    var easeFactor: Double
    var nextReviewAt: Date
    var reviewCount: Int

    static func next(from previous: ReviewRecord?, quality: ReviewQuality, now: Date = .now) -> ReviewRecord {
        let prevCount = previous?.reviewCount ?? 0
        let prevInterval = previous?.intervalDays ?? 0
        var ease = previous?.easeFactor ?? 2.3
        let nextInterval: Int

        switch quality {
        case .again:
            nextInterval = 1
            ease = max(1.3, ease - 0.2)
        case .hard:
            nextInterval = max(2, prevInterval == 0 ? 3 : Int(round(Double(prevInterval) * 1.2)))
            ease = max(1.3, ease - 0.08)
        case .good:
            if prevCount == 0 || prevInterval <= 1 {
                nextInterval = 4
            } else {
                nextInterval = min(90, max(prevInterval + 2, Int(round(Double(prevInterval) * ease))))
            }
            ease = min(2.8, ease + 0.08)
        }

        let nextDate = Calendar.current.date(byAdding: .day, value: nextInterval, to: now) ?? now.addingTimeInterval(Double(nextInterval) * 86_400)
        return ReviewRecord(
            mastery: quality,
            intervalDays: nextInterval,
            easeFactor: ease,
            nextReviewAt: nextDate,
            reviewCount: prevCount + 1
        )
    }
}
