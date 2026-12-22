import AppKit
import Foundation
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

    private func event(_ type: NSEvent.EventType, _ point: CGPoint, _ window: NSWindow, clicks: Int = 1) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }

    private func press(_ view: MessageTextView, _ window: NSWindow, from: CGPoint, to: CGPoint? = nil, clicks: Int = 1) {
        var moves = [event(.leftMouseUp, to ?? from, window, clicks: clicks)]
        if let to { moves.insert(event(.leftMouseDragged, to, window), at: 0) }
        view.nextMouseEvent = { _ in moves.isEmpty ? nil : moves.removeFirst() }
        view.mouseDown(with: event(.leftMouseDown, from, window, clicks: clicks))
    }

    private func copied(_ view: MessageTextView) -> String? {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.declareTypes(view.writablePasteboardTypes, owner: nil)
        for type in view.writablePasteboardTypes { _ = view.writeSelection(to: board, type: type) }
        #expect(board.types?.contains(.rtf) != true)
        return board.string(forType: .string)
    }

    @Test func everyClickOnALinkOpensIt() throws {
        let (view, window) = try view("前の文 [記録](https://example.com/a) 後の文")
        var opened: [URL] = []
        view.onOpen = { opened.append($0) }
        for _ in 0..<50 { press(view, window, from: place("記録", in: view)) }
        #expect(opened == Array(repeating: link, count: 50))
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

    @Test func aDoubleClickOnALinkSelectsTheWord() throws {
        let (view, window) = try view("見て [abc def](https://example.com/a)")
        press(view, window, from: place("def", in: view), clicks: 2)
        #expect(copied(view) == "def")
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
