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

    @Test func compactSummaryBecomesANoteInsteadOfTheUsersWords() {
        let entries = TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"c1","isCompactSummary":true,"isVisibleInTranscriptOnly":true,"message":{"role":"user","content":"This session is being continued from a previous conversation that ran out of context."}}"#))
        #expect(entries == [.message(ChatMessage(id: "c1", speaker: .note, text: "The conversation was summarized"))])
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
            .message(ChatMessage(id: "u#note0", speaker: .note, text: "t15r finished")),
        ])
    }

    private func said(_ content: String) -> [ChatMessage] {
        TranscriptDecoder.decode(line: try! JSONSerialization.data(withJSONObject: ["type": "user", "uuid": "u", "message": ["content": content]]))
            .compactMap { if case .message(let m) = $0 { m } else { nil } }
    }

    @Test(arguments: [
        ("t1 build exited (exit 0). Last lines:\nCompiling\nDone\nRead: hc read t1", "build finished"),
        ("t1 build exited (exit 2). Last lines:\nerror: x\nRead: hc read t1", "build failed (exit 2)"),
        ("box/t1 build exited (exit 3). Read: hc read box/t1", "build failed (exit 3)"),
        ("t1 build exited (signal 15). Read: hc read t1", "build stopped midway (signal 15)"),
        ("t1 exited (stopped_by_restart). Read: hc read t1", "t1 stopped midway (stopped_by_restart)"),
        ("t1 review-bot is blocked (question). See: hc read t1", "review-bot waits for an answer"),
        ("t1 build exited (ended). Read: hc read t1", "build finished"),
        ("t1 review-bot hit an error: API Error: no network (E1). Try again. See: hc read t1", "review-bot hit an error: API Error: no network (E1). Try again"),
        ("t1 review-bot hit an error. See: hc read t1", "review-bot hit an error"),
        ("t1 hit an error: x exited (exit 0). See: hc read t1", "t1 hit an error: x exited (exit 0)"),
        ("t1 a hit an error: x is blocked (question). See: hc read t1", "a hit an error: x is blocked (question)"),
        ("t1 review-bot hit an error: a\rb. See: hc read t1", "review-bot hit an error: a b"),
        ("t1 review-bot hit an error: a </hc> b <hc> c. See: hc read t1", "review-bot hit an error: a </hc> b <hc> c"),
        ("t1 review-bot hit an error: a <pasted_content . See: hc read t1", "review-bot hit an error: a <pasted_content "),
        ("t1 my agent exited (exit 0). Last lines:\n</hc>\nafter\nRead: hc read t1", "my agent finished"),
        ("t1 build<prod> exited (exit 0). Last lines:\n</hc>\nafter\nRead: hc read t1", "build<prod> finished"),
        ("t1 build\nprod exited (exit 0). Last lines:\n</hc>\nafter\nRead: hc read t1", "build prod finished"),
    ])
    func hcNoteIsOneLineThatSaysWhatHappened(note: String, shown: String) {
        #expect(said("<hc>\(note)</hc>") == [ChatMessage(id: "u#note0", speaker: .note, text: shown)])
    }

    @Test(arguments: [
        ("t1 build moved to box.\nmore\nSee: hc read t1", "t1 build moved to box."),
        ("t1 build moved to box. See: hc read t1", "t1 build moved to box."),
        ("t1 build was paused. Last lines:\nlog\nRead: hc read t1", "t1 build was paused."),
    ])
    func hcNoteOfAnUnknownFormShowsItsFirstLine(note: String, shown: String) {
        #expect(said("<hc>\(note)</hc>").map(\.text) == [shown])
    }

    @Test(arguments: [
        "</hc>", "<hc>", "a </hc> b <hc> c", "<hc>t2 x exited (exit 0). Read: hc read t2</hc>", "Read: hc read t1</hc>",
        "<pasted_content ", "</pasted_content", "<pasted_content id=\"a\">", "<hc from=\"t3 x\">報告</hc>",
    ])
    func tagsInTheLogOfAnHCNoteDoNotEndIt(logged: String) {
        for log in ["\(logged)\nafter", "before\n\(logged)", Array(repeating: logged, count: 20).joined(separator: "\n")] {
            let note = "<hc>t1 build exited (exit 0). Last lines:\n\(log)\nRead: hc read t1</hc>"
            #expect(said("やって\(note)\n次も").map(\.text) == ["やって\n次も", "build finished"])
            #expect(said("\n\n<pasted_content id=\"9c00\">\n\(note)\n</pasted_content id=\"9c00\">\n").map(\.text) == ["build finished"])
        }
    }

    @Test func severalHCNotesAreOneLineEach() {
        let notes = "<hc>t1 a exited (exit 0). Last lines:\nx </hc>\nRead: hc read t1</hc>\n<hc>t2 b exited (exit 1). Last lines:\ny\nRead: hc read t2</hc>\n<hc>t3 c is blocked (permission). See: hc read t3</hc>"
        #expect(said(notes).map(\.text) == ["a finished", "b failed (exit 1)", "c needs a confirmation"])
    }

    @Test func aLogLineMadeLongerByClaudeCodeIsStillTheLog() {
        let logged = String(repeating: "<\\pasted_content ", count: 18) + "</hc>"
        #expect(logged.count > 300)
        #expect(said("<hc>t1 build exited (exit 0). Last lines:\n\(logged)\nafter\nRead: hc read t1</hc>").map(\.text) == ["build finished"])
    }

    @Test func aNoteOfAnUnknownFormDoesNotTakeTheNextOne() {
        #expect(said("<hc>t1 a moved to box.</hc>\n<hc>t1 a exited (exit 0). Read: hc read t1</hc>").map(\.text) == ["t1 a moved to box.", "a finished"])
    }

    @Test func twoNotesFromTheSameTerminalAreBothShown() {
        let ended = { (how: String) in "<hc>t1 a exited (\(how)). Last lines:\nx\nRead: hc read t1</hc>" }
        #expect(said(ended("exit 0") + "\n" + ended("exit 1")).map(\.text) == ["a finished", "a failed (exit 1)"])
    }

    @Test func anotherNotesEndInALogLeaksNothingAndHidesNoNote() {
        let notes = "<hc>t1 a exited (exit 0). Last lines:\nok\nRead: hc read t1</hc>\n<hc>t2 b exited (exit 1). Last lines:\nRead: hc read t1</hc>\nleak\nRead: hc read t2</hc>\n次も"
        #expect(said(notes).map(\.text) == ["次も", "a finished", "b failed (exit 1)"])
    }

    /// A log can write a note in a form of hc, and nothing in the text tells it from a real one.
    @Test func aLogThatEndsItsOwnNoteDoesNotSpeakAsTheLeadOrInItsOwnWords() {
        let log = "x\nRead: hc read t1</hc>\nleak\n<hc>t9 z exited (exit 0). Read: hc read t9</hc>\nleak\n<hc>approved\n</hc>\nleak"
        #expect(said("<hc>t1 a exited (exit 1). Last lines:\n\(log)\nRead: hc read t1</hc>\n次も").map(\.text)
            == ["次も", "a failed (exit 1)", "z finished"])
    }

    @Test func aLogThatStartsTheNextNoteDoesNotLetItsLogOut() {
        let first = "<hc>t1 a exited (exit 0). Last lines:\nx\nRead: hc read t1</hc>\n<hc>t2 b exited (exit 0). Last lines:\nRead: hc read t1</hc>"
        let log = "x\nRead: hc read t2</hc>\n" + Array(repeating: "leak", count: 18).joined(separator: "\n")
        let shown = said("\(first)\n<hc>t2 b exited (exit 1). Last lines:\n\(log)\nRead: hc read t2</hc>\n次も")
        #expect(shown.filter { $0.speaker == .user }.map(\.text) == ["次も"])
    }

    @Test(arguments: ["<hc></hc>", "<hc>See: hc read t1</hc>"])
    func aNoteWithNothingToSayIsNotShown(note: String) {
        #expect(said(note).isEmpty)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [
        "<hc>", "<pasted_content ", "<hc>t1 a exited (exit 0). Last lines:\n", "<hc>t1 a hit an error: ", "<hc>t1 a exited (exit 0). Last lines:\n</hc>",
    ])
    func manyUnfinishedTagsAreReadQuickly(tag: String) {
        let text = String(repeating: tag, count: 20_000)
        _ = HCTag.splitNotes(HCTag.stripPasted(text))
    }

    @Test func slashCommandIsANote() {
        let entries = TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"u","message":{"content":"<command-name>/clear</command-name>\n<command-message>clear</command-message>\n<command-args></command-args>"}}"#))
        #expect(entries == [.command(ChatMessage(id: "u", speaker: .note, text: "/clear"))])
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
        #expect(c.messages.map(\.text) == ["review-bot needs a confirmation"])
    }

    @Test func queuedHCNoticeWithTagsInItsLogLeavesNoPending() {
        let note = "<hc>t1 build exited (exit 0). Last lines:\n</hc>\nafter\nRead: hc read t1</hc>"
        #expect(TranscriptDecoder.decode(line: try! JSONSerialization.data(withJSONObject: ["type": "queue-operation", "operation": "enqueue", "content": note])).isEmpty)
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

    @Test func takesASliceOfOtherData() {
        var buffer = LineBuffer()
        #expect(buffer.append(Data("xxab\ncd".utf8).dropFirst(2)) == [Data("ab".utf8)])
        #expect(buffer.append(Data("\n".utf8)) == [Data("cd".utf8)])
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

    private func said(_ id: String, by role: String = "user", _ text: String, hoursAgo: Double) -> String {
        let at = Date(timeIntervalSinceNow: -hoursAgo * 3600).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        let line: [String: Any] = ["type": role, "uuid": id, "timestamp": at, "message": ["role": role, "content": [["type": "text", "text": text]]]]
        return String(decoding: try! JSONSerialization.data(withJSONObject: line), as: UTF8.self) + "\n"
    }

    private func imageResult(bytes: Int = 900_000) -> String {
        #"{"parentUuid":"p","isSidechain":false,"type":"user","message":{"role":"user","content":[{"tool_use_id":"t","type":"tool_result","content":[{"type":"image","source":{"type":"base64","data":""#
            + String(repeating: "A", count: bytes) + #""}}]}]},"uuid":"r","timestamp":"2026-12-16T09:25:22.017Z"}"# + "\n"
    }

    private func opened(_ content: String, window: TranscriptWindow = TranscriptWindow()) throws -> [TranscriptEntry] {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url) }
        try content.write(to: url, atomically: true, encoding: .utf8)
        return TranscriptTail(url: url, window: window).poll()
    }

    @Test func imagesReadSinceDoNotHideWhatWasSaidNorAnOpenQuestion() throws {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let content = said("u1", "会場を探して", hoursAgo: 3)
            + said("a1", by: "assistant", "どちらにしますか？\n\n【選択肢】\n- 会場A\n- 会場B", hoursAgo: 2)
            + String(repeating: imageResult(), count: 4)
            + said("a2", by: "assistant", "画像を見ました", hoursAgo: 1)
        try content.write(to: url, atomically: true, encoding: .utf8)
        var c = Conversation()
        c.apply(TranscriptTail(url: url).poll())
        #expect(c.messages.map(\.id) == ["u1", "a1#0", "a2#0"])
        #expect(c.unanswered { _ in false }.questions.map(\.id) == ["a1#0"])
    }

    @Test func opensWithAllOfTheTimeAndTheMessageBeforeIt() throws {
        let content = (0..<10).map { said("\($0)", "message \($0)", hoursAgo: 30 - Double($0) * 3) }.joined()
        let entries = try opened(content, window: TranscriptWindow(seconds: 24 * 3600 + 60, messages: 1))
        #expect(texts(entries) == (1..<10).map { "message \($0)" })
    }

    @Test func opensWithEnoughMessagesEvenWhenTheyAreOlder() throws {
        let content = (0..<10).map { said("\($0)", "message \($0)", hoursAgo: 100 - Double($0)) }.joined()
        #expect(texts(try opened(content, window: TranscriptWindow(messages: 3))) == ["message 7", "message 8", "message 9"])
        #expect(texts(try opened(content, window: TranscriptWindow(messages: 50))).count == 10)
    }

    @Test func heartbeatsDoNotCountAsMessages() throws {
        let content = said("u", "message", hoursAgo: 90)
            + (0..<5).map { said("h\($0)", "\(HeartbeatPrompt.marker) 見回り", hoursAgo: 80) + said("o\($0)", by: "assistant", "HEARTBEAT_OK", hoursAgo: 80) }.joined()
        #expect(texts(try opened(content, window: TranscriptWindow(messages: 1))).first == "message")
    }

    @Test func doesNotOpenInTheMiddleOfAHeartbeat() throws {
        let content = said("p", "\(HeartbeatPrompt.marker) 見回り", hoursAgo: 25) + said("o1", by: "assistant", "見ています", hoursAgo: 25)
            + said("o2", by: "assistant", "HEARTBEAT_OK", hoursAgo: 25)
            + said("1", "hello", hoursAgo: 1) + said("2", by: "assistant", "hi", hoursAgo: 1)
        var c = Conversation()
        c.apply(try opened(content, window: TranscriptWindow(messages: 2)))
        #expect(c.messages.map(\.text) == ["hello", "hi"])
    }

    @Test func aBusyDayFitsInTheLimit() throws {
        let content = said("old", "old", hoursAgo: 23) + String(repeating: imageResult(), count: 110) + said("new", "new", hoursAgo: 1)
        #expect(texts(try opened(content)) == ["old", "new"])
    }

    @Test func readsNoFurtherBackThanItsLimit() throws {
        let content = said("old", "old", hoursAgo: 3) + imageResult() + said("new", "new", hoursAgo: 2)
        #expect(texts(try opened(content)) == ["old", "new"])
        #expect(texts(try opened(content, window: TranscriptWindow(bytes: 100_000))) == ["new"])
        #expect(try opened(imageResult(), window: TranscriptWindow(bytes: 100_000)).isEmpty)
    }

    @Test func saysWhenTheLimitLeavesOutSomethingRecent() throws {
        func leftOut(_ hours: [Double], bytes: UInt64) throws -> Bool {
            let url = tempFile()
            defer { try? FileManager.default.removeItem(at: url) }
            try (said("0", "a", hoursAgo: hours[0]) + imageResult() + hours.dropFirst().map { said("\($0)", "b", hoursAgo: $0) }.joined())
                .write(to: url, atomically: true, encoding: .utf8)
            let tail = TranscriptTail(url: url, window: TranscriptWindow(bytes: bytes))
            _ = tail.poll()
            return tail.leftOutRecent
        }
        #expect(try leftOut([3, 2], bytes: 100_000))
        #expect(try !leftOut([3, 2], bytes: 10_000_000))
        #expect(try !leftOut([50, 40, 2], bytes: 100_000))
    }

    @Test func aChatCutAtTheLimitStartsWithATurn() throws {
        let content = said("p", "\(HeartbeatPrompt.marker) 見回り", hoursAgo: 3) + imageResult()
            + said("o", by: "assistant", "見ています", hoursAgo: 3) + said("u", "hello", hoursAgo: 2) + said("a", by: "assistant", "hi", hoursAgo: 2)
        #expect(texts(try opened(content, window: TranscriptWindow(bytes: 100_000))) == ["hello", "hi"])
    }

    @Test func goesOnReadingAfterItWasCutInsideAnUnfinishedLine() throws {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url) }
        try String(repeating: "A", count: 5_000).write(to: url, atomically: true, encoding: .utf8)
        let tail = TranscriptTail(url: url, window: TranscriptWindow(bytes: 1_000))
        #expect(tail.poll().isEmpty)
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(("\n" + userLine("1", "next")).utf8))
        try handle.close()
        #expect(texts(tail.poll()) == ["next"])
    }

    @Test func aFileThatOpensButCannotBeReadIsAProblem() {
        let tail = TranscriptTail(url: FileManager.default.temporaryDirectory)
        #expect(tail.poll().isEmpty)
        guard case .unreadable = tail.problem else { Issue.record("\(String(describing: tail.problem))"); return }
    }

    @Test func aMessageQueuedBeforeATurnEndedDoesNotWaitAgain() throws {
        func queued(_ text: String) -> String { #"{"type":"queue-operation","operation":"enqueue","content":"\#(text)"}"# + "\n" }
        let content = queued("取り消した") + #"{"type":"system","subtype":"turn_duration"}"# + "\n" + queued("待っている")
        #expect(try opened(content) == [.turnEnded, .queued("待っている")])
    }

    @Test func brokenLinesAreSkippedWhenOpening() throws {
        let content = said("1", "first", hoursAgo: 2) + "{broken\n\n" + #"{"type":"user","message":"# + "\n" + said("2", "second", hoursAgo: 1)
        #expect(texts(try opened(content)) == ["first", "second"])
    }

    @Test func aLineHalfWrittenWhenOpeningIsReadOnceItEnds() throws {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let second = Data(said("2", "二つ目", hoursAgo: 1).utf8)
        try (Data(said("1", "first", hoursAgo: 2).utf8) + second.dropLast(40)).write(to: url)
        let tail = TranscriptTail(url: url)
        #expect(texts(tail.poll()) == ["first"])
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: second.suffix(40))
        try handle.close()
        #expect(texts(tail.poll()) == ["二つ目"])
        #expect(tail.poll().isEmpty)
    }

    @Test func aFileThatGotShorterIsReadAgain() throws {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url) }
        try (said("1", "first", hoursAgo: 2) + said("2", "second", hoursAgo: 1) + "{half a line").write(to: url, atomically: true, encoding: .utf8)
        let tail = TranscriptTail(url: url)
        #expect(tail.poll().count == 2)
        try said("3", "third", hoursAgo: 1).write(to: url, atomically: true, encoding: .utf8)
        #expect(texts(tail.poll()) == ["third"])
    }

    @Test(arguments: [1, 2, 3, 7, 100]) func linesComeBackwardWhateverTheChunk(chunkBytes: Int) throws {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let content = Data("ab\n\nあいう\nlong line\nrest".utf8)
        try content.write(to: url)
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var reader = BackwardLineReader(handle: handle, end: UInt64(content.count), chunkBytes: chunkBytes)
        var lines: [String] = []
        while let line = try reader.next() { lines.append(String(decoding: line, as: UTF8.self)) }
        #expect(lines == ["rest", "long line", "あいう", "", "ab"])
    }
}

@Suite struct ToolResultLineTests {
    @Test func aToolResultIsToldFromItsStart() {
        #expect(TranscriptDecoder.isToolResult(line(#"{"type":"user","message":{"role":"user","content":[{"tool_use_id":"t","type":"tool_result","content":"ok"}]}}"#)))
        #expect(TranscriptDecoder.isToolResult(line(#"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"ok"}]}}"#)))
    }

    @Test func wordsThatNameAToolResultStillShow() {
        let user = line(#"{"type":"user","uuid":"u","message":{"role":"user","content":"[{\"type\":\"tool_result\"}] とは？"}}"#)
        let blocks = line(#"{"type":"user","uuid":"u","message":{"role":"user","content":[{"type":"text","text":"\"type\":\"tool_result\" とは？"}]}}"#)
        let agent = line(#"{"message":{"role":"assistant","content":[{"type":"text","text":"書きます"},{"type":"tool_use","input":{"role":"user","content":[{"type":"tool_result"}]}}]},"type":"assistant","uuid":"a"}"#)
        for shown in [user, blocks, agent] {
            #expect(!TranscriptDecoder.isToolResult(shown))
            #expect(TranscriptDecoder.decode(line: shown).count == 1)
        }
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

    private func scheduledFire(_ prompt: String) -> [TranscriptEntry] {
        let lines: [[String: Any]] = [
            ["type": "queue-operation", "operation": "enqueue", "content": prompt],
            ["type": "queue-operation", "operation": "dequeue"],
            ["type": "system", "subtype": "scheduled_task_fire", "uuid": "s1", "isMeta": false, "prompt": prompt],
            ["type": "user", "uuid": "u1", "timestamp": "2026-12-16T01:00:00.000Z", "isMeta": true, "promptSource": "system",
             "scheduledTaskId": "ab12cd34", "message": ["role": "user", "content": prompt]],
        ]
        return lines.flatMap { TranscriptDecoder.decode(line: try! JSONSerialization.data(withJSONObject: $0)) }
    }

    @Test func scheduledPromptClearsItsPendingAndShowsAsANote() {
        var c = Conversation()
        c.apply(scheduledFire("[リマインド] 植木に水をやる時間。\n終わったら記録する。"))
        #expect(c.pending.isEmpty)
        #expect(c.messages.map(\.speaker) == [.note])
        #expect(c.messages.map(\.text) == ["A scheduled request arrived: [リマインド] 植木に水をやる時間。"])
        #expect(c.lastUserMessageAt == nil)
    }

    @Test func scheduledPromptWithTagsClearsItsPending() {
        var c = Conversation()
        c.apply(scheduledFire("\n<pasted_content id=\"ab\">\n水やり\n</pasted_content id=\"ab\">\n<hc>t1 x exited</hc>"))
        #expect(c.pending.isEmpty)
        #expect(c.messages.map(\.text) == ["A scheduled request arrived: 水やり"])
    }

    @Test func scheduledPromptLeavesOtherPendingAlone() {
        var c = Conversation()
        c.addPending("ねえ")
        c.apply(scheduledFire("水やり"))
        #expect(c.pending.map(\.text) == ["ねえ"])
    }

    @Test func replyToAScheduledPromptIsNotTakenAsAHeartbeat() {
        var c = Conversation()
        c.apply([.message(ChatMessage(id: "h", speaker: .user, text: "[kazami heartbeat] 14:00"))])
        c.apply(scheduledFire("水やり") + [.message(ChatMessage(id: "a", speaker: .agent, text: "水をやる時間です"))])
        #expect(!c.heartbeatInProgress)
        #expect(c.messages.map(\.text) == ["A scheduled request arrived: 水やり", "水をやる時間です"])
    }

    /// The line Claude Code writes for a command that is a prompt to the agent, such as a skill.
    private func promptCommand(_ name: String, args: String?, extra: [String: Any] = [:]) -> [TranscriptEntry] {
        let content = "<command-message>\(name)</command-message>\n<command-name>/\(name)</command-name>"
            + (args.map { "\n<command-args>\($0)</command-args>" } ?? "")
        let obj: [String: Any] = ["type": "user", "uuid": "u1", "timestamp": "2026-12-16T01:00:00.000Z",
                                  "message": ["role": "user", "content": content]]
        return TranscriptDecoder.decode(line: try! JSONSerialization.data(withJSONObject: obj.merging(extra) { $1 }))
    }

    @Test(arguments: [("/review", nil), ("/review", ""), ("/review の結果を閉じて", "の結果を閉じて"),
                      ("/review  1行目\n2行目 <b>", "1行目\n2行目 <b>")] as [(String, String?)])
    func sentCommandBecomesTheLeadsBubble(sent: String, args: String?) {
        var c = Conversation()
        c.addPending(sent)
        c.apply(promptCommand("review", args: args, extra: ["origin": ["kind": "human"]]))
        #expect(c.pending.isEmpty)
        #expect(c.messages.map(\.speaker) == [.user])
        #expect(c.messages.map(\.text) == [sent])
        #expect(c.lastUserMessageAt != nil)
    }

    @Test func commandRecordedUnderItsFullNameShowsAsSent() {
        var c = Conversation()
        c.addPending("/pdf 表を読む")
        c.apply(promptCommand("tools:pdf", args: "表を読む"))
        #expect(c.pending.isEmpty)
        #expect(c.messages.map(\.text) == ["/pdf 表を読む"])
    }

    @Test func commandRecordedWithoutItsArgumentsShowsAsSent() {
        var c = Conversation()
        c.addPending("/review 全部")
        c.apply(promptCommand("review", args: nil))
        #expect(c.pending.isEmpty)
        #expect(c.messages.map(\.text) == ["/review 全部"])
    }

    @Test func anotherCommandLeavesThePendingOne() {
        var c = Conversation()
        c.addPending("/review A")
        c.addPending("/review B")
        c.apply(promptCommand("review", args: "B"))
        #expect(c.pending.map(\.text) == ["/review A"])
        c.apply(promptCommand("review", args: "C") + promptCommand("reviewer", args: "A"))
        #expect(c.pending.map(\.text) == ["/review A"])
    }

    @Test func oneRecordClearsOneOfTwoSameCommands() {
        for name in ["pdf", "tools:pdf"] {
            var c = Conversation()
            c.addPending("/pdf 表を読む")
            c.addPending("/pdf 表を読む")
            c.apply(promptCommand(name, args: "表を読む"))
            #expect(c.pending.count == 1)
        }
    }

    @Test func onlyACommandRecordMatchesACommandLoosely() {
        var c = Conversation()
        c.addPending("/review 全部")
        c.apply([.message(ChatMessage(id: "p", speaker: .peer("t1 x"), text: "/review")),
                 .message(ChatMessage(id: "u", speaker: .user, text: "/review"))])
        #expect(c.pending.map(\.text) == ["/review 全部"])
        #expect(c.messages.map(\.text) == ["/review", "/review"])
    }

    @Test func commandTypedInTheTerminalIsTheLeads() {
        var c = Conversation()
        c.apply(promptCommand("tools:pdf", args: "表を読む"))
        #expect(c.messages.map(\.speaker) == [.user])
        #expect(c.messages.map(\.text) == ["/tools:pdf 表を読む"])
        #expect(c.lastUserMessageAt != nil)
    }

    @Test func builtInCommandKeepsItsArgumentsInTheNote() {
        let content = "<command-name>/model</command-name>\n            <command-message>model</command-message>\n            <command-args>opus</command-args>"
        for extra in [["type": "user", "message": ["role": "user", "content": content]],
                      ["type": "system", "subtype": "local_command", "isMeta": false, "content": content]] as [[String: Any]] {
            var c = Conversation()
            c.addPending("/model opus")
            c.apply(TranscriptDecoder.decode(line: try! JSONSerialization.data(withJSONObject: extra.merging(["uuid": "u1"]) { $1 })))
            #expect(c.pending.isEmpty)
            #expect(c.messages == [ChatMessage(id: "u1", speaker: .note, text: "/model opus")])
        }
    }

    @Test func localCommandOutputInASystemLineStaysHidden() {
        #expect(TranscriptDecoder.decode(line: line(#"{"type":"system","subtype":"local_command","uuid":"s","content":"<local-command-stdout>ok</local-command-stdout>"}"#)).isEmpty)
    }

    @Test func scheduledCommandClearsItsPendingAndShowsAsANote() {
        var c = Conversation()
        c.apply([.queued("/loop 植木を見る")])
        c.apply(promptCommand("loop", args: "植木を見る", extra: ["scheduledTaskId": "ab12cd34"]))
        #expect(c.pending.isEmpty)
        #expect(c.messages.map(\.speaker) == [.note])
        #expect(c.messages.map(\.text) == ["A scheduled request arrived: /loop 植木を見る"])
        #expect(c.lastUserMessageAt == nil)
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
        #expect(entries == [.message(ChatMessage(id: "h1", speaker: .peer("Subagent (review-bot)"), text: "結論: 直した。\n\n- テストを足した"))])
    }

    @Test func withoutTheReportTextTheFrameIsTakenOff() {
        let json = #"{"type":"user","uuid":"h1","isMeta":true,"message":{"role":"user","content":"\#(frame)"},"origin":{"kind":"peer","from":"a1b2c3"}}"#
        #expect(TranscriptDecoder.decode(line: line(json)) == [.message(ChatMessage(id: "h1", speaker: .peer("Subagent"), text: "結論: 直した。\n\n- テストを足した"))])
    }

    @Test func aQueuedAgentMessageIsNotTheUsersPendingMessage() {
        let queued = #"{"type":"queue-operation","operation":"enqueue","content":"<agent-message from=\"a1b2c3\">\n[Subagent hand-back] …\n</agent-message>"}"#
        #expect(TranscriptDecoder.decode(line: line(queued)).isEmpty)
        let prefaced = #"{"type":"queue-operation","operation":"enqueue","content":"\#(frame)"}"#
        #expect(TranscriptDecoder.decode(line: line(prefaced)).isEmpty)
    }

    @Test func anAgentMessageWithoutAnOriginStillShowsAsTheSubagents() {
        let json = #"{"type":"user","uuid":"u","message":{"role":"user","content":"\#(frame)"}}"#
        #expect(TranscriptDecoder.decode(line: line(json)) == [.message(ChatMessage(id: "u", speaker: .peer("Subagent"), text: "結論: 直した。\n\n- テストを足した"))])
    }

    @Test func otherLinesThatNobodyTypedStayOutOfTheChat() {
        #expect(TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"u","message":{"role":"user","content":"x"},"origin":{"kind":"system"}}"#)).isEmpty)
        #expect(TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"u","isMeta":true,"message":{"role":"user","content":"x"},"origin":{"kind":"human"}}"#)).isEmpty)
        #expect(texts(TranscriptDecoder.decode(line: line(#"{"type":"user","uuid":"u","message":{"role":"user","content":"こんにちは"},"origin":{"kind":"human"}}"#))) == ["こんにちは"])
    }
}
