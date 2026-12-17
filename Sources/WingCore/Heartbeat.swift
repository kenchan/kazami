import Foundation

public struct HeartbeatSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var intervalMinutes: Double
    public var userQuietMinutes: Double
    public var quietHours: String?
    public var events: Bool
    public var eventCooldownMinutes: Double
    public var longTaskMinutes: Double
    /// Times of day ("HH:mm") for the efficiency patrol; empty turns it off.
    public var improveTimes: [String]

    public init(enabled: Bool = true, intervalMinutes: Double = 45, userQuietMinutes: Double = 10, quietHours: String? = "22:00-08:00",
                events: Bool = true, eventCooldownMinutes: Double = 30, longTaskMinutes: Double = 3, improveTimes: [String] = ["11:00", "17:00"]) {
        self.improveTimes = improveTimes
        self.enabled = enabled
        self.intervalMinutes = intervalMinutes
        self.userQuietMinutes = userQuietMinutes
        self.quietHours = quietHours
        self.events = events
        self.eventCooldownMinutes = eventCooldownMinutes
        self.longTaskMinutes = longTaskMinutes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = HeartbeatSettings()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        intervalMinutes = try c.decodeIfPresent(Double.self, forKey: .intervalMinutes) ?? d.intervalMinutes
        userQuietMinutes = try c.decodeIfPresent(Double.self, forKey: .userQuietMinutes) ?? d.userQuietMinutes
        quietHours = c.contains(.quietHours) ? try c.decodeIfPresent(String.self, forKey: .quietHours) : d.quietHours
        events = try c.decodeIfPresent(Bool.self, forKey: .events) ?? d.events
        eventCooldownMinutes = try c.decodeIfPresent(Double.self, forKey: .eventCooldownMinutes) ?? d.eventCooldownMinutes
        longTaskMinutes = try c.decodeIfPresent(Double.self, forKey: .longTaskMinutes) ?? d.longTaskMinutes
        improveTimes = try c.decodeIfPresent([String].self, forKey: .improveTimes) ?? d.improveTimes
    }

    /// The most recent scheduled efficiency patrol at or before `date`, looking back one day.
    public func lastImproveSlot(before date: Date, calendar: Calendar = .current) -> Date? {
        let start = calendar.startOfDay(for: date)
        return [-1, 0].flatMap { day -> [Date] in
            guard let base = calendar.date(byAdding: .day, value: day, to: start) else { return [] }
            return improveTimes.compactMap { t in
                let p = t.split(separator: ":").compactMap { Int($0) }
                guard p.count == 2 else { return nil }
                return calendar.date(bySettingHour: p[0], minute: p[1], second: 0, of: base)
            }
        }.filter { $0 <= date }.max()
    }

    public func isQuiet(at date: Date, calendar: Calendar = .current) -> Bool {
        guard let quietHours else { return false }
        let parts = quietHours.split(separator: "-").map { $0.split(separator: ":").compactMap { Int($0) } }
        guard parts.count == 2, parts.allSatisfy({ $0.count == 2 }) else { return false }
        let start = parts[0][0] * 60 + parts[0][1]
        let end = parts[1][0] * 60 + parts[1][1]
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let now = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        return start <= end ? (now >= start && now < end) : (now >= start || now < end)
    }
}

public enum HeartbeatDecision: Equatable, Sendable {
    case wait(String)
    case beat([String])
}

public enum HeartbeatPolicy {
    public static func decide(now: Date, settings: HeartbeatSettings, lastBeat: Date, lastUserActivity: Date?,
                              patrolRunning: Bool, triggers: [String], calendar: Calendar = .current) -> HeartbeatDecision {
        guard settings.enabled else { return .wait("無効") }
        if settings.isQuiet(at: now, calendar: calendar) { return .wait("静かな時間帯") }
        if patrolRunning { return .wait("見回り中") }
        if let lastUserActivity, now.timeIntervalSince(lastUserActivity) < settings.userQuietMinutes * 60 {
            return .wait("リードと話している最中")
        }
        let sinceBeat = now.timeIntervalSince(lastBeat)
        if settings.events, !triggers.isEmpty, sinceBeat >= settings.eventCooldownMinutes * 60 {
            return .beat(triggers)
        }
        if sinceBeat >= settings.intervalMinutes * 60 {
            return .beat(["定期"] + (settings.events ? triggers : []))
        }
        return .wait("次の心拍まで \(Int((settings.intervalMinutes * 60 - sinceBeat) / 60)) 分")
    }

    public static func improveDue(now: Date, settings: HeartbeatSettings, lastImprove: Date, lastUserActivity: Date?,
                                  patrolRunning: Bool, calendar: Calendar = .current) -> Bool {
        guard settings.enabled, !patrolRunning, !settings.isQuiet(at: now, calendar: calendar) else { return false }
        if let lastUserActivity, now.timeIntervalSince(lastUserActivity) < settings.userQuietMinutes * 60 { return false }
        guard let slot = settings.lastImproveSlot(before: now, calendar: calendar) else { return false }
        return lastImprove < slot
    }
}

public enum HeartbeatPrompt {
    public static let marker = "[wing heartbeat]"
    public static let okToken = "HEARTBEAT_OK"

    public static func make(kind: PatrolKind = .actions, now: Date, reasons: [String]) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "yyyy-MM-dd(E) HH:mm"
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        return "\(marker) \(kind.title) \(f.string(from: now)) きっかけ: \(reasons.joined(separator: " / "))。あなたはこの1回の\(kind.title)のために起動された見回り役で、最後の発言だけが Wing に届く。\(kind.procedureFile) と \(kind.logPath) を読み、「見るもの」の各項目を省かずに実際に実行して、journal/\(day.string(from: now)).md に「## HH:MM \(kind.title)」の見出しで項目ごとに見た結果を1行ずつ追記してから提案を決めて（journal を書かずに終えない）。\(kind == .actions ? "リードの判断待ちで半日以上止まっているものは、前回と同じでもリマインドとして提案してよい。" : "")提案は最大1つ。無ければ最後の発言は \(okToken) だけにする。"
    }

    public static let manualReason = "手動"

    public static func isManual(_ prompt: String) -> Bool {
        prompt.contains("きっかけ: \(manualReason)")
    }

    public static func isPrompt(_ text: String) -> Bool {
        text.hasPrefix(marker)
    }

    public static func isOK(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.contains(okToken) && t.count <= okToken.count + 40
    }
}

public enum WatchEvent: Equatable, Sendable {
    case known(address: String, label: String, state: String?, parent: String? = nil, wing: Bool = false)
    case status(address: String, state: String?)
    case finished(address: String)
}

public enum WatchDecoder {
    public static func decode(line: Data) -> [WatchEvent] {
        guard let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return [] }
        if let terminals = obj["terminals"] as? [[String: Any]] {
            return terminals.compactMap(known)
        }
        guard let params = obj["params"] as? [String: Any],
              let address = params["terminal"] as? String,
              let type = params["type"] as? String
        else { return [] }
        let data = params["data"] as? [String: Any] ?? [:]
        switch type {
        case "created":
            return known(data).map { [$0] } ?? []
        case "status":
            return [.status(address: address, state: (data["status"] as? [String: Any])?["state"] as? String)]
        case "finished":
            return [.finished(address: address)]
        default:
            return []
        }
    }

    private static func known(_ t: [String: Any]) -> WatchEvent? {
        guard let address = t["address"] as? String else { return nil }
        let labels = t["labels"] as? [String: Any]
        let label = (t["name"] as? String) ?? (labels?["where"] as? String) ?? address
        let state = (t["status"] as? [String: Any])?["state"] as? String
        let wing = labels?.keys.contains { $0.hasPrefix("wing.") } == true || (t["name"] as? String)?.hasPrefix(Patrol.terminalPrefix) == true
        return .known(address: address, label: label, state: state, parent: t["parent"] as? String, wing: wing)
    }
}

public struct HeartbeatTriggerFilter: Sendable {
    public var ignore: Set<String>
    public var longTask: TimeInterval
    private var labels: [String: String] = [:]
    private var workingSince: [String: Date] = [:]
    private var agents: Set<String> = []
    private var parents: [String: String] = [:]
    private var wingTerminals: Set<String> = []

    public init(ignore: Set<String>, longTask: TimeInterval) {
        self.ignore = ignore
        self.longTask = longTask
    }

    public mutating func consume(_ event: WatchEvent, now: Date) -> String? {
        switch event {
        case .known(let address, let label, let state, let parent, let wing):
            labels[address] = label
            parents[address] = parent
            if wing { wingTerminals.insert(address) }
            if state != nil { agents.insert(address) }
            if state == "working", workingSince[address] == nil { workingSince[address] = now }
            return nil
        case .status(let address, let state):
            guard !isWing(address), let state else { return nil }
            agents.insert(address)
            let name = labels[address] ?? address
            switch state {
            case "working":
                if workingSince[address] == nil { workingSince[address] = now }
                return nil
            case "blocked":
                return "\(name) が確認待ち"
            case "error":
                workingSince[address] = nil
                return "\(name) がエラー"
            case "done", "idle":
                defer { workingSince[address] = nil }
                guard let since = workingSince[address], now.timeIntervalSince(since) >= longTask else { return nil }
                return "\(name) が \(Int(now.timeIntervalSince(since) / 60)) 分の作業を終えた"
            default:
                return nil
            }
        case .finished(let address):
            guard !isWing(address), agents.contains(address) else { return nil }
            workingSince[address] = nil
            return "\(labels[address] ?? address) が終了"
        }
    }

    /// Wing's own terminals (its agent, patrols, any wing-labelled home) and their descendants
    /// never trigger a patrol, or a finishing patrol would start the next one.
    func isWing(_ address: String) -> Bool {
        var current: String? = address
        var seen: Set<String> = []
        while let a = current, seen.insert(a).inserted {
            if ignore.contains(a) || wingTerminals.contains(a) { return true }
            current = parents[a]
        }
        return false
    }
}
