import Foundation

/// The question an answer is for, sent as the answer's first line when the question is
/// not the latest one.
public struct ReplyTarget: Equatable, Sendable {
    public static let marker = "[返事の宛先]"

    /// The question's message ID, shortened: the transcript uuid's first part and the block index.
    public var ref: String
    /// The first line without the marker and the ref, as shown above the answer.
    public var label: String
    public var body: String

    public static func ref(of messageID: String) -> String {
        let parts = messageID.split(separator: "#", maxSplits: 1)
        let uuid = parts.first.map(String.init) ?? messageID
        let head = uuid.split(separator: "-").first.map(String.init) ?? uuid
        return parts.count == 2 ? "\(head)#\(parts[1])" : head
    }

    // Why quote the question and not only its ID: after /clear, 読み直し or a compaction
    // the agent no longer has the question, and the ID means nothing to it.
    public static func message(question: ChatMessage, answer: String, time: String) -> String {
        let asked = Choices.parse(question.text).map { quote($0.body) } ?? quote(question.text)
        return "\(marker) \(time) に聞いた「\(asked)」への返事（q:\(ref(of: question.id))）\n\(answer)"
    }

    /// The text that carries an answer given in a question's bubble to the agent.
    public static func outgoing(_ answer: String, to question: ChatMessage, isLatest: Bool, time: String) -> String {
        isLatest ? asPlainText(answer) : message(question: question, answer: answer, time: time)
    }

    /// The answer, in 「」 when Claude Code would run it as a command, or when it would read as
    /// an answer to another message.
    public static func asPlainText(_ answer: String) -> String {
        // Why not a space or a backslash in front: Claude Code may trim or read them, while a
        // quoted answer is plain text to it and still reads as the answer to the agent.
        let start = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        return answer.first.map("/!#".contains) == true || start.hasPrefix(marker) ? "「\(answer)」" : answer
    }

    public static func parse(_ text: String) -> ReplyTarget? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(marker) else { return nil }
        let lines = trimmed.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let header = lines[0].trimmingCharacters(in: .whitespaces)
        guard header.hasSuffix("）"), let open = header.range(of: "（q:", options: .backwards) else { return nil }
        let ref = String(header[open.upperBound..<header.index(before: header.endIndex)])
        let label = header[header.index(header.startIndex, offsetBy: marker.count)..<open.lowerBound]
            .trimmingCharacters(in: .whitespaces)
        guard !ref.isEmpty else { return nil }
        let body = lines.count == 2 ? lines[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        return ReplyTarget(ref: ref, label: label, body: body)
    }

    public func isAnswer(to message: ChatMessage) -> Bool {
        Self.ref(of: message.id) == ref
    }

    static let quoteLimit = 60

    /// The line of a question's body that asks it, cut to a length that fits a quote.
    public static func quote(_ body: String) -> String {
        cut(asking(body))
    }

    static func cut(_ line: String) -> String {
        line.count > quoteLimit ? String(line.prefix(quoteLimit - 1)) + "…" : line
    }

    static func plain(_ line: String) -> String {
        line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "").trimmingCharacters(in: .whitespaces)
    }

    /// The last line of a question's body that ends in a question mark, else its last line.
    /// A line that takes back another question is neither.
    static func asking(_ body: String) -> String {
        let lines = body.split(separator: "\n").map { plain(String($0)) }
            .filter { !$0.isEmpty && !$0.hasPrefix(Withdrawal.marker) }
        return lines.last { $0.hasSuffix("？") || $0.hasSuffix("?") } ?? lines.last ?? ""
    }
}

/// Where the options of an agent's reply stand.
public enum QuestionState: Equatable, Sendable {
    case open
    case answered(String)
    /// The lead closed it without an answer.
    case closed
    /// Left a day without an answer; whatever it asked has likely moved on.
    case expired
    /// The agent asked it again in a later question.
    case replaced
    /// The agent took it back.
    case withdrawn
    /// A suggestion the user talked past.
    case passed

    /// Whether an answer from the bubble still goes to the agent.
    public var takesAnswer: Bool {
        switch self {
        case .open, .replaced, .withdrawn, .passed: true
        case .answered, .closed, .expired: false
        }
    }

    public enum Options: Equatable, Sendable {
        case answerable, readOnly, folded
    }

    /// What the bubble shows of the options. `writing` is whether the question's field has the
    /// cursor or text, which keeps it open when it would fold. `latest` is whether no newer
    /// message has options.
    public func options(latest: Bool, expanded: Bool, writing: Bool) -> Options {
        if takesAnswer, self == .open && latest || expanded || writing { return .answerable }
        return expanded ? .readOnly : .folded
    }
}

/// What the lead did in a question's own bubble, kept so it shows after a restart.
public struct QuestionRecords: Codable, Equatable, Sendable {
    public struct Answer: Codable, Equatable, Sendable {
        public var answer: String
        /// The text sent to the agent: the answer, or the answer under its target line.
        public var sent: String

        public init(answer: String, sent: String) {
            self.answer = answer
            self.sent = sent
        }
    }

    public var answers: [String: Answer] = [:]
    /// Closed without an answer.
    public var closed: Set<String> = []

    public init(answers: [String: Answer] = [:], closed: Set<String> = []) {
        self.answers = answers
        self.closed = closed
    }
}

extension Conversation {
    public static let questionLifetime: TimeInterval = 24 * 3600

    /// nil when the message offers no options.
    // Why not count the lead's next message as the answer: it is often about something
    // else ("テステス"), and the question would close though it was never answered.
    // Why not close a question the agent asks again with the same options: generic
    // options (「進める」「今はいい」) recur on unrelated questions and would close them unseen.
    public func questionState(of question: ChatMessage, records: QuestionRecords = QuestionRecords(), now: Date = Date()) -> QuestionState? {
        guard question.speaker == .agent, let choices = Choices.parse(question.text),
              let at = messages.firstIndex(where: { $0.id == question.id })
        else { return nil }
        let later = messages[(at + 1)...]
        if let reply = later.lazy.compactMap({ $0.speaker == .user ? ReplyTarget.parse($0.text) : nil }).first(where: { $0.isAnswer(to: question) }) {
            return .answered(reply.body)
        }
        // Only while the answer is on its way or arrived: a failed send, kept or dismissed,
        // leaves the question open so the lead can answer again.
        if let recorded = records.answers[question.id],
           pending.contains(where: { !$0.isFailed && $0.text == recorded.sent })
            || later.contains(where: { $0.speaker == .user && $0.text == recorded.sent }) {
            return .answered(recorded.answer)
        }
        if records.closed.contains(question.id) { return .closed }
        if let asked = question.timestamp, now.timeIntervalSince(asked) > Self.questionLifetime { return .expired }
        if let settled = settledByAgent[question.id] { return settled }
        if choices.isSuggestion, pending.contains(where: { !$0.isFailed }) || later.contains(where: { $0.speaker == .user }) { return .passed }
        return .open
    }

    /// Takes in what a reply of the agent does to the questions before it.
    // Why not look past the last question for one still open: asking on from an answered
    // question would then fold an older one the user has not dealt with.
    // Why not work it out in questionState: it runs for every bubble on every redraw, and
    // would read all later replies each time. Why not keep it in questions.json: the
    // transcript says it, and is read again at launch.
    mutating func settleQuestions(with reply: ChatMessage) {
        for readings in Withdrawal.questions(in: reply.text) {
            // Why not every reading: a question that quotes another one would take that back too.
            guard let quoted = readings.first(where: { questionIDs[$0] != nil }) else { continue }
            for id in questionIDs[quoted] ?? [] { settledByAgent[id] = .withdrawn }
        }
        guard let choices = Choices.parse(reply.text) else { return }
        if choices.continuesEarlier, let last = questions.last(where: { !$0.isSuggestion }), settledByAgent[last.id] == nil { settledByAgent[last.id] = .replaced }
        questions.append(AskedQuestion(id: reply.id, isSuggestion: choices.isSuggestion))
        for key in Set(Withdrawal.keys(of: ReplyTarget.asking(choices.body))) { questionIDs[key, default: []].append(reply.id) }
    }
}

struct AskedQuestion: Sendable {
    let id: String
    let isSuggestion: Bool
}

public struct QuestionStore: Sendable {
    public let home: AgentHome

    public init(home: AgentHome) {
        self.home = home
    }

    var url: URL { home.url.appendingPathComponent(".kazami/questions.json") }

    public func load() -> QuestionRecords {
        guard let data = try? Data(contentsOf: url), let records = try? JSONDecoder().decode(QuestionRecords.self, from: data) else {
            return QuestionRecords()
        }
        return records
    }

    public func save(_ records: QuestionRecords) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(records).write(to: url, options: .atomic)
    }
}
