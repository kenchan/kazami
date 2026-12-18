public enum AgentMood: String, CaseIterable, Sendable {
    case idle
    case working
    case blocked
    case offline

    public init(state: String?, exited: Bool) {
        if exited {
            self = .offline
            return
        }
        switch state {
        case "working": self = .working
        case "blocked", "error": self = .blocked
        case "idle", "done": self = .idle
        default: self = .offline
        }
    }
}
