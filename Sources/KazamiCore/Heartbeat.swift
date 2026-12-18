import Foundation

public struct HeartbeatSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var intervalMinutes: Double
    public var userQuietMinutes: Double
    public var quietHours: String?
    public var events: Bool
    public var eventCooldownMinutes: Double
    public var longTaskMinutes: Double
    public var improve: ImproveSettings

    public init(enabled: Bool = true, intervalMinutes: Double = 45, userQuietMinutes: Double = 10, quietHours: String? = "22:00-08:00",
                events: Bool = true, eventCooldownMinutes: Double = 30, longTaskMinutes: Double = 3, improve: ImproveSettings = ImproveSettings()) {
        self.improve = improve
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
        if let improve = try c.decodeIfPresent(ImproveSettings.self, forKey: .improve) {
            self.improve = improve
        } else if let times = try c.decodeIfPresent([String].self, forKey: .improveTimes) {
            improve = ImproveSettings(triggers: times.isEmpty ? [] : [.times], times: times)
        } else {
            improve = d.improve
        }
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, intervalMinutes, userQuietMinutes, quietHours, events, eventCooldownMinutes, longTaskMinutes, improve
        case improveTimes
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(intervalMinutes, forKey: .intervalMinutes)
        try c.encode(userQuietMinutes, forKey: .userQuietMinutes)
        try c.encode(quietHours, forKey: .quietHours)
        try c.encode(events, forKey: .events)
        try c.encode(eventCooldownMinutes, forKey: .eventCooldownMinutes)
        try c.encode(longTaskMinutes, forKey: .longTaskMinutes)
        try c.encode(improve, forKey: .improve)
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
            return .wait("ユーザーと話している最中")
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

}

public enum HeartbeatPrompt {
    public static let marker = "[kazami heartbeat]"
    /// The marker from before the app was renamed, still in older transcripts.
    static let legacyMarker = "[wing heartbeat]"
    public static let okToken = "HEARTBEAT_OK"

    public static func make(kind: PatrolKind = .actions, now: Date, reasons: [String], user: String = AgentConfig.defaultCallName) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "yyyy-MM-dd(E) HH:mm"
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        return "\(marker) \(kind.title) \(f.string(from: now)) きっかけ: \(reasons.joined(separator: " / "))。あなたはこの1回の\(kind.title)のために起動された見回り役で、最後の発言だけが Kazami に届く。\(kind.procedureFile) と \(kind.logPath) を読み、「見るもの」の各項目を省かずに実際に実行して、journal/\(day.string(from: now)).md に「## HH:MM \(kind.title)」の見出しで項目ごとに見た結果を1行ずつ追記してから提案を決めて（journal を書かずに終えない）。\(kind == .actions ? "\(user)の判断待ちで半日以上止まっているものは、前回と同じでもリマインドとして提案してよい。" : "")\(kind == .improve ? ImproveScope.of(reasons)?.instruction ?? "" : "")提案は最大1つ。無ければ最後の発言は \(okToken) だけにする。"
    }

    public static let manualReason = "手動"

    public static func isManual(_ prompt: String) -> Bool {
        prompt.contains("きっかけ: \(manualReason)")
    }

    public static func isPrompt(_ text: String) -> Bool {
        text.hasPrefix(marker) || text.hasPrefix(legacyMarker)
    }

    public static func isOK(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.contains(okToken) && t.count <= okToken.count + 40
    }
}

public enum WatchEvent: Equatable, Sendable {
    case known(address: String, label: String, state: String?, parent: String? = nil, kazami: Bool = false)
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
        let kazami = labels?.keys.contains { key in Patrol.labelPrefixes.contains { key.hasPrefix($0) } } == true
            || Patrol.terminalPrefixes.contains { (t["name"] as? String)?.hasPrefix($0) == true }
        return .known(address: address, label: label, state: state, parent: t["parent"] as? String, kazami: kazami)
    }
}

public struct HeartbeatTriggerFilter: Sendable {
    public var ignore: Set<String>
    public var longTask: TimeInterval
    private var labels: [String: String] = [:]
    private var workingSince: [String: Date] = [:]
    private var agents: Set<String> = []
    private var parents: [String: String] = [:]
    private var kazamiTerminals: Set<String> = []

    public init(ignore: Set<String>, longTask: TimeInterval) {
        self.ignore = ignore
        self.longTask = longTask
    }

    public mutating func consume(_ event: WatchEvent, now: Date) -> String? {
        switch event {
        case .known(let address, let label, let state, let parent, let kazami):
            labels[address] = label
            parents[address] = parent
            if kazami { kazamiTerminals.insert(address) }
            if state != nil { agents.insert(address) }
            if state == "working", workingSince[address] == nil { workingSince[address] = now }
            return nil
        case .status(let address, let state):
            guard !isKazami(address), let state else { return nil }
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
            guard !isKazami(address), agents.contains(address) else { return nil }
            workingSince[address] = nil
            return "\(labels[address] ?? address) が終了"
        }
    }

    /// Kazami's own terminals (its agent, patrols, any kazami-labelled home) and their descendants
    /// never trigger a patrol, or a finishing patrol would start the next one.
    func isKazami(_ address: String) -> Bool {
        var current: String? = address
        var seen: Set<String> = []
        while let a = current, seen.insert(a).inserted {
            if ignore.contains(a) || kazamiTerminals.contains(a) { return true }
            current = parents[a]
        }
        return false
    }
}
