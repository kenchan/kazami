import AppKit

extension MarkdownTable {
    /// The cells with their Markdown styles and links. `parse` reads the Markdown of one cell, `link` links the bare addresses in all of them.
    // Why link all cells at once: it looks for each terminal's name, too slow to do for every cell.
    public func rendered(parse: (String) -> AttributedString, link: (inout AttributedString) -> Void) -> [[AttributedString]] {
        var all = AttributedString()
        for (index, row) in rows.enumerated() {
            for cell in row {
                var cell = Self.onOneLine(parse(cell))
                if index == 0 {
                    for run in cell.runs { cell[run.range].inlinePresentationIntent = (run.inlinePresentationIntent ?? []).union(.stronglyEmphasized) }
                }
                all += cell
                all += AttributedString("\n")
            }
        }
        link(&all)
        var cells: [AttributedString] = []
        var start = all.startIndex
        for at in all.characters.indices where all.characters[at] == "\n" {
            cells.append(AttributedString(all[start..<at]))
            start = all.characters.index(after: at)
        }
        return stride(from: 0, to: cells.count, by: alignments.count).map { Array(cells[$0..<($0 + alignments.count)]) }
    }

    /// Markdown can still put a line break in a cell, as `&#10;`, and a break ends the cell in the text view.
    private static func onOneLine(_ cell: AttributedString) -> AttributedString {
        guard cell.characters.contains(where: \.isNewline) else { return cell }
        return cell.runs.reduce(into: AttributedString()) { result, run in
            result += AttributedString(String(cell[run.range].characters.map { $0.isNewline ? " " : $0 }), attributes: run.attributes)
        }
    }
}

/// How wide the columns of a table are.
struct TableColumns {
    /// What each column takes with no line wrapped.
    let natural: [CGFloat]
    /// A column with more text than this wraps, but never to less.
    let narrowest: CGFloat

    /// The widths for a table that should take at most `available`. More than that in all when the columns do not fit at their narrowest.
    /// Wrapped columns take all of `available` but its fraction, so a table given the width it asked for keeps its columns.
    func widths(fitting available: CGFloat) -> [CGFloat] {
        let available = available.rounded(.down)
        guard natural.reduce(0, +) > available else { return natural }
        let least = natural.map { min($0, narrowest) }
        let room = available - least.reduce(0, +)
        guard room > 0 else { return least }
        let wanted = zip(natural, least).map { $0 - $1 }
        let share = room / wanted.reduce(0, +)
        var widths = zip(least, wanted).map { ($0 + $1 * share).rounded(.down) }
        if let widest = wanted.indices.max(by: { wanted[$0] < wanted[$1] }) { widths[widest] += available - widths.reduce(0, +) }
        return widths
    }
}

/// A table of a message. Its text can be selected across cells, and copies with a tab between them.
/// One too wide for its bubble moves sideways.
public final class TableView: NSScrollView {
    public let text = MessageTextView.make()
    private var columns = TableColumns(natural: [], narrowest: 0)
    private var blocks: [[NSTextTableBlock]] = []
    private var widths: [CGFloat] = []
    private var heights: [[CGFloat]: CGFloat] = [:]
    /// Whether the scroll gesture going on moves the table rather than the chat.
    private var movesTable = false

    private static let padding = CGSize(width: 8, height: 4)

    public override init(frame: NSRect) {
        super.init(frame: frame)
        drawsBackground = false
        borderType = .noBorder
        hasHorizontalScroller = true
        autohidesScrollers = true
        verticalScrollElasticity = .none
        documentView = text
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// `rule` is the color of the lines between rows, `ground` the one behind the header.
    public func show(_ rows: [[AttributedString]], alignments: [MarkdownTable.Alignment], color: NSColor, rule: NSColor, ground: NSColor,
                     icon: (LinkKind) -> NSTextAttachment?) {
        let table = NSTextTable()
        table.numberOfColumns = alignments.count
        table.layoutAlgorithm = .fixedLayoutAlgorithm
        let whole = NSMutableAttributedString()
        var natural = [CGFloat](repeating: 1, count: alignments.count)
        blocks = rows.enumerated().map { row, cells in
            cells.enumerated().map { column, cell in
                let content = NSMutableAttributedString(attributedString: MessageBody.attributed(cell, color: color, icon: icon))
                natural[column] = max(natural[column], content.size().width.rounded(.up) + 1)
                let block = NSTextTableBlock(table: table, startingRow: row, rowSpan: 1, startingColumn: column, columnSpan: 1)
                for edge in [NSRectEdge.minX, .maxX] { block.setWidth(Self.padding.width, type: .absoluteValueType, for: .padding, edge: edge) }
                for edge in [NSRectEdge.minY, .maxY] { block.setWidth(Self.padding.height, type: .absoluteValueType, for: .padding, edge: edge) }
                if row < rows.count - 1 { block.setWidth(1, type: .absoluteValueType, for: .border, edge: .maxY) }
                block.setBorderColor(rule)
                if row == 0 { block.backgroundColor = ground }
                content.append(MessageBody.cellEnd(isLast: column == cells.count - 1, color: color))
                let style = NSMutableParagraphStyle()
                style.textBlocks = [block]
                style.alignment = switch alignments[column] {
                case .natural: .natural
                case .left: .left
                case .center: .center
                case .right: .right
                }
                content.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: content.length))
                whole.append(content)
                return block
            }
        }
        // Why not in points: 8 characters of Japanese should fit at any text size.
        columns = TableColumns(natural: natural, narrowest: (NSFont.preferredFont(forTextStyle: .body).pointSize * 8).rounded(.up))
        widths = []
        heights = [:]
        text.show(whole)
        needsLayout = true
    }

    /// The size the table takes when it may be at most `width` wide.
    public func size(fitting width: CGFloat) -> CGSize {
        let widths = widths(fitting: width)
        let (total, height) = (total(widths), height(widths))
        // Why not only when the scroll bar always shows: AppKit may say so only after the first layout,
        // and the bar would cover the last row.
        let scroller = total > width ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        return CGSize(width: min(total, max(width, 0)), height: height + scroller)
    }

    private func widths(fitting width: CGFloat) -> [CGFloat] {
        columns.widths(fitting: width - CGFloat(columns.natural.count) * Self.padding.width * 2)
    }

    private func total(_ widths: [CGFloat]) -> CGFloat {
        widths.reduce(0) { $0 + $1 + Self.padding.width * 2 }
    }

    private func height(_ widths: [CGFloat]) -> CGFloat {
        if let known = heights[widths] { return known }
        guard let manager = text.layoutManager, let container = text.textContainer else { return 0 }
        arrange(widths)
        manager.ensureLayout(for: container)
        // The line after the last cell's end is not part of the table.
        let height = (manager.extraLineFragmentTextContainer == nil ? manager.usedRect(for: container).maxY : manager.extraLineFragmentRect.minY).rounded(.up)
        heights[widths] = height
        return height
    }

    private func arrange(_ widths: [CGFloat]) {
        guard widths != self.widths, let storage = text.textStorage, let manager = text.layoutManager else { return }
        self.widths = widths
        for row in blocks {
            for (block, width) in zip(row, widths) { block.setContentWidth(width, type: .absoluteValueType) }
        }
        text.setFrameSize(CGSize(width: total(widths), height: text.frame.height))
        manager.invalidateLayout(forCharacterRange: NSRange(location: 0, length: storage.length), actualCharacterRange: nil)
    }

    /// Shows for a moment that a table goes on past its edge, which may fall between two columns.
    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { flashScrollers() }
    }

    public override func layout() {
        let widths = widths(fitting: bounds.width)
        let height = height(widths)
        arrange(widths)
        text.setFrameSize(CGSize(width: total(widths), height: height))
        super.layout()
    }

    // Why not leave it to NSScrollView: it keeps a gesture up or down to itself, and the chat would
    // stop under the pointer at every table.
    public override func scrollWheel(with event: NSEvent) {
        if !event.phase.isDisjoint(with: [.began, .mayBegin]) || event.phase.isEmpty && event.momentumPhase.isEmpty {
            movesTable = text.frame.width > contentView.bounds.width && abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
        }
        if movesTable { super.scrollWheel(with: event) } else { nextResponder?.scrollWheel(with: event) }
    }
}
