import Foundation
import Testing
@testable import KazamiCore

@Suite struct ScrollFollowTests {
    @Test func stopsWhenTheUserScrollsUp() {
        var f = ScrollFollow()
        f.moved(toEnd: 10, byUser: true)
        let moves1 = f.arrived(writing: false)
        #expect(moves1)
        f.moved(toEnd: 300, byUser: true)
        #expect(!f.following && !f.unseen)
        let moves2 = f.arrived(writing: false)
        #expect(!moves2)
        #expect(f.unseen)
    }

    @Test func messagesInARowAreAllFollowed() {
        var f = ScrollFollow()
        let moves3 = f.arrived(writing: false)
        #expect(moves3)
        f.moved(toEnd: 200, byUser: false)
        let moves4 = f.arrived(writing: false)
        #expect(moves4)
        #expect(!f.unseen)
    }

    @Test func theEndComingIntoViewStartsItAgain() {
        var f = ScrollFollow()
        f.moved(toEnd: 300, byUser: true)
        let moves5 = f.arrived(writing: false)
        #expect(!moves5)
        f.moved(toEnd: 200, byUser: true)
        #expect(!f.following && f.unseen)
        f.moved(toEnd: 0, byUser: false)
        #expect(f.following && !f.unseen)
    }

    @Test func aFewPointsFromTheEndIsStillTheEnd() {
        var f = ScrollFollow()
        f.moved(toEnd: 24, byUser: true)
        #expect(f.following)
        f.moved(toEnd: 25, byUser: true)
        #expect(!f.following)
        _ = f.arrived(writing: false)
        f.moved(toEnd: 24, byUser: true)
        #expect(f.following && !f.unseen)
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

    @Test func writingInABubbleHoldsTheChatUntilTheEndIsAskedFor() {
        var f = ScrollFollow()
        let moves6 = f.arrived(writing: true)
        #expect(!moves6)
        #expect(f.unseen)
        f.moved(toEnd: 100, byUser: false)
        let moves7 = f.arrived(writing: false)
        #expect(!moves7)
        f.jump()
        #expect(f.following && !f.unseen)
        let moves8 = f.arrived(writing: false)
        #expect(moves8)
    }
}
