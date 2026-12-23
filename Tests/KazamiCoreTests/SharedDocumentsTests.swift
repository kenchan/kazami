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
            + [Templates.skillRules, Templates.heartbeatRules, Templates.replyTargetRules, Templates.nextActionRules, Templates.restartRules]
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
        #expect(try read(home, "CLAUDE.md") == before + "\n" + Templates.sharedRules + "\n")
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
        #expect(try fm.contentsOfDirectory(atPath: shared.path).count == 2)
    }

    @Test func anIndexThatIsABrokenLinkIsNotReplaced() throws {
        let home = try tempHome()
        defer { try? fm.removeItem(at: home.url) }
        let index = home.url.appendingPathComponent("shared/index.md")
        try fm.createDirectory(at: index.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: index.path, withDestinationPath: "/nonexistent/index.md")
        try home.ensure()
        #expect(try fm.destinationOfSymbolicLink(atPath: index.path) == "/nonexistent/index.md")
    }

    @Test func aSharedThatIsNotAFolderDoesNotStopTheHome() throws {
        let file = try tempHome(), link = try tempHome()
        defer {
            try? fm.removeItem(at: file.url)
            try? fm.removeItem(at: link.url)
        }
        try "x".write(to: file.url.appendingPathComponent("shared"), atomically: true, encoding: .utf8)
        try file.ensure()
        #expect(try read(file, "shared") == "x")

        let path = link.url.appendingPathComponent("shared").path
        try fm.createSymbolicLink(atPath: path, withDestinationPath: "/nonexistent/vault")
        try link.ensure()
        #expect(try fm.destinationOfSymbolicLink(atPath: path) == "/nonexistent/vault")
    }

    @Test func theRulesHoldForAnyHome() {
        #expect(Templates.sharedRules.hasPrefix(Templates.sharedRulesHeading + "\n"))
        #expect(Templates.sharedRules.contains(Templates.sharedRulesMarker))
        for own in ["くんさん", "kenchan", "~/", "/Users/", "tasks.md", "review-queue", "slack-patrol"] {
            #expect(!Templates.sharedRules.contains(own), "\(own)")
        }
    }

    /// The marker is how Kazami sees that a home has its own rules, so no other section may contain it.
    @Test func noOtherSectionNamesShared() {
        for section in [Templates.claudeMD, Templates.skillRules, Templates.heartbeatRules, Templates.replyTargetRules,
                        Templates.nextActionRules, Templates.restartRules] {
            #expect(!section.contains(Templates.sharedRulesMarker))
        }
    }
}
