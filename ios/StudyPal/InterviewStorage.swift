import Foundation

struct InterviewDraft: Codable, Equatable {
    var resume = ""
    var role = ""
    var jobDescription = ""
    var resumeFilename: String?
    var jobFilename: String?
}

struct InterviewRecord: Codable, Identifiable {
    let id: UUID
    let createdAt: Date
    let result: InterviewPractice
}

struct InterviewStorage {
    enum File: String {
        case draft = "draft.json"
        case history = "history.json"
    }

    let directory: URL

    static func local(forUserID userID: String? = nil) throws -> Self {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        var dir = support.appendingPathComponent("Interviews", isDirectory: true)
        if let userID, !userID.isEmpty {
            let safeID = userID.replacingOccurrences(of: "/", with: "_")
            dir = dir.appendingPathComponent(safeID, isDirectory: true)
        }
        return Self(directory: dir)
    }

    func load<Value: Decodable>(_ type: Value.Type, from file: File) throws -> Value? {
        do {
            let data = try Data(contentsOf: directory.appendingPathComponent(file.rawValue))
            return try JSONDecoder().decode(type, from: data)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    func save<Value: Encodable>(_ value: Value, to file: File) throws {
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try folder.setResourceValues(attributes)
        let data = try JSONEncoder().encode(value)
        try data.write(to: folder.appendingPathComponent(file.rawValue), options: [.atomic, .completeFileProtection])
    }
}
