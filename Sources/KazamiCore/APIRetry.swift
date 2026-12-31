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
        // Why not look further up: what is above the lowest such line is not what Claude Code does now.
        guard let start = lines.lastIndex(where: { $0.starts(with: Self.spinner) }) else { return nil }
        let wrapped = lines[(start + 1)...].prefix(4).prefix { $0.hasPrefix("  ") }
        let line = ([lines[start]] + wrapped).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
        guard let match = line.firstMatch(of: Self.countdown), let attempt = Int(match.2), let limit = Int(match.3) else { return nil }
        self.init(reason: String(match.1), attempt: attempt, limit: limit)
    }

    // Why not any line: the agent's messages and the output of tools can quote one. Those are
    // indented or start with ⏺, and what the user typed starts with ❯.
    nonisolated(unsafe) private static let spinner = #/[^\s\w⏺❯>─│╭╰] /#
    nonisolated(unsafe) private static let countdown = #/^. (.+?) · retrying in [0-9hms ]+ · attempt ([0-9]+)/([0-9]+)/#

    /// Whether the network is the reason, and not an error the API answered with.
    public var isUnreachable: Bool { Self.saysUnreachable(reason) }

    /// The texts are those in https://code.claude.com/docs/en/errors that lead to its section on the network.
    static func saysUnreachable(_ text: String) -> Bool {
        ["Can't reach the API server", "Connection refused", "No internet route", "Couldn't connect through your proxy", "Connection dropped",
         "Unable to connect to API", "Check your internet connection"]
            .contains(where: text.contains)
    }

    /// For the line under the agent's name.
    public var title: String {
        isUnreachable ? String(localized: "Can’t reach Claude") : String(localized: "Trying again")
    }

    public var message: String {
        isUnreachable
            ? String(localized: "Can’t reach Claude. Trying again automatically (\(attempt)/\(limit))")
            : String(localized: "The request to Claude failed. Trying again automatically (\(attempt)/\(limit))")
    }
}

/// Decides when to read the agent's screen for a retry, and which reads still count.
public struct RetryWatch: Sendable {
    /// How long a read may take before it is given up.
    public static let limit: TimeInterval = 10

    public private(set) var retry: APIRetry?
    private var read = 0
    private var since: Date?

    public init() {}

    /// The number of the read to start now, or nil when there is none to start.
    public mutating func start(working: Bool, now: Date) -> Int? {
        guard working else {
            clear()
            return nil
        }
        if let since {
            guard now.timeIntervalSince(since) > Self.limit else { return nil }
            retry = nil
        }
        read += 1
        since = now
        return read
    }

    /// `screen` is nil when it could not be read. A read that was given up or came before a `clear` changes nothing.
    public mutating func finish(_ read: Int, screen: String?) {
        guard read == self.read, since != nil else { return }
        since = nil
        retry = screen.flatMap(APIRetry.init(screen:))
    }

    /// For when the agent stops working.
    public mutating func clear() {
        retry = nil
        since = nil
    }
}
