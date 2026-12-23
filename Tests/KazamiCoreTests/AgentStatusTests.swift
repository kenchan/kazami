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
            #expect(gone.line == "終了しました")
            #expect(gone.detail == "終了しました")
            #expect(gone.state == "exited")
        }
        #expect(AgentCondition(status: waiting, error: "hc がありません", attached: false).detail == "hc がありません")
    }

    @Test func aStateKazamiDoesNotKnowIsNotGone() {
        #expect(AgentCondition(status: AgentStatus(state: "compacting")).detail == "compacting")
    }

    @Test func beforeTheFirstStatusTheLineSaysWhatIsGoingOn() {
        #expect(AgentCondition(status: nil, attached: false, hasTranscript: false, hadStatus: false).line == "起こしています…")
        #expect(AgentCondition(status: nil, hasTranscript: false, hadStatus: false).line == "会話ログを探しています")
        #expect(AgentCondition(status: nil, hadStatus: false).line == "状態を確かめています")
    }

    @Test func aStatusClearedWhenClaudeExitsToAShellReadsAsNotRunning() {
        #expect(AgentCondition(status: nil).line == "動いていません")
        #expect(AgentCondition(status: nil).detail == "動いていません")
    }

    @Test func theStateIsTheLastOneOnlyWhileAttached() {
        let waiting = AgentStatus(state: "blocked")
        #expect(AgentCondition(status: waiting).state == "blocked")
        #expect(AgentCondition(status: waiting, attached: false).state == nil)
        #expect(AgentCondition(status: nil).state == nil)
    }

    @Test func theTooltipOfAnErrorSaysItIsOne() {
        #expect(AgentCondition(status: AgentStatus(state: "error", msg: "API に接続できません")).detail.hasPrefix("エラー"))
    }

    @Test func aWaitingSuggestionDoesNotHideThatTheAgentIsGone() {
        let idle = AgentStatus(state: "idle")
        #expect(AgentCondition(status: idle).tooltip(name: "カザミ", cue: nil, attention: true) == "カザミ — 見回りで気づいたことがあります")
        #expect(AgentCondition(status: idle).tooltip(name: "カザミ", cue: "聞いています", attention: true) == "カザミ — 聞いています")
        #expect(AgentCondition(status: idle, exited: true).tooltip(name: "カザミ", cue: nil, attention: true) == "カザミ — 終了しました")
        #expect(AgentCondition(status: nil).tooltip(name: "カザミ", cue: nil, attention: true) == "カザミ — 動いていません")
        #expect(AgentCondition(status: idle, error: "hc がありません").tooltip(name: "カザミ", cue: nil, attention: true) == "カザミ — hc がありません")
        #expect(AgentCondition(status: idle, attached: false).tooltip(name: "カザミ", cue: nil, attention: true) == "カザミ — 起こしています…")
    }
}
