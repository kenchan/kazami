import Foundation
import Testing
@testable import KazamiCore

/// The app reads Support/<language>.lproj from its bundle. `swift test` has no such bundle, so the code gives
/// its keys there, which are the English texts, and these tests read the files.
@Suite struct LocalizationTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func bundle(_ language: String) throws -> Bundle {
        try #require(Bundle(url: root.appendingPathComponent("Support/\(language).lproj")))
    }

    static func table(_ file: String) throws -> [String: Any] {
        try #require(NSDictionary(contentsOf: root.appendingPathComponent("Support/\(file)")) as? [String: Any])
    }

    /// Every key with its Japanese text or, for one that changes with a number, its Japanese forms.
    static func japanese() throws -> [String: [String]] {
        let texts = try table("ja.lproj/Localizable.strings").mapValues { [$0 as? String ?? ""] }
        return texts.merging(try plurals("ja").mapValues { Array($0.values) }) { $0 + $1 }
    }

    static func plurals(_ language: String) throws -> [String: [String: String]] {
        try table("\(language).lproj/Localizable.stringsdict").mapValues { entry in
            let forms = try #require((entry as? [String: Any])?["options"] as? [String: String])
            return forms.filter { !$0.key.hasPrefix("NSString") }
        }
    }

    /// What the compiler found in the sources: `make test` has it write that down.
    static func keysInCode() throws -> Set<String> {
        struct Found: Decodable {
            struct Entry: Decodable { let key: String }
            let source: String
            let tables: [String: [Entry]]
        }
        let folder = try #require(ProcessInfo.processInfo.environment["KAZAMI_STRINGS"], "run the tests with make test")
        let sources = Set(try swiftFiles("Sources").map(\.path))
        let found = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil)
            .map { try JSONDecoder().decode(Found.self, from: Data(contentsOf: $0)) }.filter { sources.contains($0.source) }
        // The two main.swift write the same file, so one is always missing.
        let missing = sources.subtracting(found.map(\.source)).filter { !$0.hasSuffix("/main.swift") }
        #expect(missing.sorted() == [], "run swift package clean, then make test")
        return Set(found.flatMap { $0.tables.values.joined().map(\.key) })
    }

    static func swiftFiles(_ folder: String) throws -> [URL] {
        let files = try #require(FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil))
        return files.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    }

    static let specifier = #/%(?:(\d+)\$)?(@|lld|d)/#

    /// The kinds of the values a text takes, in the order they are given.
    static func values(_ text: String) -> [String] {
        text.matches(of: specifier).enumerated()
            .map { (Int($1.output.1 ?? "") ?? $0 + 1, String($1.output.2)) }.sorted { $0.0 < $1.0 }.map(\.1)
    }

    @Test func everyTextInTheCodeHasAJapaneseOneAndNoneIsLeftOver() throws {
        let code = try Self.keysInCode().filter { !$0.replacing(Self.specifier, with: "").allSatisfy { " —…".contains($0) } }
        let japanese = Set(try Self.japanese().keys)
        #expect(!code.isEmpty)
        #expect(code.subtracting(japanese).sorted() == [], "not in ja.lproj")
        #expect(japanese.subtracting(code).sorted() == [], "in ja.lproj, but not in the code")
    }

    @Test func aTranslationTakesTheSameValues() throws {
        for (key, texts) in try Self.japanese() {
            for text in texts { #expect(!text.isEmpty && Self.values(text) == Self.values(key), "\(key)") }
        }
    }

    @Test func aTextThatChangesWithANumberIsInBothLanguages() throws {
        #expect(try Set(Self.plurals("en").keys) == Set(Self.plurals("ja").keys))
        #expect(try Set(Self.table("en.lproj/InfoPlist.strings").keys) == Set(Self.table("ja.lproj/InfoPlist.strings").keys))
        let en = try Self.bundle("en"), ja = try Self.bundle("ja")
        #expect([1, 2].map { String(localized: "Unanswered · \($0) options", bundle: en, locale: Locale(identifier: "en")) } == ["Unanswered · 1 option", "Unanswered · 2 options"])
        #expect([1, 2].map { String(localized: "Unanswered · \($0) options", bundle: ja) } == ["未返信・選択肢 1つ", "未返信・選択肢 2つ"])
    }

    @Test func thePermissionTextsAreInTheMainFileToo() throws {
        let main = try Self.table("Info.plist")
        #expect(main["CFBundleDevelopmentRegion"] as? String == "en" && main["CFBundleLocalizations"] as? [String] == ["en", "ja"])
        for (key, text) in try Self.table("en.lproj/InfoPlist.strings") { #expect(main[key] as? String == text as? String) }
        #expect(main.keys.filter { $0.hasSuffix("UsageDescription") }.sorted() == (try Self.table("ja.lproj/InfoPlist.strings")).keys.sorted())
    }

    /// Files that also hold what the agents read, which stays Japanese, or the words of the voice input.
    static let withJapanese: Set = ["AgentHome", "ChildTemplates", "Choices", "Heartbeat", "Improve", "Patrol", "PatrolTemplates", "Reload", "ReplyTarget", "RestartTemplates",
                                    "Routines", "SelfImprove", "SelfTemplates", "SharedTemplates", "TaskTemplates", "Voice", "WatchOffer", "WatchTemplates"]

    @Test func noJapaneseIsLeftInTheCodeOfTheScreen() throws {
        let core = try Self.swiftFiles("Sources/KazamiCore").filter { !Self.withJapanese.contains($0.deletingPathExtension().lastPathComponent) }
        let app = try Self.swiftFiles("Sources/Kazami")
        #expect(!app.isEmpty && !core.isEmpty)
        for file in app + core {
            for (number, line) in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").enumerated() {
                let code = line.replacing(#/(^|\s)//.*$/#, with: "")
                #expect(!code.contains(#/[ぁ-ゖァ-ヺ一-龥]/#), "\(file.lastPathComponent):\(number + 1)")
            }
        }
        for error in [HomeError.unreadableSettings("x"), .unreadableClaudeMD("x"), .unreadableConfig("x"), .unreadableRoutine("x")] {
            #expect(error.localizedDescription.hasPrefix("Cannot read x"))
        }
    }

    @Test func textsPutTogetherReadRightInJapanese() throws {
        let ja = try Self.bundle("ja")
        #expect(String(localized: "Answer to “\("どっち？")”, asked at \("12:03")", bundle: ja) == "12:03 に聞いた「どっち？」への返事")
        let ran = [String(localized: "Waiting \("10:00")", bundle: ja), String(localized: "Routines \("10:00")", bundle: ja)].joined(separator: String(localized: ", ", bundle: ja))
        #expect(String(localized: "Patrol agents last ran: \(ran)", bundle: ja) == "見回りの係が最後に動いた時刻: 待ち 10:00・ルーチン 10:00")
        #expect(String(localized: "\("build") failed (\("exit 2"))", bundle: ja) == "build が失敗して終わった（exit 2）")
        #expect(String(localized: "\("build") stopped midway (\("signal 15"))", bundle: ja) == "build が途中で止まった（signal 15）")
        #expect(String(localized: "\("hc") failed (exit \(Int32(2))): \("x")", bundle: ja) == "hc が失敗しました (exit 2): x")
        #expect(String(localized: "Could not bring \("t1") to the front: \("x")", bundle: ja) == "t1 を前に出せませんでした: x")
        #expect(String(localized: "Routine · \("朝のまとめ")", bundle: ja) == "ルーチン・朝のまとめ" && String(localized: "Turned on: \("a・b")", bundle: ja) == "有効にした: a・b")
        #expect(String(localized: " (\("example.com"))", bundle: ja) == "（example.com）")
    }

    /// The routines' titles and summaries go to the agents in Japanese, from the code.
    @Test func aRoutineHasTheSameJapaneseOnTheScreenAsForTheAgents() throws {
        let japanese = try Self.table("ja.lproj/Localizable.strings") as? [String: String]
        for t in RoutineCatalog.all {
            #expect(japanese?[t.name.key] == t.title && japanese?[t.about.key] == t.summary)
            #expect([t.title, t.name.key].map(Patrol.name(ofTitle:)) == [t.name.key, t.name.key])
        }
        for kind in PatrolKind.allCases { #expect(japanese?[kind.name] == kind.title) }
        #expect(japanese?["Self-improvement"] == PatrolRequest.selfImproveTitle)
        #expect(japanese?["Do it"] == Patrol.acceptReply && japanese?["Not now"] == Patrol.declineReply && japanese?["Action: "] == Patrol.actionLabel)
    }

    @Test func whatIsKeptAndSentStaysJapaneseWhileTheScreenIsEnglish() {
        #expect([Patrol.acceptReply, Patrol.declineReply].map(Patrol.shown(answer:)) == ["Do it", "Not now"])
        let turnedOn = Patrol.enabledReply(["朝のブリーフィング", "Meeting prep", "自分のルーチン"])
        #expect(turnedOn == "有効にした: 朝のブリーフィング・Meeting prep・自分のルーチン")
        #expect(Patrol.shown(answer: turnedOn) == "Turned on: Morning briefing, Meeting prep, 自分のルーチン")
        #expect(Patrol.enabledReply([]) == "今はいい")
        #expect(Patrol.shown(answer: "半分だけ・あとで") == "半分だけ・あとで")
        #expect(["取り消せない", "外に出る・取り消せない"].map(Patrol.shown(note:)) == ["cannot be undone", "leaves this Mac, cannot be undone"])
        #expect(ReplyTarget.parse("[返事の宛先] 12:03 に聞いた「A「B」？」への返事（q:3f#1）\nはい")?.shownLabel == "Answer to “A「B」？”, asked at 12:03")
        #expect(ReplyTarget(ref: "x", label: "別の形", body: "").shownLabel == "別の形")
    }
}
