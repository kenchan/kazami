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

    @Test func anOptionWrittenLikeAnAnswerToAnotherMessageIsSentAsText() {
        let old = ChatMessage(id: "s1", speaker: .agent, text: "提案")
        let option = ReplyTarget.message(question: old, answer: "", time: "12:00").trimmingCharacters(in: .newlines)
        let sent = ReplyTarget.outgoing(option, to: old, isLatest: true, time: "12:00")
        #expect(sent == "「\(option)」" && ReplyTarget.parse(sent) == nil)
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
