import Foundation
import Testing
@testable import KazamiCore

private let rule = String(repeating: "─", count: 73)

private func screen(_ above: String) -> String {
    "❯ hello\n\n⏺ I will look.\n\n\(above)\n\n\(rule)\n❯ \n\(rule)\n  ⏵⏵ auto mode on (shift+tab to cycle)\n"
}

private let offline = APIRetry(reason: "Can't reach the API server — check your internet or DNS (ENOTFOUND)", attempt: 13, limit: 22)

@Suite struct APIRetryTests {
    @Test func readsTheRetryAboveTheInputBox() {
        let line = "✻ Can't reach the API server — check your internet or DNS (ENOTFOUND) · retrying in 3m 30s · attempt 13/22"
        #expect(APIRetry(screen: screen(line)) == offline)
        #expect(APIRetry(screen: screen(line.replacing("✻", with: "·"))) == offline)
    }

    @Test func readsALineThatANarrowTerminalWraps() {
        #expect(APIRetry(screen: screen("✻ Can't reach the API server — check your internet or DNS (ENOTFOUND) ·\n  retrying in 3m 30s · attempt 13/22")) == offline)
        #expect(APIRetry(screen: screen("✻ Can't reach the API server — check your\n  internet or DNS (ENOTFOUND) · retrying in\n  3m 30s · attempt 13/22")) == offline)
    }

    @Test func aLongAnswerIsNotARetry() {
        #expect(APIRetry(screen: screen("✻ Nesting… (12m 39s · ↓ 8.7k tokens)")) == nil)
        #expect(APIRetry(screen: screen("✻ Waiting for API response · will retry in 2m 10s · check your network")) == nil)
        #expect(APIRetry(screen: "") == nil)
    }

    @Test func aRetryQuotedInTheChatIsNotOne() {
        let quote = "Can't reach the API server · retrying in 3m 30s · attempt 13/22"
        for quoted in ["⏺ \(quote)", "  ✻ \(quote)", "❯ ✻ \(quote)", "  ⎿  ✻ \(quote)", "⏺ It said:\n  \(quote)"] {
            #expect(APIRetry(screen: screen(quoted + "\n\n✻ Nesting… (3s)")) == nil, "\(quoted)")
        }
    }

    @Test func onlyTheLowestLineCounts() {
        for old in ["! echo x · retrying in 3s · attempt 1/2", "⚠ old · retrying in 3s · attempt 1/2"] {
            #expect(APIRetry(screen: screen(old + "\n\n✻ Nesting… (3s)")) == nil, "\(old)")
        }
    }

    @Test func theOtherTextsForTheNetworkReadAsNoConnectionToo() {
        for text in ["Unable to connect to API (EXYZ)", "Request timed out. Check your internet connection and proxy settings", "Connection refused — (ECONNREFUSED)"] {
            #expect(APIRetry(screen: screen("✻ \(text) · retrying in 5s · attempt 4/10"))?.isUnreachable == true, "\(text)")
        }
        #expect(!APIRetry.saysUnreachable("Request timed out. If the API is slow to answer, set API_TIMEOUT_MS above the limit in force."))
    }

    @Test func onlyTheNetworkReadsAsNoConnection() throws {
        #expect(offline.title == "Can’t reach Claude" && offline.message == "Can’t reach Claude. Trying again automatically (13/22)")
        let error = try #require(APIRetry(screen: screen("✻ API error · retrying in 1m 0s · attempt 1/22")))
        #expect(!error.isUnreachable)
        #expect(error.title == "Trying again" && error.message == "The request to Claude failed. Trying again automatically (1/22)")
    }

    @Test func theConditionTellsOfARetryOnlyWhileTheAgentWorks() {
        let working = AgentStatus(state: "working", msg: "old work")
        #expect(AgentCondition(status: working, retry: offline).line == offline.title)
        #expect(AgentCondition(status: working, retry: offline).detail == offline.message)
        #expect(AgentCondition(status: working).detail == "old work")
        for other in [AgentCondition(status: AgentStatus(state: "idle"), retry: offline), AgentCondition(status: working, exited: true, retry: offline),
                      AgentCondition(status: working, attached: false, retry: offline)] {
            #expect(other.retry == nil && other.line != offline.title)
        }
    }
}

@Suite struct RetryWatchTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let retrying = screen("✻ Can't reach the API server — check your internet or DNS (ENOTFOUND) · retrying in 3m 30s · attempt 13/22")

    private func seen() throws -> RetryWatch {
        var watch = RetryWatch()
        let read = watch.start(working: true, now: now)
        watch.finish(try #require(read), screen: retrying)
        #expect(watch.retry == offline)
        return watch
    }

    @Test func theNextReadDecides() throws {
        for next in [screen("✻ Nesting… (3s)"), nil] {
            var watch = try seen()
            let read = watch.start(working: true, now: now + 3)
            #expect(watch.retry == offline)
            watch.finish(try #require(read), screen: next)
            #expect(watch.retry == nil)
        }
    }

    @Test func aReadThatHangsIsGivenUp() throws {
        var watch = try seen()
        let hung = watch.start(working: true, now: now + 3)
        let early = watch.start(working: true, now: now + 6)
        #expect(early == nil)
        let next = watch.start(working: true, now: now + 14)
        #expect(watch.retry == nil)
        watch.finish(try #require(hung), screen: retrying)
        #expect(watch.retry == nil)
        watch.finish(try #require(next), screen: retrying)
        #expect(watch.retry == offline)
    }

    @Test func aReadFromBeforeTheAgentStoppedDoesNotCount() throws {
        var watch = try seen()
        let late = watch.start(working: true, now: now + 3)
        watch.clear()
        watch.finish(try #require(late), screen: retrying)
        #expect(watch.retry == nil)
        watch = try seen()
        let idle = watch.start(working: false, now: now + 3)
        #expect(idle == nil && watch.retry == nil)
    }
}

@Suite struct UnreachableTests {
    private static let note = "Could not reach Claude, so it stopped here. Check the connection, then send your message again."

    private func said(_ text: String, error: Bool) -> [TranscriptEntry] {
        TranscriptDecoder.decode(line: Data(#"{"type":"assistant","uuid":"e1","error":"server_error","isApiErrorMessage":\#(error),"message":{"role":"assistant","content":[{"type":"text","text":"\#(text)"}]}}"#.utf8))
    }

    private let gaveUp = "API Error: Can't reach the API server — check your internet or DNS (ENOTFOUND)"

    @Test func givingUpLeavesANoteAndNotTheAgentsWords() throws {
        var c = Conversation()
        c.apply([.message(ChatMessage(id: "u1", speaker: .user, text: "hello"))] + said(gaveUp, error: true) + said(gaveUp, error: true))
        #expect(c.messages.map(\.text) == ["hello", Self.note])
        #expect(try #require(c.messages.last).saysUnreachable)
    }

    @Test func otherErrorsAndTheAgentsOwnWordsStay() {
        for entries in [said(gaveUp, error: false), said("Not logged in · Please run /login", error: true)] {
            var c = Conversation()
            c.apply(entries)
            #expect(c.messages.map(\.speaker) == [.agent])
        }
    }

    @Test func aPatrolThatCouldNotReachClaudeIsNeitherAFindingNorDone() {
        var c = Conversation()
        let prompt = ChatMessage(id: "h1", speaker: .user, text: "[kazami heartbeat] 待ちの巡回 2026-12-16(水) 14:00 きっかけ: 手動。")
        let found = c.apply([.message(prompt)] + said(gaveUp, error: true) + [.turnEnded])
        #expect(found.isEmpty && c.findings.isEmpty && !c.heartbeatInProgress)
        #expect(c.messages.map(\.text) == ["Could not reach Claude, so the patrol stopped here."])
    }

    @Test func whatAPatrolFoundBeforeStays() {
        var c = Conversation()
        let prompt = ChatMessage(id: "h1", speaker: .user, text: "[kazami heartbeat] 待ちの巡回 2026-12-16(水) 14:00 きっかけ: 定期。")
        let words = ChatMessage(id: "a1", speaker: .agent, text: "PR #5 is failing")
        let found = c.apply([.message(prompt), .message(words)] + said(gaveUp, error: true) + [.turnEnded])
        #expect(found == [words] && c.findings == ["a1"])
        #expect(c.messages.map(\.text) == ["PR #5 is failing", "Could not reach Claude, so the patrol stopped here."])
    }
}
