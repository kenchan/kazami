import Foundation

/// Whether the chat moves to its end when something arrives. It stops when the user
/// scrolls up, writes in a bubble or goes to an earlier message, and starts again once the user
/// scrolls to the end or asks for it, or the end comes into view while nothing holds the chat.
public struct ScrollFollow: Sendable {
    public private(set) var following = true
    /// Something arrived that the chat did not move to show.
    public private(set) var unseen = false

    /// The chat went to an earlier message, and the user has not moved it since.
    private var held = false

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

    /// The user asked for an earlier message.
    public mutating func leave() {
        held = true
        following = false
    }

    /// The move to the message the user asked for is over. One near the end leaves the end in view.
    public mutating func reached(toEnd distance: CGFloat) {
        if held, distance <= Self.tolerance { jump() }
    }

    /// The user asked for the end: they sent something, or pressed the button that goes there.
    public mutating func jump() {
        held = false
        following = true
        unseen = false
    }
}
