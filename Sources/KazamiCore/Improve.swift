import Foundation

public enum ImproveTrigger: String, Codable, CaseIterable, Sendable {
    case times, idle, endOfDay, sessionCount, catalogChange, weekly
}

/// How far back an efficiency patrol reads sessions.
public enum ImproveScope: String, CaseIterable, Sendable {
    case yesterday, today, week

    public var reason: String {
        switch self {
        case .yesterday: return "昨日の分"
        case .today: return "今日の分"
        case .week: return ImprovePolicy.weeklyReason
        }
    }

    var instruction: String {
        switch self {
        case .yesterday: return "今回の材料は昨日（前の日の 0:00〜24:00）のセッションに限る。"
        case .today: return "今回の材料は今日（0:00 から今まで）のセッションに限る。"
        case .week: return "今回は週1回の深い振り返りなので、材料の範囲を直近1週間に広げる。"
        }
    }

    /// The scope a set of trigger reasons asks for, if any.
    public static func of(_ reasons: [String]) -> ImproveScope? {
        allCases.first { scope in reasons.contains { $0.contains(scope.reason) } }
    }
}

/// When the efficiency patrol runs. Every trigger counts toward `maxPerDay` and `minGapHours`.
public struct ImproveSettings: Codable, Equatable, Sendable {
    public var triggers: [ImproveTrigger]
    public var times: [String]
    public var idleMinutes: Double
    public var endOfDay: String
    public var sessionCount: Int
    public var weekly: String
    public var maxPerDay: Int
    public var minGapHours: Double

    /// Each entry is "HH:MM" with an optional scope, e.g. "11:30 yesterday".
    public init(triggers: [ImproveTrigger] = [.times], times: [String] = ["11:30 yesterday", "18:30 today"],
                idleMinutes: Double = 30, endOfDay: String = "18:30", sessionCount: Int = 20, weekly: String = "fri 16:00",
                maxPerDay: Int = 2, minGapHours: Double = 3) {
        self.triggers = triggers
        self.times = times
        self.idleMinutes = idleMinutes
        self.endOfDay = endOfDay
        self.sessionCount = sessionCount
        self.weekly = weekly
        self.maxPerDay = maxPerDay
        self.minGapHours = minGapHours
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ImproveSettings()
        triggers = try c.decodeIfPresent([String].self, forKey: .triggers)?.compactMap(ImproveTrigger.init(rawValue:)) ?? d.triggers
        times = try c.decodeIfPresent([String].self, forKey: .times) ?? d.times
        idleMinutes = try c.decodeIfPresent(Double.self, forKey: .idleMinutes) ?? d.idleMinutes
        endOfDay = try c.decodeIfPresent(String.self, forKey: .endOfDay) ?? d.endOfDay
        sessionCount = try c.decodeIfPresent(Int.self, forKey: .sessionCount) ?? d.sessionCount
        weekly = try c.decodeIfPresent(String.self, forKey: .weekly) ?? d.weekly
        maxPerDay = try c.decodeIfPresent(Int.self, forKey: .maxPerDay) ?? d.maxPerDay
        minGapHours = try c.decodeIfPresent(Double.self, forKey: .minGapHours) ?? d.minGapHours
    }

    public var summary: String {
        triggers.map { t -> String in
            switch t {
            case .times:
                return times.map { t in
                    let (time, scope) = Self.parse(t)
                    return time + (scope.map { "（\($0.reason)）" } ?? "")
                }.joined(separator: "・")
            case .idle: return "手が空いて\(Int(idleMinutes))分"
            case .endOfDay: return "\(endOfDay)以降の区切り"
            case .sessionCount: return "新しいセッション\(sessionCount)件"
            case .catalogChange: return "道具が増えたとき"
            case .weekly: return "週1回（\(weekly)）"
            }
        }.joined(separator: "・") + "（1日\(maxPerDay)回まで）"
    }

    static func parse(_ entry: String) -> (time: String, scope: ImproveScope?) {
        let parts = entry.split(separator: " ").map(String.init)
        return (parts.first ?? entry, parts.count > 1 ? ImproveScope(rawValue: parts[1].lowercased()) : nil)
    }
}

/// What Kazami can see of the lead's recent activity and tools, for the improve triggers.
public struct ImproveSignals: Equatable, Sendable {
    public var lastActivity: Date?
    public var newSessions: Int
    public var catalogAdded: [String]

    public init(lastActivity: Date? = nil, newSessions: Int = 0, catalogAdded: [String] = []) {
        self.lastActivity = lastActivity
        self.newSessions = newSessions
        self.catalogAdded = catalogAdded
    }
}

public enum ImprovePolicy {
    public static let weeklyReason = "週次の振り返り"

    /// The reasons to run the efficiency patrol now, or nil to wait.
    public static func decide(now: Date, heartbeat: HeartbeatSettings, lastImprove: Date, runsToday: Int,
                              signals: ImproveSignals, running: Bool, calendar: Calendar = .current) -> [String]? {
        let s = heartbeat.improve
        guard heartbeat.enabled, !running, !heartbeat.isQuiet(at: now, calendar: calendar),
              runsToday < s.maxPerDay, now.timeIntervalSince(lastImprove) >= s.minGapHours * 3600
        else { return nil }
        let idleFor = signals.lastActivity.map { now.timeIntervalSince($0) }
        var reasons: [String] = []
        for trigger in s.triggers {
            switch trigger {
            case .weekly:
                if let slot = Schedule.lastSlot(of: s.weekly, before: now, calendar: calendar), lastImprove < slot {
                    reasons.append(weeklyReason)
                }
            case .catalogChange:
                if !signals.catalogAdded.isEmpty {
                    reasons.append("道具が増えた: \(signals.catalogAdded.prefix(5).joined(separator: ", "))")
                }
            case .times:
                let slots = s.times.compactMap { entry -> (Date, ImproveScope?)? in
                    let (time, scope) = ImproveSettings.parse(entry)
                    return Schedule.lastSlot(of: "daily \(time)", before: now, calendar: calendar).map { ($0, scope) }
                }
                if let (slot, scope) = slots.max(by: { $0.0 < $1.0 }), lastImprove < slot {
                    reasons.append("定時" + (scope.map { "・\($0.reason)" } ?? ""))
                }
            case .endOfDay:
                if let slot = Schedule.lastSlot(of: "daily \(s.endOfDay)", before: now, calendar: calendar),
                   calendar.isDate(slot, inSameDayAs: now), lastImprove < slot, (idleFor ?? .infinity) >= 15 * 60 {
                    reasons.append("一日の区切り")
                }
            case .sessionCount:
                if s.sessionCount > 0, signals.newSessions >= s.sessionCount {
                    reasons.append("新しいセッションが\(signals.newSessions)件")
                }
            case .idle:
                if let last = signals.lastActivity, let idleFor, idleFor >= s.idleMinutes * 60, lastImprove < last {
                    reasons.append("ユーザーの手が空いた（\(Int(idleFor / 60))分）")
                }
            }
        }
        return reasons.isEmpty ? nil : reasons
    }
}

/// Reads activity and tool catalogues from the lead's home directory.
public struct ImproveProbe: Sendable {
    public let userHome: URL
    public let agentHome: URL

    public init(userHome: URL = FileManager.default.homeDirectoryForCurrentUser, agentHome: URL) {
        self.userHome = userHome
        self.agentHome = agentHome
    }

    private func url(_ path: String) -> URL { userHome.appendingPathComponent(path) }

    private func files(in dir: URL, depth: Int, ext: String) -> [URL] {
        guard let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return [] }
        return items.flatMap { item -> [URL] in
            if item.pathExtension == ext { return [item] }
            return depth > 0 ? files(in: item, depth: depth - 1, ext: ext) : []
        }
    }

    private static func date(_ url: URL, _ key: URLResourceKey) -> Date? {
        let values = try? url.resourceValues(forKeys: [key])
        return key == .creationDateKey ? values?.creationDate : values?.contentModificationDate
    }

    /// Claude Code project folder of the agent home; its sessions are Kazami's own (agent, patrols), not the lead's.
    var ownProject: String {
        agentHome.standardizedFileURL.path.map { $0 == "/" || $0 == "." ? "-" : String($0) }.joined()
    }

    private var sessionFiles: [URL] {
        let claude = files(in: url(".claude/projects"), depth: 1, ext: "jsonl")
            .filter { $0.deletingLastPathComponent().lastPathComponent != ownProject }
        return claude + files(in: url(".codex/sessions"), depth: 3, ext: "jsonl")
            + files(in: url(".gemini/antigravity-cli/conversations"), depth: 0, ext: "db")
    }

    public func newSessions(since: Date) -> Int {
        sessionFiles.filter { (Self.date($0, .creationDateKey) ?? .distantPast) > since }.count
    }

    /// The latest time the lead typed into Claude Code, Codex or Antigravity CLI, skipping prompts Kazami itself sent.
    public func lastTyped() -> Date? {
        var dates: [Date] = []
        if let tail = Self.tail(url(".claude/history.jsonl")) {
            for line in tail.split(separator: "\n").reversed() {
                guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                      let display = obj["display"] as? String, let ms = obj["timestamp"] as? Double else { continue }
                if display.hasPrefix("[kazami ") || display.hasPrefix("<hc ") { continue }
                if (obj["project"] as? String).map({ URL(fileURLWithPath: $0).standardizedFileURL == agentHome.standardizedFileURL }) == true { continue }
                dates.append(Date(timeIntervalSince1970: ms / 1000))
                break
            }
        }
        for path in [".codex/history.jsonl", ".gemini/antigravity-cli/history.jsonl"] {
            if let d = Self.date(url(path), .contentModificationDateKey) { dates.append(d) }
        }
        return dates.max()
    }

    private static func tail(_ file: URL, bytes: Int = 65536) -> String? {
        guard let h = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > UInt64(bytes) ? size - UInt64(bytes) : 0)
        return (try? h.readToEnd()).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// Skill names and configured MCP server names.
    public func catalog() -> [String] {
        let markets = (try? FileManager.default.contentsOfDirectory(at: url(".claude/plugins/cache"), includingPropertiesForKeys: nil)) ?? []
        let pluginSkillDirs = markets.flatMap { market in
            files(in: market, depth: 4, ext: "md").filter { $0.lastPathComponent == "SKILL.md" }
                .map { $0.deletingLastPathComponent().deletingLastPathComponent() }
        }
        let skillDirs = [url(".claude/skills")] + pluginSkillDirs
        var names: Set<String> = []
        for dir in Set(skillDirs) {
            for skill in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            where FileManager.default.fileExists(atPath: skill.appendingPathComponent("SKILL.md").path) {
                names.insert("skill:\(skill.lastPathComponent)")
            }
        }
        if let data = try? Data(contentsOf: url(".claude.json")),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for key in (obj["mcpServers"] as? [String: Any])?.keys ?? [:].keys { names.insert("mcp:\(key)") }
        }
        return names.sorted()
    }
}

/// Times written as "daily 09:00", "weekdays 09:00", "fri 16:00" or "every 30m 08:00-19:00".
public enum Schedule {
    private static let weekdays = ["sun": 1, "mon": 2, "tue": 3, "wed": 4, "thu": 5, "fri": 6, "sat": 7]

    private static func minutes(_ s: Substring) -> Int? {
        let p = s.split(separator: ":").compactMap { Int($0) }
        return p.count == 2 ? p[0] * 60 + p[1] : nil
    }

    public static func isValid(_ spec: String) -> Bool {
        lastSlot(of: spec, before: Date().addingTimeInterval(8 * 86400)) != nil
    }

    /// The latest scheduled time at or before `date`, looking back a week.
    public static func lastSlot(of spec: String, before date: Date, calendar: Calendar = .current) -> Date? {
        let parts = spec.lowercased().split(separator: " ")
        let today = calendar.startOfDay(for: date)
        let days = (0...7).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        var slots: [Date] = []
        if parts.count == 2, let m = minutes(parts[1]) {
            let day = String(parts[0])
            for d in days {
                let wd = calendar.component(.weekday, from: d)
                let ok = day == "daily" || (day == "weekdays" && (2...6).contains(wd)) || weekdays[day] == wd
                if ok, let t = calendar.date(byAdding: .minute, value: m, to: d) { slots.append(t) }
            }
        } else if parts.count == 3, parts[0] == "every", parts[1].hasSuffix("m"), let step = Int(parts[1].dropLast()), step > 0 {
            let window = parts[2].split(separator: "-")
            guard window.count == 2, let from = minutes(window[0]), let to = minutes(window[1]) else { return nil }
            for d in days.prefix(2) {
                for m in stride(from: from, through: to, by: step) {
                    if let t = calendar.date(byAdding: .minute, value: m, to: d) { slots.append(t) }
                }
            }
        }
        return slots.filter { $0 <= date }.max()
    }
}
