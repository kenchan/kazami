import Testing
@testable import KazamiCore

@Suite struct AgentMoodTests {
    @Test func mapsHcStatusToMood() {
        #expect(AgentMood(state: "working", exited: false) == .working)
        #expect(AgentMood(state: "blocked", exited: false) == .blocked)
        #expect(AgentMood(state: "error", exited: false) == .blocked)
        #expect(AgentMood(state: "idle", exited: false) == .idle)
        #expect(AgentMood(state: "done", exited: false) == .idle)
        #expect(AgentMood(state: "compacting", exited: false) == .idle)
        #expect(AgentMood(state: nil, exited: false) == .offline)
        #expect(AgentMood(state: "working", exited: true) == .offline)
    }
}
