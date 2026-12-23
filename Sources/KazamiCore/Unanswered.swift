import Foundation

/// What waits for the user's answer: the agent's questions and the patrols' suggestions, newest first.
/// The agent's own suggestions (`Choices.suggestionMarker`) are not in it.
public struct Unanswered: Equatable, Sendable {
    public struct Item: Identifiable, Equatable, Sendable {
        public let message: ChatMessage
        /// The line that asks, cut to a length that fits a row, to list it by; the options where there is none.
        public let line: String
        /// All of the message above its options, or nil when `line` says it all. An answer is to
        /// this, so it has to be in view before one can be given.
        public let body: String?
        public let options: [String]
        public var id: String { message.id }
        /// Whether every option can be seen whole in the list, which has little room.
        public var optionsFit: Bool { options.allSatisfy { $0.count <= 200 } }

        init(message: ChatMessage, line: String, body: String, options: [String]) {
            self.message = message
            self.line = ReplyTarget.cut(line)
            self.body = body.isEmpty || ReplyTarget.plain(body) == self.line ? nil : body
            self.options = options
        }
    }

    public var questions: [Item] = []
    public var suggestions: [Item] = []

    public var count: Int { questions.count + suggestions.count }
    public var ids: Set<String> { Set((questions + suggestions).map(\.id)) }

    /// How many of these came in after `shown` was taken.
    public func added(since shown: Unanswered) -> Int { ids.subtracting(shown.ids).count }

    /// The questions asked before this item, without the ones in `keeping`.
    public func questions(before id: String, keeping: Set<String> = []) -> [Item] {
        guard let i = questions.firstIndex(where: { $0.id == id }) else { return [] }
        return questions[(i + 1)...].filter { !keeping.contains($0.id) }
    }
}

extension Conversation {
    /// The newest message with options. Older ones fold while they wait.
    public var latestQuestionID: String? { questions.last?.id }

    /// `isAnswered` tells whether a patrol's suggestion has an answer.
    public func unanswered(records: QuestionRecords = QuestionRecords(), now: Date = Date(), isAnswered: (ChatMessage) -> Bool) -> Unanswered {
        let asked = Set(questions.lazy.filter { !$0.isSuggestion }.map(\.id))
        var found = Unanswered()
        for message in messages.reversed() {
            if findings.contains(message.id) {
                guard !isAnswered(message) else { continue }
                let first = message.text.split(separator: "\n").lazy.map { ReplyTarget.plain(String($0)) }.first { !$0.isEmpty }
                found.suggestions.append(.init(message: message, line: first ?? "見回りの提案", body: message.text, options: []))
            } else if asked.contains(message.id), questionState(of: message, records: records, now: now) == .open,
                      let choices = Choices.parse(message.text) {
                let line = ReplyTarget.asking(choices.body)
                found.questions.append(.init(message: message, line: line.isEmpty ? choices.options.joined(separator: " / ") : line, body: choices.body, options: choices.options))
            }
        }
        return found
    }
}
