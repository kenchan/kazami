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

@Suite struct ScheduleTests {
    @Test func slotsForEachForm() {
        #expect(Schedule.lastSlot(of: "daily 09:00", before: at(16, 8), calendar: tokyo) == at(15, 9))
        #expect(Schedule.lastSlot(of: "daily 09:00", before: at(16, 9), calendar: tokyo) == at(16, 9))
        #expect(Schedule.lastSlot(of: "weekdays 09:00", before: at(21, 8), calendar: tokyo) == at(18, 9))
        #expect(Schedule.lastSlot(of: "fri 16:00", before: at(16, 12), calendar: tokyo) == at(11, 16))
        #expect(Schedule.lastSlot(of: "every 30m 08:30-18:30", before: at(16, 10, 10), calendar: tokyo) == at(16, 10))
        #expect(Schedule.lastSlot(of: "every 30m 08:30-18:30", before: at(16, 7), calendar: tokyo) == at(15, 18, 30))
        #expect(Schedule.lastSlot(of: "someday", before: at(16, 7), calendar: tokyo) == nil)
    }
}

@Suite struct ImprovePolicyTests {
    var heartbeat: HeartbeatSettings = {
        var h = HeartbeatSettings()
        h.improve = ImproveSettings(triggers: ImproveTrigger.allCases, times: ["11:00"], idleMinutes: 30, endOfDay: "18:30",
                                    sessionCount: 10, weekly: "fri 16:00", maxPerDay: 2, minGapHours: 3)
        return h
    }()

    func decide(_ now: Date, last: Date, runs: Int = 0, _ signals: ImproveSignals = ImproveSignals(lastActivity: nil), running: Bool = false,
                triggers: [ImproveTrigger]? = nil) -> [String]? {
        var h = heartbeat
        if let triggers { h.improve.triggers = triggers }
        return ImprovePolicy.decide(now: now, heartbeat: h, lastImprove: last, runsToday: runs, signals: signals, running: running, calendar: tokyo)
    }

    @Test func eachTriggerFires() {
        #expect(decide(at(16, 11, 5), last: at(16, 8), triggers: [.times]) == ["定時"])
        #expect(decide(at(16, 12), last: at(16, 8), ImproveSignals(lastActivity: at(16, 11, 20)), triggers: [.idle]) == ["ユーザーの手が空いた（40分）"])
        #expect(decide(at(16, 19), last: at(16, 12), ImproveSignals(lastActivity: at(16, 18, 40)), triggers: [.endOfDay]) == ["一日の区切り"])
        #expect(decide(at(16, 13), last: at(16, 8), ImproveSignals(newSessions: 12), triggers: [.sessionCount]) == ["新しいセッションが12件"])
        #expect(decide(at(16, 13), last: at(16, 8), ImproveSignals(catalogAdded: ["skill:x"]), triggers: [.catalogChange]) == ["道具が増えた: skill:x"])
        #expect(decide(at(18, 16, 5), last: at(18, 9), triggers: [.weekly]) == [ImprovePolicy.weeklyReason])
    }

    @Test func triggersStayQuietWhenTheyShould() {
        // Still typing, or already patrolled after the last activity.
        #expect(decide(at(16, 12), last: at(16, 8), ImproveSignals(lastActivity: at(16, 11, 50)), triggers: [.idle]) == nil)
        #expect(decide(at(16, 16), last: at(16, 12), ImproveSignals(lastActivity: at(16, 11, 20)), triggers: [.idle]) == nil)
        // End of day waits for the lead to stop.
        #expect(decide(at(16, 19), last: at(16, 12), ImproveSignals(lastActivity: at(16, 18, 55)), triggers: [.endOfDay]) == nil)
        #expect(decide(at(16, 13), last: at(16, 8), ImproveSignals(newSessions: 9), triggers: [.sessionCount]) == nil)
        #expect(decide(at(16, 16, 5), last: at(16, 9), triggers: [.weekly]) == nil)
    }

    @Test func limitsApplyToEveryTrigger() {
        let busy = ImproveSignals(newSessions: 50, catalogAdded: ["mcp:y"])
        #expect(decide(at(16, 13), last: at(16, 8), runs: 2, busy) == nil)
        #expect(decide(at(16, 13), last: at(16, 11), busy) == nil)
        #expect(decide(at(16, 13), last: at(16, 8), busy, running: true) == nil)
        #expect(decide(at(16, 23), last: at(16, 8), busy) == nil)
        #expect(decide(at(16, 13), last: at(16, 8), busy) == ["定時", "新しいセッションが50件", "道具が増えた: mcp:y"])
    }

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

    @Test func eachTimeCarriesItsScope() {
        var h = HeartbeatSettings()
        h.improve.minGapHours = 3
        func reasons(_ now: Date, last: Date) -> [String]? {
            ImprovePolicy.decide(now: now, heartbeat: h, lastImprove: last, runsToday: 0, signals: ImproveSignals(), running: false, calendar: tokyo)
        }
        #expect(reasons(at(16, 11), last: at(15, 19)) == nil)
        let noon = reasons(at(16, 11, 31), last: at(15, 19))
        #expect(noon == ["定時・昨日の分"])
        #expect(reasons(at(16, 18, 31), last: at(16, 11, 31)) == ["定時・今日の分"])
        #expect(reasons(at(16, 19), last: at(16, 18, 31)) == nil)
        let prompt = HeartbeatPrompt.make(kind: .improve, now: at(16, 11, 31), reasons: noon ?? [])
        #expect(prompt.contains("昨日（前の日の 0:00〜24:00）のセッションに限る"))
        #expect(HeartbeatPrompt.make(kind: .improve, now: at(16, 18, 31), reasons: ["定時・今日の分"]).contains("今日（0:00 から今まで）"))
        #expect(!HeartbeatPrompt.make(kind: .actions, now: at(16, 18, 31), reasons: ["定時・今日の分"]).contains("今日（0:00"))
        #expect(h.improve.summary == "11:30（昨日の分）・18:30（今日の分）（1日2回まで）")
    }

    @Test func weeklyWidensThePromptRange() {
        #expect(HeartbeatPrompt.make(kind: .improve, now: at(18, 16), reasons: [ImprovePolicy.weeklyReason]).contains("直近1週間"))
        #expect(!HeartbeatPrompt.make(kind: .improve, now: at(18, 16), reasons: ["定時"]).contains("直近1週間"))
    }
}

@Suite struct ImproveProbeTests {
    @Test func readsActivitySessionsAndCatalog() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kazami-probe-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        func write(_ path: String, _ text: String) throws {
            let u = root.appendingPathComponent(path)
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: u, atomically: true, encoding: .utf8)
        }
        let agentHome = root.appendingPathComponent("kazami")
        let probe = ImproveProbe(userHome: root, agentHome: agentHome)
        try write(".claude/projects/-x-proj/a.jsonl", "{}")
        try write(".claude/projects/\(probe.ownProject)/patrol.jsonl", "{}")
        try write(".codex/sessions/2026/12/16/rollout-1.jsonl", "{}")
        try write(".gemini/antigravity-cli/conversations/c.db", "")
        #expect(probe.newSessions(since: Date().addingTimeInterval(-60)) == 3)
        #expect(probe.newSessions(since: Date().addingTimeInterval(60)) == 0)

        let typed = #"{"display":"自分の発言","timestamp":1800000000000,"project":"/x/proj"}"#
        let kazami = #"{"display":"[kazami heartbeat] 見回り","timestamp":1800000900000,"project":"/x/proj"}"#
        let home = #"{"display":"t162 への発言","timestamp":1800000800000,"project":"\#(agentHome.path)"}"#
        try write(".claude/history.jsonl", [typed, home, kazami].joined(separator: "\n") + "\n")
        #expect(probe.lastTyped() == Date(timeIntervalSince1970: 1_800_000_000))

        try write(".claude/skills/daily-report/SKILL.md", "---\nname: daily-report\n---")
        try write(".claude/plugins/cache/market/plug/1.0/skills/review/SKILL.md", "---\nname: review\n---")
        try write(".claude.json", #"{"mcpServers":{"notion":{}}}"#)
        #expect(probe.catalog() == ["mcp:notion", "skill:daily-report", "skill:review"])
    }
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
            #expect(Schedule.isValid(r.schedule))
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

    @Test func dueOncePerSlotWithinGrace() throws {
        let h = try home()
        defer { try? FileManager.default.removeItem(at: h.url) }
        let store = RoutineStore(home: h)
        try store.setEnabled("morning-briefing", true)
        try store.setEnabled("weekly-review", false)
        #expect(store.due(now: at(16, 9, 1), lastRuns: [:], since: .distantPast, calendar: tokyo).map(\.0.id) == ["morning-briefing"])
        #expect(store.due(now: at(16, 9, 30), lastRuns: ["morning-briefing": at(16, 9, 1)], since: .distantPast, calendar: tokyo).isEmpty)
        #expect(store.due(now: at(16, 12), lastRuns: [:], since: .distantPast, calendar: tokyo).isEmpty)
    }

    @Test func briefingPromptAndReply() {
        let p = RoutinePrompt.briefing(now: at(16, 9))
        #expect(p.hasPrefix(RoutinePrompt.briefingMarker))
        for r in RoutineCatalog.all { #expect(p.contains(r.id)) }
        let reply = "はじめまして。\n朝はこれがおすすめ。\n`ROUTINES: morning-briefing, weekly-review, bogus`"
        let parsed = RoutinePrompt.parseBriefing(reply)
        #expect(parsed.text == "はじめまして。\n朝はこれがおすすめ。")
        #expect(parsed.routines == ["morning-briefing", "weekly-review"])
        #expect(RoutinePrompt.parseBriefing("no list").routines.isEmpty)
        #expect(RoutinePrompt.routine(Routine(template: RoutineCatalog.all[0], enabled: true), now: at(16, 9)).contains("routines/morning-briefing.md"))
    }

    @Test func briefingFindingRoundTrips() throws {
        let h = try home()
        defer { try? FileManager.default.removeItem(at: h.url) }
        let f = PatrolFinding(id: "b", at: at(16, 9), reasons: ["初回"], text: "hi", job: .briefing, routines: ["morning-briefing"])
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
