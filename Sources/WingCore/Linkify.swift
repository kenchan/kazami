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

    /// Links Wing opens itself: `wing://focus?terminal=<id>` brings that hc terminal forward.
    public static func focusURL(terminal: String) -> URL {
        var c = URLComponents()
        c.scheme = "wing"
        c.host = "focus"
        c.queryItems = [URLQueryItem(name: "terminal", value: terminal)]
        return c.url!
    }

    public static func focusTerminal(of url: URL) -> String? {
        guard url.scheme == "wing", url.host == "focus" else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "terminal" }?.value
    }

    /// The words that name a running hc terminal, its ID and its name, mapped to the ID.
    public static func terminalWords(_ terminals: [TerminalSummary]) -> [String: String] {
        var words: [String: String] = [:]
        for t in terminals {
            words[t.address] = t.address
            if let name = t.name, !name.isEmpty { words[name] = t.address }
        }
        return words
    }

    public static func matches(in text: String, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
                               home: String = NSHomeDirectory(), terminals: [String: String] = [:]) -> [Match] {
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
        // Longer words first, so "fix-login-2" is not linked as "fix-login".
        for (word, id) in terminals.sorted(by: { $0.key.count > $1.key.count }) {
            let escaped = NSRegularExpression.escapedPattern(for: word)
            guard let regex = try? NSRegularExpression(pattern: #"(?<![A-Za-z0-9_./-])"# + escaped + #"(?![A-Za-z0-9_/-])"#) else { continue }
            for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            where !found.contains(where: { NSIntersectionRange($0.0, m.range).length > 0 }) {
                found.append((m.range, focusURL(terminal: id)))
            }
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
    public static func apply(to attributed: inout AttributedString, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
                             terminals: [String: String] = [:]) {
        let text = String(attributed.characters)
        for m in matches(in: text, exists: exists, terminals: terminals) {
            let start = attributed.characters.index(attributed.startIndex, offsetBy: m.start)
            let end = attributed.characters.index(start, offsetBy: m.length)
            if attributed[start..<end].runs.contains(where: { $0.link != nil }) { continue }
            attributed[start..<end].link = m.url
        }
    }
}

/// What a link in the chat leads to, so Wing can mark it with an icon.
public enum LinkKind: Equatable, Sendable {
    case terminal, file, folder, slack, code, googleDocument, googleSheet, googleSlides, googleDrive, web

    public static func of(_ url: URL, isDirectory: (String) -> Bool = { path in
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
    }) -> LinkKind? {
        if Linkify.focusTerminal(of: url) != nil { return .terminal }
        if url.isFileURL { return isDirectory(url.path) ? .folder : .file }
        guard url.scheme == "http" || url.scheme == "https", let host = url.host?.lowercased() else { return nil }
        let path = url.path
        if host == "slack.com" || host.hasSuffix(".slack.com") { return .slack }
        if host == "github.com" || host.hasSuffix(".github.com") || host.hasPrefix("git.") || host.hasPrefix("github.") { return .code }
        if host == "docs.google.com" {
            if path.hasPrefix("/spreadsheets") { return .googleSheet }
            if path.hasPrefix("/presentation") { return .googleSlides }
            return .googleDocument
        }
        if host == "drive.google.com" { return .googleDrive }
        return .web
    }
}
