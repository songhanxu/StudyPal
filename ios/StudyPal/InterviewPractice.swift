import Foundation

struct InterviewPractice: Codable {
    struct Direction: Codable {
        let name: String
        let priority: String
        let evidence: String
        let resumeFit: String
    }

    var roleName: String? = nil
    let roleAnalysis: String
    let directions: [Direction]
    let preparationOrder: String
    let questions: [SimulationQuestion]

    var displayTitle: String {
        let name = roleName?.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.flatMap { $0.isEmpty ? nil : $0 } ?? directions.first?.name ?? L("岗位面试", "Mock Interview")
    }

}

struct SimulationQuestion: Codable, Hashable {
    struct FollowUp: Codable, Hashable {
        let prompt: String
        let answer: String
    }

    let prompt: String
    let direction: String
    let interpretation: String
    let answer: String
    let followUps: [FollowUp]
}

struct InterviewPlan: Decodable {
    struct Topic: Decodable {
        let prompt: String
        let direction: String
        let context: String

        var promptKey: String {
            prompt.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        }
    }

    let roleName: String
    let roleAnalysis: String
    let directions: [InterviewPractice.Direction]
    let preparationOrder: String
    static let questionCount = 10
    var topics: [Topic]

    static func parse(_ output: String) throws -> Self {
        guard var plan = try? JSONDecoder().decode(Self.self, from: coachJSONData(output)),
              hasContent(plan.roleName, plan.roleAnalysis, plan.preparationOrder),
              (1...4).contains(plan.directions.count),
              plan.directions.allSatisfy({ hasContent($0.name, $0.priority, $0.evidence, $0.resumeFit) })
        else { throw CoachError.interviewFormat }

        var seen = Set<String>()
        plan.topics = plan.topics.filter { topic in
            hasContent(topic.prompt, topic.direction, topic.context) && seen.insert(topic.promptKey).inserted
        }
        return plan
    }

    func additionalTopicRequest(original: CoachRequest) -> CoachRequest {
        let existing = topics.map { "- \($0.prompt.prefix(150))" }.joined(separator: "\n")
        return CoachRequest(title: L("补充面试题", "Additional Question"), instruction: """
            根据岗位与简历只出一道具体的中文面试题，考察现有题目未涉及的知识或工程实践。
            返回一个 JSON 对象，prompt 是面试疑问句，direction 是实际技术主题，context 是岗位与简历依据。
            """, input: """
            \(original.input)

            岗位分析：\(roleAnalysis)

            已有题目：
            \(existing)
            """, maxOutputTokens: 400, grammar: CoachGrammar.interviewTopic)
    }

    mutating func appendTopic(_ output: String) throws {
        guard let topic = try? JSONDecoder().decode(Topic.self, from: coachJSONData(output)),
              hasContent(topic.prompt, topic.direction, topic.context),
              !topics.contains(where: { $0.promptKey == topic.promptKey })
        else { throw CoachError.interviewFormat }
        topics.append(topic)
    }

    func questionRequest(at index: Int) -> CoachRequest {
        let topic = topics[index]
        return CoachRequest(title: L("扩展模拟面试题", "Interview Question Detail"), instruction: """
            用中文给这道面试题补充具体解读、参考答案和 3 道不同的追问。
            按题目涉及的技术给出实现步骤和工程取舍，主回答控制在 120 字以内。
            三道追问依次考察实现、故障处理、效果验证，每条给出具体的参考答案，不超过 70 字。
            根据题目提供技术示例，避免编造候选人的经历和指标。
            返回 JSON，依次填写 number（题号）、interpretation（解读）、answer（参考答案）、followUps（三条追问）。
            每条 followUp 的 prompt 是疑问句，answer 是这一问的参考答案。
            """, input: """
            题号：\(index + 1)
            题目：\(topic.prompt.prefix(1_000))
            方向：\(topic.direction.prefix(200))
            岗位及简历依据：\(topic.context.prefix(1_500))
            """, maxOutputTokens: 1_000, grammar: CoachGrammar.interviewQuestion(number: index + 1))
    }

    func parseQuestion(_ output: String, at index: Int) throws -> SimulationQuestion {
        struct Detail: Decodable {
            let number: Int
            let interpretation: String
            let answer: String
            let followUps: [SimulationQuestion.FollowUp]
        }
        guard let details = try? JSONDecoder().decode(Detail.self, from: coachJSONData(output)),
              details.number == index + 1,
              hasContent(details.interpretation, details.answer),
              details.followUps.count == 3,
              Set(details.followUps.map { $0.prompt.trimmingCharacters(in: .whitespacesAndNewlines) }).count == 3,
              details.followUps.allSatisfy({ hasContent($0.prompt, $0.answer) })
        else { throw CoachError.interviewFormat }

        let topic = topics[index]
        return SimulationQuestion(prompt: topic.prompt, direction: topic.direction, interpretation: details.interpretation,
                                  answer: details.answer, followUps: details.followUps)
    }
}

private func hasContent(_ values: String...) -> Bool {
    values.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
