import Foundation
import Testing
@testable import WingCore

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
        #expect(v.tick(at: at(3)).isEmpty)
        v.heard("それから", isFinal: false, at: at(3.2))
        #expect(v.tick(at: at(4)).isEmpty)
        v.heard("それからメモも。", isFinal: true, at: at(4))
        #expect(v.tick(at: at(5.6)) == [.send("今日の予定を教えて。それからメモも。")])
        #expect(v.cue(at: at(5.7)) == .sent)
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

    @Test func stopFlushesWhatWasHeard() {
        var v = VoiceSessionState(settings: VoiceSettings(), startedAt: t0)
        v.heard("メモして。", isFinal: true, at: at(1))
        v.heard("あとで", isFinal: false, at: at(1.2))
        #expect(v.stop(at: at(1.3)) == [.send("メモして。あとで"), .end(.user)])
        var empty = VoiceSessionState(settings: VoiceSettings(), startedAt: t0)
        #expect(empty.stop(at: at(1)) == [.end(.user)])
    }
}
