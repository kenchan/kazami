import Foundation

public struct PendingSend: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case sending
        case queued
        case failed(String)
    }

    public let id: UUID
    public let text: String
    public var state: State

    public var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }
}

public struct Conversation: Sendable {
    /// One of the agent's has no text when all it did was take questions back.
    // Why not leave that one out: an answer to the question before it would then count as one to
    // the agent's last message, and would not say which question it is for.
    public private(set) var messages: [ChatMessage] = []
    /// The messages that have something to show.
    public var shownMessages: [ChatMessage] { messages.filter { $0.speaker != .agent || !$0.text.isEmpty } }
    public private(set) var pending: [PendingSend] = []
    public private(set) var findings: Set<String> = []
    public private(set) var lastUserMessageAt: Date?
    /// How many messages the user sent from Kazami.
    public private(set) var sent = 0
    /// Goes up when something comes in that the chat should show: an entry at its end, a
    /// suggestion not shown before, or what Kazami sends in its own time. The record of a message that waits in
    /// the chat is not one: it takes that message's place.
    public private(set) var arrived = 0
    var questions: [AskedQuestion] = []
    /// The questions a line that takes one back may mean, by `Withdrawal.keys`.
    // Why not look through `questions`: it would do so again for each such line at every launch.
    var questionIDs: [String: [String]] = [:]
    /// Questions the agent asked again or took back.
    var settledByAgent: [String: QuestionState] = [:]
    private var transcriptShown = false
    private var heartbeatTurn: [ChatMessage]?
    private var heartbeatPrompt: ChatMessage?

    public var heartbeatInProgress: Bool { heartbeatTurn != nil }

    public init() {}

    @discardableResult
    public mutating func addPending(_ text: String, byUser: Bool = true) -> UUID {
        let item = PendingSend(id: UUID(), text: text, state: .sending)
        pending.append(item)
        if byUser { sent += 1 } else { arrived += 1 }
        return item.id
    }

    public mutating func markFailed(_ id: UUID, reason: String) {
        guard let i = pending.firstIndex(where: { $0.id == id }) else { return }
        pending[i].state = .failed(reason)
    }

    /// Places a patrol finding among the transcript messages by time. A `fresh` one, which the
    /// user has not been shown, counts as an arrival wherever it goes.
    public mutating func addFinding(_ message: ChatMessage, fresh: Bool = false) {
        guard !contains(message.id) else { return }
        let index = place(message)
        if fresh || index == messages.count - 1 { arrived += 1 }
        findings.insert(message.id)
    }

    @discardableResult
    private mutating func place(_ finding: ChatMessage) -> Int {
        let index = index(after: finding.timestamp ?? Date())
        messages.insert(finding, at: index)
        return index
    }

    /// The index after the last message at or before `at`. A message with no time, or with a time
    /// earlier than a message before it, such as the note of a compaction, counts as being at the
    /// latest time before it. Local notes do not count for that latest time.
    private func index(after at: Date) -> Int {
        var latest = Date.distantPast
        var index = 0
        for (i, message) in messages.enumerated() {
            let time = max(message.timestamp ?? .distantPast, latest)
            if time <= at { index = i + 1 }
            // Why not count local notes too: one can be added at launch, before the transcript is read,
            // and is then later than all the messages after it.
            if !message.isLocalNote { latest = time }
        }
        return index
    }

    public mutating func addLocalNote(_ text: String, at date: Date = Date()) {
        add(ChatMessage(id: ChatMessage.localNotePrefix + UUID().uuidString, speaker: .note, text: text, timestamp: date))
    }

    public mutating func dismiss(_ id: UUID) {
        pending.removeAll { $0.id == id }
    }

    private mutating func add(_ message: ChatMessage) {
        messages.append(message)
        arrived += 1
    }

    /// Adds what the transcript has. Findings added before its first messages are placed again
    /// among them by time, which is not an arrival.
    @discardableResult
    public mutating func apply(_ entries: [TranscriptEntry]) -> [ChatMessage] {
        guard !transcriptShown else { return add(entries) }
        let early = messages.filter { findings.contains($0.id) }
        let count = messages.count
        let newFindings = add(entries)
        guard messages.count > count else { return newFindings }
        transcriptShown = true
        let ids = Set(early.map(\.id))
        messages.removeAll { ids.contains($0.id) }
        early.forEach { place($0) }
        return newFindings
    }

    private mutating func add(_ entries: [TranscriptEntry]) -> [ChatMessage] {
        var newFindings: [ChatMessage] = []
        for entry in entries {
            switch entry {
            case .queued(let text):
                if HeartbeatPrompt.isPrompt(text) || ReloadPrompt.isPrompt(text) { continue }
                if let i = matchingPending(text) {
                    pending[i].state = .queued
                } else {
                    pending.append(PendingSend(id: UUID(), text: text, state: .queued))
                    arrived += 1
                }
            case .scheduled(let message):
                heartbeatTurn = nil
                if let i = matchingPending(message.text) {
                    pending.remove(at: i)
                }
                if !contains(message.id) {
                    add(ChatMessage(id: message.id, speaker: .note, text: TranscriptDecoder.scheduledNote(for: message), timestamp: message.timestamp))
                }
            case .turnEnded:
                guard let turn = heartbeatTurn, let prompt = heartbeatPrompt else { continue }
                if let last = turn.last, !HeartbeatPrompt.isOK(last.text) {
                    if let finding = addFound(last) { newFindings.append(finding) }
                } else if HeartbeatPrompt.isManual(prompt.text) {
                    let id = prompt.id + "#done"
                    if !contains(id) {
                        add(ChatMessage(id: id, speaker: .note, text: String(localized: "Patrol done, nothing to report"), timestamp: prompt.timestamp))
                    }
                }
                heartbeatTurn = nil
            case .unreachable(let id, let at):
                let text = heartbeatInProgress
                    ? String(localized: "Could not reach Claude, so the patrol stopped here.")
                    : String(localized: "Could not reach Claude, so it stopped here. Check the connection, then send your message again.")
                if let last = heartbeatTurn?.last, !HeartbeatPrompt.isOK(last.text), let finding = addFound(last) { newFindings.append(finding) }
                heartbeatTurn = nil
                if !contains(id) { add(ChatMessage(id: id, speaker: .note, text: text, timestamp: at)) }
            case .command(let record):
                var message = record
                if matchingPending(record.text) == nil, let i = pendingCommand(recordedAs: record.text) {
                    message = ChatMessage(id: record.id, speaker: record.speaker, text: pending[i].text, timestamp: record.timestamp)
                }
                newFindings += add([.message(message)])
            case .message(let message):
                if message.speaker == .user, HeartbeatPrompt.isPrompt(message.text) {
                    heartbeatTurn = []
                    heartbeatPrompt = message
                    continue
                }
                if message.speaker == .user, ReloadPrompt.isPrompt(message.text) {
                    heartbeatTurn = nil
                    if !contains(message.id) {
                        add(ChatMessage(id: message.id, speaker: .note, text: ReloadPrompt.note(for: message.text), timestamp: message.timestamp))
                    }
                    continue
                }
                if message.speaker == .agent, heartbeatTurn != nil {
                    heartbeatTurn?.append(message)
                    continue
                }
                if message.speaker != .agent, message.speaker != .note { heartbeatTurn = nil }
                if message.speaker == .user, let t = message.timestamp, t > (lastUserMessageAt ?? .distantPast) {
                    lastUserMessageAt = t
                }
                let shown = message.speaker != .agent ? matchingPending(message.text) : nil
                if let shown { pending.remove(at: shown) }
                if !contains(message.id) {
                    let message = message.speaker == .agent ? settleQuestions(with: message) : message
                    if shown != nil || message.speaker == .agent && message.text.isEmpty { messages.append(message) } else { add(message) }
                }
            }
        }
        return newFindings
    }

    /// Shows what a patrol said last as its finding, or gives nil when the chat has it.
    private mutating func addFound(_ message: ChatMessage) -> ChatMessage? {
        guard !contains(message.id) else { return nil }
        add(message)
        findings.insert(message.id)
        return message
    }

    private func contains(_ id: String) -> Bool {
        messages.contains { $0.id == id }
    }

    private func matchingPending(_ text: String) -> Int? {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return pending.firstIndex {
            !$0.isFailed && $0.text.trimmingCharacters(in: .whitespacesAndNewlines) == key
        }
    }

    private func pendingCommand(recordedAs text: String) -> Int? {
        guard let record = SlashCommand.typed(text) else { return nil }
        return pending.firstIndex { !$0.isFailed && SlashCommand.typed($0.text)?.isRecorded(as: record) == true }
    }
}
