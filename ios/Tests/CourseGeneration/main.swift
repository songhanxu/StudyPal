// Run from repository root with sh ios/Tests/CourseGeneration/run.sh.
import Foundation

// Only the unrelated interview and input-limit helpers need these stand-ins.
struct Question { let interview: String?; let title, prompt, focus: String }
enum LocalModel { static let maxInputCharacters = 18000 }

let lesson = #"{"title":"问候","summary":"对话","sections":[{"title":"介绍","explanation":"用 \"Hi\" 介绍自己 } ]","example":"Hi, I'm Lee."}],"questions":[{"prompt":"如何介绍自己？","answer":"I'm Lee."}]}"#
let prefix = #"{"trackTitle":"英语口语练习","lessons":["#
let complete = prefix + lesson + "]}"
for count in [3,5,7] {
    let raw = prefix + Array(repeating:lesson,count:count).joined(separator:",") + "]}"
    let plan = try GeneratedCoursePlan.parse(raw)
    precondition(plan.lessons.count == count)
    let req = CoachRequest.generateCoursePlan(subject:"英语口语练习",goal:"",mode:.language,lessonCount:count,minutesPerLesson:15,difficulty:.beginner)
    precondition(req.instruction.contains("恰好包含 \(count) 课"))
    for i in 0..<count {
        let req = CoachRequest.generateCoursePlan(subject:"英语口语练习",goal:"",mode:.language,lessonCount:count,minutesPerLesson:15,difficulty:.beginner,previousTitles:Array(repeating:"问候", count:i))
        precondition(req.input.contains("只写第 \(i+1) 课") && req.instruction.contains("恰好包含 1 课"))
    }
}
for tail in 0...lesson.count {
    let broken = prefix + lesson + "," + lesson.prefix(tail)
    let plan = try GeneratedCoursePlan.parse(broken)
    precondition(plan.lessons.count == (tail == lesson.count ? 2 : 1))
}
for bad in [prefix + "]}",prefix + "{\"title\":\"截断", "{}",complete.replacingOccurrences(of:"I'm Lee.",with:" ")] {
    do { _ = try GeneratedCoursePlan.parse(bad); fatalError("invalid accepted") }
    catch CoachError.courseFormat { }
}
print("PASS: 3/5/7, local progress, truncation at every character, invalid content")
