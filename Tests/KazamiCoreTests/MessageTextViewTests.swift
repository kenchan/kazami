import AppKit
import Foundation
import SwiftUI
import Testing
@testable import KazamiCore

@MainActor
@Suite(.serialized) struct MessageTextViewTests {
    let link = URL(string: "https://example.com/a")!

    private func body(_ markdown: String, icons: Bool = true) throws -> NSAttributedString {
        let source = try AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        return MessageBody.attributed(source, color: .labelColor) { _ in
            guard icons else { return nil }
            let attachment = NSTextAttachment()
            attachment.bounds = CGRect(x: 0, y: -2, width: 14, height: 14)
            return attachment
        }
    }

    private func view(_ markdown: String, width: CGFloat = 400) throws -> (MessageTextView, NSWindow) {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: 300), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = MessageTextView.make()
        window.contentView?.addSubview(view)
        view.show(try body(markdown))
        view.frame = CGRect(origin: .zero, size: view.size(fitting: width))
        return (view, window)
    }

    /// The middle of the first place `text` is shown, in window coordinates.
    private func place(_ text: String, in view: MessageTextView, edge: CGFloat = 0.5) -> CGPoint {
        let glyphs = view.layoutManager!.glyphRange(forCharacterRange: (view.string as NSString).range(of: text), actualCharacterRange: nil)
        let rect = view.layoutManager!.boundingRect(forGlyphRange: glyphs, in: view.textContainer!)
        return view.convert(CGPoint(x: rect.minX + rect.width * edge, y: rect.midY), to: nil)
    }

    private func event(_ type: NSEvent.EventType, _ point: CGPoint, _ window: NSWindow, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }

    private func press(_ view: MessageTextView, _ window: NSWindow, from: CGPoint, to: CGPoint? = nil, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) {
        var moves = [event(.leftMouseUp, to ?? from, window, clicks: clicks)]
        if let to { moves.insert(event(.leftMouseDragged, to, window), at: 0) }
        view.nextMouseEvent = { _ in moves.isEmpty ? nil : moves.removeFirst() }
        view.mouseDown(with: event(.leftMouseDown, from, window, clicks: clicks, flags: flags))
    }

    private func copied(_ view: MessageTextView) -> String? {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.declareTypes(view.writablePasteboardTypes, owner: nil)
        _ = view.writeSelection(to: board, types: view.writablePasteboardTypes)
        #expect(board.types?.contains(.rtf) != true)
        return board.string(forType: .string)
    }

    /// A click on a link hung a TextKit 2 view.
    @Test func theViewUsesTextKit1() throws {
        // Not through view(_:): asking a TextKit 2 view for its layout manager makes it a TextKit 1 view.
        #expect(MessageTextView.make().textLayoutManager == nil)
    }

    @Test func aClickOnALinkOpensIt() throws {
        let (view, window) = try view("前の文 [記録](https://example.com/a) 後の文")
        var opened: [URL] = []
        view.onOpen = { opened.append($0) }
        press(view, window, from: place("記録", in: view))
        #expect(opened == [link])
        #expect(view.selectedRange().length == 0)
    }

    @Test func onlyTheLinkItselfOpens() throws {
        let (view, _) = try view("[記録](https://example.com/a)\n長い長い長い長い行")
        #expect(view.link(at: view.convert(place("記録", in: view), from: nil)) == link)
        #expect(view.link(at: view.convert(place("長い", in: view), from: nil)) == nil)
        #expect(view.link(at: CGPoint(x: view.bounds.maxX - 1, y: 5)) == nil)
    }

    @Test func aSelectionAcrossParagraphsAndLinksCopiesAsPlainText() throws {
        let (view, _) = try view("一行目 [記録](https://example.com/a) です\n\n- 項目\n- 最後")
        let (start, end) = ((view.string as NSString).range(of: "一行目"), (view.string as NSString).range(of: "最後"))
        view.setSelectedRange(NSUnionRange(start, end))
        #expect(copied(view) == "一行目 記録 です\n\n- 項目\n- 最後")
    }

    @Test func aDragThatStartsOnALinkSelectsInsteadOfOpening() throws {
        let (view, window) = try view("見て [abcdef](https://example.com/a) です")
        var opened = 0
        view.onOpen = { _ in opened += 1 }
        press(view, window, from: place("abcdef", in: view, edge: 0), to: place("です", in: view, edge: 1))
        #expect(copied(view) == "abcdef です")
        #expect(opened == 0)
        #expect(window.firstResponder === view)
    }

    @Test func aDoubleClickOnALinkOpensItOnceAndSelectsTheWord() throws {
        let (view, window) = try view("見て [abc def](https://example.com/a)")
        var opened = 0
        view.onOpen = { _ in opened += 1 }
        press(view, window, from: place("def", in: view))
        press(view, window, from: place("def", in: view), clicks: 2)
        #expect(copied(view) == "def")
        #expect(opened == 1)
        #expect(window.firstResponder === view)
    }

    @Test func aShiftClickOnALinkExtendsTheSelection() throws {
        let (view, window) = try view("前の文 [abcdef](https://example.com/a) 後の文")
        var opened = 0
        view.onOpen = { _ in opened += 1 }
        view.setSelectedRange((view.string as NSString).range(of: "の文 "))
        press(view, window, from: place("abc", in: view, edge: 1), flags: .shift)
        #expect(copied(view) == "の文 abc")
        view.setSelectedRange((view.string as NSString).range(of: "後の"))
        press(view, window, from: place("def", in: view, edge: 0), flags: .shift)
        #expect(copied(view) == "def 後の")
        #expect(opened == 0)
    }

    @Test func onlyAPressThatMayOpenALinkLeavesTheKeyboardWhereItWas() throws {
        let (view, window) = try view("前の文 [記録](https://example.com/a)")
        let onLink = place("記録", in: view)
        #expect(view.mayOpen(event(.leftMouseDown, onLink, window)))
        #expect(!view.mayOpen(event(.leftMouseDown, onLink, window, clicks: 2)))
        #expect(!view.mayOpen(event(.leftMouseDown, onLink, window, flags: .shift)))
        #expect(!view.mayOpen(event(.leftMouseDown, place("前の文", in: view), window)))
    }

    @Test func theMenuOpensLinksTheSameWayAndOffersNoEditing() throws {
        let (view, window) = try view("前の文 [記録](https://example.com/a)")
        var opened: [URL] = []
        view.onOpen = { opened.append($0) }
        #expect(view.menu(for: event(.rightMouseDown, place("前の文", in: view), window))?.items.map(\.title) == ["Copy text"])
        view.setSelectedRange(NSRange(location: 0, length: 2))
        let menu = try #require(view.menu(for: event(.rightMouseDown, place("記録", in: view), window)))
        #expect(menu.items.map(\.title) == ["Copy selection", "Copy text", "", "Open link", "Copy link"])
        menu.performActionForItem(at: 3)
        view.clicked(onLink: link, at: 0)
        #expect(opened == [link, link])
    }

    @Test func theMenuCopiesTheSourceOrTheLink() throws {
        let (view, window) = try view("前の文 [記録](https://example.com/a)")
        view.pasteboard = .withUniqueName()
        defer { view.pasteboard.releaseGlobally() }
        view.source = "前の文 [記録](https://example.com/a)"
        let menu = try #require(view.menu(for: event(.rightMouseDown, place("記録", in: view), window)))
        menu.performActionForItem(at: 0)
        #expect(view.pasteboard.string(forType: .string) == view.source)
        menu.performActionForItem(at: 3)
        #expect(view.pasteboard.string(forType: .string) == "https://example.com/a")
    }

    @Test(arguments: [("file:///tmp/a%20b.md", "/tmp/a b.md"), ("file://remote.example/a%20b.md#x", "file://remote.example/a%20b.md#x"),
                      ("file:///tmp/a%0Aecho%20b", "file:///tmp/a%0Aecho%20b"), ("file:///tmp/a%E2%80%AEb", "file:///tmp/a%E2%80%AEb")])
    func aCopiedFileLinkIsAPathOnlyWhenThatSaysItAll(_ url: String, _ expected: String) throws {
        let (view, window) = try view("[記録](\(url))")
        view.pasteboard = .withUniqueName()
        defer { view.pasteboard.releaseGlobally() }
        try #require(view.menu(for: event(.rightMouseDown, place("記録", in: view), window))).performActionForItem(at: 3)
        #expect(view.pasteboard.string(forType: .string) == expected)
    }

    @Test func leavingABubbleClearsItsSelection() throws {
        let (view, window) = try view("一つ目の文")
        window.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: 0, length: 3))
        window.makeFirstResponder(nil)
        #expect(view.selectedRange().length == 0)
    }

    @Test func aLinkGetsOneIconHoweverItsTextIsStyled() throws {
        let text = try body("[**太字** と `code`](https://example.com/a)")
        #expect(text.string.filter { $0.unicodeScalars.contains("\u{FFFC}") }.count == 1)
        #expect(MessageBody.plain(text, in: NSRange(location: 0, length: text.length)) == "太字 と code")
        let terminal = try body("[t180](kazami://focus?terminal=t180)", icons: false)
        #expect((terminal.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.isFixedPitch == true)
    }

    @Test(arguments: ["はい", "Plain English text that wraps over a few lines, so the widths can be compared.",
                      "**太字** と `code` を mixed にした文。\n\n- 項目 1\n- 項目 2 は `make test`\n", "a\n\n\nあ\n", "絵文字 🎉 を含む"])
    func theSizeIsTheOneSwiftUIGives(_ markdown: String) throws {
        let (view, _) = try view(markdown)
        let source = try AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        for width in [200, 368, 2000] as [CGFloat] {
            #expect(view.size(fitting: width) == NSHostingController(rootView: Text(source)).sizeThatFits(in: CGSize(width: width, height: .infinity)))
        }
    }

    @Test func aSelectionStaysOnItsWordsWhenLinksAppear() throws {
        let (view, _) = try view("子の abc と [def](https://example.com/a) を見る")
        view.setSelectedRange((view.string as NSString).range(of: "def を"))
        view.show(try body("子の [abc](https://example.com/b) と [def](https://example.com/a) を見る"))
        #expect(copied(view) == "def を")
        view.show(try body("別の文 def を見る"))
        #expect(view.selectedRange().length == 0)
    }

    @Test func theSizeHugsTheTextAndWraps() throws {
        let (view, _) = try view("短い\n\n文\n")
        let natural = view.size(fitting: .infinity)
        #expect(natural.width < 40)
        #expect(view.size(fitting: 300) == natural)
        view.show(try body("空白で折り返す文を、もっと狭い幅に入れる"))
        let wrapped = view.size(fitting: 100)
        #expect(wrapped.width <= 100)
        #expect(wrapped.height > view.size(fitting: .infinity).height)
    }

    @Test func markdownStylesBecomeFonts() throws {
        let text = try body("普通 **太字** `code` ~~消す~~", icons: false)
        func attributes(_ word: String) -> [NSAttributedString.Key: Any] {
            text.attributes(at: (text.string as NSString).range(of: word).location, effectiveRange: nil)
        }
        #expect((attributes("太字")[.font] as? NSFont)?.fontDescriptor.symbolicTraits.contains(.bold) == true)
        #expect((attributes("code")[.font] as? NSFont)?.isFixedPitch == true)
        #expect(attributes("消す")[.strikethroughStyle] != nil)
        #expect(attributes("普通")[.strikethroughStyle] == nil)
    }
}
