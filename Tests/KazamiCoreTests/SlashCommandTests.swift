import Foundation
import Testing
@testable import KazamiCore

@Suite struct SlashCommandTests {
    let commands = [
        SlashCommand(name: "clear"),
        SlashCommand(name: "commit-commands:commit"),
        SlashCommand(name: "compact"),
        SlashCommand(name: "context"),
        SlashCommand(name: "anthropic-skills:docx"),
        SlashCommand(name: "code-review"),
    ]

    @Test func nameOfATypedLine() {
        #expect(SlashCommands.name(of: " /echo hello world") == "echo")
        #expect(SlashCommands.name(of: "/clear") == "clear")
        #expect(SlashCommands.name(of: "こんにちは /clear") == nil)
        #expect(SlashCommands.name(of: "/Users/k/x.txt を見て") == nil)
        #expect(SlashCommands.name(of: "/") == nil)
    }

    @Test func recordedCommandMatchesWhatWasSent() {
        #expect(SlashCommands.sameCommand("/echo hello world", "/echo hello world"))
        #expect(SlashCommands.sameCommand("/pdf", "/anthropic-skills:pdf"))
        #expect(SlashCommands.sameCommand("/keybindings-help reply only", "/keybindings-help"))
        #expect(!SlashCommands.sameCommand("/echo", "/echoskill"))
        #expect(!SlashCommands.sameCommand("echo", "/echo"))
    }

    @Test func suggestionsStartWithPrefixMatchesThenContain() {
        #expect(SlashCommands.suggestions(for: "/co", in: commands).map(\.name)
            == ["commit-commands:commit", "compact", "context", "code-review"])
        #expect(SlashCommands.suggestions(for: "/doc", in: commands).map(\.name) == ["anthropic-skills:docx"])
        #expect(SlashCommands.suggestions(for: "/commit", in: commands).map(\.name) == ["commit-commands:commit"])
    }

    @Test func anExactNameComesFirst() {
        let list = [SlashCommand(name: "clear-all"), SlashCommand(name: "clear")]
        #expect(SlashCommands.suggestions(for: "/clear", in: list).map(\.name) == ["clear", "clear-all"])
    }

    @Test func noSuggestionsOnceArgumentsStartOrForPlainText() {
        #expect(SlashCommands.suggestions(for: "/compact keep it short", in: commands).isEmpty)
        #expect(SlashCommands.suggestions(for: "compact", in: commands).isEmpty)
        #expect(SlashCommands.suggestions(for: "/zzz", in: commands).isEmpty)
        #expect(SlashCommands.suggestions(for: "/", in: commands, limit: 3).count == 3)
    }

    @Test func returnFillsInUntilTheDraftIsTheChosenCommand() {
        let compact = SlashCommand(name: "compact")
        #expect(SlashCommands.returnCompletes(draft: "/comp", choice: compact))
        #expect(!SlashCommands.returnCompletes(draft: "/compact", choice: compact))
        #expect(SlashCommands.complete(compact) == "/compact ")
    }

    @Test func parsesTheInitializeAnswer() {
        let line = Data(#"{"type":"control_response","response":{"subtype":"success","request_id":"kazami-commands","response":{"commands":[{"name":"echo","description":"Echo test command (project)","argumentHint":"<words>","source":"project","descriptionEnding":" (project)"},{"name":"model","description":"Set the AI model for Claude Code","argumentHint":"<model>","builtin":true},{"name":"__remote-workflow","description":"x"}],"agents":[]}}}"#.utf8)
        #expect(SlashCommands.parseInitialize(line) == [
            SlashCommand(name: "echo", description: "Echo test command", argumentHint: "<words>"),
            SlashCommand(name: "model", description: "Set the AI model for Claude Code", argumentHint: "<model>"),
        ])
        #expect(SlashCommands.parseInitialize(Data(#"{"type":"system","subtype":"init"}"#.utf8)) == nil)
    }

    @Test func terminalOnlyBuiltInsAreAddedOnce() {
        let merged = SlashCommands.merged([SlashCommand(name: "help", description: "from claude")])
        #expect(merged.filter { $0.name == "help" }.map(\.description) == ["from claude"])
        #expect(merged.contains { $0.name == "status" })
    }

    @Test func probeKeepsTheAgentsFlagsAndTurnsHooksOff() {
        let args = SlashCommands.probeArguments(agentCommand: ["claude", "--model", "opus"])
        #expect(Array(args.prefix(2)) == ["--model", "opus"])
        #expect(args.contains("--no-session-persistence"))
        #expect(args.contains(#"{"disableAllHooks":true}"#))
    }
}
