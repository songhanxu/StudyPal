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
        case .language: return "适合英语/外语口述复盘与表达纠偏"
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
