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
                      line.dropFirst(marker.count).trimmingCharacters(in: CharacterSet(charactersIn: "（）() \u{3000}")) == continuation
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
        for line in lines[(at + 1)...] {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            guard trimmed.hasPrefix("- ") else { return nil }
            let option = trimmed.dropFirst(2).trimmingCharacters(in: .whitespaces)
            if !option.isEmpty { options.append(option) }
        }
        guard !options.isEmpty else { return nil }
        let body = lines[..<at].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return Choices(body: body, options: options, isSuggestion: mark.isSuggestion, continuesEarlier: mark.continuesEarlier)
    }
}

/// A line in the agent's reply that takes back a question it asked: `【取り下げ】「問いの文」`.
public enum Withdrawal {
    public static let marker = "【取り下げ】"

    /// The keys of the questions the reply takes back.
    static func questions(in text: String) -> [String] {
        text.components(separatedBy: "\n").compactMap { line in
            let line = line.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix(marker) else { return nil }
            var quoted = line.dropFirst(marker.count).trimmingCharacters(in: .whitespaces)
            if quoted.hasSuffix("。") { quoted.removeLast() }
            if quoted.hasPrefix("「"), quoted.hasSuffix("」") { quoted = String(quoted.dropFirst().dropLast()) }
            let key = key(quoted)
            return key.isEmpty ? nil : key
        }
    }

    /// A question's line without what an agent quoting it from memory gets wrong.
    static func key(_ line: String) -> String {
        ReplyTarget.plain(line).replacingOccurrences(of: "?", with: "？").trimmingCharacters(in: CharacterSet(charactersIn: "。 "))
    }
}
