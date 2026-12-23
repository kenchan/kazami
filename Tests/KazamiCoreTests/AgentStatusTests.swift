import Testing
@testable import KazamiCore

@Suite struct AgentStatusTests {
    @Test func statesReadInTheUsersWords() {
        #expect(AgentStatus(state: "working").title == "作業中")
        #expect(AgentStatus(state: "blocked").title == "確認待ち")
        #expect(AgentStatus(state: "idle").title == "待機中")
        #expect(AgentStatus(state: "done").title == "待機中")
        #expect(AgentStatus(state: "compacting").title == "compacting")
    }

    @Test func onlyAnErrorBringsItsMessage() {
        #expect(AgentStatus(state: "error", msg: "API に接続できません").summary == "エラー · API に接続できません")
        #expect(AgentStatus(state: "error", msg: "").summary == "エラー")
        #expect(AgentStatus(state: "blocked", msg: "Bash の実行を許可しますか？").summary == "確認待ち")
        #expect(AgentStatus(state: "working", msg: "調べています").summary == "作業中")
    }

    @Test func aLocalNoteIsToldFromOneMadeFromTheTranscript() {
        var c = Conversation()
        c.addLocalNote("送れませんでした")
        #expect(c.messages[0].isLocalNote)
        #expect(!ChatMessage(id: "r1", speaker: .note, text: "見回り完了・特になし").isLocalNote)
    }
}
