import AppKit

/// A message's text in the form the text view shows, and back to plain text.
public enum MessageBody {
    private static let iconMark = NSAttributedString.Key("KazamiLinkIcon")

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
                    // A word joiner, so a line does not end between the icon and its link.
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

    /// The text of a range, without the link icons.
    public static func plain(_ text: NSAttributedString, in range: NSRange) -> String {
        var result = ""
        text.enumerateAttribute(iconMark, in: range) { mark, part, _ in
            if mark == nil { result += (text.string as NSString).substring(with: part) }
        }
        return result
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
    /// What the context menu's 「テキストをコピー」 copies.
    public var source = ""
    /// The mouse's next move after a press on a link; tests hand in their own.
    var nextMouseEvent: (NSWindow) -> NSEvent? = { $0.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) }
    private var sizes: [CGFloat: CGSize] = [:]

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
        view.linkTextAttributes = [.foregroundColor: NSColor.linkColor, .cursor: NSCursor.pointingHand]
        return view
    }

    /// Replaces the text. A selection stays on the same words when only links changed.
    public func show(_ text: NSAttributedString) {
        guard let textStorage else { return }
        let kept = MessageBody.moved(selectedRange(), from: textStorage, to: text)
        textStorage.setAttributedString(text)
        sizes = [:]
        setSelectedRange(kept ?? NSRange(location: 0, length: 0))
    }

    /// The size the text takes when it may be at most `width` wide.
    public func size(fitting width: CGFloat) -> CGSize {
        let natural = measured(.greatestFiniteMagnitude)
        return width >= natural.width ? natural : measured(max(width, 1))
    }

    private func measured(_ width: CGFloat) -> CGSize {
        if let size = sizes[width] { return size }
        guard let layoutManager, let textContainer else { return .zero }
        textContainer.size = CGSize(width: width, height: .greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: textContainer)
        let used = CGSize(width: widestLine(), height: layoutManager.usedRect(for: textContainer).maxY)
        textContainer.size = CGSize(width: bounds.width, height: .greatestFiniteMagnitude)
        let size = CGSize(width: min(used.width.rounded(.up), width), height: used.height.rounded(.up))
        sizes[width] = size
        return size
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

    // Tab keeps going from field to field instead of through every bubble.
    public override var canBecomeKeyView: Bool { false }

    /// A click on a link leaves the keyboard where it was, so typing goes on in the input.
    public override var acceptsFirstResponder: Bool {
        if let event = NSApp.currentEvent, event.type == .leftMouseDown, event.window === window, link(at: event) != nil { return false }
        return super.acceptsFirstResponder
    }

    /// One bubble at a time shows a selection.
    public override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { setSelectedRange(NSRange(location: selectedRange().location, length: 0)) }
        return resigned
    }

    // Why not leave links to NSTextView: its link tracking is what hung, and it drags the
    // link away instead of selecting when the drag starts on one.
    public override func mouseDown(with event: NSEvent) {
        guard !event.modifierFlags.contains(.control), !event.modifierFlags.contains(.shift), let link = link(at: event), let window else {
            super.mouseDown(with: event)
            return
        }
        let granularity: NSSelectionGranularity = event.clickCount == 1 ? .selectByCharacter : event.clickCount == 2 ? .selectByWord : .selectByParagraph
        let anchor = insertionIndex(at: event)
        var selecting = event.clickCount > 1
        if selecting { select(from: anchor, to: anchor, by: granularity, in: window) }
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

    private func link(at event: NSEvent) -> URL? {
        link(at: convert(event.locationInWindow, from: nil))
    }

    func link(at point: CGPoint) -> URL? {
        guard let layoutManager, let textContainer, let textStorage, textStorage.length > 0 else { return nil }
        let glyph = layoutManager.glyphIndex(for: point, in: textContainer)
        // The nearest glyph also answers for the blank space past the end of a line.
        guard layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer).contains(point) else { return nil }
        return textStorage.attribute(.link, at: layoutManager.characterIndexForGlyph(at: glyph), effectiveRange: nil) as? URL
    }

    /// Links opened from the context menu or by VoiceOver.
    public override func clicked(onLink link: Any, at charIndex: Int) {
        if let url = link as? URL { onOpen(url) }
    }

    public override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    public override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string, let textStorage else { return false }
        return pboard.setString(MessageBody.plain(textStorage, in: selectedRange()), forType: .string)
    }

    public override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        let item = NSMenuItem(title: "テキストをコピー", action: #selector(copySource), keyEquivalent: "")
        item.target = self
        menu.insertItem(item, at: 0)
        menu.insertItem(.separator(), at: 1)
        return menu
    }

    @objc private func copySource() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(source, forType: .string)
    }
}
