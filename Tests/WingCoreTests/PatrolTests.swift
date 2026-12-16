import Foundation
import Testing
@testable import WingCore

private func home() throws -> AgentHome {
    let h = AgentHome(url: FileManager.default.temporaryDirectory.appendingPathComponent("wing-patrol-\(UUID().uuidString)"))
    try h.ensure()
    return h
}

@Suite struct PatrolTests {
    private func agent(_ text: String) -> TranscriptEntry { .message(ChatMessage(id: UUID().uuidString, speaker: .agent, text: text)) }

    @Test func outcomeIsTheLastReplyOnceTheTurnEnds() {
        let prompt = TranscriptEntry.message(ChatMessage(id: "p", speaker: .user, text: "[wing heartbeat] …"))
        #expect(Patrol.outcome(of: [prompt, agent("見回る")]) == nil)
        #expect(Patrol.outcome(of: [prompt, agent("見回る"), agent("HEARTBEAT_OK"), .turnEnded]) == .ok)
        #expect(Patrol.outcome(of: [prompt, agent("見回る"), agent("t81 が止まってる。見てくる？"), .turnEnded]) == .finding("t81 が止まってる。見てくる？"))
        #expect(Patrol.outcome(of: [prompt, .turnEnded]) == .ok)
    }

    @Test func launchesAPatrolTerminalInTheHomeWithThePrompt() throws {
        let h = try home()
        defer { try? FileManager.default.removeItem(at: h.url) }
        let args = Patrol.launchArguments(home: h, prompt: "[wing heartbeat] x")
        let path = h.url.standardizedFileURL.path
        #expect(args == ["run", "--bg", "--json", "--no-parent", "--name", "wing-patrol", "--label", "wing.patrol=\(path)",
                         "--cwd", path, "--", "claude", "[wing heartbeat] x"])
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
        #expect(line == "- 14:15 リードの返事: 今はいい（14:05 の提案「done が15件残ってる。」） → 却下。同じ提案を繰り返さない")
        try h.appendJournal(line, at: at)
        try h.appendJournal("- 2行目", at: at)
        let journal = try String(contentsOf: h.url.appendingPathComponent("journal/2026-12-16.md"), encoding: .utf8)
        #expect(journal == "# 2026-12-16\n\(line)\n- 2行目\n")
        #expect(Patrol.acceptMessage(f).hasPrefix("[見回りの提案]"))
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
        let h = AgentHome(url: FileManager.default.temporaryDirectory.appendingPathComponent("wing-patrol-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: h.url) }
        try FileManager.default.createDirectory(at: h.url, withIntermediateDirectories: true)
        let legacy = "# wing\n\n## スキル\n- s\n\n## 見回り（heartbeat）\n「[wing heartbeat]」で始まるメッセージは、wing アプリが送る定期の見回りの合図で、リードの発言ではない。\n- 古い\n"
        try legacy.write(to: h.url.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        try h.ensure()
        try h.ensure()
        let claude = try String(contentsOf: h.url.appendingPathComponent("CLAUDE.md"), encoding: .utf8)
        #expect(claude.hasPrefix("# wing\n\n## スキル\n- s\n\n## 見回り（heartbeat）\n見回りは、"))
        #expect(!claude.contains("- 古い"))
        #expect(claude.components(separatedBy: "## 見回り（heartbeat）").count == 2)
        #expect(claude.contains("wing-patrol"))
    }
}
