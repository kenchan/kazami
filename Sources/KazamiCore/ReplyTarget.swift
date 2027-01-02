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
        func text(_ asked: String, _ answer: String) -> String {
            "\(marker) \(time) に聞いた「\(asked)」への返事（q:\(ref(of: question.id))）\n\(answer)"
        }
        let plain = text(asked, answer)
        // Why not trust the header Kazami writes: a tag that opens in the quote and closes in
        // the answer is cut out when it is read, and can leave another question's header.
        if readsAsTyped(plain), parse(visible(plain))?.isAnswer(to: question) == true { return plain }
        return text(withoutTags(visible(asked).replacingOccurrences(of: "\n", with: " ")), withoutTags(answer))
    }

    /// The text that carries an answer given in a question's bubble to the agent.
    public static func outgoing(_ answer: String, to question: ChatMessage, isLatest: Bool, time: String) -> String {
        isLatest ? asPlainText(answer) : message(question: question, answer: answer, time: time)
    }

    /// The answer, in 「」 when Claude Code would run it as a command, or when Kazami would not
    /// read it back as the user's own words that name no other message.
    public static func asPlainText(_ answer: String) -> String {
        // Why not a space or a backslash in front: Claude Code may trim or read them, while a
        // quoted answer is plain text to it and still reads as the answer to the agent.
        let seen = visible(answer)
        if seen.first.map("/!#".contains) != true, parse(seen) == nil, readsAsTyped(answer) { return answer }
        let quoted = "「\(answer)」"
        return readsAsTyped(quoted) ? quoted : withoutTags(quoted)
    }

    /// Whether Kazami, reading this text in the transcript, shows all of it as the user's message.
    // Why not a list of what not to send: the reader takes out or reads in its own way several
    // tags and headers, and a list here would miss the next one.
    static func readsAsTyped(_ text: String) -> Bool {
        let seen = visible(text)
        guard let line = try? JSONSerialization.data(withJSONObject: ["type": "user", "message": ["content": seen]]) else { return false }
        var read = Conversation()
        read.apply(TranscriptDecoder.decode(line: line))
        return read.messages.count == 1 && read.messages[0].speaker == .user && read.messages[0].text == seen
    }

    /// The text without the characters that do not show, which may be lost on the way to the transcript.
    static func visible(_ text: String) -> String {
        var kept = String.UnicodeScalarView()
        kept.append(contentsOf: text.unicodeScalars.filter {
            switch $0.properties.generalCategory {
            case .control: $0 == "\n" || $0 == "\t"
            case .format: false
            default: true
            }
        })
        return String(kept).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func withoutTags(_ text: String) -> String {
        text.replacingOccurrences(of: "<", with: "＜")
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

    /// The label as the user sees it.
    public var shownLabel: String {
        guard let parts = label.wholeMatch(of: #/(\d{1,2}:\d{2}) に聞いた「(.*)」への返事/#) else { return label }
        return String(localized: "Answer to “\(String(parts.2))”, asked at \(String(parts.1))")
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

extension Choices {
    /// The text above the options, from the line that asks on.
    public var question: String {
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false)
        let asking = ReplyTarget.asking(body)
        return lines[(lines.lastIndex { ReplyTarget.plain(String($0)) == asking } ?? 0)...].joined(separator: "\n")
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
        if let answer = recordedAnswer(to: question.id, in: later, records: records) { return .answered(answer) }
        if records.closed.contains(question.id) { return .closed }
        if let asked = question.timestamp, now.timeIntervalSince(asked) > Self.questionLifetime { return .expired }
        if let settled = settledByAgent[question.id] { return settled }
        if choices.isSuggestion, pending.contains(where: { !$0.isFailed }) || later.contains(where: { $0.speaker == .user }) { return .passed }
        return .open
    }

    /// Whether a question gets too old to answer after `start`, and no later than `end`.
    public func questionExpires(after start: Date, by end: Date) -> Bool {
        let asked = Set(questions.lazy.map(\.id))
        return messages.contains { message in
            guard let at = message.timestamp, asked.contains(message.id) else { return false }
            return start.timeIntervalSince(at) <= Self.questionLifetime && end.timeIntervalSince(at) > Self.questionLifetime
        }
    }

    // Only while the answer is on its way or arrived: a failed send, kept or dismissed,
    // leaves the question open so the lead can answer again.
    private func recordedAnswer(to id: String, in later: ArraySlice<ChatMessage>, records: QuestionRecords) -> String? {
        guard let recorded = records.answers[id],
              pending.contains(where: { !$0.isFailed && $0.text == recorded.sent })
                || later.contains(where: { $0.speaker == .user && $0.text == recorded.sent })
        else { return nil }
        return recorded.answer
    }

    /// The answer to a suggestion that only the transcript has, without a `PatrolFinding`.
    // Why not the user's next message: it is often about something else, and the suggestion
    // would leave the list though it was never answered.
    public func suggestionAnswer(to id: String, records: QuestionRecords = QuestionRecords()) -> String? {
        guard let at = messages.firstIndex(where: { $0.id == id }) else { return nil }
        let later = messages[(at + 1)...]
        for case let target? in later.lazy.map({ $0.speaker == .user ? ReplyTarget.parse($0.text) : nil }) where target.isAnswer(to: messages[at]) {
            return target.body
        }
        if let answer = recordedAnswer(to: id, in: later, records: records) { return answer }
        // Answers were not always recorded. A button's words right after the suggestion are one.
        guard let next = later.first(where: { $0.speaker == .user || $0.speaker == .agent }), next.speaker == .user,
              [Patrol.acceptReply, Patrol.declineReply].contains(next.text)
        else { return nil }
        return next.text
    }

    /// Takes in what a reply of the agent does to the questions before it. Gives the reply to show:
    /// without the lines that took a question back, save those in a code block.
    // Why not look past the last question for one still open: asking on from an answered
    // question would then fold an older one the user has not dealt with.
    // Why not work it out in questionState: it runs for every bubble on every redraw, and
    // would read all later replies each time. Why not keep it in questions.json: the
    // transcript says it, and is read again at launch.
    // Why not hide a line that finds no question too: the question it means may still wait, and
    // nothing else would say that the agent meant to take it back.
    mutating func settleQuestions(with reply: ChatMessage) -> ChatMessage {
        var used: Set<Int> = []
        for line in Withdrawal.lines(in: reply.text) {
            // Why not every reading: a question that quotes another one would take that back too.
            guard let quoted = line.readings.first(where: { questionIDs[$0] != nil }) else { continue }
            if !line.showsAsCode { used.insert(line.index) }
            for id in questionIDs[quoted] ?? [] { settledByAgent[id] = .withdrawn }
        }
        let reply = ChatMessage(id: reply.id, speaker: reply.speaker, text: Withdrawal.removing(used, from: reply.text), timestamp: reply.timestamp)
        guard let choices = Choices.parse(reply.text) else { return reply }
        if choices.continuesEarlier, let last = questions.last(where: { !$0.isSuggestion }), settledByAgent[last.id] == nil { settledByAgent[last.id] = .replaced }
        questions.append(AskedQuestion(id: reply.id, isSuggestion: choices.isSuggestion))
        for key in Set(Withdrawal.keys(of: ReplyTarget.asking(choices.body))) { questionIDs[key, default: []].append(reply.id) }
        return reply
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
