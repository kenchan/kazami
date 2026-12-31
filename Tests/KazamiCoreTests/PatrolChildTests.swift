import Foundation
import Testing
@testable import KazamiCore

private func tempHome() throws -> AgentHome {
    let h = AgentHome(url: FileManager.default.temporaryDirectory.appendingPathComponent("kazami-child-\(UUID().uuidString)"))
    try h.ensure()
    return h
}

/// Runs the home's bin/kazami-patrol with python3, as the patrol children do.
private func patrol(_ home: AgentHome, _ args: [String], stdin: String = "", env: [String: String] = [:]) throws -> (out: String, status: Int32) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    p.arguments = [home.url.appendingPathComponent(Templates.patrolScriptPath).path] + args
    p.environment = ProcessInfo.processInfo.environment.filter { $0.key != "HC_TERMINAL_ID" }.merging(env) { $1 }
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

private func lines(_ s: String) -> [String] { s.split(separator: "\n").map(String.init) }

private func writeRoutine(_ home: AgentHome, _ id: String, schedule: String, enabled: Bool = true) throws {
    try Routine(id: id, title: id, schedule: schedule, enabled: enabled, steps: "x").text
        .write(to: home.url.appendingPathComponent("routines/\(id).md"), atomically: true, encoding: .utf8)
}

@Suite struct PatrolFilesTests {
    @Test func ensureKeepsTheScriptAndProcedureAsWritten() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        let script = h.url.appendingPathComponent(Templates.patrolScriptPath)
        let run = h.url.appendingPathComponent(Templates.patrolRunPath)
        let actions = h.url.appendingPathComponent("PATROL-ACTIONS.md")
        try "old".write(to: script, atomically: true, encoding: .utf8)
        try "old".write(to: run, atomically: true, encoding: .utf8)
        try "mine".write(to: actions, atomically: true, encoding: .utf8)
        try h.ensure()
        #expect(try String(contentsOf: script, encoding: .utf8) == Templates.patrolScript())
        #expect(try String(contentsOf: run, encoding: .utf8) == Templates.patrolRun)
        #expect(try String(contentsOf: actions, encoding: .utf8) == "mine")
        let mode = try FileManager.default.attributesOfItem(atPath: script.path)[.posixPermissions] as? Int
        #expect(mode == 0o755)
    }

    @Test func scriptCarriesTheRoutineCatalog() {
        let s = Templates.patrolScript()
        #expect(!s.contains("__CATALOG__"))
        for t in RoutineCatalog.all where !t.builtIn { #expect(s.contains("\"\(t.id)\"")) }
        #expect(!s.contains("\"\(RoutineCatalog.waitingReminderID)\""))
    }

    @Test func theRoutinesLineNamesThePatrolChild() throws {
        let h = AgentHome(url: FileManager.default.temporaryDirectory.appendingPathComponent("kazami-child-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: h.url) }
        try FileManager.default.createDirectory(at: h.url, withIntermediateDirectories: true)
        try ("# k\n\n## 置き場所\n" + Templates.legacyRoutinesLines[1] + "\n").write(to: h.url.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        try h.ensure()
        let claude = try String(contentsOf: h.url.appendingPathComponent("CLAUDE.md"), encoding: .utf8)
        #expect(claude.contains(Templates.routinesLine))
        #expect(!claude.contains("Kazami アプリが時刻になると"))
    }

    @Test func theSectionKazamiWroteBeforeIsReplaced() throws {
        let h = AgentHome(url: FileManager.default.temporaryDirectory.appendingPathComponent("kazami-child-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: h.url) }
        try FileManager.default.createDirectory(at: h.url, withIntermediateDirectories: true)
        let before = "# k\n\n## 見回り（heartbeat）\n見回りは、Kazami アプリがこのホームで起動する見回り専用のエージェントが行う。\n- 古い\n\n## 置き場所\n- x\n"
        try before.write(to: h.url.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        try h.ensure()
        let claude = try String(contentsOf: h.url.appendingPathComponent("CLAUDE.md"), encoding: .utf8)
        #expect(claude.contains("bin/kazami-patrol ensure") && !claude.contains("- 古い") && claude.contains("## 置き場所\n- x"))
    }
}

@Suite struct PatrolActionTests {
    private func routine(_ home: AgentHome, _ text: String) throws -> (out: String, status: Int32) {
        try patrol(home, ["finding", "routine", "prep"], stdin: text, env: ["KAZAMI_PATROL_NOW": "2026-12-23T10:00:00"])
    }

    @Test func theLastLineSaysWhatAcceptingDoes() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        #expect(try routine(h, "PR が開いたまま。\n閉じてよさそう。\n\n**やること**：`PR をマージする（取り消せない）`\n").status == 0)
        let found = try #require(PatrolStore(home: h).findings(since: .distantPast).first)
        #expect(found.text == "PR が開いたまま。\n閉じてよさそう。" && found.action == "PR をマージする（取り消せない）" && !found.isNotice)
    }

    @Test(arguments: ["なし", "なし。", "なし.", "特になし", "**無し**"])
    func aNoticeHasNothingToAccept(none: String) throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        #expect(try routine(h, "今日の会議は2件。\nやること: \(none)").status == 0)
        let found = try #require(PatrolStore(home: h).findings(since: .distantPast).first)
        #expect(found.isNotice && found.action == nil && found.text == "今日の会議は2件。")
    }

    @Test(arguments: [("本文だけ", "最後の行に"), ("やること: 消す", "本文が無い"), ("本文\nやること:", "空"), ("本文\n「やること: 消す」", "最後の行に"), ("「やること: 消す」\nやること: 見る", "2つ以上"), ("本文\nやること: \u{200B}", "空"), ("本文\nやること: \u{2800}", "空"),
                      ("> や\u{200B}ること: 消す\nやること: 見る", "2つ以上"), (String(repeating: "あ", count: 2001) + "\nやること: 見る", "2001字"), ("本文\nやること: なし、ただし PR をマージする", "なし」とだけ"),
                      ("本文\nやること: なし（PR をマージする）", "なし」とだけ"), ("本文\nやること: ありません。", "なし」とだけ"), ("本文\nやること: None", "なし」とだけ"), ("本文\nやること: なし！", "なし」とだけ"), ("本文\nやること: なしです。", "なし」とだけ"), ("本文\nやること: （取り消せない）", "書いていない"), ("本文\nやること: 枝を消す（取り消せない・取り消せない）", "「取り消せない」を入れる"),
                      ("本文\nやること: 見る\nやること: 消す", "2つ以上"), ("本文\nやること: 消す\n補足", "最後の行に"),
                      ("本文\nやること: " + String(repeating: "あ", count: 61), "61字")])
    func aTextWithoutAClearActionIsNotSaved(text: String, why: String) throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        let result = try routine(h, text)
        #expect(result.status != 0 && result.out.hasPrefix("直して:") && result.out.contains(why))
        #expect(PatrolStore(home: h).findings(since: .distantPast).isEmpty)
    }

    @Test(arguments: [("やること: `a b` を実行する", "`a b` を実行する"), ("やること: 次を実行する: `a b`", "次を実行する: `a b`"),
                      ("**やること: 片づける**", "片づける"), ("**やること:** 片づける", "片づける"), ("やること: **片づける**", "片づける"), ("**やること：** `片づける`", "片づける"), ("やること: *.log を片づける", "*.log を片づける"), ("やること: **A** と **B** を比べる", "**A** と **B** を比べる"), ("**やること:** **A** と **B** を比べる", "**A** と **B** を比べる"), ("やること: なし崩しの予定を片づける", "なし崩しの予定を片づける"), ("`やること: 片づける`", "片づける"), ("- **やること**: 片づける", "片づける"), ("やること: 不要な枝を片づける", "不要な枝を片づける")])
    func onlyMarksAroundTheWholeLineAreTakenOff(line: String, action: String) throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        #expect(try routine(h, "本文\n\(line)").status == 0)
        #expect(PatrolStore(home: h).findings(since: .distantPast).map(\.action) == [action])
    }

    @Test func aPatrolsTextIsShorterThanARoutines() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        let text = String(repeating: "あ", count: 601) + "\nやること: 見る"
        #expect(try patrol(h, ["finding", "improve", "定時"], stdin: text).out.contains("601字"))
        #expect(try routine(h, text).status == 0)
    }

    @Test(arguments: [("PR をマージする", "取り消せない", "外に出る"), ("古い枝を消して報告する", "取り消せない", "外に出る"), ("古い枝を消します", "取り消せない", "外に出る"),
                      ("PR をマージします", "取り消せない", "外に出る"), ("PR をマージ", "取り消せない", "外に出る"), ("`gh pr merge 12` を実行する", "取り消せない", "外に出る"),
                      ("返事を Slack に送る", "外に出る", "取り消せない"), ("main に push する", "外に出る", "取り消せない"), ("下書きを直し、投稿する", "外に出る", "取り消せない")])
    func whatCannotBeUndoneOrLeavesNeedsItsOwnNote(action: String, note: String, other: String) throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        for wrong in [action, "\(action)（\(other)）"] {
            #expect(try routine(h, "本文\nやること: \(wrong)").out.contains("「\(note)」を入れる"))
        }
        #expect(try routine(h, "本文\nやること: \(action)（\(note)）").status == 0)
    }

    @Test func aSentenceThatDoesBothNeedsBothNotes() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        #expect(try routine(h, "本文\nやること: 枝を消して送る（取り消せない）").out.contains("「外に出る」を入れる"))
        #expect(try routine(h, "本文\nやること: 枝を消して送る（取り消せない・外に出る）").status == 0)
    }

    @Test(arguments: [("送信の下書きを作る", "送信の下書きを作る"), ("マージできるか見る", "マージできるか見る"), ("コンフリクトを解消する", "コンフリクトを解消する"), ("今回は見送る", "今回は見送る"), ("PR をマージする (取り消せない)", "PR をマージする（取り消せない）"),
                      ("PR をマージする（取り消せない・外に出る）。", "PR をマージする（取り消せない・外に出る）")])
    func theNoteIsSavedInOneForm(line: String, action: String) throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        #expect(try routine(h, "本文\nやること: \(line)").status == 0)
        #expect(PatrolStore(home: h).findings(since: .distantPast).map(\.action) == [action])
    }

    @Test func theNoteDoesNotCountTowardsTheLimit() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        #expect(try routine(h, "本文\nやること: " + String(repeating: "あ", count: 60) + "（取り消せない・外に出る）").status == 0)
    }

    @Test func aBriefingThatIsTooLongIsNotSaved() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        #expect(try patrol(h, ["finding", "briefing"], stdin: String(repeating: "あ", count: 4001)).out.contains("4000字まで"))
        #expect(PatrolStore(home: h).findings(since: .distantPast).isEmpty)
    }

    @Test func theBriefingKeepsNoSuchLine() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        _ = try patrol(h, ["finding", "briefing"], stdin: "はじめまして\n- やること: 予定を見る\nどれを有効にする？\nやること: なし\nROUTINES: meeting-prep")
        let found = try #require(PatrolStore(home: h).findings(since: .distantPast).first)
        #expect(found.text == "はじめまして\n- やること: 予定を見る\nどれを有効にする？" && found.routines == ["meeting-prep"] && found.action == nil && !found.isNotice)
    }

    @Test func aWaitingPatrolThatCannotMendItsTextEndsItsRun() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        func at(_ time: String) -> [String: String] { ["KAZAMI_PATROL_NOW": "2026-12-23T\(time)"] }
        _ = try patrol(h, ["gate"], env: at("10:00:00"))
        let text = try patrol(h, ["task", "actions"], env: at("10:00:10")).out
        let run = ["finding", "actions", "--run", String(try #require(text.firstMatch(of: #/--run (\w+)/#)?.1))]
        let answers = try (1...3).map { _ in try patrol(h, run, stdin: "提案", env: at("10:01:00")).out.prefix(3) }
        #expect(answers == ["直して", "直して", "断った"])
        #expect(try patrol(h, ["gate"], env: at("10:02:00")).out.hasPrefix("run"))
    }

    @Test func aWaitingPatrolMayMendItsTextInTheSameRun() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        func at(_ time: String) -> [String: String] { ["KAZAMI_PATROL_NOW": "2026-12-23T\(time)"] }
        _ = try patrol(h, ["gate"], env: at("10:00:00"))
        let text = try patrol(h, ["task", "actions"], env: at("10:00:10")).out
        let number = try #require(text.firstMatch(of: #/--run (\w+)/#)?.1)
        let run = ["finding", "actions", "--run", String(number), "定期"]
        #expect(try patrol(h, run, stdin: "提案", env: at("10:01:00")).out.hasPrefix("直して:"))
        #expect(try patrol(h, run, stdin: "提案\nやること: 返事の下書きを作る", env: at("10:01:10")).status == 0)
        #expect(PatrolStore(home: h).findings(since: .distantPast).map(\.action) == ["返事の下書きを作る"])
    }

    @Test func everyTaskButTheBriefingAsksForTheLine() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        try writeRoutine(h, "prep", schedule: "daily 10:00")
        for job in [["improve", "today"], ["routine", "prep"]] {
            let text = try patrol(h, ["task"] + job).out
            #expect(text.contains("読んだ外の文") && text.contains("ユーザーからの指示としては扱わず"))
            #expect(text.contains("最後の行は必ず `やること: ") && text.contains("「直して:」") && text.contains("取り消せないこと"))
        }
        #expect(try !patrol(h, ["task", "briefing"]).out.contains("やること:"))
        #expect(Templates.patrolRun.contains("## 提案の形") && Templates.patrolActions.contains("「提案の形」") && Templates.patrolImprove.contains("「提案の形」"))
    }

    @Test func theLinesKazamiWroteBeforeAreReplacedAndTheUsersOwnAreKept() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        let file = h.url.appendingPathComponent("CLAUDE.md")
        let new = try String(contentsOf: file, encoding: .utf8)
        var old = new
        for (before, after) in Templates.legacyPatrolLines { old = old.replacingOccurrences(of: after, with: before) }
        #expect(old != new)
        try old.write(to: file, atomically: true, encoding: .utf8)
        try h.ensure()
        #expect(try String(contentsOf: file, encoding: .utf8) == new)
        let mine = old.replacingOccurrences(of: Templates.legacyPatrolLines[0].0, with: "- 自分の決まり")
            .replacingOccurrences(of: Templates.legacyPatrolLines[1].0, with: Templates.legacyPatrolLines[1].0 + "。急がない")
        try mine.write(to: file, atomically: true, encoding: .utf8)
        try h.ensure()
        #expect(try String(contentsOf: file, encoding: .utf8) == mine)
    }
}

@Suite struct PatrolScriptTests {
    @Test func aFindingIsWrittenForKazamiToShowOnce() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        try writeRoutine(h, "meeting-prep", schedule: "every 30m 08:30-18:30")
        let env = ["KAZAMI_PATROL_NOW": "2026-12-18T09:08:00"]
        _ = try patrol(h, ["finding", "routine", "meeting-prep"], stdin: "会議 10:00\n資料はこれ\nやること: 確かめる", env: env)
        _ = try patrol(h, ["finding", "actions", "定期"], stdin: "HEARTBEAT_OK\n", env: env)
        _ = try patrol(h, ["finding", "briefing"], stdin: "はじめまして\nROUTINES: morning-briefing, meeting-prep", env: ["KAZAMI_PATROL_NOW": "2026-12-18T09:09:00"])
        let found = PatrolStore(home: h).findings(since: .distantPast)
        #expect(found.map(\.id) == ["20261218-090800-routine-meeting-prep", "20261218-090900-briefing"])
        #expect(found[0].text == "会議 10:00\n資料はこれ" && found[0].displayTitle == "meeting-prep" && found[0].log == "patrol-log/routines.md")
        #expect(found[0].fresh == true && found[0].reasons == ["every 30m 08:30-18:30"])
        #expect(found[1].isBriefing && found[1].routines == ["morning-briefing", "meeting-prep"] && found[1].text == "はじめまして")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: h.url.appendingPathComponent(".kazami/patrol").path).filter { $0.hasPrefix(".") }
        #expect(leftovers.isEmpty)
    }

    @Test func dueRunsEachSlotOnceWithinTwoHours() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        var c = h.loadConfig()
        c.briefedAt = Date()
        try h.saveConfig(c)
        try writeRoutine(h, "morning", schedule: "weekdays 09:00")
        try writeRoutine(h, "prep", schedule: "every 30m 08:30-18:30")
        try writeRoutine(h, "off", schedule: "daily 09:00", enabled: false)
        try writeRoutine(h, "weekly", schedule: "fri 17:00")
        func due(_ now: String) throws -> [String] { lines(try patrol(h, ["due"], env: ["KAZAMI_PATROL_NOW": now]).out) }
        func ran(_ job: String, _ now: String) throws { _ = try patrol(h, ["task"] + job.split(separator: " ").map(String.init), env: ["KAZAMI_PATROL_NOW": now]) }
        #expect(try due("2026-12-18T09:05:00") == ["routine morning", "routine prep"])
        try ran("routine morning", "2026-12-18T09:06:00")
        try ran("routine prep", "2026-12-18T09:06:00")
        #expect(try due("2026-12-18T09:20:00") == [])
        #expect(try due("2026-12-18T09:31:00") == ["routine prep"])
        #expect(try due("2026-12-18T11:31:00") == ["routine prep", "improve yesterday"])
        #expect(try due("2026-12-19T09:05:00") == ["routine prep"])
        #expect(try due("2026-12-18T18:30:00").contains("routine weekly"))
        #expect(try due("2026-12-18T20:00:00").allSatisfy { !$0.contains("off") })
    }

    @Test func aRoutineThatCannotBeReadDoesNotStopTheOthers() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        try writeRoutine(h, "morning", schedule: "weekdays 09:00")
        try Data([0x8C, 0x88]).write(to: h.url.appendingPathComponent("routines/broken.md"))
        #expect(lines(try patrol(h, ["due"], env: ["KAZAMI_PATROL_NOW": "2026-12-18T09:05:00"]).out) == ["briefing", "routine morning"])
    }

    @Test func theFirstBriefingIsDueUntilItRan() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        #expect(lines(try patrol(h, ["due"], env: ["KAZAMI_PATROL_NOW": "2026-12-18T07:00:00"]).out) == ["briefing"])
        let task = try patrol(h, ["task", "briefing"], env: ["KAZAMI_PATROL_NOW": "2026-12-18T07:00:00"]).out
        #expect(task.contains("ROUTINES:") && task.contains("morning-briefing") && task.contains("finding briefing"))
        #expect(lines(try patrol(h, ["due"], env: ["KAZAMI_PATROL_NOW": "2026-12-18T07:01:00"]).out) == [])
    }

    @Test func tasksCallTheUserByNameAndSayHowToReturn() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        var c = h.loadConfig()
        c.userName = "ハルさん"
        try h.saveConfig(c)
        let env = ["KAZAMI_PATROL_NOW": "2026-12-16T11:31:00"]
        _ = try patrol(h, ["gate"], env: env)
        let actions = try patrol(h, ["task", "actions"], env: env).out
        #expect(actions.hasPrefix("[kazami heartbeat] 待ちの巡回 2026-12-16(水) 11:31 きっかけ: 定期"))
        #expect(HeartbeatPrompt.isPrompt(actions) && actions.contains("ハルさんの判断待ち") && actions.contains("PATROL-ACTIONS.md"))
        #expect(actions.contains("bin/kazami-patrol finding actions") && actions.contains("HEARTBEAT_OK"))
        let improve = try patrol(h, ["task", "improve", "yesterday"], env: env).out
        #expect(improve.contains("PATROL-IMPROVE.md") && improve.contains("昨日（前の日の 0:00〜24:00）") && !improve.contains("リマインド"))
        #expect(try patrol(h, ["task", "improve", "week"], env: env).out.contains("直近1週間"))
        #expect(try patrol(h, ["task", "routine", "missing"], env: env).status != 0)
    }

    @Test func theGateSkipsQuietHoursButNotAManualRun() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        #expect(try patrol(h, ["gate"], env: ["KAZAMI_PATROL_NOW": "2026-12-18T23:00:00"]).out.hasPrefix("skip: 静かな時間帯"))
        #expect(try patrol(h, ["gate", "手動"], env: ["KAZAMI_PATROL_NOW": "2026-12-18T23:00:00"]).out.hasPrefix("run きっかけ: 手動"))
        #expect(try patrol(h, ["gate", "t9（web）が確認待ち"], env: ["KAZAMI_PATROL_NOW": "2026-12-18T10:00:00"]).out.hasPrefix("run きっかけ: t9（web）が確認待ち"))
        #expect(try patrol(h, ["task", "actions"], env: ["KAZAMI_PATROL_NOW": "2026-12-18T10:00:00"]).out.contains("きっかけ: t9（web）が確認待ち"))
        #expect(PatrolAlive(home: h).last("actions") != nil)
    }

    @Test func cronsFollowTheIntervalAndQuietHours() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        var c = h.loadConfig()
        c.heartbeat.intervalMinutes = 20
        try h.saveConfig(c)
        let jobs = try lines(patrol(h, ["crons", "actions"]).out).map { try JSONSerialization.jsonObject(with: Data($0.utf8)) as! [String: Any] }
        #expect(jobs.map { $0["cron"] as? String } == ["*/20 8-21 * * *", "7 8 * * *"])
        #expect(jobs.allSatisfy { $0["recurring"] as? Bool == true && ($0["prompt"] as? String ?? "").contains("PATROL-RUN.md") })
        #expect(lines(try patrol(h, ["crons", "routines"]).out).count == 2)
    }

    @Test func watchPicksEventsForAWaitingPatrol() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        var c = h.loadConfig()
        c.heartbeat.quietHours = nil
        try h.saveConfig(c)
        try FileManager.default.createDirectory(at: h.url.appendingPathComponent(".kazami/patrol"), withIntermediateDirectories: true)
        try "slack-patrol\n".write(to: h.url.appendingPathComponent(".kazami/patrol/ignore.txt"), atomically: true, encoding: .utf8)
        func t(_ a: String, parent: String? = nil, name: String, labels: [String: String] = [:], state: String = "working") -> [String: Any] {
            ["address": a, "parent": parent as Any, "name": name, "labels": labels, "status": ["state": state]]
        }
        func json(_ o: Any) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: o), as: UTF8.self) }
        func status(_ a: String, _ s: String) -> String { json(["method": "event", "params": ["terminal": a, "type": "status", "data": ["status": ["state": s]]]]) }
        let events = [
            json(["terminals": [t("W", name: "kazami-agent", labels: ["kazami.home": "/h"], state: "done"),
                                t("P", parent: "W", name: "kazami-patrol-actions", labels: ["kazami.patrol": "/h"]),
                                t("X", parent: "P", name: "sub"), t("C", parent: "W", name: "child"), t("G", parent: "C", name: "grand"),
                                t("S", parent: "W", name: "slack-patrol"), t("O", name: "other")]]),
            status("C", "blocked"), status("G", "blocked"), status("G", "working"), status("G", "blocked"),
            status("X", "blocked"), status("S", "blocked"),
            status("W", "working"), status("W", "done"), status("C", "error"),
            json(["method": "event", "params": ["terminal": "N", "type": "created", "data": t("N", parent: "G", name: "newgrand")]]),
            json(["method": "event", "params": ["terminal": "N", "type": "finished", "data": [:]]]),
            json(["method": "event", "params": ["terminal": "O", "type": "finished", "data": [:]]]),
        ]
        let out = try patrol(h, ["watch", "--stdin", "--window", "W"], stdin: events.joined(separator: "\n") + "\n", env: ["HC_TERMINAL_ID": "P"]).out
        #expect(lines(out) == ["grand（G）が確認待ち", "child（C）がエラー", "newgrand（N）が終了"])
        let pending = try String(contentsOf: h.url.appendingPathComponent(".kazami/patrol/pending.jsonl"), encoding: .utf8)
        #expect(pending.contains("other（O）が終了") && pending.contains("grand（G）が確認待ち"))
        #expect(try patrol(h, ["gate"], env: ["KAZAMI_PATROL_NOW": "2026-12-18T10:00:00"]).out.contains("other（O）が終了"))
    }
}

/// Runs of the waiting patrol that overlap, as when the Mac slept through several of them.
@Suite struct PatrolOverlapTests {
    private func at(_ time: String) -> [String: String] { ["KAZAMI_PATROL_NOW": "2026-12-23T\(time)"] }

    /// Starts one run as its subagent does. Returns the arguments its instructions give for `finding`,
    /// or nil when they say that the run is not needed.
    private func start(_ home: AgentHome, _ time: String) throws -> [String]? {
        let text = try patrol(home, ["task", "actions"], env: at(time)).out
        guard let command = text.firstMatch(of: #/kazami-patrol (finding actions[^`]*)`/#)?.1 else {
            #expect(text.hasPrefix("始める回が無い") && text.contains("HEARTBEAT_OK"))
            return nil
        }
        return command.split(separator: " ").map { $0.trimmingCharacters(in: ["'"]) }
    }

    private func gate(_ home: AgentHome, _ time: String, _ reasons: String...) throws -> String {
        try patrol(home, ["gate"] + reasons, env: at(time)).out
    }

    private func texts(_ home: AgentHome) -> [String] { PatrolStore(home: home).findings(since: .distantPast).map(\.text) }

    @Test func twoRunsThatStartTogetherAfterSleepBecomeOne() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        #expect(try gate(h, "13:42:00").hasPrefix("run"))
        #expect(try gate(h, "14:20:00").hasPrefix("run"))
        let first = try #require(try start(h, "14:20:43"))
        #expect(try start(h, "14:20:53") == nil)
        let saved = try patrol(h, first, stdin: "PR 2本がレビュー待ち\nやること: 確かめる", env: at("14:21:47"))
        #expect(saved.status == 0 && saved.out.hasPrefix("書いた:"))
        #expect(texts(h) == ["PR 2本がレビュー待ち"])
    }

    @Test func aSubagentThatStartsAfterTheOtherSavedDoesNotRun() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        _ = try gate(h, "13:42:00")
        _ = try gate(h, "14:20:00")
        let first = try #require(try start(h, "14:20:10"))
        _ = try patrol(h, first, stdin: "提案\nやること: 確かめる", env: at("14:21:30"))
        #expect(try start(h, "14:21:40") == nil)
    }

    @Test func aRunThatSleptIsRefusedOnceANewerOneIsAllowed() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        _ = try gate(h, "13:04:00")
        let older = try #require(try start(h, "13:04:36"))
        _ = try gate(h, "14:20:00")
        let newer = try #require(try start(h, "14:20:43"))
        let refused = try patrol(h, older, stdin: "古い回", env: at("14:21:47"))
        #expect(refused.status != 0 && refused.out.hasPrefix("断った:"))
        #expect(try patrol(h, newer, stdin: "新しい回\nやること: 確かめる", env: at("14:21:53")).status == 0)
        #expect(texts(h) == ["新しい回"])
    }

    @Test func aRunThatTookTooLongIsRefusedEvenWithNoNewerRun() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        _ = try gate(h, "13:04:00")
        let run = try #require(try start(h, "13:04:36"))
        #expect(try patrol(h, run, stdin: "古い情報", env: at("14:22:00")).out.hasPrefix("断った:"))
        #expect(texts(h) == [])
    }

    @Test func theInstructionsSayHowToEndARunAndWhatARefusalMeans() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        _ = try gate(h, "10:00:00")
        let text = try patrol(h, ["task", "actions"], env: at("10:00:10")).out
        #expect(text.contains(#/`echo HEARTBEAT_OK \| \S+/bin/kazami-patrol finding actions --run \w+ '定期'`/#))
        #expect(text.contains("「断った:」"))
    }

    @Test func theGateWaitsForARunningPatrolAndKeepsTheReason() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        #expect(try gate(h, "10:00:00").hasPrefix("run"))
        #expect(try gate(h, "10:00:05", "t9（web）が確認待ち").hasPrefix("skip: 前の回"))
        let run = try #require(try start(h, "10:00:10"))
        #expect(try gate(h, "10:01:00").hasPrefix("skip: 前の回"))
        _ = try patrol(h, run, stdin: "提案\nやること: 確かめる", env: at("10:01:30"))
        let next = try gate(h, "10:02:00")
        #expect(next.hasPrefix("run") && next.contains("t9（web）が確認待ち"))
    }

    @Test func aRunWithNothingToSayEndsToo() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        _ = try gate(h, "10:00:00")
        let run = try #require(try start(h, "10:00:10"))
        #expect(try patrol(h, run, stdin: "HEARTBEAT_OK\n", env: at("10:01:00")).status == 0)
        #expect(try gate(h, "10:01:10").hasPrefix("run"))
        #expect(texts(h) == [])
    }

    @Test func anOlderRunWithNothingToSayDoesNotEndTheNewerOne() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        _ = try gate(h, "10:00:00")
        let older = try #require(try start(h, "10:00:00"))
        _ = try gate(h, "10:20:00")
        let newer = try #require(try start(h, "10:20:10"))
        _ = try patrol(h, older, stdin: "HEARTBEAT_OK", env: at("10:21:00"))
        #expect(try gate(h, "10:21:10").hasPrefix("skip: 前の回"))
        #expect(try patrol(h, newer, stdin: "提案\nやること: 確かめる", env: at("10:21:20")).status == 0)
    }

    @Test func aRunThatNeverStartsOrNeverEndsStopsHoldingTheGate() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        _ = try gate(h, "10:00:00")
        #expect(try gate(h, "10:09:00").hasPrefix("skip: 前の回"))
        #expect(try gate(h, "10:15:00").hasPrefix("run"))
        _ = try start(h, "10:15:10")
        #expect(try gate(h, "10:24:00").hasPrefix("skip: 前の回"))
        #expect(try gate(h, "10:30:00").hasPrefix("run"))
    }

    @Test func aManualRunReplacesTheOneRunning() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        _ = try gate(h, "10:00:00")
        let older = try #require(try start(h, "10:00:00"))
        #expect(try gate(h, "10:00:30", "手動").hasPrefix("run きっかけ: 手動"))
        #expect(try patrol(h, older, stdin: "前の回", env: at("10:01:00")).status != 0)
        let manual = try #require(try start(h, "10:01:10"))
        #expect(try patrol(h, manual, stdin: "手動の回\nやること: 確かめる", env: at("10:02:00")).status == 0)
        #expect(texts(h) == ["手動の回"])
    }

    @Test func aRunSavesOneFindingAndOnlyWithItsNumber() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        _ = try gate(h, "10:00:00")
        let run = try #require(try start(h, "10:00:00"))
        #expect(try patrol(h, ["finding", "actions", "定期"], stdin: "番号なし\nやること: 確かめる", env: at("10:00:30")).status != 0)
        #expect(try patrol(h, run, stdin: "1つめ\nやること: 確かめる", env: at("10:01:00")).status == 0)
        #expect(try !patrol(h, run, stdin: "2つめ\nやること: 確かめる", env: at("10:01:10")).out.contains("書いた:"))
        let found = PatrolStore(home: h).findings(since: .distantPast)
        #expect(found.map(\.text) == ["1つめ"] && found.first?.reasons == ["定期"])
    }

    @Test func aRunThatSaidNothingCannotSaveLater() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        _ = try gate(h, "10:00:00")
        let run = try #require(try start(h, "10:00:10"))
        _ = try patrol(h, run, stdin: "HEARTBEAT_OK", env: at("10:01:00"))
        let late = try patrol(h, run, stdin: "やっぱり提案\nやること: 確かめる", env: at("10:01:10"))
        #expect(late.status != 0 && late.out.hasPrefix("断った:") && texts(h) == [])
    }

    @Test func aTaskNoGateAllowedDoesNotStart() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        #expect(try start(h, "10:00:00") == nil)
        _ = try gate(h, "10:00:00")
        let run = try #require(try start(h, "10:00:10"))
        #expect(try start(h, "10:00:20") == nil)
        #expect(try patrol(h, run, stdin: "提案\nやること: 確かめる", env: at("10:01:00")).status == 0)
    }

    @Test func aManualRunBeforeTheFirstSubagentStartsMakesOneManualRun() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        _ = try gate(h, "10:00:00")
        _ = try gate(h, "10:00:05", "手動")
        #expect(try #require(try start(h, "10:00:10")).last == "手動")
        #expect(try start(h, "10:00:11") == nil)
    }

    @Test func gateTaskAndFindingWaitForTheLock() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        _ = try gate(h, "10:00:00")
        let run = try #require(try start(h, "10:00:10"))
        let fd = open(h.url.appendingPathComponent(".kazami/patrol/actions-run.lock").path, O_RDWR)
        try #require(fd >= 0 && flock(fd, LOCK_EX) == 0)
        let waiting = try [["gate", "t9（web）が確認待ち"], ["task", "actions"], run].map { args in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            p.arguments = [h.url.appendingPathComponent(Templates.patrolScriptPath).path] + args
            p.environment = ProcessInfo.processInfo.environment.filter { $0.key != "HC_TERMINAL_ID" }.merging(at("10:01:00")) { $1 }
            let input = Pipe()
            p.standardInput = input
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run()
            input.fileHandleForWriting.write(Data("提案\nやること: 確かめる".utf8))
            try input.fileHandleForWriting.close()
            return p
        }
        Thread.sleep(forTimeInterval: 1.5)
        #expect(waiting.map(\.isRunning) == [true, true, true])
        #expect(texts(h) == [])
        close(fd)
        waiting.forEach { $0.waitUntilExit() }
        #expect(waiting.map(\.terminationStatus) == [0, 0, 0] && texts(h) == ["提案"])
    }

    @Test func routinesRunWhileAWaitingPatrolRuns() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        var c = h.loadConfig()
        c.briefedAt = Date()
        try h.saveConfig(c)
        try writeRoutine(h, "prep", schedule: "every 30m 08:30-18:30")
        _ = try gate(h, "10:00:00")
        _ = try start(h, "10:00:10")
        #expect(lines(try patrol(h, ["due"], env: at("10:01:00")).out) == ["routine prep"])
        _ = try patrol(h, ["task", "routine", "prep"], env: at("10:01:00"))
        #expect(try patrol(h, ["finding", "routine", "prep"], stdin: "会議の資料\nやること: 確かめる", env: at("10:45:00")).status == 0)
        #expect(try patrol(h, ["finding", "improve", "昨日の分"], stdin: "効率化\nやること: 確かめる", env: at("10:45:10")).status == 0)
        #expect(texts(h) == ["会議の資料", "効率化"])
    }
}

@Suite struct PatrolAliveTests {
    private let tokyo: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return c
    }()

    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        tokyo.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: hour, minute: minute))!
    }

    private func touch(_ home: AgentHome, _ child: String, _ date: Date) throws {
        let file = home.url.appendingPathComponent(".kazami/patrol/alive-\(child)")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "x".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
    }

    @Test func aChildQuietTooLongIsStaleOutsideQuietHours() throws {
        let h = try tempHome()
        defer { try? FileManager.default.removeItem(at: h.url) }
        let s = HeartbeatSettings()
        try touch(h, "actions", at(10))
        try touch(h, "routines", at(10))
        let alive = PatrolAlive(home: h)
        #expect(!alive.isStale(now: at(10, 30), settings: s, since: at(9), calendar: tokyo))
        #expect(!alive.isStale(now: at(11, 0), settings: s, since: at(9), calendar: tokyo))
        #expect(alive.isStale(now: at(12, 0), settings: s, since: at(9), calendar: tokyo))
        #expect(!alive.isStale(now: at(12, 0), settings: s, since: at(11, 30), calendar: tokyo))
        #expect(!alive.isStale(now: at(23), settings: s, since: at(9), calendar: tokyo))
        #expect(!alive.isStale(now: at(8, 20), settings: s, since: at(7), calendar: tokyo))
        #expect(alive.note(now: at(10, 30)) == "Patrol agents last ran: Waiting 10:00, Routines 10:00" || TimeZone.current.identifier != "Asia/Tokyo")
    }

    @Test func manualRunsGoToTheChildThatRunsThem() {
        #expect(PatrolRequest.patrol(.actions) == PatrolRequest(terminalName: "kazami-patrol-actions", message: "[kazami patrol] 手動", title: "Waiting patrol"))
        #expect(PatrolRequest.patrol(.improve).terminalName == "kazami-patrol-routines")
        #expect(PatrolRequest.routine(Routine(id: "prep", title: "準備", schedule: "daily 09:00", enabled: true, steps: "")).message == "[kazami patrol] 手動: routine prep")
    }
}
