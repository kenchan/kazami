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
    static let localNotePrefix = "local-"

    /// A note Kazami wrote itself, such as why something was not sent, and not one made from the transcript.
    public var isLocalNote: Bool { speaker == .note && id.hasPrefix(Self.localNotePrefix) }

    static let unreachableSuffix = "#unreachable"

    /// The note that Claude Code gave up on reaching the API.
    public var saysUnreachable: Bool { speaker == .note && id.hasSuffix(Self.unreachableSuffix) }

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
    /// A slash command's record. Its text can differ from what the lead sent.
    case command(ChatMessage)
    /// A prompt or command the agent booked has reached it. Nobody typed it.
    case scheduled(ChatMessage)
    case turnEnded
    /// The turn ended without an answer, since Claude Code could not reach the API.
    case unreachable(id: String, at: Date?)
}

public enum TranscriptDecoder {
    public static func decode(line: Data) -> [TranscriptEntry] {
        guard !isToolResult(line),
              let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let type = obj["type"] as? String
        else { return [] }
        if obj["isSidechain"] as? Bool == true { return [] }

        let uuid = obj["uuid"] as? String ?? UUID().uuidString
        // Why not at once: reading a date takes longer than the rest of a line, and most lines show nothing.
        lazy var timestamp = (obj["timestamp"] as? String).flatMap(parseDate)

        // Why before the isMeta check: a subagent's hand-back is a meta user line, and it
        // is the only place its report reaches the transcript.
        if type == "user", let origin = obj["origin"] as? [String: Any], let kind = origin["kind"] as? String, kind != "human" {
            guard kind == "peer", let report = AgentMessage.report(origin: origin, content: (obj["message"] as? [String: Any])?["content"] as? String)
            else { return [] }
            return [.message(ChatMessage(id: uuid, speaker: .peer(AgentMessage.sender(name: origin["name"] as? String)), text: report, timestamp: timestamp))]
        }
        // Why before the isMeta check: a booked prompt is a meta user line, but a booked
        // command is not.
        if type == "user", obj["scheduledTaskId"] is String,
           let content = (obj["message"] as? [String: Any])?["content"] as? String {
            let body = SlashCommand.recorded(content)?.text ?? HCTag.splitNotes(HCTag.stripPasted(content)).0
            return body.isEmpty ? [] : [.scheduled(ChatMessage(id: uuid, speaker: .note, text: body, timestamp: timestamp))]
        }
        if obj["isMeta"] as? Bool == true { return [] }

        switch type {
        case "system":
            if obj["subtype"] as? String == "local_command", let content = obj["content"] as? String, let command = SlashCommand.recorded(content) {
                return [.command(command.message(id: uuid, timestamp: timestamp))]
            }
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
            if hiddenPrefixes.contains(where: unwrapped.hasPrefix) || AgentMessage.isAgentMessage(unwrapped) { return [] }
            if HCTag.unwrapFrom(unwrapped) != nil || ReloadPrompt.isPrompt(unwrapped) || Patrol.isAcceptMessage(unwrapped) || WatchOffer.isPrompt(unwrapped) { return [] }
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
            if let command = SlashCommand.recorded(text) {
                return [.command(command.message(id: uuid, timestamp: timestamp))]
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
            if obj["isApiErrorMessage"] as? Bool == true, blocks.contains(where: { ($0["text"] as? String).map(APIRetry.saysUnreachable) == true }) {
                return [.unreachable(id: uuid + ChatMessage.unreachableSuffix, at: timestamp)]
            }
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

    public static var compactNote: String { String(localized: "The conversation was summarized") }

    /// What the chat shows in place of a prompt the agent booked.
    static func scheduledNote(for message: ChatMessage) -> String {
        String(localized: "A scheduled request arrived: \(message.foldedPreview() ?? message.text)")
    }

    static let hiddenPrefixes = ["<command-", "<local-command-", "<system-reminder>", "<task-notification>", "Caveat: "]

    static func userMessages(_ raw: String, id: String, timestamp: Date?) -> [ChatMessage] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if hiddenPrefixes.contains(where: trimmed.hasPrefix) { return [] }
        let unwrapped = HCTag.stripPasted(trimmed)
        if ReloadPrompt.isPrompt(unwrapped) {
            return [ChatMessage(id: id, speaker: .user, text: unwrapped, timestamp: timestamp)]
        }
        if WatchOffer.isPrompt(unwrapped) {
            return [ChatMessage(id: id, speaker: .note, text: WatchOffer.note, timestamp: timestamp)]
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

    /// Whether the line is a tool's result, told from its start. An image in one makes the line
    /// close to 1 MB, and the chat shows none of it. False when the start does not say.
    // Why not look for "tool_result" anywhere: the input of a tool can hold it, in a line that
    // also has the agent's words.
    static func isToolResult(_ line: Data) -> Bool {
        let head = line.prefix(2048)
        guard let content = head.range(of: Data(#""content":"#.utf8)),
              head[..<content.lowerBound].range(of: Data(#""role":"user","#.utf8))?.upperBound == content.lowerBound,
              let type = head[content.upperBound...].range(of: Data(#""type":"#.utf8))
        else { return false }
        return head[content.upperBound...].starts(with: Data("[{".utf8))
            && head[type.upperBound...].starts(with: Data(#""tool_result""#.utf8))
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
        guard let name, !name.isEmpty else { return String(localized: "Subagent") }
        return String(localized: "Subagent (\(name))")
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

    private static let pastedTag = try! NSRegularExpression(pattern: #"</?pasted_content(?:[^\S\n][^<>\n]*)?>"#)

    /// The text without the `<pasted_content id="…">` tags Claude Code wraps around long
    /// input, such as a long `hc send`, a long message Kazami sent, or a paste of the lead's.
    static func stripPasted(_ s: String) -> String {
        let ns = s as NSString
        return pastedTag.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: ns.length), withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // Why not end a note with a log at the first `</hc>`: a log can hold that text itself, and
    // what follows it would show as the lead's words. hc ends the note with the address it
    // began with, after at most 20 lines. A log can hold that end too, so the real one is
    // anywhere from the first match to the last. hc cuts a line at 300 characters, but Claude
    // Code makes it longer when it writes `<\pasted_content` for a tag in the log.
    private static let toFirstEnd = knownNote(repeating: "{1,20}?")
    private static let toLastEnd = knownNote(repeating: "{1,20}")
    private static func knownNote(repeating count: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: #"""
            <hc>(?<address>[^\s<>]{1,200})(?:\ (?<name>[^/]{1,255}?))??
            \ (?:is\ blocked\ \((?<blocked>[^()\n]{0,200})\)|(?<failed>hit\ an\ error)(?::\ (?<error>[^\n]{1,1000}))?|exited\ \((?<exited>[^()\n]{0,200})\))\.
            (?:\ (?:See|Read):\ hc\ read\ \k<address>|\ Last\ lines:\n(?:[^\n]{0,1000}+\n)\#(count)Read:\ hc\ read\ \k<address>)</hc>
            """#, options: .allowCommentsAndWhitespace)
    }
    private static let forAgent = try! NSRegularExpression(pattern: #"\s*(?:Last lines:|(?:See|Read): hc\b).*$"#)

    /// The text without hc's own notes (`<hc>t1 build exited (exit 0). …</hc>`), and one line
    /// for each note that says what happened. The log and the hint to run hc are left out.
    static func splitNotes(_ s: String) -> (String, [String]) {
        let ns = s as NSString
        func range(from start: Int) -> NSRange { NSRange(location: start, length: ns.length - start) }
        var body = "", notes: [String] = [], end = 0
        var logMayReach = 0
        while true {
            let open = ns.range(of: "<hc>", options: .literal, range: range(from: end))
            guard open.location != NSNotFound else { break }
            let close = ns.range(of: "</hc>", options: .literal, range: range(from: NSMaxRange(open)))
            guard close.location != NSNotFound else { break }
            let before = max(end, min(logMayReach, open.location))
            body += ns.substring(with: NSRange(location: before, length: open.location - before))
            if let known = toFirstEnd.firstMatch(in: s, options: .anchored, range: range(from: open.location)) {
                notes.append(line(for: known, in: ns))
                end = NSMaxRange(known.range)
                // Why not only from `open`: a tag inside this note can be the real start of the next.
                var start = open
                while start.location != NSNotFound {
                    if let longest = toLastEnd.firstMatch(in: s, options: .anchored, range: range(from: start.location)) {
                        logMayReach = max(logMayReach, NSMaxRange(longest.range))
                    }
                    start = ns.range(of: "<hc>", options: .literal, range: NSRange(location: NSMaxRange(start), length: end - NSMaxRange(start)))
                }
            } else {
                // Why not always: before `logMayReach` this can be a log's own words.
                if open.location >= logMayReach {
                    notes.append(firstLine(ns.substring(with: NSRange(location: NSMaxRange(open), length: close.location - NSMaxRange(open)))))
                }
                end = NSMaxRange(close)
            }
        }
        body += ns.substring(from: max(end, logMayReach))
        return (body.trimmingCharacters(in: .whitespacesAndNewlines), notes.filter { !$0.isEmpty })
    }

    private static func firstLine(_ note: String) -> String {
        let first = note.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines)[0]
        return forAgent.stringByReplacingMatches(in: first, range: NSRange(location: 0, length: (first as NSString).length), withTemplate: "")
    }

    private static func line(for note: NSTextCheckingResult, in text: NSString) -> String {
        func group(_ name: String) -> String? {
            let range = note.range(withName: name)
            guard range.location != NSNotFound else { return nil }
            return text.substring(with: range).components(separatedBy: .newlines).joined(separator: " ")
        }
        let who = group("name") ?? group("address") ?? ""
        if let kind = group("blocked") { return kind == "question" ? String(localized: "\(who) waits for an answer") : String(localized: "\(who) needs a confirmation") }
        if group("failed") != nil {
            return String(localized: "\(who) hit an error") + (group("error").map { ": \($0)" } ?? "")
        }
        let how = group("exited") ?? ""
        if ["exit 0", "exited", "ended"].contains(how) { return String(localized: "\(who) finished") }
        return how.hasPrefix("exit ") ? String(localized: "\(who) failed (\(how))") : String(localized: "\(who) stopped midway (\(how))")
    }
}
