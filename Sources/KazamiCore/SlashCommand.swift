import Foundation

/// A slash command the agent's Claude Code accepts, offered while the lead types `/`.
public struct SlashCommand: Equatable, Sendable {
    public var name: String
    public var description: String
    public var argumentHint: String

    public init(name: String, description: String = "", argumentHint: String = "") {
        self.name = name
        self.description = description
        self.argumentHint = argumentHint
    }
}

public enum SlashCommands {
    /// The command name of a line the lead typed, such as `echo` for `/echo hello`.
    public static func name(of text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return nil }
        let name = trimmed.dropFirst().prefix { !$0.isWhitespace }
        guard !name.isEmpty, !name.contains("/") else { return nil }
        return String(name)
    }

    /// Whether a sent line and what the transcript recorded for it are the same command.
    /// Claude Code records `/pdf` as `/anthropic-skills:pdf`, and a skill only Claude may
    /// run as the bare `/name`, without its arguments.
    public static func sameCommand(_ sent: String, _ recorded: String) -> Bool {
        guard let a = name(of: sent), let b = name(of: recorded) else { return false }
        return a == b || a.hasSuffix(":" + b) || b.hasSuffix(":" + a)
    }

    /// The commands to offer for the draft: only while it is a single `/word`.
    public static func suggestions(for draft: String, in commands: [SlashCommand], limit: Int = 8) -> [SlashCommand] {
        guard draft.hasPrefix("/"), !draft.contains(where: \.isWhitespace) else { return [] }
        let query = draft.dropFirst().lowercased()
        func rank(_ c: SlashCommand) -> Int? {
            let name = c.name.lowercased()
            let short = name.split(separator: ":").last.map(String.init) ?? name
            if query.isEmpty { return 0 }
            if name.hasPrefix(query) || short.hasPrefix(query) { return name == query || short == query ? 0 : 1 }
            if name.contains(query) { return 2 }
            return nil
        }
        return commands.enumerated()
            .compactMap { i, c in rank(c).map { (rank: $0, index: i, command: c) } }
            .sorted { ($0.rank, $0.index) < ($1.rank, $1.index) }
            .prefix(limit)
            .map(\.command)
    }

    /// The draft after choosing a command, ready for its arguments.
    public static func complete(_ command: SlashCommand) -> String {
        "/\(command.name) "
    }

    /// Whether Return should fill in the chosen command instead of sending the draft.
    public static func returnCompletes(draft: String, choice: SlashCommand) -> Bool {
        draft.trimmingCharacters(in: .whitespaces) != "/\(choice.name)"
    }

    /// The commands of Claude Code's answer to an SDK `initialize` request.
    public static func parseInitialize(_ line: Data) -> [SlashCommand]? {
        guard let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              obj["type"] as? String == "control_response",
              let outer = obj["response"] as? [String: Any],
              let response = outer["response"] as? [String: Any],
              let commands = response["commands"] as? [[String: Any]]
        else { return nil }
        return commands.compactMap { c in
            guard let name = c["name"] as? String, !hidden(name) else { return nil }
            var description = c["description"] as? String ?? ""
            if let ending = c["descriptionEnding"] as? String, !ending.isEmpty, description.hasSuffix(ending) {
                description = String(description.dropLast(ending.count))
            }
            return SlashCommand(name: name, description: description, argumentHint: c["argumentHint"] as? String ?? "")
        }
    }

    static func hidden(_ name: String) -> Bool {
        name.hasPrefix("__") || name == "workflow-launch-exec"
    }

    /// Claude Code's answer to `initialize` plus the built-ins it leaves out because they only
    /// work in its terminal.
    public static func merged(_ fetched: [SlashCommand]) -> [SlashCommand] {
        let names = Set(fetched.map(\.name))
        return fetched + terminalOnly.filter { !names.contains($0.name) }
    }

    // Why a fixed list: `initialize` answers for a headless session, which has no
    // screens, so these never come back from it.
    static let terminalOnly: [SlashCommand] = [
        SlashCommand(name: "help", description: "Show help and available commands"),
        SlashCommand(name: "status", description: "Show version, account, model, MCP servers, and setup warnings"),
        SlashCommand(name: "resume", description: "Resume a previous session"),
        SlashCommand(name: "btw", description: "Ask a side question without interrupting Claude"),
        SlashCommand(name: "plan", description: "Turn on plan mode or view the plan"),
        SlashCommand(name: "tasks", description: "View and manage this session's background work"),
        SlashCommand(name: "skills", description: "List available skills"),
        SlashCommand(name: "permissions", description: "Manage allow and deny tool permission rules"),
        SlashCommand(name: "memory", description: "Edit CLAUDE.md files and memory settings"),
        SlashCommand(name: "hooks", description: "View hook configurations for tool events"),
        SlashCommand(name: "plugin", description: "Manage Claude Code plugins"),
        SlashCommand(name: "rewind", description: "Restore earlier code, conversation, or both"),
        SlashCommand(name: "export", description: "Export this session to a file or clipboard"),
        SlashCommand(name: "copy", description: "Copy the last response to clipboard (/copy 2 for the one before)"),
        SlashCommand(name: "add-dir", description: "Add a working directory"),
        SlashCommand(name: "release-notes", description: "View release notes"),
    ]

    /// The arguments for asking the agent's Claude Code which commands it has, without a
    /// turn: `agentCommand` plus a headless session that answers SDK control requests.
    // Why disable hooks: the home's SessionStart hook starts the patrol children, and
    // this short-lived session is not the agent.
    public static func probeArguments(agentCommand: [String]) -> [String] {
        Array(agentCommand.dropFirst()) + [
            "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
            "--no-session-persistence", "--settings", #"{"disableAllHooks":true}"#,
        ]
    }

    public static let initializeRequest = Data(#"{"type":"control_request","request_id":"kazami-commands","request":{"subtype":"initialize"}}"#.utf8 + [0x0A])
}

extension SlashCommands {
    /// Asks a short-lived headless Claude Code in `cwd` for its commands; nil when it cannot
    /// be started or does not answer in time.
    // Why not read ~/.claude/commands, skills and the plugin folders ourselves: which
    // plugins are on, how they are named and which skills a person may run are Claude
    // Code's rules, and `initialize` answers with them applied, without starting a turn.
    public static func fetch(agentCommand: [String], cwd: URL, timeout: TimeInterval = 15) async -> [SlashCommand]? {
        guard let program = agentCommand.first,
              let executable = program.contains("/") ? program : HCClient.which(program)
        else { return nil }
        return await withCheckedContinuation { (continuation: CheckedContinuation<[SlashCommand]?, Never>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = probeArguments(agentCommand: agentCommand)
            process.currentDirectoryURL = cwd
            process.environment = HCClient.childEnvironment
            let input = Pipe()
            let output = Pipe()
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            let once = Once(continuation)
            var buffer = LineBuffer()
            output.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    once.resume(nil)
                    return
                }
                for line in buffer.append(data) {
                    if let commands = parseInitialize(line) {
                        handle.readabilityHandler = nil
                        once.resume(commands)
                        if process.isRunning { process.terminate() }
                        return
                    }
                }
            }
            do {
                try process.run()
                input.fileHandleForWriting.write(initializeRequest)
            } catch {
                output.fileHandleForReading.readabilityHandler = nil
                once.resume(nil)
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if process.isRunning { process.terminate() }
                once.resume(nil)
            }
        }
    }
}

private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<[SlashCommand]?, Never>?

    init(_ continuation: CheckedContinuation<[SlashCommand]?, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: [SlashCommand]?) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(returning: value)
    }
}
