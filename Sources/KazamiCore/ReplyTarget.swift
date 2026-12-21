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

    /// The line of a question's body that asks it: the last one ending in a question mark,
    /// else the last line.
    public static func quote(_ body: String) -> String {
        let lines = body.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let line = lines.last { $0.hasSuffix("？") || $0.hasSuffix("?") } ?? lines.last ?? ""
        let plain = line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        guard plain.count > quoteLimit else { return plain }
        return String(plain.prefix(quoteLimit - 1)) + "…"
    }
}

/// Where an agent reply's 【選択肢】 stand.
public enum QuestionState: Equatable, Sendable {
    case open
    case answered(String)
    /// The lead pressed 「もういい」.
    case closed
    /// The agent asked again with the same options.
    case superseded
    /// Left a day without an answer; whatever it asked has likely moved on.
    case expired
}

extension Conversation {
    public static let questionLifetime: TimeInterval = 24 * 3600

    /// nil when the message offers no options.
    public func questionState(of question: ChatMessage, closed: Set<String> = [], now: Date = Date()) -> QuestionState? {
        guard question.speaker == .agent, let choices = Choices.parse(question.text),
              let at = messages.firstIndex(where: { $0.id == question.id })
        else { return nil }
        let later = messages[(at + 1)...]
        if let reply = later.lazy.compactMap({ $0.speaker == .user ? ReplyTarget.parse($0.text) : nil }).first(where: { $0.isAnswer(to: question) }) {
            return .answered(reply.body)
        }
        if let next = later.first(where: { $0.speaker != .note }), next.speaker == .user, ReplyTarget.parse(next.text) == nil {
            return .answered(next.text)
        }
        if closed.contains(question.id) { return .closed }
        if later.contains(where: { $0.speaker == .agent && Choices.parse($0.text)?.options == choices.options }) {
            return .superseded
        }
        if let asked = question.timestamp, now.timeIntervalSince(asked) > Self.questionLifetime { return .expired }
        return .open
    }
}

/// The questions the lead closed with 「もういい」, kept so they stay closed after a restart.
public struct ClosedQuestionStore: Sendable {
    public let home: AgentHome

    public init(home: AgentHome) {
        self.home = home
    }

    var url: URL { home.url.appendingPathComponent(".kazami/questions-closed.json") }

    public func load() -> Set<String> {
        guard let data = try? Data(contentsOf: url), let ids = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(ids)
    }

    public func close(_ id: String) throws {
        let ids = load().union([id]).sorted()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(ids).write(to: url, options: .atomic)
    }
}
