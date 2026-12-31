import AppKit

/// A message's text in the form the text view shows, and back to plain text.
public enum MessageBody {
    private static let iconMark = NSAttributedString.Key("KazamiLinkIcon")
    private static let cellMark = NSAttributedString.Key("KazamiCellEnd")

    /// The text with its Markdown styles as fonts, and an icon before each link that says where it leads.
    public static func attributed(_ source: AttributedString, color: NSColor, icon: (LinkKind) -> NSTextAttachment?) -> NSAttributedString {
        let result = NSMutableAttributedString()
        var previous: URL?
        for run in source.runs {
            let intent = run.inlinePresentationIntent ?? []
            var attributes: [NSAttributedString.Key: Any] = [.font: font(for: intent), .foregroundColor: color]
            if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link {
                attributes[.link] = link
                let kind = LinkKind.of(link)
                if link != previous, let kind, let attachment = icon(kind) {
                    let mark = NSMutableAttributedString(attachment: attachment)
                    // Why not the icon alone: a line could then end between it and its link.
                    mark.append(NSAttributedString(string: "\u{2060}"))
                    mark.addAttributes([.font: font(for: []), .foregroundColor: color, iconMark: true], range: NSRange(location: 0, length: mark.length))
                    result.append(mark)
                }
                if kind == .terminal { attributes[.font] = font(for: .code) }
            }
            previous = run.link
            result.append(NSAttributedString(string: String(source[run.range].characters), attributes: attributes))
        }
        return result
    }

    /// The line break that ends a table's cell in the text view.
    static func cellEnd(isLast: Bool, color: NSColor) -> NSAttributedString {
        var attributes: [NSAttributedString.Key: Any] = [.font: font(for: []), .foregroundColor: color]
        attributes[cellMark] = isLast ? "\n" : "\t"
        return NSAttributedString(string: "\n", attributes: attributes)
    }

    /// The text of a range, without the link icons, and with a tab between the cells of a table's row.
    public static func plain(_ text: NSAttributedString, in range: NSRange) -> String {
        var result = ""
        text.enumerateAttributes(in: range) { attributes, part, _ in
            if let end = attributes[cellMark] as? String {
                result += String(repeating: end, count: part.length)
            } else if attributes[iconMark] == nil {
                result += (text.string as NSString).substring(with: part)
            }
        }
        return result
    }

    /// The text of a range as it is copied: `plain`, but where it takes in more than one cell of a table, a cell a
    /// spreadsheet would run as a formula gets a `'` in front.
    // Why: such text goes into a spreadsheet cell by cell, and a message can carry text from outside.
    static func copied(_ text: NSAttributedString, in range: NSRange) -> String {
        let plain = plain(text, in: range)
        var hasCells = false
        text.enumerateAttribute(cellMark, in: range) { mark, _, stop in
            if mark != nil { (hasCells, stop.pointee) = (true, true) }
        }
        guard hasCells else { return plain }
        return plain.split(separator: "\n", omittingEmptySubsequences: false).map { row in
            row.split(separator: "\t", omittingEmptySubsequences: false).map { isFormula($0) ? "'" + $0 : String($0) }.joined(separator: "\t")
        }.joined(separator: "\n")
    }

    private static func isFormula(_ cell: Substring) -> Bool {
        guard cell.count > 1, let first = cell.first(where: { !$0.isWhitespace }), "=+-@＝＋－＠".contains(first) else { return false }
        return cell.wholeMatch(of: #/\s*[-+][\d.,]+\s*%?\s*/#) == nil
    }

    /// Where a range of `old` is in `new`, when both have the same text and differ only in icons.
    static func moved(_ range: NSRange, from old: NSAttributedString, to new: NSAttributedString) -> NSRange? {
        let whole = { (text: NSAttributedString) in plain(text, in: NSRange(location: 0, length: text.length)) }
        guard range.length > 0, whole(old) == whole(new) else { return nil }
        let start = plain(old, in: NSRange(location: 0, length: range.location)).utf16.count
        let length = plain(old, in: range).utf16.count
        guard length > 0 else { return nil }
        let first = offset(ofPlain: start, in: new)
        return NSRange(location: first, length: offset(ofPlain: start + length - 1, in: new) + 1 - first)
    }

    private static func offset(ofPlain target: Int, in text: NSAttributedString) -> Int {
        var passed = 0
        var found = text.length
        text.enumerateAttribute(iconMark, in: NSRange(location: 0, length: text.length)) { mark, part, stop in
            guard mark == nil else { return }
            if target < passed + part.length {
                found = part.location + target - passed
                stop.pointee = true
            }
            passed += part.length
        }
        return found
    }

    private static func font(for intent: InlinePresentationIntent) -> NSFont {
        // Why not preferredFont itself: its leading makes lines taller than SwiftUI's.
        let body = NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .body).pointSize)
        let bold = intent.contains(.stronglyEmphasized)
        var font = intent.contains(.code) ? NSFont.monospacedSystemFont(ofSize: body.pointSize, weight: bold ? .bold : .regular)
            : bold ? NSFont.systemFont(ofSize: body.pointSize, weight: .bold) : body
        if intent.contains(.emphasized) {
            font = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.italic)), size: 0) ?? font
        }
        return font
    }
}

/// The text of one bubble: selectable from any point to any other, with links that open on a click.
/// Copies are plain text without the link icons.
public final class MessageTextView: NSTextView {
    public var onOpen: (URL) -> Void = { _ in }
    /// What the context menu's "Copy text" copies.
    public var source = ""
    /// The mouse's next move after a press on a link; tests hand in their own.
    var nextMouseEvent: (NSWindow) -> NSEvent? = { $0.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) }
    /// Where the context menu's items copy to.
    var pasteboard = NSPasteboard.general
    private var natural: CGSize?
    private var wrapped: (width: CGFloat, size: CGSize)?

    // Why not the default TextKit 2 view: SwiftUI's selectable Text is one, and a click on
    // a link in it spun forever in textSelectionsInteractingAtPoint.
    public static func make() -> MessageTextView {
        let view = MessageTextView(usingTextLayoutManager: false)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.linkTextAttributes = [.foregroundColor: ChatPalette.link.color, .cursor: NSCursor.pointingHand]
        return view
    }

    /// Replaces the text. A selection stays on the same words when only links changed.
    public func show(_ text: NSAttributedString) {
        guard let textStorage else { return }
        let kept = MessageBody.moved(selectedRange(), from: textStorage, to: text)
        textStorage.setAttributedString(text)
        natural = nil
        wrapped = nil
        setSelectedRange(kept ?? NSRange(location: 0, length: 0))
    }

    /// The size the text takes when it may be at most `width` wide.
    public func size(fitting width: CGFloat) -> CGSize {
        if width == .infinity {
            let size = natural ?? measured(.greatestFiniteMagnitude)
            natural = size
            return size
        }
        if let wrapped, wrapped.width == width { return wrapped.size }
        let size = measured(max(width, 1))
        wrapped = (width, size)
        return size
    }

    private func measured(_ width: CGFloat) -> CGSize {
        guard let layoutManager, let textContainer else { return .zero }
        textContainer.size = CGSize(width: width, height: .greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: textContainer)
        let used = CGSize(width: widestLine(), height: layoutManager.usedRect(for: textContainer).maxY)
        textContainer.size = CGSize(width: bounds.width, height: .greatestFiniteMagnitude)
        return CGSize(width: min(used.width.rounded(.up), width), height: used.height.rounded(.up))
    }

    // Why not usedRect: a line that ends in a line break counts as wide as the container.
    private func widestLine() -> CGFloat {
        guard let layoutManager, let textContainer, let text = textStorage?.string as NSString? else { return 0 }
        var widest: CGFloat = 0
        layoutManager.enumerateLineFragments(forGlyphRange: layoutManager.glyphRange(for: textContainer)) { _, used, _, glyphs, _ in
            let line = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            let last = text.rangeOfCharacter(from: CharacterSet.newlines.inverted, options: .backwards, range: line)
            guard last.location != NSNotFound else { return }
            let end = layoutManager.glyphRange(forCharacterRange: last, actualCharacterRange: nil)
            let broken = NSMaxRange(last) < NSMaxRange(line)
            widest = max(widest, broken ? layoutManager.boundingRect(forGlyphRange: end, in: textContainer).maxX : used.maxX)
        }
        return widest
    }

    // Why not a stop for Tab: it would go through every bubble before the next field.
    public override var canBecomeKeyView: Bool { false }

    /// A click on a link leaves the keyboard where it was, so typing goes on in the input.
    public override var acceptsFirstResponder: Bool {
        if let event = NSApp.currentEvent, event.type == .leftMouseDown, event.window === window, mayOpen(event) { return false }
        return super.acceptsFirstResponder
    }

    /// One bubble at a time shows a selection.
    public override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { setSelectedRange(NSRange(location: selectedRange().location, length: 0)) }
        return resigned
    }

    // Why not leave links to NSTextView: it drags the link away instead of selecting when
    // the drag starts on one, and its link tracking is where the TextKit 2 view hung.
    public override func mouseDown(with event: NSEvent) {
        guard !event.modifierFlags.contains(.control), let link = link(at: event), let window else {
            super.mouseDown(with: event)
            return
        }
        let granularity: NSSelectionGranularity = event.clickCount == 1 ? .selectByCharacter : event.clickCount == 2 ? .selectByWord : .selectByParagraph
        let pressed = insertionIndex(at: event)
        let extending = event.modifierFlags.contains(.shift)
        let selected = selectedRange()
        let anchor = !extending ? pressed : pressed < selected.location ? NSMaxRange(selected) : selected.location
        var selecting = !mayOpen(event)
        if selecting { select(from: anchor, to: pressed, by: granularity, in: window) }
        while let next = nextMouseEvent(window) {
            if next.type == .leftMouseUp { break }
            let moved = hypot(next.locationInWindow.x - event.locationInWindow.x, next.locationInWindow.y - event.locationInWindow.y)
            guard selecting || moved > 3 else { continue }
            selecting = true
            autoscroll(with: next)
            select(from: anchor, to: insertionIndex(at: next), by: granularity, in: window)
        }
        if !selecting { onOpen(link) }
    }

    private func select(from anchor: Int, to end: Int, by granularity: NSSelectionGranularity, in window: NSWindow) {
        if window.firstResponder !== self { window.makeFirstResponder(self) }
        let range = NSRange(location: min(anchor, end), length: abs(end - anchor))
        setSelectedRange(selectionRange(forProposedRange: range, granularity: granularity))
    }

    private func insertionIndex(at event: NSEvent) -> Int {
        characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
    }

    /// Whether a press opens a link unless the mouse then moves, rather than selecting at once.
    func mayOpen(_ event: NSEvent) -> Bool {
        event.clickCount == 1 && event.modifierFlags.isDisjoint(with: [.shift, .control]) && link(at: event) != nil
    }

    private func link(at event: NSEvent) -> URL? {
        link(at: convert(event.locationInWindow, from: nil))
    }

    func link(at point: CGPoint) -> URL? {
        guard let layoutManager, let textContainer, let textStorage, textStorage.length > 0 else { return nil }
        let glyph = layoutManager.glyphIndex(for: point, in: textContainer)
        // Why not the nearest glyph alone: it also answers for the blank space past the end of a line.
        guard layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer).contains(point) else { return nil }
        return textStorage.attribute(.link, at: layoutManager.characterIndexForGlyph(at: glyph), effectiveRange: nil) as? URL
    }

    /// Links opened other than by a click, such as by VoiceOver.
    public override func clicked(onLink link: Any, at charIndex: Int) {
        if let url = link as? URL { onOpen(url) }
    }

    public override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    public override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string, let textStorage else { return false }
        return pboard.setString(MessageBody.copied(textStorage, in: selectedRange()), forType: .string)
    }

    // Why not NSTextView's own menu: it offers editing, and its Open With skips `onOpen`.
    public override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.allowsContextMenuPlugIns = false
        func add(_ title: String, _ action: Selector, _ value: Any? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = value
            menu.addItem(item)
        }
        if selectedRange().length > 0 { add(String(localized: "Copy selection"), #selector(copy(_:))) }
        add(String(localized: "Copy text"), #selector(copySource))
        if let link = link(at: event) {
            menu.addItem(.separator())
            add(String(localized: "Open link"), #selector(openLink), link)
            add(String(localized: "Copy link"), #selector(copyLink), link)
        }
        return menu
    }

    @objc private func openLink(_ item: NSMenuItem) {
        if let link = item.representedObject as? URL { onOpen(link) }
    }

    @objc private func copyLink(_ item: NSMenuItem) {
        guard let link = item.representedObject as? URL else { return }
        pasteboard.clearContents()
        // Why not the path of every file link: it drops a remote host, a query and a fragment,
        // and an encoded line break in it would run what follows when pasted into a shell.
        let isPlainPath = link.isFileURL && (link.host ?? "").isEmpty && link.query == nil && link.fragment == nil
            && link.path.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
        pasteboard.setString(isPlainPath ? link.path : link.absoluteString, forType: .string)
    }

    @objc private func copySource() {
        pasteboard.clearContents()
        pasteboard.setString(source, forType: .string)
    }
}
