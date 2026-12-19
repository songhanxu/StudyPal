import Foundation

struct CourseTrack: Codable, Identifiable {
    let id: String
    let title: String
    let chapters: [CourseChapter]
}

struct CourseChapter: Codable, Identifiable {
    struct Section: Codable {
        struct Detail: Codable {
            let title: String
            let text: String
        }

        let title: String
        let explanation: String
        let example: String
        let code: String?
        let topics: String?
        let details: [Detail]?
        let takeaway: String?
    }

    struct Reference: Codable {
        let title: String
        let url: URL
    }

    let id: String
    let title: String
    let icon: String
    let summary: String
    let sections: [Section]
    let exercise: String
    let criteria: String
    let reference: Reference?
    let nowcoderIDs: [String]?

    var progressID: String { "course.\(id)" }
    var practiceIndex: Int { sections.count }
}

enum AgentCourse {
    static func load(_ bundle: Bundle = .main) throws -> [CourseTrack] {
        guard let url = bundle.url(forResource: "AgentCourse", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode([CourseTrack].self, from: Data(contentsOf: url))
    }
}
