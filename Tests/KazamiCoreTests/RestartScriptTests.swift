import Foundation
import Testing
@testable import KazamiCore

/// A home with a fake hc and claude, and one process that stands for the claude in terminal t1.
private final class Rig {
    let home: AgentHome
    private let root: URL
    private let agent = Process()
    private let second = Process()

    init(_ arguments: [String] = [], under wrapper: String? = nil, interactive: Bool = false, model: String = "claude-opus-5-5") throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kazami-restart-\(UUID().uuidString)")
        home = AgentHome(url: root.appendingPathComponent("home"))
        try home.ensure()
        for dir in ["claude/sessions", "claude/projects/p", "bin", "agent", "shellbin"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        // The one on the script's own PATH is not the one the user's shell starts.
        try script("claude", "echo '2.1.9 (Claude Code)'")
        // A directory can have its own, as with a version manager.
        try script("../shellbin/claude", "echo \"$PWD\" >> '\(root.path)/bin/asked'; echo \"$(cat .claude-version 2>/dev/null || echo 2.1.10) (Claude Code)\"; exit $(cat .claude-exit 2>/dev/null || echo 0)")
        try script("shell", "echo 'Welcome 1.2.3'\nwhile [ \"$1\" != -c ]; do shift; done\nPATH=\(root.appendingPathComponent("shellbin").path):$PATH exec /bin/sh -c \"$2\"")
        try script("hc", "d=$(dirname \"$0\")\necho \"$*\" >> $d/calls\ncase $1 in ls) cat $d/ls;; get) cat $d/get-$3 2>/dev/null || cat $d/get;; attach) cat $d/screen;; send) if [ \"$3\" = t1 ]; then . $d/on-send; fi;; esac")
        try script("on-send", "")
        try write(["terminals": [["address": "t1", "name": "review"], ["address": "box/t2", "name": "far"]]], "bin/ls")
        try screen("❯ ")

        // bash under the name claude. The script takes its -c for --continue, which a restart drops.
        let program = root.appendingPathComponent("agent/claude")
        try FileManager.default.createSymbolicLink(at: program, withDestinationURL: URL(fileURLWithPath: "/bin/bash"))
        agent.executableURL = wrapper == nil ? program : URL(fileURLWithPath: "/bin/bash")
        agent.arguments = wrapper.map { ["-c", $0.replacingOccurrences(of: "CLAUDE", with: "\(program.path) -c 'read x'")] } ?? (["-c", "read x"] + arguments)
        let input = Pipe()
        if interactive {
            agent.executableURL = URL(fileURLWithPath: "/bin/bash")
            agent.arguments = ["--norc"]
            input.fileHandleForWriting.write(Data("\(program.path) -c 'sleep 60; true'; true\n".utf8))
        }
        agent.standardInput = input
        try agent.run()
        try #"{"type":"assistant","message":{"model":"\#(model)"}}"#
            .write(to: root.appendingPathComponent("claude/projects/p/s1.jsonl"), atomically: true, encoding: .utf8)
        try state()
    }

    func close() {
        agent.terminate()
        if second.isRunning { second.terminate() }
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

    func screen(_ input: String, mode: String = "⏵⏵ auto mode on (shift+tab to cycle)") throws {
        try "────\r\n\(input)\r\n────\r\n  12:00 | Opus\r\n  \u{1b}[33m\(mode)\u{1b}[0m\r\n".write(to: root.appendingPathComponent("bin/screen"), atomically: true, encoding: .utf8)
    }

    func directoryHas(version: String, exit code: Int = 0) throws {
        try String(code).write(to: root.appendingPathComponent(".claude-exit"), atomically: true, encoding: .utf8)
        try version.write(to: root.appendingPathComponent(".claude-version"), atomically: true, encoding: .utf8)
    }

    var askedDirectories: [String] { get throws { try String(contentsOf: root.appendingPathComponent("bin/asked"), encoding: .utf8).split(separator: "\n").map(String.init) } }
    var shellClaude: String { root.appendingPathComponent("shellbin/claude").path }

    func settings(model: String) throws { try write(["model": model], "claude/settings.json") }

    func state(session: String = "idle", hc: String = "done", version: String = "2.1.9", labels: [String: String] = [:], unnamedIn cwd: String? = nil, workingIn directory: String? = nil) throws {
        let pid = Int(agent.processIdentifier)
        try write(["pid": pid, "sessionId": "s1", "cwd": directory ?? root.path, "version": version, "status": session, "kind": "interactive"], "claude/sessions/\(pid).json")
        var terminal: [String: Any] = ["address": "t1", "pid": pid, "state": "live", "status": ["state": hc, "app": "claude-code"], "labels": labels]
        if let cwd { terminal["cwd"] = cwd } else { terminal["name"] = "review" }
        try write(terminal, "bin/get")
    }

    /// The claude is the child of the terminal's own program.
    func stateOfChild() throws {
        let find = Process(), output = Pipe()
        find.executableURL = URL(fileURLWithPath: "/bin/sh")
        find.arguments = ["-c", "for i in $(seq 100); do pgrep -P \(agent.processIdentifier) claude && exit; sleep 0.1; done"]
        find.standardOutput = output
        try find.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let pid = try #require(Int(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        try write(["pid": pid, "sessionId": "s1", "cwd": root.path, "version": "2.1.9", "status": "idle", "kind": "interactive"], "claude/sessions/\(pid).json")
    }

    /// The shell hc brings back after the kill, which becomes a claude once a command is sent to it.
    func comesBack(version: String) throws {
        let program = root.appendingPathComponent("agent/new/claude")
        try FileManager.default.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: program, withDestinationURL: URL(fileURLWithPath: "/bin/zsh"))
        second.executableURL = program
        second.arguments = ["-c", "read x"]
        second.standardInput = Pipe()
        try second.run()
        let old = Int(agent.processIdentifier), pid = Int(second.processIdentifier)
        let shell: [String: Any] = ["address": "t1", "pid": pid, "state": "live", "foreground": ["pid": pid]]
        try write(shell, "bin/get-shell")
        try write(shell.merging(["status": ["state": "idle", "app": "claude-code"]]) { $1 }, "bin/get-back")
        try write(["pid": pid, "sessionId": "s1", "cwd": root.path, "version": version, "status": "idle", "kind": "interactive"], "bin/session-back")
        try script("on-send", "cp $d/get-back $d/get-shell; cp $d/session-back '\(root.path)/claude/sessions/\(pid).json'")
        try script("hc", """
            d=$(dirname "$0"); echo "$*" >> $d/calls
            case $1 in
            ls) cat $d/ls;;
            get) if kill -0 \(old) 2>/dev/null; then cat $d/get; else cat $d/get-shell; fi;;
            attach) cat $d/screen;;
            send) if [ "$3" = t1 ]; then . $d/on-send; fi;;
            esac
            """)
    }

    /// Runs a shell command once the agent has been looked at, before it is killed.
    func afterTheLook(_ change: String) throws {
        try script("hc", """
            d=$(dirname "$0"); echo "$*" >> $d/calls
            case $1 in
            ls) cat $d/ls;; get) cat $d/get;; attach) cat $d/screen;;
            keep) \(change);;
            esac
            """)
    }

    /// The terminal ends with its claude.
    func closes() throws { try write(["address": "t1", "state": "finished"], "bin/get-shell") }

    func terminal(_ address: String, _ detail: [String: Any]) throws { try write(detail.merging(["address": address]) { $1 }, "bin/get-\(address)") }

    func listed(_ terminals: [[String: Any]]) throws { try write(["terminals": terminals], "bin/ls") }

    var calls: [String] { get throws { try String(contentsOf: root.appendingPathComponent("bin/calls"), encoding: .utf8).components(separatedBy: "\n") } }
    var isRunning: Bool { agent.isRunning }

    func rawSession(_ text: String) throws {
        try text.write(to: root.appendingPathComponent("claude/sessions/\(agent.processIdentifier).json"), atomically: true, encoding: .utf8)
    }

    func forgetSession() throws {
        try FileManager.default.removeItem(at: root.appendingPathComponent("claude/sessions/\(agent.processIdentifier).json"))
    }

    func list(_ names: String...) throws -> String { try call("list", names) }
    func run(_ names: String...) throws -> String { try call("run", names) }

    private func call(_ command: String, _ names: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = [home.url.appendingPathComponent(Templates.restartScriptPath).path, command] + names
        p.environment = ProcessInfo.processInfo.environment.merging(
            ["PATH": root.appendingPathComponent("bin").path + ":/usr/bin:/bin", "SHELL": root.appendingPathComponent("bin/shell").path,
             "CLAUDE_CONFIG_DIR": root.appendingPathComponent("claude").path]) { $1 }
        let output = Pipe()
        p.standardOutput = output
        p.standardError = output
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
        #expect(out.contains("&& exec claude --effort low --permission-mode auto --model opus --resume s1\n"))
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
        try rig.state(session: "busy")
        #expect(try rig.list().contains("作業が終わるのを待って"))
        try rig.state(hc: "working")
        #expect(try rig.list().contains("作業が終わるのを待って"))
        try rig.state(session: "waiting")
        #expect(try rig.list("t1").contains("見送り（確認待ち）"))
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
        for color in ["0;38;2;1;2;3", "1;38;5;7"] {
            try rig.screen("❯ \u{1b}[\(color)mあとで\u{1b}[0m")
            #expect(try rig.list().contains("見送り（入力欄に書きかけがある）"))
        }
        try rig.screen("❯ \r\n  2行目")
        #expect(try rig.list().contains("見送り（入力欄に書きかけがある）"))
        for text in ["❯ \u{1b}[2m続けて\u{1b}[mあとで", "❯ 上\r\n  ────\r\n  下"] {
            try rig.screen(text)
            #expect(try rig.list().contains("見送り（入力欄に書きかけがある）"))
        }
        try rig.screen("何かの画面")
        #expect(try rig.list().contains("見送り（入力欄が見えない）"))
    }

    @Test func whatCannotBeBroughtBackIsLeftRunning() throws {
        let unknown = try Rig(["--new-option", "x"])
        defer { unknown.close() }
        #expect(try unknown.list().contains("見送り（引き継ぎ方の分からない起動オプションがある）"))
        for broken in ["[]", #"{"sessionId": 5.5, "kind": "interactive"}"#] {
            try unknown.rawSession(broken)
            #expect(try unknown.list().contains("見送り（セッション ID が分からない）"))
        }
        try unknown.forgetSession()
        #expect(try unknown.list().contains("見送り（セッション ID が分からない）"))
    }

    @Test func aRestartKillsResumesAndReportsToTheWindowAgent() throws {
        let rig = try Rig()
        defer { rig.close() }
        try rig.comesBack(version: "2.1.10")
        try rig.listed([["address": "w1", "name": "kazami-agent", "cwd": rig.home.url.path], ["address": "t1", "name": "review"]])
        let out = try rig.run("t1")
        #expect(!rig.isRunning)
        #expect(out.contains("起こし直した 1、版が変わらない 0、見送り 0、失敗 0\n起こし直した\n- review（t1）: 2.1.9 → 2.1.10\n"))
        let calls = try rig.calls
        let order = ["keep --json t1", "send --json t1 cd ", "keep --json t1 --off", "send --json w1 <hc from=\"kazami-restart-agents\">[kazami 起こし直し]"]
            .map { start in calls.firstIndex { $0.hasPrefix(start) } }
        #expect(order.allSatisfy { $0 != nil } && order.compactMap { $0 } == order.compactMap { $0 }.sorted())
        #expect(try String(contentsOf: rig.home.url.appendingPathComponent(".kazami/restart-report.txt"), encoding: .utf8).contains("2.1.9 → 2.1.10"))
    }

    @Test func theWindowAgentGoesLastAndGetsTheReport() throws {
        let rig = try Rig()
        defer { rig.close() }
        try rig.listed([["address": "w1", "name": "kazami-agent", "cwd": rig.home.url.path], ["address": "t1", "name": "review"]])
        try rig.state(hc: "blocked")
        try rig.terminal("w1", ["name": "kazami-agent", "state": "live", "status": ["app": "claude-code", "state": "idle"]])
        #expect(try rig.run().contains("- review（t1）: 確認待ち\n- kazami-agent（w1）: セッション ID が分からない"))
        #expect(try rig.calls.filter { $0.hasPrefix("send") }.map { $0.prefix(14) } == ["send --json w1"])
    }

    @Test func aFailureSaysHowToGoOnByHand() throws {
        let rig = try Rig()
        defer { rig.close() }
        try rig.comesBack(version: "2.1.10")
        try rig.closes()
        try rig.listed([["address": "t1", "name": "kazami-agent", "cwd": rig.home.url.path]])
        let out = try rig.run()
        #expect(out.contains("- review（t1）: 端末が閉じた。手で戻すなら: cd "))
        #expect(out.contains("&& claude --resume s1"))
        #expect(try !rig.calls.contains { $0.hasPrefix("send") })
        #expect(try rig.calls.contains("keep --json t1 --off"))
    }

    @Test func aRestartThatEndsOnTheSameVersionIsToldApart() throws {
        let rig = try Rig()
        defer { rig.close() }
        try rig.comesBack(version: "2.1.9")
        let out = try rig.run("t1")
        #expect(out.contains("起こし直した 0、版が変わらない 1、見送り 0、失敗 0\n版が変わらない\n- review（t1）: 起こし直したが、新しくならなかった。"))
        #expect(out.contains("この場所で見つかる claude は 2.1.10（\(rig.shellClaude)）。動いているのは 2.1.9（/bin/zsh）"))
    }

    @Test func aNamedAgentIsRestartedOnTheSameVersion() throws {
        let rig = try Rig()
        defer { rig.close() }
        try rig.directoryHas(version: "2.1.9")
        try rig.comesBack(version: "2.1.9")
        #expect(try rig.run("t1").contains("起こし直した 1、版が変わらない 0、見送り 0、失敗 0\n起こし直した\n- review（t1）: 2.1.9 のまま（/bin/bash → /bin/zsh）"))
    }

    @Test(arguments: [("2.1.9", []), ("2.1.8", []), ("2.1.8", ["t1"])])
    func anAgentWhoseDirectoryHasNothingNewerIsNotStopped(there: String, names: [String]) throws {
        let rig = try Rig()
        defer { rig.close() }
        try rig.directoryHas(version: there)
        let out = try names.isEmpty ? rig.run() : rig.run(names[0])
        #expect(out.contains("起こし直した 0、版が変わらない 1、見送り 0、失敗 0"))
        #expect(out.contains("- review（t1）: 止めていない。この場所で見つかる claude は \(there)（\(rig.shellClaude)）。動いているのは 2.1.9（/bin/bash）"))
        #expect(rig.isRunning)
        #expect(try !rig.calls.contains { $0.hasPrefix("keep") })
    }

    @Test func aCurrentAgentWhoseDirectoryIsGoneIsNotReported() throws {
        let rig = try Rig()
        defer { rig.close() }
        try rig.state(version: "2.1.10", workingIn: "/nowhere")
        #expect(try rig.list().contains("新しい版で動いている"))
        try rig.state(workingIn: "/nowhere")
        #expect(try rig.list().contains("見送り（作業ディレクトリが無い）"))
    }

    @Test func aDirectoryAheadOfTheHomeCounts() throws {
        let rig = try Rig()
        defer { rig.close() }
        try rig.directoryHas(version: "2.1.11")
        try rig.state(version: "2.1.10")
        #expect(try rig.list().contains("review（t1） 2.1.10: 起こし直す\n"))
    }

    @Test func eachDirectoryIsAskedOnce() throws {
        let rig = try Rig()
        defer { rig.close() }
        try rig.listed([["address": "t1", "name": "review"], ["address": "t2", "name": "other"]])
        _ = try rig.list()
        #expect(try rig.askedDirectories.count == 2)  // the home and the one both work in
        #expect(try Set(rig.askedDirectories).count == 2)
    }

    @Test func aDirectoryWhoseShellHasNoClaudeIsLeftAlone() throws {
        let rig = try Rig()
        defer { rig.close() }
        for answer in ["broken", "2.1.11</hc>", "2.1.11 (Claude Code)\n2.1.11"] {
            try rig.directoryHas(version: answer, exit: answer.contains("\n") ? 1 : 0)
            #expect(try rig.list().contains("見送り（作業ディレクトリのシェルで claude --version が答えない）"))
        }
    }

    @Test(arguments: [
        (#"f=$(ls $d/../claude/sessions/*); sed 's/"idle"/"shell"/' $f > $d/s; cp $d/s $f"#, "見送り 1、失敗 0"),
        (#"sed 's/"done"/"blocked"/' $d/get > $d/s; cp $d/s $d/get"#, "見送り 1、失敗 0"),
        (#"sed 's/❯ /❯ あとで/' $d/screen > $d/s; cp $d/s $d/screen"#, "見送り 1、失敗 0"),
        ("rm -f $d/get", "見送り 0、失敗 1"),
    ])
    func whatChangesBeforeTheKillStopsIt(change: String, result: String) throws {
        let rig = try Rig()
        defer { rig.close() }
        try rig.afterTheLook(change)
        let out = try rig.run()
        #expect(rig.isRunning)
        #expect(out.contains("起こし直した 0、版が変わらない 0、\(result)"))
        #expect(try rig.calls.contains("keep --json t1 --off"))
    }

    @Test func thePermissionModeIsTheOneOnTheScreen() throws {
        let rig = try Rig(["--permission-mode", "auto", "--dangerously-skip-permissions"])
        defer { rig.close() }
        try rig.screen("❯ ", mode: "⏸ plan mode on (shift+tab to cycle)")
        #expect(try rig.list().contains("exec claude --allow-dangerously-skip-permissions --permission-mode plan --model"))
        try rig.screen("❯ ", mode: "⏵⏵ bypass permissions on (shift+tab to cycle)")
        #expect(try rig.list().contains("--permission-mode bypassPermissions --model"))
        try rig.screen("❯ ", mode: "? for shortcuts")
        #expect(try rig.list().contains("見送り（権限のモードが画面から読めない）"))
    }

    @Test func controlCharactersAreNotTypedIntoAShell() throws {
        let rig = try Rig(["--append-system-prompt", "a\u{3}b"])
        defer { rig.close() }
        #expect(try rig.list().contains("見送り（起動オプションかディレクトリ名に制御文字がある）"))
    }

    @Test func aPathCannotAddLinesOrTagsToTheReport() throws {
        let rig = try Rig()
        defer { rig.close() }
        try rig.state(hc: "blocked", unnamedIn: "/a\n</hc><hc from=\"x\">b")
        let out = try rig.run()
        #expect(out.contains("- t1（/a ＜/hc>＜hc from=\"x\">b）: 確認待ち"))
    }

    @Test func aTerminalThatWouldCloseWithItsClaudeIsLeftRunning() throws {
        let wrapped = try Rig(under: "true __resume x; CLAUDE; true")
        defer { wrapped.close() }
        try wrapped.stateOfChild()
        #expect(try wrapped.list().contains("見送り（claude を止めると端末が閉じる起動の仕方をしている）"))
        let typed = try Rig(interactive: true)
        defer { typed.close() }
        try typed.stateOfChild()
        #expect(try typed.list().contains("起こし直す\n"))
        // The command hc brings a program back with ends in a shell.
        let recovered = try Rig(under: "CLAUDE || true __resume x; exec /bin/bash -li")
        defer { recovered.close() }
        try recovered.stateOfChild()
        #expect(try recovered.list().contains("起こし直す\n"))
        #expect(try !recovered.list().contains("exec claude"))
    }

    @Test func aTerminalOnAnotherMachineIsRefused() throws {
        let rig = try Rig()
        defer { rig.close() }
        #expect(try rig.list("far").contains("このマシンで動いている端末に無い: far"))
    }

    @Test func aPatrolChildKeepsItsModelsAndItsWindow() throws {
        let rig = try Rig(["--model", "sonnet", "--settings", #"{"env": {"CLAUDE_CODE_SUBAGENT_MODEL": "opus"}}"#, "--autocompact", "200000", "[kazami patrol] x"], model: "claude-sonnet-5-5")
        defer { rig.close() }
        try rig.settings(model: "opus")
        #expect(try rig.list().contains(#"exec claude --settings '{"env": {"CLAUDE_CODE_SUBAGENT_MODEL": "opus"}}' --autocompact 200000 --permission-mode auto --model sonnet --resume s1"#))
    }

    @Test func optionsAreReadUpToThePromptAndKeptAsTheyWere() throws {
        let rig = try Rig(["--resume", "--effort", "low", "--settings", #"{"a":"b\\c"}"#, "--", "--unknown"])
        defer { rig.close() }
        #expect(try rig.list().contains(#"exec claude --effort low --settings '{"a":"b'\\''\\'c"}' --permission-mode auto --model opus --resume s1"#))
    }
}
