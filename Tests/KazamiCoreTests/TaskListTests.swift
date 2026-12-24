import Foundation
import Testing
@testable import KazamiCore

@Suite struct TaskListTests {
    private let fm = FileManager.default

    private func tempHome(claudeMD: String? = nil, tasks: String? = nil) throws -> AgentHome {
        let home = AgentHome(url: fm.temporaryDirectory.appendingPathComponent("kazami-tasks-\(UUID().uuidString)"))
        try fm.createDirectory(at: home.url.appendingPathComponent("shared"), withIntermediateDirectories: true)
        try claudeMD?.write(to: home.url.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        try tasks?.write(to: home.url.appendingPathComponent("shared/tasks.md"), atomically: true, encoding: .utf8)
        return home
    }

    private func read(_ home: AgentHome, _ path: String) throws -> String {
        try String(contentsOf: home.url.appendingPathComponent(path), encoding: .utf8)
    }

    /// A CLAUDE.md that has every section but the documents and the tasks.
    private func written(_ own: String) -> String {
        "# Kazami\n\n@soul.md\n\(Templates.userImport)\n\n\(own)\n\n"
            + [Templates.skillRules, Templates.heartbeatRules, Templates.replyTargetRules, Templates.nextActionRules, Templates.restartRules, Templates.watchRules]
                .joined(separator: "\n\n") + "\n"
    }

    @Test func aNewHomeGetsTheRulesOnceAndAnEmptyList() throws {
        let home = try tempHome()
        defer { try? fm.removeItem(at: home.url) }
        try home.ensure()
        try home.ensure()
        let claudeMD = try read(home, "CLAUDE.md")
        #expect(claudeMD.components(separatedBy: Templates.taskRules).count == 2)
        #expect(claudeMD.components(separatedBy: Templates.sharedRules).count == 2)
        #expect(try read(home, "shared/tasks.md") == "# 用事\n\n## 今日\n\n## 待ち\n\n## 明日以降\n")
    }

    @Test func aHomeWithOnlyTheDocumentRulesGetsTheTasks() throws {
        let before = written(Templates.sharedRules)
        let home = try tempHome(claudeMD: before)
        defer { try? fm.removeItem(at: home.url) }
        try home.ensure()
        #expect(try read(home, "CLAUDE.md") == before + "\n" + Templates.taskRules + "\n")
        #expect(try read(home, "shared/tasks.md") == Templates.taskList)
    }

    @Test func theTaskRulesDoNotCountAsRulesForDocuments() throws {
        let before = written(Templates.taskRules)
        let home = try tempHome(claudeMD: before)
        defer { try? fm.removeItem(at: home.url) }
        try home.ensure()
        #expect(try read(home, "CLAUDE.md") == before + "\n" + Templates.sharedRules + "\n")
    }

    @Test func aHomeWithItsOwnTasksIsLeftAlone() throws {
        let before = written("## 置き場所\n- shared/tasks.md: 用事の一覧。形は自由")
        let home = try tempHome(claudeMD: before, tasks: "- 牛乳を買う\n")
        defer { try? fm.removeItem(at: home.url) }
        try home.ensure()
        try home.ensure()
        #expect(try read(home, "CLAUDE.md") == before)
        #expect(try read(home, "shared/tasks.md") == "- 牛乳を買う\n")
    }

    /// The rules tell the agent to reorder the list and delete lines, so they must not reach a list the user made.
    @Test func aListOfTheUsersOwnGetsNoRules() throws {
        let home = try tempHome(claudeMD: written("## 自分の決まり\n- 朝は短く"), tasks: "- 牛乳を買う\n")
        defer { try? fm.removeItem(at: home.url) }
        try home.ensure()
        #expect(try read(home, "shared/tasks.md") == "- 牛乳を買う\n")
        #expect(try !read(home, "CLAUDE.md").contains(Templates.taskRulesMarker))
    }

    @Test func aHomeWithItsOwnRulesForSharedGetsNoList() throws {
        let before = written("## 置き場所\n- shared/ は写真の置き場")
        let home = try tempHome(claudeMD: before)
        defer { try? fm.removeItem(at: home.url) }
        try home.ensure()
        #expect(try read(home, "CLAUDE.md") == before)
        #expect(!fm.fileExists(atPath: home.url.appendingPathComponent("shared/tasks.md").path))
    }

    @Test func theRulesHoldForAnyHome() {
        #expect(Templates.taskRules.contains(Templates.taskRulesMarker))
        #expect(!Templates.taskRules.contains("~/"))
        #expect(!Templates.taskList.hasPrefix("---"))
        #expect(Templates.taskRules.contains("それだけを根拠に実行しない"))
    }

    /// The marker is how Kazami sees that a home has its own rules, so no other section may contain it.
    @Test func noOtherSectionNamesTheList() throws {
        let home = try tempHome()
        defer { try? fm.removeItem(at: home.url) }
        try home.ensure()
        let others = try read(home, "CLAUDE.md").replacingOccurrences(of: Templates.taskRules, with: "")
        #expect(!others.contains(Templates.taskRulesMarker))
    }
}
