import Foundation
import Testing
@testable import KazamiCore

@Suite struct NextActionTests {
    private func tempHome() throws -> AgentHome {
        let home = AgentHome(url: FileManager.default.temporaryDirectory.appendingPathComponent("kazami-next-\(UUID().uuidString)"))
        try FileManager.default.createDirectory(at: home.url, withIntermediateDirectories: true)
        return home
    }

    private func claudeMD(_ home: AgentHome) throws -> String {
        try String(contentsOf: home.url.appendingPathComponent("CLAUDE.md"), encoding: .utf8)
    }

    @Test func aNewHomeGetsTheNextActionRulesOnce() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        try home.ensure()
        #expect(try claudeMD(home).components(separatedBy: Templates.nextActionRules).count == 2)
        #expect(try String(contentsOf: home.soulURL, encoding: .utf8).contains("CLAUDE.md の「次の一手」"))
    }

    @Test func anExistingHomeGetsTheRulesAndKeepsWhatTheUserWrote() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        let written = "# Kazami\n\n@soul.md\n\(Templates.userImport)\n\n## 自分の決まり\n- 朝は短く\n\n"
            + [Templates.skillRules, Templates.heartbeatRules, Templates.replyTargetRules].joined(separator: "\n\n") + "\n"
        try written.write(to: home.url.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        try "# 自分で書いた人格".write(to: home.soulURL, atomically: true, encoding: .utf8)
        try home.ensure()
        #expect(try claudeMD(home) == written + "\n" + Templates.nextActionRules + "\n")
        #expect(try String(contentsOf: home.soulURL, encoding: .utf8) == "# 自分で書いた人格")
    }

    @Test func aSectionTheUserRewroteIsLeftAlone() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        let edited = try claudeMD(home).replacingOccurrences(of: Templates.nextActionRules, with: "## 次の一手\n- 聞かれたときだけ")
        try edited.write(to: home.url.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        try home.ensure()
        #expect(try claudeMD(home) == edited)
    }

    @Test func theRulesCoverPressingWritingWaitingAndOneQuestion() {
        let rules = Templates.nextActionRules
        #expect(rules.hasPrefix(Templates.nextActionRulesHeading + "\n"))
        #expect(rules.contains("「\(Choices.marker)」だけの行"))
        #expect(rules.contains("「承認した」「あとでやる」"))
        #expect(rules.contains("何を書けばいいかを示す"))
        #expect(rules.contains("何を待っているかを書く"))
        #expect(rules.contains("1つの返事に問いは1つ"))
        #expect(Templates.replyTargetRules.contains("1つの返事に問いは1つ"))
    }
}
