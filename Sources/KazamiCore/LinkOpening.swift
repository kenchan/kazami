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

    public static func of(_ url: URL, opensInTextApp: (URL) -> Bool = TextApps.open) -> LinkOpening {
        let scheme = url.scheme?.lowercased() ?? ""
        switch scheme {
        case "http", "https":
            return (url.host ?? "").isEmpty ? .refuse("行き先のないリンクなので開きませんでした") : .system
        case "mailto":
            return .system
        case "kazami":
            return Linkify.focusTerminal(of: url).map { .terminal($0) } ?? .refuse("端末を指していないリンクなので開きませんでした")
        case "file":
            return file(url, opensInTextApp: opensInTextApp)
        default:
            return .refuse("「\(scheme.prefix(40)):」のリンクは開きませんでした（開けるのは Web、メール、ファイル、端末だけです）")
        }
    }

    /// The kind and host of a link, for the log. The rest can hold tokens and private names.
    public static func logSummary(of url: URL) -> String {
        "scheme=\(url.scheme?.lowercased() ?? "-") host=\(url.host ?? "-")"
    }

    private static func file(_ url: URL, opensInTextApp: (URL) -> Bool) -> LinkOpening {
        let host = url.host?.lowercased() ?? ""
        guard host.isEmpty || host == "localhost" else { return .refuse("ほかのコンピュータのファイルを指すリンクなので開きませんでした") }
        let missing = LinkOpening.refuse("リンク先のファイルが見つからないので開けませんでした")
        guard url.path.hasPrefix("/"), !url.path.contains("\0") else { return missing }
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
        guard values.isRegularFile == true, values.isAliasFile != true, mode & 0o111 == 0,
              !runs(type, extension: target.pathExtension.lowercased()),
              isDocument(type, extension: target.pathExtension.lowercased()) || opensInTextApp(target)
        else { return .reveal(target) }
        return .file(target)
    }

    // Why not this list alone: other apps add file types that run or install something, so a
    // file outside `isDocument` also has to open in a text app.
    private static func runs(_ type: UTType?, extension ext: String) -> Bool {
        let types: [UTType] = [.shellScript, .appleScript, .executable, .application, .internetLocation, .aliasFile]
        return ["command", "tool", "sh", "bash", "zsh", "csh", "tcsh", "ksh", "fish", "terminal", "scpt", "applescript",
                "webloc", "inetloc", "fileloc", "url"].contains(ext) || types.contains { type?.conforms(to: $0) == true }
    }

    private static func isDocument(_ type: UTType?, extension ext: String) -> Bool {
        let types: [UTType] = [.image, .audiovisualContent, .pdf, .html, .delimitedText, .log]
        return ["md", "markdown", "docx", "xlsx", "pptx"].contains(ext) || types.contains { type?.conforms(to: $0) == true }
    }
}

public enum TextApps {
    /// Whether the app a file opens in also opens plain text: an editor or a browser, not
    /// Terminal, an installer or a launcher.
    public static func open(_ file: URL) -> Bool {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: file) else { return false }
        return NSWorkspace.shared.urlsForApplications(toOpen: UTType.plainText).contains { $0.path == app.path }
    }
}
