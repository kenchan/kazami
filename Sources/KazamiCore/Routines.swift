import Foundation

/// A suggested routine Kazami can offer. The steps name kinds of tools, not particular skills,
/// so the runner matches them to whatever this machine has.
public struct RoutineTemplate: Equatable, Sendable, Identifiable {
    public let id: String
    public let titleJa: String
    public let titleEn: String
    public let summary: String
    public let schedule: String
    public let steps: String
    /// Built into Kazami already (the actions patrol); enabling it turns the heartbeat on.
    public let builtIn: Bool

    public var title: String {
        Locale.preferredLanguages.first?.hasPrefix("ja") == false ? titleEn : titleJa
    }
}

public enum RoutineCatalog {
    public static let waitingReminderID = "waiting-reminder"

    public static let all: [RoutineTemplate] = [
        RoutineTemplate(
            id: "morning-briefing", titleJa: "朝のブリーフィング", titleEn: "Morning briefing",
            summary: "今日の予定・期限・止まっているものを朝にまとめる",
            schedule: "weekdays 09:00",
            steps: """
            Give the user a short start-of-day briefing.
            1. Today's schedule: if a calendar tool (an MCP server or connector for a calendar) is available, list today's meetings with times. If none is available, say so in one line.
            2. Deadlines: look for due dates mentioned in recent sessions (Claude Code, Codex and other agent CLIs whose history exists on this machine), memory/ and journal/ of this home.
            3. Stalled work: agents that are blocked or waiting for the user (`hc ls --table`), and sessions that ended on a question to the user.
            Reply with at most 8 lines: meetings, deadlines, stalled items, then at most one suggestion for the first thing to do.
            """,
            builtIn: false),
        RoutineTemplate(
            id: "evening-wrapup", titleJa: "夕方のまとめ", titleEn: "Evening wrap-up",
            summary: "今日やったことと、明日に持ち越すものを夕方にまとめる",
            schedule: "weekdays 18:00",
            steps: """
            Give the user a short end-of-day wrap-up.
            1. What the user worked on today: read today's prompts the user typed in the session histories that exist on this machine (Claude Code, Codex and other agent CLIs), and today's journal/.
            2. What is left open: unfinished threads, questions still waiting for an answer, agents still running or blocked.
            3. Tomorrow: if a calendar tool is available, tomorrow's first meetings.
            Reply with at most 8 lines: done today, carried over, tomorrow, and at most one suggestion for what to queue for tomorrow.
            """,
            builtIn: false),
        RoutineTemplate(
            id: "meeting-prep", titleJa: "会議の前の準備", titleEn: "Meeting prep",
            summary: "会議が近づいたら、資料や関連する話をそろえる",
            schedule: "every 30m 08:30-18:30",
            steps: """
            Prepare the user for their next meeting.
            1. If no calendar tool is available, reply HEARTBEAT_OK.
            2. Find a meeting that starts within the next 45 minutes. If there is none, or journal/ already has prep for it today, reply HEARTBEAT_OK.
            3. Gather what helps: the event's description and attachments, related documents or threads you can read with the tools available (docs, chat, mail search), and earlier sessions or memory/ that mention its topic or attendees.
            Reply with at most 8 lines: the meeting, the key points to know, open questions, and links. Record in journal/ that this meeting was prepared.
            """,
            builtIn: false),
        RoutineTemplate(
            id: "weekly-review", titleJa: "週次の振り返り", titleEn: "Weekly review",
            summary: "1週間の成果・止まったこと・来週の優先を週末にまとめる",
            schedule: "fri 17:00",
            steps: """
            Give the user a weekly review.
            1. This week's work: the prompts the user typed over the last 7 days in the session histories on this machine, and journal/ of the week.
            2. Done, stalled, and recurring: what was finished, what stopped and why, and work the user repeated by hand.
            3. Next week: if a calendar tool is available, notable meetings next week.
            Reply with at most 10 lines, ending with at most one suggestion for next week's priority.
            """,
            builtIn: false),
        RoutineTemplate(
            id: waitingReminderID, titleJa: "判断待ちのリマインド", titleEn: "Waiting-on-you reminders",
            summary: "返事待ち・承認待ち・止まっているエージェントを拾う（待ちの巡回）",
            schedule: "builtin",
            steps: "Kazami's actions patrol (PATROL-ACTIONS.md) does this; there is no separate routine file.",
            builtIn: true),
    ]

    public static func template(_ id: String) -> RoutineTemplate? {
        all.first { $0.id == id }
    }
}

/// A routine as defined in routines/<id>.md: front matter, then the steps.
public struct Routine: Equatable, Sendable, Identifiable {
    public let id: String
    public var title: String
    public var schedule: String
    public var enabled: Bool
    public var steps: String

    public init(id: String, title: String, schedule: String, enabled: Bool, steps: String) {
        self.id = id
        self.title = title
        self.schedule = schedule
        self.enabled = enabled
        self.steps = steps
    }

    public init(template: RoutineTemplate, enabled: Bool) {
        self.init(id: template.id, title: template.title, schedule: template.schedule, enabled: enabled, steps: template.steps)
    }

    public var text: String {
        "---\nid: \(id)\ntitle: \(title)\nschedule: \(schedule)\nenabled: \(enabled)\n---\n\(steps.trimmingCharacters(in: .whitespacesAndNewlines))\n"
    }

    public static func parse(_ text: String) -> Routine? {
        let lines = text.components(separatedBy: "\n")
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else { return nil }
        var fields: [String: String] = [:]
        for line in lines[1..<end] {
            guard let colon = line.firstIndex(of: ":") else { continue }
            fields[line[..<colon].trimmingCharacters(in: .whitespaces)] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard let id = fields["id"], let schedule = fields["schedule"] else { return nil }
        return Routine(id: id, title: fields["title"] ?? id, schedule: schedule, enabled: fields["enabled"] == "true",
                       steps: lines[(end + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

public struct RoutineStore: Sendable {
    public let home: AgentHome

    public init(home: AgentHome) {
        self.home = home
    }

    var directory: URL { home.url.appendingPathComponent("routines") }

    public func file(_ id: String) -> URL { directory.appendingPathComponent("\(id).md") }

    public func routines() -> [Routine] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "md" }
            .compactMap { (try? String(contentsOf: $0, encoding: .utf8)).flatMap(Routine.parse) }
            .sorted { $0.id < $1.id }
    }

    public func isEnabled(_ id: String) -> Bool {
        if id == RoutineCatalog.waitingReminderID { return home.loadConfig().heartbeat.enabled }
        return routines().first { $0.id == id }?.enabled ?? false
    }

    /// Turns a routine on or off, creating its file from the catalog the first time; edits the user made are kept.
    public func setEnabled(_ id: String, _ enabled: Bool) throws {
        if id == RoutineCatalog.waitingReminderID {
            var config = home.loadConfig()
            config.heartbeat.enabled = enabled
            try home.saveConfig(config)
            return
        }
        var routine = routines().first { $0.id == id }
        if routine == nil, let template = RoutineCatalog.template(id) { routine = Routine(template: template, enabled: enabled) }
        guard var routine else { return }
        routine.enabled = enabled
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try routine.text.write(to: file(id), atomically: true, encoding: .utf8)
    }

    /// Enabled routines whose latest slot has come and not yet run; a slot older than the grace is skipped.
    public func due(now: Date, lastRuns: [String: Date], since: Date, calendar: Calendar = .current) -> [(Routine, Date)] {
        routines().filter(\.enabled).compactMap { r in
            guard let slot = Schedule.lastSlot(of: r.schedule, before: now, calendar: calendar),
                  slot > (lastRuns[r.id] ?? since), now.timeIntervalSince(slot) < 2 * 3600
            else { return nil }
            return (r, slot)
        }
    }
}

public enum RoutinePrompt {
    public static let routineMarker = "[kazami routine]"
    public static let briefingMarker = "[kazami briefing]"
    public static let routinesLine = "ROUTINES:"

    static func stamp(_ now: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "yyyy-MM-dd(E) HH:mm"
        return f.string(from: now)
    }

    static func day(_ now: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: now)
    }

    static let rules = "読むだけで済ませる: ファイルを読む、`hc ls`・`hc read`、MCP やコネクタで予定・文書・メッセージを読むのはよい。送信・投稿・作成・変更・削除はしない（このホームの journal/ と memory/ への書き込みだけは可）。返事は CLAUDE.md・soul.md の言葉で書く。"

    public static func routine(_ r: Routine, now: Date, user: String = AgentConfig.defaultCallName) -> String {
        "\(routineMarker) \(r.title) \(stamp(now))。あなたはルーチン「\(r.title)」を1回実行するために kazami アプリが起動したエージェントで、最後の発言だけが Kazami の吹き出しで\(user)に届く。routines/\(r.id).md の手順を行い、journal/\(day(now)).md に「## HH:MM \(r.title)」の見出しで見たことを数行書いてから答える。\(rules)手順に使える道具が無い項目は、そう一言書いて飛ばす。伝えることが無ければ、最後の発言は \(HeartbeatPrompt.okToken) だけにする。提案は最大1つで、「やって」と言われたら窓口のエージェント（kazami-agent）が何をするかを書く。"
    }

    public static func briefing(now: Date, user: String = AgentConfig.defaultCallName, catalog: [RoutineTemplate] = RoutineCatalog.all) -> String {
        let list = catalog.map { "- \($0.id): \($0.title) — \($0.summary)" }.joined(separator: "\n")
        return """
        \(briefingMarker) \(stamp(now))。あなたはこのホームの kazami（CLAUDE.md・soul.md の人格）で、\(user)と初めて会う。kazami アプリが初回のブリーフィングのために起動したエージェントで、最後の発言だけが Kazami の吹き出しで\(user)に届く。
        1. この環境をざっと見る: 使えるスキル（`~/.claude/skills/*/SKILL.md` と `~/.claude/plugins/cache/*/*/*/skills/*/SKILL.md` の先頭）、MCP サーバーとツール（ツール一覧と `claude mcp list`）、最近1週間のセッションの傾向（Claude Code の `~/.claude/history.jsonl`、ほかのエージェント CLI の履歴があればそれも。\(user)が打った発言だけ）、`hc ls --table`
        2. 次の定番ルーチンから、この環境と\(user)の仕事に合うものを3〜5個選ぶ。それぞれ、この環境のどの道具で中身を合わせるかを一言添える:
        \(list)
        3. journal/\(day(now)).md に「## HH:MM 初回のブリーフィング」の見出しで、見たことを数行書く
        最後の発言は、短い自己紹介（2行）→ 環境で気づいたこと（3行まで）→ おすすめのルーチンを1行ずつ（理由つき）→ 「どれを有効にする？」の順に書き、最後の行は必ず `\(routinesLine) <id>, <id>, ...`（選んだ id をカンマ区切り）にする。\(rules)
        """
    }

    /// Splits a briefing reply into the text to show and the routine ids it recommends.
    public static func parseBriefing(_ text: String, catalog: [RoutineTemplate] = RoutineCatalog.all) -> (text: String, routines: [String]) {
        var lines = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        guard let i = lines.lastIndex(where: { $0.trimmingCharacters(in: CharacterSet(charactersIn: " `")).hasPrefix(routinesLine) }) else {
            return (text, [])
        }
        let line = lines.remove(at: i).trimmingCharacters(in: CharacterSet(charactersIn: " `"))
        let ids = line.dropFirst(routinesLine.count).split(separator: ",")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " `")) }
            .filter { id in catalog.contains { $0.id == id } }
        return (lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), ids)
    }
}
