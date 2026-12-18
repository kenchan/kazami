import Foundation
import Testing
@testable import KazamiCore

/// What still works for a home and terminals made while the app was called wing.
@Suite struct RenameTests {
    private func tempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("kazami-rename-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.resolvingSymlinksInPath()
    }

    @Test func theHomeIsKazamiUnlessOnlyAWingHomeExists() {
        let home = URL(fileURLWithPath: "/Users/k")
        #expect(AgentHome.defaultURL(environment: [:], home: home, exists: { _ in false }).path == "/Users/k/kazami")
        #expect(AgentHome.defaultURL(environment: [:], home: home, exists: { $0 == "/Users/k/wing" }).path == "/Users/k/wing")
        #expect(AgentHome.defaultURL(environment: [:], home: home, exists: { _ in true }).path == "/Users/k/kazami")
        #expect(AgentHome.defaultURL(environment: ["WING_HOME": "/x"], home: home).path == "/x")
        #expect(AgentHome.defaultURL(environment: ["KAZAMI_HOME": "/y", "WING_HOME": "/x"], home: home).path == "/y")
    }

    @Test func aWingHomeIsRenamedInPlaceOnStart() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".wing/sessions"), withIntermediateDirectories: true)
        try Data(#"{"name":"カザミ","terminalName":"wing-agent"}"#.utf8).write(to: dir.appendingPathComponent("wing.json"))
        try "@soul.md\n@.wing/user.md\n".write(to: dir.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        let home = AgentHome(url: dir)
        #expect(home.loadConfig().terminalName == "wing-agent")
        try home.ensure()
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("kazami.json").path))
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("wing.json").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent(".kazami/sessions").path))
        #expect(home.loadConfig().terminalName == "wing-agent")
        let claudeMD = try String(contentsOf: dir.appendingPathComponent("CLAUDE.md"), encoding: .utf8)
        #expect(claudeMD.hasPrefix("@soul.md\n@.kazami/user.md\n"))
        #expect(!claudeMD.contains("@.wing/"))
    }

    @Test func linksLeftDuringAMigrationAreNotMovedAgain() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".kazami"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: dir.appendingPathComponent(".wing").path, withDestinationPath: ".kazami")
        try AgentHome(url: dir).migrateLegacyNames()
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: dir.appendingPathComponent(".wing").path)) == ".kazami")
    }

    @Test func theWingSessionHookIsReplaced() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let home = AgentHome(url: dir)
        try FileManager.default.createDirectory(at: home.claudeSettingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"cat > x # wing-session-hook"}]}]}}"#.utf8).write(to: home.claudeSettingsURL)
        try home.ensure()
        let text = try String(contentsOf: home.claudeSettingsURL, encoding: .utf8)
        #expect(!text.contains("wing-session-hook"))
        #expect(text.contains("kazami-session-hook"))
    }

    @Test func olderMarkersStillReadAsWingRequests() {
        #expect(HeartbeatPrompt.isPrompt("[wing heartbeat] 待ちの巡回 10:00"))
        #expect(ReloadPrompt.isPrompt("[wing 読み直し] 読み直す前の引き継ぎ"))
    }

    @Test func patrolsStartedBeforeTheRenameAreStillOurOwn() {
        let line = Data(#"{"channel":null,"seq":1,"terminals":[{"address":"t1","name":"wing-patrol-actions"},{"address":"t2","labels":{"wing.home":"/h"}},{"address":"t3","name":"web"}]}"#.utf8)
        let own = WatchDecoder.decode(line: line).compactMap { event -> String? in
            if case .known(let address, _, _, _, true) = event { return address }
            return nil
        }
        #expect(own == ["t1", "t2"])
    }

    @Test func anAgentStartedInTheOldHomeMatchesThroughTheLink() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let kazami = dir.appendingPathComponent("kazami"), wing = dir.appendingPathComponent("wing")
        try FileManager.default.createDirectory(at: kazami, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: wing, withDestinationURL: kazami)
        let hc = ListingHC(terminals: [TerminalSummary(address: "t162", name: "wing-agent", agent: "claude-code", cwd: wing.path)])
        let address = try await HCClaudeRuntime(home: AgentHome(url: kazami), terminalName: "wing-agent", hc: hc).ensureRunning()
        #expect(address == "t162")
    }
}

private struct ListingHC: HCCommands {
    let terminals: [TerminalSummary]
    func listTerminals() async throws -> [TerminalSummary] { terminals }
    func launch(_ arguments: [String]) async throws -> String { Issue.record("launched \(arguments)"); return "t0" }
    func detail(_ terminal: String) async throws -> TerminalDetail { fatalError() }
    func send(_ terminal: String, text: String) async throws {}
    func events(_ terminal: String) -> AsyncStream<HCEvent> { AsyncStream { $0.finish() } }
    func openViewer(_ terminal: String, spaceName: String, folder: String, commandFile: URL) async throws {}
}
