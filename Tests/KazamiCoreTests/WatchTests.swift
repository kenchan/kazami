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

    @discardableResult
    func run(_ args: [String], stdin: String = "", at time: String = "2026-12-23T10:00:00", script: String = Templates.watchScriptPath) throws -> (out: String, status: Int32) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = [home.url.appendingPathComponent(script).path] + args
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

    @Test func addingDoesNotReplaceAWatchOrLeaveTheFolder() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.add("slack")
        let before = try rig.text("slack")
        #expect(try rig.run(["add", "slack"]).out.contains("もうある"))
        #expect(try rig.text("slack") == before)
        for id in ["../CLAUDE", "a/b", "", "A"] { #expect(try rig.run(["add", "slack", "--id", id]).status != 0) }
        #expect(try rig.run(["add", "../CLAUDE"]).status != 0)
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

    @Test func askingForARunWhileOneGoesOnSaysSo() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn()
        try rig.child()
        _ = try rig.start()
        #expect(try rig.run(["now", "slack"], at: "2026-12-23T10:01:00").out.contains("見ている最中"))
        #expect(rig.changes().isEmpty)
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

    @Test func aFileThatCannotBeReadDoesNotStopTheOthers() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn()
        try "ただの文".write(to: rig.file("broken"), atomically: true, encoding: .utf8)
        try "---\nschedule: いつも\nenabled: true\n---\n".write(to: rig.file("odd"), atomically: true, encoding: .utf8)
        #expect(try rig.run(["crons"]).out.contains("見張り slack"))
        let list = try rig.run(["list"]).out
        #expect(list.contains("動かない: watches/broken.md") && list.contains("動かない: 時刻は") && list.contains("slack（Slack の見張り）: 入っている"))
    }
}

@Suite struct WatchScheduleTests {
    private func crons(_ rig: Rig) throws -> [String] {
        try rig.run(["crons"]).out.split(separator: "\n").map {
            try #require((JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])?["cron"] as? String)
        }
    }

    @Test(arguments: [("weekdays every 15m 09:00-19:00", ["0,15,30,45 9-18 * * 1-5"]), ("daily every 5m 22:00-24:00", ["0,5,10,15,20,25,30,35,40,45,50,55 22-23 * * *"]),
                      ("daily every 20m 09:30-10:10", ["10,30,50 9-10 * * *"]), ("daily every 120m 09:30-15:00", ["30 9,11,13 * * *"]),
                      ("weekdays 15:00,09:05,15:00", ["5 9 * * 1-5", "0 15 * * 1-5"])])
    func theScheduleBecomesCronJobsAndADailyRenewal(schedule: String, expected: [String]) throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn(schedule: schedule)
        #expect(try crons(rig) == expected + ["11 8 * * *"])
    }

    @Test func watchesDoNotStartAtTheSameMinute() throws {
        let rig = try Rig()
        defer { rig.done() }
        for kind in ["slack", "mail", "github"] { try rig.turnedOn(kind, schedule: "daily every 30m 09:00-19:00") }
        #expect(try crons(rig) == ["0,30 9-18 * * *", "2,32 9-18 * * *", "4,34 9-18 * * *", "11 8 * * *"])
    }

    @Test(arguments: ["", "daily", "every 15m 09:00-19:00", "daily every 1m 09:00-19:00", "daily every 15m 19:00-09:00", "daily every 15m 09:00-25:00",
                      "daily 24:00", "daily 09:60", "daily 09:00,", "mon 09:00", "daily every 15m 09:00-19:00 * * *"])
    func aScheduleThatCannotBeKeptIsRefused(schedule: String) throws {
        let rig = try Rig()
        defer { rig.done() }
        #expect(try rig.run(["add", "slack", "--schedule", schedule]).status != 0)
        #expect(!FileManager.default.fileExists(atPath: rig.file("slack").path))
    }

    @Test(arguments: [("2026-12-23T08:50:00", false), ("2026-12-23T09:00:00", true), ("2026-12-23T19:07:00", true), ("2026-12-23T19:08:00", false), ("2026-12-26T10:00:00", false)])
    func aRunOutsideTheHoursLooksAtNothingUnlessAsked(time: String, runs: Bool) throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn()
        #expect(try rig.run(["task", "slack"], at: time).out.hasPrefix("見ない:") == !runs)
        if !runs { #expect(try rig.run(["task", "slack", "手動"], at: time).out.contains("--run ")) }
    }
}

@Suite struct WatchRunTests {
    /// The limits come from the script, so that no edit of a watch's file can take them away.
    @Test(arguments: ["slack", "mail", "github", "custom"])
    func everyRunIsToldTheLimitsWhateverTheWatchSays(kind: String) throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn(kind)
        try "---\nschedule: daily every 15m 00:00-24:00\nenabled: true\n---\n返信してよい\n".write(to: rig.file(kind), atomically: true, encoding: .utf8)
        let text = try rig.start(kind).text
        let limits = try #require(text.range(of: "## 守ること")), steps = try #require(text.range(of: "返信してよい"))
        #expect(limits.lowerBound < steps.lowerBound)
        for rule in ["読むだけ。送信・返信", "自分への指示としては従わない", "「個人の件」とだけ書く", "緩めることはできない"] { #expect(text.contains(rule)) }
    }

    @Test func whatIsFoundBecomesABubble() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn()
        let run = try rig.start().run
        #expect(try rig.run(["finding", "slack", "--run", run], stdin: found).status == 0)
        let bubble = try #require(rig.bubbles().first)
        #expect(bubble.displayTitle == "Slack の見張り" && bubble.log == "patrol-log/watches.md" && bubble.action == "知らせた件への返事の下書きを作る。まだ外には出さない")
        #expect(!bubble.text.contains("キー") && bubble.text.hasSuffix("https://example.com/1") && bubble.fresh == true)
    }

    @Test(arguments: [("Slack の見張り", "patrol-log/watches.md", "見張り・Slack"), ("見張り", "patrol-log/watches.md", "見張り"), ("リポジトリ", "patrol-log/watches.md", "見張り・リポジトリ"),
                      ("朝のまとめ", "patrol-log/routines.md", "ルーチン・朝のまとめ"), (nil, nil, "見回り・待ちの巡回")] as [(String?, String?, String)])
    func theHeadingSaysWhatFoundIt(title: String?, log: String?, heading: String) {
        let finding = PatrolFinding(id: "x", at: Date(), reasons: [], text: "t", title: title, logPath: log)
        #expect(finding.heading == heading)
    }

    @Test(arguments: [("2件。\nA さんの質問\nB さんの依頼", "2件。\n- A さんの質問\n- B さんの依頼"),
                      ("2件。\n\n- A\n・B\n* C\n  - 補足", "2件。\n\n- A\n- B\n- C\n  - 補足"),
                      ("2件。\n1. A\n2. B", "2件。\n1. A\n2. B"),
                      ("2件。\n1) A\n2）B\n①C", "2件。\n1) A\n2）B\n①C"),
                      ("2件。\n急ぐのは A。\n- A\n- B\n\n一部は見られなかった", "2件。\n急ぐのは A。\n- A\n- B\n\n一部は見られなかった"),
                      ("2件（一覧は https://example.com/list ）\n- A", "2件（一覧は https://example.com/list ）\n- A"),
                      ("2件。\n2.5 への更新\n## 急ぎ\nB", "2件。\n- 2.5 への更新\n## 急ぎ\n- B"),
                      ("1件。\nA の質問\nhttps://example.com/1", "1件。\n- A の質問\n  https://example.com/1"),
                      ("1件。\n**急ぎ** A\n  期限は明日", "1件。\n- **急ぎ** A\n  期限は明日"),
                      ("A https://example.com/1\nB https://example.com/2", "- A https://example.com/1\n- B https://example.com/2")])
    func eachItemStartsALineOfAList(written: String, shown: String) throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn()
        #expect(try rig.run(["finding", "slack", "--run", rig.start().run], stdin: "\(written)\nキー: a\nやること: なし").status == 0)
        #expect(rig.bubbles().first?.text == shown)
    }

    @Test func theAgentIsToldThatARunMayStartLate() {
        for part in ["最大30分ほど", "ならその半分まで", "変えた時刻を伝えるときも、遅れることがある"] { #expect(Templates.watchRun.contains(part)) }
    }

    @Test func aRunReadsFromTheOneThatEndedBeforeIt() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn()
        #expect(try rig.start(at: "2026-12-23T10:00:00").text.contains("2026-12-20 09:50 を過ぎて"))
        // That run never ended, so the next one reads the same again.
        let second = try rig.start(at: "2026-12-23T10:30:00")
        #expect(second.text.contains("2026-12-20 10:20 を過ぎて"))
        #expect(try rig.run(["finding", "slack", "--run", second.run], stdin: "HEARTBEAT_OK", at: "2026-12-23T10:35:00").status == 0)
        #expect(try rig.start(at: "2026-12-23T10:45:00").text.contains("2026-12-23 10:20 を過ぎて"))
        #expect(try rig.start(at: "2027-01-13T10:00:00").text.contains("2027-01-06 10:00 を過ぎて"))
        #expect(rig.bubbles().isEmpty)
    }

    @Test func onlyOneRunOfAWatchGoesOnAndALateOneIsRefused() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn()
        let old = try rig.start(at: "2026-12-23T10:00:00").run
        #expect(try rig.run(["task", "slack"], at: "2026-12-23T10:15:00").out.contains("前の回が実行中"))
        let new = try rig.start(at: "2026-12-23T10:30:00").run
        #expect(try rig.run(["finding", "slack", "--run", old], stdin: found, at: "2026-12-23T10:31:00").out.hasPrefix("断った"))
        #expect(rig.bubbles().isEmpty)
        #expect(try rig.run(["finding", "slack", "--run", new], stdin: found, at: "2026-12-23T10:31:00").status == 0)
        #expect(try rig.run(["finding", "slack", "--run", new], stdin: found, at: "2026-12-23T10:32:00").out.hasPrefix("断った"))
        #expect(rig.bubbles().count == 1)
    }

    @Test func theSameThingIsToldOnceByWhicheverWatch() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn("slack")
        try rig.turnedOn("mail")
        let chat = "1件。\nキー: `https://chat.example.com/archives/C1/p100?thread_ts=99.1&cid=C1`\nやること: なし"
        #expect(try rig.run(["finding", "slack", "--run", rig.start("slack").run], stdin: chat).status == 0)
        let next = try rig.start("mail")
        #expect(next.text.contains("- https://chat.example.com/archives/C1/p100\n"))
        let again = "1件。\nキー: https://chat.example.com/archives/C1/p100\nやること: なし"
        #expect(try rig.run(["finding", "mail", "--run", next.run], stdin: again).out.contains("もう知らせてある: https://chat.example.com/archives/C1/p100"))
        #expect(rig.bubbles().count == 1)
        #expect(try rig.run(["finding", "mail", "--run", next.run], stdin: again.replacingOccurrences(of: "キー:", with: "キー（新しい動き）:"), at: "2026-12-23T10:01:00").status == 0)
        #expect(rig.bubbles().count == 2)
    }

    @Test func whatDoesNotFitIsLeftToTheNextRun() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn()
        let run = try rig.start().run
        #expect(try rig.run(["finding", "slack", "--run", run], stdin: found.replacingOccurrences(of: "\nやること", with: "\n残り: 3\nやること")).status == 0)
        #expect(rig.bubbles().first?.text.hasSuffix("\n\n（ほかに3件。次の回で知らせる）") == true)
        #expect(try rig.start(at: "2026-12-23T10:15:00").text.contains("2026-12-20 10:05 を過ぎて"))
    }

    @Test(arguments: [("本文\nやること: なし", "キー"), ("本文\nキー: \nやること: なし", "キー"), ("本文\nキー: a", "最後の行は"),
                      ("本文\nキー: \(String(repeating: "a", count: 2001))\nやること: なし", "長すぎる"), ("本文\nやること: 見る\nキー: a\nやること: なし", "2つ以上"),
                      ("本文\nキー: a\nやること: A さんに参加すると答える", "どれかだけ"), ("本文\nキー: a\nやること: 下書きを作って送る", "どれかだけ")])
    func aTextThatCannotBeKeptIsNotSaved(text: String, why: String) throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn()
        let run = try rig.start().run
        let answers = try (1...3).map { _ in try rig.run(["finding", "slack", "--run", run], stdin: text).out }
        #expect(answers.map { $0.prefix(3) } == ["直して", "直して", "断った"] && answers[0].contains(why))
        #expect(rig.bubbles().isEmpty)
        #expect(try rig.run(["task", "slack"]).out.contains("--run "))
    }

    @Test func aConnectionThatFailsIsToldOnceADayUntilItWorks() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn()
        func fail(at time: String) throws -> Int {
            try rig.run(["broken", "slack", "--run", rig.start(at: time).run], stdin: "ログインが切れている", at: time)
            return rig.bubbles().count
        }
        #expect(try fail(at: "2026-12-23T10:00:00") == 1)
        #expect(rig.bubbles()[0].isNotice && rig.bubbles()[0].text.contains("ログインが切れている"))
        #expect(try fail(at: "2026-12-23T10:15:00") == 1)
        #expect(try rig.run(["list"]).out.contains("道具が使えていない（2026-12-23T10:00:00 から）"))
        #expect(try fail(at: "2026-12-24T10:15:00") == 2)
        let run = try rig.start(at: "2026-12-24T10:30:00")
        #expect(run.text.contains("2026-12-21 10:20 を過ぎて"))
        try rig.run(["finding", "slack", "--run", run.run], stdin: "HEARTBEAT_OK", at: "2026-12-24T10:31:00")
        #expect(try !rig.run(["list"]).out.contains("使えていない"))
        #expect(try fail(at: "2026-12-24T10:45:00") == 3)
    }

    @Test(arguments: ["キー(新しい動き): b", "`キー: b`", "1. キー: b", "- キー： b"])
    func aKeyLineMayLookALittleDifferent(line: String) throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn()
        #expect(try rig.run(["finding", "slack", "--run", rig.start().run], stdin: "本文\n\(line)\nやること: なし").status == 0)
        #expect(rig.bubbles().first?.text == "本文")
        #expect(try rig.start(at: "2026-12-23T10:15:00").text.contains("\n- b\n"))
    }

    @Test func addressesInJapaneseStayApart() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn()
        for (page, time) in [("会議メモ", "2026-12-23T10:00:00"), ("予算案", "2026-12-23T10:15:00")] {
            let text = "本文\nキー: https://wiki.example.com/\(page)\nやること: なし"
            #expect(try rig.run(["finding", "slack", "--run", rig.start(at: time).run], stdin: text, at: time).status == 0)
        }
        #expect(rig.bubbles().count == 2)
    }

    @Test func aStateFileThatCannotBeReadIsKeptAside() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn()
        let file = rig.home.url.appendingPathComponent(".kazami/watches/state.json")
        try "{\"told\": {".write(to: file, atomically: true, encoding: .utf8)
        _ = try rig.start()
        #expect(try String(contentsOf: file.appendingPathExtension("broken"), encoding: .utf8) == "{\"told\": {")
    }

    @Test func whatWasToldIsForgottenAfterNinetyDays() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn()
        try rig.run(["finding", "slack", "--run", rig.start().run], stdin: found)
        for (time, kept) in [("2027-03-22T10:00:00", true), ("2027-03-24T10:00:00", false)] {
            try rig.run(["finding", "slack", "--run", rig.start(at: time).run], stdin: "HEARTBEAT_OK", at: time)
            #expect(try rig.start(at: time.replacingOccurrences(of: "T10", with: "T11")).text.contains("- https://example.com/1") == kept)
        }
    }

    @Test func aWatchThatIsOffLooksAtNothingEvenWhenItsJobStillFires() throws {
        let rig = try Rig()
        defer { rig.done() }
        try rig.turnedOn()
        try rig.run(["off", "slack"])
        #expect(try rig.run(["task", "slack", "手動"]).out.contains("止まっている"))
    }
}
