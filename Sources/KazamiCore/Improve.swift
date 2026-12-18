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
        case .week: return "週次の振り返り"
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

