/// The way to a message that is not drawn yet, in steps from the ones that are.
// Why not one move to the message: the heights of messages not drawn yet are guesses. In a long
// chat such a move can end hundreds of messages away, and the same move again does nothing.
public struct ScrollApproach: Sendable {
    private var stride = 8
    private var longest = Int.max
    private var left = Int.max
    private var tries = 200

    public init() {}

    /// The index of the message to move to next, or nil once the goal is drawn or cannot be reached.
    /// A step that came nearer makes the next one longer. After one that did not, all stay shorter than it.
    public mutating func step(to goal: Int, drawn: [Int]) -> Int? {
        guard tries > 0, let nearest = drawn.min(by: { abs($0 - goal) < abs($1 - goal) }), nearest != goal else { return nil }
        let distance = abs(nearest - goal)
        if distance >= left { longest = max(1, stride / 2) }
        stride = min(distance < left ? stride * 2 : 8, longest)
        left = distance
        tries -= 1
        return nearest + (goal - nearest).signum() * min(stride, distance)
    }
}
