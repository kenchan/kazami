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
    public private(set) var messages: [ChatMessage] = []
    public private(set) var pending: [PendingSend] = []
    public private(set) var findings: Set<String> = []
    public private(set) var lastUserMessageAt: Date?
    private var heartbeatTurn: [ChatMessage]?
    private var heartbeatPrompt: ChatMessage?

    public var heartbeatInProgress: Bool { heartbeatTurn != nil }

    public init() {}

    @discardableResult
    public mutating func addPending(_ text: String) -> UUID {
        let item = PendingSend(id: UUID(), text: text, state: .sending)
        pending.append(item)
        return item.id
    }

    public mutating func markFailed(_ id: UUID, reason: String) {
        guard let i = pending.firstIndex(where: { $0.id == id }) else { return }
        pending[i].state = .failed(reason)
    }

    /// Places a patrol finding among the transcript messages by time.
    public mutating func addFinding(_ message: ChatMessage) {
        guard !contains(message.id) else { return }
        let at = message.timestamp ?? Date()
        let index = messages.lastIndex { ($0.timestamp ?? .distantPast) <= at }.map { $0 + 1 } ?? 0
        messages.insert(message, at: index)
        findings.insert(message.id)
    }

    public mutating func addLocalNote(_ text: String, at date: Date = Date()) {
        messages.append(ChatMessage(id: ChatMessage.localNotePrefix + UUID().uuidString, speaker: .note, text: text, timestamp: date))
    }

    public mutating func dismiss(_ id: UUID) {
        pending.removeAll { $0.id == id }
    }

    @discardableResult
    public mutating func apply(_ entries: [TranscriptEntry]) -> [ChatMessage] {
        var newFindings: [ChatMessage] = []
        for entry in entries {
            switch entry {
            case .queued(let text):
                if HeartbeatPrompt.isPrompt(text) || ReloadPrompt.isPrompt(text) { continue }
                if let i = matchingPending(text) {
                    pending[i].state = .queued
                } else {
                    pending.append(PendingSend(id: UUID(), text: text, state: .queued))
                }
            case .scheduled(let message):
                heartbeatTurn = nil
                if let i = matchingPending(message.text) {
                    pending.remove(at: i)
                }
                if !contains(message.id) {
                    messages.append(ChatMessage(id: message.id, speaker: .note, text: TranscriptDecoder.scheduledNote(for: message), timestamp: message.timestamp))
                }
            case .turnEnded:
                guard let turn = heartbeatTurn, let prompt = heartbeatPrompt else { continue }
                if let last = turn.last, !HeartbeatPrompt.isOK(last.text) {
                    if !contains(last.id) {
                        messages.append(last)
                        findings.insert(last.id)
                        newFindings.append(last)
                    }
                } else if HeartbeatPrompt.isManual(prompt.text) {
                    let id = prompt.id + "#done"
                    if !contains(id) {
                        messages.append(ChatMessage(id: id, speaker: .note, text: "見回り完了・特になし", timestamp: prompt.timestamp))
                    }
                }
                heartbeatTurn = nil
            case .command(let record):
                var message = record
                if matchingPending(record.text) == nil, let i = pendingCommand(recordedAs: record.text) {
                    message = ChatMessage(id: record.id, speaker: record.speaker, text: pending[i].text, timestamp: record.timestamp)
                }
                newFindings += apply([.message(message)])
            case .message(let message):
                if message.speaker == .user, HeartbeatPrompt.isPrompt(message.text) {
                    heartbeatTurn = []
                    heartbeatPrompt = message
                    continue
                }
                if message.speaker == .user, ReloadPrompt.isPrompt(message.text) {
                    heartbeatTurn = nil
                    if !contains(message.id) {
                        messages.append(ChatMessage(id: message.id, speaker: .note, text: ReloadPrompt.note(for: message.text), timestamp: message.timestamp))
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
                if message.speaker != .agent, let i = matchingPending(message.text) {
                    pending.remove(at: i)
                }
                if !contains(message.id) {
                    messages.append(message)
                }
            }
        }
        return newFindings
    }

    public func replyAfter(_ id: String) -> String? {
        guard let i = messages.firstIndex(where: { $0.id == id }) else { return nil }
        return messages[(i + 1)...].first { $0.speaker == .user }?.text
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
