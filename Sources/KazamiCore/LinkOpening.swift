import AppKit
import UniformTypeIdentifiers

/// What Kazami does with a link in a message. Text from outside (Slack, mail, issues) gets
/// into messages, so only the kinds listed here open.
public enum LinkOpening: Equatable, Sendable {
    /// Brings this hc terminal forward.
    case terminal(String)
    /// Hands a web or mail link to macOS.
    case system
    /// Opens a file or folder in its app.
    case file(URL)
    /// Selects a file in Finder without opening it, because opening it could run something.
    case reveal(URL)
    /// Opens nothing; the text says why.
    case refuse(String)

    public static func of(_ url: URL, app: (URL) -> FileApp = FileApp.default) -> LinkOpening {
        let scheme = url.scheme?.lowercased() ?? ""
        switch scheme {
        case "http", "https":
            return (url.host ?? "").isEmpty ? .refuse(String(localized: "This link has no destination, so it was not opened")) : .system
        case "mailto":
            return .system
        case "kazami":
            return Linkify.focusTerminal(of: url).map { .terminal($0) } ?? .refuse(String(localized: "This link names no terminal, so it was not opened"))
        case "file":
            return file(url, app: app)
        case "":
            return .refuse(String(localized: "This link does not start with https: or file:, so it was not opened"))
        default:
            return .refuse(String(localized: "“\(String(scheme.prefix(40))):” links are not opened (only web, mail, file and terminal links are)"))
        }
    }

    /// The kind and host of a link, for the log. The rest can hold tokens and private names.
    public static func logSummary(of url: URL) -> String {
        "scheme=\((url.scheme?.lowercased() ?? "-").prefix(40)) host=\((url.host(percentEncoded: true) ?? "-").prefix(255))"
    }

    private static func file(_ url: URL, app: (URL) -> FileApp) -> LinkOpening {
        let host = url.host?.lowercased() ?? ""
        guard host.isEmpty || host == "localhost" else { return .refuse(String(localized: "This link points to a file on another computer, so it was not opened")) }
        let missing = LinkOpening.refuse(String(localized: "The file this link points to was not found, so it could not be opened"))
        guard url.path.hasPrefix("/"), !url.absoluteString.contains("%00") else { return missing }
        // The file that is checked is the one that opens, so a link to a symlink cannot hide an app.
        let target = URL(fileURLWithPath: url.path).resolvingSymlinksInPath()
        guard let values = try? target.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isPackageKey, .isAliasFileKey, .contentTypeKey]),
              let mode = (try? FileManager.default.attributesOfItem(atPath: target.path))?[.posixPermissions] as? Int
        else { return missing }
        let type = values.contentType
        if values.isDirectory == true {
            let isBundle = values.isPackage == true || type?.conforms(to: .bundle) == true || type?.conforms(to: .package) == true
            return isBundle ? .reveal(target) : .file(target)
        }
        let ext = target.pathExtension.lowercased()
        guard values.isRegularFile == true, values.isAliasFile != true, mode & 0o111 == 0, !runs(type, extension: ext) else { return .reveal(target) }
        if isDocument(type, extension: ext) { return .file(target) }
        // Why not a browser for every file: it also opens saved pages, extensions and bookmarks.
        switch app(target) {
        case .editor where isPlain(type), .browser where type?.conforms(to: .text) == true:
            return .file(target)
        default:
            return .reveal(target)
        }
    }

    // Why not every type that conforms to a shell script: macOS counts Python, Ruby and Perl
    // sources among them, and those open in an editor unless a launcher took them over.
    private static func runs(_ type: UTType?, extension ext: String) -> Bool {
        ["command", "tool", "sh", "bash", "zsh", "csh", "tcsh", "ksh", "fish", "terminal", "scpt", "applescript",
         "webloc", "inetloc", "fileloc", "url"].contains(ext) || type?.conforms(to: .appleScript) == true
    }

    private static func isDocument(_ type: UTType?, extension ext: String) -> Bool {
        let types: [UTType] = [.image, .audiovisualContent, .pdf, .html, .delimitedText, .log]
        return ["md", "markdown", "docx", "xlsx", "pptx"].contains(ext) || types.contains { type?.conforms(to: $0) == true }
    }

    private static func isPlain(_ type: UTType?) -> Bool {
        type.map { $0.conforms(to: .text) || $0.conforms(to: .propertyList) || $0.isDynamic || $0 == .data } ?? true
    }
}

/// The kind of app a file opens in.
public enum FileApp: Sendable {
    /// Opens plain text, but no web pages.
    case editor
    /// Opens plain text and web pages.
    case browser
    /// Anything else, such as Terminal, an installer or a launcher, or no app at all.
    case other

    public static func `default`(for file: URL) -> FileApp {
        let workspace = NSWorkspace.shared
        guard let app = workspace.urlForApplication(toOpen: file)?.path,
              workspace.urlsForApplications(toOpen: UTType.plainText).contains(where: { $0.path == app })
        else { return .other }
        return workspace.urlsForApplications(toOpen: URL(string: "https://example.com")!).contains { $0.path == app } ? .browser : .editor
    }
}
