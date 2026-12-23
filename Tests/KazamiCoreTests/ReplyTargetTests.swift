import Foundation
import Testing
@testable import KazamiCore

@Suite struct ReplyTargetTests {
    static let noon = Date(timeIntervalSince1970: 1_800_000_000)

    func question(_ id: String = "3f9a1c2b-0000-4000-8000-000000000000#1", at: Date? = noon,
                  text: String = "PR を2つ見つけた。\n\n**#12 と #13**、どっちから見る？\n\n【選択肢】\n- #12 から見る\n- #13 から見る") -> ChatMessage {
        ChatMessage(id: id, speaker: .agent, text: text, timestamp: at)
    }

    // MARK: - the text sent for an earlier question

    @Test func anAnswerToAnEarlierQuestionQuotesItsTimeAndQuestion() {
        let q = question()
        let text = ReplyTarget.message(question: q, answer: "#12 から見る", time: "12:03")
        #expect(text == "[返事の宛先] 12:03 に聞いた「#12 と #13、どっちから見る？」への返事（q:3f9a1c2b#1）\n#12 から見る")
    }

    @Test func theSentTextReadsBackAsItsTargetAndAnswer() {
        let text = ReplyTarget.message(question: question(), answer: "#12 から見る\n急ぎで", time: "12:03")
        let target = ReplyTarget.parse(text)
        #expect(target?.ref == "3f9a1c2b#1")
        #expect(target?.label == "12:03 に聞いた「#12 と #13、どっちから見る？」への返事")
        #expect(target?.body == "#12 から見る\n急ぎで")
        #expect(target?.isAnswer(to: question()) == true)
        #expect(target?.isAnswer(to: question("3f9a1c2b-0000-4000-8000-000000000000#0")) == false)
    }

    @Test func aPlainMessageHasNoTarget() {
        #expect(ReplyTarget.parse("#12 から見る") == nil)
        #expect(ReplyTarget.parse("[返事の宛先] 引用だけ") == nil)
    }

    @Test func theQuoteIsTheLastQuestionLineBeforeTheOptions() {
        #expect(ReplyTarget.quote("見つけた。\nどうする？\n補足: 急ぎではない") == "どうする？")
        #expect(ReplyTarget.quote("一覧:\n- a\n- b\n進め方を選んで") == "進め方を選んで")
        #expect(ReplyTarget.quote("`main` を **push** していい?") == "main を push していい?")
        let long = String(repeating: "あ", count: 80) + "？"
        #expect(ReplyTarget.quote(long) == String(repeating: "あ", count: 59) + "…")
    }

    // MARK: - which questions are still open

    @Test func aQuestionStaysOpenWhenOtherMessagesComeAfterIt() {
        var c = Conversation()
        let q = question()
        c.apply([.message(q), .message(ChatMessage(id: "p", speaker: .peer("t2 child"), text: "終わった"))])
        #expect(c.questionState(of: q, now: Self.noon) == .open)
    }

    @Test func whatTheLeadTypesBelowDoesNotAnswerTheQuestionAboveIt() {
        var c = Conversation()
        let q = question()
        c.apply([.message(q), .message(ChatMessage(id: "u", speaker: .user, text: "テステス"))])
        #expect(c.questionState(of: q, now: Self.noon) == .open)
    }

    @Test func anAnswerFromTheBubbleCountsWhileOnItsWayAndOnceArrived() {
        var c = Conversation()
        let q = question()
        let records = QuestionRecords(answers: [q.id: .init(answer: "#12 から見る", sent: "#12 から見る")])
        c.apply([.message(q)])
        #expect(c.questionState(of: q, records: records, now: Self.noon) == .open)
        c.addPending("#12 から見る")
        #expect(c.questionState(of: q, records: records, now: Self.noon) == .answered("#12 から見る"))
        c.apply([.message(ChatMessage(id: "u", speaker: .user, text: "#12 から見る"))])
        #expect(c.pending.isEmpty)
        #expect(c.questionState(of: q, records: records, now: Self.noon) == .answered("#12 から見る"))
    }

    @Test func anAnswerThatFailedToSendLeavesTheQuestionOpen() {
        var c = Conversation()
        let q = question()
        let records = QuestionRecords(answers: [q.id: .init(answer: "#12 から見る", sent: "#12 から見る")])
        c.apply([.message(q)])
        let id = c.addPending("#12 から見る")
        c.markFailed(id, reason: "blocked")
        #expect(c.questionState(of: q, records: records, now: Self.noon) == .open)
        c.dismiss(id)
        #expect(c.questionState(of: q, records: records, now: Self.noon) == .open)
    }

    @Test func theSameWordsSaidBeforeTheQuestionDoNotAnswerIt() {
        var c = Conversation()
        let q = question()
        let records = QuestionRecords(answers: [q.id: .init(answer: "#12 から見る", sent: "#12 から見る")])
        c.apply([.message(ChatMessage(id: "u", speaker: .user, text: "#12 から見る")), .message(q)])
        #expect(c.questionState(of: q, records: records, now: Self.noon) == .open)
    }

    @Test func aTargetedReplyAnswersItsQuestionWhereverItComes() {
        var c = Conversation()
        let q = question()
        let reply = ReplyTarget.message(question: q, answer: "#13 から見る", time: "12:03")
        c.apply([.message(q),
                 .message(ChatMessage(id: "a", speaker: .agent, text: "別の話")),
                 .message(ChatMessage(id: "u", speaker: .user, text: reply))])
        #expect(c.questionState(of: q, now: Self.noon) == .answered("#13 から見る"))
    }

    @Test func aTargetedReplyRightAfterAnotherQuestionDoesNotAnswerThatOne() {
        var c = Conversation()
        let first = question()
        let second = question("aaaaaaaa-0000-4000-8000-000000000000#0", text: "どれにする？\n【選択肢】\n- A\n- B")
        c.apply([.message(first), .message(second),
                 .message(ChatMessage(id: "u", speaker: .user, text: ReplyTarget.message(question: first, answer: "#12 から見る", time: "12:03")))])
        #expect(c.questionState(of: first, now: Self.noon) == .answered("#12 から見る"))
        #expect(c.questionState(of: second, now: Self.noon) == .open)
    }

    @Test func theSameOptionsOnALaterQuestionLeaveTheEarlierOneOpen() {
        var c = Conversation()
        let first = question()
        let again = question("bbbbbbbb-0000-4000-8000-000000000000#0", text: "改めて、どっちから？\n【選択肢】\n- #12 から見る\n- #13 から見る")
        c.apply([.message(first), .message(ChatMessage(id: "p", speaker: .peer("t2 x"), text: "報告")), .message(again)])
        #expect(c.questionState(of: first, now: Self.noon) == .open)
    }

    @Test func aDayOldQuestionExpires() {
        var c = Conversation()
        let q = question()
        c.apply([.message(q)])
        #expect(c.questionState(of: q, now: Self.noon.addingTimeInterval(23 * 3600)) == .open)
        #expect(c.questionState(of: q, now: Self.noon.addingTimeInterval(24 * 3600 + 1)) == .expired)
    }

    @Test func anAnswerStillShowsAfterADay() {
        var c = Conversation()
        let q = question()
        c.apply([.message(q), .message(ChatMessage(id: "u", speaker: .user, text: ReplyTarget.message(question: q, answer: "#12 から見る", time: "12:03")))])
        #expect(c.questionState(of: q, now: Self.noon.addingTimeInterval(48 * 3600)) == .answered("#12 から見る"))
    }

    @Test func aClosedQuestionIsClosedUnlessAnswered() {
        var c = Conversation()
        let q = question()
        c.apply([.message(q)])
        #expect(c.questionState(of: q, records: QuestionRecords(closed: [q.id]), now: Self.noon) == .closed)
    }

    @Test func aReplyWithoutOptionsIsNotAQuestion() {
        var c = Conversation()
        let m = ChatMessage(id: "a", speaker: .agent, text: "やっておいた")
        c.apply([.message(m)])
        #expect(c.questionState(of: m, now: Self.noon) == nil)
    }

    // hc send wraps a multi-line text in <pasted_content>, both in the queue and in the user line.
    @Test func aTargetedSendComesBackFromTheTranscriptAsSent() {
        let q = question()
        let sent = ReplyTarget.message(question: q, answer: "#12 から見る", time: "12:03")
        let wrapped = "\n\n<pasted_content id=\"9c00\">\n\(sent)\n</pasted_content id=\"9c00\">\n"
        let queued = try! JSONSerialization.data(withJSONObject: ["type": "queue-operation", "operation": "enqueue", "content": wrapped])
        let user = try! JSONSerialization.data(withJSONObject: ["type": "user", "uuid": "u", "message": ["role": "user", "content": wrapped]])
        var c = Conversation()
        c.apply([.message(q)])
        c.addPending(sent)
        c.apply(TranscriptDecoder.decode(line: queued))
        #expect(c.pending.map(\.state) == [.queued])
        c.apply(TranscriptDecoder.decode(line: user))
        #expect(c.pending.isEmpty)
        #expect(c.messages.last == ChatMessage(id: "u", speaker: .user, text: sent))
        #expect(c.questionState(of: q, now: Self.noon) == .answered("#12 から見る"))
    }

    @Test func aTargetedSendClearsItsPendingBubble() {
        var c = Conversation()
        let text = ReplyTarget.message(question: question(), answer: "#12 から見る", time: "12:03")
        c.addPending(text)
        c.apply([.message(ChatMessage(id: "u", speaker: .user, text: text))])
        #expect(c.pending.isEmpty)
    }

    @Test func anAnswerThatLooksLikeACommandIsQuoted() {
        let q = question()
        for answer in ["/review の結果を閉じて", "!important を外す", "#12 から見る"] {
            #expect(ReplyTarget.outgoing(answer, to: q, isLatest: true, time: "12:03") == "「\(answer)」")
        }
        #expect(ReplyTarget.outgoing("A で進める", to: q, isLatest: true, time: "12:03") == "A で進める")
        #expect(ReplyTarget.outgoing("/review を閉じて", to: q, isLatest: false, time: "12:03")
                == ReplyTarget.message(question: q, answer: "/review を閉じて", time: "12:03"))
    }

    @Test func aQuotedAnswerMarksTheOptionThatWasPressed() {
        var c = Conversation()
        let q = question()
        let sent = ReplyTarget.outgoing("#12 から見る", to: q, isLatest: true, time: "12:03")
        let records = QuestionRecords(answers: [q.id: .init(answer: "#12 から見る", sent: sent)])
        c.apply([.message(q)])
        c.addPending(sent)
        c.apply([.message(ChatMessage(id: "u", speaker: .user, text: "「#12 から見る」"))])
        #expect(c.pending.isEmpty)
        #expect(c.questionState(of: q, records: records, now: Self.noon) == .answered("#12 から見る"))
    }

    // MARK: - closed questions and the agent's rules

    @Test func answersAndClosedQuestionsAreKeptInTheHome() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = QuestionStore(home: AgentHome(url: dir))
        #expect(store.load() == QuestionRecords())
        let records = QuestionRecords(answers: ["q1": .init(answer: "A", sent: "A")], closed: ["q2"])
        try store.save(records)
        #expect(QuestionStore(home: AgentHome(url: dir)).load() == records)
    }

    @Test func anExistingHomeGetsTheReplyTargetRules() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try "# Kazami\n\n@soul.md\n".write(to: dir.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        try AgentHome(url: dir).ensure()
        let claudeMD = try String(contentsOf: dir.appendingPathComponent("CLAUDE.md"), encoding: .utf8)
        #expect(claudeMD.contains(Templates.replyTargetRules))
        #expect(Templates.replyTargetRules.contains(ReplyTarget.marker))
    }

    @Test func theDefaultSoulSaysAnEarlierAnswerComesWithItsTarget() {
        #expect(Templates.soul(name: "カザミ").contains("前の問いへの返事なら宛先が付く"))
    }
}
