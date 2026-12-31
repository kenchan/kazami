import Foundation

/// Finds bare URLs and existing local paths in text the agent wrote, so Kazami can link them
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

    /// Links Kazami opens itself: `kazami://focus?terminal=<id>` brings that hc terminal forward.
    public static func focusURL(terminal: String) -> URL {
        var c = URLComponents()
        c.scheme = "kazami"
        c.host = "focus"
        c.queryItems = [URLQueryItem(name: "terminal", value: terminal)]
        return c.url!
    }

    /// The terminal a focus link names, only when it reads as an hc address or name.
    // Why check the characters here too: the agent writes Markdown links itself, and a
    // relayed text could carry one whose value reaches a viewer's shell script.
    public static func focusTerminal(of url: URL) -> String? {
        guard url.scheme?.lowercased() == "kazami", url.host?.lowercased() == "focus",
              let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "terminal" })?.value,
              isTerminalWord(value)
        else { return nil }
        return value
    }

    public static func isTerminalWord(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 64 && !value.hasPrefix("-")
            && value.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII || "-_.".unicodeScalars.contains($0) }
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
        showHosts(in: &attributed)
    }

    // An address with its kind, up to its path, or a word like a domain that is not a file in a path.
    private static let hostPattern = try! NSRegularExpression(
        pattern: #"https?://([^\s/?#<>"'`「」『』（）、。，]+)\S*|(?<![\p{Latin}\p{Cyrillic}\p{Greek}0-9._-])(?<![^/]/)([\p{Latin}\p{Cyrillic}\p{Greek}0-9_-]+(?:\.[\p{Latin}\p{Cyrillic}\p{Greek}0-9_-]+)*\.[\p{Latin}\p{Cyrillic}\p{Greek}]{2,})(?![\p{Latin}\p{Cyrillic}\p{Greek}0-9_-])\S*"#,
        options: .caseInsensitive)

    /// The host a web link leads to, when its text names another one. A file name like README.md
    /// counts as a host, because it can be one. A bare name counts in the letters that can pass for ASCII.
    static func hiddenHost(of url: URL, text: String) -> String? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host.map(plainHost) else { return nil }
        let text = asRead(text)
        let named = hostPattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            Range(m.range(at: 1), in: text).map { hostNamed(by: trimmed(String(text[$0]))) } ?? Range(m.range(at: 2), in: text).map { hostNamed(by: String(text[$0])) }
        }
        return named.allSatisfy { $0 == host || "www.\($0)" == host || $0 == "www.\(host)" } ? nil : host
    }

    /// The text as a reader sees it: without what is not drawn, and with wide or styled letters and dots as plain ones.
    // Why not NFKC on all of it: it turns （ and ： into the signs an address goes on with.
    private static func asRead(_ text: String) -> String {
        var read = ""
        for scalar in text.precomposedStringWithCanonicalMapping.unicodeScalars {
            let kind = scalar.properties.generalCategory
            if scalar.properties.isDefaultIgnorableCodePoint || kind == .format || kind == .nonspacingMark || kind == .enclosingMark { continue }
            let plain = String(scalar).precomposedStringWithCompatibilityMapping
            if "ꓸ‧·ㆍ".unicodeScalars.contains(scalar) || plain == "." {
                read += "."
            } else if !scalar.isASCII, plain == "-" || plain.unicodeScalars.allSatisfy({ $0.isASCII && CharacterSet.alphanumerics.contains($0) }) {
                read += plain
            } else {
                read.unicodeScalars.append(scalar)
            }
        }
        // Why only between such letters: elsewhere it ends a Japanese sentence.
        return read.replacingOccurrences(of: #"(?<=[\p{Latin}\p{Cyrillic}\p{Greek}0-9_-])[。｡︒](?=[\p{Latin}\p{Cyrillic}\p{Greek}0-9])"#, with: ".", options: .regularExpression)
    }

    // Why not the host of a text with an @: a reader takes what is before it for the host.
    private static func hostNamed(by authority: String) -> String {
        authority.contains("@") ? authority : plainHost(URL(string: "https://\(authority)")?.host ?? authority)
    }

    private static func plainHost(_ host: String) -> String {
        host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }

    /// Writes the host after each link whose text names another one.
    private static func showHosts(in attributed: inout AttributedString) {
        let found = attributed.runs[\.link].compactMap { link, range in
            link.flatMap { hiddenHost(of: $0, text: String(attributed[range].characters)) }
                .map { (attributed.characters.distance(from: attributed.startIndex, to: range.upperBound), $0) }
        }
        for (end, host) in found.reversed() {
            attributed.insert(AttributedString(String(localized: " (\(host))")), at: attributed.characters.index(attributed.startIndex, offsetBy: end))
        }
    }
}

/// What a link in the chat leads to, so Kazami can mark it with an icon.
public enum LinkKind: Equatable, Sendable {
    case terminal, file, folder, slack, code, googleDocument, googleSheet, googleSlides, googleDrive, web

    public static func of(_ url: URL, githubHosts: Set<String> = GitHubHosts.configured, isDirectory: (String) -> Bool = { path in
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
    }) -> LinkKind? {
        if Linkify.focusTerminal(of: url) != nil { return .terminal }
        if url.isFileURL { return isDirectory(url.path) ? .folder : .file }
        guard ["http", "https"].contains(url.scheme?.lowercased()), let host = url.host?.lowercased() else { return nil }
        let path = url.path
        if host == "slack.com" || host.hasSuffix(".slack.com") { return .slack }
        if host == "github.com" || host.hasSuffix(".github.com") || githubHosts.contains(host) { return .code }
        if host == "docs.google.com" {
            if path.hasPrefix("/spreadsheets") { return .googleSheet }
            if path.hasPrefix("/presentation") { return .googleSlides }
            return .googleDocument
        }
        if host == "drive.google.com" { return .googleDrive }
        return .web
    }
}

/// The GitHub Enterprise hosts the user signed in to with the gh CLI. Read once per launch.
public enum GitHubHosts {
    public static let configured: Set<String> = {
        let environment = ProcessInfo.processInfo.environment
        let directory = environment["GH_CONFIG_DIR"] ?? environment["XDG_CONFIG_HOME"].map { $0 + "/gh" } ?? NSHomeDirectory() + "/.config/gh"
        return (try? String(contentsOfFile: directory + "/hosts.yml", encoding: .utf8)).map(parse) ?? []
    }()

    /// The top-level keys of gh's hosts.yml; everything under them, tokens included, is skipped.
    static func parse(_ yaml: String) -> Set<String> {
        Set(yaml.split(whereSeparator: \.isNewline).compactMap { line in
            line.wholeMatch(of: #/["']?([A-Za-z0-9.-]+)["']?:\s*/#).map { $0.1.lowercased() }
        })
    }
}

/// What to draw before a link: the icon of the app that opens it, the GitHub mark, or
/// the SF Symbol for its kind.
public enum LinkIconSource: Equatable, Sendable {
    case app(bundleID: String)
    case githubMark
    case symbol
}

extension LinkKind {
    public var appBundleID: String? {
        switch self {
        case .slack: "com.tinyspeck.slackmacgap"
        case .terminal: "dev.herdr.app"
        default: nil
        }
    }

    public func iconSource(appInstalled: (String) -> Bool) -> LinkIconSource {
        if let id = appBundleID { return appInstalled(id) ? .app(bundleID: id) : .symbol }
        return self == .code ? .githubMark : .symbol
    }
}

public enum GitHubMark {
    /// The mark-github octicon (MIT, github/primer octicons). Why not fetch the favicon:
    /// GitHub Enterprise hosts such as git.example.com have their own, and a bundled mark needs no network.
    public static let svg = #"""
    <svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 16 16"><path fill="#000" d="M8 0c4.42 0 8 3.58 8 8a8.013 8.013 0 0 1-5.45 7.59c-.4.08-.55-.17-.55-.38 0-.27.01-1.13.01-2.2 0-.75-.25-1.23-.54-1.48 1.78-.2 3.65-.88 3.65-3.95 0-.88-.31-1.59-.82-2.15.08-.2.36-1.02-.08-2.12 0 0-.67-.22-2.2.82-.64-.18-1.32-.27-2-.27-.68 0-1.36.09-2 .27-1.53-1.03-2.2-.82-2.2-.82-.44 1.1-.16 1.92-.08 2.12-.51.56-.82 1.28-.82 2.15 0 3.06 1.86 3.75 3.64 3.95-.23.2-.44.55-.51 1.07-.46.21-1.61.55-2.33-.66-.15-.24-.6-.83-1.23-.82-.67.01-.27.38.01.53.34.19.73.9.82 1.13.16.45.68 1.31 2.69.94 0 .67.01 1.3.01 1.49 0 .21-.15.45-.55.38A7.995 7.995 0 0 1 0 8c0-4.42 3.58-8 8-8Z"/></svg>
    """#
}
