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
        case .general: return "通用知识学习"
        case .exam: return "考试刷题"
        case .interview: return "求职面试"
        case .language: return "语言与表达"
        }
    }

    var shortBadge: String {
        switch self {
        case .general: return "通用"
        case .exam: return "备考"
        case .interview: return "面试"
        case .language: return "语言"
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
        case .general: return "适合专业课、阅读笔记与技术体系化学习"
        case .exam: return "适合考研、考证、刷题与错题间隔复习"
        case .interview: return "适合求职备考、简历模拟面试与真题追问"
        case .language: return "适合英语/外语情景口语、表达润色与听力复盘"
        }
    }

    var exampleSectionTitle: String {
        switch self {
        case .general: return "应用案例"
        case .exam: return "典型例题"
        case .interview: return "工程案例"
        case .language: return "情景对话与例句"
        }
    }

    var takeawaySectionTitle: String {
        switch self {
        case .general: return "核心记忆点"
        case .exam: return "高频得分点"
        case .interview: return "面试里怎么讲"
        case .language: return "地道表达要点"
        }
    }

    var chatTitle: String {
        switch self {
        case .general: return "AI 自由答疑与费曼互问"
        case .exam: return "AI 考点答疑与举一反三"
        case .interview: return "AI 模拟追问与思路打磨"
        case .language: return "AI 情景口语陪练与润色"
        }
    }

    var chatSubtitle: String {
        switch self {
        case .general: return "随时提问、用自己的话复述概念，AI 引导你把知识学透"
        case .exam: return "贴入难题或薄弱考点，AI 拆解思路并出变式题巩固"
        case .interview: return "围绕技术方案或项目经历进行多轮追问与表达打磨"
        case .language: return "沉浸式情景对话练习，实时纠错并给出更地道的表达"
        }
    }

    var chatStarters: [String] {
        switch self {
        case .general:
            return ["用通俗的例子给我讲一个核心概念", "出个小场景考考我是否真的理解了", "帮我梳理这个学科的知识脉络"]
        case .exam:
            return ["帮我梳理最容易丢分的 3 个高频考点", "给我出一道中等难度的综合题并逐步提示", "教我怎么快速区分易混淆概念"]
        case .interview:
            return ["模拟面试官对我进行一轮深挖追问", "帮我优化一段项目经历的 STAR 表达", "给我出一道系统设计或工程权衡题"]
        case .language:
            return ["开始一段日常情景对话（你先开口，并纠正我的表达）", "帮我把一句中文翻译成 3 种不同地道程度的表达", "给我出 3 个高频实用句型并带我造句"]
        }
    }

    var quizSectionTitle: String {
        switch self {
        case .general: return "主题自测题"
        case .exam: return "考点刷题集"
        case .interview: return "专题题库"
        case .language: return "情景表达练习"
        }
    }

    var quizFocusPlaceholder: String {
        switch self {
        case .general: return "可选：指定想练的子主题，例如「核心原理对比」"
        case .exam: return "可选：指定考点，例如「高频易错题」「计算与推导」"
        case .interview: return "可选：指定考察方向，例如「高并发」「异常处理」"
        case .language: return "可选：指定情景，例如「咖啡厅点单」「商务会议」「机场值机」"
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
        case .again: return "忘了"
        case .hard: return "模糊"
        case .good: return "已掌握"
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
