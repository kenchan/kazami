import Foundation
import Testing
@testable import KazamiCore

private func home() throws -> AgentHome {
    let h = AgentHome(url: FileManager.default.temporaryDirectory.appendingPathComponent("kazami-patrol-\(UUID().uuidString)"))
    try h.ensure()
    return h
}

@Suite struct PatrolTests {
    private func agent(_ text: String) -> TranscriptEntry { .message(ChatMessage(id: UUID().uuidString, speaker: .agent, text: text)) }

    @Test func outcomeIsTheLastReplyOnceTheTurnEnds() {
        let prompt = TranscriptEntry.message(ChatMessage(id: "p", speaker: .user, text: "[kazami heartbeat] …"))
        #expect(Patrol.outcome(of: [prompt, agent("見回る")]) == nil)
        #expect(Patrol.outcome(of: [prompt, agent("見回る"), agent("HEARTBEAT_OK"), .turnEnded]) == .ok)
        #expect(Patrol.outcome(of: [prompt, agent("見回る"), agent("t81 が止まってる。見てくる？"), .turnEnded]) == .finding("t81 が止まってる。見てくる？"))
        #expect(Patrol.outcome(of: [prompt, .turnEnded]) == .ok)
    }

    @Test func launchesAPatrolTerminalInTheHomeWithThePrompt() throws {
        let h = try home()
        defer { try? FileManager.default.removeItem(at: h.url) }
        let args = Patrol.launchArguments(kind: .improve, home: h, prompt: "[kazami heartbeat] x")
        let path = h.url.standardizedFileURL.path
        #expect(args == ["run", "--bg", "--json", "--no-parent", "--name", "kazami-patrol-improve", "--label", "kazami.patrol=\(path)",
                         "--cwd", path, "--", "claude", "[kazami heartbeat] x"])
    }

    @Test func findingsRoundTripAndAnswersAreKept() throws {
        let h = try home()
        defer { try? FileManager.default.removeItem(at: h.url) }
        let store = PatrolStore(home: h)
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        var f = PatrolFinding(id: PatrolStore.id(for: at), at: at, reasons: ["定期"], text: "提案")
        try store.save(f)
        f.answer = "今はいい"
        try store.save(f)
        #expect(store.findings(since: at.addingTimeInterval(-1)) == [f])
        #expect(store.findings(since: at.addingTimeInterval(1)).isEmpty)
    }

    @Test func answersGoToTheJournal() throws {
        let h = try home()
        defer { try? FileManager.default.removeItem(at: h.url) }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let at = cal.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 14, minute: 5))!
        let f = PatrolFinding(id: "x", at: at, reasons: ["定期"], text: "done が15件残ってる。\n片づける？")
        let line = Patrol.journalLine(f, answer: "今はいい", at: at.addingTimeInterval(600))
        #expect(line == "- 14:15 ユーザーの返事（待ちの巡回）: 今はいい（14:05 の提案「done が15件残ってる。」） → 却下。同じ提案を繰り返さない")
        try h.appendJournal(line, at: at)
        try h.appendJournal("- 2行目", at: at)
        let journal = try String(contentsOf: h.url.appendingPathComponent("journal/2026-12-16.md"), encoding: .utf8)
        #expect(journal == "# 2026-12-16\n\(line)\n- 2行目\n")
        #expect(Patrol.acceptMessage(f).hasPrefix("[見回りの提案]"))
        #expect(Patrol.acceptMessage(f, user: "ハルさん").contains("ハルさんが「やって」と答えた"))
        #expect(Patrol.journalLine(f, answer: "今はいい", at: at, user: "ハルさん").contains(" ハルさんの返事（"))
    }

    @Test func aWrittenReplyReachesTheAgentAndTheLogsWithoutDeclining() {
        let at = Date(timeIntervalSince1970: 1_797_400_000)
        let f = PatrolFinding(id: "x", at: at, reasons: ["定期"], text: "done が15件残ってる。\n片づける？")
        let message = Patrol.replyMessage(f, reply: "半分だけ片づけて", user: "ハルさん")
        #expect(message == "[見回りの提案] 待ちの巡回の提案に、ハルさんの返事: 半分だけ片づけて\n\ndone が15件残ってる。\n片づける？")
        #expect(Patrol.isAcceptMessage(message))
        #expect(Patrol.journalLine(f, answer: "半分だけ片づけて", at: at, user: "ハルさん").contains("ハルさんの返事（待ちの巡回）: 半分だけ片づけて（"))
        #expect(!Patrol.journalLine(f, answer: "半分だけ片づけて", at: at).contains("却下"))
        #expect(Patrol.logLine(answered: f, answer: "半分だけ片づけて", at: at).contains("返事「半分だけ片づけて」"))
        #expect(!Patrol.logLine(answered: f, answer: "半分だけ片づけて", at: at).contains("却下"))
    }

    @Test func findingsSitAmongMessagesByTime() {
        var c = Conversation()
        let t = Date(timeIntervalSince1970: 1000)
        c.apply([.message(ChatMessage(id: "a", speaker: .user, text: "1", timestamp: t)),
                 .message(ChatMessage(id: "b", speaker: .agent, text: "2", timestamp: t.addingTimeInterval(20)))])
        c.addFinding(ChatMessage(id: "patrol-1", speaker: .note, text: "提案", timestamp: t.addingTimeInterval(10)))
        c.addFinding(ChatMessage(id: "patrol-1", speaker: .note, text: "提案", timestamp: t.addingTimeInterval(10)))
        #expect(c.messages.map(\.id) == ["a", "patrol-1", "b"])
        #expect(c.findings == ["patrol-1"])
    }

    @Test func legacyHeartbeatSectionIsReplacedOnce() throws {
        let h = AgentHome(url: FileManager.default.temporaryDirectory.appendingPathComponent("kazami-patrol-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: h.url) }
        try FileManager.default.createDirectory(at: h.url, withIntermediateDirectories: true)
        let legacy = "# kazami\n\n## スキル\n- s\n\n## 見回り（heartbeat）\n「[kazami heartbeat]」で始まるメッセージは、kazami アプリが送る定期の見回りの合図で、リードの発言ではない。\n- 古い\n"
        try legacy.write(to: h.url.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        try h.ensure()
        try h.ensure()
        let claude = try String(contentsOf: h.url.appendingPathComponent("CLAUDE.md"), encoding: .utf8)
        #expect(claude.hasPrefix("# kazami\n\n## スキル\n- s\n\n## 見回り（heartbeat）\n見回りは、"))
        #expect(!claude.contains("- 古い"))
        #expect(claude.components(separatedBy: "## 見回り（heartbeat）").count == 2)
        #expect(claude.contains("kazami-patrol-improve"))
    }

    @Test func previousPatrolSectionIsReplacedToo() throws {
        let h = AgentHome(url: FileManager.default.temporaryDirectory.appendingPathComponent("kazami-patrol-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: h.url) }
        try FileManager.default.createDirectory(at: h.url, withIntermediateDirectories: true)
        let previous = "# kazami\n\n## 見回り（heartbeat）\n見回りは…\n- HEARTBEAT.md の手順で見回る。会話は見回り1回で捨てられる。残すべきことは journal/ と memory/ に書く\n\n## 置き場所\n- x\n"
        try previous.write(to: h.url.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        try h.ensure()
        let claude = try String(contentsOf: h.url.appendingPathComponent("CLAUDE.md"), encoding: .utf8)
        #expect(claude.contains("PATROL-ACTIONS.md") && !claude.contains("HEARTBEAT.md の手順"))
        #expect(claude.contains("あなたには届かない\n\n## 置き場所\n- x\n"))
    }

    @Test func eachKindKeepsItsOwnLog() throws {
        let h = try home()
        defer { try? FileManager.default.removeItem(at: h.url) }
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let f = PatrolFinding(id: "x-improve", kind: .improve, at: at, reasons: ["定時"], text: "日報を毎日手で書いてる。\nスキルにする？")
        try h.appendPatrolLog(Patrol.logLine(suggested: f), kind: .improve)
        try h.appendPatrolLog(Patrol.logLine(answered: f, answer: "今はいい", at: at), kind: .improve)
        let log = try String(contentsOf: h.url.appendingPathComponent("patrol-log/improve.md"), encoding: .utf8)
        #expect(log.contains("提案（定時）: 日報を毎日手で書いてる。 スキルにする？"))
        #expect(log.contains("返事「今はいい」") && log.contains("却下"))
        #expect(!FileManager.default.fileExists(atPath: h.url.appendingPathComponent("patrol-log/actions.md").path))
    }

    @Test func oldFindingsReadAsActions() throws {
        let json = #"{"id":"a","at":"2026-12-16T11:00:00Z","reasons":["定期"],"text":"t"}"#
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        #expect(try d.decode(PatrolFinding.self, from: Data(json.utf8)).kind == .actions)
    }
}
