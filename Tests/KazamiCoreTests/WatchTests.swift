import Foundation
import Testing
@testable import KazamiCore

/// A home whose bin/kazami-watch talks to a fake hc, which writes down each call.
private struct Rig {
    let home: AgentHome
    let bin: URL
    static let own = ["address": "w1", "labels": ["kazami.home": "x"], "state": "live"] as [String: Any]

    init(claudeMD: String? = nil) throws {
        // Why not resolvingSymlinksInPath: it leaves out /private, which the script's own path has.
        let folder = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(folder) }
        home = AgentHome(url: URL(fileURLWithPath: String(cString: folder)).appendingPathComponent("kazami-watch-\(UUID().uuidString)"))
        bin = home.url.appendingPathComponent("fake")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try claudeMD?.write(to: home.url.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        try home.ensure()
        let hc = bin.appendingPathComponent("hc")
        try "#!/bin/sh\nd=$(dirname \"$0\")\nprintf '%s\\n' \"$*\" >> $d/calls\ncase $1 in ls) cat $d/ls;; get) cat $d/get-$2 2>/dev/null || cat $d/get;; run) echo '{\"address\":\"n1\"}';; esac\n"
            .write(to: hc, atomically: true, encoding: .utf8)
        let claude = bin.appendingPathComponent("claude")
        try "#!/bin/sh\n".write(to: claude, atomically: true, encoding: .utf8)
        for file in [hc, claude] { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path) }
        try json(Self.own, "get")
        try terminals([])
    }

    func done() { try? FileManager.default.removeItem(at: home.url) }

    func json(_ value: Any, _ name: String) throws {
        try JSONSerialization.data(withJSONObject: value).write(to: bin.appendingPathComponent(name))
    }

    func terminals(_ list: [[String: Any]]) throws { try json(["terminals": list], "ls") }

    /// Shows the watches' child in `hc ls`, whose status is one word, or null for a shell.
    func child(_ state: String = "live", agent: Bool = true, made: String = "2026-12-22T10:00:00") throws {
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        try json(["address": "c1", "created_ms": Int(try #require(local.date(from: made)).timeIntervalSince1970 * 1000)], "get-c1")
        try terminals([["address": "c1", "name": "kazami-patrol-watches", "cwd": home.url.path, "state": state, "status": agent ? "done" as Any : NSNull()],
                       ["address": "c2", "name": "kazami-patrol-watches", "cwd": "/elsewhere", "state": state]])
    }

    func calls() -> [String] {
        ((try? String(contentsOf: bin.appendingPathComponent("calls"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    /// The hc calls that change something since the last time this was asked.
    func changes() -> [String] {
        defer { try? FileManager.default.removeItem(at: bin.appendingPathComponent("calls")) }
        return calls().filter { !$0.hasPrefix("ls") && !$0.hasPrefix("get") }
    }

    /// Starts the script itself, as the agents do, so that its first line and its mode count.
    @discardableResult
    func run(_ args: [String], stdin: String = "", at time: String = "2026-12-23T10:00:00", script: String = Templates.watchScriptPath) throws -> (out: String, status: Int32) {
        let p = Process()
        p.executableURL = home.url.appendingPathComponent(script)
        p.arguments = args
        p.environment = ["PATH": "\(bin.path):/usr/bin:/bin", "HC_TERMINAL_ID": "w1", "KAZAMI_PATROL_NOW": time, "HOME": home.url.path]
        let input = Pipe(), output = Pipe()
        p.standardInput = input
        p.standardOutput = output
        p.standardError = FileHandle.nullDevice
        try p.run()
        input.fileHandleForWriting.write(Data(stdin.utf8))
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (String(decoding: data, as: UTF8.self), p.terminationStatus)
    }

    func file(_ id: String) -> URL { home.url.appendingPathComponent("watches/\(id).md") }
    func text(_ id: String) throws -> String { try String(contentsOf: file(id), encoding: .utf8) }

    /// Adds a watch and writes its tools, as the agent does, without turning it on.
    func add(_ kind: String, schedule: String = "weekdays every 15m 09:00-19:00") throws {
        #expect(try run(["add", kind, "--schedule", schedule]).status == 0)
        try text(kind).replacingOccurrences(of: WatchCatalog.toolsUnset, with: "- 検索の道具").write(to: file(kind), atomically: true, encoding: .utf8)
    }

    func turnedOn(_ kind: String = "slack", schedule: String = "weekdays every 15m 09:00-19:00") throws {
        try add(kind, schedule: schedule)
        #expect(try run(["on", kind]).status == 0)
        _ = changes()
    }

    /// Starts a run and gives its number and instructions.
    func start(_ id: String = "slack", at time: String = "2026-12-23T10:00:00") throws -> (run: String, text: String) {
        let text = try run(["task", id], at: time).out
        return (String(try #require(text.firstMatch(of: #/--run (\w+)/#)?.1)), text)
    }

    func bubbles() -> [PatrolFinding] { PatrolStore(home: home).findings(since: .distantPast) }
}

private let found = "急ぐのは1件。\nA さんが相談のチャンネルで日程の返事を求めている https://example.com/1\nキー: https://example.com/1\nやること: 下書き"

@Suite struct WatchFilesTests {
    @Test func aNewHomeGetsTheRulesAndNoWatch() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.home.ensure()
        let claudeMD = try String(contentsOf: rig.home.url.appendingPathComponent("CLAUDE.md"), encoding: .utf8)
        #expect(claudeMD.components(separatedBy: Templates.watchRules).count == 2)
        #expect(try String(contentsOf: rig.home.url.appendingPathComponent("WATCHES.md"), encoding: .utf8) == Templates.watchRun)
        #expect(!FileManager.default.fileExists(atPath: rig.home.url.appendingPathComponent("watches").path))
        #expect(rig.home.offersWatches)
        #expect(try rig.run(["list"]).out == "見張りは無い\n")
    }

    @Test(arguments: ["## 常駐の子\n- 自分の決まり", "## 見張り\nしない"])
    func aHomeWithItsOwnRulesGetsNeitherRulesNorOffer(own: String) throws {
        let rig = try Rig(claudeMD: "# Kazami\n\n@soul.md\n\n\(own)\n")
        defer { rig.done() }
        #expect(try !String(contentsOf: rig.home.url.appendingPathComponent("CLAUDE.md"), encoding: .utf8).contains("bin/kazami-watch"))
        #expect(!rig.home.offersWatches)
        #expect(try !rig.run(["task", "briefing"], script: Templates.patrolScriptPath).out.contains("見張りを入れて"))
        try rig.run(["ensure"])
        #expect(rig.changes().isEmpty)
    }

    @Test func theBriefingMentionsTheWatchesWithoutAsking() throws {
        let rig = try Rig()
        defer { rig.done() }
        #expect(try rig.run(["task", "briefing"], script: Templates.patrolScriptPath).out.contains("『見張りを入れて』と言えば入れられる"))
    }

    @Test func aHomeWithAWatchIsNotOfferedOne() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.add("github")
        #expect(!rig.home.offersWatches)
    }

    @Test func theOfferIsShownAsANoteOfKazamis() {
        let shown = TranscriptDecoder.userMessages(WatchOffer.prompt(user: "A"), id: "1", timestamp: nil)
        #expect(shown.map(\.speaker) == [.note] && shown.map(\.text) == [WatchOffer.note])
        #expect(Templates.watchRun.contains(WatchOffer.marker))
    }

    @Test func theTemplatesHoldForAnyone() {
        #expect(WatchCatalog.all.map(\.id) == ["slack", "mail", "github", "custom"])
        for t in WatchCatalog.all {
            #expect(t.steps.contains(WatchCatalog.toolsUnset) && t.steps.contains("## 知らせないもの") && !t.steps.contains("mcp__"))
        }
    }
}

@Suite struct WatchCommandTests {
    private func mode(_ url: URL) throws -> Int {
        try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
    }

    @Test func otherAccountsCannotReadWhatIsKeptFromOutside() throws {
        let rig = try Rig()
        defer { rig.done() }
        #expect(try rig.run(["add", "slack"]).status == 0)
        #expect(try mode(rig.home.url.appendingPathComponent("watches")) == 0o700)
        try rig.home.appendPatrolLog("- one", path: "patrol-log/watches.md", title: "x")
        #expect(try mode(rig.home.url.appendingPathComponent("patrol-log")) == 0o700)
    }

    @Test func foldersOfAnOlderHomeAreClosedButNotWhatALinkLeadsTo() throws {
        let rig = try Rig()
        defer { rig.done() }
        let fm = FileManager.default, url = rig.home.url
        let outside = url.appendingPathComponent("outside")
        for folder in [url.appendingPathComponent("watches"), url.appendingPathComponent("patrol-log"), outside] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try fm.removeItem(at: url.appendingPathComponent("memory"))
        try fm.createSymbolicLink(at: url.appendingPathComponent("memory"), withDestinationURL: outside)
        let folders = [".kazami", "journal", "patrol-log", "watches"].map(url.appendingPathComponent)
        for folder in folders + [outside] { try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        try rig.home.ensure()
        for folder in folders { #expect(try mode(folder) == 0o700) }
        #expect(try mode(outside) == 0o755)
    }

    @Test func aWatchStartsNothingUntilItIsTurnedOn() throws {
        let rig = try Rig()
        defer { rig.done() }
        #expect(try rig.run(["add", "slack", "--id", "team-chat", "--title", "チームの\nチャット"]).status == 0)
        #expect(rig.changes().isEmpty)
        #expect(try rig.text("team-chat").hasPrefix("---\ntitle: チームの チャット\nschedule: weekdays every 15m 09:00-19:00\nenabled: false\n---\n"))
        #expect(try rig.run(["on", "team-chat"]).out.contains("「使うもの」がまだ書いていない"))
        #expect(rig.changes().isEmpty)
    }

    @Test func turningItOnStartsTheChildAndTriesTheWatch() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.add("slack")
        #expect(try rig.run(["on", "slack"]).status == 0)
        let calls = rig.changes()
        #expect(calls.count == 1)
        #expect(calls[0].hasPrefix("run --bg --json --keep --name kazami-patrol-watches --label kazami.patrol=\(rig.home.url.path) --cwd \(rig.home.url.path) -- /usr/bin/env PATH=\(rig.bin.path):"))
        #expect(calls[0].contains(#" claude --model sonnet --settings {"env": {"CLAUDE_CODE_SUBAGENT_MODEL": "opus"}} [kazami patrol]"#))
        #expect(calls[0].contains("手動: slack") && calls[0].contains("窓口のエージェントは w1"))
        #expect(try rig.text("slack").contains("enabled: true"))
    }

    @Test func theChildRunsOnSonnetUnlessItIsGivenAnotherModel() throws {
        let rig = try Rig()
        defer { rig.done() }
        try "#!/bin/sh\necho '2.1.300 (Claude Code)'\n".write(to: rig.bin.appendingPathComponent("claude"), atomically: false, encoding: .utf8)
        try rig.add("slack")
        #expect(try rig.run(["on", "slack"]).status == 0)
        #expect(rig.changes()[0].contains(#" claude --model sonnet --settings {"env": {"CLAUDE_CODE_SUBAGENT_MODEL": "opus"}} --autocompact 200000 [kazami patrol]"#))
        try #"{"agents":{"kazami-patrol-watches":{"model":"haiku"}}}"#.write(to: rig.home.url.appendingPathComponent("kazami.json"), atomically: true, encoding: .utf8)
        #expect(try rig.run(["restart"]).status == 0)
        #expect(rig.changes()[0].contains(#" claude --model haiku --settings {"env": {"CLAUDE_CODE_SUBAGENT_MODEL": "opus"}} --autocompact 200000 [kazami patrol]"#))
    }

    @Test func aChangeReachesTheChildThatIsThere() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn()
        try rig.child()
        #expect(try rig.run(["schedule", "slack", "daily", "every", "30m", "08:00-20:00"]).status == 0)
        #expect(rig.changes().map { $0.hasPrefix("send c1 [kazami patrol] 見張りの予約を見直す") && !$0.contains("手動") } == [true])
        #expect(try rig.text("slack").contains("schedule: daily every 30m 08:00-20:00") && rig.text("slack").contains("- 検索の道具"))
        #expect(try rig.run(["now", "slack"]).status == 0)
        #expect(rig.changes().map { $0.contains("手動: slack") && !$0.contains("かけ直し") } == [true])
        #expect(try rig.run(["schedule", "slack", "daily every 7m 08:00-20:00"]).status != 0)
        #expect(try rig.text("slack").contains("every 30m"))
        #expect(rig.changes().isEmpty)
    }

    @Test func theChildEndsWithTheLastWatchAndOnlyThisHomes() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn("slack")
        try rig.turnedOn("github")
        try rig.child()
        #expect(try rig.run(["off", "slack"]).status == 0)
        #expect(rig.changes().map { $0.hasPrefix("send c1") } == [true])
        #expect(try rig.run(["off", "github"]).status == 0)
        #expect(rig.changes() == ["kill c1", "rm c1"])
    }

    @Test func aNewConnectionNeedsANewChild() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn()
        try rig.child()
        #expect(try rig.run(["restart"]).status == 0)
        #expect(rig.changes().map { String($0.prefix(6)) } == ["kill c", "rm c1", "run --"])
    }

    @Test func aWatchThatIsRemovedLeavesNothingRunning() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn()
        try rig.run(["finding", "slack", "--run", rig.start().run], stdin: "HEARTBEAT_OK")
        try rig.child()
        #expect(try rig.run(["remove", "slack"]).status == 0)
        #expect(rig.changes() == ["kill c1", "rm c1"])
        #expect(!FileManager.default.fileExists(atPath: rig.file("slack").path))
        #expect(try !String(contentsOf: rig.home.url.appendingPathComponent(".kazami/watches/state.json"), encoding: .utf8).contains("slack"))
    }

    @Test func aFileDeletedByHandEndsTheChildAtTheNextStart() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn()
        try rig.child()
        try FileManager.default.removeItem(at: rig.file("slack"))
        let task = try rig.run(["task", "slack"])
        #expect(!FileManager.default.fileExists(atPath: rig.home.url.appendingPathComponent(".kazami/watches/next").path))
        #expect(task.status == 0 && task.out.contains("もう無い") && task.out.contains("HEARTBEAT_OK"))
        try rig.run(["ensure"])
        #expect(rig.changes() == ["kill c1", "rm c1"])
    }

    /// A child that has just been started has no status yet, and must not be taken for a shell.
    @Test func aChildThatIsStartingIsNotReplaced() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn()
        try rig.add("github")
        try rig.child(agent: false, made: "2026-12-23T09:59:30")
        #expect(try rig.run(["on", "github"]).out.contains("起動している途中"))
        #expect(rig.changes().isEmpty)
        try rig.child()
        #expect(try rig.run(["on", "github"]).status == 0)
        #expect(rig.changes().map { $0.contains("かけ直し") && $0.contains("手動: github") } == [true])
    }

    @Test func aWatchIsNotTurnedOnWhenClaudeIsMissing() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.add("slack")
        try "{\"agentCommand\": [\"no-such-claude\"]}".write(to: rig.home.url.appendingPathComponent("kazami.json"), atomically: true, encoding: .utf8)
        #expect(try rig.run(["on", "slack"]).out.contains("no-such-claude が見つからない"))
        #expect(try rig.text("slack").contains("enabled: false") && rig.changes().isEmpty)
    }

    @Test func aWatchThatCannotBeReadCanBeRemoved() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.add("slack")
        try "ただの文".write(to: rig.file("slack"), atomically: true, encoding: .utf8)
        #expect(try rig.run(["remove", "slack"]).status == 0)
        #expect(!FileManager.default.fileExists(atPath: rig.file("slack").path))
    }

    @Test(arguments: [["off", "slack"], ["schedule", "slack", "daily 09:00"], ["remove", "slack"]])
    func anotherTerminalChangesNothing(command: [String]) throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.add("slack")
        let before = try rig.text("slack")
        try rig.json(["address": "w1", "labels": ["other": "x"]], "get")
        #expect(try rig.run(command).status != 0)
        #expect(try rig.text("slack") == before)
    }

    /// Kazami reads the time the next run is due, and says so when it has passed.
    @Test func kazamiSeesThatTheRunsStopped() throws {
        let rig = try Rig()
        defer { rig.done() }
        let alive = PatrolAlive(home: rig.home)
        func stale(_ time: String, since: String = "2026-12-23T09:00:00") throws -> Bool {
            let local = DateFormatter()
            local.locale = Locale(identifier: "en_US_POSIX")
            local.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
            return alive.isWatchLate(now: try #require(local.date(from: time)), since: try #require(local.date(from: since)))
        }
        try rig.turnedOn()
        _ = try rig.start(at: "2026-12-23T10:00:00")
        #expect(try !stale("2026-12-23T10:55:00") && stale("2026-12-23T11:05:00") && !stale("2026-12-23T11:05:00", since: "2026-12-23T10:16:00"))
        try rig.run(["task", "slack"], at: "2026-12-25T18:50:00")
        #expect(try !stale("2026-12-28T09:30:00") && stale("2026-12-28T09:50:00"))
        try rig.run(["off", "slack"])
        #expect(try !stale("2026-12-29T12:00:00"))
    }

    @Test func aScheduleIsKeptOnOneLine() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn()
        #expect(try rig.run(["schedule", "slack", "daily\n09:00"]).status == 0)
        #expect(try rig.text("slack").contains("\nschedule: daily 09:00\n"))
    }

    @Test func onlyTheWindowAgentMayStartTheChild() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.add("slack")
        try rig.json(["address": "w1", "labels": ["other": "x"]], "get")
        #expect(try rig.run(["on", "slack"]).status != 0)
        #expect(rig.changes().isEmpty)
        #expect(try rig.text("slack").contains("enabled: false"))
    }

    @Test func theChildComesBackWithTheWindowAgent() throws {
        let rig = try Rig()
        defer { rig.done() }
        func ensure(at time: String = "2026-12-23T10:00:00") throws -> [String] {
            try rig.run(["ensure"], at: time, script: Templates.patrolScriptPath)
            return rig.changes().filter { $0.contains("kazami-patrol-watches") || $0.contains("c1") }
        }
        #expect(try ensure().isEmpty)
        try rig.turnedOn()
        let started = try ensure()
        #expect(started.count == 1 && started[0].hasPrefix("run --") && !started[0].contains("手動"))
        try rig.child("finished")
        #expect(try ensure().map { String($0.prefix(5)) } == ["rm c1", "run -"])
        try rig.child()
        #expect(try ensure().map { $0.hasPrefix("send c1") && $0.contains("かけ直し") && !$0.contains("手動") } == [true])
        try rig.child(agent: false)
        #expect(try ensure().map { String($0.prefix(6)) } == ["kill c", "rm c1", "run --"])
        try "".write(to: rig.home.url.appendingPathComponent(".kazami/patrol-off"), atomically: true, encoding: .utf8)
        try rig.terminals([])
        #expect(try ensure().isEmpty)
    }
}

/// The small decisions of bin/kazami-watch, called as functions in one Python process: Tests/python/kazami_watch.py.
@Suite struct WatchFunctionTests {
    @Test func theFunctionsOfTheScriptKazamiWrites() throws {
        let rig = try Rig()
        defer { rig.done() }
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../python/kazami_watch.py").standardizedFileURL
        let p = Process(), output = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = [tests.path, rig.home.url.appendingPathComponent("bin").path]
        p.environment = ["PATH": "/usr/bin:/bin", "HOME": rig.home.url.path]
        p.standardOutput = output
        p.standardError = output
        try p.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        // Why not the status alone: Python 3.9 also ends with 0 when it found no test.
        #expect(p.terminationStatus == 0 && text.contains(#/Ran [1-9]\d* tests?/#), "\(text)")
    }
}

@Suite struct WatchRunTests {
    @Test func whatIsFoundBecomesABubble() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn()
        let run = try rig.start().run
        #expect(try rig.run(["finding", "slack", "--run", run], stdin: found).status == 0)
        let again = try rig.run(["finding", "slack", "--run", run], stdin: found)
        #expect(again.status == 1 && again.out.hasPrefix("断った") && rig.bubbles().count == 1)
        let bubble = try #require(rig.bubbles().first)
        #expect(bubble.displayTitle == "Slack の見張り" && bubble.log == "patrol-log/watches.md" && bubble.action == "知らせた件への返事の下書きを作る。まだ外には出さない")
        #expect(!bubble.text.contains("キー") && bubble.text.hasSuffix("https://example.com/1") && bubble.fresh == true)
    }

    @Test func aRunAskedForByHandLooksAlsoOutsideTheHours() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn()
        #expect(try rig.run(["task", "slack", "手動"], at: "2026-12-26T10:00:00").out.contains("--run "))
    }

    @Test func theChildGetsItsJobsAndSaysThatItsToolsFail() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn()
        let jobs = try rig.run(["crons"])
        #expect(jobs.status == 0 && jobs.out.split(separator: "\n").count == 2 && jobs.out.contains(#""cron": "0,15,30,45 9-18 * * 1-5""#))
        #expect(try rig.run(["broken", "slack", "--run", rig.start().run], stdin: "ログインが切れている").status == 0)
        #expect(rig.bubbles().map(\.isNotice) == [true] && rig.bubbles()[0].text.contains("ログインが切れている"))
    }

    @Test(arguments: [("Slack の見張り", "patrol-log/watches.md", "Watch · Slack"), ("見張り", "patrol-log/watches.md", "Watch"), ("リポジトリ", "patrol-log/watches.md", "Watch · リポジトリ"),
                      ("朝のまとめ", "patrol-log/routines.md", "Routine · 朝のまとめ"), ("自己改善", "patrol-log/self.md", "Routine · Self-improvement"), (nil, nil, "Patrol · Waiting patrol")] as [(String?, String?, String)])
    func theHeadingSaysWhatFoundIt(title: String?, log: String?, heading: String) {
        let finding = PatrolFinding(id: "x", at: Date(), reasons: [], text: "t", title: title, logPath: log)
        #expect(finding.heading == heading)
    }

    @Test func theAgentIsToldThatARunMayStartLate() {
        for part in ["最大30分ほど", "ならその半分まで", "変えた時刻を伝えるときも、遅れることがある"] { #expect(Templates.watchRun.contains(part)) }
    }
}
