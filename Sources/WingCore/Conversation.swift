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

    public mutating func dismiss(_ id: UUID) {
        pending.removeAll { $0.id == id }
    }

    public mutating func apply(_ entries: [TranscriptEntry]) {
        for entry in entries {
            switch entry {
            case .queued(let text):
                if let i = matchingPending(text) {
                    pending[i].state = .queued
                } else {
                    pending.append(PendingSend(id: UUID(), text: text, state: .queued))
                }
            case .message(let message):
                if message.speaker != .agent, message.speaker != .note, let i = matchingPending(message.text) {
                    pending.remove(at: i)
                }
                if !messages.contains(where: { $0.id == message.id }) {
                    messages.append(message)
                }
            }
        }
    }

    private func matchingPending(_ text: String) -> Int? {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return pending.firstIndex {
            !$0.isFailed && $0.text.trimmingCharacters(in: .whitespacesAndNewlines) == key
        }
    }
}

public struct Persona: Codable, Equatable, Sendable {
    public var name: String?
    public var avatar: String?
    public var userName: String?

    public init(name: String? = nil, avatar: String? = nil, userName: String? = nil) {
        self.name = name
        self.avatar = avatar
        self.userName = userName
    }

    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/wing/persona.json")
    }

    public static func load(from url: URL = defaultURL) -> Persona {
        guard let data = try? Data(contentsOf: url),
              let persona = try? JSONDecoder().decode(Persona.self, from: data)
        else { return Persona() }
        return persona
    }
}
