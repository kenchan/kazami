import Foundation
import Testing
@testable import KazamiCore

private func freshHome() throws -> AgentHome {
    let home = AgentHome(url: FileManager.default.temporaryDirectory.appendingPathComponent("kazami-hook-\(UUID().uuidString)"))
    try FileManager.default.createDirectory(at: home.url, withIntermediateDirectories: true)
    return home
}

private func settings(_ home: AgentHome) throws -> [String: Any] {
    try JSONSerialization.jsonObject(with: Data(contentsOf: home.claudeSettingsURL)) as! [String: Any]
}

private func sessionStartCommands(_ s: [String: Any]) -> [String] {
    let groups = (s["hooks"] as? [String: Any])?["SessionStart"] as? [[String: Any]] ?? []
    return groups.flatMap { ($0["hooks"] as? [[String: Any]] ?? []).compactMap { $0["command"] as? String } }
}

@Suite struct SessionHookTests {
    @Test func ensureInstallsTheHookOnce() throws {
        let home = try freshHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        try home.ensure()
        let commands = sessionStartCommands(try settings(home))
        #expect(commands == Templates.hookCommands)
        #expect(commands[0].contains(".kazami/sessions"))
        #expect(commands[1].contains("bin/kazami-patrol\" ensure"))
    }

    @Test func mergesIntoExistingSettingsWithoutLosingThem() throws {
        let home = try freshHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try FileManager.default.createDirectory(at: home.claudeSettingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"permissions":{"allow":["Bash(ls:*)"]},"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"echo hi"}]}],"Stop":[]}}"#.utf8)
            .write(to: home.claudeSettingsURL)
        try home.ensure()
        let s = try settings(home)
        #expect((s["permissions"] as? [String: Any])?["allow"] as? [String] == ["Bash(ls:*)"])
        #expect((s["hooks"] as? [String: Any])?["Stop"] != nil)
        #expect(sessionStartCommands(s).count == 3)
        #expect(sessionStartCommands(s).first == "echo hi")
    }

    @Test func replacesAnOlderKazamiHookInPlace() throws {
        let home = try freshHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try FileManager.default.createDirectory(at: home.claudeSettingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"echo keep"},{"type":"command","command":"cat > x # kazami-session-hook"}]}]}}"#.utf8)
            .write(to: home.claudeSettingsURL)
        try home.ensure()
        #expect(sessionStartCommands(try settings(home)) == ["echo keep"] + Templates.hookCommands)
    }

    @Test func refusesToOverwriteBrokenSettings() throws {
        let home = try freshHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try FileManager.default.createDirectory(at: home.claudeSettingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: home.claudeSettingsURL)
        #expect(throws: HomeError.unreadableSettings(home.claudeSettingsURL.path)) { try home.ensure() }
        #expect(try String(contentsOf: home.claudeSettingsURL, encoding: .utf8) == "{ not json")
    }

    @Test func hookCommandWritesItsInputToTheSessionFile() throws {
        let home = try freshHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", Templates.sessionHookCommand]
        p.environment = ["CLAUDE_PROJECT_DIR": home.url.path, "PATH": "/usr/bin:/bin", "HC_TERMINAL_ID": "t42"]
        let input = Pipe()
        p.standardInput = input
        try p.run()
        input.fileHandleForWriting.write(Data(#"{"session_id":"s-9","transcript_path":"/tmp/s-9.jsonl","source":"clear","hook_event_name":"SessionStart"}"#.utf8))
        try input.fileHandleForWriting.close()
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
        #expect(home.loadHookSession(terminal: "t42") == HookSession(sessionID: "s-9", transcriptPath: "/tmp/s-9.jsonl", source: "clear"))
        #expect(home.loadHookSession(terminal: "t43") == nil)
    }

    @Test func aChildInTheSameHomeDoesNotReplaceTheAgentsRecord() throws {
        let home = try freshHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        func runHook(terminal: String, session: String) throws {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", Templates.sessionHookCommand]
            p.environment = ["CLAUDE_PROJECT_DIR": home.url.path, "PATH": "/usr/bin:/bin", "HC_TERMINAL_ID": terminal]
            let input = Pipe()
            p.standardInput = input
            try p.run()
            input.fileHandleForWriting.write(Data(#"{"session_id":"\#(session)","transcript_path":"/tmp/\#(session).jsonl","source":"startup"}"#.utf8))
            try input.fileHandleForWriting.close()
            p.waitUntilExit()
        }
        try runHook(terminal: "t162", session: "agent")
        try runHook(terminal: "t16g", session: "child")
        #expect(home.loadHookSession(terminal: "t162")?.sessionID == "agent")
        #expect(home.loadHookSession(terminal: "t16g")?.sessionID == "child")
    }

    @Test func hookWritesNothingOutsideHC() throws {
        let home = try freshHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", Templates.sessionHookCommand]
        p.environment = ["CLAUDE_PROJECT_DIR": home.url.path, "PATH": "/usr/bin:/bin"]
        p.standardInput = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
        #expect(home.hookSessions().isEmpty)
    }

    @Test func agentCommandDrivesTheLaunch() throws {
        let home = try freshHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        #expect(home.loadConfig().agentCommand == ["claude"])
        var config = home.loadConfig()
        config.agentCommand = ["claude", "--model", "opus"]
        try home.saveConfig(config)
        try home.saveState(AgentState(sessionID: "s-1"))
        let runtime = HCClaudeRuntime(home: home, terminalName: "w", hc: NoHC(), transcriptExists: { _ in true })
        #expect(Array(runtime.launchArguments().suffix(5)) == ["claude", "--model", "opus", "--resume", "s-1"])
        #expect(try JSONDecoder().decode(AgentConfig.self, from: Data(#"{"agentCommand":[]}"#.utf8)).agentCommand == ["claude"])
    }

    @Test func resumeChecksTheHookTranscriptFirst() throws {
        let home = try freshHome()
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        let transcript = home.url.appendingPathComponent("t.jsonl")
        try Data().write(to: transcript)
        try FileManager.default.createDirectory(at: home.sessionsURL, withIntermediateDirectories: true)
        try Data(#"{"session_id":"s-2","transcript_path":"\#(transcript.path)"}"#.utf8).write(to: home.sessionFileURL(terminal: "t1"))
        try home.saveState(AgentState(sessionID: "s-2"))
        let runtime = HCClaudeRuntime(home: home, terminalName: "w", hc: NoHC())
        #expect(Array(runtime.launchArguments().suffix(2)) == ["--resume", "s-2"])
    }

    @Test func tailReportsAMissingTranscript() {
        let tail = TranscriptTail(url: URL(fileURLWithPath: "/nonexistent/x.jsonl"))
        #expect(tail.poll().isEmpty)
        #expect(tail.problem == .missing)
    }
}

private struct NoHC: HCCommands {
    func listTerminals() async throws -> [TerminalSummary] { [] }
    func launch(_ arguments: [String]) async throws -> String { "t1" }
    func detail(_ address: String) async throws -> TerminalDetail { throw HCError.notFound("hc") }
    func send(_ address: String, text: String) async throws {}
    func screen(_ terminal: String) async throws -> String { "" }
    func events(_ address: String) -> AsyncStream<HCEvent> { AsyncStream { $0.finish() } }
    func openViewer(_ address: String, spaceName: String, folder: String, commandFile: URL) async throws {}
}
