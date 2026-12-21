import Foundation
import Testing
@testable import KazamiCore

private func line(_ json: String) -> Data { Data(json.utf8) }

private func texts(_ entries: [TranscriptEntry]) -> [String] {
    entries.compactMap {
        if case .message(let m) = $0 { return m.text }
        return nil
    }
}

@Suite struct TranscriptDecoderTests {
    @Test func userPromptBecomesUserMessage() {
        let entries = TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"u1","timestamp":"2026-12-16T09:25:22.017Z","message":{"role":"user","content":"1+1は？"}}"#))
        guard case .message(let m) = entries.first else { Issue.record("no message"); return }
        #expect(m.id == "u1")
        #expect(m.speaker == .user)
        #expect(m.text == "1+1は？")
        #expect(m.timestamp != nil)
    }

    @Test func assistantKeepsOnlyTextBlocks() {
        let entries = TranscriptDecoder.decode(line: line(#"{"type":"assistant","uuid":"a1","message":{"role":"assistant","content":[{"type":"thinking","thinking":"hmm"},{"type":"text","text":"2です。"},{"type":"tool_use","name":"Bash"}]}}"#))
        #expect(entries == [.message(ChatMessage(id: "a1#1", speaker: .agent, text: "2です。"))])
    }

    @Test func toolResultsMetaAndSidechainAreHidden() {
        #expect(TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"u","message":{"content":[{"type":"tool_result","content":"ok"}]}}"#)).isEmpty)
        #expect(TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"u","isMeta":true,"message":{"content":[{"type":"text","text":"Base directory for this skill"}]}}"#)).isEmpty)
        #expect(TranscriptDecoder.decode(line: line(#"{"type":"assistant","uuid":"a","isSidechain":true,"message":{"content":[{"type":"text","text":"sub"}]}}"#)).isEmpty)
        #expect(TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"u","message":{"content":"<local-command-stdout></local-command-stdout>"}}"#)).isEmpty)
    }

    @Test func promptCommandShowsAsANoteWithItsArguments() {
        let entries = TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"c1","message":{"role":"user","content":"<command-message>echo</command-message>\n<command-name>/echo</command-name>\n<command-args>hello world</command-args>"}}"#))
        #expect(entries == [.message(ChatMessage(id: "c1", speaker: .note, text: "/echo hello world"))])
    }

    @Test func aLoopWakingUpAgainIsNotShown() {
        #expect(TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"l1","turnOrigin":"scheduled","message":{"role":"user","content":"<command-message>loop</command-message>\n<command-name>/loop</command-name>\n<command-args>check the PR</command-args>"}}"#)).isEmpty)
    }

    @Test func localCommandAndItsOutputShowAsNotes() {
        let command = TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"m1","message":{"role":"user","content":"<command-name>/model</command-name>\n            <command-message>model</command-message>\n            <command-args>sonnet</command-args>"}}"#))
        #expect(command == [.message(ChatMessage(id: "m1", speaker: .note, text: "/model sonnet"))])
        let output = TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"m2","message":{"role":"user","content":"<local-command-stdout>Set model to \u001b[1mSonnet 5.5\u001b[22m</local-command-stdout>"}}"#))
        #expect(output == [.message(ChatMessage(id: "m2", speaker: .note, text: "Set model to Sonnet 5.5"))])
    }

    @Test func localCommandLoggedAsSystemLinesShowsToo() {
        let command = TranscriptDecoder.decode(line: line(#"{"type":"system","uuid":"s1","isMeta":false,"content":"<command-name>/model</command-name>\n            <command-message>model</command-message>\n            <command-args></command-args>"}"#))
        #expect(command == [.message(ChatMessage(id: "s1", speaker: .note, text: "/model"))])
        let output = TranscriptDecoder.decode(line: line(#"{"type":"system","uuid":"s2","content":"<local-command-stdout>Kept model as `Haiku 5.5`</local-command-stdout>"}"#))
        #expect(output == [.message(ChatMessage(id: "s2", speaker: .note, text: "Kept model as `Haiku 5.5`"))])
        #expect(TranscriptDecoder.decode(line: line(#"{"type":"system","uuid":"s3","content":"Hook ran"}"#)).isEmpty)
    }

    @Test func compactSummaryBecomesANoteInsteadOfTheUsersWords() {
        let entries = TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"c1","isCompactSummary":true,"isVisibleInTranscriptOnly":true,"message":{"role":"user","content":"This session is being continued from a previous conversation that ran out of context."}}"#))
        #expect(entries == [.message(ChatMessage(id: "c1", speaker: .note, text: "会話を要約した"))])
    }

    @Test func backgroundTaskNoticesAreNeitherSaidNorQueued() {
        let notice = #"<task-notification>\n<task-id>bq1</task-id>\n<status>completed</status>\n</task-notification>"#
        #expect(TranscriptDecoder.decode(line: line(#"{"type":"queue-operation","operation":"enqueue","content":"\#(notice)"}"#)).isEmpty)
        #expect(TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"u","queueSkipAttachments":true,"message":{"role":"user","content":"\#(notice)"}}"#)).isEmpty)
    }

    @Test func unknownTypesAndBrokenLinesAreIgnored() {
        #expect(TranscriptDecoder.decode(line: line(#"{"type":"ai-title","aiTitle":"x"}"#)).isEmpty)
        #expect(TranscriptDecoder.decode(line: line("{not json")).isEmpty)
    }

    @Test func hcFromTagBecomesPeerMessage() {
        let entries = TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"u","message":{"content":"<hc from=\"t15v kazami\">了解とだけ返して</hc>"}}"#))
        #expect(entries == [.message(ChatMessage(id: "u", speaker: .peer("t15v kazami"), text: "了解とだけ返して"))])
    }

    @Test func hcNotesAreSplitFromUserText() {
        let entries = TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"u","message":{"content":"いいなまえないね<hc>t15r exited (exit 0). Read: hc read t15r</hc>"}}"#))
        #expect(entries == [
            .message(ChatMessage(id: "u", speaker: .user, text: "いいなまえないね")),
            .message(ChatMessage(id: "u#note0", speaker: .note, text: "t15r exited (exit 0). Read: hc read t15r")),
        ])
    }

    @Test func slashCommandIsANote() {
        let entries = TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"u","message":{"content":"<command-name>/clear</command-name>\n<command-message>clear</command-message>\n<command-args></command-args>"}}"#))
        #expect(entries == [.message(ChatMessage(id: "u", speaker: .note, text: "/clear"))])
    }

    @Test func interruptionMarkerIsANote() {
        let entries = TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"u","message":{"content":[{"type":"text","text":"[Request interrupted by user for tool use]"}]}}"#))
        #expect(entries == [.message(ChatMessage(id: "u", speaker: .note, text: "[Request interrupted by user for tool use]"))])
    }

    @Test func enqueueIsReportedAsQueued() {
        #expect(TranscriptDecoder.decode(line: line(#"{"type":"queue-operation","operation":"enqueue","content":"やっぱり5個"}"#)) == [.queued("やっぱり5個")])
        #expect(TranscriptDecoder.decode(line: line(#"{"type":"queue-operation","operation":"dequeue"}"#)).isEmpty)
    }

    @Test func queuedChildReportIsNotShownAsPending() {
        #expect(TranscriptDecoder.decode(line: line(#"{"type":"queue-operation","operation":"enqueue","content":"<hc from=\"t1 x\">了解して</hc>"}"#)).isEmpty)
        #expect(TranscriptDecoder.decode(line: line(#"{"type":"queue-operation","operation":"enqueue","content":"\n<pasted_content id=\"ab12\">\n<hc from=\"t1 x\">長い報告</hc>\n</pasted_content id=\"ab12\">\n"}"#)).isEmpty)
        #expect(TranscriptDecoder.decode(line: line(#"{"type":"queue-operation","operation":"enqueue","content":"[kazami 読み直し] 引き継ぎを書いて"}"#)).isEmpty)
    }

    @Test func queuedHCNoticeLeavesNoPending() {
        var c = Conversation()
        c.apply(TranscriptDecoder.decode(line: line(#"{"type":"queue-operation","operation":"enqueue","content":"<hc>t186 review-bot is blocked (permission). See: hc read t186</hc>"}"#))
              + TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"u","message":{"content":"<hc>t186 review-bot is blocked (permission). See: hc read t186</hc>"}}"#)))
        #expect(c.pending.isEmpty)
        #expect(c.messages.map(\.text) == ["t186 review-bot is blocked (permission). See: hc read t186"])
    }

    @Test func longChildReportWrappedAsPastedContentIsAPeerMessage() {
        let entries = TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"u","message":{"content":"\n\n<pasted_content id=\"9c00\">\n<hc from=\"t17v review-bot\">【提案】\n■ 流れ</hc>\n</pasted_content id=\"9c00\">\n"}}"#))
        #expect(entries == [.message(ChatMessage(id: "u", speaker: .peer("t17v review-bot"), text: "【提案】\n■ 流れ"))])
    }

    @Test func acceptedPatrolSuggestionIsKazamisRequestNotTheLeads() {
        let wrapped = "\n\n<pasted_content id=\"9c00\">\n[見回りの提案] 会議の前の準備の提案に、リードが「やって」と答えた。実行して。\n\n16:00 から定例\n</pasted_content id=\"9c00\">\n"
        let user = try! JSONSerialization.data(withJSONObject: ["type": "user", "uuid": "u", "message": ["role": "user", "content": wrapped]])
        let queued = try! JSONSerialization.data(withJSONObject: ["type": "queue-operation", "operation": "enqueue", "content": wrapped])
        #expect(TranscriptDecoder.decode(line: queued).isEmpty)
        let entries = TranscriptDecoder.decode(line: user)
        #expect(entries == [.message(ChatMessage(id: "u", speaker: .app, text: "[見回りの提案] 会議の前の準備の提案に、リードが「やって」と答えた。実行して。\n\n16:00 から定例"))])
        var c = Conversation()
        c.apply(entries)
        #expect(c.lastUserMessageAt == nil)
    }

    @Test func leadsLongMessageWrappedAsPastedContentClearsItsPending() {
        var c = Conversation()
        c.addPending("1行目\n2行目\n3行目")
        let wrapped = "\n\n<pasted_content id=\"ab\">\n1行目\n2行目\n3行目\n</pasted_content id=\"ab\">\n"
        let user = try! JSONSerialization.data(withJSONObject: ["type": "user", "uuid": "u", "message": ["role": "user", "content": wrapped]])
        c.apply(TranscriptDecoder.decode(line: user))
        #expect(c.pending.isEmpty)
        #expect(c.messages.map(\.text) == ["1行目\n2行目\n3行目"])
        #expect(c.messages.map(\.speaker) == [.user])
    }

    @Test func leadTextAroundAPastedReportStaysTheLeadsMessage() {
        let entries = TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"u","message":{"content":"これ見て <pasted_content id=\"1\"><hc from=\"t1 x\">報告</hc></pasted_content id=\"1\">"}}"#))
        #expect(entries.count == 1)
        if case .message(let m) = entries.first { #expect(m.speaker == .user) }
    }
}

@Suite struct LineBufferTests {
    @Test func holdsPartialLineUntilNewline() {
        var buffer = LineBuffer()
        #expect(buffer.append(Data("ab".utf8)).isEmpty)
        #expect(buffer.append(Data("c\nde\n\nf".utf8)) == [Data("abc".utf8), Data("de".utf8)])
        #expect(buffer.append(Data("\n".utf8)) == [Data("f".utf8)])
    }
}

@Suite struct TranscriptTailTests {
    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("kazami-\(UUID().uuidString).jsonl")
    }

    private func userLine(_ id: String, _ text: String) -> String {
        #"{"type":"user","uuid":"\#(id)","message":{"content":"\#(text)"}}"# + "\n"
    }

    @Test func readsExistingThenAppendedLines() throws {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url) }
        try userLine("1", "first").write(to: url, atomically: true, encoding: .utf8)
        let tail = TranscriptTail(url: url)
        #expect(texts(tail.poll()) == ["first"])
        #expect(tail.poll().isEmpty)

        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        let second = userLine("2", "second")
        try handle.write(contentsOf: Data(second.prefix(10).utf8))
        #expect(tail.poll().isEmpty)
        try handle.write(contentsOf: Data(second.dropFirst(10).utf8))
        try handle.close()
        #expect(texts(tail.poll()) == ["second"])
    }

    @Test func initialReadStartsNearTheEndOfLargeFiles() throws {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let content = (1...50).map { userLine("\($0)", "message \($0)") }.joined()
        try content.write(to: url, atomically: true, encoding: .utf8)
        let tail = TranscriptTail(url: url, initialBytes: UInt64(userLine("50", "message 50").utf8.count * 2 + 5))
        #expect(texts(tail.poll()) == ["message 49", "message 50"])
    }
}

@Suite struct SessionLocatorTests {
    @Test func findsTranscriptFromPid() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("kazami-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let fm = FileManager.default
        try fm.createDirectory(at: home.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        try fm.createDirectory(at: home.appendingPathComponent("projects/-a-b"), withIntermediateDirectories: true)
        try fm.createDirectory(at: home.appendingPathComponent("projects/-c-d"), withIntermediateDirectories: true)
        try #"{"pid":42,"sessionId":"s-1","cwd":"/c/d"}"#.write(to: home.appendingPathComponent("sessions/42.json"), atomically: true, encoding: .utf8)
        try "".write(to: home.appendingPathComponent("projects/-a-b/s-0.jsonl"), atomically: true, encoding: .utf8)
        try "".write(to: home.appendingPathComponent("projects/-c-d/s-1.jsonl"), atomically: true, encoding: .utf8)

        let url = SessionLocator.transcriptURL(pid: 42, claudeHome: home)
        #expect(url?.lastPathComponent == "s-1.jsonl")
        #expect(url?.deletingLastPathComponent().lastPathComponent == "-c-d")
        #expect(SessionLocator.transcriptURL(pid: 7, claudeHome: home) == nil)
    }

    @Test func descendantsAreListedBreadthFirstFromRoot() {
        let table = [(pid: 10, ppid: 1), (pid: 20, ppid: 10), (pid: 30, ppid: 20), (pid: 21, ppid: 10), (pid: 99, ppid: 1)]
        #expect(SessionLocator.descendants(of: 10, in: table) == [10, 20, 21, 30])
    }

    @Test func firstSessionSkipsPidsWithoutSessionFile() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("kazami-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        try #"{"pid":30,"sessionId":"s-30"}"#.write(to: home.appendingPathComponent("sessions/30.json"), atomically: true, encoding: .utf8)
        #expect(SessionLocator.firstSession(pids: [10, 20, 30], claudeHome: home) == "s-30")
    }

    @Test func messageAbsorbedMidTurnArrivesAsAttachment() {
        let lines = [
            #"{"type":"queue-operation","operation":"enqueue","timestamp":"2026-12-16T11:42:55.535Z","content":"今日の予定を教えて"}"#,
            #"{"type":"queue-operation","operation":"remove","timestamp":"2026-12-16T11:43:09.457Z","content":"今日の予定を教えて","reason":"absorbed_mid_turn"}"#,
            #"{"isSidechain":false,"attachment":{"type":"queued_command","prompt":"今日の予定を教えて","commandMode":"prompt"},"type":"attachment","uuid":"e8d1","timestamp":"2026-12-16T11:42:55.519Z"}"#,
            #"{"isSidechain":false,"attachment":{"type":"queued_command","prompt":"<task-notification>done</task-notification>","commandMode":"task-notification"},"type":"attachment","uuid":"e8d2"}"#,
            #"{"isSidechain":false,"attachment":{"type":"queued_command","prompt":"<hc from=\"t16n child\">終わった</hc>","commandMode":"prompt"},"type":"attachment","uuid":"e8d3"}"#,
        ]
        var c = Conversation()
        c.addPending("今日の予定を教えて")
        c.apply(lines.flatMap { TranscriptDecoder.decode(line: Data($0.utf8)) })
        #expect(c.pending.isEmpty)
        #expect(c.messages.map(\.text) == ["今日の予定を教えて", "終わった"])
        #expect(c.messages.first?.speaker == .user)
        #expect(c.messages.last?.speaker == .peer("t16n child"))
    }
}

@Suite struct FoldedPreviewTests {
    func preview(_ text: String) -> String? {
        ChatMessage(id: "m", speaker: .peer("t1 x"), text: text).foldedPreview(maxCharacters: 10)
    }

    @Test func shortReportIsShownWhole() {
        #expect(preview("終わった") == nil)
    }

    @Test func longReportShowsItsFirstLine() {
        #expect(preview("\n【完了】直した\n\n詳細はこう") == "【完了】直した")
        #expect(preview("結論: 通った\n- ci pass") == "結論: 通った")
        #expect(preview("一行だけど長すぎる報告です") == "一行だけど長すぎる報…")
    }
}

@Suite struct AgentMessageTests {
    private let frame = #"Another Claude session sent a message:\n<agent-message from=\"a1b2c3\">\n[Subagent hand-back] The text below is the final report of a subagent. The report follows:\n  結論: 直した。\n  \n  - テストを足した\n</agent-message>"#

    @Test func aSubagentHandBackIsTheSubagentsReportNotTheUsersWords() {
        let json = #"{"type":"user","uuid":"h1","isMeta":true,"message":{"role":"user","content":"\#(frame)"},"origin":{"kind":"peer","from":"a1b2c3","handback":true,"handbackReportText":"結論: 直した。\n\n- テストを足した","name":"review-bot"}}"#
        let entries = TranscriptDecoder.decode(line: line(json))
        #expect(entries == [.message(ChatMessage(id: "h1", speaker: .peer("サブエージェント（review-bot）"), text: "結論: 直した。\n\n- テストを足した"))])
    }

    @Test func withoutTheReportTextTheFrameIsTakenOff() {
        let json = #"{"type":"user","uuid":"h1","isMeta":true,"message":{"role":"user","content":"\#(frame)"},"origin":{"kind":"peer","from":"a1b2c3"}}"#
        #expect(TranscriptDecoder.decode(line: line(json)) == [.message(ChatMessage(id: "h1", speaker: .peer("サブエージェント"), text: "結論: 直した。\n\n- テストを足した"))])
    }

    @Test func aQueuedAgentMessageIsNotTheUsersPendingMessage() {
        let queued = #"{"type":"queue-operation","operation":"enqueue","content":"<agent-message from=\"a1b2c3\">\n[Subagent hand-back] …\n</agent-message>"}"#
        #expect(TranscriptDecoder.decode(line: line(queued)).isEmpty)
        let prefaced = #"{"type":"queue-operation","operation":"enqueue","content":"\#(frame)"}"#
        #expect(TranscriptDecoder.decode(line: line(prefaced)).isEmpty)
    }

    @Test func anAgentMessageWithoutAnOriginStillShowsAsTheSubagents() {
        let json = #"{"type":"user","uuid":"u","message":{"role":"user","content":"\#(frame)"}}"#
        #expect(TranscriptDecoder.decode(line: line(json)) == [.message(ChatMessage(id: "u", speaker: .peer("サブエージェント"), text: "結論: 直した。\n\n- テストを足した"))])
    }

    @Test func otherLinesThatNobodyTypedStayOutOfTheChat() {
        #expect(TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"u","message":{"role":"user","content":"x"},"origin":{"kind":"system"}}"#)).isEmpty)
        #expect(TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"u","isMeta":true,"message":{"role":"user","content":"x"},"origin":{"kind":"human"}}"#)).isEmpty)
        #expect(texts(TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"u","message":{"role":"user","content":"こんにちは"},"origin":{"kind":"human"}}"#))) == ["こんにちは"])
    }
}
