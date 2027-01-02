import Foundation

/// Options the agent offers at the end of a reply, under a line that is only a marker.
public struct Choices: Equatable, Sendable {
    /// Over a question the agent needs an answer to.
    public static let marker = "【選択肢】"
    /// Over a suggestion that can go unanswered. It folds once the user talks on.
    public static let suggestionMarker = "【次の一手】"
    /// After `marker`, says the question asks the one before it again.
    static let continuation = "前の問いの続き"

    /// The reply without the options.
    public var body: String
    public var options: [String]
    public var isSuggestion = false
    /// The question takes the place of the one before it.
    public var continuesEarlier = false

    private struct Mark {
        var isSuggestion = false
        var continuesEarlier = false

        init?(line: String) {
            let line = line.trimmingCharacters(in: .whitespaces)
            switch line {
            case marker: break
            case suggestionMarker: isSuggestion = true
            default:
                guard line.hasPrefix(marker),
                      line.dropFirst(marker.count).trimmingCharacters(in: CharacterSet(charactersIn: "（）()：:・、 \u{3000}")) == continuation
                else { return nil }
                continuesEarlier = true
            }
        }
    }

    // Why a marker instead of reading any closing list as options: replies often end
    // with a plain list of findings, which must not turn into buttons.
    public static func parse(_ text: String) -> Choices? {
        let lines = text.components(separatedBy: "\n")
        guard let at = lines.lastIndex(where: { Mark(line: $0) != nil }), let mark = Mark(line: lines[at]) else { return nil }
        var options: [String] = []
        var withdrawals: [String] = []
        for line in lines[(at + 1)...] {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix(Withdrawal.marker) {
                withdrawals.append(line)
                continue
            }
            guard trimmed.hasPrefix("- ") else { return nil }
            let option = trimmed.dropFirst(2).trimmingCharacters(in: .whitespaces)
            if !option.isEmpty { options.append(option) }
        }
        guard !options.isEmpty else { return nil }
        let body = (lines[..<at] + withdrawals).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return Choices(body: body, options: options, isSuggestion: mark.isSuggestion, continuesEarlier: mark.continuesEarlier)
    }
}

/// A line in the agent's reply that takes back a question it asked: `【取り下げ】「問いの文」`.
public enum Withdrawal {
    public static let marker = "【取り下げ】"

    struct Line {
        /// Which line of the reply it is.
        let index: Int
        /// The keys the question may have, likeliest first: the quote may have 「」 in it, or a note after it.
        let readings: [String]
        /// The key of all that is after the marker.
        let text: String

        /// Whether the line says the question with this key and nothing more.
        func isOnly(_ key: String) -> Bool { text == key || text == "「\(key)」" }
    }

    /// The lines of a reply that take questions back. What the chat draws as a code block only shows the form.
    // Why not read all of it: a reply made to be long, with many such lines or quotes, would
    // stall the app at every launch.
    static func lines(in text: String) -> [Line] {
        var block: CodeFence?
        var found: [Line] = []
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            if found.count == 200 { break }
            if let open = block {
                if open.isClosed(by: line) { block = nil }
                continue
            }
            block = CodeFence(opening: line)
            let line = line.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix(marker) else { continue }
            let quoted = String(line.dropFirst(marker.count))
            found.append(Line(index: index, readings: readings(of: String(quoted.prefix(lineLimit))), text: key(quoted)))
        }
        return found
    }

    /// The reply without the lines at `indices`, and without the blank lines that only set them apart.
    static func removing(_ indices: Set<Int>, from text: String) -> String {
        guard !indices.isEmpty else { return text }
        func isBlank(_ line: String) -> Bool { line.allSatisfy(\.isWhitespace) }
        var kept: [String] = []
        var closesGap = false
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            if indices.contains(index) {
                closesGap = true
            } else if !isBlank(line) {
                closesGap = false
                kept.append(line)
            } else if !closesGap || kept.last.map(isBlank) == false {
                kept.append(line)
            }
        }
        if closesGap { while kept.last.map(isBlank) == true { kept.removeLast() } }
        return kept.joined(separator: "\n")
    }

    private static func readings(of quoted: String) -> [String] {
        let quoted = quoted.trimmingCharacters(in: .whitespaces)
        var readings = [quoted]
        if quoted.hasPrefix("「") {
            var rest = quoted.dropFirst()
            while readings.count < 9, let end = rest.lastIndex(of: "」") {
                rest = rest[..<end]
                readings.append(String(rest))
            }
            if let end = rest.firstIndex(of: "」") { readings.append(String(rest[..<end])) }
        }
        return readings.map(key).filter { !$0.isEmpty }
    }

    private static let lineLimit = 1000

    /// What a line that takes this question back may quote: its line, whole or cut as in an
    /// answer. A line near `lineLimit` or longer is found by its cut form only.
    static func keys(of line: String) -> [String] {
        [String(line.prefix(lineLimit)), ReplyTarget.cut(line)].map(key)
    }

    /// A question's line without what an agent quoting it from memory gets wrong.
    static func key(_ line: String) -> String {
        ReplyTarget.plain(line).replacingOccurrences(of: "?", with: "？").trimmingCharacters(in: CharacterSet(charactersIn: "。 "))
    }
}
