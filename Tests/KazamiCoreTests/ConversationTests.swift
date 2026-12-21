import Foundation
import Testing
@testable import KazamiCore

@Suite struct ConversationTests {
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

    @Test func slashCommandWithArgumentsIsResolvedByItsNote() {
        var c = Conversation()
        c.addPending("/echo hello world")
        c.apply([.message(ChatMessage(id: "u", speaker: .note, text: "/echo hello world"))])
        #expect(c.pending.isEmpty)
    }

    @Test func pluginSkillTypedByItsShortNameIsResolved() {
        var c = Conversation()
        c.addPending("/pdf")
        c.apply([.message(ChatMessage(id: "u", speaker: .note, text: "/anthropic-skills:pdf"))])
        #expect(c.pending.isEmpty)
    }

    @Test func stillSendingUntilQueuedOrShown() {
        var c = Conversation()
        let id = c.addPending("/cost")
        #expect(c.stillSending(id))
        c.apply([.queued("/cost")])
        #expect(!c.stillSending(id))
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
