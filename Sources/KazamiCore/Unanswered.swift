import Foundation

/// What waits for the user's answer: the agent's questions and the patrols' suggestions, newest first.
/// The agent's own suggestions (`Choices.suggestionMarker`) are not in it.
public struct Unanswered: Equatable, Sendable {
    public struct Item: Identifiable, Equatable, Sendable {
        public let message: ChatMessage
        /// The line that asks, cut to a length that fits a row, to list it by; the options where there is none.
        public let line: String
        /// What accepting the suggestion does, where the patrol said it.
        public let action: String?
        public var id: String { message.id }

        init(message: ChatMessage, line: String, action: String? = nil) {
            self.action = action
            self.message = message
            self.line = ReplyTarget.cut(line)
        }
    }

    public var questions: [Item] = []
    public var suggestions: [Item] = []

    public var count: Int { questions.count + suggestions.count }
    public var ids: Set<String> { Set((questions + suggestions).map(\.id)) }
}

extension ChatMessage {
    /// The options of a question that waits for the user's answer, nil for anything else. The list and
    /// the bar on a question's bubble both go by it, so they show the same questions.
    func waitingChoices(in state: QuestionState?) -> Choices? {
        guard speaker == .agent, state == .open, let choices = Choices.parse(text), !choices.isSuggestion else { return nil }
        return choices
    }
}

extension Conversation {
    /// The newest message with options. Older ones fold while they wait.
    public var latestQuestionID: String? { questions.last?.id }

    /// `finding` gives what Kazami keeps of a patrol's suggestion, `isAnswered` whether it has an answer.
    /// A notice asks for none.
    public func unanswered(records: QuestionRecords = QuestionRecords(), now: Date = Date(), finding: (ChatMessage) -> PatrolFinding? = { _ in nil }, isAnswered: (ChatMessage) -> Bool) -> Unanswered {
        let asked = Set(questions.lazy.filter { !$0.isSuggestion }.map(\.id))
        var found = Unanswered()
        for message in messages.reversed() {
            if findings.contains(message.id) {
                let known = finding(message)
                guard known?.isNotice != true, !isAnswered(message) else { continue }
                let first = message.text.split(separator: "\n").lazy.map { ReplyTarget.plain(String($0)) }.first { !$0.isEmpty }
                found.suggestions.append(.init(message: message, line: first ?? String(localized: "A patrol’s suggestion"), action: known?.action))
            } else if asked.contains(message.id), let choices = message.waitingChoices(in: questionState(of: message, records: records, now: now)) {
                let line = ReplyTarget.asking(choices.body)
                found.questions.append(.init(message: message, line: line.isEmpty ? choices.options.joined(separator: " / ") : line))
            }
        }
        return found
    }
}
