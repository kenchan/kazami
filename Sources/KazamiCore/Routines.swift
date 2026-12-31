import Foundation

/// A suggested routine Kazami can offer. The steps name kinds of tools, not particular skills,
/// so the runner matches them to whatever this machine has.
public struct RoutineTemplate: Equatable, Sendable, Identifiable {
    public let id: String
    public let titleJa: String
    public let titleEn: String
    public let summary: String
    /// The title and the summary as the user sees them. The other three go to the agents and into the files.
    public let name: LocalizedStringResource
    public let about: LocalizedStringResource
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
            name: "Morning briefing", about: "Schedule, deadlines and stuck work",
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
            name: "Evening wrap-up", about: "What you did today and what carries over",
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
            name: "Meeting prep", about: "Documents and past talks for a meeting",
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
            name: "Weekly review", about: "The week’s results and next week’s priorities",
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
            name: "Waiting-on-you reminders", about: "Finds replies and approvals that wait for you, and stuck agents (the waiting patrol)",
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
        readable().map(\.routine).sorted { $0.id < $1.id }
    }

    private func readable() -> [(file: URL, routine: Routine)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "md" }.sorted { $0.path < $1.path }
            .compactMap { file in (try? String(contentsOf: file, encoding: .utf8)).flatMap(Routine.parse).map { (file, $0) } }
    }

    public func isEnabled(_ id: String) -> Bool {
        if id == RoutineCatalog.waitingReminderID { return home.loadConfig().heartbeat.enabled }
        return routines().first { $0.id == id }?.enabled ?? false
    }

    /// Turns a routine on or off, creating its file from the catalog the first time; edits the user made are kept,
    /// and a file that cannot be read as a routine is not replaced.
    public func setEnabled(_ id: String, _ enabled: Bool) throws {
        if id == RoutineCatalog.waitingReminderID {
            var config = home.loadConfig()
            config.heartbeat.enabled = enabled
            try home.saveConfig(config)
            return
        }
        if var found = readable().first(where: { $0.routine.id == id }) {
            found.routine.enabled = enabled
            try found.routine.text.write(to: found.file, atomically: true, encoding: .utf8)
            return
        }
        if FileManager.default.fileExists(atPath: file(id).path) { throw HomeError.unreadableRoutine(file(id).path) }
        guard let template = RoutineCatalog.template(id) else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Routine(template: template, enabled: enabled).text.write(to: file(id), atomically: true, encoding: .utf8)
    }

}
