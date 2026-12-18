import Foundation
import Testing
@testable import KazamiCore

@Suite struct ReloadPromptTests {
    @Test func timelineKeepsOnlyTimedLinesFromTheEnd() {
        let journal = """
        # 2026-12-17

        ## 13:53 待ちの巡回（定期）
        1. 他のエージェント: blocked なし
        - 提案: なし
        - 13:56 リード「ログイン画面を直して」→ t15p に依頼
        - 13:57 t17p のテスト実行をリードの許可で通した
        ## 13:58 待ちの巡回
        - 11:46〜 リードの返事を待っていた
        """
        #expect(ReloadPrompt.timeline(fromJournal: journal) == [
            "- 13:56 リード「ログイン画面を直して」→ t15p に依頼",
            "- 13:57 t17p のテスト実行をリードの許可で通した",
            "- 11:46〜 リードの返事を待っていた",
        ])
    }

    @Test func timelineIsLimitedToTheLatestLinesAndCharacters() {
        let journal = (0..<30).map { String(format: "- 10:%02d 出来事%d", $0, $0) }.joined(separator: "\n")
        let lines = ReloadPrompt.timeline(fromJournal: journal)
        #expect(lines.count == 15)
        #expect(lines.first == "- 10:15 出来事15")
        #expect(lines.last == "- 10:29 出来事29")

        let long = (0..<15).map { "- 11:\(10 + $0) " + String(repeating: "あ", count: 300) }.joined(separator: "\n")
        let cut = ReloadPrompt.timeline(fromJournal: long)
        #expect(cut.joined(separator: "\n").count <= 2500)
        #expect(cut.last?.hasPrefix("- 11:24") == true)
    }

    @Test func emptyJournalGivesNoTimeline() {
        #expect(ReloadPrompt.timeline(fromJournal: "").isEmpty)
    }

    @Test func resumeCarriesHandoffAndTimeline() {
        let text = ReloadPrompt.resume(handoff: "- 子 fix-login（t17p）: PR #3 の CI 待ち\n", timeline: ["- 13:57 テスト実行を通した"])
        #expect(ReloadPrompt.isPrompt(text))
        #expect(text.contains("## 引き継ぎ\n- 子 fix-login（t17p）: PR #3 の CI 待ち"))
        #expect(text.contains("## 今日の journal（時刻つきの行の直近）\n- 13:57 テスト実行を通した"))
    }

    @Test func resumeSaysWhenNoHandoffWasWritten() {
        let text = ReloadPrompt.resume(handoff: nil, timeline: [])
        #expect(text.contains("（書かれなかった）"))
        #expect(!text.contains("## 今日の journal"))
    }

    @Test func resumeWrappedAsPastedContentIsStillANote() {
        let resume = ReloadPrompt.resume(handoff: "- 子 x\n- 返事待ち y", timeline: ["- 13:57 z"])
        let wrapped = "\n\n<pasted_content id=\"ab12\">\n\(resume)\n</pasted_content id=\"ab12\">\n"
        let user = try! JSONSerialization.data(withJSONObject: ["type": "user", "uuid": "u", "message": ["role": "user", "content": wrapped]])
        let queued = try! JSONSerialization.data(withJSONObject: ["type": "queue-operation", "operation": "enqueue", "content": wrapped])
        var c = Conversation()
        c.apply(TranscriptDecoder.decode(line: queued) + TranscriptDecoder.decode(line: user))
        #expect(c.pending.isEmpty)
        #expect(c.lastUserMessageAt == nil)
        #expect(c.messages.map(\.text) == ["読み直して、引き継ぎを渡しました"])
    }

    @Test func chatShowsANoteInsteadOfThePrompts() {
        var c = Conversation()
        c.apply([
            .queued(ReloadPrompt.handoffRequest(path: "/h/.kazami/handoff.md")),
            .message(ChatMessage(id: "u1", speaker: .user, text: ReloadPrompt.handoffRequest(path: "/h/.kazami/handoff.md"))),
            .message(ChatMessage(id: "a1", speaker: .agent, text: "引き継ぎを書いた")),
            .message(ChatMessage(id: "u2", speaker: .user, text: ReloadPrompt.resume(handoff: "x", timeline: []))),
        ])
        #expect(c.pending.isEmpty)
        #expect(c.lastUserMessageAt == nil)
        #expect(c.messages.map(\.speaker) == [.note, .agent, .note])
        #expect(c.messages.map(\.text) == ["読み直す前に引き継ぎを書いてもらっています", "引き継ぎを書いた", "読み直して、引き継ぎを渡しました"])
    }
}

@Suite struct ReloadFlowTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test func clearsOnceTheHandoffIsWrittenAndTheTurnIsOver() {
        var flow = ReloadFlow(requestedAt: t0, sessionBefore: "old")
        #expect(flow.step(now: t0 + 5, handoffModified: t0 - 60, agentIdle: true, sessionID: "old") == nil)
        #expect(flow.step(now: t0 + 10, handoffModified: t0 + 8, agentIdle: false, sessionID: "old") == nil)
        #expect(flow.step(now: t0 + 12, handoffModified: t0 + 8, agentIdle: true, sessionID: "old") == .clear(handoffWritten: true))
    }

    @Test func clearsWithoutAHandoffAfterTheTimeout() {
        var flow = ReloadFlow(requestedAt: t0, sessionBefore: "old")
        #expect(flow.step(now: t0 + 179, handoffModified: nil, agentIdle: false, sessionID: "old") == nil)
        #expect(flow.step(now: t0 + 180, handoffModified: nil, agentIdle: false, sessionID: "old") == .clear(handoffWritten: false))
    }

    @Test func resumesWhenTheNewSessionIsReady() {
        var flow = ReloadFlow(requestedAt: t0, sessionBefore: "old")
        _ = flow.step(now: t0 + 10, handoffModified: t0 + 9, agentIdle: true, sessionID: "old")
        #expect(flow.step(now: t0 + 11, handoffModified: t0 + 9, agentIdle: true, sessionID: "old") == nil)
        #expect(flow.step(now: t0 + 12, handoffModified: t0 + 9, agentIdle: false, sessionID: "new") == nil)
        #expect(flow.step(now: t0 + 13, handoffModified: t0 + 9, agentIdle: true, sessionID: "new") == .resume)
    }

    @Test func resumesAfterTheTimeoutWhenNoNewSessionIsSeen() {
        var flow = ReloadFlow(requestedAt: t0, sessionBefore: nil)
        _ = flow.step(now: t0 + 10, handoffModified: t0 + 9, agentIdle: true, sessionID: nil)
        #expect(flow.step(now: t0 + 29, handoffModified: nil, agentIdle: true, sessionID: nil) == nil)
        #expect(flow.step(now: t0 + 30, handoffModified: nil, agentIdle: true, sessionID: nil) == .resume)
    }

    @Test func doesNotResumeIntoABusyAgentAndGivesUpAtLast() {
        var flow = ReloadFlow(requestedAt: t0, sessionBefore: "old")
        _ = flow.step(now: t0 + 180, handoffModified: nil, agentIdle: false, sessionID: "old")
        #expect(flow.step(now: t0 + 400, handoffModified: nil, agentIdle: false, sessionID: "old") == nil)
        #expect(flow.step(now: t0 + 480, handoffModified: nil, agentIdle: false, sessionID: "old") == .giveUp)
    }
}

@Suite struct CallNameTests {
    @Test func promptsCallTheUserByUserName() {
        #expect(ReloadPrompt.handoffRequest(path: "/h", user: "ハルさん").contains("ハルさんが「人格と記憶を読み直す」を押した"))
        #expect(ReloadPrompt.resume(handoff: nil, timeline: [], user: "ハルさん").contains("ハルさんが「人格と記憶を読み直す」"))
        #expect(HeartbeatPrompt.make(kind: .actions, now: Date(), reasons: ["定期"], user: "ハルさん").contains("ハルさんの判断待ち"))
        #expect(RoutinePrompt.briefing(now: Date(), user: "ハルさん").contains("ハルさんと初めて会う"))
        #expect(RoutinePrompt.routine(Routine(template: RoutineCatalog.all[0], enabled: true), now: Date(), user: "ハルさん").contains("ハルさんに届く"))
    }

    @Test func callNameFallsBackToユーザー() {
        #expect(AgentConfig(userName: "ハルさん").callName == "ハルさん")
        #expect(AgentConfig(userName: nil).callName == "ユーザー")
        #expect(AgentConfig(userName: "  ").callName == "ユーザー")
    }

    @Test func noTemplateOrPromptSaysリード() {
        let texts = [Templates.claudeMD, Templates.patrolActions, Templates.patrolImprove, Templates.soul(name: "カザミ"),
                     ReloadPrompt.handoffRequest(path: "/h"), ReloadPrompt.resume(handoff: nil, timeline: []),
                     HeartbeatPrompt.make(kind: .actions, now: Date(), reasons: ["定期"]),
                     HeartbeatPrompt.make(kind: .improve, now: Date(), reasons: ["定時"]),
                     RoutinePrompt.briefing(now: Date())] + RoutineCatalog.all.map { RoutinePrompt.routine(Routine(template: $0, enabled: true), now: Date()) }
        for t in texts { #expect(!t.contains("リード") && !t.contains("結論ファースト")) }
    }

    @Test func homeWritesTheCallNameAndKeepsItCurrent() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let home = AgentHome(url: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try home.saveConfig(AgentConfig(userName: "ハルさん"))
        try home.ensure()
        #expect(try String(contentsOf: dir.appendingPathComponent("CLAUDE.md"), encoding: .utf8).contains("@soul.md\n@.kazami/user.md\n"))
        #expect(try String(contentsOf: dir.appendingPathComponent(".kazami/user.md"), encoding: .utf8).contains("「ハルさん」と呼ぶ"))
        try home.saveConfig(AgentConfig(userName: nil))
        #expect(try String(contentsOf: dir.appendingPathComponent(".kazami/user.md"), encoding: .utf8).contains("「ユーザー」と呼ぶ"))
    }

    @Test func anOlderCLAUDEmdGetsTheImport() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try "# kazami\n\n@soul.md\n@memory/MEMORY.md\n".write(to: dir.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        try AgentHome(url: dir).ensure()
        let md = try String(contentsOf: dir.appendingPathComponent("CLAUDE.md"), encoding: .utf8)
        #expect(md.hasPrefix("# kazami\n\n@soul.md\n@.kazami/user.md\n@memory/MEMORY.md\n"))
    }
}
