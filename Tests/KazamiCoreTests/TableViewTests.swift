import AppKit
import Testing
@testable import KazamiCore

@MainActor
@Suite(.serialized) struct TableViewTests {
    private func rendered(_ markdown: String) throws -> ([[AttributedString]], MarkdownTable) {
        guard case .table(let table)? = MessageBlock.split(markdown).first else { throw CocoaError(.featureUnsupported) }
        return (table.rendered(parse: { (try? AttributedString(markdown: $0, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString($0) },
                               link: { Linkify.apply(to: &$0, exists: { _ in false }) }), table)
    }

    private func view(_ markdown: String, width: CGFloat = 400) throws -> (TableView, NSWindow) {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = TableView()
        window.contentView?.addSubview(view)
        let (cells, table) = try rendered(markdown)
        view.show(cells, alignments: table.alignments, color: .labelColor, rule: .gray, ground: .lightGray) { _ in nil }
        view.frame = CGRect(origin: .zero, size: view.size(fitting: width))
        view.layoutSubtreeIfNeeded()
        return (view, window)
    }

    private func rect(_ word: String, in view: TableView) throws -> CGRect {
        let manager = try #require(view.text.layoutManager)
        let glyphs = manager.glyphRange(forCharacterRange: (view.text.string as NSString).range(of: word), actualCharacterRange: nil)
        return manager.boundingRect(forGlyphRange: glyphs, in: try #require(view.text.textContainer))
    }

    private let sample = "| 日時 | 予定 | 件数 |\n|---|:-:|--:|\n| 9:00 | 朝会 | 3 |\n| 10:00 | [資料](https://example.com/a) と `x \\| y` | 12 |"
    private let wide = "| a列 | b列 | c列 | d列 | e列 |\n|---|---|---|---|---|\n|" + String(repeating: " 折り返すほど長い日本語の文が入っています |", count: 5)

    @Test func cellsOfARowAreSideBySideAndRowsBelowEachOther() throws {
        let (view, _) = try view(sample)
        let (time, meeting, count, next) = (try rect("9:00", in: view), try rect("朝会", in: view), try rect("3", in: view), try rect("10:00", in: view))
        #expect(time.maxX < meeting.minX && meeting.maxX < count.minX)
        #expect(time.midY == meeting.midY && next.minY > time.maxY)
        let (counts, meetings) = (try rect("件数", in: view), try rect("予定", in: view))
        #expect(abs(count.maxX - counts.maxX) < 1 && abs(meeting.midX - meetings.midX) < 1)
    }

    @Test func aSelectionAcrossCellsCopiesWithTabs() throws {
        let (view, _) = try view(sample)
        let text = try #require(view.text.textStorage)
        #expect(MessageBody.plain(text, in: NSRange(location: 0, length: text.length)) == "日時\t予定\t件数\n9:00\t朝会\t3\n10:00\t資料 と x | y\t12\n")
        view.text.setSelectedRange(NSUnionRange((view.text.string as NSString).range(of: "会"), (view.text.string as NSString).range(of: "10")))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.declareTypes([.string], owner: nil)
        #expect(view.text.writeSelection(to: board, type: .string) && board.string(forType: .string) == "会\t3\n10")
    }

    @Test func aLinkInACellIsUnderThePointer() throws {
        let (view, _) = try view(sample)
        let place = try rect("資料", in: view)
        #expect(view.text.link(at: CGPoint(x: place.midX, y: place.midY)) == URL(string: "https://example.com/a"))
        let other = try rect("朝会", in: view)
        #expect(view.text.link(at: CGPoint(x: other.midX, y: other.midY)) == nil)
    }

    @Test func theHeaderIsBoldAndCodeKeepsItsFont() throws {
        let (view, _) = try view(sample)
        func font(_ word: String) -> NSFont? { view.text.textStorage?.attribute(.font, at: (view.text.string as NSString).range(of: word).location, effectiveRange: nil) as? NSFont }
        #expect(font("予定")?.fontDescriptor.symbolicTraits.contains(.bold) == true)
        #expect(font("朝会")?.fontDescriptor.symbolicTraits.contains(.bold) == false)
        #expect(font("x | y")?.isFixedPitch == true)
    }

    @Test func aBareAddressDoesNotRunIntoTheNextCell() throws {
        let (cells, _) = try rendered("| a | b |\n|---|---|\n| https://example.com/a | b |")
        #expect(cells[1][0].runs.compactMap(\.link) == [URL(string: "https://example.com/a")])
        #expect(cells[1][1].runs.allSatisfy { $0.link == nil })
    }

    @Test func aLineBreakWrittenAsAnEntityStaysInItsCell() throws {
        let (cells, _) = try rendered("| a | b |\n|---|---|\n| x&#10;**y**&#x2028;z | b |")
        #expect(cells.map { $0.map { String($0.characters) } } == [["a", "b"], ["x y z", "b"]])
    }

    @Test func aTableThatFitsHugsItsText() throws {
        let (view, _) = try view(sample)
        #expect(view.size(fitting: 400).width < 300)
        #expect(view.size(fitting: 400) == view.size(fitting: .infinity))
    }

    @Test func aWideTableStaysInTheBubbleAndMovesSideways() throws {
        for width in [120, 260, 372] as [CGFloat] {
            let (view, _) = try view(wide, width: width)
            #expect(view.frame.width == width)
            #expect(view.text.frame.width > width)
            for column in ["a", "b", "c", "d", "e"] { #expect(try rect("\(column)列", in: view).height < 20) }
            #expect(view.text.frame.height < view.frame.height)
        }
    }

    @Test func theSizeDoesNotDependOnWhatWasAskedBefore() throws {
        let (view, _) = try view(wide)
        let (narrow, broad) = (view.size(fitting: 300), view.size(fitting: 1000))
        #expect(broad.height < narrow.height && broad.width <= 1000)
        for (width, size) in [(1000, broad), (300, narrow), (1000, broad)] as [(CGFloat, CGSize)] {
            let (fresh, _) = try self.view(wide, width: width)
            #expect(fresh.size(fitting: width) == size && view.size(fitting: width) == size)
        }
    }

    private final class Chat: NSView {
        var scrolled = 0
        override func scrollWheel(with event: NSEvent) { scrolled += 1 }
    }

    @Test func scrollingUpAndDownOverATableMovesTheChat() throws {
        func scroll(_ view: TableView, x: Int32, y: Int32) throws -> Int {
            let chat = Chat(frame: CGRect(x: 0, y: 0, width: 400, height: 400))
            view.removeFromSuperview()
            chat.addSubview(view)
            let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0))
            view.scrollWheel(with: try #require(NSEvent(cgEvent: event)))
            return chat.scrolled
        }
        let (broad, _) = try view(wide, width: 260)
        #expect(try scroll(broad, x: 0, y: -20) == 1)
        #expect(try scroll(broad, x: -20, y: 2) == 0)
        let (small, _) = try view(sample)
        #expect(try scroll(small, x: -20, y: 0) == 1)
    }
}
