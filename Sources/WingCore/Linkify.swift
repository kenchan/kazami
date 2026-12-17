import Foundation

/// Finds bare URLs and existing local paths in text the agent wrote, so Wing can link them
/// however the agent formatted them.
public enum Linkify {
    public struct Match: Equatable, Sendable {
        /// Character offsets in the text.
        public let start: Int
        public let length: Int
        public let url: URL
    }

    private static let urlPattern = try! NSRegularExpression(pattern: #"https?://[^\s<>"'`「」『』（）、。，]+"#)
    // A path starts at ~/ or / that does not continue a word, a URL or another path.
    private static let pathPattern = try! NSRegularExpression(pattern: #"(?<![\w/.:~-])(?:~/|/)[^\s<>"'`「」『』（）、。，*]*"#)
    private static let trailing = CharacterSet(charactersIn: ".,:;!?)]}>")

    public static func matches(in text: String, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
                               home: String = NSHomeDirectory()) -> [Match] {
        let ns = text as NSString
        var found: [(NSRange, URL)] = []
        for m in urlPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let raw = trimmed(ns.substring(with: m.range))
            if let url = URL(string: raw) { found.append((NSRange(location: m.range.location, length: (raw as NSString).length), url)) }
        }
        for m in pathPattern.matches(in: text, range: NSRange(location: 0, length: ns.length))
        where !found.contains(where: { NSIntersectionRange($0.0, m.range).length > 0 }) {
            let raw = trimmed(ns.substring(with: m.range))
            guard raw.count > 1 else { continue }
            var full = raw.hasPrefix("~/") ? home + raw.dropFirst() : raw
            // file_path:line from code references links the whole text to the file.
            if !exists(full), let line = full.range(of: #":\d+(:\d+)?$"#, options: .regularExpression) {
                full.removeSubrange(line)
            }
            guard exists(full) else { continue }
            found.append((NSRange(location: m.range.location, length: (raw as NSString).length), URL(fileURLWithPath: full)))
        }
        return found.sorted { $0.0.location < $1.0.location }.compactMap { range, url in
            guard let r = Range(range, in: text) else { return nil }
            return Match(start: text.distance(from: text.startIndex, to: r.lowerBound), length: text[r].count, url: url)
        }
    }

    private static func trimmed(_ s: String) -> String {
        var s = s
        while let last = s.unicodeScalars.last, trailing.contains(last) {
            if last == ")", s.filter({ $0 == "(" }).count >= s.filter({ $0 == ")" }).count { break }
            s.unicodeScalars.removeLast()
        }
        return s
    }

    /// Links the matches in an attributed string, leaving links it already has (Markdown) alone.
    public static func apply(to attributed: inout AttributedString, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) {
        let text = String(attributed.characters)
        for m in matches(in: text, exists: exists) {
            let start = attributed.characters.index(attributed.startIndex, offsetBy: m.start)
            let end = attributed.characters.index(start, offsetBy: m.length)
            if attributed[start..<end].runs.contains(where: { $0.link != nil }) { continue }
            attributed[start..<end].link = m.url
        }
    }
}
