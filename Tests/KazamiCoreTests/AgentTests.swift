import Foundation
import Testing
@testable import KazamiCore

private func tempHome() -> AgentHome {
    AgentHome(url: FileManager.default.temporaryDirectory.appendingPathComponent("kazami-agent-\(UUID().uuidString)"))
}

@Suite struct AgentHomeTests {
    @Test func ensureCreatesTemplatesOnce() throws {
        let home = tempHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        for path in ["CLAUDE.md", "soul.md", "kazami.json", "memory/MEMORY.md", "routines", "journal"] {
            #expect(FileManager.default.fileExists(atPath: home.url.appendingPathComponent(path).path), "\(path)")
        }
        let claudeMD = try String(contentsOf: home.url.appendingPathComponent("CLAUDE.md"), encoding: .utf8)
        #expect(claudeMD.contains("@soul.md"))
        #expect(claudeMD.contains("@memory/MEMORY.md"))

        try "# 自分で書いた人格".write(to: home.soulURL, atomically: true, encoding: .utf8)
        try home.ensure()
        #expect(try String(contentsOf: home.soulURL, encoding: .utf8) == "# 自分で書いた人格")
    }

    @Test func configRoundTripsAndFillsDefaults() throws {
        let home = tempHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        #expect(home.loadConfig() == AgentConfig())

        try #"{"name":"ハロ","avatar":"🟢"}"#.write(to: home.url.appendingPathComponent("kazami.json"), atomically: true, encoding: .utf8)
        #expect(home.loadConfig() == AgentConfig(name: "ハロ", avatar: "🟢", terminalName: "kazami-agent"))

        try home.saveConfig(AgentConfig(name: "x", userName: "kenchan", design: "paper"))
        #expect(home.loadConfig().userName == "kenchan")
        #expect(home.loadConfig().design == "paper")
    }

    @Test func soulTemplateUsesConfiguredName() throws {
        let home = tempHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try FileManager.default.createDirectory(at: home.url, withIntermediateDirectories: true)
        try #"{"name":"ハロ"}"#.write(to: home.url.appendingPathComponent("kazami.json"), atomically: true, encoding: .utf8)
        try home.ensure()
        #expect(try String(contentsOf: home.soulURL, encoding: .utf8).contains("# ハロ"))
    }

    @Test func soulTemplateExplainsNameOriginOnlyForTheDefaultName() {
        #expect(Templates.soul(name: "カザミ").contains("- 名前の由来は、風見（かざみ）。風向きを見張って知らせる道具から。"))
        let renamed = Templates.soul(name: "ハロ")
        #expect(renamed.contains("あなたは **ハロ**。"))
        #expect(!renamed.contains("名前の由来"))
        #expect(renamed.contains("## 立ち位置\n\n- 人間のふりはしない。"))
    }

    @Test func stateRoundTrips() throws {
        let home = tempHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        #expect(home.loadState().sessionID == nil)
        try home.saveState(AgentState(sessionID: "s-1"))
        #expect(home.loadState().sessionID == "s-1")
    }

    @Test func avatarImagePathResolvesAgainstHome() {
        let home = AgentHome(url: URL(fileURLWithPath: "/h"))
        #expect(home.avatarImageURL(AgentConfig(avatar: "avatar.png"))?.path == "/h/avatar.png")
        #expect(home.avatarImageURL(AgentConfig(avatar: "/a/b.png"))?.path == "/a/b.png")
        #expect(home.avatarImageURL(AgentConfig(avatar: "🟢")) == nil)
    }
}

private final class FakeHC: HCCommands, @unchecked Sendable {
    var terminals: [TerminalSummary] = []
    var launched: [[String]] = []
    var adopted: [String] = []
    var viewers: [String] = []
    var herdrAvailable = true

    func listTerminals() async throws -> [TerminalSummary] { terminals }
    func launch(_ arguments: [String]) async throws -> String {
        launched.append(arguments)
        return "t99"
    }
    func detail(_ terminal: String) async throws -> TerminalDetail { fatalError() }
    func send(_ terminal: String, text: String) async throws {}
    func events(_ terminal: String) -> AsyncStream<HCEvent> { AsyncStream { $0.finish() } }
    func openViewer(_ terminal: String, spaceName: String, folder: String, commandFile: URL) async throws { viewers.append(terminal) }
    func adoptInHerdr(_ terminal: String, spaceName: String, folder: String) async throws {
        guard herdrAvailable else { throw HCError.notFound("herdr-app") }
        adopted.append("\(terminal) \(spaceName) \(folder)")
    }
}

@Suite struct HCClaudeRuntimeTests {
    @Test func openingTheAgentPutsItselfInHerdr() async throws {
        let hc = FakeHC()
        try await HCClaudeRuntime(home: AgentHome(url: URL(fileURLWithPath: "/h/kazami")), terminalName: "kazami-agent", hc: hc).openInTerminal("t162")
        #expect(hc.adopted == ["t162 kazami-agent /h/kazami"])
        #expect(hc.viewers.isEmpty)
    }

    @Test func withoutHerdrTheAgentOpensInAViewer() async throws {
        let hc = FakeHC()
        hc.herdrAvailable = false
        try await HCClaudeRuntime(home: AgentHome(url: URL(fileURLWithPath: "/h/kazami")), terminalName: "kazami-agent", hc: hc).openInTerminal("t162")
        #expect(hc.viewers == ["t162"])
    }

    @Test func reusesLiveTerminalWithSameNameAndHome() async throws {
        let home = AgentHome(url: URL(fileURLWithPath: "/h/kazami"))
        let hc = FakeHC()
        hc.terminals = [TerminalSummary(address: "t5", name: "kazami-agent", agent: "claude-code", cwd: "/h/kazami/")]
        let address = try await HCClaudeRuntime(home: home, terminalName: "kazami-agent", hc: hc).ensureRunning()
        #expect(address == "t5")
        #expect(hc.launched.isEmpty)
    }

    @Test func refusesTerminalWhereClaudeIsNotRunning() async {
        let hc = FakeHC()
        hc.terminals = [TerminalSummary(address: "t5", name: "kazami-agent", agent: nil, cwd: "/h/kazami")]
        await #expect(throws: RuntimeError.notClaude(address: "t5", agent: nil)) {
            try await HCClaudeRuntime(home: AgentHome(url: URL(fileURLWithPath: "/h/kazami")), terminalName: "kazami-agent", hc: hc).ensureRunning()
        }
        #expect(hc.launched.isEmpty)
    }

    @Test func refusesNameUsedElsewhere() async {
        let hc = FakeHC()
        hc.terminals = [TerminalSummary(address: "t5", name: "kazami-agent", cwd: "/elsewhere")]
        await #expect(throws: RuntimeError.nameTaken(name: "kazami-agent", cwd: "/elsewhere")) {
            try await HCClaudeRuntime(home: AgentHome(url: URL(fileURLWithPath: "/h/kazami")), terminalName: "kazami-agent", hc: hc).ensureRunning()
        }
    }

    @Test func launchesDetachedKeptClaudeInHome() async throws {
        let home = tempHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        let hc = FakeHC()
        let address = try await HCClaudeRuntime(home: home, terminalName: "kazami-agent", hc: hc).ensureRunning()
        #expect(address == "t99")
        let path = home.url.standardizedFileURL.path
        let id = try #require(home.loadState().sessionID)
        #expect(hc.launched == [["run", "--bg", "--json", "--no-parent", "--keep", "--name", "kazami-agent",
                                 "--label", "kazami.home=\(path)", "--cwd", path, "--", "claude", "--session-id", id]])
    }

    @Test func resumesRecordedSessionOnlyWhenItsTranscriptExists() throws {
        let home = tempHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        try home.saveState(AgentState(sessionID: "s-1"))
        let present = HCClaudeRuntime(home: home, terminalName: "w", hc: FakeHC(), transcriptExists: { _ in true })
        #expect(present.launchArguments().suffix(3) == ["claude", "--resume", "s-1"])
        let missing = HCClaudeRuntime(home: home, terminalName: "w", hc: FakeHC(), transcriptExists: { _ in false })
        #expect(missing.launchArguments(newSessionID: "n-1").suffix(3) == ["claude", "--session-id", "n-1"])
    }
}
