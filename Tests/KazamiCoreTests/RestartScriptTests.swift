import Foundation
import Testing
@testable import KazamiCore

/// A home with a fake hc and claude, and one process that stands for the claude in terminal t1.
private final class Rig {
    let home: AgentHome
    private let root: URL
    private let agent = Process()

    init(_ arguments: [String] = [], model: String = "claude-opus-5-5") throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kazami-restart-\(UUID().uuidString)")
        home = AgentHome(url: root.appendingPathComponent("home"))
        try home.ensure()
        for dir in ["claude/sessions", "claude/projects/p", "bin", "agent", "shellbin"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        // The one on the script's own PATH is not the one the user's shell starts.
        try script("claude", "echo '2.1.9 (Claude Code)'")
        try script("../shellbin/claude", "echo '2.1.10 (Claude Code)'")
        try script("shell", "echo 'Welcome 1.2.3'\nwhile [ \"$1\" != -c ]; do shift; done\nPATH=\(root.appendingPathComponent("shellbin").path):$PATH exec /bin/sh -c \"$2\"")
        try script("hc", "d=$(dirname \"$0\")\ncase $1 in ls) cat $d/ls;; get) cat $d/get;; attach) cat $d/screen;; esac")
        try write(["terminals": [["address": "t1", "name": "review"], ["address": "box/t2", "name": "far"]]], "bin/ls")
        try screen("❯ ")

        // bash under the name claude. The script takes its -c for --continue, which a restart drops.
        let program = root.appendingPathComponent("agent/claude")
        try FileManager.default.createSymbolicLink(at: program, withDestinationURL: URL(fileURLWithPath: "/bin/bash"))
        agent.executableURL = program
        agent.arguments = ["-c", "read x"] + arguments
        agent.standardInput = Pipe()
        try agent.run()
        try #"{"type":"assistant","message":{"model":"\#(model)"}}"#
            .write(to: root.appendingPathComponent("claude/projects/p/s1.jsonl"), atomically: true, encoding: .utf8)
        try state()
    }

    func close() {
        agent.terminate()
        try? FileManager.default.removeItem(at: root)
    }

    private func script(_ name: String, _ body: String) throws {
        let file = root.appendingPathComponent("bin/\(name)")
        try "#!/bin/sh\n\(body)\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }

    private func write(_ value: Any, _ path: String) throws {
        try JSONSerialization.data(withJSONObject: value).write(to: root.appendingPathComponent(path))
    }

    func screen(_ input: String) throws {
        try "────\r\n\(input)\r\n────\r\n".write(to: root.appendingPathComponent("bin/screen"), atomically: true, encoding: .utf8)
    }

    func settings(model: String) throws { try write(["model": model], "claude/settings.json") }

    func state(session: String = "idle", hc: String = "done", version: String = "2.1.9", labels: [String: String] = [:]) throws {
        let pid = Int(agent.processIdentifier)
        try write(["pid": pid, "sessionId": "s1", "cwd": root.path, "version": version, "status": session, "kind": "interactive"], "claude/sessions/\(pid).json")
        try write(["address": "t1", "name": "review", "pid": pid, "state": "live", "status": ["state": hc, "app": "claude-code"], "labels": labels], "bin/get")
    }

    func forgetSession() throws {
        try FileManager.default.removeItem(at: root.appendingPathComponent("claude/sessions/\(agent.processIdentifier).json"))
    }

    func list(_ names: String...) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = [home.url.appendingPathComponent(Templates.restartScriptPath).path, "list"] + names
        p.environment = ProcessInfo.processInfo.environment.merging(
            ["PATH": root.appendingPathComponent("bin").path + ":/usr/bin:/bin", "SHELL": root.appendingPathComponent("bin/shell").path,
             "CLAUDE_CONFIG_DIR": root.appendingPathComponent("claude").path]) { $1 }
        let output = Pipe()
        p.standardOutput = output
        try p.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}

@Suite struct RestartScriptTests {
    @Test func theHomeGetsTheScriptAndTheRules() throws {
        let rig = try Rig()
        defer { rig.close() }
        let script = rig.home.url.appendingPathComponent(Templates.restartScriptPath)
        #expect(FileManager.default.isExecutableFile(atPath: script.path))
        #expect(try String(contentsOf: rig.home.url.appendingPathComponent("CLAUDE.md"), encoding: .utf8).contains("bin/kazami-restart start"))
    }

    @Test func anIdleAgentOnAnOlderVersionIsResumed() throws {
        let rig = try Rig(["--effort", "low", "--session-id", "s1", "read --verbose aloud"])
        defer { rig.close() }
        let out = try rig.list()
        #expect(out.contains("review（t1） 2.1.9: 起こし直す\n"))
        #expect(out.contains("&& exec claude --effort low --model opus --resume s1\n"))
        #expect(!out.contains("box/t2"))
        try rig.state(version: "2.1.10")
        #expect(try rig.list().contains("新しい版で動いている"))
        #expect(try rig.list("review").contains("起こし直す\n"))
    }

    @Test func theModelStaysOfTheSameKind() throws {
        let sonnet = try Rig(model: "claude-sonnet-5-5")
        defer { sonnet.close() }
        try sonnet.settings(model: "opus")
        #expect(try sonnet.list().contains("--model sonnet --resume"))
        let long = try Rig()
        defer { long.close() }
        try long.settings(model: "opus[1m]")
        #expect(try long.list().contains("--model 'opus[1m]' --resume"))
        let pinned = try Rig(["--model", "claude-opus-5-5"])
        defer { pinned.close() }
        #expect(try pinned.list().contains("--model claude-opus-5-5 --resume"))
    }

    @Test func workAndQuestionsAreNotCut() throws {
        let rig = try Rig()
        defer { rig.close() }
        try rig.state(session: "busy", hc: "working")
        #expect(try rig.list().contains("作業が終わるのを待って"))
        try rig.state(hc: "blocked")
        #expect(try rig.list("t1").contains("見送り（確認待ち）"))
        try rig.state(session: "shell", hc: "working")
        #expect(try rig.list().contains("見送り（背景の作業が動いている"))
        #expect(try rig.list("t1").contains("始め直して"))
        try rig.state(session: "shell", hc: "working", labels: ["kazami.patrol": "/h"])
        #expect(try rig.list().contains("起こし直す\n"))
    }

    @Test func aDraftIsKeptButASuggestionIsNotADraft() throws {
        let rig = try Rig()
        defer { rig.close() }
        try rig.screen("❯\u{a0}\u{1b}[38;2;1;2;3mあとで\u{1b}[0m")
        #expect(try rig.list().contains("見送り（入力欄に書きかけがある）"))
        try rig.screen("❯\u{a0}\u{1b}[7mは\u{1b}[0m\u{1b}[2mい、進めて\u{1b}[0m")
        #expect(try rig.list().contains("起こし直す\n"))
        try rig.screen("何かの画面")
        #expect(try rig.list().contains("見送り（入力欄が見えない）"))
    }

    @Test func whatCannotBeBroughtBackIsLeftRunning() throws {
        let unknown = try Rig(["--new-option", "x"])
        defer { unknown.close() }
        #expect(try unknown.list().contains("見送り（引き継ぎ方の分からない起動オプションがある）"))
        try unknown.forgetSession()
        #expect(try unknown.list().contains("見送り（セッション ID が分からない）"))
    }
}
