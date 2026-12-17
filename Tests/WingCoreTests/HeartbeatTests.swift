import Foundation
import Testing
@testable import WingCore

private let tokyo: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    return c
}()

private func at(_ hour: Int, _ minute: Int = 0) -> Date {
    tokyo.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: hour, minute: minute))!
}

@Suite struct HeartbeatSettingsTests {
    @Test func defaultsApplyToMissingKeys() throws {
        let s = try JSONDecoder().decode(HeartbeatSettings.self, from: Data(#"{"intervalMinutes":30}"#.utf8))
        #expect(s.intervalMinutes == 30)
        #expect(s.userQuietMinutes == 10)
        #expect(s.quietHours == "22:00-08:00")
        #expect(try JSONDecoder().decode(HeartbeatSettings.self, from: Data(#"{"quietHours":null}"#.utf8)).quietHours == nil)
    }

    @Test func quietHoursWrapAroundMidnight() {
        let s = HeartbeatSettings()
        #expect(s.isQuiet(at: at(23), calendar: tokyo))
        #expect(s.isQuiet(at: at(7, 59), calendar: tokyo))
        #expect(!s.isQuiet(at: at(8), calendar: tokyo))
        #expect(!s.isQuiet(at: at(21, 59), calendar: tokyo))
        #expect(HeartbeatSettings(quietHours: "12:00-13:00").isQuiet(at: at(12, 30), calendar: tokyo))
        #expect(!HeartbeatSettings(quietHours: nil).isQuiet(at: at(23), calendar: tokyo))
    }

    @Test func configCarriesHeartbeatSettings() throws {
        let c = try JSONDecoder().decode(AgentConfig.self, from: Data(#"{"heartbeat":{"intervalMinutes":5}}"#.utf8))
        #expect(c.heartbeat.intervalMinutes == 5)
        #expect(try JSONDecoder().decode(AgentConfig.self, from: Data("{}".utf8)).heartbeat == HeartbeatSettings())
    }
}

@Suite struct HeartbeatPolicyTests {
    let settings = HeartbeatSettings()

    func decide(now: Date = at(14), lastBeat: Date = at(13), user: Date? = nil, running: Bool = false, triggers: [String] = []) -> HeartbeatDecision {
        HeartbeatPolicy.decide(now: now, settings: settings, lastBeat: lastBeat, lastUserActivity: user, patrolRunning: running, triggers: triggers, calendar: tokyo)
    }

    @Test func beatsAfterInterval() {
        #expect(decide() == .beat(["定期"]))
        #expect(decide(lastBeat: at(13, 30)) == .wait("次の心拍まで 15 分"))
    }

    @Test func waitsWhilePatrollingUserTalkingOrQuietHours() {
        #expect(decide(running: true) == .wait("見回り中"))
        #expect(decide(user: at(13, 55)) == .wait("リードと話している最中"))
        #expect(decide(now: at(23), lastBeat: at(21)) == .wait("静かな時間帯"))
        #expect(decide(user: at(13, 49)) == .beat(["定期"]))
    }

    @Test func eventsBeatEarlyButRespectCooldown() {
        #expect(decide(lastBeat: at(13, 25), triggers: ["t81 が確認待ち"]) == .beat(["t81 が確認待ち"]))
        #expect(decide(lastBeat: at(13, 50), triggers: ["t81 が確認待ち"]) == .wait("次の心拍まで 35 分"))
        #expect(decide(triggers: ["t81 が確認待ち"]) == .beat(["t81 が確認待ち"]))
    }
}

@Suite struct HeartbeatPromptTests {
    @Test func promptIsMarkedAndOkIsRecognized() {
        let p = HeartbeatPrompt.make(now: at(14), reasons: ["定期"])
        #expect(HeartbeatPrompt.isPrompt(p))
        #expect(p.contains("きっかけ: 定期"))
        #expect(p.contains("journal/2026-12-16.md"))
        #expect(!HeartbeatPrompt.isManual(p))
        #expect(HeartbeatPrompt.isManual(HeartbeatPrompt.make(now: at(14), reasons: [HeartbeatPrompt.manualReason])))
        #expect(HeartbeatPrompt.isOK("HEARTBEAT_OK"))
        #expect(HeartbeatPrompt.isOK("  HEARTBEAT_OK\n"))
        #expect(!HeartbeatPrompt.isOK("リード、t81 が確認待ちのまま 30 分止まってる。見てくる？"))
    }
}

@Suite struct WatchTests {
    private func line(_ s: String) -> Data { Data(s.utf8) }

    @Test func decodesSnapshotStatusAndFinished() {
        #expect(WatchDecoder.decode(line: line(#"{"channel":null,"seq":1,"terminals":[{"address":"t81","labels":{"where":"web / 1"},"status":{"state":"idle"}},{"address":"t9","name":"web"}]}"#))
                .map { if case .known(let a, let l, let s, _, _) = $0 { return "\(a) \(l) \(s ?? "-")" }; return "" } == ["t81 web / 1 idle", "t9 web -"])
        #expect(WatchDecoder.decode(line: line(#"{"params":{"terminal":"t81","type":"status","data":{"status":{"state":"blocked"}}}}"#)) == [.status(address: "t81", state: "blocked")])
        #expect(WatchDecoder.decode(line: line(#"{"params":{"terminal":"t81","type":"finished","data":{}}}"#)) == [.finished(address: "t81")])
        #expect(WatchDecoder.decode(line: line(#"{"jsonrpc":"2.0","method":"heartbeat","params":{"seq":3}}"#)).isEmpty)
    }

    @Test func filterKeepsBlockedErrorsLongTasksAndExits() {
        var f = HeartbeatTriggerFilter(ignore: ["t162"], longTask: 180)
        let t0 = at(14)
        #expect(f.consume(.known(address: "t81", label: "web", state: "idle"), now: t0) == nil)
        #expect(f.consume(.status(address: "t81", state: "blocked"), now: t0) == "web が確認待ち")
        #expect(f.consume(.status(address: "t81", state: "working"), now: t0) == nil)
        #expect(f.consume(.status(address: "t81", state: "done"), now: t0.addingTimeInterval(60)) == nil)
        #expect(f.consume(.status(address: "t81", state: "working"), now: t0) == nil)
        #expect(f.consume(.status(address: "t81", state: "done"), now: t0.addingTimeInterval(600)) == "web が 10 分の作業を終えた")
        #expect(f.consume(.status(address: "t81", state: "error"), now: t0) == "web がエラー")
        #expect(f.consume(.finished(address: "t81"), now: t0) == "web が終了")
        #expect(f.consume(.status(address: "t162", state: "blocked"), now: t0) == nil)
        #expect(f.consume(.finished(address: "t500"), now: t0) == nil)
    }
}

@Suite struct ConversationHeartbeatTests {
    private func user(_ id: String, _ text: String) -> TranscriptEntry { .message(ChatMessage(id: id, speaker: .user, text: text, timestamp: at(14))) }
    private func agent(_ id: String, _ text: String) -> TranscriptEntry { .message(ChatMessage(id: id, speaker: .agent, text: text)) }

    @Test func okHeartbeatLeavesNoTrace() {
        var c = Conversation()
        let found = c.apply([user("h", "[wing heartbeat] 14:00"), agent("a1", "見回る"), agent("a2", "HEARTBEAT_OK"), .turnEnded])
        #expect(found.isEmpty)
        #expect(c.messages.isEmpty)
        #expect(c.lastUserMessageAt == nil)
    }

    @Test func manualOkLeavesADoneNote() {
        var c = Conversation()
        c.apply([user("h", "[wing heartbeat] 14:00 きっかけ: 手動。"), agent("a1", "HEARTBEAT_OK")])
        #expect(c.heartbeatInProgress)
        c.apply([.turnEnded])
        #expect(!c.heartbeatInProgress)
        #expect(c.messages.map(\.text) == ["見回り完了・特になし"])
        #expect(c.messages.first?.speaker == .note)
        c.apply([.turnEnded])
        #expect(c.messages.count == 1)
    }

    @Test func onlyTheLastHeartbeatTextBecomesAFinding() {
        var c = Conversation()
        let found = c.apply([user("h", "[wing heartbeat] 14:00"), agent("a1", "journal に書く"), agent("a2", "t81 が止まってる。見てくる？"), .turnEnded])
        #expect(found.map(\.id) == ["a2"])
        #expect(c.messages.map(\.id) == ["a2"])
        #expect(c.findings == ["a2"])
        #expect(c.apply([.turnEnded]).isEmpty)
        #expect(c.replyAfter("a2") == nil)
        c.apply([user("u", "今はいい")])
        #expect(c.replyAfter("a2") == "今はいい")
    }

    @Test func userInterruptionDropsTheHeartbeatTurn() {
        var c = Conversation()
        c.apply([user("h", "[wing heartbeat] 14:00"), agent("a1", "途中"), user("u", "ねえ"), agent("a2", "はい"), .turnEnded])
        #expect(c.messages.map(\.id) == ["u", "a2"])
        #expect(c.findings.isEmpty)
        #expect(c.lastUserMessageAt == at(14))
    }

    @Test func queuedHeartbeatIsNotShownAsPending() {
        var c = Conversation()
        c.apply([.queued("[wing heartbeat] 14:00")])
        #expect(c.pending.isEmpty)
    }
}

@Suite struct HeartbeatHomeTests {
    @Test func ensureAddsHeartbeatFileAndRulesOnce() throws {
        let home = AgentHome(url: FileManager.default.temporaryDirectory.appendingPathComponent("wing-hb-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: home.url) }
        try FileManager.default.createDirectory(at: home.url, withIntermediateDirectories: true)
        try "# 既存の CLAUDE.md\n@soul.md".write(to: home.url.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        try home.ensure()
        try home.ensure()
        let claude = try String(contentsOf: home.url.appendingPathComponent("CLAUDE.md"), encoding: .utf8)
        #expect(claude.hasPrefix("# 既存の CLAUDE.md"))
        #expect(claude.components(separatedBy: "## 見回り（heartbeat）").count == 2)
        #expect(claude.contains("HEARTBEAT_OK"))
        #expect(claude.components(separatedBy: "## スキル").count == 2)
        #expect(claude.contains("hc run --bg --name"))
        let actions = try String(contentsOf: home.url.appendingPathComponent("PATROL-ACTIONS.md"), encoding: .utf8)
        let improve = try String(contentsOf: home.url.appendingPathComponent("PATROL-IMPROVE.md"), encoding: .utf8)
        #expect(actions.contains("hc ls --table") && actions.contains("patrol-log/actions.md") && !actions.contains("SKILL.md"))
        #expect(improve.contains("SKILL.md") && improve.contains("claude mcp list") && improve.contains("patrol-log/improve.md"))
        #expect(improve.contains("~/.codex/history.jsonl") && improve.contains("antigravity-cli/history.jsonl"))
        #expect(!FileManager.default.fileExists(atPath: home.url.appendingPathComponent("HEARTBEAT.md").path))
    }

    @Test func freshTemplateCarriesEachSectionOnce() throws {
        let home = AgentHome(url: FileManager.default.temporaryDirectory.appendingPathComponent("wing-hb-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        let claude = try String(contentsOf: home.url.appendingPathComponent("CLAUDE.md"), encoding: .utf8)
        for heading in ["## 記憶", "## スキル", "## 置き場所", "## 見回り（heartbeat）"] {
            #expect(claude.components(separatedBy: heading).count == 2, "\(heading)")
        }
        #expect(claude.range(of: "## スキル")!.lowerBound < claude.range(of: "## 置き場所")!.lowerBound)
    }

    @Test func stateKeepsLastHeartbeat() throws {
        let home = AgentHome(url: FileManager.default.temporaryDirectory.appendingPathComponent("wing-hb-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        try home.saveState(AgentState(sessionID: "s", lastHeartbeat: at(14)))
        #expect(home.loadState().lastHeartbeat == at(14))
    }

    @Test func wingTerminalsAndTheirChildrenNeverTrigger() {
        let line = #"{"terminals":[{"address":"t162","name":"wing-agent","labels":{"wing.home":"/h"},"status":{"state":"idle"}},{"address":"t166","name":"soul","parent":"t162","labels":{},"status":{"state":"working"}},{"address":"t170","name":"wing-patrol","labels":{"wing.patrol":"/h"},"status":{"state":"working"}},{"address":"t171","name":"x","parent":"t170","status":{"state":"idle"}},{"address":"t81","name":"web","status":{"state":"idle"}}]}"#
        var f = HeartbeatTriggerFilter(ignore: [], longTask: 60)
        for e in WatchDecoder.decode(line: Data(line.utf8)) { _ = f.consume(e, now: Date(timeIntervalSince1970: 0)) }
        let now = Date(timeIntervalSince1970: 0)
        for t in ["t162", "t166", "t170", "t171"] {
            #expect(f.consume(.finished(address: t), now: now) == nil)
            #expect(f.consume(.status(address: t, state: "blocked"), now: now) == nil)
        }
        #expect(f.consume(.status(address: "t81", state: "blocked"), now: now) == "web が確認待ち")
        #expect(f.consume(.finished(address: "t81"), now: now) == "web が終了")
    }

    @Test func improvePatrolRunsOncePerSlot() {
        var s = HeartbeatSettings()
        s.improveTimes = ["11:00", "17:00"]
        s.userQuietMinutes = 0
        func due(_ now: Date, last: Date, running: Bool = false) -> Bool {
            HeartbeatPolicy.improveDue(now: now, settings: s, lastImprove: last, lastUserActivity: nil, patrolRunning: running, calendar: tokyo)
        }
        #expect(!due(at(10), last: at(9)))
        #expect(due(at(11), last: at(9)))
        #expect(!due(at(12), last: at(11)))
        #expect(!due(at(12), last: at(9), running: true))
        #expect(due(at(18), last: at(12)))
        #expect(!due(at(23), last: at(12)))
        s.improveTimes = []
        #expect(!due(at(18), last: at(9)))
    }

    @Test func promptNamesTheKindAndItsFiles() {
        let p = HeartbeatPrompt.make(kind: .improve, now: at(11), reasons: ["定時"])
        #expect(HeartbeatPrompt.isPrompt(p))
        #expect(p.contains("効率化の巡回") && p.contains("PATROL-IMPROVE.md") && p.contains("patrol-log/improve.md"))
        #expect(!p.contains("リマインド"))
        #expect(HeartbeatPrompt.make(kind: .actions, now: at(11), reasons: ["定期"]).contains("PATROL-ACTIONS.md"))
    }
}
