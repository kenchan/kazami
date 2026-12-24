import AppKit
import Testing
@testable import KazamiCore

@Suite struct ChatPaletteTests {
    private func luminance(_ hex: UInt32) -> Double {
        let parts = [16, 8, 0].map { (shift: UInt32) -> Double in
            let x = Double(ChatPalette.Shade.part(hex, shift))
            return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
    }

    private func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let (low, high) = (min(luminance(a), luminance(b)), max(luminance(a), luminance(b)))
        return (high + 0.05) / (low + 0.05)
    }

    private func picked(dark: Bool) -> UInt32 {
        let (under, over, t) = (dark ? ChatPalette.bubble.dark : ChatPalette.bubble.light, dark ? ChatPalette.picked.dark : ChatPalette.picked.light, ChatPalette.pickedOpacity(dark: dark))
        return [16, 8, 0].reduce(0) { hex, shift in
            hex | UInt32((Double(under >> shift & 255) * (1 - t) + Double(over >> shift & 255) * t).rounded()) << shift
        }
    }

    @Test(arguments: [ChatPalette.faint, ChatPalette.warning, ChatPalette.link, ChatPalette.actions, ChatPalette.improve, ChatPalette.routine, ChatPalette.watch])
    func textIsReadableOnTheGroundAndOnEveryBubble(shade: ChatPalette.Shade) {
        for back in [ChatPalette.ground.dark, ChatPalette.bubble.dark, ChatPalette.quiet.dark, ChatPalette.header.dark, picked(dark: true)] { #expect(contrast(shade.dark, back) >= 4.5) }
        for back in [ChatPalette.ground.light, ChatPalette.bubble.light, ChatPalette.quiet.light, ChatPalette.header.light, picked(dark: false)] { #expect(contrast(shade.light, back) >= 4.5) }
    }

    @Test(arguments: [(NSAppearance.Name.aqua, ChatPalette.link.light), (.darkAqua, ChatPalette.link.dark)])
    func aShadeFollowsTheAppearance(name: NSAppearance.Name, hex: UInt32) throws {
        var seen: NSColor?
        try #require(NSAppearance(named: name)).performAsCurrentDrawingAppearance { seen = ChatPalette.link.color.usingColorSpace(.sRGB) }
        let color = try #require(seen)
        for (part, shift) in [(color.redComponent, 16), (color.greenComponent, 8), (color.blueComponent, 0)] as [(CGFloat, UInt32)] {
            #expect(abs(part - ChatPalette.Shade.part(hex, shift)) < 0.002)
        }
    }

    @Test func bubblesAreLighterThanTheGround() {
        #expect(luminance(ChatPalette.bubble.dark) > luminance(ChatPalette.ground.dark) && luminance(ChatPalette.bubble.light) > luminance(ChatPalette.ground.light))
    }

    @Test func theBarsStandOutFromTheBubbleAndTheGround() {
        for (bar, bubble) in [(ChatPalette.waiting, ChatPalette.bubble), (ChatPalette.report, ChatPalette.quiet)] {
            for back in [bubble, ChatPalette.ground] {
                #expect(contrast(bar.light, back.light) >= 3)
                #expect(contrast(bar.dark, back.dark) >= 3)
            }
        }
    }

    @Test func theWaitingBarIsNotTheColorOfAWarning() {
        #expect(contrast(ChatPalette.waiting.light, ChatPalette.warning.light) >= 1.5)
        #expect(contrast(ChatPalette.waiting.dark, ChatPalette.warning.dark) >= 1.3)
    }

    @Test func onlyReportsAndWaitingQuestionsHaveABar() {
        func bar(_ speaker: Speaker, _ text: String, _ state: QuestionState? = nil) -> ChatPalette.Shade? {
            ChatPalette.bar(of: ChatMessage(id: "m", speaker: speaker, text: text, timestamp: nil), state: state)
        }
        let question = "どこ？\n【選択肢】\n- A"
        #expect(bar(.peer("t1 child"), "終わった") == ChatPalette.report)
        #expect(bar(.peer("t1 child"), question) == ChatPalette.report)
        #expect(bar(.agent, question, .open) == ChatPalette.waiting)
        for state in [.answered("A"), .closed, .expired, .replaced, .withdrawn, .passed] as [QuestionState] { #expect(bar(.agent, question, state) == nil) }
        #expect(bar(.agent, "次は？\n【次の一手】\n- A", .open) == nil)
        for speaker in [.agent, .user, .app, .note] as [Speaker] { #expect(bar(speaker, "ふつうの文") == nil) }
    }

    @Test func eachKindOfSuggestionHasItsColor() {
        func finding(_ kind: PatrolKind, title: String? = nil) -> PatrolFinding { PatrolFinding(id: "x", kind: kind, at: Date(), reasons: [], text: "t", title: title) }
        #expect(ChatPalette.kind(of: finding(.actions)) == ChatPalette.actions && ChatPalette.kind(of: nil) == ChatPalette.actions)
        #expect(ChatPalette.kind(of: finding(.improve)) == ChatPalette.improve)
        #expect(ChatPalette.kind(of: finding(.actions, title: "朝のブリーフィング")) == ChatPalette.routine)
        let watch = PatrolFinding(id: "x", at: Date(), reasons: [], text: "t", title: "Slack の見張り", logPath: "patrol-log/watches.md")
        #expect(ChatPalette.kind(of: watch) == ChatPalette.watch)
    }
}
