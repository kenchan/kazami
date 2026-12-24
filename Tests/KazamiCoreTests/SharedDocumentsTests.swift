import Foundation
import Testing
@testable import KazamiCore

@Suite struct SharedDocumentsTests {
    private let fm = FileManager.default

    private func tempHome(claudeMD: String? = nil) throws -> AgentHome {
        let home = AgentHome(url: fm.temporaryDirectory.appendingPathComponent("kazami-shared-\(UUID().uuidString)"))
        try fm.createDirectory(at: home.url, withIntermediateDirectories: true)
        try claudeMD?.write(to: home.url.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        return home
    }

    private func read(_ home: AgentHome, _ path: String) throws -> String {
        try String(contentsOf: home.url.appendingPathComponent(path), encoding: .utf8)
    }

    private func exists(_ home: AgentHome, _ path: String) -> Bool {
        fm.fileExists(atPath: home.url.appendingPathComponent(path).path)
    }

    /// A CLAUDE.md that already has every other section, so only the document rules can be added.
    private func written(_ own: String) -> String {
        "# Kazami\n\n@soul.md\n\(Templates.userImport)\n\n\(own)\n\n"
            + [Templates.skillRules, Templates.heartbeatRules, Templates.replyTargetRules, Templates.nextActionRules, Templates.restartRules, Templates.watchRules]
                .joined(separator: "\n\n") + "\n"
    }

    @Test func aNewHomeGetsTheRulesOnceAndAnIndex() throws {
        let home = try tempHome()
        defer { try? fm.removeItem(at: home.url) }
        try home.ensure()
        try home.ensure()
        #expect(try read(home, "CLAUDE.md").components(separatedBy: Templates.sharedRules).count == 2)
        let index = try read(home, "shared/index.md")
        #expect(index.hasPrefix("---\nokf_version: \"0.3\"\n"))
        #expect(index.hasSuffix("\n---\n"))
    }

    @Test func anExistingHomeGetsTheRulesAndKeepsWhatTheUserWrote() throws {
        let before = written("## 自分の決まり\n- 朝は短く")
        let home = try tempHome(claudeMD: before)
        defer { try? fm.removeItem(at: home.url) }
        try home.ensure()
        #expect(try read(home, "CLAUDE.md") == before + "\n" + Templates.sharedRules + "\n\n" + Templates.taskRules + "\n")
        #expect(exists(home, "shared/index.md"))
    }

    @Test(arguments: ["- shared/: Obsidian の vault。形式は Open Knowledge Format（OKF）v0.3。新しく作る .md は次のとおりに書く\n  - 先頭に frontmatter を付ける",
                      "- `~/kazami/shared/` は写真の置き場",
                      Templates.sharedRulesHeading + "\n- 好きな形で書く"])
    func aHomeWithItsOwnRulesForSharedIsLeftAlone(rule: String) throws {
        let before = written("## 置き場所\n" + rule)
        let home = try tempHome(claudeMD: before)
        defer { try? fm.removeItem(at: home.url) }
        try home.ensure()
        try home.ensure()
        #expect(try read(home, "CLAUDE.md") == before)
        #expect(!exists(home, "shared"))
    }

    @Test func documentsAndAnIndexAlreadyInSharedAreNotTouched() throws {
        let home = try tempHome()
        defer { try? fm.removeItem(at: home.url) }
        let shared = home.url.appendingPathComponent("shared")
        try fm.createDirectory(at: shared, withIntermediateDirectories: true)
        try "# 自分の索引".write(to: shared.appendingPathComponent("index.md"), atomically: true, encoding: .utf8)
        try "# 前のメモ".write(to: shared.appendingPathComponent("メモ.md"), atomically: true, encoding: .utf8)
        try home.ensure()
        #expect(try read(home, "shared/index.md") == "# 自分の索引")
        #expect(try read(home, "shared/メモ.md") == "# 前のメモ")
        #expect(try fm.contentsOfDirectory(atPath: shared.path).sorted() == ["index.md", "tasks.md", "メモ.md"])
        #expect(try read(home, "CLAUDE.md").contains(Templates.sharedRules))
    }

    @Test func anIndexThatIsABrokenLinkIsNeitherReplacedNorFollowed() throws {
        let home = try tempHome()
        defer { try? fm.removeItem(at: home.url) }
        let index = home.url.appendingPathComponent("shared/index.md")
        try fm.createDirectory(at: index.deletingLastPathComponent(), withIntermediateDirectories: true)
        let target = home.url.appendingPathComponent("elsewhere.md").path
        try fm.createSymbolicLink(atPath: index.path, withDestinationPath: target)
        try home.ensure()
        #expect(try fm.destinationOfSymbolicLink(atPath: index.path) == target)
        #expect(!fm.fileExists(atPath: target))
    }

    @Test func aSharedThatCannotBeWrittenDoesNotStopTheHome() throws {
        let file = try tempHome(), link = try tempHome(), locked = try tempHome()
        let folder = locked.url.appendingPathComponent("shared").path
        defer {
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder)
            for home in [file, link, locked] { try? fm.removeItem(at: home.url) }
        }
        try "x".write(to: file.url.appendingPathComponent("shared"), atomically: true, encoding: .utf8)
        let vault = link.url.appendingPathComponent("shared").path
        try fm.createSymbolicLink(atPath: vault, withDestinationPath: "/nonexistent/vault")
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o555])

        for home in [file, link, locked] {
            try home.ensure()
            #expect(try read(home, "CLAUDE.md").contains(Templates.sharedRules))
        }
        #expect(try read(file, "shared") == "x")
        #expect(try fm.destinationOfSymbolicLink(atPath: vault) == "/nonexistent/vault")
        #expect(try fm.contentsOfDirectory(atPath: folder).isEmpty)
    }

    @Test func aSharedThatLinksToAFolderGetsTheIndexThere() throws {
        let home = try tempHome(), vault = try tempHome()
        defer { for made in [home, vault] { try? fm.removeItem(at: made.url) } }
        try fm.createSymbolicLink(at: home.url.appendingPathComponent("shared"), withDestinationURL: vault.url)
        try home.ensure()
        #expect(try read(vault, "index.md") == Templates.sharedIndex)
    }

    @Test(arguments: ["作ったときは draft。verified を付けるとき、draft なら stable にする",
                      "その後に中身を直しても stable のまま",
                      "書きかけに戻るほど書き直すときだけ draft に戻す",
                      "意味の変わらない直し（誤字・書式・リンク切れ）だけのときや、status・verified など状態を表す項目だけを変えたときは変えない",
                      "「読んだ」「OK」と言われても、意味の変わる誤り（事実・数字・結論など）を指摘されたら付けない",
                      "もう一度 OK をもらったら、前のものを残して足す",
                      "先に verified を付けてから直す。その直しで generated を変えるなら、at を verified の at より後にする",
                      "用が済んだ文書は、頼まれなければ消さずに、status を deprecated にする"])
    func theRulesSayWhenADocumentsStateChanges(rule: String) {
        #expect(Templates.sharedRules.contains(rule))
    }

    @Test func filesTheRulesDidNotMakeAreLeftAlone() {
        #expect(Templates.sharedRules.contains("この決まりに沿って作った .md（generated の by が `kazami/` で始まる）と、エージェントがその文書のために shared/attachments/ に作った添付（ユーザーが置いたファイルは、文書からつないでいても含めない）、これから作るものに当てはめる。shared/ にあるそれ以外のファイルは、頼まれなければ変えない・消さない（frontmatter も足さない）"))
        #expect(Templates.sharedRules.contains("その文書のものではない同じ名前のフォルダが既にあれば、添付のフォルダ名の末尾に空いている番号（-2、-3…）を付ける"))
    }

    @Test func filesTheAgentKeepsForItselfGoOutsideShared() {
        #expect(Templates.sharedRules.contains("はこのホームの .kazami/<用途の名前>/ に置く（patrol と sessions はアプリが使うので避ける）"))
        #expect(Templates.sharedRules.contains("見回りの係と見回り役は、文書も仕組みのファイルも作らない"))
    }

    @Test func theRulesHoldForAnyHome() {
        #expect(Templates.sharedRules.hasPrefix(Templates.sharedRulesHeading + "\n"))
        #expect(Templates.sharedRules.contains(Templates.sharedRulesMarker))
        #expect(!Templates.sharedRules.contains("~/"))
        #expect(!Templates.sharedRules.contains("/Users/"))
    }

    /// The marker is how Kazami sees that a home has its own rules, so no other section may contain it,
    /// but for the task rules, which it leaves out.
    @Test func noOtherSectionNamesShared() throws {
        let home = try tempHome()
        defer { try? fm.removeItem(at: home.url) }
        try home.ensure()
        let others = try read(home, "CLAUDE.md")
            .replacingOccurrences(of: Templates.sharedRules, with: "").replacingOccurrences(of: Templates.taskRules, with: "")
        #expect(!others.contains(Templates.sharedRulesMarker))
    }
}
