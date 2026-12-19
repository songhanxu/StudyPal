import Foundation

func lesson(_ id: String) -> CourseChapter {
    CourseChapter(id: id, title: "英语口语", icon: "", summary: "", sections: [],
                  exercise: "", criteria: "", reference: nil, nowcoderIDs: nil)
}
func quiz(_ id: String) -> Chapter {
    let q = Question(id: id + "-q1", title: "", prompt: "", focus: "", answer: "", followUp: "", interview: nil)
    return Chapter(id: id, title: "", icon: "", summary: "", questions: [q])
}
let groups = CourseTrack.separateDocuments([
    CourseTrack(id: "a", title: "口语", chapters: [lesson("a1"), lesson("a2"), lesson("gen-notes")]),
    CourseTrack(id: "b", title: "口语", chapters: [lesson("b1")])
])
precondition(groups.map(\.id) == ["a", "doc-gen-notes", "b"])
precondition(CourseTrack.separateDocuments(groups).map(\.id) == groups.map(\.id))
var pack = StudyPack(id: "pack", title: "", subtitle: "", mode: .language, icon: "",
                     isBuiltInTrial: false, isHidden: false, tracks: groups,
                     chapters: ["a1", "a2", "gen-notes", "b1", "standalone"].map(quiz),
                     externalBank: [], createdAt: Date(), updatedAt: Date())
var progress = StudyProgress(lessons: ["course.a1", "course.b1"], lessonSteps: ["course.a2": 1],
                             attempts: ["a1-q1": false, "b1-q1": true], reviews: ["a1-q1": ReviewRecord()],
                             creditedQuestions: ["a2-q1", "b1-q1"], dismissedReviewIDs: ["a1-q1"])
try pack.removeCourse("a", progress: &progress)
precondition(pack.tracks.map(\.id) == ["doc-gen-notes", "b"])
precondition(pack.chapters.map(\.id) == ["gen-notes", "b1", "standalone"])
precondition(progress.lessons == ["course.b1"] && progress.lessonSteps.isEmpty)
precondition(progress.attempts == ["b1-q1": true] && progress.creditedQuestions == ["b1-q1"])
precondition(progress.reviews?.isEmpty == true && progress.dismissedReviewIDs?.isEmpty == true)
pack.isBuiltInTrial = true
do { try pack.removeCourse("b", progress: &progress); fatalError("trial modified") }
catch { precondition(pack.tracks.count == 2) }
pack.isBuiltInTrial = false
try pack.removeCourse("b", progress: &progress)
try pack.removeCourse("doc-gen-notes", progress: &progress)
precondition(pack.tracks.isEmpty && pack.chapters.map(\.id) == ["standalone"])

let db = try SQLiteDatabase(path: ":memory:")
try db.execute("CREATE TABLE test(id INTEGER PRIMARY KEY);")
let insert: SQLiteDatabase.Statement = ("INSERT INTO test VALUES (1);", { _ in })
do { try db.transaction([insert, insert]); fatalError("duplicate should fail") }
catch DatabaseError.executeFailed { }
try db.transaction([insert, ("INSERT INTO test VALUES (2);", { _ in })])
let rows = try db.query("SELECT id FROM test;") { _ in true }
precondition(rows.count == 2)
print("PASS: independent groups, progress, document migration, trial protection, last group and rollback")
