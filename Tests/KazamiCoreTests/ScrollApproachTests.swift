import Testing
@testable import KazamiCore

@Suite struct ScrollApproachTests {
    /// Goes from one message to another in a chat that draws three messages around where a move ends.
    private func steps(from start: Int, to goal: Int, count: Int = 700, move: (_ from: Int, _ to: Int) -> Int) -> (steps: Int, reached: Bool) {
        var approach = ScrollApproach(), at = start, steps = 0
        func drawn() -> [Int] { Array(max(0, at - 1)...min(count - 1, at + 1)) }
        while let next = approach.step(to: goal, drawn: drawn()) {
            at = move(at, next)
            steps += 1
        }
        return (steps, drawn().contains(goal))
    }

    @Test func aMessageThatIsDrawnNeedsNoStep() {
        #expect(steps(from: 5, to: 6) { $1 } == (0, true))
    }

    @Test(arguments: [(699, 0), (0, 699), (350, 340)])
    func itComesThereInFewStepsWhenMovesEndWhereTheyShould(start: Int, goal: Int) {
        let went = steps(from: start, to: goal) { $1 }
        #expect(went.reached && went.steps <= 7)
    }

    @Test func itComesThereWhenLongMovesEndAtTheWrongEnd() {
        let went = steps(from: 699, to: 3) { abs($0 - $1) > 40 ? 699 : $1 }
        #expect(went.reached)
    }

    @Test func itGivesUpWhenNothingMoves() {
        let went = steps(from: 699, to: 3) { from, _ in from }
        #expect(!went.reached && went.steps == 200)
    }

    @Test func nothingDrawnGivesNoStep() {
        var approach = ScrollApproach()
        #expect(approach.step(to: 3, drawn: []) == nil)
    }
}
