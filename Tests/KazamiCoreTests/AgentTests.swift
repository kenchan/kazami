import Foundation
import Testing
@testable import KazamiCore

private func tempHome() -> AgentHome {
    AgentHome(url: FileManager.default.temporaryDirectory.appendingPathComponent("kazami-agent-\(UUID().uuidString)"))
}

/// A folder with a claude that does nothing.
private let claudeFolder: String = {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kazami-claude-stub")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("claude")
    try? "#!/bin/sh\n".write(to: file, atomically: true, encoding: .utf8)
    try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    return folder.path
}()

@Sendable private func claudePath() async -> String { claudeFolder }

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

    @Test func ensureGivesTheHomeTheHerdrCoreSkill() throws {
        let home = tempHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        let skill = home.url.appendingPathComponent(".claude/skills/herdr-core/SKILL.md")
        let written = try String(contentsOf: skill, encoding: .utf8)
        #expect(written.hasPrefix("---\nname: herdr-core\n"))
        #expect(written.contains("run `hc --skill`"))
        #expect(written.contains("`herdr-app --skill`"))

        try "stale".write(to: skill, atomically: true, encoding: .utf8)
        try home.ensure()
        #expect(try String(contentsOf: skill, encoding: .utf8) == written)
    }

    @Test func childRulesLeaveHerdrToTheHerdrCoreSkill() {
        #expect(Templates.skillRules.contains("は herdr-core スキルに従う"))
        #expect(!Templates.skillRules.contains("herdr-app do"))
        #expect(Templates.skillRules.contains("「Herdr の操作が要るときは hc --skill と herdr-app --skill を読んで従う」を書く"))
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

    @Test func stateRemembersASpaceGivenByHand() throws {
        var state = AgentState()
        let noLabels = state.remember(herdrLabels: nil)
        let otherLabels = state.remember(herdrLabels: ["kazami.home": "/h"])
        let given = state.remember(herdrLabels: ["herdr.space": "sp73"])
        let again = state.remember(herdrLabels: ["herdr.space": "sp73"])
        #expect([noLabels, otherLabels, given, again] == [false, false, true, false])
        #expect(state.herdrSpace == "sp73")
    }

    @Test func stateWithoutAHerdrSpaceStillLoads() throws {
        let home = tempHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        try #"{"sessionID":"s-1"}"#.write(to: home.url.appendingPathComponent(".kazami/state.json"), atomically: true, encoding: .utf8)
        #expect(home.loadState().sessionID == "s-1")
        #expect(home.loadState().herdrSpace == nil)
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
    var spaces: [String?] = []
    var settled: [String] = []

    func listTerminals() async throws -> [TerminalSummary] { terminals }
    func launch(_ arguments: [String]) async throws -> String {
        launched.append(arguments)
        return "t99"
    }
    func detail(_ terminal: String) async throws -> TerminalDetail { fatalError() }
    func send(_ terminal: String, text: String) async throws {}
    func screen(_ terminal: String) async throws -> String { "" }
    func events(_ terminal: String) -> AsyncStream<HCEvent> { AsyncStream { $0.finish() } }
    func openViewer(_ terminal: String, spaceName: String, folder: String, commandFile: URL) async throws { viewers.append(terminal) }
    func adoptInHerdr(_ terminal: String, spaceName: String, folder: String, space: String?) async throws -> String {
        guard herdrAvailable else { throw HCError.notFound("herdr-app") }
        adopted.append("\(terminal) \(spaceName) \(folder) \(space ?? "-")")
        return "sp7"
    }
    func herdrSpace(remembered: String?, name: String, folder: String) async throws -> HerdrSpace {
        guard herdrAvailable else { throw HCError.notFound("herdr-app") }
        spaces.append(remembered)
        return HerdrSpace(id: "sp8", shell: "t50")
    }
    func settleInHerdr(_ terminal: String, space: HerdrSpace, tabName: String) async throws {
        settled.append("\(terminal) \(space.id) \(space.shell ?? "-") \(tabName)")
    }
}

@Suite struct HCClaudeRuntimeTests {
    @Test func openingTheAgentPutsItselfInHerdr() async throws {
        let hc = FakeHC()
        try await HCClaudeRuntime(home: AgentHome(url: URL(fileURLWithPath: "/h/kazami")), terminalName: "kazami-agent", hc: hc).openInTerminal("t162")
        #expect(hc.adopted == ["t162 kazami-agent /h/kazami -"])
        #expect(hc.viewers.isEmpty)
    }

    @Test func openingTheAgentRemembersItsSpace() async throws {
        let home = tempHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        try home.saveState(AgentState(sessionID: "s-1"))
        let hc = FakeHC()
        try await HCClaudeRuntime(home: home, terminalName: "kazami-agent", hc: hc).openInTerminal("t162")
        #expect(home.loadState().herdrSpace == "sp7")
        #expect(home.loadState().sessionID == "s-1")
        try await HCClaudeRuntime(home: home, terminalName: "kazami-agent", hc: hc).openInTerminal("t163")
        #expect(hc.adopted.last == "t163 kazami-agent \(home.url.standardizedFileURL.path) sp7")
    }

    @Test func anAgentStartedAgainGoesBackToItsHerdrSpace() async throws {
        let home = tempHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        var state = AgentState(sessionID: "s-1")
        state.herdrSpace = "sp-old"
        try home.saveState(state)
        let hc = FakeHC()
        let runtime = HCClaudeRuntime(home: home, terminalName: "kazami-agent", hc: hc, transcriptExists: { _ in true }, launchPath: claudePath)
        let address = try await runtime.ensureRunning()
        let path = home.url.standardizedFileURL.path
        #expect(hc.spaces == ["sp-old"])
        #expect(hc.launched == [["run", "--bg", "--json", "--no-parent", "--keep", "--name", "kazami-agent",
                                 "--label", "kazami.home=\(path)", "--label", "herdr.space=sp8",
                                 "--cwd", path, "--", "/usr/bin/env", "PATH=\(claudeFolder)", "claude", "--resume", "s-1"]])
        #expect(home.loadState().herdrSpace == "sp8")
        for _ in 0..<100 where hc.settled.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(hc.settled == ["\(address) sp8 t50 kazami-agent"])
        #expect(hc.adopted.isEmpty)
    }

    @Test func anAgentNeverShownStaysOutOfHerdr() async throws {
        let home = tempHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        let hc = FakeHC()
        _ = try await HCClaudeRuntime(home: home, terminalName: "kazami-agent", hc: hc, launchPath: claudePath).ensureRunning()
        #expect(hc.spaces.isEmpty)
        #expect(hc.launched.first?.contains { $0.hasPrefix("herdr.space=") } == false)
    }

    @Test func withoutHerdrTheAgentStillStarts() async throws {
        let home = tempHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        var state = AgentState(sessionID: "s-1")
        state.herdrSpace = "sp-old"
        try home.saveState(state)
        let hc = FakeHC()
        hc.herdrAvailable = false
        let address = try await HCClaudeRuntime(home: home, terminalName: "kazami-agent", hc: hc, transcriptExists: { _ in true }, launchPath: claudePath).ensureRunning()
        #expect(address == "t99")
        #expect(hc.launched.first?.contains { $0.hasPrefix("herdr.space=") } == false)
        #expect(home.loadState().herdrSpace == "sp-old")
    }

    @Test func aLiveAgentIsLeftWhereItIs() async throws {
        let home = tempHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        var state = AgentState()
        state.herdrSpace = "sp-old"
        try home.saveState(state)
        let hc = FakeHC()
        hc.terminals = [TerminalSummary(address: "t5", name: "kazami-agent", agent: "claude-code", cwd: home.url.path)]
        _ = try await HCClaudeRuntime(home: home, terminalName: "kazami-agent", hc: hc).ensureRunning()
        #expect(hc.spaces.isEmpty)
        #expect(hc.settled.isEmpty)
    }

    @Test func focusOpensOnlyRunningTerminals() async throws {
        let hc = FakeHC()
        hc.herdrAvailable = false
        hc.terminals = [TerminalSummary(address: "t7", name: "review")]
        let runtime = HCClaudeRuntime(home: AgentHome(url: URL(fileURLWithPath: "/h/kazami")), terminalName: "kazami-agent", hc: hc)
        try await runtime.focus("review")
        try await runtime.focus("t7")
        await #expect(throws: HCError.self) { try await runtime.focus("t8") }
        await #expect(throws: HCError.self) { try await runtime.focus("x'$(id)'") }
        #expect(hc.viewers == ["review", "t7"])
    }

    @Test func textReachesTheAgentOnlyWhileClaudeRuns() {
        let working = AgentStatus(state: "idle")
        #expect(Delivery.reachesAgent(status: working, exited: false))
        #expect(!Delivery.reachesAgent(status: nil, exited: false))
        #expect(!Delivery.reachesAgent(status: working, exited: true))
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
        let address = try await HCClaudeRuntime(home: home, terminalName: "kazami-agent", hc: hc, launchPath: claudePath).ensureRunning()
        #expect(address == "t99")
        let path = home.url.standardizedFileURL.path
        let id = try #require(home.loadState().sessionID)
        #expect(hc.launched == [["run", "--bg", "--json", "--no-parent", "--keep", "--name", "kazami-agent",
                                 "--label", "kazami.home=\(path)", "--cwd", path, "--", "/usr/bin/env", "PATH=\(claudeFolder)", "claude", "--session-id", id]])
    }

    @Test func withoutClaudeNothingStartsAndTheErrorNamesIt() async throws {
        let home = tempHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        let hc = FakeHC()
        await #expect(throws: RuntimeError.commandNotFound("claude")) {
            try await HCClaudeRuntime(home: home, terminalName: "kazami-agent", hc: hc, launchPath: { "/nowhere" }).ensureRunning()
        }
        #expect(hc.launched.isEmpty && home.loadState().sessionID == nil)
    }

    @Test func anAgentThatHasNotReportedYetIsReused() async throws {
        let hc = FakeHC()
        hc.terminals = [TerminalSummary(address: "t5", name: "kazami-agent", agent: "env", cwd: "/h/kazami")]
        #expect(try await HCClaudeRuntime(home: AgentHome(url: URL(fileURLWithPath: "/h/kazami")), terminalName: "kazami-agent", hc: hc).ensureRunning() == "t5")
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
