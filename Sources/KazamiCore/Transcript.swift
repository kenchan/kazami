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
        if obj["isSidechain"] as? Bool == true || obj["isMeta"] as? Bool == true { return [] }

        let uuid = obj["uuid"] as? String ?? UUID().uuidString
        let timestamp = (obj["timestamp"] as? String).flatMap(parseDate)

        switch type {
        case "system":
            return obj["subtype"] as? String == "turn_duration" ? [.turnEnded] : []
        case "queue-operation":
            guard obj["operation"] as? String == "enqueue",
                  let content = obj["content"] as? String
            else { return [] }
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            // Why not show a queued report as pending: pending reads as the lead's own
            // unsent message; the report shows as the child's once the agent takes it.
            let unwrapped = HCTag.stripPasted(trimmed)
            // Its user line is hidden, so a pending bubble for it would never clear.
            if hiddenPrefixes.contains(where: unwrapped.hasPrefix) { return [] }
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
        if trimmed.hasPrefix("<command-name>"),
           let end = trimmed.range(of: "</command-name>") {
            let command = String(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 14)..<end.lowerBound])
            return [ChatMessage(id: id, speaker: .note, text: command, timestamp: timestamp)]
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

    private static func parseDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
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
