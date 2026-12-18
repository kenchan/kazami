import Foundation

public protocol AgentRuntime: Sendable {
    func ensureRunning() async throws -> String
    func detail(_ address: String) async throws -> TerminalDetail
    func send(_ address: String, text: String) async throws
    func events(_ address: String) -> AsyncStream<HCEvent>
    func openInTerminal(_ address: String) async throws
    func terminals() async throws -> [TerminalSummary]
    func focus(_ terminal: String) async throws
}

public protocol HCCommands: Sendable {
    func listTerminals() async throws -> [TerminalSummary]
    func launch(_ arguments: [String]) async throws -> String
    func detail(_ terminal: String) async throws -> TerminalDetail
    func send(_ terminal: String, text: String) async throws
    func events(_ terminal: String) -> AsyncStream<HCEvent>
    func openViewer(_ terminal: String, spaceName: String, folder: String, commandFile: URL) async throws
    func focusInHerdr(_ terminal: String) async throws
    func adoptInHerdr(_ terminal: String, spaceName: String, folder: String) async throws
}

extension HCCommands {
    public func focusInHerdr(_ terminal: String) async throws { throw HCError.notFound("herdr-app") }
    public func adoptInHerdr(_ terminal: String, spaceName: String, folder: String) async throws { throw HCError.notFound("herdr-app") }
}

extension HCClient: HCCommands {}

public enum RuntimeError: Error, LocalizedError, Equatable {
    case nameTaken(name: String, cwd: String?)
    case notClaude(address: String, agent: String?)

    public var errorDescription: String? {
        switch self {
        case .nameTaken(let name, let cwd):
            return "hc の terminal 名 \(name) は別の場所（\(cwd ?? "不明")）で使われています。kazami.json の terminalName を変えてください"
        case .notClaude(let address, let agent):
            return "\(address) で Claude Code が動いていません（\(agent ?? "シェル")）。端末で開いて claude を起動し直すか、terminal を閉じてください"
        }
    }
}

public struct HCClaudeRuntime: AgentRuntime {
    public let home: AgentHome
    public let terminalName: String
    let hc: HCCommands
    let transcriptExists: @Sendable (String) -> Bool

    public init(home: AgentHome, terminalName: String, hc: HCCommands,
                transcriptExists: (@Sendable (String) -> Bool)? = nil) {
        self.home = home
        self.terminalName = terminalName
        self.hc = hc
        self.transcriptExists = transcriptExists ?? { id in
            if let hook = home.hookSessions().first(where: { $0.sessionID == id }) {
                return FileManager.default.fileExists(atPath: hook.transcriptPath)
            }
            return SessionLocator.transcriptURL(sessionID: id) != nil
        }
    }

    public func ensureRunning() async throws -> String {
        let homePath = home.url.standardizedFileURL.path
        if let existing = try await hc.listTerminals().first(where: { $0.name == terminalName }) {
            // Resolved, so an agent started in ~/wing still matches after ~/wing became a
            // link to ~/kazami.
            let resolved = { (path: String) in URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path }
            guard existing.cwd.map(resolved) == resolved(homePath) else {
                throw RuntimeError.nameTaken(name: terminalName, cwd: existing.cwd)
            }
            guard existing.agent?.hasPrefix("claude") == true else {
                throw RuntimeError.notClaude(address: existing.address, agent: existing.agent)
            }
            return existing.address
        }
        let newSession = UUID().uuidString.lowercased()
        let arguments = launchArguments(newSessionID: newSession)
        if arguments.contains("--session-id") {
            var state = home.loadState()
            state.sessionID = newSession
            try home.saveState(state)
        }
        return try await hc.launch(arguments)
    }

    func launchArguments(newSessionID: String = "new-session") -> [String] {
        let homePath = home.url.standardizedFileURL.path
        var claude = home.loadConfig().agentCommand
        // Why not `claude --continue`: it exits with "No conversation found" in a
        // fresh home, and it would pick whichever session ran there last.
        if let id = home.loadState().sessionID, transcriptExists(id) {
            claude += ["--resume", id]
        } else {
            claude += ["--session-id", newSessionID]
        }
        return ["run", "--bg", "--json", "--no-parent", "--keep",
                "--name", terminalName, "--label", "kazami.home=\(homePath)",
                "--cwd", homePath, "--"] + claude
    }

    public func detail(_ address: String) async throws -> TerminalDetail {
        try await hc.detail(address)
    }

    public func send(_ address: String, text: String) async throws {
        try await hc.send(address, text: text)
    }

    public func events(_ address: String) -> AsyncStream<HCEvent> {
        hc.events(address)
    }

    public func openInTerminal(_ address: String) async throws {
        if (try? await hc.adoptInHerdr(address, spaceName: terminalName, folder: home.url.standardizedFileURL.path)) != nil { return }
        try await hc.openViewer(address, spaceName: terminalName, folder: home.url.standardizedFileURL.path,
                                commandFile: home.url.appendingPathComponent(".kazami/attach.command"))
    }

    public func terminals() async throws -> [TerminalSummary] {
        try await hc.listTerminals()
    }

    /// Brings a terminal's Herdr pane forward, or opens a viewer when it has none.
    public func focus(_ terminal: String) async throws {
        if (try? await hc.focusInHerdr(terminal)) != nil { return }
        try await hc.openViewer(terminal, spaceName: terminal, folder: home.url.standardizedFileURL.path,
                                commandFile: home.url.appendingPathComponent(".kazami/attach-\(terminal).command"))
    }
}
