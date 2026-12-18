import Foundation
import Testing
@testable import KazamiCore

private let tokyo: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    return c
}()

/// 2026-12-16 is a Wednesday.
private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    tokyo.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

@Suite struct ImproveSettingsTests {
    @Test func defaultsAreQuietAndOldTimesStillWork() throws {
        let d = HeartbeatSettings().improve
        #expect(d.triggers == [.times] && d.times == ["11:30 yesterday", "18:30 today"])
        #expect(d.maxPerDay == 2)
        let old = try JSONDecoder().decode(HeartbeatSettings.self, from: Data(#"{"improveTimes":["10:00"]}"#.utf8))
        #expect(old.improve.triggers == [.times] && old.improve.times == ["10:00"])
        let new = try JSONDecoder().decode(HeartbeatSettings.self, from: Data(#"{"improve":{"triggers":["sessionCount","bogus"],"maxPerDay":1}}"#.utf8))
        #expect(new.improve.triggers == [.sessionCount] && new.improve.maxPerDay == 1 && new.improve.idleMinutes == 30)
        let round = try JSONDecoder().decode(HeartbeatSettings.self, from: JSONEncoder().encode(old))
        #expect(round == old)
    }


}

@Suite struct ImproveProbeTests {
}

@Suite struct RoutineTests {
    private func home() throws -> AgentHome {
        let h = AgentHome(url: FileManager.default.temporaryDirectory.appendingPathComponent("kazami-routine-\(UUID().uuidString)"))
        try h.ensure()
        return h
    }

    @Test func catalogIsGenericAndComplete() {
        #expect(RoutineCatalog.all.map(\.id) == ["morning-briefing", "evening-wrapup", "meeting-prep", "weekly-review", "waiting-reminder"])
        for r in RoutineCatalog.all where !r.builtIn {
            #expect(!r.steps.contains("Slack") && !r.steps.contains("Notion") && !r.steps.contains("kenchan"))
        }
    }

    @Test func enablingWritesAFileAndKeepsEdits() throws {
        let h = try home()
        defer { try? FileManager.default.removeItem(at: h.url) }
        let store = RoutineStore(home: h)
        #expect(store.routines().isEmpty)
        try store.setEnabled("morning-briefing", true)
        var r = try #require(store.routines().first)
        #expect(r.enabled && r.schedule == "weekdays 09:00")
        r.schedule = "weekdays 08:30"
        try r.text.write(to: store.file(r.id), atomically: true, encoding: .utf8)
        try store.setEnabled("morning-briefing", false)
        let off = try #require(store.routines().first)
        #expect(!off.enabled && off.schedule == "weekdays 08:30" && off.steps == r.steps)
        #expect(store.isEnabled("waiting-reminder"))
        try store.setEnabled("waiting-reminder", false)
        #expect(!h.loadConfig().heartbeat.enabled)
        #expect(store.routines().count == 1)
    }



    @Test func briefingFindingRoundTrips() throws {
        let h = try home()
        defer { try? FileManager.default.removeItem(at: h.url) }
        let f = PatrolFinding(id: "b", at: at(16, 9), reasons: ["初回"], text: "hi", title: "初回のブリーフィング",
                              logPath: "patrol-log/routines.md", routines: ["morning-briefing"])
        try PatrolStore(home: h).save(f)
        let back = try #require(PatrolStore(home: h).findings(since: at(16, 8)).first)
        #expect(back.isBriefing && back.displayTitle == "初回のブリーフィング" && back.log == "patrol-log/routines.md")
        #expect(PatrolFinding(id: "p", kind: .improve, at: at(16, 9), reasons: [], text: "x").log == "patrol-log/improve.md")
    }

    @Test func configRemembersTheBriefing() throws {
        let h = try home()
        defer { try? FileManager.default.removeItem(at: h.url) }
        #expect(h.loadConfig().briefedAt == nil)
        var c = h.loadConfig()
        c.briefedAt = at(16, 9)
        try h.saveConfig(c)
        #expect(h.loadConfig().briefedAt == at(16, 9))
    }
}
