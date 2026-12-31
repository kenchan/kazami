import Foundation

/// What Claude Code says on its screen while it waits to send a request to the API again.
public struct APIRetry: Equatable, Sendable {
    /// Why, in Claude Code's words.
    public var reason: String
    public var attempt: Int
    public var limit: Int

    public init(reason: String, attempt: Int, limit: Int) {
        self.reason = reason
        self.attempt = attempt
        self.limit = limit
    }

    /// Reads the line above the input box, such as `✻ Can't reach the API server (ENOTFOUND) · retrying in 3m 30s · attempt 13/22`.
    /// nil when it is not there, as when Claude is only slow.
    // Why not the transcript: it gets the same line for each request, sent again or not, and nothing
    // when one gets through, so a long answer after a retry would read as no connection. The hooks,
    // the status in hc and ~/.claude/sessions do not tell of a retry at all.
    public init?(screen: String) {
        let lines = screen.components(separatedBy: "\n")
        for (i, first) in lines.enumerated().reversed() where first.starts(with: Self.spinner) {
            // A narrow terminal wraps the line and indents the rest.
            let rest = lines[(i + 1)...].prefix(4).prefix { $0.hasPrefix("  ") }
            let line = ([first] + rest).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
            guard let match = line.firstMatch(of: Self.countdown), let attempt = Int(match.2), let limit = Int(match.3) else { continue }
            self.init(reason: String(match.1), attempt: attempt, limit: limit)
            return
        }
        return nil
    }

    // Why not any line: the agent's messages and the output of tools can quote one. Those are
    // indented or start with ⏺, and what the user typed starts with ❯.
    nonisolated(unsafe) private static let spinner = #/[^\s\w⏺❯>─│╭╰] /#
    nonisolated(unsafe) private static let countdown = #/^. (.+?) · retrying in [0-9hms ]+ · attempt ([0-9]+)/([0-9]+)/#

    /// Whether the network is the reason, and not an error the API answered with.
    public var isUnreachable: Bool { Self.saysUnreachable(reason) }

    /// The texts are those in https://code.claude.com/docs/en/errors that lead to its section on the network.
    static func saysUnreachable(_ text: String) -> Bool {
        ["Can't reach the API server", "Connection refused", "No internet route", "Couldn't connect through your proxy", "Connection dropped"]
            .contains(where: text.contains)
    }

    /// For the line under the agent's name.
    public var title: String {
        isUnreachable ? String(localized: "No connection") : String(localized: "Trying again")
    }

    public var message: String {
        isUnreachable
            ? String(localized: "Can’t reach Claude. Trying again automatically (\(attempt)/\(limit))")
            : String(localized: "The request to Claude failed. Trying again automatically (\(attempt)/\(limit))")
    }
}
