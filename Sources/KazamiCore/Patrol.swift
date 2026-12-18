import Foundation

public enum PatrolKind: String, Codable, CaseIterable, Sendable {
    /// Things waiting on the lead: replies, approvals, blocked or stalled agents.
    case actions
    /// Ways to make the lead's own work lighter: skills, MCP, scheduled runs.
    case improve

    public var title: String { self == .actions ? "待ちの巡回" : "効率化の巡回" }
    public var procedureFile: String { self == .actions ? "PATROL-ACTIONS.md" : "PATROL-IMPROVE.md" }
    public var logPath: String { "patrol-log/\(rawValue).md" }
    public var terminalName: String { "\(Patrol.terminalPrefix)-\(rawValue)" }
    public var timeLimit: TimeInterval { self == .actions ? 15 * 60 : 25 * 60 }
}

/// One run Kazami hands to a short-lived agent: a patrol, a routine, or the first briefing.
public struct PatrolJob: Hashable, Sendable {
    public let key: String
    public let title: String
    public let terminalName: String
    public let timeLimit: TimeInterval
    public let logPath: String
    public let kind: PatrolKind?

    public static func patrol(_ kind: PatrolKind) -> PatrolJob {
        PatrolJob(key: kind.rawValue, title: kind.title, terminalName: kind.terminalName, timeLimit: kind.timeLimit,
                  logPath: kind.logPath, kind: kind)
    }

    public static func routine(_ r: Routine) -> PatrolJob {
        PatrolJob(key: "routine:\(r.id)", title: r.title, terminalName: "\(Patrol.terminalPrefix)-r-\(r.id)", timeLimit: 20 * 60,
                  logPath: "patrol-log/routines.md", kind: nil)
    }

    public static let briefing = PatrolJob(key: "briefing", title: "初回のブリーフィング", terminalName: "\(Patrol.terminalPrefix)-briefing",
                                           timeLimit: 20 * 60, logPath: "patrol-log/routines.md", kind: nil)
}

/// One heartbeat's suggestion, kept by Kazami so it survives restarts and can be answered.
public struct PatrolFinding: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let kind: PatrolKind
    public let at: Date
    public let reasons: [String]
    public let text: String
    public var answer: String?
    /// Set for routines and the briefing, whose bubbles are not a patrol kind.
    public var title: String?
    public var logPath: String?
    /// Routine ids the first briefing recommends.
    public var routines: [String]?

    public init(id: String, kind: PatrolKind = .actions, at: Date, reasons: [String], text: String, answer: String? = nil,
                job: PatrolJob? = nil, routines: [String]? = nil) {
        self.id = id
        if let job, job.kind == nil {
            title = job.title
            logPath = job.logPath
        }
        self.routines = routines
        self.kind = kind
        self.at = at
        self.reasons = reasons
        self.text = text
        self.answer = answer
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decodeIfPresent(PatrolKind.self, forKey: .kind) ?? .actions
        at = try c.decode(Date.self, forKey: .at)
        reasons = try c.decode([String].self, forKey: .reasons)
        text = try c.decode(String.self, forKey: .text)
        answer = try c.decodeIfPresent(String.self, forKey: .answer)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        logPath = try c.decodeIfPresent(String.self, forKey: .logPath)
        routines = try c.decodeIfPresent([String].self, forKey: .routines)
    }

    public var displayTitle: String { title ?? kind.title }
    public var log: String { logPath ?? kind.logPath }
    public var isBriefing: Bool { routines != nil }

    public var message: ChatMessage {
        ChatMessage(id: "patrol-\(id)", speaker: .note, text: text, timestamp: at)
    }
}

public enum PatrolOutcome: Equatable, Sendable {
    case ok
    case finding(String)
}

public enum Patrol {
    public static let terminalPrefix = "kazami-patrol"
    /// Names and labels of Kazami's own terminals, including those started before the rename.
    static let terminalPrefixes = [terminalPrefix, "wing-patrol"]
    static let labelPrefixes = ["kazami.", "wing."]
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

    public static func launchArguments(kind: PatrolKind, home: AgentHome, prompt: String) -> [String] {
        launchArguments(job: .patrol(kind), home: home, prompt: prompt)
    }

    public static func launchArguments(job: PatrolJob, home: AgentHome, prompt: String) -> [String] {
        let path = home.url.standardizedFileURL.path
        return ["run", "--bg", "--json", "--no-parent", "--name", job.terminalName, "--label", "kazami.patrol=\(path)",
                "--cwd", path, "--"] + home.loadConfig().agentCommand + [prompt]
    }

    static let acceptMarker = "[見回りの提案]"

    public static func isAcceptMessage(_ text: String) -> Bool {
        text.hasPrefix(acceptMarker)
    }

    public static func acceptMessage(_ finding: PatrolFinding, user: String = AgentConfig.defaultCallName) -> String {
        "\(acceptMarker) \(finding.displayTitle)の提案に、\(user)が「\(acceptReply)」と答えた。実行して。\n\n\(finding.text)"
    }

    /// A reply the user wrote instead of pressing a button; it always goes to the agent.
    public static func replyMessage(_ finding: PatrolFinding, reply: String, user: String = AgentConfig.defaultCallName) -> String {
        "\(acceptMarker) \(finding.displayTitle)の提案に、\(user)の返事: \(reply)\n\n\(finding.text)"
    }

    private static func summary(_ finding: PatrolFinding) -> String {
        finding.text.split(separator: "\n").first.map(String.init) ?? finding.text
    }

    public static func journalLine(_ finding: PatrolFinding, answer: String, at date: Date, user: String = AgentConfig.defaultCallName) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return "- \(f.string(from: date)) \(user)の返事（\(finding.displayTitle)）: \(answer)（\(f.string(from: finding.at)) の提案「\(summary(finding))」）"
            + (answer == declineReply ? " → 却下。同じ提案を繰り返さない" : "")
    }

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    public static func logLine(suggested finding: PatrolFinding) -> String {
        "- \(stamp.string(from: finding.at)) 提案（\(finding.reasons.joined(separator: " / "))）: "
            + finding.text.split(separator: "\n").joined(separator: " ")
    }

    public static func logLine(answered finding: PatrolFinding, answer: String, at date: Date) -> String {
        "- \(stamp.string(from: date)) 返事「\(answer)」: \(stamp.string(from: finding.at)) の提案「\(summary(finding))」"
            + (answer == declineReply ? " → 却下。同じ提案を繰り返さない" : "")
    }
}

extension Patrol {
    /// Runs one patrol in its own hc terminal and reads its answer from that terminal's
    /// own session record, so nothing of it reaches kazami-agent's conversation.
    public static func run(kind: PatrolKind, client: HCClient, home: AgentHome, prompt: String) async -> (outcome: PatrolOutcome?, problem: String?) {
        await run(job: .patrol(kind), client: client, home: home, prompt: prompt)
    }

    public static func run(job: PatrolJob, client: HCClient, home: AgentHome, prompt: String) async -> (outcome: PatrolOutcome?, problem: String?) {
        let path = home.url.standardizedFileURL.path
        for leftover in (try? await client.listTerminals()) ?? [] where leftover.name == job.terminalName && leftover.cwd == path {
            await client.remove(leftover.address)
        }
        let address: String
        do {
            address = try await client.launch(Patrol.launchArguments(job: job, home: home, prompt: prompt))
        } catch {
            return (nil, "見回りのエージェントを起動できません: \(error.localizedDescription)")
        }
        defer {
            Task { await client.remove(address) }
            try? FileManager.default.removeItem(at: home.sessionFileURL(terminal: address))
        }
        var tail: TranscriptTail?
        var entries: [TranscriptEntry] = []
        let deadline = Date().addingTimeInterval(job.timeLimit)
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
        return (nil, "\(Int(job.timeLimit / 60)) 分で終わらなかったので終了しました")
    }
}

public struct PatrolStore: Sendable {
    public let home: AgentHome

    public init(home: AgentHome) {
        self.home = home
    }

    var directory: URL { home.url.appendingPathComponent(".kazami/patrol") }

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
    public func appendPatrolLog(_ line: String, kind: PatrolKind) throws {
        try appendPatrolLog(line, path: kind.logPath, title: kind.title)
    }

    public func appendPatrolLog(_ line: String, path: String, title: String) throws {
        let file = url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let existing = (try? String(contentsOf: file, encoding: .utf8)) ?? "# \(title)の提案とユーザーの返事（Kazami が書く）\n"
        try (existing + (existing.hasSuffix("\n") ? "" : "\n") + line + "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    public func journalURL(for date: Date) -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return url.appendingPathComponent("journal/\(f.string(from: date)).md")
    }

    public func appendJournal(_ line: String, at date: Date) throws {
        let file = journalURL(for: date)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let existing = (try? String(contentsOf: file, encoding: .utf8)) ?? "# \(file.deletingPathExtension().lastPathComponent)\n"
        try (existing + (existing.hasSuffix("\n") ? "" : "\n") + line + "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}
