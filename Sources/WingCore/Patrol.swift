import Foundation

/// One heartbeat's suggestion, kept by Wing so it survives restarts and can be answered.
public struct PatrolFinding: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let at: Date
    public let reasons: [String]
    public let text: String
    public var answer: String?

    public init(id: String, at: Date, reasons: [String], text: String, answer: String? = nil) {
        self.id = id
        self.at = at
        self.reasons = reasons
        self.text = text
        self.answer = answer
    }

    public var message: ChatMessage {
        ChatMessage(id: "patrol-\(id)", speaker: .note, text: text, timestamp: at)
    }
}

public enum PatrolOutcome: Equatable, Sendable {
    case ok
    case finding(String)
}

public enum Patrol {
    public static let terminalName = "wing-patrol"
    public static let acceptReply = "やって"
    public static let declineReply = "今はいい"

    /// The outcome of a patrol whose single turn has ended: its last reply, unless that is HEARTBEAT_OK.
    public static func outcome(of entries: [TranscriptEntry]) -> PatrolOutcome? {
        guard entries.contains(.turnEnded) else { return nil }
        let last = entries.compactMap { entry -> ChatMessage? in
            if case .message(let m) = entry, m.speaker == .agent { return m }
            return nil
        }.last
        guard let last, !HeartbeatPrompt.isOK(last.text) else { return .ok }
        return .finding(last.text)
    }

    public static func launchArguments(home: AgentHome, prompt: String) -> [String] {
        let path = home.url.standardizedFileURL.path
        return ["run", "--bg", "--json", "--no-parent", "--name", terminalName, "--label", "wing.patrol=\(path)",
                "--cwd", path, "--"] + home.loadConfig().agentCommand + [prompt]
    }

    public static func acceptMessage(_ finding: PatrolFinding) -> String {
        "[見回りの提案] 見回り（\(terminalName)）の提案に、リードが「\(acceptReply)」と答えた。実行して。\n\n\(finding.text)"
    }

    public static func journalLine(_ finding: PatrolFinding, answer: String, at date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        let summary = finding.text.split(separator: "\n").first.map(String.init) ?? finding.text
        return "- \(f.string(from: date)) リードの返事: \(answer)（\(f.string(from: finding.at)) の提案「\(summary)」）"
            + (answer == declineReply ? " → 却下。同じ提案を繰り返さない" : "")
    }
}

extension Patrol {
    /// Runs one patrol in its own hc terminal and reads its answer from that terminal's
    /// own session record, so nothing of it reaches wing-agent's conversation.
    public static func run(client: HCClient, home: AgentHome, prompt: String) async -> (outcome: PatrolOutcome?, problem: String?) {
        let path = home.url.standardizedFileURL.path
        for leftover in (try? await client.listTerminals()) ?? [] where leftover.name == terminalName && leftover.cwd == path {
            await client.remove(leftover.address)
        }
        let address: String
        do {
            address = try await client.launch(Patrol.launchArguments(home: home, prompt: prompt))
        } catch {
            return (nil, "見回りのエージェントを起動できません: \(error.localizedDescription)")
        }
        defer {
            Task { await client.remove(address) }
            try? FileManager.default.removeItem(at: home.sessionFileURL(terminal: address))
        }
        var tail: TranscriptTail?
        var entries: [TranscriptEntry] = []
        let deadline = Date().addingTimeInterval(15 * 60)
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if tail == nil, let hook = home.loadHookSession(terminal: address) {
                tail = TranscriptTail(url: URL(fileURLWithPath: hook.transcriptPath))
            }
            entries += tail?.poll() ?? []
            if let outcome = Patrol.outcome(of: entries) { return (outcome, nil) }
            guard let detail = try? await client.detail(address) else { return (nil, "見回りのエージェントが途中で終了しました") }
            if detail.state != "live" { return (nil, "見回りのエージェントが途中で終了しました") }
            if detail.status?.state == "blocked" {
                return (nil, "見回りのエージェントが確認待ちで止まったので終了しました（\(detail.status?.msg ?? "")）")
            }
        }
        return (nil, "見回りが 15 分で終わらなかったので終了しました")
    }
}

public struct PatrolStore: Sendable {
    public let home: AgentHome

    public init(home: AgentHome) {
        self.home = home
    }

    var directory: URL { home.url.appendingPathComponent(".wing/patrol") }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    public static func id(for date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: date)
    }

    public func save(_ finding: PatrolFinding) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Self.encoder.encode(finding).write(to: directory.appendingPathComponent("\(finding.id).json"), options: .atomic)
    }

    public func findings(since: Date) -> [PatrolFinding] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { (try? Data(contentsOf: $0)).flatMap { try? Self.decoder.decode(PatrolFinding.self, from: $0) } }
            .filter { $0.at >= since }
            .sorted { $0.at < $1.at }
    }
}

extension AgentHome {
    public func appendJournal(_ line: String, at date: Date) throws {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        let dir = url.appendingPathComponent("journal")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("\(f.string(from: date)).md")
        let existing = (try? String(contentsOf: file, encoding: .utf8)) ?? "# \(f.string(from: date))\n"
        try (existing + (existing.hasSuffix("\n") ? "" : "\n") + line + "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}
