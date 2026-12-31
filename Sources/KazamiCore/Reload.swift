import Foundation

/// The two messages Kazami sends around "人格と記憶を読み直す" (/clear), so the agent at the
/// window keeps its thread: a request to write a handoff before the clear, and the handoff
/// with today's timeline right after it.
public enum ReloadPrompt {
    public static let marker = "[kazami 読み直し]"
    static let legacyMarker = "[wing 読み直し]"
    static let resumeHeading = "読み直す前の引き継ぎ"

    public static func handoffRequest(path: String, user: String = AgentConfig.defaultCallName) -> String {
        "\(marker) \(user)が「人格と記憶を読み直す」を押した。このあと Kazami が /clear を送り、会話は消える。読み直したあとの自分が続きから話せるように、\(path) に引き継ぎを上書きで書いて: 続いている話、動かしている子（名前・端末 ID・何を頼んだか）、\(user)の返事待ち、今日決めたこと。20行以内、1行1件。書いたら最後の発言は「引き継ぎを書いた」だけにする。"
    }

    public static func resume(handoff: String?, timeline: [String], user: String = AgentConfig.defaultCallName) -> String {
        var parts = ["\(marker) \(resumeHeading)。\(user)が「人格と記憶を読み直す」を押したので、Kazami が /clear した。読み直す前の自分が残した引き継ぎと、今日の journal の時刻つきの行を渡す。これを踏まえて続きから話す（返事は「読み直した」と、続いている話を1〜2行で）。"]
        if let handoff = handoff?.trimmingCharacters(in: .whitespacesAndNewlines), !handoff.isEmpty {
            parts.append("## 引き継ぎ\n\(handoff)")
        } else {
            parts.append("## 引き継ぎ\n（書かれなかった）")
        }
        if !timeline.isEmpty {
            parts.append("## 今日の journal（時刻つきの行の直近）\n\(timeline.joined(separator: "\n"))")
        }
        return parts.joined(separator: "\n\n")
    }

    public static func isPrompt(_ text: String) -> Bool {
        text.hasPrefix(marker) || text.hasPrefix(legacyMarker)
    }

    /// What the chat shows in place of a prompt Kazami sent.
    public static func note(for text: String) -> String {
        text.hasPrefix("\(marker) \(resumeHeading)") ? String(localized: "Reloaded, and passed on the handoff") : String(localized: "Asking the agent for a handoff before the reload")
    }

    /// The last `limit` lines of the journal that start with "- HH:MM", cut from the oldest
    /// until they fit in `maxCharacters`.
    // Why not the tail of the journal: most of it is the patrol agents' fixed-form records
    // under "## HH:MM 待ちの巡回"; the "- HH:MM" lines are what the window agent and Kazami
    // wrote about the lead's requests and answers.
    public static func timeline(fromJournal text: String, limit: Int = 15, maxCharacters: Int = 2500) -> [String] {
        var lines = Array(text.split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
            .filter(isTimelineLine)
            .suffix(limit))
        while !lines.isEmpty, lines.joined(separator: "\n").count > maxCharacters {
            lines.removeFirst()
        }
        return lines
    }

    static func isTimelineLine(_ line: String) -> Bool {
        let c = Array(line)
        guard c.count >= 7, c[0] == "-", c[1] == " ", c[4] == ":" else { return false }
        return [c[2], c[3], c[5], c[6]].allSatisfy(\.isASCII) && [c[2], c[3], c[5], c[6]].allSatisfy(\.isNumber)
    }
}

/// The steps of one reload: ask for a handoff, wait for it, /clear, wait for the new
/// session, then hand the handoff back.
public struct ReloadFlow: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case writingHandoff(since: Date)
        case clearing(since: Date)
    }

    public enum Action: Equatable, Sendable {
        case clear(handoffWritten: Bool)
        case resume
        case giveUp
    }

    public static let handoffTimeout: TimeInterval = 180
    public static let sessionTimeout: TimeInterval = 20
    public static let giveUpAfter: TimeInterval = 300

    public private(set) var phase: Phase
    let requestedAt: Date
    let sessionBefore: String?

    public init(requestedAt: Date, sessionBefore: String?) {
        self.requestedAt = requestedAt
        self.sessionBefore = sessionBefore
        phase = .writingHandoff(since: requestedAt)
    }

    /// Whether the handoff file was written for this reload.
    public func isFresh(handoffModified: Date?) -> Bool {
        (handoffModified ?? .distantPast) > requestedAt
    }

    /// Advances the flow. `nil` while waiting; the flow is over after `.resume` or `.giveUp`.
    // Why not wait for the handoff with no limit: this button is also how the lead recovers
    // an agent whose SessionStart hook never ran, so every wait ends in a clear.
    public mutating func step(now: Date, handoffModified: Date?, agentIdle: Bool, sessionID: String?) -> Action? {
        switch phase {
        case .writingHandoff(let since):
            let written = isFresh(handoffModified: handoffModified)
            guard written && agentIdle || now.timeIntervalSince(since) >= Self.handoffTimeout else { return nil }
            phase = .clearing(since: now)
            return .clear(handoffWritten: written)
        case .clearing(let since):
            let switched = sessionID != nil && sessionID != sessionBefore
            // Why not resume on a timeout while the agent is busy: a /clear sent mid-turn
            // waits in the queue, and the handoff would land in the old conversation.
            if agentIdle && (switched || now.timeIntervalSince(since) >= Self.sessionTimeout) { return .resume }
            return now.timeIntervalSince(since) >= Self.giveUpAfter ? .giveUp : nil
        }
    }
}
