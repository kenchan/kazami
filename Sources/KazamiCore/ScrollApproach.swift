/// The way to a message that is not drawn yet, in steps from the ones that are.
// Why not one move to the message: the heights of messages not drawn yet are guesses. In a long
// chat such a move can end hundreds of messages away, and the same move again does nothing.
public struct ScrollApproach: Sendable {
    public enum Step: Equatable, Sendable {
        /// Go to the message at this index, and ask again.
        case move(Int)
        /// The last move may not be drawn yet. Ask again.
        case wait
        /// The goal is drawn, or there is no way to it: it was asked too often.
        case end
    }

    private var stride = 16
    private var longest = Int.max
    private var last: (drawn: [Int], distance: Int)?
    private var waits = 0
    private var asked = 0

    static let askLimit = 200
    static let waitLimit = 5

    public init() {}

    /// With nothing drawn, as in a chat just opened, it goes to the goal itself.
    /// A step that came nearer makes the next one longer. After one that did not, all stay shorter than it.
    public mutating func next(to goal: Int, drawn: [Int]) -> Step {
        asked += 1
        guard asked <= Self.askLimit else { return .end }
        guard let nearest = drawn.min(by: { abs($0 - goal) < abs($1 - goal) }) else {
            waits += 1
            guard waits > Self.waitLimit else { return .wait }
            waits = 0
            return .move(goal)
        }
        guard nearest != goal else { return .end }
        let distance = abs(nearest - goal)
        if let last {
            if last.drawn == drawn, waits < Self.waitLimit {
                waits += 1
                return .wait
            }
            if distance >= last.distance { longest = max(1, stride / 2) }
            stride = min(distance < last.distance ? stride * 2 : 8, longest)
        }
        last = (drawn, distance)
        waits = 0
        return .move(nearest + (goal - nearest).signum() * min(stride, distance))
    }
}
