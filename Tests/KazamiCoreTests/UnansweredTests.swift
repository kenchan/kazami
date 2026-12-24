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
        #expect(u.suggestions.first?.line == "PR が止まっています。")
    }

    @Test func aSuggestionIsListedWithWhatItDoesAndANoticeIsNot() {
        let at = Date()
        let suggestion = PatrolFinding(id: "s", at: at, reasons: [], text: "提案", action: "消す")
        let notice = PatrolFinding(id: "n", at: at, reasons: [], text: "知らせ", notice: true)
        let old = PatrolFinding(id: "o", at: at.addingTimeInterval(-1), reasons: [], text: "前の形")
        let known = Dictionary(uniqueKeysWithValues: [suggestion, notice, old].map { ($0.message.id, $0) })
        var c = Conversation()
        known.values.forEach { c.addFinding($0.message) }
        let found = c.unanswered(finding: { known[$0.id] }) { _ in false }.suggestions
        #expect(found.map(\.line) == ["提案", "前の形"] && found.map(\.action) == ["消す", nil])
    }

    @Test func whatIsSettledIsNotListed() {
        var c = sample()
        #expect(ids(c, records: QuestionRecords(closed: ["b"]), answered: ["patrol-1"]) == [["c", "a"], []])
        c.apply([agent("e", "【取り下げ】「どこにする？」", minutes: 5)])
        #expect(ids(c) == [["c", "b"], ["patrol-1"]])
        #expect(ids(c, hours: 25)[0].isEmpty)
    }

    /// The questions with the bar of a waiting one, newest first.
    private func barred(_ c: Conversation, _ records: QuestionRecords, hours: Double) -> [String] {
        let now = Self.noon.addingTimeInterval(hours * 3600)
        return c.messages.reversed().filter { !c.findings.contains($0.id) && ChatPalette.bar(of: $0, state: c.questionState(of: $0, records: records, now: now)) == ChatPalette.waiting }.map(\.id)
    }

    @Test func theBarIsOnTheQuestionsInTheList() {
        func same(_ c: Conversation, _ expected: [String], records: QuestionRecords = QuestionRecords(), hours: Double = 1, line: Int = #line) {
            #expect(ids(c, records: records, hours: hours)[0] == expected, "line \(line)")
            #expect(barred(c, records, hours: hours) == expected, "line \(line)")
        }
        var c = sample()
        same(c, ["c", "b", "a"])
        same(c, ["c", "a"], records: QuestionRecords(closed: ["b"]))
        same(c, [], hours: 25)
        let records = QuestionRecords(answers: ["c": .init(answer: "全員", sent: "全員")])
        let id = c.addPending("全員")
        same(c, ["b", "a"], records: records)
        c.markFailed(id, reason: "blocked")
        same(c, ["c", "b", "a"], records: records)
        c.apply([agent("e", "【取り下げ】「どこにする？」", minutes: 5), agent("f", "誰に、いつ送る？\n【選択肢】前の問いの続き\n- 全員", minutes: 6)])
        same(c, ["f", "b"])
        c.apply([.message(ChatMessage(id: "u", speaker: .user, text: "[返事の宛先] 12:06 に聞いた「誰に、いつ送る？」への返事（q:f）\n全員", timestamp: Self.noon.addingTimeInterval(420)))])
        same(c, ["b"])
    }

    @Test func aQuestionThatGetsTooOldIsNoticedOnce() {
        let (c, day) = (sample(), Conversation.questionLifetime)
        func expires(_ start: Double, _ end: Double) -> Bool {
            c.questionExpires(after: Self.noon.addingTimeInterval(day + start), by: Self.noon.addingTimeInterval(day + end))
        }
        #expect(!expires(-10, 0) && expires(0, 1) && expires(-3600, 3600))
        #expect(!expires(1, 60) && expires(60, 61))
        // The last message has no options, and the one before it is the last to get too old.
        #expect(expires(179, 181) && !expires(181, 9999))
    }

    @Test func anAnswerThatFailedPutsTheQuestionBack() {
        var c = sample()
        let records = QuestionRecords(answers: ["c": .init(answer: "全員", sent: "全員")])
        let id = c.addPending("全員")
        #expect(ids(c, records: records)[0] == ["b", "a"])
        c.markFailed(id, reason: "blocked")
        #expect(ids(c, records: records)[0] == ["c", "b", "a"])
    }

    @Test func aQuestionAnsweredInTheTranscriptIsNotListed() {
        var c = Conversation()
        let question = ChatMessage(id: "a", speaker: .agent, text: "いつ送る？\n【選択肢】\n- 今日", timestamp: Self.noon)
        c.apply([.message(question)])
        #expect(c.unanswered(now: Self.noon) { _ in false }.questions.count == 1)
        c.apply([.message(ChatMessage(id: "u", speaker: .user, text: ReplyTarget.message(question: question, answer: "今日", time: "12:00")))])
        #expect(c.unanswered(now: Self.noon) { _ in false }.questions.isEmpty)
    }

    @Test(arguments: [("説明\n**どこ**にする？", "**どこ**にする？"), ("行く？\n\n補足: 急がない", "行く？\n\n補足: 急がない"), ("一つ？\n二つ？", "二つ？"), ("進め方を選んで", "進め方を選んで"), ("行く？\n待つ\n行く？", "行く？"), ("行く？\n【取り下げ】「前の問い？」", "行く？\n【取り下げ】「前の問い？」"), ("", "")])
    func theQuestionIsTheTextFromTheLineThatAsksOn(body: String, question: String) {
        #expect(Choices.parse(body + "\n【選択肢】\n- はい")?.question == question)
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
