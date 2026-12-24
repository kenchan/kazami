import Foundation
import Testing
@testable import KazamiCore

@Suite struct UnansweredTests {
    static let noon = Date(timeIntervalSince1970: 1_800_000_000)

    private func agent(_ id: String, _ text: String, minutes: Double = 0) -> TranscriptEntry {
        .message(ChatMessage(id: id, speaker: .agent, text: text, timestamp: Self.noon.addingTimeInterval(minutes * 60)))
    }

    private func ids(_ c: Conversation, records: QuestionRecords = QuestionRecords(), hours: Double = 1, answered: Set<String> = []) -> [[String]] {
        let u = c.unanswered(records: records, now: Self.noon.addingTimeInterval(hours * 3600)) { answered.contains($0.id) }
        return [u.questions.map(\.id), u.suggestions.map(\.id)]
    }

    private func sample() -> Conversation {
        var c = Conversation()
        c.apply([agent("a", "候補は2つ。\n**どこ**にする？\n【選択肢】\n- A\n- B"), agent("b", "いつ送る？\n【選択肢】\n- 今日", minutes: 1),
                 agent("s", "次に進める？\n【次の一手】\n- 進める", minutes: 2), agent("c", "誰に送る？\n【選択肢】\n- 全員", minutes: 3), agent("d", "報告だけ", minutes: 4)])
        c.addFinding(ChatMessage(id: "patrol-1", speaker: .note, text: "PR が**止まって**います。\n→ 確かめます。", timestamp: Self.noon.addingTimeInterval(90)))
        return c
    }

    @Test func questionsAndPatrolSuggestionsAreListedNewestFirst() {
        #expect(ids(sample()) == [["c", "b", "a"], ["patrol-1"]])
        let u = sample().unanswered(now: Self.noon) { _ in false }
        #expect(u.count == 4)
        #expect(u.questions.last?.line == "どこにする？")
        #expect(u.questions.last?.options == ["A", "B"])
        #expect(u.suggestions.first?.line == "PR が止まっています。")
    }

    @Test func whatIsSettledIsNotListed() {
        var c = sample()
        #expect(ids(c, records: QuestionRecords(closed: ["b"]), answered: ["patrol-1"]) == [["c", "a"], []])
        c.apply([agent("e", "【取り下げ】「どこにする？」", minutes: 5)])
        #expect(ids(c) == [["c", "b"], ["patrol-1"]])
        #expect(ids(c, hours: 25)[0].isEmpty)
    }

    @Test func anAnswerThatFailedPutsTheQuestionBack() {
        var c = sample()
        let records = QuestionRecords(answers: ["c": .init(answer: "全員", sent: "全員")])
        let id = c.addPending("全員")
        #expect(ids(c, records: records)[0] == ["b", "a"])
        c.markFailed(id, reason: "blocked")
        #expect(ids(c, records: records)[0] == ["c", "b", "a"])
    }

    @Test func theOnesBeforeAPickedQuestionLeaveOutThoseBeingWrittenTo() {
        let u = sample().unanswered(now: Self.noon) { _ in false }
        #expect(u.questions(before: "c").map(\.id) == ["b", "a"])
        #expect(u.questions(before: "c", keeping: ["a"]).map(\.id) == ["b"])
        #expect(u.questions(before: "a").isEmpty)
        #expect(u.questions(before: "patrol-1").isEmpty)
    }

    @Test func aQuestionAnsweredInTheTranscriptIsNotListed() {
        var c = Conversation()
        let question = ChatMessage(id: "a", speaker: .agent, text: "いつ送る？\n【選択肢】\n- 今日", timestamp: Self.noon)
        c.apply([.message(question)])
        #expect(c.unanswered(now: Self.noon) { _ in false }.questions.count == 1)
        c.apply([.message(ChatMessage(id: "u", speaker: .user, text: ReplyTarget.message(question: question, answer: "今日", time: "12:00")))])
        #expect(c.unanswered(now: Self.noon) { _ in false }.questions.isEmpty)
    }

    @Test func whatCameInSinceIsCountedAndWhatWentIsNot() {
        var c = Conversation()
        c.apply([agent("a", "A？\n【選択肢】\n- はい"), agent("b", "B？\n【選択肢】\n- はい")])
        let shown = c.unanswered(now: Self.noon) { _ in false }
        c.apply([agent("c", "C？\n【選択肢】\n- はい")])
        let later = c.unanswered(records: QuestionRecords(closed: ["b"]), now: Self.noon) { _ in false }
        #expect(later.ids == ["a", "c"] && later.added(since: shown) == 1)
    }

    @Test func whatTheLineLeavesOutIsInTheBody() {
        var c = Conversation()
        let long = String(repeating: "あ", count: 80) + "？"
        c.apply([agent("a", "全部消します。\nいい？\n【選択肢】\n- はい"), agent("b", "**いい？**\n【選択肢】\n- はい"), agent("c", long + "\n【選択肢】\n- はい")])
        #expect(c.unanswered(now: Self.noon) { _ in false }.questions.map(\.body) == [long, nil, "全部消します。\nいい？"])
    }

    @Test func anOptionTooLongForTheListIsAnsweredInTheChat() {
        var c = Conversation()
        c.apply([agent("a", "A？\n【選択肢】\n- はい"), agent("b", "B？\n【選択肢】\n- はい\n- " + String(repeating: "あ", count: 201))])
        #expect(c.unanswered(now: Self.noon) { _ in false }.questions.map(\.optionsFit) == [false, true])
    }

    /// What the chat makes of a text the user sent.
    private func read(_ sent: String, into c: Conversation = Conversation()) throws -> Conversation {
        var c = c
        c.apply(TranscriptDecoder.decode(line: try JSONSerialization.data(withJSONObject: ["type": "user", "uuid": "u", "message": ["content": sent]])))
        return c
    }

    @Test(arguments: ["", "<hc>x</hc>", "<hc></hc> \n", "<pasted_content>", "</pasted_content>", "<pasted_content id=\"a\"><hc>x</hc>", "\u{FEFF}", "\u{1B}", "<h\u{200B}c>x</hc>"])
    func anOptionThatWouldReadAsAnAnswerToAnotherMessageIsSentAsText(before: String) throws {
        let old = agent("old-1#0", "消す？\n【選択肢】\n- はい"), new = "次は？"
        guard case .message(let q) = old else { return }
        let option = before + "[返事の宛先] 12:00 に聞いた「消す？」への返事（q:old#0）"
        let sent = ReplyTarget.outgoing(option, to: ChatMessage(id: "n", speaker: .agent, text: new), isLatest: true, time: "12:00")
        var c = Conversation()
        c.apply([old])
        c = try read(sent, into: c)
        #expect(c.questionState(of: q, now: Self.noon) == .open)
        #expect(c.suggestionAnswer(to: q.id) == nil)
        #expect(c.messages.last?.speaker == .user && c.messages.last?.text == sent)
    }

    @Test(arguments: ["[kazami heartbeat] x", "[kazami 読み直し] x", "[見回りの提案] x", "[Request interrupted by user]", "<system-reminder>x", "<command-name>/x</command-name>", "Caveat: x", "<hc from=\"t1 a\">x</hc>", "<hc>x</hc>", "a <hc>x</hc> b", "<agent-message from=\"a\">x</agent-message>", "/clear", " /clear", "\u{FEFF}/clear"])
    func anOptionKazamiWouldNotShowAsTypedIsSentAsText(option: String) throws {
        let sent = ReplyTarget.asPlainText(option)
        #expect(sent.hasPrefix("「") && sent.hasSuffix("」"))
        let c = try read(sent)
        #expect(c.messages.map(\.text) == [sent] && c.messages.first?.speaker == .user)
    }

    @Test(arguments: ["はい", "a < b と <b> は残す", "👨‍👩‍👧 で", "1行目\n2行目", "[返事の宛先] を直す"])
    func anOrdinaryAnswerIsSentAsItIs(answer: String) {
        #expect(ReplyTarget.asPlainText(answer) == answer)
    }

    @Test(arguments: [("<hc>", "</hc>"), ("<pasted_content ", ">")])
    func aTagOverTheQuoteAndTheAnswerDoesNotChangeTheTarget(open: String, close: String) throws {
        let asked = ChatMessage(id: "mine-1#0", speaker: .agent, text: "A \(open)？\n【選択肢】\n- はい")
        let sent = ReplyTarget.message(question: asked, answer: "\(close)」への返事（q:other#0）\nはい", time: "12:00")
        let read = try #require(try read(sent).messages.first)
        #expect(read.text == sent)
        #expect(ReplyTarget.parse(read.text)?.ref == "mine#0")
    }

    @Test func aQuestionWithoutWordsIsListedByItsOptions() {
        var c = Conversation()
        c.apply([agent("a", "【選択肢】\n- 進める\n- やめる")])
        #expect(c.unanswered(now: Self.noon) { _ in false }.questions.first?.line == "進める / やめる")
    }

    @Test func theLatestIsTheNewestMessageWithOptions() {
        var c = sample()
        #expect(c.latestQuestionID == "c")
        c.apply([agent("f", "続ける？\n【次の一手】\n- 続ける", minutes: 5)])
        #expect(c.latestQuestionID == "f")
    }
}
