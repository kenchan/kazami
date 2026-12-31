import Foundation
import Testing
@testable import KazamiCore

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

@Suite struct HeartbeatPromptTests {
    @Test func promptIsMarkedAndOkIsRecognized() {
        #expect(HeartbeatPrompt.isPrompt("[kazami heartbeat] 待ちの巡回 2026-12-16(水) 14:00 きっかけ: 定期。"))
        #expect(!HeartbeatPrompt.isManual("[kazami heartbeat] 待ちの巡回 2026-12-16(水) 14:00 きっかけ: 定期。"))
        #expect(HeartbeatPrompt.isManual("[kazami heartbeat] 待ちの巡回 2026-12-16(水) 14:00 きっかけ: 手動。"))
        #expect(HeartbeatPrompt.isOK("HEARTBEAT_OK"))
        #expect(HeartbeatPrompt.isOK("  HEARTBEAT_OK\n"))
        #expect(!HeartbeatPrompt.isOK("リード、t81 が確認待ちのまま 30 分止まってる。見てくる？"))
    }
}

@Suite struct WatchTests {
    private func line(_ s: String) -> Data { Data(s.utf8) }


}

@Suite struct ConversationHeartbeatTests {
    private func user(_ id: String, _ text: String) -> TranscriptEntry { .message(ChatMessage(id: id, speaker: .user, text: text, timestamp: at(14))) }
    private func agent(_ id: String, _ text: String) -> TranscriptEntry { .message(ChatMessage(id: id, speaker: .agent, text: text)) }

    @Test func okHeartbeatLeavesNoTrace() {
        var c = Conversation()
        let found = c.apply([user("h", "[kazami heartbeat] 14:00"), agent("a1", "見回る"), agent("a2", "HEARTBEAT_OK"), .turnEnded])
        #expect(found.isEmpty)
        #expect(c.messages.isEmpty)
        #expect(c.lastUserMessageAt == nil)
    }

    @Test func manualOkLeavesADoneNote() {
        var c = Conversation()
        c.apply([user("h", "[kazami heartbeat] 14:00 きっかけ: 手動。"), agent("a1", "HEARTBEAT_OK")])
        #expect(c.heartbeatInProgress)
        c.apply([.turnEnded])
        #expect(!c.heartbeatInProgress)
        #expect(c.messages.map(\.text) == ["Patrol done, nothing to report"])
        #expect(c.messages.first?.speaker == .note)
        c.apply([.turnEnded])
        #expect(c.messages.count == 1)
    }

    @Test func onlyTheLastHeartbeatTextBecomesAFinding() {
        var c = Conversation()
        let found = c.apply([user("h", "[kazami heartbeat] 14:00"), agent("a1", "journal に書く"), agent("a2", "t81 が止まってる。見てくる？"), .turnEnded])
        #expect(found.map(\.id) == ["a2"])
        #expect(c.messages.map(\.id) == ["a2"])
        #expect(c.findings == ["a2"])
        #expect(c.apply([.turnEnded]).isEmpty)
    }

    private func suggestion(_ id: String) -> [TranscriptEntry] { [user("h\(id)", "[kazami heartbeat] 14:00"), agent(id, "\(id) が止まってる。見てくる？"), .turnEnded] }
    private func question(_ id: String) -> TranscriptEntry { agent(id, "\(id)？\n【選択肢】\n- やって\n- はい") }
    private func waiting(_ c: Conversation, _ records: QuestionRecords = QuestionRecords()) -> [String] {
        c.unanswered(records: records, now: at(14)) { c.suggestionAnswer(to: $0.id, records: records) != nil }.suggestions.map(\.id)
    }

    @Test func onlyAnAnswerToASuggestionTakesItOffTheList() {
        var c = Conversation()
        c.apply(suggestion("s1") + suggestion("s2") + [user("u0", "テステス"), question("q"), user("u1", "やって")])
        let answered = QuestionRecords(answers: ["q": .init(answer: "やって", sent: "やって")])
        #expect(waiting(c, answered) == ["s2", "s1"])
        let s1 = c.messages.first { $0.id == "s1" }!
        c.apply([user("u2", ReplyTarget.message(question: s1, answer: "やって", time: "14:00"))])
        #expect(waiting(c, answered) == ["s2"])
        #expect(c.suggestionAnswer(to: "s1") == "やって")
    }

    @Test func aRecordedAnswerToASuggestionStaysAnsweredAfterARestart() {
        let records = QuestionRecords(answers: ["s1": .init(answer: "あとで見る", sent: "あとで見る")])
        var c = Conversation()
        c.apply(suggestion("s1"))
        #expect(waiting(c, records) == ["s1"])
        let id = c.addPending("あとで見る")
        #expect(waiting(c, records) == [])
        c.markFailed(id, reason: "")
        #expect(waiting(c, records) == ["s1"])
        var restarted = Conversation()
        restarted.apply(suggestion("s1") + [user("u", "あとで見る"), agent("a", "はい"), user("u2", "ほかの話")])
        #expect(waiting(restarted, records) == [])
    }

    @Test func aButtonsWordsRightAfterASuggestionAnswerItWithoutARecord() {
        for reply in [Patrol.acceptReply, Patrol.declineReply] {
            var c = Conversation()
            c.apply(suggestion("s1") + suggestion("s2") + [user("u", reply)])
            #expect(waiting(c) == ["s1"])
            #expect(c.suggestionAnswer(to: "s2") == reply)
        }
    }

    @Test func userInterruptionDropsTheHeartbeatTurn() {
        var c = Conversation()
        c.apply([user("h", "[kazami heartbeat] 14:00"), agent("a1", "途中"), user("u", "ねえ"), agent("a2", "はい"), .turnEnded])
        #expect(c.messages.map(\.id) == ["u", "a2"])
        #expect(c.findings.isEmpty)
        #expect(c.lastUserMessageAt == at(14))
    }

    @Test func queuedHeartbeatIsNotShownAsPending() {
        var c = Conversation()
        c.apply([.queued("[kazami heartbeat] 14:00")])
        #expect(c.pending.isEmpty)
    }
}

@Suite struct HeartbeatHomeTests {
    @Test func ensureAddsHeartbeatFileAndRulesOnce() throws {
        let home = AgentHome(url: FileManager.default.temporaryDirectory.appendingPathComponent("kazami-hb-\(UUID().uuidString)"))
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
        #expect(claude.contains("bin/kazami-child <名前>"))
        let actions = try String(contentsOf: home.url.appendingPathComponent("PATROL-ACTIONS.md"), encoding: .utf8)
        let improve = try String(contentsOf: home.url.appendingPathComponent("PATROL-IMPROVE.md"), encoding: .utf8)
        #expect(actions.contains("hc ls --table") && actions.contains("patrol-log/actions.md") && !actions.contains("SKILL.md"))
        #expect(improve.contains("SKILL.md") && improve.contains("claude mcp list") && improve.contains("patrol-log/improve.md"))
        #expect(improve.contains("~/.codex/history.jsonl") && improve.contains("antigravity-cli/history.jsonl"))
        #expect(!FileManager.default.fileExists(atPath: home.url.appendingPathComponent("HEARTBEAT.md").path))
    }

    @Test func freshTemplateCarriesEachSectionOnce() throws {
        let home = AgentHome(url: FileManager.default.temporaryDirectory.appendingPathComponent("kazami-hb-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        let claude = try String(contentsOf: home.url.appendingPathComponent("CLAUDE.md"), encoding: .utf8)
        for heading in ["## 記憶", "## スキル", "## 置き場所", "## 見回り（heartbeat）"] {
            #expect(claude.components(separatedBy: heading).count == 2, "\(heading)")
        }
        #expect(claude.range(of: "## スキル")!.lowerBound < claude.range(of: "## 置き場所")!.lowerBound)
    }

    @Test func stateKeepsLastHeartbeat() throws {
        let home = AgentHome(url: FileManager.default.temporaryDirectory.appendingPathComponent("kazami-hb-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        try home.saveState(AgentState(sessionID: "s", lastHeartbeat: at(14)))
        #expect(home.loadState().lastHeartbeat == at(14))
    }


}
