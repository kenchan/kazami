import Foundation
import Testing
@testable import KazamiCore

@Suite struct QuestionMarkerTests {
    static let noon = Date(timeIntervalSince1970: 1_800_000_000)

    private func agent(_ id: String, _ text: String) -> TranscriptEntry {
        .message(ChatMessage(id: id, speaker: .agent, text: text, timestamp: Self.noon))
    }

    private func user(_ id: String, _ text: String) -> TranscriptEntry {
        .message(ChatMessage(id: id, speaker: .user, text: text, timestamp: Self.noon))
    }

    private func state(_ c: Conversation, _ id: String, records: QuestionRecords = QuestionRecords(), now: Date = noon) -> QuestionState? {
        c.messages.first { $0.id == id }.flatMap { c.questionState(of: $0, records: records, now: now) }
    }

    // MARK: - reading the markers

    @Test func theMarkersTellAQuestionFromASuggestion() {
        let question = Choices.parse("どうする？\n【選択肢】\n- A\n- B")
        #expect(question?.isSuggestion == false && question?.continuesEarlier == false)
        let suggestion = Choices.parse("片づけた。次に進める？\n【次の一手】\n- 進める\n- 今はいい")
        #expect(suggestion?.isSuggestion == true && suggestion?.continuesEarlier == false)
        #expect(suggestion?.body == "片づけた。次に進める？" && suggestion?.options == ["進める", "今はいい"])
    }

    @Test(arguments: ["【選択肢】前の問いの続き", " 【選択肢】 前の問いの続き ", "【選択肢】（前の問いの続き）", "【選択肢】：前の問いの続き"])
    func aQuestionAskedAgainSaysSoAfterItsMarker(line: String) {
        let c = Choices.parse("改めて、どうする？\n\(line)\n- A")
        #expect(c?.continuesEarlier == true && c?.options == ["A"])
    }

    @Test func otherWordsAfterAMarkerMakeNoOptions() {
        #expect(Choices.parse("【選択肢】はこちら\n- A") == nil)
        #expect(Choices.parse("【次の一手】前の問いの続き\n- A") == nil)
    }

    // MARK: - a question asked again

    @Test func aQuestionAskedAgainReplacesTheOneBeforeIt() {
        var c = Conversation()
        c.apply([agent("a", "どこにする？\n【選択肢】\n- A\n- B"), agent("b", "いつ送る？\n【選択肢】\n- 今日\n- 明日"),
                 agent("s", "ほかも見る？\n【次の一手】\n- 見る"), agent("c", "今日の何時に送る？\n【選択肢】前の問いの続き\n- 15時\n- 17時")])
        #expect(state(c, "a") == .open)
        #expect(state(c, "b") == .replaced)
        #expect(state(c, "s") == .open)
        #expect(state(c, "c") == .open)
    }

    @Test func askingAgainWithNothingBeforeItIsJustAQuestion() {
        var c = Conversation()
        c.apply([agent("a", "どこにする？\n【選択肢】前の問いの続き\n- A")])
        #expect(state(c, "a") == .open)
    }

    @Test func askingOnFromAnAnsweredQuestionLeavesTheOlderOneOpen() {
        var c = Conversation()
        c.apply([agent("a", "どこにする？\n【選択肢】\n- A"), agent("b", "いつ送る？\n【選択肢】\n- 今日"), user("u", "今日"),
                 agent("c", "今日の何時に送る？\n【選択肢】前の問いの続き\n- 15時")])
        let records = QuestionRecords(answers: ["b": .init(answer: "今日", sent: "今日")])
        #expect(state(c, "a", records: records) == .open)
        #expect(state(c, "b", records: records) == .answered("今日"))
    }

    // MARK: - a question taken back

    @Test(arguments: ["「いつ送る?」", "「いつ送る？」。", "いつ送る？", "「**いつ送る？**」", "「いつ送る？」（決まったので）", "「いつ送る？」（「今日」に決まった）"])
    func aQuoteThatDiffersOnlyInItsMarksStillFindsTheQuestion(quoted: String) {
        var c = Conversation()
        c.apply([agent("a", "いつ送る？\n【選択肢】\n- 今日"), agent("b", "【取り下げ】\(quoted)")])
        #expect(state(c, "a") == .withdrawn)
    }

    @Test(arguments: ["「A」と「B」どっち？", "「「A」と「B」どっち？」"])
    func aQuestionWithQuotesInItIsFound(quoted: String) {
        var c = Conversation()
        c.apply([agent("a", "「A」と「B」どっち？\n【選択肢】\n- A"), agent("b", "【取り下げ】\(quoted)")])
        #expect(state(c, "a") == .withdrawn)
    }

    @Test(arguments: [
        "こう書きます。\n```\n【取り下げ】「いつ送る？」\n```", "こう書きます。\n~~~\n【取り下げ】「いつ送る？」\n~~~",
        "````\n```\n```\n【取り下げ】「いつ送る？」\n````", "````\n```\n【取り下げ】「いつ送る？」\n````",
        "- ```\n  【取り下げ】「いつ送る？」\n  ```", "```\n【取り下げ】「いつ送る？」",
    ])
    func aLineInACodeBlockTakesNothingBackAndShows(reply: String) {
        var c = Conversation()
        c.apply([agent("a", "いつ送る？\n【選択肢】\n- 今日"), agent("b", reply)])
        #expect(state(c, "a") == .open)
        #expect(c.messages.last?.text == reply)
    }

    @Test(arguments: ["「main に入れる？」の件、明日にする？", "「「main に入れる？」の件、明日にする？」"])
    func aQuestionThatQuotesAnotherLeavesThatOneOpen(quoted: String) {
        var c = Conversation()
        c.apply([
            agent("a", "main に入れる？\n【選択肢】\n- はい"),
            agent("b", "「main に入れる？」の件、明日にする？\n【選択肢】\n- はい"),
            agent("c", "【取り下げ】\(quoted)"),
        ])
        #expect(state(c, "a") == .open && state(c, "b") == .withdrawn)
    }

    @Test(arguments: ["```\nls\n```", "```ls```", "~~~\n```\n~~~", "````\n```\n````"])
    func aQuestionIsTakenBackAfterACodeBlock(block: String) {
        var c = Conversation()
        c.apply([agent("a", "いつ送る？\n【選択肢】\n- 今日"), agent("b", block + "\n【取り下げ】「いつ送る？」")])
        #expect(state(c, "a") == .withdrawn)
    }

    @Test func theLongestQuestionALineCanQuoteIsTheOneTakenBack() {
        var c = Conversation()
        c.apply([
            agent("a", "A\n【選択肢】\n- はい"),
            agent("b", "A」と「B\n【選択肢】\n- はい"),
            agent("c", "【取り下げ】「A」と「B」（決まった）"),
        ])
        #expect(state(c, "a") == .open && state(c, "b") == .withdrawn)
    }

    @Test func aLongLineOfClosingQuotesIsReadInAFewWaysOnly() {
        let line = "【取り下げ】「" + String(repeating: "あ」", count: 5000)
        #expect(Withdrawal.lines(in: line).map(\.readings.count) == [10])
    }

    @Test func aLongReplyTakesBackAFewQuestionsOnly() {
        let reply = Array(repeating: "【取り下げ】「いつ送る？」", count: 5000).joined(separator: "\n")
        #expect(Withdrawal.lines(in: reply).count == 200)
    }

    @Test func aLongQuestionIsKeptShortAndStillTakenBack() {
        let line = String(repeating: "あ", count: 300_000) + "？"
        var c = Conversation()
        c.apply([agent("a", line + "\n【選択肢】\n- はい")])
        #expect(c.questionIDs.count == 2 && c.questionIDs.keys.allSatisfy { $0.count <= 1000 })
        c.apply([agent("b", "【取り下げ】「\(ReplyTarget.cut(line))」")])
        #expect(state(c, "a") == .withdrawn)
    }

    @Test func aQuoteWithManyQuotesInItsNoteIsFound() {
        var c = Conversation()
        let note = String(repeating: "「b」", count: 12)
        c.apply([agent("a", "いつ送る？\n【選択肢】\n- 今日"), agent("b", "【取り下げ】「いつ送る？」（\(note)）")])
        #expect(state(c, "a") == .withdrawn)
    }

    @Test func aBoldQuestionWithANoteUnderItIsTakenBack() {
        var c = Conversation()
        c.apply([agent("a", "**main に入れる？**\n補足。\n【選択肢】\n- はい"), agent("b", "【取り下げ】「main に入れる？」")])
        #expect(state(c, "a") == .withdrawn)
    }

    @Test func aQuestionTakenBackIsNotReplacedByALaterOne() {
        var c = Conversation()
        c.apply([agent("a", "いつ送る？\n【選択肢】\n- 今日"), agent("b", "【取り下げ】「いつ送る？」"), agent("c", "誰に送る？\n【選択肢】前の問いの続き\n- 全員")])
        #expect(state(c, "a") == .withdrawn)
    }

    @Test func aQuestionAskedWithAnAsciiMarkIsFoundToo() {
        var c = Conversation()
        c.apply([agent("a", "いつ送る?\n【選択肢】\n- 今日"), agent("b", "【取り下げ】「いつ送る？」")])
        #expect(state(c, "a") == .withdrawn)
    }

    @Test func takingAQuestionBackUnderTheOptionsKeepsThem() {
        var c = Conversation()
        c.apply([agent("a", "main に入れる？\n【選択肢】\n- 入れる"), agent("b", "いつ送る？\n【選択肢】\n- 今日\n- 明日\n【取り下げ】「main に入れる？」")])
        #expect(state(c, "a") == .withdrawn)
        #expect(state(c, "b") == .open)
        #expect(Choices.parse(c.messages[1].text)?.options == ["今日", "明日"])
        #expect(Choices.parse(c.messages[1].text)?.body == "いつ送る？")
    }

    @Test func theLineThatTakesAQuestionBackIsNotQuotedAsAQuestion() {
        #expect(ReplyTarget.quote("入れておいた。\n【取り下げ】「main に入れる？」") == "入れておいた。")
        #expect(ReplyTarget.quote("次に進める？\n【取り下げ】「main に入れる？」") == "次に進める？")
    }

    @Test func aWithdrawnQuestionIsTheOneQuoted() {
        var c = Conversation()
        c.apply([agent("a", "候補は3つ。\n**`main`** に入れる？\n【選択肢】\n- 入れる"), agent("b", "いつ送る？\n【選択肢】\n- 今日"),
                 agent("c", "入れておいた。\n【取り下げ】「main に入れる？」")])
        #expect(state(c, "a") == .withdrawn)
        #expect(state(c, "b") == .open)
    }

    @Test func aLongQuestionIsFoundWholeOrAsTheAppCutsIt() {
        let long = String(repeating: "長", count: 80) + "？"
        for quoted in [long, ReplyTarget.quote(long)] {
            var c = Conversation()
            c.apply([agent("a", "\(long)\n【選択肢】\n- A"), agent("b", "【取り下げ】「\(quoted)」")])
            #expect(state(c, "a") == .withdrawn)
        }
    }

    @Test func onlyTheAgentsOwnLineTakesAQuestionBack() {
        var c = Conversation()
        c.apply([agent("a", "いつ送る？\n【選択肢】\n- 今日"),
                 .message(ChatMessage(id: "p", speaker: .peer("t2 x"), text: "【取り下げ】「いつ送る？」", timestamp: Self.noon)),
                 user("u", "【取り下げ】「いつ送る？」"),
                 agent("b", "「【取り下げ】「いつ送る？」」と書くと取り下げられる"), agent("c", "【取り下げ】「いつ？」"), agent("d", "【取り下げ】")])
        #expect(state(c, "a") == .open)
    }

    @Test func aQuestionAskedInTheSameReplyIsNotTakenBack() {
        var c = Conversation()
        c.apply([agent("a", "いつ送る？\n【選択肢】\n- 今日"), agent("b", "【取り下げ】「いつ送る？」\nいつ送る？\n【選択肢】\n- 明日")])
        #expect(state(c, "a") == .withdrawn)
        #expect(state(c, "b") == .open)
    }

    /// The last reply as the chat has it, after the question 「いつ送る？」.
    private func shown(_ reply: String) -> String? {
        var c = Conversation()
        c.apply([agent("a", "いつ送る？\n【選択肢】\n- 今日"), agent("b", reply)])
        return c.messages.last?.text
    }

    @Test(arguments: [
        ("【取り下げ】「いつ送る？」\n\n送った。", "送った。"),
        ("送った。\n\n【取り下げ】「いつ送る？」", "送った。"),
        ("送った。\n\n【取り下げ】「いつ送る？」\n", "送った。"),
        ("送った。\n\n【取り下げ】「いつ送る？」\n\n次へ。", "送った。\n\n次へ。"),
        ("送った。\n  【取り下げ】「いつ送る？」 \n次へ。", "送った。\n次へ。"),
        ("送った。\n【取り下げ】いつ送る?\n次へ。", "送った。\n次へ。"),
        ("送った。\n【取り下げ】「**いつ送る？**」。\n次へ。", "送った。\n次へ。"),
        ("送った。\n【取り下げ】「いつ送る？」\n\n次へ。", "送った。\n\n次へ。"),
        ("送った。\n\n【取り下げ】「いつ送る？」\n\n【取り下げ】「いつ送る？」\n\n次へ。", "送った。\n\n次へ。"),
        ("一\n\n\n二\n【取り下げ】「いつ送る？」", "一\n\n\n二"),
        ("誰に？\n【選択肢】\n- 全員\n\n【取り下げ】「いつ送る？」", "誰に？\n【選択肢】\n- 全員"),
        ("誰に？\n【選択肢】\n【取り下げ】「いつ送る？」\n- 全員", "誰に？\n【選択肢】\n- 全員"),
    ])
    func theLineThatTookAQuestionBackDoesNotShow(reply: String, expected: String) {
        #expect(shown(reply) == expected)
    }

    @Test(arguments: [
        "こう書く。\n```\n【取り下げ】「いつ送る？」\n```", "> 【取り下げ】「いつ送る？」", "- 【取り下げ】「いつ送る？」",
        "「【取り下げ】「いつ送る？」」と書く。", "送った。\n\n【取り下げ】「どこに送る？」\n\n次へ。", "【取り下げ】",
    ])
    func aLineThatTakesNothingBackShowsAsWritten(reply: String) {
        #expect(shown(reply) == reply)
    }

    @Test(arguments: [
        "「いつ送る？」（決まった）", "「いつ送る？」 明日送る。", "「いつ送る？」「明日」", "「いつ送る？」" + String(repeating: " ", count: 1000) + "明日送る。",
    ])
    func aLineThatSaysMoreThanTheQuestionShows(quoted: String) {
        let reply = "【取り下げ】\(quoted)"
        var c = Conversation()
        c.apply([agent("a", "いつ送る？\n【選択肢】\n- 今日"), agent("b", reply)])
        #expect(state(c, "a") == .withdrawn)
        #expect(c.shownMessages.last?.text == reply)
    }

    @Test func aLineLongerThanWhatIsReadOfItShows() {
        let line = String(repeating: "あ", count: 1000)
        var c = Conversation()
        c.apply([agent("a", line + "\n【選択肢】\n- はい"), agent("b", "【取り下げ】\(line)明日送る。")])
        #expect(c.shownMessages.last?.id == "b")
    }

    @Test func aLineAfterACodeBlockGoes() {
        #expect(shown("~~~\nls\n~~~\n【取り下げ】「いつ送る？」") == "~~~\nls\n~~~")
    }

    @Test func onlyTheLinesThatFoundAQuestionGo() {
        #expect(shown("【取り下げ】「いつ送る？」\n【取り下げ】「どこに送る？」") == "【取り下げ】「どこに送る？」")
    }

    @Test func aLineForAQuestionThatHasItsAnswerDoesNotShowEither() {
        var c = Conversation()
        c.apply([agent("a", "いつ送る？\n【選択肢】\n- 今日"), user("u", "今日"), agent("b", "送った。\n【取り下げ】「いつ送る？」")])
        #expect(c.messages.last?.text == "送った。")
    }

    @Test func aReplyThatOnlyTakesAQuestionBackHasNoBubbleAndIsNoArrival() {
        var c = Conversation()
        c.apply([agent("a", "いつ送る？\n【選択肢】\n- 今日")])
        let arrived = c.arrived
        c.apply([agent("b", "【取り下げ】「いつ送る？」")])
        #expect(state(c, "a") == .withdrawn)
        #expect(c.shownMessages.map(\.id) == ["a"] && c.arrived == arrived)
        #expect(c.messages.last?.id == "b")
        c.apply([agent("b", "【取り下げ】「いつ送る？」")])
        #expect(c.messages.count == 2)
    }

    // MARK: - a suggestion talked past

    @Test func aSuggestionFoldsWhenTheUserTalksOnAndAQuestionDoesNot() {
        var c = Conversation()
        c.apply([agent("q", "どこにする？\n【選択肢】\n- A"), agent("s", "次に進める？\n【次の一手】\n- 進める"),
                 .message(ChatMessage(id: "p", speaker: .peer("t2 x"), text: "報告", timestamp: Self.noon))])
        #expect(state(c, "s") == .open)
        let id = c.addPending("別の話")
        #expect(state(c, "s") == .passed)
        c.markFailed(id, reason: "blocked")
        #expect(state(c, "s") == .open)
        c.apply([user("u", "別の話")])
        #expect(state(c, "s") == .passed)
        #expect(state(c, "q") == .open)
    }

    // MARK: - what still wins

    @Test func anAnswerOrAClosingWinsOverBeingSetAside() {
        var c = Conversation()
        c.apply([agent("a", "いつ送る？\n【選択肢】\n- 今日"), agent("b", "【取り下げ】「いつ送る？」"), user("u", "今日")])
        #expect(state(c, "a", records: QuestionRecords(answers: ["a": .init(answer: "今日", sent: "今日")])) == .answered("今日"))
        #expect(state(c, "a", records: QuestionRecords(closed: ["a"])) == .closed)
    }

    @Test func aDayEndsAQuestionSetAsideToo() {
        var c = Conversation()
        c.apply([agent("a", "いつ送る？\n【選択肢】\n- 今日"), agent("b", "【取り下げ】「いつ送る？」")])
        #expect(state(c, "a", now: Self.noon.addingTimeInterval(24 * 3600 + 1)) == .expired)
    }

    @Test func questionsSetAsideStillTakeAnAnswer() {
        for s in [QuestionState.open, .replaced, .withdrawn, .passed] { #expect(s.takesAnswer) }
        for s in [QuestionState.answered("A"), .closed, .expired] { #expect(!s.takesAnswer) }
    }

    @Test func whatTheBubbleShowsOfTheOptions() {
        #expect(QuestionState.open.options(latest: true, expanded: false, writing: false) == .answerable)
        #expect(QuestionState.open.options(latest: false, expanded: false, writing: false) == .folded)
        #expect(QuestionState.open.options(latest: false, expanded: true, writing: false) == .answerable)
        #expect(QuestionState.open.options(latest: false, expanded: false, writing: true) == .answerable)
        for s in [QuestionState.replaced, .withdrawn, .passed] {
            #expect(s.options(latest: true, expanded: false, writing: false) == .folded)
            #expect(s.options(latest: true, expanded: true, writing: false) == .answerable)
            #expect(s.options(latest: true, expanded: false, writing: true) == .answerable)
        }
        for s in [QuestionState.answered("A"), .closed, .expired] {
            #expect(s.options(latest: true, expanded: false, writing: true) == .folded)
            #expect(s.options(latest: true, expanded: true, writing: false) == .readOnly)
        }
    }

    // MARK: - the rules in the home

    @Test func theRulesNameTheMarkersTheAppReads() {
        #expect(Choices.parse("どうする？\n\(Choices.marker)\(Choices.continuation)\n- A")?.continuesEarlier == true)
        for text in ["「【選択肢】」", "「【次の一手】」", "「【選択肢】前の問いの続き」", "「【取り下げ】「問いの文」」"] {
            #expect(Templates.nextActionRules.contains(text))
        }
    }

    @Test(arguments: [(Templates.legacyChoiceRule, Templates.choiceRules), (Templates.legacyAskRule, Templates.askRules)])
    func aHomeWithTheOldLineGetsTheNewOnesAndKeepsTheRest(oldRule: String, newRules: String) throws {
        let home = AgentHome(url: FileManager.default.temporaryDirectory.appendingPathComponent("kazami-marks-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: home.url) }
        try home.ensure()
        let file = home.url.appendingPathComponent("CLAUDE.md")
        let new = try String(contentsOf: file, encoding: .utf8)
        let old = new.replacingOccurrences(of: newRules, with: oldRule)
        #expect(old != new)
        try (old + "\n## 自分の決まり\n- 朝は短く\n").write(to: file, atomically: true, encoding: .utf8)
        try home.ensure()
        #expect(try String(contentsOf: file, encoding: .utf8) == new + "\n## 自分の決まり\n- 朝は短く\n")
        let edited = old.replacingOccurrences(of: oldRule, with: oldRule + "。急ぐものだけ")
        try edited.write(to: file, atomically: true, encoding: .utf8)
        try home.ensure()
        #expect(try String(contentsOf: file, encoding: .utf8) == edited)
    }
}
