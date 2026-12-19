import SwiftUI

extension Color {
    static let wechatInk = wechat
    static let wechat = Color(red: 7 / 255, green: 193 / 255, blue: 96 / 255)
}

@main
struct ChatTests {
    @MainActor static func main() async throws {
        let sample = """
        **几种说法对比：**

        | 你想说的 | 地道说法 |
        |---|---|
        | 我想去咖啡店 | **I want to go to a café.** |
        | 我好想喝咖啡 | **I'm craving coffee.** / **I could really go for a coffee.** |

        - `want to` + **go**
        - crave 后面直接跟名词

        ---

        > Hi there! What can I get for you today?
        """
        let markdown = CoachMarkdown(sample)
        let blocks = markdown.blocks
        precondition(blocks.count == 6 && blocks[1].rows.count == 3)
        precondition(String(blocks[1].rows[1][1].characters) == "I want to go to a café.")
        precondition(blocks[1].rows[1][1].runs.first?.inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
        precondition(blocks[2].marker == "•" && blocks[4].divider && blocks[5].quote)
        let review = CoachMarkdown("""
        ## 作答点评

        1. 补充 **边界条件**
        2. 给出示例

        ```swift
        let count = 2 * 3
        ```

        | 维度 | 得分 | 建议 |
        | --- | --- | --- |
        | 表达 | 4 | 多用例子 |
        """)
        precondition(review.blocks.first?.heading == 2)
        precondition(review.blocks.compactMap(\.marker) == ["1.", "2."])
        precondition(review.blocks.contains { $0.code && $0.text.characters.contains("*") })
        precondition(review.blocks.last?.rows.map(\.count) == [3, 3])
        let card = VStack(alignment: .leading) {
            CoachMarkdown.inline("### **模拟面试** · 追问").font(.headline)
            review
        }.frame(width: 260)
        let preview = ImageRenderer(content: card)
        precondition(preview.cgImage?.width == 260)
        if let path = ProcessInfo.processInfo.environment["CHAT_PREVIEW"] {
            let renderer = ImageRenderer(content: markdown.frame(width: 280).padding()
                .background(Color(white: 0.115), in: RoundedRectangle(cornerRadius: 14))
                .padding().background(Color(white: 0.065)).environment(\.colorScheme, .dark))
            renderer.scale = 2
            if let image = renderer.cgImage {
                try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
        }

        let file = CommandLine.arguments[1]
        let db = try SQLiteDatabase(path: file)
        for id in ["alice", "bob"] {
            try db.execute("INSERT INTO users(id, display_name, password_salt, password_hash, is_guest, created_at, last_login_at) VALUES ('\(id)', 'Test', '', '', 1, 1, 1);")
        }
        let chat = CoachConversation(db: db, ownerID: "alice", packID: "english")
        precondition(chat.send("test") { sample })
        while chat.isSending { await Task.yield() }
        let reopened = try SQLiteDatabase(path: file)
        let restored = CoachConversation(db: reopened, ownerID: "alice", packID: "english")
        precondition(restored.messages == chat.messages && restored.messages.map(\.text) == ["test", sample])
        for (owner, pack) in [("bob", "english"), ("alice", "math")] {
            let other = CoachConversation(db: db, ownerID: owner, packID: pack)
            precondition(other.messages.isEmpty)
            precondition(other.send("question") { "answer" })
            while other.isSending { await Task.yield() }
        }
        var started = false
        precondition(restored.send("pending") {
            started = true
            try? await Task.sleep(for: .seconds(5))
            return "late"
        })
        while !started { await Task.yield() }
        restored.clear()
        precondition(restored.send("new") { "ok" })
        while restored.isSending { await Task.yield() }
        precondition(restored.messages.map(\.text) == ["new", "ok"])
        restored.clear()
        precondition(CoachConversation(db: db, ownerID: "alice", packID: "english").messages.isEmpty)
        for (owner, pack) in [("bob", "english"), ("alice", "math")] {
            precondition(CoachConversation(db: db, ownerID: owner, packID: pack).messages.count == 2)
        }
        print("PASS: Markdown, SQLite reopen, isolation, clear during generation and late reply")
    }
}
