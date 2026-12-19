import Foundation

extension CourseTrack {
    // Older versions appended document chapters to the first AI course.
    static func separateDocuments(_ tracks: [CourseTrack]) -> [CourseTrack] {
        tracks.flatMap { track -> [CourseTrack] in
            let documents = track.chapters.filter { $0.id.hasPrefix("gen-") }
            guard !documents.isEmpty else { return [track] }
            let lessons = track.chapters.filter { !$0.id.hasPrefix("gen-") }
            var groups = lessons.isEmpty ? [] : [CourseTrack(id: track.id, title: track.title, chapters: lessons)]
            groups += documents.map { CourseTrack(id: "doc-\($0.id)", title: $0.title, chapters: [$0]) }
            return groups
        }
    }
}

extension StudyPack {
    mutating func removeCourse(_ trackID: String, progress: inout StudyProgress) throws {
        guard !isBuiltInTrial, let index = tracks.firstIndex(where: { $0.id == trackID }) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let removed = tracks.remove(at: index)
        // An imported pack may reference the same chapter or question more than once.
        let chapterIDs = Set(removed.chapters.map(\.id)).subtracting(tracks.flatMap(\.chapters).map(\.id))
        let removedQuestions = chapters.filter { chapterIDs.contains($0.id) }.flatMap(\.questions)
        chapters.removeAll { chapterIDs.contains($0.id) }
        let retained = chapters.flatMap(\.questions) + externalBank
        let questionIDs = Set(removedQuestions.map(\.id)).subtracting(retained.map(\.id))
        for chapter in removed.chapters where chapterIDs.contains(chapter.id) {
            progress.lessons.remove(chapter.progressID)
            progress.lessonSteps.removeValue(forKey: chapter.progressID)
        }
        for id in questionIDs {
            progress.attempts.removeValue(forKey: id)
            progress.reviews?.removeValue(forKey: id)
        }
        progress.creditedQuestions.subtract(questionIDs)
        progress.dismissedReviewIDs?.subtract(questionIDs)
        progress.deletedInterviewIDs?.subtract(questionIDs)
        updatedAt = Date()
    }
}
