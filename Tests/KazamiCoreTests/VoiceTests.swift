import Foundation
import Testing
@testable import KazamiCore

@Suite struct ShortcutTests {
    @Test func parsesModifiersAndKeys() {
        let s = Shortcut("ctrl+option+w")
        #expect(s?.keyCode == 0x0D)
        #expect(s?.modifiers == Shortcut.control | Shortcut.option)
        #expect(s?.display == "⌃⌥W")
        #expect(Shortcut("Cmd + Shift + Space")?.display == "⇧⌘Space")
        #expect(Shortcut("f5")?.modifiers == 0)
    }

    @Test func rejectsUnknownOrBareKeys() {
        #expect(Shortcut("ctrl+hyper+w") == nil)
        #expect(Shortcut("ctrl+option+?") == nil)
        #expect(Shortcut("w") == nil)
        #expect(Shortcut("") == nil)
    }

    @Test func voiceSettingsDefaultAndDecode() throws {
        let v = try JSONDecoder().decode(AgentConfig.self, from: Data(#"{"voice":{"silenceSeconds":30}}"#.utf8)).voice
        #expect(v.silenceSeconds == 30)
        #expect(v.shortcut == "ctrl+option+w")
        #expect(try JSONDecoder().decode(AgentConfig.self, from: Data("{}".utf8)).voice == VoiceSettings())
    }
}

@Suite struct VoiceSessionStateTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

    @Test func joinsFinalsAndSendsAfterAPause() {
        var v = VoiceSessionState(settings: VoiceSettings(), startedAt: t0)
        #expect(v.cue(at: t0) == .listening)
        v.heard("今日の", isFinal: false, at: at(1))
        #expect(v.cue(at: at(1)) == .hearing)
        v.heard("今日の予定を教えて。", isFinal: true, at: at(2))
        #expect(v.tick(at: at(2.9)).isEmpty)
        v.heard("それから", isFinal: false, at: at(2.95))
        #expect(v.tick(at: at(4)).isEmpty)
        v.heard("それからメモも。", isFinal: true, at: at(4))
        #expect(v.tick(at: at(5.1)) == [.send("今日の予定を教えて。それからメモも。")])
        #expect(v.cue(at: at(5.2)) == .sent)
        #expect(v.cue(at: at(8)) == .listening)
        #expect(v.tick(at: at(6)).isEmpty)
    }

    @Test func endsAfterSilence() {
        var v = VoiceSessionState(settings: VoiceSettings(silenceSeconds: 90), startedAt: t0)
        #expect(v.tick(at: at(89)).isEmpty)
        v.heard("あ", isFinal: false, at: at(60))
        v.heard("", isFinal: true, at: at(61))
        #expect(v.tick(at: at(140)).isEmpty)
        #expect(v.tick(at: at(150)) == [.end(.silence)])
    }

    @Test func stableVolatileTextGoesOutBeforeTheFinal() {
        var v = VoiceSessionState(settings: VoiceSettings(), startedAt: t0)
        v.heard("今日の予定を", isFinal: false, at: at(1))
        v.heard("今日の予定を教えてください", isFinal: false, at: at(2))
        #expect(v.tick(at: at(2.9)).isEmpty)
        #expect(v.tick(at: at(3)) == [.send("今日の予定を教えてください")])
        #expect(v.tick(at: at(4)).isEmpty)
        v.heard("今日の予定を教えてください。", isFinal: true, at: at(6))
        #expect(v.pendingText.isEmpty)
        #expect(v.tick(at: at(8)).isEmpty)
    }

    @Test func onlyTheContinuationFollowsAnEarlySend() {
        var v = VoiceSessionState(settings: VoiceSettings(), startedAt: t0)
        v.heard("資料を確認して", isFinal: false, at: at(1))
        #expect(v.tick(at: at(2)) == [.send("資料を確認して")])
        v.heard("資料を確認して、それから議事録も", isFinal: false, at: at(3))
        #expect(v.pendingText == "それから議事録も")
        v.heard("資料を確認して、それから議事録もお願い。", isFinal: true, at: at(5))
        #expect(v.tick(at: at(6)) == [.send("それから議事録もお願い。")])
    }

    @Test func aCorrectedFinalIsReportedNotResent() {
        var v = VoiceSessionState(settings: VoiceSettings(), startedAt: t0)
        v.heard("明日の会議です", isFinal: false, at: at(1))
        #expect(v.tick(at: at(2)) == [.send("明日の会議です")])
        v.heard("明後日の会議です。", isFinal: true, at: at(4))
        #expect(v.pendingText.isEmpty)
        #expect(v.tick(at: at(5)) == [.reheard("明後日の会議です。")])
        #expect(v.tick(at: at(6)).isEmpty)
    }

    @Test func stopFlushesWhatWasHeard() {
        var v = VoiceSessionState(settings: VoiceSettings(), startedAt: t0)
        v.heard("メモして。", isFinal: true, at: at(1))
        v.heard("あとで", isFinal: false, at: at(1.2))
        #expect(v.stop(at: at(1.3)) == [.send("メモして。あとで"), .end(.user)])
        var empty = VoiceSessionState(settings: VoiceSettings(), startedAt: t0)
        #expect(empty.stop(at: at(1)) == [.end(.user)])
    }
}

@Suite struct UtterancePauseTests {
    let pause = UtterancePause()

    // Endings as SpeechTranscriber wrote them for `say -v Kyoko` recordings.
    @Test(arguments: [
        ("今日の予定を教えてください。", UtterancePause.Ending.closed),
        ("カレンダーを見て空いてる時間を探しておいて。", .closed),
        ("これってどうなってる ？", .closed),
        ("明日の会議の資料を確認して", .closed),
        ("お願いします", .closed),
        ("メモをまとめて、それから", .open),
        ("えーと、あ", .unclear),
        ("えーと、あの", .open),
        ("昨日のレビューの件なんだけど", .open),
        ("それとさっきのプルリクエストが", .open),
        ("資料を見て", .open),
        ("資料を確認して、", .open),
        ("で、次は", .unclear),
        ("昨日のレビューの件なんだけど。", .open),
        ("えーと、あの。", .open),
        ("資料を見て。", .closed),
        ("で、次は。", .closed),
        ("いつ終わりそう。", .closed),
    ])
    func classifiesTranscriptEndings(text: String, expected: UtterancePause.Ending) {
        #expect(pause.ending(of: text) == expected)
    }

    @Test func waitsFollowTheEnding() {
        #expect(pause.wait(for: "お願いします") == 1.0)
        #expect(pause.wait(for: "なんだけど") == 4.0)
        #expect(pause.wait(for: "で、次は") == 2.0)
    }

    @Test func rulesAndWaitsComeFromKazamiJSON() throws {
        let v = try JSONDecoder().decode(VoiceSettings.self, from: Data(#"{"pause":{"openSeconds":6,"closedEndings":["じゃん"]}}"#.utf8))
        #expect(v.pause.openSeconds == 6)
        #expect(v.pause.closedSeconds == 1.0)
        #expect(v.pause.ending(of: "いいじゃん") == .closed)
        #expect(v.pause.ending(of: "お願いします") == .unclear)
    }

    @Test func sessionWaitsLongerForAnOpenSentence() {
        let t0 = Date(timeIntervalSince1970: 0)
        var v = VoiceSessionState(settings: VoiceSettings(), startedAt: t0)
        v.heard("昨日のレビューの件なんだけど", isFinal: true, at: t0)
        #expect(v.tick(at: t0.addingTimeInterval(3.9)).isEmpty)
        v.heard("いつ終わる？", isFinal: true, at: t0.addingTimeInterval(3.95))
        #expect(v.tick(at: t0.addingTimeInterval(4.5)).isEmpty)
        #expect(v.tick(at: t0.addingTimeInterval(4.96)) == [.send("昨日のレビューの件なんだけどいつ終わる？")])
    }
}
