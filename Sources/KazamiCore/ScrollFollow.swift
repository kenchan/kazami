import Foundation

/// Whether the chat moves to its end when something arrives. It stops when the user
/// scrolls up or writes in a bubble, and starts again once the end is in view or asked for.
public struct ScrollFollow: Sendable {
    public private(set) var following = true
    /// Something arrived below what the user sees.
    public private(set) var unseen = false

    static let tolerance: CGFloat = 24

    public init() {}

    /// Takes in how far the end of the chat is below what is in view.
    // Why not stop whenever the end is out of view: a new message puts it there for a
    // moment, and the next one would find the chat not following.
    public mutating func moved(toEnd distance: CGFloat, byUser: Bool) {
        if distance <= Self.tolerance {
            following = true
            unseen = false
        } else if byUser {
            following = false
        }
    }

    /// Returns whether to move to the end for a new message. `writing` is whether the user writes in a bubble.
    public mutating func arrived(writing: Bool) -> Bool {
        if writing { following = false }
        if !following { unseen = true }
        return following
    }

    /// The user asked for the end: they sent something, or pressed the button that goes there.
    public mutating func jump() {
        following = true
        unseen = false
    }
}
