import Foundation
import Testing
@testable import KazamiCore

@Suite struct LinkOpeningTests {
    private func opening(_ url: String) -> LinkOpening {
        LinkOpening.of(URL(string: url)!)
    }

    private func isRefused(_ opening: LinkOpening) -> Bool {
        if case .refuse = opening { true } else { false }
    }

    /// Runs `body` with an empty folder, symlinks in its path resolved.
    private func inFolder(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder.resolvingSymlinksInPath())
    }

    private func file(_ name: String, in folder: URL, mode: Int = 0o644) throws -> URL {
        let file = folder.appendingPathComponent(name)
        try Data("x".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
        return file
    }

    @Test(arguments: ["https://example.slack.com/archives/C1/p1", "https://github.com/o/r/pull/1", "https://git.example.com/o/r",
                      "https://www.notion.so/x", "https://docs.google.com/document/d/x/edit", "http://localhost:3000/", "HTTPS://example.com",
                      "mailto:a@example.com"])
    func webAndMailLinksGoToMacOS(_ url: String) {
        #expect(opening(url) == .system)
    }

    @Test(arguments: ["shortcuts://run-shortcut?name=x", "SHORTCUTS://run-shortcut?name=x", "x-apple.systempreferences:com.apple.preference",
                      "javascript:alert(1)", "data:text/html,x", "ssh://host", "smb://host/share", "slack://open", "vscode://file/x",
                      "kazami://focus?terminal=a%20b", "kazami://other", "https:///path", "//example.com/a", "relative"])
    func otherLinksOpenNothing(_ url: String) {
        #expect(isRefused(opening(url)))
    }

    @Test func aRefusalNamesTheKindButNotTheRestOfTheLink() {
        #expect(opening("shortcuts://run-shortcut?name=secret") == .refuse("“shortcuts:” links are not opened (only web, mail, file and terminal links are)"))
    }

    @Test func aLinkWithNoKindIsRefusedInItsOwnWords() {
        #expect(opening("/Users/k/a.md") == .refuse("This link does not start with https: or file:, so it was not opened"))
    }

    @Test func terminalLinksAreKazamisOwn() {
        #expect(opening("KAZAMI://focus?terminal=t180") == .terminal("t180"))
        #expect(opening("kazami://focus?terminal=t180") == .terminal("t180"))
    }

    @Test(arguments: ["a.md", "a b.md", "a.txt", "a.png", "a.pdf", "a.csv", "a.html", "a.log", "a.docx", "LICENSE"])
    func documentsOpen(_ name: String) throws {
        try inFolder { folder in
            let file = try file(name, in: folder)
            #expect(LinkOpening.of(file, app: { _ in name == "a.txt" || name == "LICENSE" ? .editor : .other }) == .file(file))
        }
    }

    @Test(arguments: ["a.command", "a.COMMAND", "a.tool", "a.sh", "a.zsh", "a.fish", "a.terminal", "a.scpt", "a.applescript",
                      "a.webloc", "a.inetloc", "a.fileloc", "a.url"])
    func filesThatRunOrLeadElsewhereAreRevealedWhateverOpensThem(_ name: String) throws {
        try inFolder { folder in
            let file = try file(name, in: folder)
            #expect(LinkOpening.of(file, app: { _ in .editor }) == .reveal(file))
        }
    }

    @Test(arguments: ["a.pkg", "a.dmg", "a.jar", "a.mobileconfig", "a.shortcut", "a.workflow", "a.docm", "a.py", "a.unknown-kind"])
    func filesThatOpenInNoTextAppAreRevealed(_ name: String) throws {
        try inFolder { folder in
            let file = try file(name, in: folder)
            #expect(LinkOpening.of(file, app: { _ in .other }) == .reveal(file))
        }
    }

    @Test(arguments: ["a.pkg", "a.dmg", "a.mobileconfig", "a.shortcut"])
    func macOSOpensInstallersInNoTextApp(_ name: String) throws {
        try inFolder { folder in
            let file = try file(name, in: folder)
            #expect(FileApp.default(for: file) == .other)
        }
    }

    @Test(arguments: ["a.py", "a.rb", "a.pl", "a.php", "a.js", "a.swift", "a.json", "a.yml", "a.plist", "Makefile", ".gitignore", "a.unknown-kind"])
    func sourcesAndUnknownFilesOpenInAnEditor(_ name: String) throws {
        try inFolder { folder in
            let file = try file(name, in: folder)
            #expect(LinkOpening.of(file, app: { _ in .editor }) == .file(file))
        }
    }

    @Test func aBrowserIsTrustedWithTextOnly() throws {
        try inFolder { folder in
            for (name, opens) in [("a.js", true), ("a.xml", true), ("a.webarchive", false), ("a.unknown-kind", false), ("a", false)] {
                let file = folder.appendingPathComponent(name)
                try Data([0, 1, 2]).write(to: file)
                #expect(LinkOpening.of(file, app: { _ in .browser }) == (opens ? .file(file) : .reveal(file)), "\(name)")
            }
            for name in ["a.webarchive", "a.jar", "a.docm"] {
                let file = try self.file(name, in: folder)
                #expect(LinkOpening.of(file, app: { _ in .editor }) == .reveal(file), "\(name)")
            }
        }
    }

    @Test(arguments: [0o755, 0o744, 0o654, 0o645])
    func anExecutableFileIsRevealedWhateverItsName(_ mode: Int) throws {
        try inFolder { folder in
            for name in ["run", "a.md"] {
                let file = try file(name, in: folder, mode: mode)
                #expect(LinkOpening.of(file, app: { _ in .editor }) == .reveal(file))
            }
        }
    }

    @Test func foldersOpenAndAppsAreRevealed() throws {
        try inFolder { folder in
            for (name, isApp) in [("notes", false), ("v1.2", false), ("a.app", true), ("a.APP", true), ("a.prefPane", true)] {
                let child = folder.appendingPathComponent(name)
                try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
                let opening = LinkOpening.of(URL(fileURLWithPath: child.path))
                #expect(opening == (isApp ? .reveal(child.resolvingSymlinksInPath()) : .file(child.resolvingSymlinksInPath())))
                try FileManager.default.removeItem(at: child)
            }
        }
    }

    @Test func aSymlinkIsJudgedAndOpenedAsWhatItLeadsTo() throws {
        try inFolder { folder in
            let script = try file("a.command", in: folder)
            let note = try file("real.md", in: folder)
            for (name, target) in [("script.md", script), ("note.md", note)] {
                try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent(name), withDestinationURL: target)
            }
            #expect(LinkOpening.of(folder.appendingPathComponent("script.md")) == .reveal(script))
            #expect(LinkOpening.of(folder.appendingPathComponent("note.md")) == .file(note))
        }
    }

    @Test func aFinderAliasIsRevealed() throws {
        try inFolder { folder in
            let script = try file("a.command", in: folder)
            let alias = folder.appendingPathComponent("note.md")
            try URL.writeBookmarkData(script.bookmarkData(options: .suitableForBookmarkFile), to: alias)
            #expect(LinkOpening.of(alias, app: { _ in .editor }) == .reveal(alias))
        }
    }

    @Test func fileLinksToOtherMachinesOrNothingAreRefused() throws {
        #expect(isRefused(opening("file://server.example/share/a.md")))
        #expect(isRefused(opening("file:///no/such/file.md")))
        #expect(isRefused(opening("file:a.md")))
        try inFolder { folder in
            let file = try file("a.md", in: folder)
            _ = try self.file("a%00.md", in: folder)
            #expect(isRefused(opening("file://\(folder.path)/a%00.md")))
            #expect(opening("file://localhost\(file.path)?q#f") == .file(file))
        }
    }

    @Test func theLogGetsTheKindAndHostOnly() {
        #expect(LinkOpening.logSummary(of: URL(string: "https://user:pass@example.com:8443/secret?token=x#y")!) == "scheme=https host=example.com")
        #expect(LinkOpening.logSummary(of: URL(string: "file:///Users/k/secret.md")!) == "scheme=file host=-")
        #expect(LinkOpening.logSummary(of: URL(string: "mailto:a@example.com")!) == "scheme=mailto host=-")
        #expect(LinkOpening.logSummary(of: URL(string: "https://ex%0Aample.com/x")!) == "scheme=https host=ex%0Aample.com")
        #expect(LinkOpening.logSummary(of: URL(string: String(repeating: "a", count: 99) + "://" + String(repeating: "b", count: 999))!).count < 320)
    }
}
