import Foundation
import Testing
@testable import KazamiCore

/// A file the user can edit is never replaced because Kazami could not read it.
@Suite struct UnreadableFilesTests {
    private let fm = FileManager.default
    /// 「決まり」 in Shift_JIS, which is not valid UTF-8.
    private let shiftJIS = Data([0x8C, 0x88, 0x82, 0xDC, 0x82, 0xE8])

    private func tempHome() throws -> AgentHome {
        let home = AgentHome(url: fm.temporaryDirectory.appendingPathComponent("kazami-unreadable-\(UUID().uuidString)"))
        try fm.createDirectory(at: home.url, withIntermediateDirectories: true)
        return home
    }

    private func put(_ data: Data, _ path: String, in home: AgentHome) throws -> URL {
        let file = home.url.appendingPathComponent(path)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
        return file
    }

    private func lock(_ file: URL) throws {
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
    }

    private func unlock(_ file: URL) throws {
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
    }

    @Test func aClaudeMDThatIsNotUTF8IsKeptAndTheHomeIsStillSetUp() throws {
        let home = try tempHome()
        defer { try? fm.removeItem(at: home.url) }
        let file = try put(shiftJIS, "CLAUDE.md", in: home)
        try home.ensure()
        #expect(try Data(contentsOf: file) == shiftJIS)
        #expect(home.claudeMDProblem == .unreadableClaudeMD(file.path))
        #expect(fm.fileExists(atPath: home.soulURL.path))
        #expect(fm.fileExists(atPath: home.claudeSettingsURL.path))
    }

    @Test func aHomeWithAReadableClaudeMDHasNoProblem() throws {
        let home = try tempHome()
        defer { try? fm.removeItem(at: home.url) }
        try home.ensure()
        #expect(home.claudeMDProblem == nil)
    }

    @Test func aClaudeMDWithoutReadPermissionIsKept() throws {
        let home = try tempHome()
        defer { try? fm.removeItem(at: home.url) }
        let file = try put(Data("# 自分の決まり\n".utf8), "CLAUDE.md", in: home)
        try lock(file)
        try home.ensure()
        try unlock(file)
        #expect(try String(contentsOf: file, encoding: .utf8) == "# 自分の決まり\n")
    }

    @Test func settingsWithoutReadPermissionAreKeptAndReported() throws {
        let home = try tempHome()
        defer { try? fm.removeItem(at: home.url) }
        let file = try put(Data(#"{"model":"opus"}"#.utf8), ".claude/settings.json", in: home)
        try lock(file)
        #expect(throws: HomeError.unreadableSettings(file.path)) { try home.ensure() }
        try unlock(file)
        #expect(try String(contentsOf: file, encoding: .utf8) == #"{"model":"opus"}"#)
    }

    @Test(arguments: ["{ \"name\": \"ハロ\", }}", "{ \"name\": 3 }"])
    func aConfigThatCannotBeReadIsNotReplacedBySaving(text: String) throws {
        let home = try tempHome()
        defer { try? fm.removeItem(at: home.url) }
        let file = try put(Data(text.utf8), "kazami.json", in: home)
        try home.ensure()
        #expect(throws: HomeError.unreadableConfig(file.path)) { try home.saveConfig(AgentConfig(name: "x")) }
        #expect(throws: HomeError.unreadableConfig(file.path)) {
            try RoutineStore(home: home).setEnabled(RoutineCatalog.waitingReminderID, false)
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == text)
    }

    @Test func aJournalAndAPatrolLogThatAreNotUTF8KeepWhatTheyHad() throws {
        let home = try tempHome()
        defer { try? fm.removeItem(at: home.url) }
        let day = Date()
        let journal = try put(shiftJIS, "journal/\(home.journalURL(for: day).lastPathComponent)", in: home)
        let log = try put(shiftJIS, "patrol-log/actions.md", in: home)
        try home.appendJournal("- 1行目", at: day)
        try home.appendPatrolLog("- 1行目", kind: .actions)
        let expected = shiftJIS + Data("\n- 1行目\n".utf8)
        #expect(try Data(contentsOf: journal) == expected)
        #expect(try Data(contentsOf: log) == expected)
    }

    @Test func aJournalWithoutReadPermissionIsKept() throws {
        let home = try tempHome()
        defer { try? fm.removeItem(at: home.url) }
        let day = Date()
        let journal = try put(Data("# 前の記録\n".utf8), "journal/\(home.journalURL(for: day).lastPathComponent)", in: home)
        try lock(journal)
        #expect(throws: (any Error).self) { try home.appendJournal("- 1行目", at: day) }
        try unlock(journal)
        #expect(try String(contentsOf: journal, encoding: .utf8) == "# 前の記録\n")
    }

    @Test func aRoutineFileThatCannotBeReadIsNotReplacedByTheTemplate() throws {
        let home = try tempHome()
        defer { try? fm.removeItem(at: home.url) }
        let store = RoutineStore(home: home)
        for data in [shiftJIS, Data("schedule を消してしまった自分の手順\n".utf8)] {
            let file = try put(data, "routines/morning-briefing.md", in: home)
            #expect(throws: HomeError.unreadableRoutine(file.path)) { try store.setEnabled("morning-briefing", true) }
            #expect(try Data(contentsOf: file) == data)
        }
    }
}
