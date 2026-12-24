import Foundation

/// A Markdown table: a header, a line like `|---|:-:|`, and rows.
public struct MarkdownTable: Equatable, Sendable {
    public enum Alignment: Equatable, Sendable {
        case natural, left, center, right
    }

    public var alignments: [Alignment]
    /// The header first. Each row has a cell for each column, as Markdown without the `\` of a `\|`.
    public var rows: [[String]]

    // Why a limit: AppKit lays out all of a table at once, and a message made to have huge ones
    // would stall the app each time it comes into view. What is past it stays plain text.
    static let columnLimit = 40
    /// For all tables of a message together.
    static let cellLimit = 500
    /// For all tables of a message together, in UTF-16 units.
    static let textLimit = 20_000

    /// The cells between the pipes of a line, nil when it has no pipe but escaped ones.
    static func cells(_ line: String) -> [String]? {
        var cells = [""]
        var escaped = false
        var last: Unicode.Scalar?
        for scalar in line.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars {
            last = nil
            if escaped {
                escaped = false
                if scalar != "|" { cells[cells.count - 1].unicodeScalars.append("\\") }
                cells[cells.count - 1].unicodeScalars.append(scalar)
            } else if scalar == "\\" {
                escaped = true
            } else if scalar == "|" {
                cells.append("")
                last = scalar
            } else {
                cells[cells.count - 1].unicodeScalars.append(scalar)
            }
        }
        if escaped { cells[cells.count - 1].append("\\") }
        guard cells.count > 1 else { return nil }
        if last == "|" { cells.removeLast() }
        if cells.count > 1, cells[0].allSatisfy(\.isWhitespace) { cells.removeFirst() }
        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// The columns a line like `|---|:-:|` sets, nil when it is not one.
    static func alignments(_ line: String) -> [Alignment]? {
        guard line.unicodeScalars.allSatisfy({ "|:- \t\r".unicodeScalars.contains($0) }), let cells = cells(line) else { return nil }
        var found: [Alignment] = []
        for cell in cells {
            guard cell.wholeMatch(of: #/:?-+:?/#) != nil else { return nil }
            found.append(cell.hasPrefix(":") ? (cell.hasSuffix(":") ? .center : .left) : cell.hasSuffix(":") ? .right : .natural)
        }
        return found
    }

    /// The row with as many cells as there are columns.
    // Why not drop the cells past the last column, as GitHub does: a pipe in code that was not
    // escaped would take text away without a sign.
    static func fitted(_ cells: [String], to columns: Int) -> [String] {
        if cells.count > columns { return cells[..<(columns - 1)] + [cells[(columns - 1)...].joined(separator: " | ")] }
        return cells + Array(repeating: "", count: columns - cells.count)
    }
}

/// A part of a message that is drawn on its own.
public enum MessageBlock: Equatable, Sendable {
    case text(String)
    case table(MarkdownTable)

    /// The message cut at its tables. One without a table is a single text, as it is.
    ///
    /// While a message is still coming in, a table shows from the line under its header on, and only grows after that.
    public static func split(_ message: String) -> [MessageBlock] {
        guard message.contains("|") else { return [.text(message)] }
        let lines = message.components(separatedBy: "\n")
        var blocks: [MessageBlock] = []
        var fence: Substring?
        var textStart = 0
        var room = Room()
        var inList = false
        func addText(to end: Int) {
            var part = lines[textStart..<end]
            // Why not keep the blank lines around a table: the space between blocks is there already.
            if textStart > 0 { part = part.drop(while: isBlank) }
            if end < lines.count { while let last = part.last, isBlank(last) { part.removeLast() } }
            if !part.isEmpty { blocks.append(.text(part.joined(separator: "\n"))) }
        }
        var at = 0
        while at < lines.count {
            if let mark = fenceMark(lines[at], closing: fence) {
                fence = fence == nil ? mark : nil
            } else if fence == nil, inList || !isIndented(lines[at]), let (table, end) = table(in: lines, at: at, room: &room) {
                addText(to: at)
                blocks.append(.table(table))
                at = end
                textStart = end
                continue
            } else if fence == nil, !isBlank(lines[at]), !isIndented(lines[at]) {
                inList = isListItem(lines[at]) || inList && lines[at].first?.isWhitespace == true
            }
            at += 1
        }
        if blocks.isEmpty { return [.text(message)] }
        addText(to: lines.count)
        return blocks
    }

    private static func isBlank(_ line: String) -> Bool { line.allSatisfy(\.isWhitespace) }

    /// Whether the line is as far in as code is that has no ``` around it. In a list, the item's own text can be.
    private static func isIndented(_ line: String) -> Bool {
        let margin = line.utf8.prefix(4).prefix { $0 == UInt8(ascii: " ") || $0 == UInt8(ascii: "\t") }
        return margin.count == 4 || margin.contains(UInt8(ascii: "\t"))
    }

    private static func isListItem(_ line: String) -> Bool {
        // Why not the pattern alone: it takes most of the time of a long message without a table.
        guard let first = line.utf8.first(where: { $0 != UInt8(ascii: " ") }), "-*+0123456789".utf8.contains(first) else { return false }
        return line.prefixMatch(of: #/\s*(?:[-*+]|\d{1,9}[.)])\s/#) != nil
    }

    /// How much more of a message can be drawn as tables.
    private struct Room {
        var cells = MarkdownTable.cellLimit
        var text = MarkdownTable.textLimit

        mutating func take(_ line: String, columns: Int) -> Bool {
            let length = line.utf16.count
            guard columns <= cells, length <= text else { return false }
            cells -= columns
            text -= length
            return true
        }
    }

    /// The ``` or ~~~ that opens a code block, or closes the one that `open` opened.
    private static func fenceMark(_ line: String, closing open: Substring?) -> Substring? {
        guard line.contains("```") || line.contains("~~~"),
              let match = line.prefixMatch(of: #/\s*(?:(?:[-*+]|\d{1,9}[.)])\s+|>\s?)*(?<mark>`{3,}|~{3,})(?<rest>.*)/#) else { return nil }
        let (mark, rest) = (match.output.mark, match.output.rest)
        if let open { return mark.first == open.first && mark.count >= open.count && rest.allSatisfy(\.isWhitespace) ? mark : nil }
        return mark.first == "`" && rest.contains("`") ? nil : mark
    }

    private static func table(in lines: [String], at start: Int, room: inout Room) -> (MarkdownTable, end: Int)? {
        guard start + 1 < lines.count, lines[start].contains("|"), let alignments = MarkdownTable.alignments(lines[start + 1]),
              alignments.count <= MarkdownTable.columnLimit, let header = row(lines[start]), header.count == alignments.count, room.take(lines[start], columns: header.count) else { return nil }
        var rows = [header]
        var end = start + 2
        // Why not take a line without a pipe as a row, as GitHub does: agents go on with a sentence
        // right under a table.
        while end < lines.count, let cells = row(lines[end]), room.take(lines[end], columns: header.count) {
            rows.append(MarkdownTable.fitted(cells, to: header.count))
            end += 1
        }
        return (MarkdownTable(alignments: alignments, rows: rows), end)
    }

    /// The cells of a line that is not another block, such as a list item with a pipe in it.
    private static func row(_ line: String) -> [String]? {
        guard line.contains("|"), line.prefixMatch(of: #/\s*(?:>|#{1,6}\s|[-*+]\s|\d{1,9}[.)]\s|```|~~~)/#) == nil else { return nil }
        return MarkdownTable.cells(line)
    }
}
