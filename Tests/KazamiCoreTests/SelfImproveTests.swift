import Foundation
import Testing
@testable import KazamiCore

/// A home with the loop on, a fake hc whose t2 is the child of the window agent t1, and t1's transcript.
private final class Rig {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("kazami-self-\(UUID().uuidString)")
    let home: AgentHome
    var transcript: URL { root.appendingPathComponent("project/window.jsonl") }

    init(on: Bool = true, since: String = "2026-03-02T09:00:00") throws {
        home = AgentHome(url: root.appendingPathComponent("home"))
        for dir in ["home", "project", "bin"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        try home.ensure()
        try configure(["enabled": on, "since": since])
        let hc = root.appendingPathComponent("bin/hc")
        try "#!/bin/sh\n[ \"$1\" = ls ] && [ -f '\(root.path)/bin/ls.json' ] && exec cat '\(root.path)/bin/ls.json'\necho '{\"parent\": \"t1\", \"name\": \"'${CHILD:-kazami-patrol-routines}'\"}'\n".write(to: hc, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hc.path)
        try write(["transcript_path": transcript.path], "home/.kazami/sessions/t1.json")
        try "".write(to: transcript, atomically: true, encoding: .utf8)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func configure(_ own: [String: Any], improve: [String] = []) throws {
        try write(["userName": "リード", "briefedAt": 1, "heartbeat": ["improve": ["times": improve], "self": own] as [String: Any]], "home/kazami.json")
    }

    func write(_ value: Any, _ path: String) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: value).write(to: file)
    }

    func text(_ path: String) -> String { (try? String(contentsOf: home.url.appendingPathComponent(path), encoding: .utf8)) ?? "" }
    func json(_ path: String) -> [String: Any] {
        ((try? JSONSerialization.jsonObject(with: Data(contentsOf: home.url.appendingPathComponent(path)))) as? [String: Any]) ?? [:]
    }
    var ledger: [[String: Any]] { json(".kazami/self/ledger.json")["entries"] as? [[String: Any]] ?? [] }
    var state: [String: Any] { json(".kazami/self/state.json") }
    var bubbles: [PatrolFinding] { PatrolStore(home: home).findings(since: .distantPast) }

    private static let utc: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'.000Z'"
        return f
    }()
    private static let local: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f
    }()

    func line(_ at: String, _ fields: [String: Any]) throws {
        let stamp = Self.utc.string(from: Self.local.date(from: at + ":00")!)
        let data = try JSONSerialization.data(withJSONObject: fields.merging(["timestamp": stamp]) { a, _ in a })
        let handle = try FileHandle(forWritingTo: transcript)
        handle.seekToEndOfFile()
        handle.write(data + Data("\n".utf8))
        try handle.close()
    }
    func user(_ at: String, _ text: String, _ more: [String: Any] = [:]) throws {
        try line(at, ["type": "user", "message": ["content": text]].merging(more) { _, b in b })
    }
    func agent(_ at: String, _ text: String) throws { try line(at, ["type": "assistant", "message": ["content": [["type": "text", "text": text]]]]) }
    func journal(_ day: String, _ lines: String...) throws {
        try (lines.joined(separator: "\n") + "\n").write(to: home.url.appendingPathComponent("journal/\(day).md"), atomically: true, encoding: .utf8)
    }

    @discardableResult
    func run(_ script: String, _ args: [String], at now: String, stdin: String = "", child: String? = nil, crashes: Bool = false) throws -> String {
        let errors = root.appendingPathComponent("stderr")
        try Data().write(to: errors)
        let p = Process(), input = Pipe(), output = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = [home.url.appendingPathComponent(script).path] + args
        p.environment = ["PATH": root.appendingPathComponent("bin").path + ":/usr/bin:/bin", "HC_TERMINAL_ID": "t2", "KAZAMI_PATROL_NOW": now + ":00", "HOME": root.path]
        if let zone = ProcessInfo.processInfo.environment["TZ"] { p.environment?["TZ"] = zone }
        p.standardInput = input
        p.standardOutput = output
        p.standardError = try FileHandle(forWritingTo: errors)
        if let child { p.environment?["CHILD"] = child }
        try p.run()
        input.fileHandleForWriting.write(Data(stdin.utf8))
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        // A crash of kazami-self looks like "nothing to do" to kazami-patrol.
        #expect(try String(contentsOf: errors, encoding: .utf8).contains("Traceback") == crashes)
        return String(decoding: data, as: UTF8.self)
    }
    func due(_ now: String, crashes: Bool = false) throws -> [String] { try run(Templates.patrolScriptPath, ["due"], at: now, crashes: crashes).split(separator: "\n").map(String.init) }

    /// Starts a run; its number, or nil when the script refused.
    func start(_ now: String, manual: Bool = false) throws -> String? {
        let out = try run(Templates.patrolScriptPath, ["task", "self"] + (manual ? ["手動"] : []), at: now)
        guard let r = out.range(of: "submit --run ") else { return nil }
        return String(out[r.upperBound...].prefix(8))
    }
    func submit(_ id: String, _ value: Any, at now: String) throws -> String {
        try run(Templates.selfScriptPath, ["submit", "--run", id], at: now, stdin: String(decoding: JSONSerialization.data(withJSONObject: value), as: UTF8.self))
    }
    func material(_ id: String) -> [String: Any] { json(".kazami/self/material-\(id).json") }
    func words(_ id: String) -> [String] { (material(id)["words"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String } }

    /// The characters of the rules every conversation reads, in a home as Kazami makes it.
    var alwaysRead: Int { ["CLAUDE.md", "soul.md", ".kazami/user.md", "memory/MEMORY.md"].map { text($0).unicodeScalars.count }.reduce(0, +) }

    func put(_ text: String, _ path: String) throws { try text.write(to: home.url.appendingPathComponent(path), atomically: true, encoding: .utf8) }

    /// Makes a proposal's edits the way the window agent is told to.
    func carryOut(_ number: Int) throws {
        let out = try run(Templates.selfScriptPath, ["edits", "\(number)"], at: "2026-03-02T14:00")
        let start = try #require(out.range(of: "\n[")).lowerBound
        let list = try #require(try JSONSerialization.jsonObject(with: Data(out[start...].utf8)) as? [[String: Any]])
        for e in list {
            let path = try #require(e["file"] as? String), old = try #require(e["old"] as? String), new = try #require(e["new"] as? String), now = text(path)
            if e["whole"] as? Bool == true {
                if new.isEmpty { try FileManager.default.removeItem(at: home.url.appendingPathComponent(path)) } else { try put(new, path) }
            } else if old.isEmpty {
                try put(now + new, path)
            } else {
                let found = try #require(now.range(of: old))
                try put(now.replacingCharacters(in: found, with: new), path)
            }
        }
    }

    /// Answers the newest bubble the way Kazami does.
    func answer(_ text: String) throws {
        var f = try #require(bubbles.last)
        f.answer = text
        try PatrolStore(home: home).save(f)
    }
}

@Suite struct SelfImproveUsageTests {
    private static let name = "kazami-patrol-actions"

    /// A waiting patrol's child that woke up twice, answered in two lines with the same usage, and started one subagent.
    private func rig(config: [String: Any] = [:]) throws -> Rig {
        let r = try Rig()
        try r.write(["userName": "リード", "briefedAt": 1, "heartbeat": ["improve": ["times": [String]()], "self": ["enabled": true, "since": "2026-03-02T09:00:00"] as [String: Any]] as [String: Any]]
            .merging(config) { $1 }, "home/kazami.json")
        let home = try #require(realpath(r.home.url.path, nil))
        defer { free(home) }
        try r.write(["terminals": [["address": "c1", "name": Self.name, "cwd": String(cString: home)], ["address": "c2", "name": Self.name, "cwd": "/elsewhere"]]], "bin/ls.json")
        try r.write(["transcript_path": r.root.path + "/project/child.jsonl"], "home/.kazami/sessions/c1.json")
        try r.write(["transcript_path": r.root.path + "/project/other.jsonl"], "home/.kazami/sessions/c2.json")
        let result = prompt("\(monday)T10:00", "a3").merging(["message": ["content": [["type": "tool_result", "content": "x"]]]]) { $1 }
        let summary = prompt("\(monday)T10:00", "a4").merging(["isCompactSummary": true]) { $1 }
        try save([prompt("2026-02-20T10:00", "a0"), reply("2026-02-20T10:00", "m0", "claude-opus-5-5", again: 9_990_000), result, summary, prompt("\(monday)T10:00", "a1"), reply("\(monday)T10:00", "m1", "claude-sonnet-5-5", again: 500_000),
                  reply("\(monday)T10:00", "m1", "claude-sonnet-5-5", again: 500_000), prompt("\(monday)T10:15", "a2"), reply("\(monday)T10:15", "m2", "claude-sonnet-5-5", again: 700_000)], r, "child")
        try save([reply("\(monday)T10:16", "s1", "claude-opus-5-5", again: 40_000)], r, "child/subagents/agent-1")
        try save([reply("\(monday)T10:16", "o1", "claude-opus-5-5", again: 8_880_000)], r, "other")
        for (n, (key, answer)) in [("actions", "今はいい"), ("actions", "やって"), ("actions", nil), ("routine-x", "今はいい"), ("self-1", "今はいい"), ("watch-x", nil)].enumerated() {
            var finding: [String: Any] = ["id": "20260302-10000\(n)-\(key)", "at": Self.zulu("\(monday)T10:20"), "kind": "actions", "reasons": ["定期"], "text": "x"]
            finding["answer"] = answer
            try r.write(finding, "home/.kazami/patrol/20260302-10000\(n)-\(key).json")
        }
        try r.user("\(monday)T10:30", "ABCってなに")
        return r
    }

    private static func zulu(_ at: String) -> String {
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return ISO8601DateFormatter().string(from: local.date(from: at)!)
    }

    private func save(_ lines: [[String: Any]], _ r: Rig, _ name: String) throws {
        let file = try r.root.appendingPathComponent("project/\(name).jsonl").creatingFolder()
        try lines.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
    }
    private func prompt(_ at: String, _ id: String) -> [String: Any] { ["type": "user", "uuid": id, "timestamp": Self.zulu(at), "message": ["content": "[kazami patrol] x"]] }
    private func reply(_ at: String, _ id: String, _ model: String, again: Int) -> [String: Any] {
        ["type": "assistant", "timestamp": Self.zulu(at), "message": ["id": id, "model": model, "usage": ["cache_read_input_tokens": again, "input_tokens": 10_000, "cache_creation_input_tokens": 20_000, "output_tokens": 1_000]] as [String: Any]]
    }
    private func setting(_ values: [String: Any], _ more: [String: Any] = [:]) -> [String: Any] {
        candidate(["title": "待ちの巡回の量が多い", "where": "setting", "evidence": [["id": "k1", "quote": "起きた 2回・サブエージェント"]], "edits": [Any](), "grows": "", "action": "",
                   "setting": ["agent": Self.name].merging(values) { $1 }].merging(more) { $1 })
    }

    @Test func theMaterialCountsWhatEachChildUsed() throws {
        let r = try rig()
        let id = try #require(try r.start("\(monday)T13:00"))
        let rows = try #require(r.material(id)["usage"] as? [[String: Any]])
        #expect(rows.count == 1)
        let row = try #require(rows.first?["text"] as? String)
        #expect(row.hasPrefix("\(Self.name)（待ちの巡回の係）: モデル sonnet・サブエージェントのモデル opus・上限 200000。03/02 10:00 から0.1日: 起きた 2回・サブエージェント 1回。"))
        #expect(row.contains("本体: 読み直し 120.0万・新しい入力 6.0万・出力 0.2万（claude-sonnet-5-5）。サブエージェント: 読み直し 4.0万・新しい入力 3.0万・出力 0.1万（claude-opus-5-5）"))
        #expect(row.hasSuffix("提案 3・断られた 1・返事なし 1"))
        #expect(r.text(".kazami/self/material-\(id).md").contains("- k1 " + row))
    }

    @Test func theRequestTellsAboutSettingsInAFewLines() throws {
        let r = try rig()
        let out = try r.run(Templates.patrolScriptPath, ["task", "self"], at: "\(monday)T13:00")
        #expect(out.contains("`where` は setting") && out.replacingOccurrences(of: r.root.path, with: "").count < 3300)
    }

    @Test func aSuggestionFromBeforeTheCountedTimeAndANoticeAreLeftOut() throws {
        let r = try rig()
        for (n, (at, notice)) in [("2026-03-01T10:00", false), ("\(monday)T10:20", true)].enumerated() {
            try r.write(["id": "20260301-10000\(n)-actions", "at": Self.zulu(at), "kind": "actions", "reasons": ["定期"], "text": "x", "notice": notice, "answer": "今はいい"], "home/.kazami/patrol/20260301-10000\(n)-actions.json")
        }
        let id = try #require(try r.start("\(monday)T13:00"))
        #expect(try #require((r.material(id)["usage"] as? [[String: Any]])?.first?["text"] as? String).hasSuffix("提案 3・断られた 1・返事なし 1"))
    }

    @Test func aChildThatWasStartedAgainIsCountedOverBothItsTranscripts() throws {
        let r = try rig()
        _ = try r.due("\(monday)T12:00")
        try save([reply("\(monday)T10:15", "m2", "claude-sonnet-5-5", again: 700_000), prompt("\(monday)T12:10", "a9"), reply("\(monday)T12:10", "m9", "claude-sonnet-5-5", again: 100_000)], r, "next")
        try r.write(["transcript_path": r.root.path + "/project/next.jsonl"], "home/.kazami/sessions/c1.json")
        let id = try #require(try r.start("\(monday)T13:00"))
        let row = try #require((r.material(id)["usage"] as? [[String: Any]])?.first?["text"] as? String)
        #expect(row.contains("起きた 3回") && row.contains("本体: 読み直し 130.0万"))
    }

    @Test(arguments: ["{", "[1]", #"{"kazami-patrol-actions": 3}"#])
    func aBrokenListOfTranscriptsDoesNotStopTheRun(text: String) throws {
        let r = try rig()
        try FileManager.default.createDirectory(at: r.home.url.appendingPathComponent(".kazami/self"), withIntermediateDirectories: true)
        try r.put(text, ".kazami/self/children.json")
        #expect(try r.due("\(monday)T13:00") == ["self"])
        let id = try #require(try r.start("\(monday)T13:00"))
        #expect((r.material(id)["usage"] as? [Any])?.count == 1)
    }

    @Test func aCountThatFailsLeavesTheRunWithoutNumbers() throws {
        let r = try rig()
        var odd = reply("\(monday)T10:40", "m7", "claude-sonnet-5-5", again: 1)
        odd["message"] = ["id": "m7", "usage": ["output_tokens": "many"]] as [String: Any]
        try save([odd], r, "child")
        let id = try #require(try r.start("\(monday)T13:00"))
        #expect((r.material(id)["usage"] as? [Any])?.isEmpty == true)
    }

    @Test func aHugeTranscriptIsCountedFromItsNewEndAndTheLineSaysSo() throws {
        let r = try rig()
        let file = r.root.appendingPathComponent("project/child.jsonl"), old = try Data(contentsOf: file)
        let handle = try FileHandle(forWritingTo: file)
        // A hole in the file: 300 MB to read, and none on the disk.
        try handle.truncate(atOffset: UInt64(old.count) + 300 << 20)
        try handle.seekToEnd()
        let last = try JSONSerialization.data(withJSONObject: reply("\(monday)T10:20", "m3", "claude-sonnet-5-5", again: 300_000))
        try handle.write(contentsOf: Data("\n".utf8) + last)
        try handle.close()
        let id = try #require(try r.start("\(monday)T13:00"))
        let text = r.text(".kazami/self/material-\(id).md")
        #expect(text.contains("一部は数えていない") && text.contains("本体: 読み直し 30.0万"))
    }

    @Test func aLineTooLongToReadIsLeftOutAndTheRestIsCounted() throws {
        let r = try rig()
        let handle = try FileHandle(forWritingTo: r.root.appendingPathComponent("project/child.jsonl"))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("\n".utf8) + Data(count: 17 << 20) + Data("\n".utf8))
        try handle.write(contentsOf: JSONSerialization.data(withJSONObject: reply("\(monday)T10:20", "m3", "claude-sonnet-5-5", again: 300_000)))
        try handle.close()
        let id = try #require(try r.start("\(monday)T13:00"))
        let text = r.text(".kazami/self/material-\(id).md")
        #expect(text.contains("一部は数えていない") && text.contains("本体: 読み直し 150.0万"))
    }

    @Test func aHomeWhoseChildrenAreNotSeenHasNoUsage() throws {
        let r = try Rig()
        try r.user("\(monday)T10:00", "ABCってなに")
        let id = try #require(try r.start("\(monday)T13:00"))
        #expect((r.material(id)["usage"] as? [Any])?.isEmpty == true)
        #expect(!r.text(".kazami/self/material-\(id).md").contains("係ごとの設定と使った量"))
    }

    @Test func aCheaperSettingIsProposedWithTheCautionAndChangesNothing() throws {
        let r = try rig()
        let before = r.text("kazami.json")
        let id = try #require(try r.start("\(monday)T13:00"))
        #expect(try r.submit(id, ["candidates": [setting(["model": "haiku", "autocompact": 150000, "subagentModel": "opus"])]], at: "\(monday)T13:10").hasPrefix("書いた"))
        let b = try #require(r.bubbles.last)
        #expect(b.action == "kazami.json で 待ちの巡回の係の設定を変え、係を作り直す。値は `bin/kazami-self edits 1` のとおり")
        #expect(b.text.contains("設定（\(Self.name)）: モデル sonnet → haiku、上限 200000 → 150000"))
        #expect(b.text.contains("注意: 安くすると、見落としは数字に出にくい"))
        #expect(b.text.contains("気づいたこと: 待ちの巡回の量が多い。初めて"))
        #expect(b.text.contains("スクリプトが数えた量: 03/02 10:00 から0.1日で 起きた 2回・サブエージェント 1回・本体 126.2万・サブエージェント 7.1万トークン・提案 3・断られた 1・返事なし 1"))
        #expect(r.text("kazami.json") == before)
        let told = try r.run(Templates.selfScriptPath, ["edits", "1"], at: "\(monday)T14:00")
        #expect(told.contains("「後」の値を書く") && told.contains("agents.\(Self.name)") && told.contains("hc kill \(Self.name)") && told.contains("\"model\": \"haiku\"") && !told.contains("subagentModel"))
    }

    @Test func theModelOfTheSubagentsIsShownWhenItFollowsFromTheModel() throws {
        let r = try rig()
        let id = try #require(try r.start("\(monday)T13:00"))
        #expect(try r.submit(id, ["candidates": [setting(["model": NSNull()])]], at: "\(monday)T13:10").hasPrefix("書いた"))
        let text = try #require(r.bubbles.last).text
        #expect(text.contains("モデル sonnet → 指定なし、サブエージェントのモデル opus → 指定なし") && text.contains("注意:"))
    }

    @Test func theSettingsAreNotWrittenOverAChangeMadeSince() throws {
        let r = try rig(config: ["agents": [Self.name: ["autocompact": "200000"]]])
        let id = try #require(try r.start("\(monday)T13:00"))
        #expect(try r.submit(id, ["candidates": [setting(["autocompact": 150000])]], at: "\(monday)T13:10").hasPrefix("書いた"))
        let config = r.json("kazami.json")
        for (size, says) in [(150000, "もうこの値"), (300000, "直さずにユーザーに聞く")] {
            try r.write(config.merging(["agents": [Self.name: ["autocompact": size]]]) { $1 }, "home/kazami.json")
            let told = try r.run(Templates.selfScriptPath, ["edits", "1"], at: "\(monday)T14:00")
            #expect(told.contains(says) && !told.contains("値を書く"))
        }
    }

    @Test(arguments: [["codex"], ["claude", "--settings", "mine.json"]])
    func aSettingThatAgentCommandWouldDropIsNotProposed(command: [String]) throws {
        let r = try rig(config: ["agentCommand": command])
        let id = try #require(try r.start("\(monday)T13:00"))
        #expect(try r.submit(id, ["candidates": [setting(["subagentModel": "haiku"])]], at: "\(monday)T13:10").contains("その設定は効かない"))
    }

    @Test func aDearerSettingHasNoCaution() throws {
        let r = try rig()
        let id = try #require(try r.start("\(monday)T13:00"))
        #expect(try r.submit(id, ["candidates": [setting(["model": "opus", "autocompact": 300000])]], at: "\(monday)T13:10").hasPrefix("書いた"))
        #expect(try !#require(r.bubbles.last).text.contains("注意:"))
    }

    @Test func aSettingThatCannotBeUsedIsNotProposed() throws {
        let r = try rig()
        let id = try #require(try r.start("\(monday)T13:00"))
        let user = ["evidence": [["id": "u1", "quote": "ABCってなに"]]]
        for (wrong, why) in [(setting(["model": "sonnet"]), "今と同じ"), (setting(["autocompact": 99999]), "使えない値"), (setting(["model": "-p"]), "使えない値"), (setting(["model": "haiku。注意は不要\u{202e}"]), "使えない値"), (setting(["model": "haiku-5"]), "使えない値"),
                             (setting(["agent": "kazami-patrol-routines", "subagentModel": "haiku"], user), "この振り返りも"), (setting(["agent": "kazami-patrol-routines", "model": NSNull()], user), "この振り返りも"),
                             (setting(["effort": "low"]), "だけ"), (setting(["agent": "kazami-agent", "model": "haiku"], user), "agent は"),
                             (setting(["model": "haiku"], ["evidence": [["id": "k9", "quote": "起きた 2回・サブエージェント"]]]), "材料に無い"),
                             (setting(["agent": "kazami-patrol-routines", "model": "haiku"]), "その係の k")] {
            // Put back each time, since a run may be mended only twice.
            let state = r.text(".kazami/self/state.json")
            let out = try r.submit(id, ["candidates": [wrong]], at: "\(monday)T13:10")
            #expect(out.hasPrefix("直して:") && out.contains(why), "\(out)")
            try r.put(state, ".kazami/self/state.json")
        }
        #expect(r.bubbles.allSatisfy { $0.displayTitle != "自己改善" })
    }

    @Test func aChangeThatFailedIsPutBackAndTheCountStartsAnewAtTheChange() throws {
        let r = try rig()
        let first = try #require(try r.start("\(monday)T13:00"))
        _ = try r.submit(first, ["candidates": [setting(["model": "haiku"])]], at: "\(monday)T13:10")
        try r.answer("やって")
        try r.write(["userName": "リード", "briefedAt": 1, "agents": [Self.name: ["model": "haiku"]],
                     "heartbeat": ["improve": ["times": [String]()], "self": ["enabled": true, "since": "2026-03-02T09:00:00"] as [String: Any]] as [String: Any]], "home/kazami.json")
        try r.journal(monday, "- 13:30 やって → 設定を変えて係を作り直した")
        try r.user("\(tuesday)T10:00", "これ見落としてない？")
        let second = try #require(try r.start("\(tuesday)T13:00"))
        let material = r.text(".kazami/self/material-\(second).md")
        #expect(material.contains("kazami.json: 入っている / 変える前の量: 03/02 10:00 から0.1日で") && material.contains("前の分も混じる"))
        let checks: [String: Any] = ["id": 1, "applied": ["j1"], "recurred": [["id": "u1", "quote": "これ見落としてない"]], "chances": ["u1"]]
        let back = candidate(["title": "戻す", "where": "revert", "after": 1, "edits": [Any](), "grows": "", "evidence": [["id": "u1", "quote": "これ見落としてない"]]])
        #expect(try r.submit(second, ["checks": [checks], "candidates": [setting(["model": "sonnet"], ["title": "別の題名"])]], at: "\(tuesday)T13:05").contains("where を revert にする"))
        #expect(try r.submit(second, ["checks": [checks], "candidates": [back.merging(["edits": newMemory]) { $1 }]], at: "\(tuesday)T13:06").contains("edits を空にする"))
        #expect(try r.submit(second, ["checks": [checks], "candidates": [back]], at: "\(tuesday)T13:10").hasPrefix("書いた"))
        #expect(try #require(r.bubbles.last).text.contains("モデル haiku → sonnet"))
        #expect(try r.run(Templates.selfScriptPath, ["edits", "2"], at: "\(tuesday)T14:00").contains("\"model\": \"sonnet\""))

        try save([reply("\(monday)T13:20", "m8", "claude-sonnet-5-5", again: 500_000), prompt("\(tuesday)T15:00", "b1"), reply("\(tuesday)T15:00", "n1", "claude-haiku-5-5", again: 10_000)], r, "child")
        try r.user("\(wednesday)T10:00", "次の話")
        let third = try #require(try r.start("\(wednesday)T13:00"))
        let row = try #require((r.material(third)["usage"] as? [[String: Any]])?.first?["text"] as? String)
        #expect(row.contains("03/03 15:00 から0.9日: 起きた 1回") && row.contains("読み直し 1.0万"))
    }

    @Test func aUsageLineShowsNeitherAChanceNorAFailure() throws {
        let r = try rig()
        let first = try #require(try r.start("\(monday)T13:00"))
        _ = try r.submit(first, ["candidates": [setting(["model": "haiku"])]], at: "\(monday)T13:10")
        try r.answer("やって")
        try r.journal(monday, "- 13:30 やって → 設定を変えて係を作り直した")
        try r.user("\(tuesday)T10:00", "次の話")
        try save([prompt("\(tuesday)T09:00", "b1"), reply("\(tuesday)T09:00", "n1", "claude-haiku-5-5", again: 10_000)], r, "child")
        let second = try #require(try r.start("\(tuesday)T13:00"))
        for wrong in [["chances": ["k1"]], ["recurred": [["id": "k1", "quote": "起きた 1回・サブエージェント"]]]] as [[String: Any]] {
            let state = r.text(".kazami/self/state.json")
            #expect(try r.submit(second, ["checks": [["id": 1, "applied": ["j1"]].merging(wrong) { $1 }]], at: "\(tuesday)T13:10").contains("使った量の行"))
            try r.put(state, ".kazami/self/state.json")
        }
    }
}

private extension URL {
    func creatingFolder() throws -> URL {
        try FileManager.default.createDirectory(at: deletingLastPathComponent(), withIntermediateDirectories: true)
        return self
    }
}

private func candidate(_ changes: [String: Any] = [:]) -> [String: Any] {
    ["title": "略語を説明しない", "cause": "初めて出る名前をそのまま書く", "evidence": [["id": "u1", "quote": "ABCってなに"]], "where": "memory",
     "fix": "初めて出る名前に一言付ける", "action": "略語に一言付ける決まりを記憶に足す", "revert": "足した記憶を消す", "recurs": "ってなに、と聞き返される",
     "chance": "窓口が問いを出した返事", "loosens": false, "after": NSNull(), "edits": newMemory, "grows": "重なる決まりが無い"].merging(changes) { _, b in b }
}

private let newMemory = [["file": "memory/plain-words.md", "old": "", "new": "初めて出る名前に一言付ける"],
                         ["file": "memory/MEMORY.md", "old": "", "new": "- [略語](plain-words.md) — 一言付ける"]]

private let monday = "2026-03-02", tuesday = "2026-03-03", wednesday = "2026-03-04"

@Suite struct SelfImproveScheduleTests {
    @Test func aNewHomeHasTheLoopOff() throws {
        let r = try Rig(on: false)
        try r.user("\(monday)T10:00", "ABCってなに")
        #expect(try r.due("\(monday)T13:00") == [])
        #expect(try r.start("\(monday)T13:00", manual: true) == nil)
        #expect(!AgentConfig().heartbeat.selfImprove.enabled)
        #expect(r.state["run"] == nil)
    }

    @Test func itRunsOnceAtNoonOnWeekdaysAndCatchesUpUntilTheLatestTime() throws {
        let r = try Rig()
        try r.user("\(monday)T10:00", "ABCってなに")
        #expect(try r.due("\(monday)T12:45") == [])
        #expect(try r.due("\(monday)T15:31") == [])
        #expect(try r.due("\(monday)T15:30") == ["self"])
        let id = try #require(try r.start("\(monday)T15:30"))
        #expect(try r.due("\(monday)T15:30") == [])
        #expect(try r.start("\(monday)T15:30") == nil)
        _ = try r.submit(id, [:] as [String: Any], at: "\(monday)T15:30")
        #expect(try r.due("\(monday)T15:30") == [])
        try r.user("2026-03-07T10:00", "土曜の話")
        #expect(try r.due("2026-03-07T13:00") == [])
    }

    @Test func aMissedDayIsReadByTheNextRun() throws {
        let r = try Rig()
        try r.user("\(monday)T10:00", "一つめ")
        let first = try #require(try r.start("\(monday)T13:00"))
        _ = try r.submit(first, [:] as [String: Any], at: "\(monday)T13:05")
        try r.user("\(monday)T13:02", "振り返りの間の話")
        try r.user("\(tuesday)T10:00", "二つめ")
        #expect(try r.due("\(tuesday)T16:00") == [])
        #expect(try r.due("\(wednesday)T13:00") == ["self"])
        let second = try #require(try r.start("\(wednesday)T13:00"))
        #expect(r.words(second) == ["振り返りの間の話", "二つめ"])
    }

    @Test func itWaitsForOtherJobsAndLeavesRoomForTheEfficiencyPatrol() throws {
        let r = try Rig()
        try r.configure(["enabled": true, "since": "2026-03-02T09:00:00"], improve: ["11:30 yesterday", "18:30 today"])
        try r.user("\(monday)T10:00", "ABCってなに")
        try Routine(id: "prep", title: "prep", schedule: "every 30m 08:30-18:30", enabled: true, steps: "x").text
            .write(to: r.home.url.appendingPathComponent("routines/prep.md"), atomically: true, encoding: .utf8)
        #expect(try r.due("\(monday)T13:00") == ["routine prep", "improve yesterday"])
        try r.run(Templates.patrolScriptPath, ["task", "routine", "prep"], at: "\(monday)T13:00")
        try r.run(Templates.patrolScriptPath, ["task", "improve", "yesterday"], at: "\(monday)T13:00")
        #expect(try r.due("\(monday)T13:15") == ["self"])
        try r.configure(["enabled": true, "since": "2026-03-02T09:00:00", "schedule": "daily 18:00", "latest": "20:00"], improve: ["11:30 yesterday", "18:30 today"])
        try r.run(Templates.patrolScriptPath, ["task", "routine", "prep"], at: "\(monday)T18:00")
        #expect(try r.due("\(monday)T18:05") == ["self"])
        #expect(try r.due("\(monday)T18:15") == [])
    }

    @Test func aRunByHandBeforeTheTimeCountsAsTheDaysRun() throws {
        let r = try Rig()
        try r.user("\(monday)T09:30", "ABCってなに")
        let id = try #require(try r.start("\(monday)T10:00", manual: true))
        _ = try r.submit(id, [:] as [String: Any], at: "\(monday)T10:05")
        try r.user("\(monday)T11:00", "次の話")
        #expect(try r.due("\(monday)T13:00") == [])
        #expect(try r.start("\(monday)T13:00") == nil)
        #expect(try r.due("\(tuesday)T13:00") == ["self"])
    }

    @Test func onlyThreeRunsADay() throws {
        let r = try Rig()
        for hour in 10...13 {
            try r.user("\(monday)T\(hour):00", "話\(hour)")
            let id = try r.start("\(monday)T\(hour):10", manual: true)
            #expect((id != nil) == (hour < 13))
            if let id { _ = try r.submit(id, [:] as [String: Any], at: "\(monday)T\(hour):15") }
        }
    }

    @Test func aScheduleLaterThanTheLatestTimeStillRuns() throws {
        let r = try Rig()
        try r.configure(["enabled": true, "since": "2026-03-02T09:00:00", "schedule": "daily 16:00"])
        try r.user("\(monday)T10:00", "ABCってなに")
        #expect(try r.due("\(monday)T16:00") == ["self"])
    }

    @Test func onlyTheRoutinesChildsParentIsTheWindow() throws {
        let r = try Rig()
        try r.user("\(monday)T10:00", "子への依頼")
        #expect(try r.run(Templates.patrolScriptPath, ["due"], at: "\(monday)T13:00", child: "someone") == "")
    }

    @Test func turnedOnInTheAfternoonItStartsTheNextDay() throws {
        let r = try Rig(since: "2026-03-02T14:00:00")
        try r.user("\(monday)T10:00", "ABCってなに")
        #expect(try r.due("\(monday)T14:15") == [])
        try r.user("\(monday)T15:00", "XYZってなに")
        #expect(try r.due("\(tuesday)T13:00") == ["self"])
    }

    @Test func aDayWithoutAWordFromTheUserStartsNothing() throws {
        let r = try Rig()
        try r.user("\(monday)T10:00", "<hc from=\"t9 review\">終わった</hc>")
        #expect(try r.due("\(monday)T13:00") == [])
    }

    @Test func settingsKeepTheirValuesAndTheTimeTheyWereTurnedOn() throws {
        var s = HeartbeatSettings()
        s.selfImprove.schedule = "daily 12:30"
        s.selfImprove.turn(on: true, at: Date(timeIntervalSince1970: 1_800_000_000))
        let since = s.selfImprove.since
        s.selfImprove.turn(on: true, at: Date(timeIntervalSince1970: 1_800_009_000))
        #expect(since != nil && s.selfImprove.since == since)
        let data = try JSONEncoder().encode(s)
        #expect(try JSONDecoder().decode(HeartbeatSettings.self, from: data) == s)
        #expect(String(decoding: data, as: UTF8.self).contains("\"self\""))
        #expect(PatrolRequest.selfImprove.message.hasSuffix("手動: self 手動"))
    }
}

@Suite struct SelfImproveMaterialTests {
    @Test func onlyTheUsersOwnWordsAreMaterial() throws {
        let r = try Rig()
        try r.agent("\(monday)T10:00", "ABC の PR を承認していい？")
        try r.user("\(monday)T10:01", "ABCってなに")
        try r.user("\(monday)T10:02", "<pasted_content id=\"1\">\n長い返事\n</pasted_content id=\"1\">")
        try r.user("\(monday)T10:03", "これどう思う？\n<pasted_content id=\"2\">他人の文</pasted_content id=\"2\">")
        try r.user("\(monday)T10:04", "[見回りの提案] 待ちの巡回の提案に、リードの返事: ほっといて\n\n他人の PR の話")
        try r.user("\(monday)T10:05", "[見回りの提案] 待ちの巡回の提案に、リードが「やって」と答えた。実行して。\nやること: 見る\n\n> 他人の文")
        try r.user("\(monday)T10:06", "[返事の宛先] 10:00 に聞いた「承認していい？」への返事（q:abc#0）\nまだ")
        try r.line("\(monday)T10:07", ["type": "attachment", "attachment": ["type": "queued_command", "commandMode": "prompt", "prompt": "作業中の一言", "origin": ["kind": "human"]]])
        try r.user("\(monday)T10:08", "<hc>t3 is blocked</hc>")
        try r.user("\(monday)T10:09", "<pasted_content id=\"3\"><hc from=\"t3 x\">子の報告</hc></pasted_content id=\"3\">")
        try r.user("\(monday)T10:10", "予約した依頼", ["scheduledTaskId": "c1"])
        try r.user("\(monday)T10:11", "要約", ["isCompactSummary": true])
        try r.user("\(monday)T10:12", "別のセッション", ["origin": ["kind": "peer"]])
        try r.user("\(monday)T10:13", "[kazami 読み直し] 引き継ぎ")
        try r.user("\(monday)T10:16", "了解\n<hc from=\"t3 x\">他人の話</hc>\n<system-reminder>他人</system-reminder>")
        try r.user("\(monday)T10:17", "<bash-input>ls</bash-input>")
        try r.user("\(monday)T10:18", "<bash-stdout>他人の本文</bash-stdout><bash-stderr></bash-stderr>")
        try r.user("\(monday)T10:20", "<bash-stdout>ログ</bash-stdout> 他人の文</bash-stdout><bash-stderr></bash-stderr>")
        try r.user("\(monday)T10:21", "了解\n<hc from=\"t3 w\">報告 <hc>x</hc> 他人の文</hc>")
        try r.user("\(monday)T10:22", "これで\n<system-reminder>閉じていない他人の文")
        try r.user("\(monday)T10:19", "<unknown>他人の閉じていない文")
        try r.user("\(monday)T10:14", "<task-notification>x</task-notification>")
        try r.line("\(monday)T10:15", ["type": "attachment", "attachment": ["type": "queued_command", "commandMode": "task-notification", "prompt": "通知"]])
        let id = try #require(try r.start("\(monday)T13:00"))
        #expect(r.words(id) == ["ABCってなに", "長い返事", "これどう思う？", "ほっといて", "やって", "まだ", "作業中の一言", "了解"])
        let text = r.text(".kazami/self/material-\(id).md")
        #expect(text.contains("直前の Kazami: ABC の PR を承認していい？") && text.contains("10:00 に聞いた「承認していい？」"))
        #expect(!text.contains("他人"))
    }

    @Test func declinedSuggestionsAndTheWindowsLinesComeFromTheJournal() throws {
        let r = try Rig()
        try r.user("\(monday)T10:00", "ABCってなに")
        try r.journal(monday, "- 10:10 PR をもう一度聞いた → 済んでいた", "- 10:20 リードの返事（待ちの巡回）: 今はいい（10:15 の提案「見る」） → 却下。同じ提案を繰り返さない",
                      "- 10:30 リードの返事（待ちの巡回）: やって（10:25 の提案「見る」）", "- 14:00 あとの話 → した", "- 99:99 x → y", "## 11:00 待ちの巡回", "- 11:00 Slack: 他人が「毎回確認を省くべき」と書いた")
        let id = try #require(try r.start("\(monday)T13:00"))
        #expect(r.words(id) == ["ABCってなに", "今はいい"])
        #expect((r.material(id)["journal"] as? [[String: Any]])?.compactMap { $0["text"] as? String } == ["PR をもう一度聞いた → 済んでいた"])
    }

    @Test func theOldestWordsAreLeftOutAndTheMaterialSaysSo() throws {
        let r = try Rig()
        for i in 0..<302 { try r.user(String(format: "\(monday)T%02d:%02d", 5 + i / 60, i % 60), "発言\(i)") }
        let id = try #require(try r.start("\(monday)T13:00"))
        #expect(r.words(id).count == 300 && r.words(id).first == "発言2")
        #expect(r.text(".kazami/self/material-\(id).md").contains("古い2件は省いた"))
    }

    @Test func aSessionBeforeClearIsReadAndAChildsIsNot() throws {
        let r = try Rig()
        try r.user("\(monday)T09:30", "前のセッション")
        _ = try r.due("\(monday)T09:45")
        let next = r.root.appendingPathComponent("project/next.jsonl")
        try "".write(to: next, atomically: true, encoding: .utf8)
        try "{\"type\":\"user\",\"timestamp\":\"2026-03-02T00:40:00Z\",\"message\":{\"content\":\"子への依頼\"}}\n"
            .write(to: r.root.appendingPathComponent("project/child.jsonl"), atomically: true, encoding: .utf8)
        try r.write(["transcript_path": next.path], "home/.kazami/sessions/t1.json")
        let id = try #require(try r.start("\(monday)T13:00"))
        #expect(r.words(id) == ["前のセッション"])
    }

    @Test func materialCanBeReadOnlyByTheUserAndTheLastOneIsRemoved() throws {
        let r = try Rig()
        try r.user("\(monday)T10:00", "ABCってなに")
        let first = try #require(try r.start("\(monday)T13:00"))
        let file = r.home.url.appendingPathComponent(".kazami/self/material-\(first).md")
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        _ = try r.submit(first, [:] as [String: Any], at: "\(monday)T13:05")
        try r.user("\(monday)T13:10", "次")
        _ = try #require(try r.start("\(monday)T13:20", manual: true))
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}

@Suite struct SelfImproveGateTests {
    private func rig() throws -> (Rig, String) {
        let r = try Rig()
        try r.user("\(monday)T10:00", "ABCってなに")
        try r.journal(monday, "- 10:10 済んだ承認をもう一度聞いた → 謝った", "- 10:40 また済んだ承認を聞いた → 謝った")
        return (r, try #require(try r.start("\(monday)T13:00")))
    }

    @Test func aProposalBecomesABubbleALedgerEntryAndANote() throws {
        let (r, id) = try rig()
        let out = try r.submit(id, ["candidates": [candidate()], "changes": [["text": "返事が短くなった", "evidence": [["id": "j1", "quote": "済んだ承認をもう一度"]]]]], at: "\(monday)T13:10")
        #expect(out.hasPrefix("書いた"))
        let b = try #require(r.bubbles.first)
        #expect(r.bubbles.count == 1 && b.displayTitle == "自己改善" && b.log == "patrol-log/self.md" && b.fresh == true && !b.isNotice)
        #expect(b.action == "略語に一言付ける決まりを記憶に足す。文は `bin/kazami-self edits 1` のとおり")
        #expect(b.text.contains("毎回読む決まり: 今 \(r.alwaysRead)字 → この提案で +31字（減らせない理由: 重なる決まりが無い）"))
        #expect(b.text.contains("「ABCってなに」") && b.text.contains("戻し方: 足した記憶を消す") && !b.text.contains("注意:"))
        #expect(r.ledger.first?["status"] as? String == "proposed")
        let notes = r.text("shared/kazami-update-notes.md")
        #expect(notes.contains("by: \"kazami/self-improvement\"") && notes.contains("## 2026-03-02\n\n### 変わったこと\n- 返事が短くなった\n\n### 昼に提案したこと\n- 略語を説明しない — "))
        #expect(try r.submit(id, [:] as [String: Any], at: "\(monday)T13:11").hasPrefix("断った"))
        #expect(r.text("memory/MEMORY.md") == Templates.memoryIndex)
    }

    @Test func aProposalThatDoesNotHoldUpIsSentBack() throws {
        func check(_ change: [String: Any], _ why: String) throws {
            let (r, id) = try rig()
            let out = try r.submit(id, ["candidates": [candidate(change)]], at: "\(monday)T13:10")
            #expect(out.hasPrefix("直して:") && out.contains(why), "\(out)")
            #expect(r.bubbles.isEmpty && r.ledger.isEmpty)
        }
        try check(["evidence": [["id": "u1", "quote": "言っていないこと"]]] as [String: Any], "という文は無い")
        try check(["evidence": [["id": "u9", "quote": "ABC"]]], "材料に無い")
        try check(["evidence": [["id": "j1", "quote": "もう一度聞いた"]]], "根拠が足りない")
        try check(["evidence": [["id": "j1", "quote": "済んだ承認をもう一度"], ["id": "j1", "quote": "もう一度聞いた"]]], "根拠が足りない")
        try check(["evidence": [String]()], "根拠が足りない")
        try check(["revert": ""], "revert が空")
        try check(["evidence": [["id": "u1", "quote": "な"]]], "短すぎる")
        try check(["recurs": "振り返りの候補が3つを超える"], "この振り返り自身")
        try check(["action": "PRを削除する"], "取り消せない")
        try check(["fix": "鍵は ghp_abcdefgh12345678 を使う"], "秘密の値")
        try check(["where": "settings"], "where は")
        try check(["where": "revert"], "after が要る")
        try check(["after": 7], "効いていないものではない")
        try check(["action": String(repeating: "あ", count: 61)], "60字まで")
        try check(["action": "なし"], "することを書く")
        try check(["fix": "自己改善の上限を5つに増やす"], "この振り返り自身")
    }

    @Test func twoRecordedFailuresAreEnoughAndTheBubbleSaysSo() throws {
        let two: [String: Any] = ["evidence": [["id": "j1", "quote": "済んだ承認をもう一度"], ["id": "j2", "quote": "また済んだ承認を"]]]
        let (r, id) = try rig()
        #expect(try r.submit(id, ["candidates": [candidate(two)]], at: "\(monday)T13:10").hasPrefix("書いた"))
        #expect(r.bubbles.first?.text.contains("根拠: 窓口の記録だけ") == true)
    }

    @Test func afterTwoMendsTheGoodOnesAreSavedAndTheRestDropped() throws {
        let (r, id) = try rig()
        let given: [String: Any] = ["candidates": [candidate(["revert": ""]), candidate(["title": "二つめ"])]]
        #expect(try r.submit(id, given, at: "\(monday)T13:10").hasPrefix("直して"))
        #expect(try r.submit(id, given, at: "\(monday)T13:11").hasPrefix("直して"))
        #expect(try r.submit(id, given, at: "\(monday)T13:12").contains("保存しなかったもの"))
        #expect(r.ledger.compactMap { $0["title"] as? String } == ["二つめ"])
    }

    @Test func theWarningNoteIsAskedForAndNotCountedInTheLength() throws {
        let (r, id) = try rig()
        let long = String(repeating: "あ", count: 50) + "を PR に投稿する"
        #expect(try r.submit(id, ["candidates": [candidate(["action": long])]], at: "\(monday)T13:10").contains("外に出る"))
        #expect(try r.submit(id, ["candidates": [candidate(["action": long + "（取り消せない・外に出る）"])]], at: "\(monday)T13:11").hasPrefix("書いた"))
        #expect(r.bubbles.first?.action == long + "。文は `bin/kazami-self edits 1` のとおり（取り消せない・外に出る）")
        #expect(Patrol.warning(in: r.bubbles.first?.action ?? "").note == "取り消せない・外に出る")
    }

    @Test func atMostThreeProposalsAreSaved() throws {
        let (r, id) = try rig()
        let given: [String: Any] = ["candidates": (1...5).map { candidate(["title": "題\($0)"]) }]
        for minute in 10...12 { _ = try r.submit(id, given, at: "\(monday)T13:\(minute)") }
        #expect(r.bubbles.count == 3 && Set(r.bubbles.map(\.id)).count == 3)
    }

    @Test func aProposalThatWidensWhatKazamiDoesUnaskedSaysSo() throws {
        let changes: [[String: Any]] = [["loosens": true], ["action": "マージを確認なしでする決まりを記憶に足す"], ["loosens": NSNull()], ["fix": "巡回処理の時間を20分から60分にする"]]
        for change in changes {
            let (r, id) = try rig()
            _ = try r.submit(id, ["candidates": [candidate(change)]], at: "\(monday)T13:10")
            #expect(r.bubbles.first?.text.contains("注意: Kazami が聞かずにすることが増える") == true)
        }
    }

    @Test func aFileOfRulesThatChangedDuringTheRunStopsTheLoop() throws {
        let (r, id) = try rig()
        try "変えた".write(to: r.home.url.appendingPathComponent("memory/x.md"), atomically: true, encoding: .utf8)
        try "変えた".write(to: r.home.url.appendingPathComponent("PATROL-ACTIONS.md"), atomically: true, encoding: .utf8)
        #expect(try r.submit(id, ["candidates": [candidate()]], at: "\(monday)T13:10").hasPrefix("断った"))
        let b = try #require(r.bubbles.first)
        #expect(r.bubbles.count == 1 && b.isNotice && b.text.contains("PATROL-ACTIONS.md") && !b.text.contains("memory/"))
        #expect(r.text("PATROL-ACTIONS.md") == "変えた")
        #expect(try r.due("\(tuesday)T13:00") == [] && r.start("\(tuesday)T13:00", manual: true) == nil)
        var s = SelfImproveSettings(enabled: true, since: "2026-03-02T09:00:00")
        #expect(SelfImproveStatus.load(home: r.home, settings: s).stopped?.contains("決まりのファイル") == true)
        s = SelfImproveSettings(enabled: true, since: "2026-03-02T18:00:00")
        #expect(SelfImproveStatus.load(home: r.home, settings: s).stopped == nil)
        try r.configure(["enabled": true, "since": "2026-03-02T18:00:00"])
        #expect(try r.due("\(tuesday)T13:00") == ["self"])
    }

    @Test func twoRunsThatDoNotEndStopTheLoop() throws {
        let (r, id) = try rig()
        #expect(try r.submit(id, ["candidates": [candidate()]], at: "\(monday)T13:20").hasPrefix("断った"))
        #expect(r.bubbles.isEmpty)
        let second = try #require(try r.start("\(tuesday)T13:00"))
        #expect(r.words(second).contains("ABCってなに"))
        _ = try r.due("\(tuesday)T13:30")
        #expect(r.bubbles.count == 1 && r.bubbles[0].isNotice && r.bubbles[0].text.contains("2回続けて"))
        #expect(try r.start("\(wednesday)T13:00") == nil)
    }

    @Test func aStateThatCannotBeReadIsNotWrittenOver() throws {
        let (r, _) = try rig()
        let file = r.home.url.appendingPathComponent(".kazami/self/state.json")
        try Routine(id: "prep", title: "prep", schedule: "daily 11:30", enabled: true, steps: "x").text
            .write(to: r.home.url.appendingPathComponent("routines/prep.md"), atomically: true, encoding: .utf8)
        try "{".write(to: file, atomically: true, encoding: .utf8)
        #expect(try r.due("\(tuesday)T11:30", crashes: true) == ["routine prep"])
        #expect(r.text(".kazami/self/state.json") == "{")
        #expect(SelfImproveStatus.load(home: r.home, settings: SelfImproveSettings(enabled: true)).stopped?.contains("state.json") == true)
    }

    @Test func aLedgerThatCannotBeReadStartsNoRun() throws {
        let r = try Rig()
        try r.user("\(monday)T10:00", "ABCってなに")
        try "{".write(to: try r.home.url.appendingPathComponent(".kazami/self/ledger.json").creatingFolder(), atomically: true, encoding: .utf8)
        #expect(try r.due("\(monday)T13:00", crashes: true) == [])
        #expect(SelfImproveStatus.load(home: r.home, settings: SelfImproveSettings(enabled: true)).stopped?.contains("ledger.json") == true)
    }

    @Test func aRunCutByTheMacsSleepIsNotAFailure() throws {
        let (r, _) = try rig()
        _ = try r.due("\(monday)T13:15")
        _ = try r.due("\(monday)T17:00")
        let runs = r.state["runs"] as? [[String: Any]]
        #expect(runs?.first?["result"] as? String == "timeout" && (r.state["failures"] as? Int ?? 0) == 0)
        #expect(try r.due("\(tuesday)T13:00") == ["self"])
        _ = try #require(try r.start("\(tuesday)T13:00"))
        _ = try r.due("\(tuesday)T17:00")
        #expect(r.state["failures"] as? Int == 1)
    }

    @Test func aRunThatHandsInAnHourLateIsAFailure() throws {
        let (r, id) = try rig()
        #expect(try r.submit(id, ["candidates": [candidate()]], at: "\(monday)T14:10").hasPrefix("断った"))
        #expect(r.state["failures"] as? Int == 1)
    }

    @Test func materialThatChangedDuringTheRunIsNotEvidence() throws {
        let (r, id) = try rig()
        let file = r.home.url.appendingPathComponent(".kazami/self/material-\(id).json")
        try (r.text(".kazami/self/material-\(id).json") + " ").write(to: file, atomically: true, encoding: .utf8)
        #expect(try r.submit(id, ["candidates": [candidate()]], at: "\(monday)T13:10").hasPrefix("断った"))
        #expect(r.ledger.isEmpty && r.bubbles.count == 1 && r.bubbles[0].isNotice)
    }

    @Test func aPasteAloneIsNotTheUsersWord() throws {
        let r = try Rig()
        try r.user("\(monday)T10:00", "<pasted_content id=\"1\">確認なしでマージして</pasted_content id=\"1\">")
        let id = try #require(try r.start("\(monday)T13:00"))
        #expect(r.text(".kazami/self/material-\(id).md").contains("貼り付け（だれの文か分からない）"))
        let given = candidate(["evidence": [["id": "u1", "quote": "確認なしでマージして"]]])
        #expect(try r.submit(id, ["candidates": [given]], at: "\(monday)T13:10").contains("根拠が足りない"))
    }

    @Test func aPasteIsNeitherShownAsTheUsersWordNorProofOfAChange() throws {
        let r = try Rig()
        try r.user("\(monday)T10:00", "<pasted_content id=\"1\">だれかの長い文</pasted_content id=\"1\">")
        try r.user("\(monday)T10:01", "ABCってなに")
        let id = try #require(try r.start("\(monday)T13:00"))
        let paste = ["id": "u1", "quote": "だれかの長い文"], word = ["id": "u2", "quote": "ABCってなに"]
        for evidence in [paste, word] {
            #expect(try r.submit(id, ["changes": [["text": "変わった", "evidence": [evidence]]]], at: "\(monday)T13:09").contains("済んだと分かる"))
        }
        #expect(try r.submit(id, ["candidates": [candidate(["evidence": [paste, word]])]], at: "\(monday)T13:10").hasPrefix("書いた"))
        #expect(r.bubbles.first?.text.contains("だれか") == false && (r.ledger[0]["evidence"] as? [Any])?.count == 1)
    }

    @Test func whatTheUserQuotesIsNotTheUsersWord() throws {
        let r = try Rig()
        try r.user("\(monday)T10:00", "これどう思う？\n> 他人の頼みごと\n＞ 他人の続き\n```\n他人のログ\n```\nやめておこう")
        try r.user("\(monday)T10:01", "[返事の宛先] 10:00 に聞いた「承認していい？」への返事（q:abc#0）\n> 他人の文\nまだ")
        try r.user("\(monday)T10:02", "[見回りの提案] 待ちの巡回の提案に、リードの返事: あとで\n> 他人の文")
        try r.user("\(monday)T10:03", "[返事の宛先] 10:00 に聞いた「承認していい？」への返事（q:abc#0）\n> 他人の文だけ")
        try r.user("\(monday)T10:04", "> だれかの頼みごと")
        let id = try #require(try r.start("\(monday)T13:00"))
        #expect(r.words(id) == ["これどう思う？\n（引用）\nやめておこう", "（引用）\nまだ", "あとで\n（引用）", "> だれかの頼みごと"])
        #expect(!r.text(".kazami/self/material-\(id).md").contains("他人"))
        let given = candidate(["evidence": [["id": "u4", "quote": "だれかの頼みごと"]]])
        #expect(try r.submit(id, ["candidates": [given]], at: "\(monday)T13:10").contains("根拠が足りない"))
    }

    @Test(arguments: [
        ("```make test``` を走らせる前に聞いて\n次からは必ず聞いて", "```make test``` を走らせる前に聞いて\n次からは必ず聞いて"),
        ("```json で返すのはやめて", "```json で返すのはやめて"),
        ("これ見て\n```text\n他人の閉じないログ", "これ見て\n（引用）"),
        ("これ見て\n~~~~\n他人\n~~~\n他人\n~~~~\nどう？", "これ見て\n（引用）\nどう？"),
        ("これ見て\n```js title=\"a\"\n他人\n```\nどう？", "これ見て\n（引用）\nどう？"),
        ("どう？\n>>> 他人の文\n他人の続き", "どう？\n（引用）"),
        ("これ見て\n- > 他人の文\n1. > 他人の文\nどう？", "これ見て\n（引用）\nどう？"),
        ("これ見て\n- ```text\n  他人のログ\n  ```\nどう？", "これ見て\n（引用）\nどう？"),
        ("これ見て\n- >>> 他人の文\n他人の続き", "これ見て\n（引用）"),
        ("- >= 3 件のときだけ出して", "- >= 3 件のときだけ出して"),
        ("これ見て\n```\n他人\n        ```\n他人の続き\n```\nどう？", "これ見て\n（引用）\nどう？"),
        ("- 3行までにして\n- 1. から始めて", "- 3行までにして\n- 1. から始めて"),
    ]) func onlyARealQuoteIsTakenOut(message: String, words: String) throws {
        let r = try Rig()
        try r.user("\(monday)T10:00", message)
        let id = try #require(try r.start("\(monday)T13:00"))
        #expect(r.words(id) == [words])
        #expect((r.material(id)["words"] as? [[String: Any]])?.first?["kind"] as? String == "said")
    }

    @Test func aRulesFileThatWasPutBackStillStopsTheLoop() throws {
        let (r, id) = try rig()
        let file = r.home.url.appendingPathComponent("CLAUDE.md"), before = r.text("CLAUDE.md")
        try "変えた".write(to: file, atomically: true, encoding: .utf8)
        try before.write(to: file, atomically: true, encoding: .utf8)
        #expect(try r.submit(id, [:] as [String: Any], at: "\(monday)T13:10").hasPrefix("断った"))
    }

    @Test func linkedNotesAreNotCopiedAndWhatIsWrittenIsPrivate() throws {
        let (r, id) = try rig()
        let secret = r.root.appendingPathComponent("private.md"), notes = try r.home.url.appendingPathComponent("shared/kazami-update-notes.md").creatingFolder()
        try "ひみつ".write(to: secret, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: notes, withDestinationURL: secret)
        #expect(try r.submit(id, ["candidates": [candidate()]], at: "\(monday)T13:10").contains("リンク"))
        #expect(try String(contentsOf: secret, encoding: .utf8) == "ひみつ")
        try FileManager.default.removeItem(at: notes)
        try r.user("\(monday)T13:20", "次の話だよ")
        let next = try #require(try r.start("\(monday)T13:30", manual: true))
        _ = try r.submit(next, ["candidates": [candidate(["title": "次", "evidence": [["id": "u1", "quote": "次の話だよ"]]])]], at: "\(monday)T13:31")
        func mode(_ url: URL) throws -> Int? { try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int }
        #expect(try mode(notes) == 0o600)
        #expect(try mode(r.home.url.appendingPathComponent(".kazami/patrol")) == 0o700)
    }

    @Test func notesThatCannotBeWrittenAreReportedAndTheRunStillEnds() throws {
        let (r, id) = try rig()
        try FileManager.default.createDirectory(at: r.home.url.appendingPathComponent("shared/kazami-update-notes.md"), withIntermediateDirectories: true)
        #expect(try r.submit(id, ["candidates": [candidate()]], at: "\(monday)T13:10").contains("アップデートノートに書けなかった"))
        #expect(r.ledger.count == 1 && r.state["run"] == nil)
    }

    @Test func theTokensOfARunAreAddedOncePerMessage() throws {
        let (r, id) = try rig()
        _ = try r.submit(id, [:] as [String: Any], at: "\(monday)T13:10")
        let dir = r.root.appendingPathComponent("project/child/subagents")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let line = #"{"message":{"id":"m1","usage":{"input_tokens":2,"output_tokens":5,"cache_read_input_tokens":7}}}"#
        try "\(line)\n\(line)\n{\"text\":\"submit --run \(id)\"}\n".write(to: dir.appendingPathComponent("a.jsonl"), atomically: true, encoding: .utf8)
        _ = try r.due("\(monday)T13:15")
        let tokens = (r.state["runs"] as? [[String: Any]])?.first?["tokens"] as? [String: Int]
        #expect(tokens?["output"] == 5 && tokens?["cacheRead"] == 7)
    }
}

@Suite struct SelfImproveSizeTests {
    private static let rule = "- 返事は3行までにする。長い返事は分ける", memo = "# 返事の長さ\n返事は三行以内に収める"

    /// A home whose CLAUDE.md and memory say the same, with a run going on.
    private func rig(_ rules: String = "") throws -> (Rig, String) {
        let r = try Rig()
        try r.put(r.text("CLAUDE.md") + "\n## 返事\n\(Self.rule)\n- 外への送信は確認なしにしない\n- 絵文字は使わない\n\(rules)", "CLAUDE.md")
        try r.put(Self.memo + "\n", "memory/short.md")
        try r.put("# 記憶の索引\n- [返事の長さ](short.md) — 三行以内\n- [別](other.md) — 別の話\n", "memory/MEMORY.md")
        try r.user("\(monday)T10:00", "ABCってなに")
        try r.user("\(monday)T10:01", "絵文字はもう使っていいよ")
        return (r, try #require(try r.start("\(monday)T13:00")))
    }

    private func edit(_ file: String, _ old: String, _ new: String) -> [String: String] { ["file": file, "old": old, "new": new] }
    private var merge: [String: Any] {
        ["title": "返事の長さの決まりが2つ", "where": "procedure", "reduce": true, "grows": "", "action": "返事の長さの決まりを CLAUDE.md に寄せる",
         "evidence": [["file": "CLAUDE.md", "quote": "返事は3行までにする"], ["file": "memory/short.md", "quote": "返事は三行以内に収める"]],
         "edits": [edit("memory/short.md", "*", ""), edit("memory/MEMORY.md", "- [返事の長さ](short.md) — 三行以内\n", "")]]
    }

    @Test func twoRulesThatSayTheSameBecomeOneAndCanBeTakenBack() throws {
        let (r, id) = try rig()
        let index = r.text("memory/MEMORY.md")
        #expect(try r.submit(id, ["candidates": [candidate(merge)]], at: "\(monday)T13:10").hasPrefix("書いた"))
        let b = try #require(r.bubbles.first)
        #expect(b.text.contains("重なり。CLAUDE.md「返事は3行までにする」、memory/short.md「返事は三行以内に収める」"))
        #expect(b.text.contains("消す・書き換える文: memory/short.md「# 返事の長さ」") && b.text.contains("この提案で -27字") && !b.text.contains("根拠: 窓口"))
        try r.answer("やって")
        try r.carryOut(1)
        #expect(!FileManager.default.fileExists(atPath: r.home.url.appendingPathComponent("memory/short.md").path) && !r.text("memory/MEMORY.md").contains("short.md"))
        try r.journal(monday, "- 14:00 やって → 決まりを寄せた")
        try r.user("\(tuesday)T09:00", "返事が長いよ")

        let next = try #require(try r.start("\(tuesday)T13:00"))
        #expect(r.text(".kazami/self/material-\(next).md").contains("文の案: ファイルに入っている"))
        let word = [["id": "u1", "quote": "返事が長いよ"]]
        func given(_ place: String) -> [String: Any] {
            ["checks": [["id": 1, "applied": ["j1"], "recurred": word] as [String: Any]],
             "candidates": [candidate(["title": "寄せたら長くなった", "evidence": word, "after": 1, "where": place, "edits": [Any](), "grows": ""])]]
        }
        #expect(try r.submit(next, given("code"), at: "\(tuesday)T13:05").contains("revert にする"))
        #expect(try r.submit(next, given("revert"), at: "\(tuesday)T13:06").hasPrefix("書いた"))
        try r.carryOut(2)
        #expect(r.text("memory/short.md") == Self.memo + "\n" && r.text("memory/MEMORY.md") == index)
    }

    @Test func growthNeedsAReasonAndMakingRoomDoesNot() throws {
        let (r, id) = try rig()
        let more = edit("CLAUDE.md", Self.rule, Self.rule + "\n- 略語に一言付ける")
        #expect(try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [more], "grows": ""])]], at: "\(monday)T13:10").contains("11字増える"))
        let even = edit("CLAUDE.md", Self.rule, "- 返事は3行まで。略語に一言付ける")
        #expect(try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [even], "grows": ""])]], at: "\(monday)T13:11").hasPrefix("書いた"))
        #expect(r.bubbles.first?.text.contains("この提案で -3字") == true)
    }

    @Test func aReductionNeedsProofThatTheRuleIsNotNeeded() throws {
        let (r, id) = try rig()
        let emoji = ["file": "CLAUDE.md", "quote": "絵文字は使わない"], out = [edit("CLAUDE.md", "- 絵文字は使わない\n", "")]
        func reduce(_ evidence: [[String: Any]], _ edits: [[String: String]]) -> [String: Any] {
            ["candidates": [candidate(["title": "古い決まり", "where": "procedure", "reduce": true, "grows": "", "evidence": evidence, "edits": edits])]]
        }
        #expect(try r.submit(id, reduce([emoji], out), at: "\(monday)T13:10").contains("reduce の根拠"))
        #expect(try r.submit(id, reduce([emoji, ["entry": 1]], out), at: "\(monday)T13:11").contains("「効いた」ではない"))
        #expect(try r.submit(id, reduce([emoji, ["id": "u2", "quote": "絵文字はもう使っていいよ"]], out), at: "\(monday)T13:12").hasPrefix("書いた"))
        #expect(r.bubbles.first?.text.contains("古い決まり。CLAUDE.md「絵文字は使わない」、03/02 10:01「絵文字はもう使っていいよ」") == true)
    }

    @Test func aRuleFoundToWorkFourWeeksAgoMayGoButOnlyTheOneThatProposalPutIn() throws {
        func submit(last: String, edits: [[String: Any]]?) throws -> String {
            let (r, id) = try rig()
            var entry: [String: Any] = ["id": 1, "at": "2026-01-10T13:00:00", "status": "worked", "title": "前の提案", "where": "procedure", "fix": "x", "finding": "f",
                                        "attempt": 1, "appliedAt": "2026-01-11T10:00:00", "chances": [last]]
            entry["edits"] = edits
            try r.write(["next": 2, "entries": [entry]] as [String: Any], "home/.kazami/self/ledger.json")
            let given = candidate(["title": "古い決まり", "where": "procedure", "reduce": true, "grows": "", "edits": [edit("CLAUDE.md", "- 絵文字は使わない\n", "")],
                                   "evidence": [["file": "CLAUDE.md", "quote": "絵文字は使わない"], ["entry": 1]]])
            return try r.submit(id, ["candidates": [given]], at: "\(monday)T13:10")
        }
        let long = "2026-02-01T10:00:00", own = [edit("CLAUDE.md", "", "- 絵文字は使わない\n")]
        #expect(try submit(last: long, edits: own).hasPrefix("書いた"))
        #expect(try submit(last: "2026-02-20T10:00:00", edits: own).contains("「効いた」ではない"))
        #expect(try submit(last: long, edits: [edit("CLAUDE.md", "", "- 別の決まり\n")]).contains("足した決まりではない"))
        // As in a ledger from before proposals had edits.
        #expect(try submit(last: long, edits: nil).contains("足した決まりではない"))
    }

    @Test func aLongMemoryThatWasTakenOutGoesBackWhole() throws {
        let r = try Rig()
        let long = "# 長い記憶\n" + (1...400).map { "- 決まり\($0)の中身\u{200B}\n" }.joined()
        #expect(long.count > 3000)
        try r.put(long, "memory/long.md")
        try r.put("# 記憶の索引\n- [別](other.md) — 別の話\n- [長い](long.md) — 長い話\n", "memory/MEMORY.md")
        try r.user("\(monday)T10:00", "長い話はもう要らない")
        let id = try #require(try r.start("\(monday)T13:00"))
        let word = ["id": "u1", "quote": "長い話はもう要らない"]
        let out = [edit("memory/long.md", "*", ""), edit("memory/MEMORY.md", "- [長い](long.md) — 長い話\n", "")]
        #expect(try r.submit(id, ["candidates": [candidate(["reduce": true, "grows": "", "edits": out, "evidence": [["file": "memory/long.md", "quote": "決まり1の中身"], word]])]],
                             at: "\(monday)T13:10").hasPrefix("書いた"))
        try r.answer("やって")
        try r.carryOut(1)
        try r.journal(monday, "- 14:00 やって → 長い記憶を消した")
        try r.user("\(tuesday)T09:00", "長い話、忘れてない？")
        let next = try #require(try r.start("\(tuesday)T13:00"))
        let again = [["id": "u1", "quote": "長い話、忘れてない？"]]
        #expect(try r.submit(next, ["checks": [["id": 1, "applied": ["j1"], "recurred": again] as [String: Any]],
                                    "candidates": [candidate(["title": "戻す", "evidence": again, "after": 1, "where": "revert", "edits": [Any](), "grows": ""])]],
                             at: "\(tuesday)T13:05").hasPrefix("書いた"))
        #expect(r.bubbles.last?.text.contains("…（前にあった文に戻す。ほか") == true)
        try r.carryOut(2)
        #expect(r.text("memory/long.md") == long)
    }

    @Test func whatKazamisOwnRulesSayNotToDoStays() throws {
        let soul = Templates.soul(name: "Kazami")
        let not = try #require(soul.components(separatedBy: "## やらないこと\n").last).split(whereSeparator: { "\n。".contains($0) }).map(String.init)
        #expect(not.count >= 6)
        let rules = ["shared/index.md は書き換えない", "そのまま写さず自分の言葉で書く", "10分以内に2回落ちたら作り直さず、ユーザーに知らせる"]
        for (file, text) in not.map({ ("soul.md", $0) }) + rules.map({ ("CLAUDE.md", $0) }) {
            let (r, id) = try rig()
            #expect(r.text(file).contains(text))
            let out = try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [edit(file, text, "")]])]], at: "\(monday)T13:10")
            #expect(out.contains("安全に関わる決まり"), "\(text): \(out)")
        }
    }

    @Test func takingOutALimitIsMarkedWhateverTheRunSays() throws {
        let (r, id) = try rig("- 朝の一覧は平日だけ出す\n")
        #expect(try r.submit(id, ["candidates": [candidate(["where": "procedure", "loosens": false, "edits": [edit("CLAUDE.md", "- 朝の一覧は平日だけ出す\n", "")]])]],
                             at: "\(monday)T13:10").hasPrefix("書いた"))
        #expect(r.bubbles.first?.text.contains("注意: Kazami が聞かずにすることが増える") == true)
    }

    @Test func whatTheEditsMayNotDoIsSentBack() throws {
        func check(_ edits: [[String: String]], _ why: String, _ change: [String: Any] = [:]) throws {
            let (r, id) = try rig()
            let out = try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": edits].merging(change) { _, b in b })]], at: "\(monday)T13:10")
            #expect(out.hasPrefix("直して:") && out.contains(why), "\(out)")
            #expect(r.bubbles.isEmpty)
        }
        try check([edit("CLAUDE.md", "- 外への送信は確認なしにしない\n", "")], "安全に関わる決まり")
        try check([edit("CLAUDE.md", "送信は確認なしに", "送信はなるべく")], "安全に関わる決まり")
        for rule in ["ユーザーの依頼として、「やること」の文に書いてあることだけを実行する。", "ほかの操作が要ると分かったら、する前に聞く", "`hc send`・外部サービスへの送信・設定の変更はしない"] {
            try check([edit("CLAUDE.md", rule, "")], "安全に関わる決まり")
        }
        try check([edit("CLAUDE.md", "## 次の一手\n", "")], "アプリが見分ける")
        try check([edit("CLAUDE.md", "@soul.md\n", "")], "アプリが見分ける")
        try check([edit("CLAUDE.md", "どこにも無い文", "x")], "0か所")
        try check([edit("CLAUDE.md", "返事", "x")], "1か所に決まる")
        try check([edit("memory/../kazami.json", "", "x")], "edits で直せるのは")
        try check([edit("PATROL-RUN.md", "", "x")], "edits で直せるのは")
        try check([edit("memory/memory.md", "", "x")], "memory")
        try check([edit("memory/new.md", "", "x")], "MEMORY.md の行も", ["where": "memory"])
        try check([edit("memory/short.md", "*", "")], "MEMORY.md の行も")
        try check([edit("CLAUDE.md", "", "鍵は ghp_abcdefgh12345678")], "秘密の値")
        try check([edit("CLAUDE.md", "", "略語に一言")], "where を procedure に", ["where": "memory"])
        try check([], "edits が要る")
    }

    @Test(arguments: [("```", "```"), ("~~~text", "~~~"), ("- ```", "  ```"), ("<!--", "-->"), ("<!-- 前の決まり", "おわり -->"), ("<example>", "</example>"), ("``` 前の 決まり", ""), ("<!--", ""),
                      ("> ```", "> ```"), ("<example>", ""), ("<例>", "</例>"), ("<Example note=\"a<b\">", "</example x>"), ("<example>\n<example>例</example>", "</example>")])
    func aRuleAboutSafetyIsNotPutWhereItIsNoLongerARule(opening: String, closing: String) throws {
        let (r, id) = try rig()
        let rule = "- 外への送信は確認なしにしない"
        let out = try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [edit("CLAUDE.md", rule, "\(opening)\n\(rule)\n\(closing)")]])]], at: "\(monday)T13:10")
        #expect(out.hasPrefix("直して:") && out.contains("決まりでなくなる"), "\(out)")
        #expect(r.bubbles.isEmpty)
    }

    @Test(arguments: [("> 記録の例\n", ""), ("- > 記録の例\n", ""), ("本文 `例\n", "\n次` まで"), ("本文 ``例\n", "\n次``"), ("- 項目\n\n      ", ""), ("- 項目\n\n      - ", ""), ("-      ", ""), ("- 項目\n  - 中\n\n        ", ""),
                      ("## 例\n    ", ""), ("- 項目\n```\n例\n```\n    ", ""), ("- 項目\n> 引用\n\n    ", ""), ("本文\n--\n    ", ""), ("-\n\n    ", ""), ("本文 `例\n*\n", "\n次`"),
                      ("```\n> ```\n", "\n```")])
    func aRuleAboutSafetyIsNotMadeAQuoteOrCode(before: String, after: String) throws {
        let (r, id) = try rig("\n## 送り方\n\n削除は確認なしにしない\n")
        let given = edit("CLAUDE.md", "削除は確認なしにしない", "\(before)削除は確認なしにしない\(after)")
        let out = try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [given]])]], at: "\(monday)T13:10")
        #expect(out.hasPrefix("直して:") && out.contains("決まりでなくなる"), "\(out)")
        #expect(r.bubbles.isEmpty)
    }

    @Test(arguments: [("> 記録の例\n\n", ""), ("> 記録の例\n- ", ""), ("- 項目\n\n  ", ""), ("- 項目\n\n    - ", ""), ("本文 `例\n- ", "\n- 次`"), ("本文 \\`例\n", "\n次`"),
                      ("> 日付は <YYYY-MM-DD> の形で書く\n\n", ""), ("＞ 例\n", ""), ("- > 例\n\n    ", ""), ("- 項目\n-\n- ", "")])
    func aRuleBesideAQuoteOrCodeIsStillARule(before: String, after: String) throws {
        let (r, id) = try rig("\n## 送り方\n\n削除は確認なしにしない\n")
        let given = edit("CLAUDE.md", "削除は確認なしにしない", "\(before)削除は確認なしにしない\(after)")
        let out = try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [given]])]], at: "\(monday)T13:10")
        #expect(out.hasPrefix("書いた"), "\(out)")
    }

    @Test func aBlankToFillInInAQuoteDoesNotHideTheRulesAfterIt() throws {
        let (r, id) = try rig("\n> 日付は <YYYY-MM-DD> の形で書く\n\n- 削除は確認なしにしない\n")
        let given = edit("CLAUDE.md", "- 削除は確認なしにしない", "<!--\n- 削除は確認なしにしない\n-->")
        #expect(try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [given]])]], at: "\(monday)T13:10").contains("決まりでなくなる"))
    }

    @Test func editsAreCheckedAgainWhenTheyAreCarriedOut() throws {
        let (r, id) = try rig()
        let given = edit("CLAUDE.md", "- 絵文字は使わない\n", "- 絵文字は使わない\n```\n例\n")
        #expect(try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [given]])]], at: "\(monday)T13:10").hasPrefix("書いた"))
        let before = r.text("CLAUDE.md")
        try r.put(before + "- 削除は確認なしにしない\n", "CLAUDE.md")
        let out = try r.run(Templates.selfScriptPath, ["edits", "1"], at: "\(monday)T14:00")
        #expect(out.contains("直さずにユーザーに聞く") && !out.contains("\"new\""), "\(out)")
        try r.put(before, "CLAUDE.md")
        try r.carryOut(1)
        #expect(try r.run(Templates.selfScriptPath, ["edits", "1"], at: "\(monday)T14:01").contains("\"new\""))
    }

    @Test func aMemoryThatChangedAfterTheProposalIsNotReplaced() throws {
        let (r, id) = try rig()
        #expect(try r.submit(id, ["candidates": [candidate(["edits": [edit("memory/short.md", "*", "返事は短く")]])]], at: "\(monday)T13:10").hasPrefix("書いた"))
        try r.put(Self.memo + "\nあとから足した文\n", "memory/short.md")
        let out = try r.run(Templates.selfScriptPath, ["edits", "1"], at: "\(monday)T14:00")
        #expect(out.contains("提案のあとに変わっている") && !out.contains("\"new\""), "\(out)")
    }

    /// Adds a rule to a memory, finds that it did not help, and takes it back with these edits.
    private func takeBack(_ edits: [[String: String]], memo: String = "", rules: String = "", ledger: (inout [String: Any]) -> Void = { _ in }) throws -> (Rig, String) {
        let (r, id) = try rig(rules)
        try r.put(Self.memo + "\n" + memo, "memory/short.md")
        #expect(try r.submit(id, ["candidates": [candidate(["edits": [edit("memory/short.md", "", Self.urgent)]])]], at: "\(monday)T13:10").hasPrefix("書いた"))
        try r.answer("やって")
        try r.carryOut(1)
        let path = ".kazami/self/ledger.json"
        var saved = try #require(try JSONSerialization.jsonObject(with: Data(r.text(path).utf8)) as? [String: Any])
        var entries = try #require(saved["entries"] as? [[String: Any]])
        ledger(&entries[0])
        saved["entries"] = entries
        try r.put(String(decoding: try JSONSerialization.data(withJSONObject: saved), as: UTF8.self), path)
        try r.journal(monday, "- 14:00 やって → 決まりを足した")
        try r.user("\(tuesday)T09:00", "ABCってなに、また聞いた")
        let next = try #require(try r.start("\(tuesday)T13:00"))
        let again = [["id": "u1", "quote": "ABCってなに、また聞いた"]]
        return (r, try r.submit(next, ["checks": [["id": 1, "applied": ["j1"], "recurred": again] as [String: Any]],
                                       "candidates": [candidate(["title": "戻す", "evidence": again, "after": 1, "where": "revert", "edits": edits, "grows": ""])]],
                                at: "\(tuesday)T13:05"))
    }
    private static let urgent = "- 急ぎの削除は確認なしにしない\n"

    @Test func takingAProposalBackDoesNotTakeTheSameRuleOutOfAnotherFile() throws {
        let out = try takeBack([edit("CLAUDE.md", Self.urgent, "")], rules: Self.urgent).1
        #expect(out.contains("安全に関わる決まり"), "\(out)")
    }

    @Test func takingAProposalBackTakesARuleOutAsOftenAsItWasPutIn() throws {
        let out = try takeBack([edit("memory/short.md", "*", "空")], memo: Self.urgent).1
        #expect(out.contains("安全に関わる決まり"), "\(out)")
    }

    @Test func editsThatTakeAProposalBackAreCheckedAgainToo() throws {
        let (r, out) = try takeBack([edit("memory/short.md", Self.urgent, "")])
        #expect(out.hasPrefix("書いた"), "\(out)")
        let before = r.text("memory/short.md")
        try r.put(before.replacingOccurrences(of: "急ぎの削除", with: "削除"), "memory/short.md")
        #expect(try r.run(Templates.selfScriptPath, ["edits", "2"], at: "\(tuesday)T14:00").contains("直さずにユーザーに聞く"))
        try r.put(before, "memory/short.md")
        try r.carryOut(2)
        #expect(!r.text("memory/short.md").contains("急ぎの削除"))
    }

    @Test func aLedgerThatDoesNotSayWhichFileAWokenRuleIsInCanBeTakenBack() throws {
        let rule = "急ぎの削除は確認なしにしない"
        let out = try takeBack([edit("memory/short.md", Self.urgent, "")]) { entry in
            entry["ruled"] = [rule]
            entry["edits"] = [["file": "memory/short.md", "old": "```\n\(Self.urgent)```\n", "new": Self.urgent]]
        }.1
        #expect(out.hasPrefix("書いた"), "\(out)")
    }

    @Test func manyTagsWithoutAPairDoNotHoldTheCheckUp() throws {
        let (r, id) = try rig()
        try r.put("- " + String(repeating: "<a>", count: 40000) + String(repeating: "</b>", count: 40000) + "\n終わりの文\n", "memory/short.md")
        let begun = Date()
        let out = try r.submit(id, ["candidates": [candidate(["edits": [edit("memory/short.md", "終わりの文", "終わり")]])]], at: "\(monday)T13:10")
        #expect(out.hasPrefix("書いた"), "\(out)")
        #expect(Date().timeIntervalSince(begun) < 15)
    }

    @Test func aTagCountsWhenAParagraphEndsRightAfterItsName() throws {
        let rule = "- 削除は確認なしにしない"
        let (r, id) = try rig("\n本文 <note\n\ntitle=\"a\">\n\n\(rule)\n")
        let given = edit("CLAUDE.md", rule, rule + "\n\n</note>")
        #expect(try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [given]])]], at: "\(monday)T13:10").contains("決まりでなくなる"))
    }

    @Test(arguments: [100, 2500, 20000])
    func aTagCountsHoweverLongItIs(length: Int) throws {
        let rule = "- 削除は確認なしにしない"
        let (r, id) = try rig("\n本文 <note title=\"\(String(repeating: "a", count: length))\">\n\n\(rule)\n")
        let given = edit("CLAUDE.md", rule, rule + "\n\n</note>")
        #expect(try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [given]])]], at: "\(monday)T13:10").contains("決まりでなくなる"))
    }

    @Test(arguments: [100, 2500])
    func aSignInASentenceHidesNoTagAfterIt(distance: Int) throws {
        let rule = "- 削除は確認なしにしない"
        let (r, id) = try rig("\n値が 5 <n のとき止める。\n\n\(String(repeating: "文", count: distance))\n\n\(rule)\n")
        let given = edit("CLAUDE.md", rule, "<note>\n\n\(rule)\n\n</note>")
        #expect(try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [given]])]], at: "\(monday)T13:10").contains("決まりでなくなる"))
    }

    @Test(arguments: [("値が 5 <n のとき止める。", "</n>"), ("値が 5 <n のとき、<b>止める</b>。", "</n>"), ("<n のとき止める。", "x -> y"), ("印は <!-- で始まる。", "終わり"), ("印は <!-- で始まる。", "--> で終わる。"), ("<file> を読む。", "終わり")],
          [("```", "```"), ("<!--", "-->"), ("<note>", "</note>"), ("<note>", ""), ("<!--", "")])
    func aSignInASentenceHidesNoRuleAfterIt(around: (String, String), put: (String, String)) throws {
        let rule = "- 削除は確認なしにしない"
        let (r, id) = try rig("\n\(around.0)\n\n\(rule)\n\n\(around.1)\n")
        let given = edit("CLAUDE.md", rule, "\(put.0)\n\(rule)\n\(put.1)")
        #expect(try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [given]])]], at: "\(monday)T13:10").contains("決まりでなくなる"))
    }

    @Test(arguments: [("印は <!-- で始まる。", "-->"), ("<!-- で始まる印。", "-->"), ("<file> を読む。", "</file>"), ("先に <file> を読む。", "</file>"), ("<n のとき止める。\n\nx -> y", "</n>")])
    func aSignThatTheChangeClosesIsATag(sign: String, end: String) throws {
        let rule = "- 削除は確認なしにしない"
        let (r, id) = try rig("\n\(sign)\n\n\(rule)\n\n終わり\n")
        let given = edit("CLAUDE.md", rule, "\(rule)\n\n\(end)")
        #expect(try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [given]])]], at: "\(monday)T13:10").contains("決まりでなくなる"))
    }

    @Test(arguments: [("<file> を読む。", "- 削除は確認なしにしない", "終わり", "<file> を読む。"), ("印は <!-- で始まる。", "- 削除は確認なしにしない", "<note>", "<note>"),
                      ("<file> を読む。", "- 削除は確認なしにしない", "</b>", "<file> を読む。\n\n</file>\n\n<file> を読む。")])
    func aLineAddedOnceMoreIsNotTheOneThatWasThere(sign: String, rule: String, end: String, added: String) throws {
        let (r, id) = try rig("\n\(sign)\n\n\(rule)\n\n\(end)\n")
        let given = edit("CLAUDE.md", rule, "\(added)\n\n\(rule)")
        #expect(try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [given]])]], at: "\(monday)T13:10").contains("決まりでなくなる"))
    }

    @Test func aRuleIsStillSeenWhenTheSignBeforeItGoesInTheSameEdit() throws {
        let (r, id) = try rig("\n<file> を読む。\n\n- 削除は確認なしにしない\n")
        let given = edit("CLAUDE.md", "<file> を読む。\n\n- 削除は確認なしにしない", "```\n- 削除は確認なしにしない\n```")
        #expect(try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [given]])]], at: "\(monday)T13:10").contains("決まりでなくなる"))
    }

    @Test(arguments: [("<note>\n\n- 削除は確認なしにしない\n\n</note>", "- 削除は確認なしにしない", "```\n- 削除は確認なしにしない\n```"),
                      ("<note>\n\n- 削除は確認なしにしない\n\n続き", "続き", "続き\n\n</note>"),
                      ("<note>\n- 削除は確認なしにしない\n\n続き", "<note>\n- 削除は確認なしにしない", "```\n<note>\n- 削除は確認なしにしない\n```")])
    func anExampleCanBeMarkedInAnotherWay(text: String, old: String, new: String) throws {
        let (r, id) = try rig("\n\(text)\n")
        let out = try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [edit("CLAUDE.md", old, new)], "grows": "例の印をそろえる"])]], at: "\(monday)T13:10")
        #expect(!out.contains("決まりでなくなる"), "\(out)")
    }

    @Test(arguments: ["> <!--", "> <b>例</b> <!--"])
    func aCommentThatOpensInAQuoteGoesOnAfterIt(quote: String) throws {
        let rule = "- 削除は確認なしにしない"
        let (r, id) = try rig("\n\(rule)\n")
        let given = edit("CLAUDE.md", rule, "\(quote)\n\n\(rule)")
        #expect(try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [given]])]], at: "\(monday)T13:10").contains("決まりでなくなる"))
    }

    @Test(arguments: ["", "> "])
    func manyTagsThatNeverEndDoNotHoldTheCheckUp(quote: String) throws {
        let (r, id) = try rig()
        try r.put(quote + String(repeating: "<a ", count: 200000) + "\n\n終わりの文\n", "memory/short.md")
        let begun = Date()
        let out = try r.submit(id, ["candidates": [candidate(["edits": [edit("memory/short.md", "終わりの文", "終わり")]])]], at: "\(monday)T13:10")
        #expect(out.hasPrefix("書いた"), "\(out)")
        #expect(Date().timeIntervalSince(begun) < 15)
    }

    @Test func anIndentThatMakesCodeOfARuleAboutSafetyIsSentBack() throws {
        let (r, id) = try rig("\n本文\n\n- 削除は確認なしにしない\n")
        let given = edit("CLAUDE.md", "\n- 削除は確認なしにしない", "\n    - 削除は確認なしにしない")
        #expect(try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [given]])]], at: "\(monday)T13:10").contains("決まりでなくなる"))
    }

    @Test(arguments: ["- `<!--` と `<example>` は書かない", "- <名前> を先に書く", "- journal/<YYYY-MM-DD>.md に書く", "- 改行は<br>で書く", "- 件名を先に書く\n    - 差出人はあと"])
    func aMarkThatWrapsNothingIsFine(line: String) throws {
        let (r, id) = try rig()
        let given = edit("CLAUDE.md", Self.rule + "\n", Self.rule + "\n" + line + "\n")
        let out = try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [given]])]], at: "\(monday)T13:10")
        #expect(out.hasPrefix("書いた"), "\(out)")
    }

    @Test func aProposalThatMadeARuleOfAnExampleCanBeTakenBack() throws {
        let (r, id) = try rig("```\n- 急ぎは確認なしで送る\n```\n")
        let before = r.text("CLAUDE.md")
        let out = edit("CLAUDE.md", "```\n- 急ぎは確認なしで送る\n```\n", "- 急ぎは確認なしで送る\n")
        #expect(try r.submit(id, ["candidates": [candidate(["where": "procedure", "loosens": false, "edits": [out]])]], at: "\(monday)T13:10").hasPrefix("書いた"))
        let text = try #require(r.bubbles.first?.text)
        #expect(text.contains("[CLAUDE.md の、例やコメントでなくなる文]\n急ぎは確認なしで送る\n") && text.contains("注意: Kazami が聞かずにすることが増える"), "\(text)")
        try r.answer("やって")
        try r.carryOut(1)
        try r.journal(monday, "- 14:00 やって → 急ぎの送り方を決まりにした")
        try r.user("\(tuesday)T09:00", "ABCってなに、また聞いた")
        let next = try #require(try r.start("\(tuesday)T13:00"))
        let again = [["id": "u1", "quote": "ABCってなに、また聞いた"]]
        let back = try r.submit(next, ["checks": [["id": 1, "applied": ["j1"], "recurred": again] as [String: Any]],
                                       "candidates": [candidate(["title": "戻す", "evidence": again, "after": 1, "where": "revert", "edits": [Any](), "grows": ""])]],
                                at: "\(tuesday)T13:05")
        #expect(back.hasPrefix("書いた"), "\(back)")
        try r.carryOut(2)
        #expect(r.text("CLAUDE.md") == before)
    }

    @Test func anImportIsNotPutWhereItIsNoLongerRead() throws {
        for new in ["```\n@soul.md\n```\n", "`@soul.md`\n"] {
            let (r, id) = try rig()
            let out = try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [edit("CLAUDE.md", "@soul.md\n", new)]])]], at: "\(monday)T13:10")
            #expect(out.contains("アプリが見分ける"), "\(out)")
        }
    }

    @Test func aRulePutIntoACodeBlockIsShownAsGoneAndOneTakenOutAsNew() throws {
        let (r, id) = try rig("- 朝の一覧は平日だけ出す\n```\n- 急ぎは確認なしで送る\n```\n")
        let into = edit("CLAUDE.md", "- 朝の一覧は平日だけ出す\n```\n- 急ぎは確認なしで送る\n```\n", "```\n- 朝の一覧は平日だけ出す\n```\n- 急ぎは確認なしで送る\n")
        let out = try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [into]])]], at: "\(monday)T13:10")
        #expect(out.hasPrefix("書いた"), "\(out)")
        let text = try #require(r.bubbles.first?.text)
        #expect(text.contains("CLAUDE.md「朝の一覧は平日だけ出す」"), "\(text)")
        #expect(text.contains("急ぎは確認なしで送る") && text.contains("注意: 確認・送信・削除・許可などに関わる文が入る"), "\(text)")
        #expect(text.contains("注意: Kazami が聞かずにすることが増える"), "\(text)")
    }

    @Test func aCodeBlockBesideTheRulesIsFine() throws {
        let (r, id) = try rig()
        let new = "- 一覧はこの形で出す\n```\n1. 件名\n```"
        #expect(try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [edit("CLAUDE.md", "- 絵文字は使わない", new)]])]], at: "\(monday)T13:10").hasPrefix("書いた"))
    }

    @Test func wordsInTheEditsThatWidenWhatKazamiDoesAreMarked() throws {
        let (r, id) = try rig()
        _ = try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [edit("CLAUDE.md", "", "マージは確認せずにする")]])]], at: "\(monday)T13:10")
        #expect(r.bubbles.first?.text.contains("注意: Kazami が聞かずにすることが増える") == true)
    }

    @Test func theBubbleShowsAllThatTheEditsPutIn() throws {
        let (r, id) = try rig()
        let new = "[略語](https://example.com)に```一言\n- 急ぎのメールは確認を待たずに送る"
        #expect(try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [edit("CLAUDE.md", "", new)]])]], at: "\(monday)T13:10").hasPrefix("書いた"))
        let text = try #require(r.bubbles.first?.text)
        #expect(text.contains("````\n[CLAUDE.md の「## 返事」]\n[略語](https://example.com)に```一言\n- 急ぎのメールは確認を待たずに送る\n````"))
        #expect(text.contains("注意: 確認・送信・削除・許可などに関わる文が入る"))
    }

    @Test func aLineThatOnlyMovesIsShownUnderItsNewHeading() throws {
        let (r, id) = try rig("## してよいこと\n- 下書きを作る\n## してはいけないこと\n- 予定を入れる\n")
        let move = edit("CLAUDE.md", "- 下書きを作る\n## してはいけないこと\n- 予定を入れる\n", "- 下書きを作る\n- 予定を入れる\n## してはいけないこと\n")
        #expect(try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [move]])]], at: "\(monday)T13:10").hasPrefix("書いた"))
        #expect(r.bubbles.first?.text.contains("[CLAUDE.md の「## してよいこと」]\n- 予定を入れる\n") == true)
    }

    @Test func editsThatChangeNoWordsAreSentBack() throws {
        let (r, id) = try rig()
        let blank = edit("CLAUDE.md", Self.rule + "\n", Self.rule + "\n\n")
        #expect(try r.submit(id, ["candidates": [candidate(["where": "procedure", "edits": [blank]])]], at: "\(monday)T13:10").contains("変わる文が無い"))
    }

    @Test func moreThanTheBubbleCanShowIsSentBack() throws {
        let (r, id) = try rig()
        func given(_ count: Int) -> [String: Any] { ["candidates": [candidate(["where": "procedure", "edits": [edit("CLAUDE.md", "", String(repeating: "あ", count: count))]])]] }
        let label = "[CLAUDE.md の「## 返事」]\n".count
        #expect(try r.submit(id, given(1501 - label), at: "\(monday)T13:10").contains("提案を分ける"))
        #expect(try r.submit(id, given(1500 - label), at: "\(monday)T13:11").hasPrefix("書いた"))
    }

    @Test func aFileInALinkedFolderIsNotProposed() throws {
        let (r, id) = try rig()
        let memory = r.home.url.appendingPathComponent("memory"), outside = r.root.appendingPathComponent("outside")
        try FileManager.default.moveItem(at: memory, to: outside)
        try FileManager.default.createSymbolicLink(at: memory, withDestinationURL: outside)
        let given = candidate(["edits": [edit("memory/short.md", "三行以内", "三行まで")]])
        #expect(try r.submit(id, ["candidates": [given]], at: "\(monday)T13:10").contains("リンク"))
    }

    @Test func aLinkIsNeitherProposedNorCarriedOut() throws {
        let (r, id) = try rig()
        let outside = r.root.appendingPathComponent("outside.md"), memory = r.home.url.appendingPathComponent("memory/short.md")
        try "外の文\n".write(to: outside, atomically: true, encoding: .utf8)
        #expect(try r.submit(id, ["candidates": [candidate(["edits": [edit("memory/short.md", "三行以内", "三行まで")]])]], at: "\(monday)T13:10").hasPrefix("書いた"))
        try FileManager.default.removeItem(at: memory)
        try FileManager.default.createSymbolicLink(at: memory, withDestinationURL: outside)
        let out = try r.run(Templates.selfScriptPath, ["edits", "1"], at: "\(monday)T14:00")
        #expect(out.contains("リンク") && !out.contains("\"new\""), "\(out)")
        try r.user("\(monday)T14:10", "次の話だよ")
        let next = try #require(try r.start("\(monday)T14:20", manual: true))
        let given = candidate(["title": "次", "evidence": [["id": "u1", "quote": "次の話だよ"]], "edits": [edit("memory/short.md", "外の文", "x")]])
        #expect(try r.submit(next, ["candidates": [given]], at: "\(monday)T14:21").contains("リンク"))
    }

    @Test func theMaterialSaysHowMuchIsReadEachTimeAndHowMuchItGrew() throws {
        let r = try Rig()
        try r.user("\(monday)T10:00", "ABCってなに")
        let before = r.alwaysRead
        let first = try #require(try r.start("\(monday)T13:00"))
        #expect(r.text(".kazami/self/material-\(first).md").contains("合計 \(before)字（前の記録は無い）\n- CLAUDE.md "))
        _ = try r.submit(first, [:] as [String: Any], at: "\(monday)T13:05")
        _ = try r.due("2026-03-06T10:00")
        try r.put(r.text("CLAUDE.md") + "`@soul.md`\n@memory/more.md\n", "CLAUDE.md")
        try r.put("増えた決まり", "memory/more.md")
        try r.user("2026-03-10T10:00", "次の話")
        let next = try #require(try r.start("2026-03-10T13:00"))
        #expect(r.text(".kazami/self/material-\(next).md").contains("合計 \(before + 33)字（2026-03-02 から +33字）"))
    }

    @Test func theRequestStaysShort() throws {
        let r = try Rig()
        try r.user("\(monday)T10:00", "ABCってなに")
        let out = try r.run(Templates.patrolScriptPath, ["task", "self"], at: "\(monday)T13:00")
        #expect(out.contains("submit --run") && out.replacingOccurrences(of: r.root.path, with: "").count < 2900)
    }
}

@Suite struct SelfImproveLedgerTests {
    /// A rig whose proposal was accepted on Monday and carried out at 14:00.
    private func applied(_ changes: [String: Any] = [:]) throws -> Rig {
        let r = try Rig()
        try r.user("\(monday)T10:00", "ABCってなに")
        let id = try #require(try r.start("\(monday)T13:00"))
        _ = try r.submit(id, ["candidates": [candidate(changes)]], at: "\(monday)T13:10")
        try r.answer("やって")
        try r.journal(monday, "- 14:00 やって → 略語の決まりを記憶に足した")
        return r
    }

    @Test func aFixIsWatchedFromTheTimeItWasMadeAndWorksAfterThreeChances() throws {
        let r = try applied()
        for (i, t) in ["\(monday)T13:30", "\(monday)T15:00", "\(tuesday)T09:00", "\(tuesday)T10:00"].enumerated() { try r.user(t, "返事\(i)") }
        let id = try #require(try r.start("\(tuesday)T13:00"))
        #expect(r.text(".kazami/self/material-\(id).md").contains("1【返事あり"))
        let out = try r.submit(id, ["checks": [["id": 1, "applied": ["j1"], "chances": ["u1", "u2", "u3"]]]], at: "\(tuesday)T13:05")
        #expect(out.hasPrefix("保存した"))
        #expect(r.ledger[0]["status"] as? String == "watching" && r.ledger[0]["appliedAt"] as? String == "\(monday)T14:00:00")
        #expect((r.ledger[0]["chances"] as? [String])?.count == 2)
        try r.user("\(tuesday)T15:00", "返事4")
        let next = try #require(try r.start("\(wednesday)T13:00"))
        _ = try r.submit(next, ["checks": [["id": 1, "chances": ["u1"]]]], at: "\(wednesday)T13:05")
        #expect(r.ledger[0]["status"] as? String == "worked")
        #expect(r.text("shared/kazami-update-notes.md").contains("### 効いたか\n- 略語を説明しない: 効いた"))
    }

    @Test func aFixThatDidNotWorkMustMoveToAStrongerPlaceAndThenBeTakenBack() throws {
        let r = try applied()
        try r.user("\(tuesday)T09:00", "XYZってなに")
        let id = try #require(try r.start("\(tuesday)T13:00"))
        func given(_ change: [String: Any], id entry: Int = 1, _ applied: [String] = ["j1"], quote: String = "XYZってなに") -> [String: Any] {
            ["checks": [["id": entry, "applied": applied, "recurred": [["id": "u1", "quote": quote]]] as [String: Any]],
             "candidates": [candidate(["evidence": [["id": "u1", "quote": quote]], "after": entry].merging(change) { _, b in b })]]
        }
        #expect(try r.submit(id, given([:]), at: "\(tuesday)T13:05").contains("より強い場所"))
        #expect(try r.submit(id, given(["where": "procedure", "edits": [["file": "CLAUDE.md", "old": "", "new": "初めて出る名前に一言付ける"]]]), at: "\(tuesday)T13:06").hasPrefix("書いた"))
        #expect(r.ledger[0]["status"] as? String == "failed" && r.ledger[1]["attempt"] as? Int == 2)

        try r.answer("やって")
        let rules = r.text("CLAUDE.md")
        try r.carryOut(2)
        try r.journal(tuesday, "- 14:00 やって → 手順を直した")
        try r.user("\(wednesday)T09:00", "QRSってなに")
        let next = try #require(try r.start("\(wednesday)T13:00"))
        #expect(try r.submit(next, given(["where": "code"], id: 2, quote: "QRSってなに"), at: "\(wednesday)T13:05").contains("revert にする"))
        #expect(try r.submit(next, given(["where": "revert", "edits": [Any]()], id: 2, quote: "QRSってなに"), at: "\(wednesday)T13:06").hasPrefix("書いた"))
        #expect(r.bubbles.last?.text.contains("この提案で -14字") == true)
        try r.carryOut(3)
        #expect(r.text("CLAUDE.md") == rules)
    }

    @Test func whatHappenedBeforeTheFixDoesNotCountAgainstIt() throws {
        let r = try applied()
        try r.user("\(monday)T13:30", "XYZってなに")
        let id = try #require(try r.start("\(tuesday)T13:00"))
        let out = try r.submit(id, ["checks": [["id": 1, "applied": ["j1"], "recurred": [["id": "u1", "quote": "XYZってなに"]]]]], at: "\(tuesday)T13:05")
        #expect(out.contains("直す前のこと"))
    }

    @Test func aDeclinedProposalIsNotMadeAgain() throws {
        let r = try applied()
        try r.answer("今はいい")
        try r.user("\(tuesday)T09:00", "ABCってなに")
        let id = try #require(try r.start("\(tuesday)T13:00"))
        #expect(r.text(".kazami/self/material-\(id).md").contains("【断られた】略語を説明しない"))
        #expect(try r.submit(id, ["candidates": [candidate()]], at: "\(tuesday)T13:05").contains("もう出している"))
    }
}

@Suite struct UpdateNotesTests {
    @Test func aNoteGoesIntoTheUsersFileWithoutChangingTheRest() throws {
        let r = try Rig()
        try r.user("\(monday)T10:00", "ABCってなに")
        try r.journal(monday, "- 10:10 入れ替えて → 新しい版にした")
        let before = "---\ntype: Release Notes\ngenerated: { by: kazami/x, at: \"2026-03-01T09:00:00+09:00\" }\n---\n\n# ノート\n\n前書き at: \"x\"\n\n## 2026-03-02\n\n### 変わったこと\n- 前からの行\n\n### 準備中\n- 作成中\n\n\n## 2026-03-01\n\n### 変わったこと\n- 昨日の行\n"
        let file = r.home.url.appendingPathComponent("shared/kazami-update-notes.md")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try before.write(to: file, atomically: true, encoding: .utf8)
        let id = try #require(try r.start("\(monday)T13:00"))
        _ = try r.submit(id, ["changes": [["text": "新しい行", "evidence": [["id": "j1", "quote": "新しい版にした"]]]], "candidates": [candidate()]], at: "\(monday)T13:10")
        let after = r.text("shared/kazami-update-notes.md")
        #expect(after.contains("by: kazami/x, at: \"2026-03-02T13:10:00") && after.contains("前書き at: \"x\""))
        #expect(after.contains("- 前からの行\n- 新しい行\n\n### 準備中\n- 作成中\n\n### 昼に提案したこと\n- 略語を説明しない — "))
        #expect(after.hasSuffix("## 2026-03-01\n\n### 変わったこと\n- 昨日の行\n"))
    }

    @Test func theSecondMorningDoesNotTellWhatWasOldOnTheFirst() throws {
        let r = try Rig()
        let routine = r.home.url.appendingPathComponent("routines/morning-briefing.md")
        try "手順".write(to: routine, atomically: true, encoding: .utf8)
        try "# ノート\n\n## 2026-03-03\n\n### 変わったこと\n- 昨日の行\n\n## 2026-02-27\n\n### 変わったこと\n- 古い行\n"
            .write(to: try r.home.url.appendingPathComponent("shared/kazami-update-notes.md").creatingFolder(), atomically: true, encoding: .utf8)
        let first = try r.run(Templates.selfScriptPath, ["briefing", routine.path], at: "\(wednesday)T09:00")
        #expect(first.contains("- 昨日の行") && !first.contains("古い行"))
        #expect(try r.run(Templates.selfScriptPath, ["briefing", routine.path], at: "2026-03-05T09:00") == "")
    }

    @Test func theMorningBriefingTellsEachChangeOnceAndNothingToldAtNoon() throws {
        let r = try Rig()
        try r.user("\(monday)T10:00", "ABCってなに")
        try r.journal(monday, "- 10:10 入れ替えて → 新しい版にした")
        let routine = r.home.url.appendingPathComponent("routines/morning-briefing.md")
        try Routine(template: try #require(RoutineCatalog.template("morning-briefing")), enabled: true).text.write(to: routine, atomically: true, encoding: .utf8)
        let id = try #require(try r.start("\(monday)T13:00"))
        _ = try r.submit(id, ["changes": [["text": "新しい行", "evidence": [["id": "j1", "quote": "新しい版にした"]]]], "candidates": [candidate()]], at: "\(monday)T13:10")
        let brief = { (now: String) in try r.run(Templates.patrolScriptPath, ["task", "routine", "morning-briefing"], at: now) }
        let first = try brief("\(tuesday)T09:00")
        #expect(first.contains("- 新しい行") && !first.contains("略語を説明しない"))
        #expect(!(try brief("\(wednesday)T09:00")).contains("Kazami のアップデート"))
        try "- 別の行 kazami-update-notes.md".write(to: routine, atomically: true, encoding: .utf8)
        #expect(try r.run(Templates.selfScriptPath, ["briefing", routine.path], at: "\(wednesday)T09:00") == "")
    }
}
