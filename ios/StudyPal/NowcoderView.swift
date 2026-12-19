import SwiftUI

struct NowcoderView: View {
    @EnvironmentObject private var study: StudyStore
    @State private var query = ""
    @State private var company = ""
    @State private var topic = ""
    @State private var agentOnly = false
    @State private var round: PracticeRound?

    var body: some View {
        let questions = study.availableInterviewQuestions
        let companies = Set(questions.flatMap { $0.interview?.companies ?? [] }).sorted(by: localizedOrder)
        let topics = Set(questions.flatMap { $0.interview?.topics ?? [] }).sorted(by: localizedOrder)
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = questions.filter { question in
            guard let interview = question.interview,
                  !agentOnly || interview.isAgent,
                  company.isEmpty || interview.companies.contains(company),
                  topic.isEmpty || interview.topics.contains(topic) else { return false }
            return search.isEmpty || question.prompt.localizedStandardContains(search)
                || question.focus.localizedStandardContains(search)
                || interview.companies.contains { $0.localizedStandardContains(search) }
        }
        let practiceQuestions = study.randomCandidates(in: matches)

        List {
            if study.interviewQuestions.isEmpty {
                ContentUnavailableView("牛客题库加载失败", systemImage: "text.book.closed")
            } else {
                Section {
                    Toggle("只看 Agent 相关题", isOn: $agentOnly)
                    Picker("公司", selection: $company) {
                        Text("全部公司").tag("")
                        ForEach(companies, id: \.self) { Text($0).tag($0) }
                    }
                    Picker("主题", selection: $topic) {
                        Text("全部主题").tag("")
                        ForEach(topics, id: \.self) { Text($0).tag($0) }
                    }
                    Button {
                        round = PracticeRound(title: "牛客随机练习", questions: Array(practiceQuestions.shuffled().prefix(5)))
                    } label: {
                        Label("从筛选结果随机抽题", systemImage: "shuffle")
                    }
                    .disabled(practiceQuestions.isEmpty)
                } header: {
                    Text("筛选")
                } footer: {
                    Text("随机练习会跳过已掌握和已删除的题目。")
                }
                Section("匹配 \(matches.count.formatted()) 条") {
                    if matches.isEmpty {
                        ContentUnavailableView("没有匹配题目", systemImage: "magnifyingglass")
                    }
                    ForEach(matches) { question in
                        Button {
                            guard let start = matches.firstIndex(where: { $0.id == question.id }) else { return }
                            round = PracticeRound(title: "牛客面经", questions: Array(matches[start...]))
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(question.prompt)
                                    .lineLimit(3)
                                    .foregroundStyle(.primary)
                                if let interview = question.interview {
                                    Text(interview.companies.joined(separator: " · "))
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("牛客面经")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "搜索题干、公司或主题")
        .sheet(item: $round) { round in
            NavigationStack { PracticeRoundView(round: round) }
        }
    }

    private func localizedOrder(_ first: String, _ second: String) -> Bool {
        first.localizedStandardCompare(second) == .orderedAscending
    }
}
