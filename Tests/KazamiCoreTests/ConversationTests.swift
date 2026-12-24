import Foundation
import Testing
@testable import KazamiCore

@Suite struct ConversationTests {
    @Test func aLocalNoteIsToldFromOneMadeFromTheTranscript() {
        var c = Conversation()
        c.addLocalNote("送れませんでした")
        #expect(c.messages[0].isLocalNote)
        #expect(!ChatMessage(id: "r1", speaker: .note, text: "見回り完了・特になし").isLocalNote)
    }

    @Test func theRecordOfASentMessageIsNotAnArrival() {
        var c = Conversation()
        c.addPending("自分の発言")
        #expect(c.sent == 1 && c.arrived == 0)
        c.apply([.queued("自分の発言")])
        c.apply([.message(ChatMessage(id: "u1", speaker: .user, text: "自分の発言"))])
        #expect(c.messages.count == 1 && c.pending.isEmpty && c.arrived == 0)
        c.apply([.message(ChatMessage(id: "a1", speaker: .agent, text: "はい"))])
        c.apply([.message(ChatMessage(id: "a1", speaker: .agent, text: "はい"))])
        #expect(c.arrived == 1)
        c.apply([.message(ChatMessage(id: "u2", speaker: .user, text: "端末で打った"))])
        c.addLocalNote("知らせ")
        c.addFinding(ChatMessage(id: "patrol-1", speaker: .note, text: "提案"))
        #expect(c.sent == 1 && c.arrived == 4)
    }

    @Test func whatKazamiSendsInItsOwnTimeIsAnArrival() {
        var c = Conversation()
        c.addPending("/clear", byUser: false)
        #expect(c.sent == 0 && c.arrived == 1)
        c.apply([.command(ChatMessage(id: "u1", speaker: .user, text: "/clear"))])
        #expect(c.pending.isEmpty && c.arrived == 1)
    }

    @Test func aMessageTypedInTheTerminalArrivesOnce() {
        var c = Conversation()
        c.apply([.queued("端末で打った")])
        c.apply([.message(ChatMessage(id: "u1", speaker: .user, text: "端末で打った"))])
        #expect(c.arrived == 1)
    }

    @Test func theRecordOfASentCommandIsNotAnArrival() {
        var c = Conversation()
        c.addPending("/clear")
        c.apply([.command(ChatMessage(id: "u1", speaker: .user, text: "/clear"))])
        #expect(c.pending.isEmpty && c.arrived == 0)
    }

    @Test func anOldFindingPlacedAmongEarlierMessagesIsNotAnArrival() {
        var c = Conversation()
        let t = Date(timeIntervalSince1970: 1000)
        c.apply([.message(ChatMessage(id: "a", speaker: .agent, text: "1", timestamp: t))])
        c.addFinding(ChatMessage(id: "patrol-1", speaker: .note, text: "前の提案", timestamp: t.addingTimeInterval(-10)))
        #expect(c.arrived == 1)
        c.addFinding(ChatMessage(id: "patrol-2", speaker: .note, text: "新しい提案", timestamp: t.addingTimeInterval(10)))
        #expect(c.arrived == 2)
    }

    @Test func aSuggestionNotShownBeforeArrivesOnceWhereverItGoes() {
        var c = Conversation()
        let t = Date(timeIntervalSince1970: 1000)
        c.apply([.message(ChatMessage(id: "a", speaker: .agent, text: "1", timestamp: t))])
        c.addFinding(ChatMessage(id: "patrol-3", speaker: .note, text: "まだ見せていない提案", timestamp: t.addingTimeInterval(-5)), fresh: true)
        #expect(c.arrived == 2)
        #expect(c.messages.map(\.id) == ["patrol-3", "a"])
        c.addFinding(ChatMessage(id: "patrol-4", speaker: .note, text: "まだ見せていない提案", timestamp: t.addingTimeInterval(5)), fresh: true)
        #expect(c.arrived == 3)
    }

    @Test func pendingSendIsReplacedByTranscriptUserMessage() {
        var c = Conversation()
        c.addPending("こんにちは ")
        #expect(c.pending.map(\.state) == [.sending])
        c.apply([.message(ChatMessage(id: "u1", speaker: .user, text: "こんにちは"))])
        #expect(c.pending.isEmpty)
        #expect(c.messages.map(\.id) == ["u1"])
    }

    @Test func slashCommandSendIsResolvedByItsNote() {
        var c = Conversation()
        c.addPending("/clear")
        c.apply([.message(ChatMessage(id: "u", speaker: .note, text: "/clear"))])
        #expect(c.pending.isEmpty)
    }

    @Test func enqueueMarksPendingAsQueued() {
        var c = Conversation()
        c.addPending("待って")
        c.apply([.queued("待って")])
        #expect(c.pending.map(\.state) == [.queued])
    }

    @Test func enqueueFromElsewhereShowsAsQueued() {
        var c = Conversation()
        c.apply([.queued("端末から")])
        #expect(c.pending.map(\.text) == ["端末から"])
        c.apply([.message(ChatMessage(id: "u", speaker: .user, text: "端末から"))])
        #expect(c.pending.isEmpty)
    }

    @Test func queuedPeerMessageIsResolvedByPeerLine() {
        var c = Conversation()
        c.apply([.queued("了解して"), .message(ChatMessage(id: "u", speaker: .peer("t1 x"), text: "了解して"))])
        #expect(c.pending.isEmpty)
    }

    @Test func failedSendStaysUntilDismissed() {
        var c = Conversation()
        let id = c.addPending("blocked中")
        c.markFailed(id, reason: "blocked")
        c.apply([.message(ChatMessage(id: "u", speaker: .user, text: "blocked中"))])
        #expect(c.pending.map(\.state) == [.failed("blocked")])
        c.dismiss(id)
        #expect(c.pending.isEmpty)
    }

    @Test func duplicateMessagesAreIgnored() {
        var c = Conversation()
        let m = ChatMessage(id: "a#0", speaker: .agent, text: "x")
        c.apply([.message(m), .message(m)])
        #expect(c.messages.count == 1)
    }
}

@Suite struct HCEventDecoderTests {
    private func line(_ s: String) -> Data { Data(s.utf8) }

    @Test func decodesStatus() {
        let event = HCEventDecoder.decode(line: line(#"{"jsonrpc":"2.0","method":"event","params":{"terminal":"t1","type":"status","data":{"status":{"app":"claude-code","msg":"考え中","state":"working"}}}}"#), terminal: "t1")
        #expect(event == .status(AgentStatus(state: "working", msg: "考え中", app: "claude-code")))
    }

    @Test func decodesForegroundPid() {
        let event = HCEventDecoder.decode(line: line(#"{"params":{"terminal":"t1","type":"foreground","data":{"pid":7537,"name":"claude"}}}"#), terminal: "t1")
        #expect(event == .foreground(pid: 7537))
    }

    @Test func decodesFinished() {
        let event = HCEventDecoder.decode(line: line(#"{"params":{"terminal":"t1","type":"finished","data":{"exit_code":129,"reason":"killed"}}}"#), terminal: "t1")
        #expect(event == .finished)
    }

    @Test func ignoresOtherTerminalsAndSnapshots() {
        #expect(HCEventDecoder.decode(line: line(#"{"params":{"terminal":"t2","type":"status","data":{}}}"#), terminal: "t1") == nil)
        #expect(HCEventDecoder.decode(line: line(#"{"channel":null,"seq":1,"terminals":[]}"#), terminal: "t1") == nil)
        #expect(HCEventDecoder.decode(line: line(#"{"params":{"terminal":"t1","type":"title","data":{"title":"x"}}}"#), terminal: "t1") == .other)
    }
}
