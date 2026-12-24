import Foundation

/// Whether the chat moves to its end when something arrives. It stops when the user
/// scrolls up, writes in a bubble or picks a message in the list, and starts again once the user
/// scrolls to the end or asks for it, or the end comes into view while nothing holds the chat.
public struct ScrollFollow: Sendable {
    public private(set) var following = true
    /// Something arrived that the chat did not move to show.
    public private(set) var unseen = false

    /// The chat went to a picked message, and the user has not moved it since.
    private var held = false
    private var picks = 0

    static let tolerance: CGFloat = 24
    /// The first point in view when the user's scroll began or last moved, or the chat was at its end.
    private var scrolledTop: CGFloat = 0

    public init() {}

    /// Takes in how far the end of the chat is below what is in view.
    // Why not stop whenever the end is out of view: a new message puts it there for a
    // moment, and the next one would find the chat not following.
    mutating func moved(toEnd distance: CGFloat, byUser: Bool) {
        if distance <= Self.tolerance {
            following = true
            unseen = false
        } else if byUser {
            following = false
        }
    }

    /// Takes in where the chat is after any move, the user's own included.
    // Why not keep every top: the view may report a step of the user's scroll here before it
    // comes to `scrolled`, which would then see no move.
    // Why not leave the start of a scroll to scrollBegan: AppKit does not say when the wheel
    // of an older mouse starts to turn.
    public mutating func settled(top: CGFloat, toEnd distance: CGFloat) {
        if distance <= Self.tolerance { scrolledTop = top }
        // Why not follow again when the end is in view: it still is when the move away starts.
        if held { return }
        moved(toEnd: distance, byUser: false)
    }

    /// The user starts a scroll.
    public mutating func scrollBegan(top: CGFloat) {
        scrolledTop = top
    }

    /// Takes in a step of the user's own scroll.
    // Why not every step as the user leaving the end: steps go on while a flick to the end
    // runs out, and a message arriving then puts the end out of view.
    public mutating func scrolled(top: CGFloat, toEnd distance: CGFloat) {
        held = false
        moved(toEnd: distance, byUser: top < scrolledTop)
        scrolledTop = top
    }

    /// Returns whether to move to the end for a new message. `writing` is whether the user writes in a bubble.
    public mutating func arrived(writing: Bool) -> Bool {
        if writing { following = false }
        if !following { unseen = true }
        return following
    }

    /// The user picked a message in the list to go to. Returns the number of this pick.
    public mutating func leave() -> Int {
        held = true
        following = false
        picks += 1
        return picks
    }

    /// Where the chat has to be scrolled to for a bubble to be in the middle. For one taller than
    /// the window it moves only as far as it takes to show the answer, or its top when that is too tall too.
    public static func top(showing bubble: ClosedRange<CGFloat>, answer: ClosedRange<CGFloat>, from top: CGFloat, height: CGFloat, of content: CGFloat) -> CGFloat {
        let wanted = bubble.upperBound - bubble.lowerBound <= height
            ? (bubble.lowerBound + bubble.upperBound - height) / 2
            : min(answer.lowerBound, max(top, answer.upperBound - height))
        return max(0, min(wanted, content - height))
    }

    /// Whether no other message was picked since.
    public func isLatest(pick: Int) -> Bool { pick == picks }

    /// Whether the chat is still where this pick took it: the user has not moved it or picked again.
    public func holds(pick: Int) -> Bool { held && isLatest(pick: pick) }

    /// The move to the picked message is over. One near the end leaves the end in view.
    public mutating func reached(pick: Int, toEnd distance: CGFloat) {
        if holds(pick: pick), distance <= Self.tolerance { jump() }
    }

    /// The user asked for the end: they sent something, or pressed the button that goes there.
    public mutating func jump() {
        held = false
        following = true
        unseen = false
    }
}
