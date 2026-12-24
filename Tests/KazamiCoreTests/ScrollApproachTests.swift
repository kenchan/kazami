import Testing
@testable import KazamiCore

@Suite struct ScrollApproachTests {
    /// Goes from one message to another in a chat that draws three messages around where a move
    /// ends, `lag` questions later.
    private func go(from start: Int, to goal: Int, lag: Int = 0, move: (_ from: Int, _ to: Int) -> Int) -> (moves: Int, asked: Int, reached: Bool) {
        var approach = ScrollApproach(), places = Array(repeating: start, count: lag + 1), moves = 0, asked = 0
        func drawn(_ at: Int) -> [Int] { Array(max(0, at - 1)...min(699, at + 1)) }
        while true {
            asked += 1
            switch approach.next(to: goal, drawn: drawn(places[places.count - 1 - lag])) {
            case .move(let next):
                moves += 1
                places.append(move(places.last!, next))
            case .wait: places.append(places.last!)
            case .end: return (moves, asked, drawn(places.last!).contains(goal))
            }
        }
    }

    @Test func aMessageThatIsDrawnNeedsNoMove() {
        #expect(go(from: 5, to: 6) { $1 } == (0, 1, true))
    }

    @Test(arguments: [(699, 0), (0, 699), (350, 340)], [0, 1, 3])
    func itComesThereInFewMovesAlsoWhenTheyAreDrawnLate(way: (Int, Int), lag: Int) {
        let went = go(from: way.0, to: way.1, lag: lag) { $1 }
        #expect(went.reached && went.moves <= 7)
    }

    @Test func itComesThereWhenLongMovesEndAtTheWrongEnd() {
        let went = go(from: 699, to: 3) { abs($0 - $1) > 40 ? 699 : $1 }
        #expect(went.reached && went.moves <= 35)
    }

    @Test func itComesBackToAMessageItWentPast() {
        let went = go(from: 699, to: 300) { $1 < $0 ? max(0, $1 - 30) : $1 }
        #expect(went.reached && went.moves <= 20)
    }

    @Test func itGivesUpWhenNothingMoves() {
        let went = go(from: 699, to: 3) { from, _ in from }
        #expect(!went.reached && went.asked == ScrollApproach.askLimit + 1)
    }

    @Test func aMoveThatIsNotDrawnIsWaitedForAndThenTriedShorter() {
        var approach = ScrollApproach()
        #expect(approach.next(to: 0, drawn: [100]) == .move(84))
        for _ in 0..<ScrollApproach.waitLimit { #expect(approach.next(to: 0, drawn: [100]) == .wait) }
        #expect(approach.next(to: 0, drawn: [100]) == .move(92))
        #expect(approach.next(to: 0, drawn: [100]) == .wait)
    }

    @Test func withNothingDrawnItWaitsAndThenGoesToTheMessageItself() {
        var approach = ScrollApproach()
        for _ in 0..<ScrollApproach.waitLimit { #expect(approach.next(to: 3, drawn: []) == .wait) }
        #expect(approach.next(to: 3, drawn: []) == .move(3))
        #expect(approach.next(to: 3, drawn: []) == .wait)
        #expect(approach.next(to: 3, drawn: [2, 3, 4]) == .end)
    }

    @Test func aMessageThatNeverComesEndsItAlsoWithNothingDrawn() {
        var approach = ScrollApproach()
        for _ in 0..<ScrollApproach.askLimit { #expect(approach.next(to: 3, drawn: []) != .end) }
        #expect(approach.next(to: 3, drawn: []) == .end)
    }
}
