import AppKit

/// The chat's colors, in light and dark mode. The tests keep each text color at a contrast of 4.5 or
/// more on the ground, on both kinds of bubble and on a picked bubble, and each bar at 3 or more on
/// its bubble and on the ground.
public enum ChatPalette {
    public struct Shade: Equatable, Sendable {
        public let light: UInt32
        public let dark: UInt32

        public init(light: UInt32, dark: UInt32) {
            self.light = light
            self.dark = dark
        }

        public var color: NSColor {
            NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? Self.color(dark) : Self.color(light) }
        }

        private static func color(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: Self.part(hex, 16), green: Self.part(hex, 8), blue: Self.part(hex, 0), alpha: 1)
        }

        static func part(_ hex: UInt32, _ shift: UInt32) -> CGFloat { CGFloat(hex >> shift & 255) / 255 }
    }

    /// Behind the bubbles. Darker than them in both modes, for them to stand out.
    public static let ground = Shade(light: 0xECECEC, dark: 0x242427)
    public static let bubble = Shade(light: 0xFFFFFF, dark: 0x3E3E43)
    /// A bubble that is not part of the talk with the agent: a child's report, Kazami's request, a failed send.
    public static let quiet = Shade(light: 0xDEDEDE, dark: 0x323235)
    /// Over the bubble the user picked in the list, as strong as `pickedOpacity`.
    public static let picked = Shade(light: 0xFFCC00, dark: 0xFFD60A)
    // Why not as strong in dark mode: the text on it gets too close to it.
    public static func pickedOpacity(dark: Bool) -> Double { dark ? 0.12 : 0.25 }

    /// Text that says less than the rest: labels, hints, and buttons without a frame.
    // Why not .secondary: on these bubbles its contrast is under 4.5.
    public static let faint = Shade(light: 0x5E5E62, dark: 0xCBCBD0)
    public static let warning = Shade(light: 0xA84300, dark: 0xFFB950)
    /// Links, and the signs that tell an answered question from an open one.
    // Why not the accent color: the user may choose any, and the default blue is too dark on a dark bubble.
    public static let link = Shade(light: 0x0058C4, dark: 0x8CCBFF)

    /// The lines between the rows of a table, and what is behind its header.
    public static let rule = Shade(light: 0xB8B8BD, dark: 0x707076)
    public static let header = Shade(light: 0xF0F0F2, dark: 0x4A4A50)

    public static let actions = Shade(light: 0x006C7A, dark: 0x6FD6E4)
    public static let improve = Shade(light: 0x7A35A8, dark: 0xDFB3F7)
    public static let routine = Shade(light: 0x1E6E34, dark: 0x7FDC95)
    public static let watch = Shade(light: 0xA3245E, dark: 0xFFB0CF)

    /// The bar of a question that waits. Redder than the frame of a picked bubble and lighter than `warning`.
    public static let waiting = Shade(light: 0xE05A00, dark: 0xFF8A2B)
    /// The bar of a report from another agent.
    public static let report = Shade(light: 0x77777C, dark: 0x96969C)

    /// The bar on the left edge of a message that is not a suggestion of a patrol. `state` is where its
    /// question stands.
    public static func bar(of message: ChatMessage, state: QuestionState?) -> Shade? {
        if case .peer = message.speaker { return report }
        return message.waitingChoices(in: state) == nil ? nil : waiting
    }

    /// The color of a suggestion's kind. One without a finding is from the waiting patrol.
    public static func kind(of finding: PatrolFinding?) -> Shade {
        guard let finding else { return actions }
        if finding.isWatch { return watch }
        if finding.title != nil { return routine }
        return finding.kind == .improve ? improve : actions
    }
}
