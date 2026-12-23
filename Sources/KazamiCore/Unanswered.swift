import Foundation

/// What waits for the user's answer: the agent's questions and the patrols' suggestions, newest first.
/// The agent's own suggestions (`Choices.suggestionMarker`) are not in it.
public struct Unanswered: Equatable, Sendable {
    public struct Item: Identifiable, Equatable, Sendable {
        public let message: ChatMessage
        /// The line that asks, to list it by; the options where there is none.
        public let line: String
        /// All of the message above its options, or nil when `line` says it all. An answer is to
        /// this, so it has to be in view before one can be given.
        public let body: String?
        public let options: [String]
        public var id: String { message.id }

        // Why not longer: the list cuts a line at three rows, and what it cuts has to be in `body`.
        static let lineLimit = 60

        init(message: ChatMessage, line: String, body: String, options: [String]) {
            self.message = message
            self.line = String(line.prefix(Self.lineLimit))
            self.body = body.isEmpty || body == self.line ? nil : body
            self.options = options
        }
    }

    public var questions: [Item] = []
    public var suggestions: [Item] = []

    public var count: Int { questions.count + suggestions.count }
    public var ids: Set<String> { Set((questions + suggestions).map(\.id)) }

    /// Only the items with these ids, or all of them when none of those is left.
    public func only(_ ids: Set<String>) -> Unanswered {
        let kept = Unanswered(questions: questions.filter { ids.contains($0.id) }, suggestions: suggestions.filter { ids.contains($0.id) })
        return kept.count > 0 ? kept : self
    }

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
