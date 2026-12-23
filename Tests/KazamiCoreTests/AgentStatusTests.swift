import Testing
@testable import KazamiCore

@Suite struct AgentStatusTests {
    @Test func statesReadInTheUsersWords() {
        #expect(AgentStatus(state: "working").title == "作業中")
        #expect(AgentStatus(state: "blocked").title == "確認待ち")
        #expect(AgentStatus(state: "idle").title == "待機中")
        #expect(AgentStatus(state: "error").title == "エラー")
        #expect(AgentStatus(state: "done").title == "待機中")
        #expect(AgentStatus(state: "compacting").title == "compacting")
    }

    @Test func onlyAnErrorBringsItsMessage() {
        #expect(AgentStatus(state: "error", msg: "API に接続できません").summary == "エラー · API に接続できません")
        #expect(AgentStatus(state: "error", msg: "").summary == "エラー")
        #expect(AgentStatus(state: "blocked", msg: "Bash の実行を許可しますか？").summary == "確認待ち")
        #expect(AgentStatus(state: "working", msg: "調べています").summary == "作業中")
    }

    @Test func theLineSaysTheAgentIsGoneWhateverItsLastStatus() {
        let waiting = AgentStatus(state: "blocked", msg: "Bash の実行を許可しますか？")
        #expect(AgentCondition(status: waiting).line == "確認待ち")
        #expect(AgentCondition(status: waiting).detail == "Bash の実行を許可しますか？")
        for gone in [AgentCondition(status: waiting, exited: true), AgentCondition(status: nil, exited: true, error: "x", attached: false)] {
            #expect(gone.line == "終了しました" && gone.detail == "終了しました")
        }
        #expect(AgentCondition(status: waiting, error: "hc がありません", attached: false).detail == "hc がありません")
    }

    @Test func aStateKazamiDoesNotKnowIsNotGone() {
        #expect(AgentCondition(status: AgentStatus(state: "compacting")).detail == "compacting")
    }

    @Test func beforeTheFirstStatusTheLineSaysWhatIsGoingOn() {
        #expect(AgentCondition(status: nil, attached: false, hasTranscript: false).line == "起こしています…")
        #expect(AgentCondition(status: nil, hasTranscript: false).line == "会話ログを探しています")
        #expect(AgentCondition(status: nil).detail == "状態を確かめています")
    }
}
