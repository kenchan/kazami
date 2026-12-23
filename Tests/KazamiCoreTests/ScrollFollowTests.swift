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

    @Test func onlyAScrollUpLeavesTheEnd() {
        var f = ScrollFollow()
        f.scrollBegan(top: 500)
        f.scrolled(top: 900, toEnd: 0)
        f.scrolled(top: 900, toEnd: 120)
        f.scrolled(top: 910, toEnd: 110)
        #expect(f.following)
        f.scrolled(top: 880, toEnd: 140)
        #expect(!f.following)
    }

    @Test func aNewScrollStartsFromWhereTheChatIsNow() {
        var f = ScrollFollow()
        f.scrollBegan(top: 100)
        f.scrolled(top: 200, toEnd: 0)
        f.scrollBegan(top: 900)
        f.scrolled(top: 850, toEnd: 50)
        #expect(!f.following)
    }

    @Test func aWheelThatDoesNotSayItStartsStillLeavesTheEnd() {
        var f = ScrollFollow()
        f.settled(top: 2000, toEnd: 0)
        f.scrolled(top: 1950, toEnd: 50)
        #expect(!f.following)
        f.jump()
        f.settled(top: 1990, toEnd: 500)
        f.settled(top: 2490, toEnd: 0)
        f.scrolled(top: 2440, toEnd: 50)
        #expect(!f.following)
    }

    @Test func goingToAnEarlierMessageStaysThereUntilTheUserMovesTheChat() {
        var f = ScrollFollow()
        f.leave()
        f.settled(top: 1000, toEnd: 0)
        f.settled(top: 100, toEnd: 900)
        let moves = f.arrived(writing: false)
        #expect(!moves)
        #expect(f.unseen)
        f.scrolled(top: 1000, toEnd: 0)
        #expect(f.following && !f.unseen)
        f.leave()
        f.jump()
        _ = f.arrived(writing: true)
        f.settled(top: 1000, toEnd: 0)
        #expect(f.following)
    }

    @Test func goingToAMessageAtTheEndKeepsFollowing() {
        var f = ScrollFollow()
        f.leave()
        f.reached(toEnd: 300)
        #expect(!f.following)
        f.reached(toEnd: 10)
        #expect(f.following)
    }

    @Test func writingAfterMovingOnFromAPickedMessageIsNotUndone() {
        var f = ScrollFollow()
        f.leave()
        f.scrolled(top: 0, toEnd: 500)
        _ = f.arrived(writing: true)
        f.reached(toEnd: 0)
        #expect(!f.following && f.unseen)
    }

    @Test func aStepTheViewReportsFirstStillLeavesTheEnd() {
        var f = ScrollFollow()
        f.settled(top: 2000, toEnd: 0)
        f.settled(top: 1950, toEnd: 50)
        f.scrolled(top: 1950, toEnd: 50)
        #expect(!f.following)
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
