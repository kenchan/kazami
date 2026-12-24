import Foundation
import Testing
@testable import KazamiCore

@Suite struct PaletteTests {
    private func luminance(_ hex: UInt32) -> Double {
        let parts = [16, 8, 0].map { (shift: UInt32) -> Double in
            let x = Double(Palette.Shade.part(hex, shift))
            return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
    }

    private func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let (low, high) = (min(luminance(a), luminance(b)), max(luminance(a), luminance(b)))
        return (high + 0.05) / (low + 0.05)
    }

    private func picked(dark: Bool) -> UInt32 {
        let (under, over, t) = (dark ? Palette.bubble.dark : Palette.bubble.light, dark ? Palette.picked.dark : Palette.picked.light, Palette.pickedOpacity(dark: dark))
        return [16, 8, 0].reduce(0) { hex, shift in
            hex | UInt32((Double(under >> shift & 255) * (1 - t) + Double(over >> shift & 255) * t).rounded()) << shift
        }
    }

    @Test(arguments: [Palette.faint, Palette.warning, Palette.link, Palette.actions, Palette.improve, Palette.routine])
    func textIsReadableOnTheGroundAndOnEveryBubble(shade: Palette.Shade) {
        for back in [Palette.ground.dark, Palette.bubble.dark, picked(dark: true)] { #expect(contrast(shade.dark, back) >= 4.5) }
        for back in [Palette.ground.light, Palette.bubble.light, picked(dark: false)] { #expect(contrast(shade.light, back) >= 4.5) }
    }

    @Test func bubblesAreLighterThanTheGround() {
        #expect(luminance(Palette.bubble.dark) > luminance(Palette.ground.dark) && luminance(Palette.bubble.light) > luminance(Palette.ground.light))
    }

    @Test func eachKindOfSuggestionHasItsColor() {
        func finding(_ kind: PatrolKind, title: String? = nil) -> PatrolFinding { PatrolFinding(id: "x", kind: kind, at: Date(), reasons: [], text: "t", title: title) }
        #expect(Palette.kind(of: finding(.actions)) == Palette.actions && Palette.kind(of: nil) == Palette.actions)
        #expect(Palette.kind(of: finding(.improve)) == Palette.improve)
        #expect(Palette.kind(of: finding(.actions, title: "朝のブリーフィング")) == Palette.routine)
    }
}
