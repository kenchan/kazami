import Foundation
import Testing
@testable import KazamiCore

@Suite struct ChoicesTests {
    @Test func optionsUnderTheMarkerAreSplitFromTheReply() {
        let text = "PR を2つ見つけた。\n\nどうする？\n\n【選択肢】\n- 両方レビューする\n- #12 だけ見る\n- 今はいい\n"
        #expect(Choices.parse(text) == Choices(body: "PR を2つ見つけた。\n\nどうする？", options: ["両方レビューする", "#12 だけ見る", "今はいい"]))
    }

    @Test func aPlainClosingListIsNotOptions() {
        #expect(Choices.parse("見つけたもの:\n- a\n- b") == nil)
    }

    @Test func textAfterTheOptionsMeansTheyAreNotTheEnd() {
        #expect(Choices.parse("【選択肢】\n- a\n- b\n\n補足です") == nil)
        #expect(Choices.parse("どうする？\n【選択肢】\n") == nil)
    }

    @Test func theMarkerMayStandAloneWithSpaces() {
        #expect(Choices.parse("どうする？\n  【選択肢】 \n- A で進める")?.options == ["A で進める"])
    }

    @Test func theDefaultSoulAsksWithOptionsAndRoomToWrite() {
        let soul = Templates.soul(name: "カザミ")
        #expect(soul.contains("選択肢には必ず自由記述の余地も添える"))
        #expect(soul.contains("「【選択肢】」だけの行"))
    }
}
