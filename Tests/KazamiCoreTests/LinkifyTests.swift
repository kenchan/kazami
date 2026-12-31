import AppKit
import Foundation
import Testing
@testable import KazamiCore

@Suite struct LinkifyTests {
    let existing: Set<String> = ["/Users/k/kazami/journal", "/Users/k/src/app/Sources/main.swift", "/tmp/report.md"]
    func links(_ text: String) -> [String] {
        Linkify.matches(in: text, exists: existing.contains, home: "/Users/k").map { m in
            let s = text.index(text.startIndex, offsetBy: m.start)
            return "\(text[s..<text.index(s, offsetBy: m.length)]) → \(m.url.isFileURL ? m.url.path : m.url.absoluteString)"
        }
    }

    @Test func urlsAreLinkedWithoutTrailingPunctuation() {
        #expect(links("PR は https://github.com/kenchan/kazami/pull/3 です。") == ["https://github.com/kenchan/kazami/pull/3 → https://github.com/kenchan/kazami/pull/3"])
        #expect(links("(see https://example.com/a), and https://ghe.example.jp/o/r/issues/9.") ==
                ["https://example.com/a → https://example.com/a", "https://ghe.example.jp/o/r/issues/9 → https://ghe.example.jp/o/r/issues/9"])
        #expect(links("スレッド「https://x.slack.com/archives/C1/p123」を見て") == ["https://x.slack.com/archives/C1/p123 → https://x.slack.com/archives/C1/p123"])
        #expect(links("https://en.wikipedia.org/wiki/Foo_(bar)") == ["https://en.wikipedia.org/wiki/Foo_(bar) → https://en.wikipedia.org/wiki/Foo_(bar)"])
    }

    @Test func onlyExistingPathsAreLinked() {
        #expect(links("記録は ~/kazami/journal にある。") == ["~/kazami/journal → /Users/k/kazami/journal"])
        #expect(links("`/tmp/report.md` と /tmp/missing.md") == ["/tmp/report.md → /tmp/report.md"])
        #expect(links("~/src/app/Sources/main.swift:42 を直した") == ["~/src/app/Sources/main.swift:42 → /Users/k/src/app/Sources/main.swift"])
        #expect(links("a/tmp/report.md と https://h.example/tmp/report.md と 1/2") == ["https://h.example/tmp/report.md → https://h.example/tmp/report.md"])
        #expect(links("/ だけ") == [])
    }

    @Test func markdownLinksAreKeptAndBareOnesAdded() throws {
        var a = try AttributedString(markdown: "[PR](https://github.com/o/r/pull/1) と https://example.com と ~/kazami/journal",
                                     options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        Linkify.apply(to: &a) { ["\(NSHomeDirectory())/kazami/journal"].contains($0) }
        let linked = a.runs.compactMap { run in run.link.map { (String(a[run.range].characters), $0) } }
        #expect(linked.map(\.0) == ["PR", "https://example.com", "~/kazami/journal"])
        #expect(linked.map(\.1.absoluteString).first == "https://github.com/o/r/pull/1")
        #expect(linked.last?.1.isFileURL == true)
    }

    @Test(arguments: [
        ("[https://example.com/login](https://other.example.net/a)", "https://example.com/login (other.example.net)"),
        ("[Example.com](https://example.com.other.example.net) を見る", "Example.com (example.com.other.example.net) を見る"),
        ("[**example.com** の案内](https://other.example.net)", "example.com の案内 (other.example.net)"),
        ("[example.com](https://example.com@other.example.net/)", "example.com (other.example.net)"),
        ("[a.example.com](https://other.example.net/1) [b.example.com](https://other.example.net/2)",
         "a.example.com (other.example.net) b.example.com (other.example.net)"),
        ("[example.com](https://www.example.com/a) [案内](https://other.example.net) https://example.com/b.html",
         "example.com 案内 https://example.com/b.html"),
        ("http://localhost:3000/index.html と http://127.0.0.1:3000/app.js と http://intranet/docs/readme.md を見て",
         "http://localhost:3000/index.html と http://127.0.0.1:3000/app.js と http://intranet/docs/readme.md を見て"),
        ("[my_host.example.com](https://my_host.example.com./) [docs/readme.md](http://intranet/docs/readme.md)", "my_host.example.com docs/readme.md"),
        ("[http://localhost/a](https://other.example.net) [HTTPS://Example.com:443/](https://example.com/)", "http://localhost/a (other.example.net) HTTPS://Example.com:443/"),
        ("[https://example.com@other.example.net/](https://other.example.net/)", "https://example.com@other.example.net/ (other.example.net)"),
        ("https://bücher.example/a", "https://bücher.example/a"),
        ("[example．com](https://other.example.net/)", "example．com (other.example.net)"),
        ("[example。com](https://other.example.net/)", "example。com (other.example.net)"),
        ("[example‧com](https://other.example.net/) [example︒com](https://other.example.net/)", "example‧com (other.example.net) example︒com (other.example.net)"),
        ("[Slack・Teams](https://example.com/)", "Slack・Teams"),
        ("[ｅｘａｍｐｌｅ.ｃｏｍ](https://other.example.net/)", "ｅｘａｍｐｌｅ.ｃｏｍ (other.example.net)"),
        ("[example\u{200B}.com](https://other.example.net/)", "example\u{200B}.com (other.example.net)"),
        ("[ехамрlе.сом](https://other.example.net/)", "ехамрlе.сом (other.example.net)"),
        ("[example．com](https://example.com/) [bücher.example](https://bücher.example/)", "example．com bücher.example"),
        ("[https://example.com。次の案内](https://example.com/)（参考）", "https://example.com。次の案内（参考）"),
        ("[example.comを見る。次へ](https://example.com/)", "example.comを見る。次へ"),
    ]) func aLinkThatNamesAnotherHostShowsItsOwn(markdown: String, shown: String) throws {
        var a = try AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        Linkify.apply(to: &a) { _ in false }
        #expect(String(a.characters) == shown)
        #expect(!a.runs.contains { $0.link != nil && String(a[$0.range].characters).contains(" (") })
    }

    @Test func runningTerminalsAreLinkedByIDAndName() {
        let words = Linkify.terminalWords([
            TerminalSummary(address: "t180", name: "fix-login"),
            TerminalSummary(address: "t181", name: "fix-login-2"),
            TerminalSummary(address: "t17x", name: nil),
        ])
        func focus(_ text: String) -> [String] {
            Linkify.matches(in: text, exists: existing.contains, home: "/Users/k", terminals: words).map { m in
                let s = text.index(text.startIndex, offsetBy: m.start)
                return "\(text[s..<text.index(s, offsetBy: m.length)]) → \(Linkify.focusTerminal(of: m.url) ?? m.url.absoluteString)"
            }
        }
        #expect(focus("子の fix-login（t180）を起こした。fix-login-2 と t17x も") ==
                ["fix-login → t180", "t180 → t180", "fix-login-2 → t181", "t17x → t17x"])
        #expect(focus("t1800 や xfix-login、/tmp/fix-login、fix-login_old はそのまま") == [])
        #expect(focus("終わった: fix-login.") == ["fix-login → t180"])
    }

    @Test func focusLinksNamingNoTerminalAreRefused() {
        #expect(Linkify.focusTerminal(of: URL(string: "kazami://focus?terminal=kazami-agent")!) == "kazami-agent")
        #expect(Linkify.focusTerminal(of: URL(string: "kazami://focus?terminal=x'$(touch%20/tmp/p)'")!) == nil)
        #expect(Linkify.focusTerminal(of: URL(string: "kazami://focus?terminal=a%20b")!) == nil)
        #expect(Linkify.focusTerminal(of: URL(string: "kazami://focus?terminal=../x")!) == nil)
        #expect(Linkify.focusTerminal(of: URL(string: "kazami://focus?terminal=--help")!) == nil)
        #expect(Linkify.focusTerminal(of: URL(string: "kazami://focus?terminal=")!) == nil)
    }

    @Test func focusURLRoundTrips() {
        let url = Linkify.focusURL(terminal: "t180")
        #expect(url.absoluteString == "kazami://focus?terminal=t180")
        #expect(Linkify.focusTerminal(of: url) == "t180")
        #expect(Linkify.focusTerminal(of: URL(string: "https://example.com/?terminal=t1")!) == nil)
    }
}

@Suite struct LinkKindTests {
    func kind(_ s: String, dirs: Set<String> = []) -> LinkKind? {
        LinkKind.of(URL(string: s)!, githubHosts: ["git.example.com"], isDirectory: dirs.contains)
    }

    @Test func linksAreSortedByWhereTheyLead() {
        #expect(kind("kazami://focus?terminal=t180") == .terminal)
        #expect(kind("file:///Users/k/kazami/shared/a.md") == .file)
        #expect(kind("file:///Users/k/kazami/shared", dirs: ["/Users/k/kazami/shared"]) == .folder)
        #expect(kind("https://example.slack.com/archives/C0000000000/p1700000000000000") == .slack)
        #expect(kind("https://github.com/kenchan/kazami/pull/3") == .code)
        #expect(kind("HTTPS://github.com/kenchan/kazami") == .code)
        #expect(kind("https://git.example.com/team/repo/issues/1") == .code)
        #expect(kind("https://docs.google.com/document/d/x/edit") == .googleDocument)
        #expect(kind("https://docs.google.com/spreadsheets/d/x/edit") == .googleSheet)
        #expect(kind("https://docs.google.com/presentation/d/x/edit") == .googleSlides)
        #expect(kind("https://drive.google.com/file/d/x") == .googleDrive)
        #expect(kind("https://script.google.com/a/macros/example.com/s/x/exec") == .web)
        #expect(kind("mailto:a@example.com") == nil)
    }

    @Test(arguments: ["https://github.example.net/o/r", "https://git.example.net/o/r", "https://github.com.example.net/o/r",
                      "https://notgithub.com/o/r", "https://github.com@example.net/o/r"])
    func aHostThatOnlyLooksLikeGitHubIsAWebLink(_ url: String) {
        #expect(kind(url) == .web)
    }

    @Test func enterpriseHostsComeFromTheTopLevelOfGhHosts() {
        let yaml = """
        github.com:
            users:
                someone:
                    oauth_token: x
            git_protocol: https
        "Git.Example.com":
            user: someone
        # note:
        """
        #expect(GitHubHosts.parse(yaml) == ["github.com", "git.example.com"])
        #expect(GitHubHosts.parse("") == [])
    }
}

@Suite struct LinkIconTests {
    @Test func slackAndHerdrLinksUseTheAppIconWhenTheAppIsInstalled() {
        #expect(LinkKind.slack.iconSource { _ in true } == .app(bundleID: "com.tinyspeck.slackmacgap"))
        #expect(LinkKind.terminal.iconSource { _ in true } == .app(bundleID: "dev.herdr.app"))
    }

    @Test func missingAppsFallBackToTheSymbol() {
        #expect(LinkKind.slack.iconSource { _ in false } == .symbol)
        #expect(LinkKind.terminal.iconSource { _ in false } == .symbol)
    }

    @Test func codeLinksUseTheGitHubMarkAndOthersTheSymbol() {
        #expect(LinkKind.code.iconSource { _ in true } == .githubMark)
        #expect(LinkKind.web.iconSource { _ in true } == .symbol)
        #expect(LinkKind.file.iconSource { _ in true } == .symbol)
    }

    @Test func theGitHubMarkDecodesAsAnImage() {
        let image = NSImage(data: Data(GitHubMark.svg.utf8))
        #expect(image != nil)
        #expect(image?.size == NSSize(width: 16, height: 16))
    }
}
