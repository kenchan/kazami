import Foundation

/// The line of ``` or ~~~ that opens a code block.
public struct CodeFence {
    /// What is before the marks: spaces, a list item's marker or a quote's.
    let lead: Substring
    private let marks: Substring

    // Why not one pattern for the line: a message full of ``` would take seconds to read.
    init?(opening line: String) {
        guard Self.mayBe(in: line), let start = line.firstIndex(where: { $0 == "`" || $0 == "~" }) else { return nil }
        lead = line[..<start]
        marks = line[start...].prefix { $0 == line[start] }
        guard marks.count >= 3, lead.allSatisfy(\.isWhitespace) || lead.wholeMatch(of: #/\s*(?:(?:[-*+]|\d{1,9}[.)])\s+|>\s?)+/#) != nil else { return nil }
        // ```a``` on one line is code in a sentence.
        if marks.first == "`", line[marks.endIndex...].contains("`") { return nil }
    }

    func isClosed(by line: String) -> Bool {
        guard Self.mayBe(in: line) else { return false }
        let found = line.drop { $0.isWhitespace || $0 == ">" }.prefix { $0 == marks.first }
        return found.count >= marks.count && line[found.endIndex...].allSatisfy(\.isWhitespace)
    }

    static func mayBe(in text: String) -> Bool { text.contains("```") || text.contains("~~~") }

    /// A line of the block without the spaces the whole block is moved in by.
    func content(_ line: String) -> Substring {
        guard !lead.contains(">") else { return line[...] }
        let margin = line.prefix(lead.count).prefix(while: \.isWhitespace)
        return line[margin.endIndex...]
    }

    /// The text with `parse` applied to what is not in a code block. The blocks keep their line breaks and
    /// indentation, as code, and lose the lines that open and close them. One that is not closed goes on to the end.
    // Why not leave the blocks to `parse`: to Markdown read as one line, ``` is code in a sentence, whose line breaks are spaces.
    public static func rendered(_ text: String, parse: (String) -> AttributedString) -> AttributedString {
        guard mayBe(in: text) else { return parse(text) }
        var result = AttributedString()
        var fence: CodeFence?
        var part: [Substring] = []
        var isFirst = true
        func add(_ piece: AttributedString) {
            if !isFirst { result += AttributedString("\n") }
            isFirst = false
            result += piece
        }
        func finish() {
            defer { part = [] }
            guard !part.isEmpty else { return }
            let joined = part.joined(separator: "\n")
            guard let fence else { return add(parse(joined)) }
            var code = AttributedString(joined)
            code.inlinePresentationIntent = .code
            let marker = fence.lead.trimmingCharacters(in: .whitespaces)
            add(marker.isEmpty || marker.hasPrefix(">") ? code : AttributedString(marker + " ") + code)
        }
        for line in text.components(separatedBy: "\n") {
            if let open = fence {
                if open.isClosed(by: line) {
                    finish()
                    fence = nil
                } else {
                    part.append(open.content(line))
                }
            } else if let open = CodeFence(opening: line) {
                finish()
                fence = open
            } else {
                part.append(line[...])
            }
        }
        finish()
        return result
    }
}
