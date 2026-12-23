import Foundation

/// A slash command, as typed or as the transcript records it.
struct SlashCommand: Equatable {
    var name: String
    var args: String
    /// Whether the command is a prompt the agent answers, such as a skill, and not a
    /// built-in like `/clear` that Claude Code handles by itself.
    var isPrompt = false

    var text: String { args.isEmpty ? name : "\(name) \(args)" }

    func message(id: String, timestamp: Date?) -> ChatMessage {
        ChatMessage(id: id, speaker: isPrompt ? .user : .note, text: text, timestamp: timestamp)
    }

    static func typed(_ text: String) -> SlashCommand? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return nil }
        let name = trimmed.prefix { !$0.isWhitespace }
        return SlashCommand(name: String(name), args: trimmed.dropFirst(name.count).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Reads the tags Claude Code writes for a command. A prompt starts with
    /// `<command-message>`, a built-in with `<command-name>`.
    static func recorded(_ content: String) -> SlashCommand? {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        let isPrompt = trimmed.hasPrefix("<command-message>")
        guard isPrompt || trimmed.hasPrefix("<command-name>"),
              let open = trimmed.range(of: "<command-name>"),
              let close = trimmed.range(of: "</command-name>", range: open.upperBound..<trimmed.endIndex)
        else { return nil }
        var args = ""
        if let argsOpen = trimmed.range(of: "<command-args>", range: close.upperBound..<trimmed.endIndex),
           let argsClose = trimmed.range(of: "</command-args>", options: .backwards, range: argsOpen.upperBound..<trimmed.endIndex) {
            args = trimmed[argsOpen.upperBound..<argsClose.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return SlashCommand(name: String(trimmed[open.upperBound..<close.lowerBound]), args: args, isPrompt: isPrompt)
    }

    /// Whether the transcript's `record` is this typed command. Claude Code may add a plugin's
    /// name (`/pdf` becomes `/tools:pdf`) and may leave the arguments out.
    func isRecorded(as record: SlashCommand) -> Bool {
        (name == record.name || record.name.hasSuffix(":" + name.dropFirst()))
            && (record.args.isEmpty || args == record.args)
    }
}
