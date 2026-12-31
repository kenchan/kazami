import Testing
@testable import KazamiCore

@Suite struct AgentStatusTests {
    @Test func statesReadInTheUsersWords() {
        #expect(AgentStatus(state: "working").title == "Working")
        #expect(AgentStatus(state: "blocked").title == "Needs a confirmation")
        #expect(AgentStatus(state: "idle").title == "Idle")
        #expect(AgentStatus(state: "error").title == "Error")
        #expect(AgentStatus(state: "done").title == "Idle")
        #expect(AgentStatus(state: "compacting").title == "compacting")
    }

    @Test func onlyAnErrorBringsItsMessage() {
        #expect(AgentStatus(state: "error", msg: "API に接続できません").summary == "Error · API に接続できません")
        #expect(AgentStatus(state: "error", msg: "").summary == "Error")
        #expect(AgentStatus(state: "blocked", msg: "Bash の実行を許可しますか？").summary == "Needs a confirmation")
        #expect(AgentStatus(state: "working", msg: "調べています").summary == "Working")
    }

    @Test func theLineSaysTheAgentIsGoneWhateverItsLastStatus() {
        let waiting = AgentStatus(state: "blocked", msg: "Bash の実行を許可しますか？")
        #expect(AgentCondition(status: waiting).line == "Needs a confirmation")
        #expect(AgentCondition(status: waiting).detail == "Bash の実行を許可しますか？")
        for gone in [AgentCondition(status: waiting, exited: true), AgentCondition(status: nil, exited: true, error: "x", attached: false)] {
            #expect(gone.line == "Ended")
            #expect(gone.detail == "Ended")
            #expect(gone.state == "exited")
        }
        #expect(AgentCondition(status: waiting, error: "hc がありません", attached: false).detail == "hc がありません")
    }

    @Test func aStateKazamiDoesNotKnowIsNotGone() {
        #expect(AgentCondition(status: AgentStatus(state: "compacting")).detail == "compacting")
    }

    @Test func beforeTheFirstStatusTheLineSaysWhatIsGoingOn() {
        #expect(AgentCondition(status: nil, attached: false, hasTranscript: false, hadStatus: false).line == "Starting…")
        #expect(AgentCondition(status: nil, hasTranscript: false, hadStatus: false).line == "Looking for the transcript")
        #expect(AgentCondition(status: nil, hadStatus: false).line == "Checking its state")
    }

    @Test func aStatusClearedWhenClaudeExitsToAShellReadsAsNotRunning() {
        #expect(AgentCondition(status: nil).line == "Not running")
        #expect(AgentCondition(status: nil).detail == "Not running")
    }

    @Test func theStateIsTheLastOneOnlyWhileAttached() {
        let waiting = AgentStatus(state: "blocked")
        #expect(AgentCondition(status: waiting).state == "blocked")
        #expect(AgentCondition(status: waiting, attached: false).state == nil)
        #expect(AgentCondition(status: nil).state == nil)
    }

    @Test func theTooltipOfAnErrorSaysItIsOne() {
        #expect(AgentCondition(status: AgentStatus(state: "error", msg: "API に接続できません")).detail.hasPrefix("Error"))
    }

    @Test func aWaitingSuggestionDoesNotHideThatTheAgentIsGone() {
        let idle = AgentStatus(state: "idle")
        #expect(AgentCondition(status: idle).tooltip(name: "カザミ", cue: nil, attention: true) == "カザミ — A patrol noticed something")
        #expect(AgentCondition(status: idle).tooltip(name: "カザミ", cue: "聞いています", attention: true) == "カザミ — 聞いています")
        #expect(AgentCondition(status: idle, exited: true).tooltip(name: "カザミ", cue: nil, attention: true) == "カザミ — Ended")
        #expect(AgentCondition(status: nil).tooltip(name: "カザミ", cue: nil, attention: true) == "カザミ — Not running")
        #expect(AgentCondition(status: idle, error: "hc がありません").tooltip(name: "カザミ", cue: nil, attention: true) == "カザミ — hc がありません")
        #expect(AgentCondition(status: idle, attached: false).tooltip(name: "カザミ", cue: nil, attention: true) == "カザミ — Starting…")
    }
}
