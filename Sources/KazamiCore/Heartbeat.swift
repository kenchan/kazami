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
    public var selfImprove: SelfImproveSettings

    public init(enabled: Bool = true, intervalMinutes: Double = 45, userQuietMinutes: Double = 10, quietHours: String? = "22:00-08:00",
                events: Bool = true, eventCooldownMinutes: Double = 30, longTaskMinutes: Double = 3, improve: ImproveSettings = ImproveSettings(),
                selfImprove: SelfImproveSettings = SelfImproveSettings()) {
        self.improve = improve
        self.selfImprove = selfImprove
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
        selfImprove = try c.decodeIfPresent(SelfImproveSettings.self, forKey: .selfImprove) ?? d.selfImprove
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, intervalMinutes, userQuietMinutes, quietHours, events, eventCooldownMinutes, longTaskMinutes, improve
        case improveTimes
        case selfImprove = "self"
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
        try c.encode(selfImprove, forKey: .selfImprove)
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

public enum HeartbeatPrompt {
    public static let marker = "[kazami heartbeat]"
    /// The marker from before the app was renamed, still in older transcripts.
    static let legacyMarker = "[wing heartbeat]"
    public static let okToken = "HEARTBEAT_OK"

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

