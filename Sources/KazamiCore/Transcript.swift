import Foundation

public enum Speaker: Equatable, Sendable {
    case user
    case agent
    case peer(String)
    /// A request Kazami sent to the agent on the lead's behalf, such as an accepted patrol suggestion.
    case app
    case note
}

public struct ChatMessage: Identifiable, Equatable, Sendable {
    public let id: String
    public let speaker: Speaker
    public let text: String
    public let timestamp: Date?

    public init(id: String, speaker: Speaker, text: String, timestamp: Date? = nil) {
        self.id = id
        self.speaker = speaker
        self.text = text
        self.timestamp = timestamp
    }
}

extension ChatMessage {
    /// The first line to show while the message is folded, or nil when it is short enough
    /// to show whole.
    public func foldedPreview(maxCharacters: Int = 80) -> String? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let first = lines.first else { return nil }
        if lines.count == 1, first.count <= maxCharacters { return nil }
        return first.count <= maxCharacters ? first : String(first.prefix(maxCharacters)) + "…"
    }
}

public enum TranscriptEntry: Equatable, Sendable {
    case message(ChatMessage)
    case queued(String)
    case turnEnded
}

public enum TranscriptDecoder {
    public static func decode(line: Data) -> [TranscriptEntry] {
        guard let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let type = obj["type"] as? String
        else { return [] }
        if obj["isSidechain"] as? Bool == true { return [] }

        let uuid = obj["uuid"] as? String ?? UUID().uuidString
        let timestamp = (obj["timestamp"] as? String).flatMap(parseDate)

        // Why before the isMeta check: a subagent's hand-back is a meta user line, and it
        // is the only place its report reaches the transcript.
        if type == "user", let origin = obj["origin"] as? [String: Any], let kind = origin["kind"] as? String, kind != "human" {
            guard kind == "peer", let report = AgentMessage.report(origin: origin, content: (obj["message"] as? [String: Any])?["content"] as? String)
            else { return [] }
            return [.message(ChatMessage(id: uuid, speaker: .peer(AgentMessage.sender(name: origin["name"] as? String)), text: report, timestamp: timestamp))]
        }
        if obj["isMeta"] as? Bool == true { return [] }

        switch type {
        case "system":
            if obj["subtype"] as? String == "turn_duration" { return [.turnEnded] }
            // Some Claude Code versions log a local command and its output as system lines.
            guard let content = obj["content"] as? String, commandLine(content) != nil || commandOutput(content) != nil else { return [] }
            return userMessages(content, id: uuid, timestamp: timestamp).map { .message($0) }
        case "queue-operation":
            guard obj["operation"] as? String == "enqueue",
                  let content = obj["content"] as? String
            else { return [] }
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            // Why not show a queued report as pending: pending reads as the lead's own
            // unsent message; the report shows as the child's once the agent takes it.
            let unwrapped = HCTag.stripPasted(trimmed)
            // Its user line is hidden, so a pending bubble for it would never clear.
            if hiddenPrefixes.contains(where: unwrapped.hasPrefix) || AgentMessage.isAgentMessage(unwrapped) { return [] }
            if HCTag.unwrapFrom(unwrapped) != nil || ReloadPrompt.isPrompt(unwrapped) || Patrol.isAcceptMessage(unwrapped) { return [] }
            // A queued hc notice ("<hc>t1 is blocked…</hc>") has no text of the lead's; its
            // later user line holds only the notice, so an empty pending would never clear.
            let body = HCTag.splitNotes(unwrapped).0
            return body.isEmpty ? [] : [.queued(body)]
        case "user":
            // The summary Claude Code writes when it compacts the conversation is stored as a
            // user line, but nobody typed it.
            if obj["isCompactSummary"] as? Bool == true {
                return [.message(ChatMessage(id: uuid, speaker: .note, text: compactNote, timestamp: timestamp))]
            }
            guard let message = obj["message"] as? [String: Any] else { return [] }
            let text: String
            if let s = message["content"] as? String {
                text = s
            } else if let blocks = message["content"] as? [[String: Any]] {
                let texts = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }
                guard !texts.isEmpty, texts.count == blocks.count else { return [] }
                text = texts.joined(separator: "\n")
            } else {
                return []
            }
            // A dynamic /loop logs its command line again on every wake-up; only the one
            // the lead typed is news.
            if obj["turnOrigin"] as? String == "scheduled", commandLine(text.trimmingCharacters(in: .whitespacesAndNewlines)) != nil { return [] }
            return userMessages(text, id: uuid, timestamp: timestamp).map { .message($0) }
        case "attachment":
            // A message typed while the agent is working can be absorbed into the running
            // turn: the queue entry is removed and the text arrives as this attachment
            // instead of a user line.
            guard let attachment = obj["attachment"] as? [String: Any],
                  attachment["type"] as? String == "queued_command",
                  (attachment["commandMode"] as? String ?? "prompt") == "prompt",
                  let prompt = attachment["prompt"] as? String
            else { return [] }
            return userMessages(prompt, id: uuid, timestamp: timestamp).map { .message($0) }
        case "assistant":
            guard let message = obj["message"] as? [String: Any],
                  let blocks = message["content"] as? [[String: Any]]
            else { return [] }
            return blocks.enumerated().compactMap { index, block in
                guard block["type"] as? String == "text",
                      let text = block["text"] as? String,
                      !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else { return nil }
                return .message(ChatMessage(id: "\(uuid)#\(index)", speaker: .agent, text: text, timestamp: timestamp))
            }
        default:
            return []
        }
    }

    public static let compactNote = "会話を要約した"

    static let hiddenPrefixes = ["<command-", "<local-command-", "<system-reminder>", "<task-notification>", "Caveat: "]

    static func userMessages(_ raw: String, id: String, timestamp: Date?) -> [ChatMessage] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let command = commandLine(trimmed) {
            return [ChatMessage(id: id, speaker: .note, text: command, timestamp: timestamp)]
        }
        if let output = commandOutput(trimmed) {
            return output.isEmpty ? [] : [ChatMessage(id: id, speaker: .note, text: output, timestamp: timestamp)]
        }
        if hiddenPrefixes.contains(where: trimmed.hasPrefix) { return [] }
        let unwrapped = HCTag.stripPasted(trimmed)
        if ReloadPrompt.isPrompt(unwrapped) {
            return [ChatMessage(id: id, speaker: .user, text: unwrapped, timestamp: timestamp)]
        }
        if Patrol.isAcceptMessage(unwrapped) {
            return [ChatMessage(id: id, speaker: .app, text: unwrapped, timestamp: timestamp)]
        }

        if trimmed.hasPrefix("[Request interrupted") {
            return [ChatMessage(id: id, speaker: .note, text: trimmed, timestamp: timestamp)]
        }

        if let (from, body) = HCTag.unwrapFrom(unwrapped) {
            return [ChatMessage(id: id, speaker: .peer(from), text: body, timestamp: timestamp)]
        }
        if AgentMessage.isAgentMessage(unwrapped) {
            guard let report = AgentMessage.report(origin: [:], content: unwrapped) else { return [] }
            return [ChatMessage(id: id, speaker: .peer(AgentMessage.sender(name: nil)), text: report, timestamp: timestamp)]
        }

        let (body, notes) = HCTag.splitNotes(unwrapped)
        var result: [ChatMessage] = []
        if !body.isEmpty {
            result.append(ChatMessage(id: id, speaker: .user, text: body, timestamp: timestamp))
        }
        for (i, note) in notes.enumerated() {
            result.append(ChatMessage(id: "\(id)#note\(i)", speaker: .note, text: note, timestamp: timestamp))
        }
        return result
    }

    /// `/name args` of the line Claude Code logs for a slash command, whichever order its tags come in.
    static func commandLine(_ s: String) -> String? {
        guard s.hasPrefix("<command-"), let name = tag("command-name", in: s) else { return nil }
        let args = tag("command-args", in: s) ?? ""
        return args.isEmpty ? name : "\(name) \(args)"
    }

    /// What a local command such as `/model` printed, without terminal colors.
    static func commandOutput(_ s: String) -> String? {
        guard s.hasPrefix("<local-command-stdout>") || s.hasPrefix("<local-command-stderr>") else { return nil }
        let body = tag("local-command-stdout", in: s) ?? tag("local-command-stderr", in: s) ?? ""
        let ns = body as NSString
        return ansi.stringByReplacingMatches(in: body, range: NSRange(location: 0, length: ns.length), withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let ansi = try! NSRegularExpression(pattern: "\u{1B}\\[[0-9;?]*[A-Za-z]")

    private static func tag(_ name: String, in s: String) -> String? {
        guard let open = s.range(of: "<\(name)>"),
              let close = s.range(of: "</\(name)>", range: open.upperBound..<s.endIndex)
        else { return nil }
        return String(s[open.upperBound..<close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }
}

/// A message from another Claude session, such as the final report of a subagent (Agent tool).
enum AgentMessage {
    static let preface = "Another Claude session sent a message:"

    static func isAgentMessage(_ s: String) -> Bool {
        s.hasPrefix("<agent-message") || s.hasPrefix(preface)
    }

    static func sender(name: String?) -> String {
        guard let name, !name.isEmpty else { return "サブエージェント" }
        return "サブエージェント（\(name)）"
    }

    /// The report itself, without the frame Claude Code puts around it.
    static func report(origin: [String: Any], content: String?) -> String? {
        if let text = origin["handbackReportText"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let content, let open = content.range(of: "<agent-message"),
              let tagEnd = content.range(of: ">", range: open.upperBound..<content.endIndex)
        else { return (origin["body"] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } }
        var body = String(content[tagEnd.upperBound...])
        if let close = body.range(of: "</agent-message>", options: .backwards) { body = String(body[..<close.lowerBound]) }
        // The harness indents every line of a hand-back report under this line.
        if let follows = body.range(of: "The report follows:\n") {
            body = body[follows.upperBound...].split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.hasPrefix("  ") ? String($0.dropFirst(2)) : String($0) }
                .joined(separator: "\n")
        }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

enum HCTag {
    static func unwrapFrom(_ s: String) -> (String, String)? {
        guard s.hasPrefix("<hc from=\""), s.hasSuffix("</hc>"),
              let attrEnd = s.range(of: "\">")
        else { return nil }
        let from = String(s[s.index(s.startIndex, offsetBy: 10)..<attrEnd.lowerBound])
        let body = String(s[attrEnd.upperBound..<s.index(s.endIndex, offsetBy: -5)])
        return (from, body.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static let pastedTag = try! NSRegularExpression(pattern: #"</?pasted_content(?:\s[^>]*)?>"#)

    /// The text without the `<pasted_content id="…">` tags Claude Code wraps around long
    /// input, such as a long `hc send`, a long message Kazami sent, or a paste of the lead's.
    static func stripPasted(_ s: String) -> String {
        let ns = s as NSString
        return pastedTag.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: ns.length), withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func splitNotes(_ s: String) -> (String, [String]) {
        var body = s
        var notes: [String] = []
        while let open = body.range(of: "<hc>"),
              let close = body.range(of: "</hc>", range: open.upperBound..<body.endIndex) {
            notes.append(String(body[open.upperBound..<close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines))
            body.removeSubrange(open.lowerBound..<close.upperBound)
        }
        return (body.trimmingCharacters(in: .whitespacesAndNewlines), notes)
    }
}
