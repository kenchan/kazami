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

    @Test func theTooltipSaysTheAgentIsGoneWhateverItsLastStatus() {
        #expect(AgentStatus.tooltip(AgentStatus(state: "idle"), gone: false) == "待機中")
        #expect(AgentStatus.tooltip(AgentStatus(state: "working", msg: "調べています"), gone: false) == "調べています")
        #expect(AgentStatus.tooltip(AgentStatus(state: "blocked", msg: ""), gone: false) == "確認待ち")
        #expect(AgentStatus.tooltip(AgentStatus(state: "idle"), gone: true) == "動いていません")
        #expect(AgentStatus.tooltip(nil, gone: false) == "動いていません")
    }
}
