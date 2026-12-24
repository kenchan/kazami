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
        _ = f.leave()
        f.settled(top: 1000, toEnd: 0)
        f.settled(top: 100, toEnd: 900)
        let moves = f.arrived(writing: false)
        #expect(!moves)
        #expect(f.unseen)
        f.scrolled(top: 1000, toEnd: 0)
        #expect(f.following && !f.unseen)
        let pick = f.leave()
        f.jump()
        #expect(!f.holds(pick: pick))
        _ = f.arrived(writing: true)
        f.settled(top: 1000, toEnd: 0)
        #expect(f.following)
    }

    @Test func goingToAMessageAtTheEndKeepsFollowing() {
        var f = ScrollFollow()
        let pick = f.leave()
        f.reached(pick: pick, toEnd: 300)
        #expect(!f.following)
        f.reached(pick: pick, toEnd: 10)
        #expect(f.following)
    }

    @Test func onlyTheLatestPickEndsItsHold() {
        var f = ScrollFollow()
        let first = f.leave()
        let second = f.leave()
        f.reached(pick: first, toEnd: 0)
        #expect(!f.following && !f.holds(pick: first) && f.holds(pick: second))
        f.reached(pick: second, toEnd: 0)
        #expect(f.following)
    }

    @Test func writingAfterMovingOnFromAPickedMessageIsNotUndone() {
        var f = ScrollFollow()
        let pick = f.leave()
        f.scrolled(top: 0, toEnd: 500)
        #expect(!f.holds(pick: pick) && f.isLatest(pick: pick))
        _ = f.arrived(writing: true)
        f.reached(pick: pick, toEnd: 0)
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

    @Test func aPickedBubbleIsInTheMiddleOrShowsItsAnswer() {
        func top(_ bubble: ClosedRange<CGFloat>, answer: ClosedRange<CGFloat>, from: CGFloat = 0) -> CGFloat {
            ScrollFollow.top(showing: bubble, answer: answer, from: from, height: 600, of: 10000)
        }
        #expect(top(5000...5200, answer: 5100...5200) == 4800)
        #expect(top(100...200, answer: 100...200) == 0)
        #expect(top(9900...9990, answer: 9900...9990) == 9400)
        #expect(top(5000...6000, answer: 5700...6000, from: 5200) == 5400)
        #expect(top(5000...6000, answer: 5700...6000, from: 5900) == 5700)
        #expect(top(5000...6000, answer: 5500...5800, from: 5300) == 5300)
        #expect(top(5000...6500, answer: 5300...6500, from: 5400) == 5300)
        #expect(ScrollFollow.top(showing: 100...200, answer: 150...200, from: 0, height: 600, of: 300) == 0)
    }
}
