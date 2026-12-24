import AppKit
import Testing
@testable import KazamiCore

@Suite struct CodeFenceTests {
    private func rendered(_ text: String) -> AttributedString {
        CodeFence.rendered(text) { (try? AttributedString(markdown: $0, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString($0) }
    }

    private func code(_ text: String) -> [String] {
        let text = rendered(text)
        return text.runs.filter { $0.inlinePresentationIntent?.contains(.code) == true }.map { String(text[$0.range].characters) }
    }

    @Test func aBlockKeepsItsLinesAndIndentation() {
        let text = "**文面**です。\n\n```\n件名: お知らせ\n\n  - 一つ目 **そのまま**\n\t- 二つ目 \\| &amp;\n```\n\n以上。"
        #expect(String(rendered(text).characters) == "文面です。\n\n件名: お知らせ\n\n  - 一つ目 **そのまま**\n\t- 二つ目 \\| &amp;\n\n以上。")
        #expect(code(text) == ["件名: お知らせ\n\n  - 一つ目 **そのまま**\n\t- 二つ目 \\| &amp;"])
    }

    @Test(arguments: [("```swift\nlet a = 1\n  b\n```", "let a = 1\n  b"), ("~~~\n```\na\n~~~", "```\na"), ("````\n```\na\n```\n````", "```\na\n```"),
                      ("```\na\n- ```\nb\n```", "a\n- ```\nb"), ("```\n\n\na\n\n```", "\n\na\n"), ("```\na\nb", "a\nb"),
                      ("   ```\n   a\n     b\n c\n   ```", "a\n  b\nc")])
    func whatIsBetweenTheMarksIsTheCode(_ text: String, _ expected: String) {
        #expect(code(text) == [expected])
        #expect(String(rendered(text).characters) == expected)
    }

    @Test func aBlockInAListOrAQuoteKeepsItsMarker() {
        #expect(String(rendered("- ```\n  a\n    b\n  ```\n- c").characters) == "- a\n  b\n- c")
        #expect(String(rendered("> ```\n> a\n>   b\n> ```\n> c").characters) == "> a\n>   b\n> c")
    }

    @Test(arguments: ["", "文\n\n文\n", "`a` と ```b``` です", "**太字**\n- `x`", "~~消す~~"])
    func textWithoutABlockIsReadAsBefore(_ text: String) throws {
        #expect(rendered(text) == (try AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))))
    }

    @Test func aBlockWithNothingInItLeavesNoLine() {
        #expect(String(rendered("前\n```\n```\n後").characters) == "前\n後")
    }

    @Test func twoBlocksAreReadApart() {
        #expect(code("```\na\nb\n```\n**中**\n```\nc\n```") == ["a\nb", "c"])
    }

    @MainActor @Test func aSelectionCopiesTheLinesAsWrittenHoweverTheyWrap() throws {
        _ = NSApplication.shared
        let written = "宛先の皆さん\n\n  " + String(repeating: "折り返すほど長い行です。", count: 10) + "\n\t終わり https://example.com/a"
        var text = rendered("これを送ってください。\n```\n\(written)\n```\nどうですか")
        Linkify.apply(to: &text, exists: { _ in false })
        let view = MessageTextView.make()
        view.show(MessageBody.attributed(text, color: .labelColor) { _ in NSTextAttachment() })
        #expect(view.size(fitting: 200).width <= 200 && view.size(fitting: 200).height > view.size(fitting: .infinity).height)
        let shown = view.string as NSString
        view.setSelectedRange(NSUnionRange(shown.range(of: "宛先"), shown.range(of: "example.com/a")))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.declareTypes([.string], owner: nil)
        #expect(view.writeSelection(to: board, type: .string) && board.string(forType: .string) == written)
    }
}
