import Foundation

/// The daily look back at how Kazami itself worked (`heartbeat.self` in kazami.json). It only proposes.
public struct SelfImproveSettings: Codable, Equatable, Sendable {
    public private(set) var enabled: Bool
    /// When it was last turned on, in local time. Turning it on again after it stopped itself starts it anew.
    public private(set) var since: String?
    /// Written like a routine's schedule.
    public var schedule: String
    /// A run missed by this time of day waits for the next one on the schedule.
    public var latest: String

    public init(enabled: Bool = false, since: String? = nil, schedule: String = "weekdays 13:00", latest: String = "15:30") {
        self.enabled = enabled
        self.since = since
        self.schedule = schedule
        self.latest = latest
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = SelfImproveSettings()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        since = try c.decodeIfPresent(String.self, forKey: .since)
        schedule = try c.decodeIfPresent(String.self, forKey: .schedule) ?? d.schedule
        latest = try c.decodeIfPresent(String.self, forKey: .latest) ?? d.latest
    }

    public mutating func turn(on: Bool, at date: Date) {
        if on, !enabled { since = Self.stamp.string(from: date) }
        enabled = on
    }

    fileprivate static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f
    }()
}

/// What bin/kazami-self left about its runs in .kazami/self/state.json.
public struct SelfImproveStatus: Equatable, Sendable {
    /// Why it does not run although it is on, and what starts it again.
    public let stopped: String?
    public let lastRun: Date?

    public static func load(home: AgentHome, settings: SelfImproveSettings) -> SelfImproveStatus {
        struct Stop: Decodable { let at: String; let why: String }
        struct Run: Decodable { let at: String }
        struct State: Decodable { let stopped: Stop?; let runs: [Run]? }
        let folder = home.url.appendingPathComponent(".kazami/self")
        for name in ["state.json", "ledger.json", "windows.json"] {
            if let data = try? Data(contentsOf: folder.appendingPathComponent(name)), (try? JSONSerialization.jsonObject(with: data)) == nil {
                return SelfImproveStatus(stopped: String(localized: "The record (.kazami/self/\(name)) cannot be read. It runs again once you fix or delete it."), lastRun: nil)
            }
        }
        let state = (try? Data(contentsOf: folder.appendingPathComponent("state.json"))).flatMap { try? JSONDecoder().decode(State.self, from: $0) }
        // Both are local times of the same shape, so they sort as text.
        let stop = state?.stopped.flatMap { stop in settings.since.map { $0 > stop.at } == true ? nil : String(localized: "\(stop.why) Turn it off and on again to start it.") }
        return SelfImproveStatus(stopped: stop, lastRun: (state?.runs?.last?.at).flatMap(SelfImproveSettings.stamp.date))
    }
}

extension PatrolRequest {
    public static var selfImprove: PatrolRequest {
        PatrolRequest(terminalName: routinesChild, message: "[kazami patrol] 手動: self 手動", title: Patrol.name(ofTitle: selfImproveTitle))
    }

    /// The title bin/kazami-self gives its suggestions.
    static let selfImproveTitle = "自己改善"
}
