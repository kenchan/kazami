import Foundation
import Testing
@testable import KazamiCore

@Suite struct MarkdownTableTests {
    private func tables(_ text: String) -> [MarkdownTable] {
        MessageBlock.split(text).compactMap { if case .table(let table) = $0 { table } else { nil } }
    }

    @Test func aTableIsCutOutOfTheTextAroundIt() {
        let blocks = MessageBlock.split("予定です。\n\n| 日時 | 予定 |\n|---|:-:|\n| 9:00 | 朝会 |\n| 10:00 | **作業** |\n\n\n以上。\n")
        #expect(blocks == [.text("予定です。"),
                           .table(MarkdownTable(alignments: [.natural, .center], rows: [["日時", "予定"], ["9:00", "朝会"], ["10:00", "**作業**"]])),
                           .text("以上。\n")])
    }

    @Test(arguments: ["", "ふつうの文", "a | b\nc | d", "| a | b |\n|---|", "| a |\n---", "a\n|---|", "| a \\| b |\n|---|---|", "- a | b\n|---|---|", "\n\n文 | \n"])
    func aMessageWithoutATableStaysAsItIs(_ text: String) {
        #expect(MessageBlock.split(text) == [.text(text)])
    }

    @Test(arguments: [("| a | b |", ["a", "b"]), ("a | b", ["a", "b"]), ("  | a | b", ["a", "b"]), ("| a \\| b | `c \\| d` |", ["a | b", "`c | d`"]),
                      ("|  | b |", ["", "b"]), ("| \\*a\\* | C:\\\\ |", ["\\*a\\*", "C:\\\\"]), ("| a \\|", ["a |"]), ("| a | b |\r", ["a", "b"]), ("|", [""])])
    func aLineIsCutAtItsPipes(_ line: String, _ expected: [String]) {
        #expect(MarkdownTable.cells(line) == expected)
    }

    @Test func theLineUnderTheHeaderSetsTheColumns() {
        #expect(MarkdownTable.alignments("| --- | :-- | :-: | --: |") == [.natural, .left, .center, .right])
        for line in ["---", "| a |", "|---|x|", "| :: |", "| - - |", "||"] { #expect(MarkdownTable.alignments(line) == nil, "\(line)") }
    }

    @Test func rowsAreMadeAsWideAsTheHeaderWithoutLosingText() {
        #expect(tables("|a|b|\n|-|-|\n|1|\n|1|2|3|").first?.rows == [["a", "b"], ["1", ""], ["1", "2 | 3"]])
    }

    @Test func aTableEndsAtALineThatIsNotARow() {
        for next in ["続きの文", "- a | b", "1. a | b", "> a | b", "## a | b"] {
            #expect(MessageBlock.split("|a|b|\n|-|-|\n|1|2|\n\(next)").last == .text(next))
        }
    }

    @Test(arguments: ["```\n%\n```", "```text\n%\n```", "~~~\n%\n~~~", "````\n```\n%\n````", "- 例\n  ```\n  %\n  ```", "- ```\n  %\n  ```", "> ```\n%\n> ```", "```\n%"])
    func codeIsNotATable(_ form: String) {
        let code = form.replacingOccurrences(of: "%", with: "|a|b|\n|-|-|\n|1|2|")
        #expect(MessageBlock.split(code) == [.text(code)])
        if form != "```\n%" { #expect(tables(code + "\n\n|c|d|\n|-|-|\n").count == 1) }
    }

    @Test(arguments: ["%", "例:\n\n%", "- 項目\n\n続きの文\n\n%"])
    func indentedCodeIsNotATable(_ form: String) {
        for indent in ["    ", "\t", "  \t"] {
            let text = form.replacingOccurrences(of: "%", with: "\(indent)| a | b |\n\(indent)|---|---|\n\(indent)| 1 | 2 |")
            #expect(MessageBlock.split(text) == [.text(text)])
        }
    }

    @Test(arguments: ["- 項目\n%", "1. 項目\n\n%", "- 項目\n  - 中の項目\n  続き\n\n%"])
    func aTableInAListItemIsATable(_ form: String) {
        #expect(tables(form.replacingOccurrences(of: "%", with: "    | a | b |\n    |---|---|\n    | 1 | 2 |")).first?.rows == [["a", "b"], ["1", "2"]])
    }

    @Test func aTableThatIsStillComingInOnlyGrows() {
        let whole = "予定です。\n\n| 日時 | 予定 | 人 |\n|:--|---|--:|\n| 9:00 | `a \\| b` | 3 |\n| 10:00 | 作業 | 12 |\n\n以上。"
        var rows = 0
        for end in whole.indices {
            let blocks = MessageBlock.split(String(whole[...end]))
            #expect(blocks.first == .text(String(whole[...end])) || blocks.first == .text("予定です。"))
            let now = tables(String(whole[...end])).first?.rows.count ?? 0
            #expect(now >= rows)
            rows = now
        }
        #expect(rows == 3)
    }

    @Test func whatIsPastTheLimitStaysText() {
        let row = "|" + String(repeating: "a|", count: 10)
        let text = ([row, "|" + String(repeating: "-|", count: 10)] + Array(repeating: row, count: 300)).joined(separator: "\n")
        let found = tables(text + "\n\n" + text)
        #expect(found.count == 1 && found[0].rows.count * 10 == MarkdownTable.cellLimit)
        let long = "|" + String(repeating: "あ", count: 3000) + "|b|"
        #expect(tables(([long, "|-|-|"] + Array(repeating: long, count: 9)).joined(separator: "\n")).first?.rows.count == 6)
        let wide = String(repeating: "|a", count: 41) + "\n" + String(repeating: "|-", count: 41)
        #expect(MessageBlock.split(wide) == [.text(wide)])
    }

    @Test func wrappedColumnsKeepTheirWidthsAtTheWidthTheyTake() {
        let columns = TableColumns(natural: [37, 311, 523, 208], narrowest: 104)
        for available in stride(from: 350, to: 1080, by: 0.7) as StrideTo<CGFloat> {
            let widths = columns.widths(fitting: available)
            #expect(widths.reduce(0, +) == min(available.rounded(.down), 1079))
            #expect(columns.widths(fitting: widths.reduce(0, +)) == widths)
        }
    }

    @Test func columnsShareTheRoomAndNeverGetNarrow() {
        let columns = TableColumns(natural: [40, 300, 500], narrowest: 100)
        #expect(columns.widths(fitting: 900) == [40, 300, 500])
        #expect(columns.widths(fitting: 540) == [40, 200, 300])
        #expect(columns.widths(fitting: 240) == [40, 100, 100])
        #expect(columns.widths(fitting: 0) == [40, 100, 100])
        #expect(columns.widths(fitting: .infinity) == [40, 300, 500])
    }
}
