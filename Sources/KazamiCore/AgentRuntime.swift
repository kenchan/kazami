import Foundation

public protocol AgentRuntime: Sendable {
    func ensureRunning() async throws -> String
    func detail(_ address: String) async throws -> TerminalDetail
    /// Returns false when Claude Code took the text without starting a turn, as it does for
    /// a local command such as `/cost`, or for text typed into a screen it has open.
    @discardableResult func send(_ address: String, text: String) async throws -> Bool
    func events(_ address: String) -> AsyncStream<HCEvent>
    func openInTerminal(_ address: String) async throws
    func terminals() async throws -> [TerminalSummary]
    func focus(_ terminal: String) async throws
}

public protocol HCCommands: Sendable {
    func listTerminals() async throws -> [TerminalSummary]
    func launch(_ arguments: [String]) async throws -> String
    func detail(_ terminal: String) async throws -> TerminalDetail
    @discardableResult func send(_ terminal: String, text: String) async throws -> Bool
    func events(_ terminal: String) -> AsyncStream<HCEvent>
    func openViewer(_ terminal: String, spaceName: String, folder: String, commandFile: URL) async throws
    func focusInHerdr(_ terminal: String) async throws
    func adoptInHerdr(_ terminal: String, spaceName: String, folder: String, space: String?) async throws -> String
    func herdrSpace(remembered: String?, name: String, folder: String) async throws -> HerdrSpace
    func settleInHerdr(_ terminal: String, space: HerdrSpace, tabName: String) async throws
}

public struct HerdrSpace: Equatable, Sendable {
    public var id: String
    /// The shell Herdr started in a space made for the agent, closed once the agent's tab is there.
    public var shell: String?

    public init(id: String, shell: String? = nil) {
        self.id = id
        self.shell = shell
    }
}

extension HCCommands {
    public func focusInHerdr(_ terminal: String) async throws { throw HCError.notFound("herdr-app") }
    public func adoptInHerdr(_ terminal: String, spaceName: String, folder: String, space: String?) async throws -> String { throw HCError.notFound("herdr-app") }
    public func herdrSpace(remembered: String?, name: String, folder: String) async throws -> HerdrSpace { throw HCError.notFound("herdr-app") }
    public func settleInHerdr(_ terminal: String, space: HerdrSpace, tabName: String) async throws { throw HCError.notFound("herdr-app") }
}

extension HCClient: HCCommands {}

public enum Delivery {
    /// Whether text sent to the agent's terminal reaches Claude Code.
    // Why not trust the terminal name alone: if claude exits, the kept terminal
    // falls back to a shell, and hc clears the agent status when that happens.
    public static func reachesAgent(status: AgentStatus?, exited: Bool) -> Bool {
        status != nil && !exited
    }
}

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
        // An agent started again (renamed, or after its pane was closed) goes back where
        // "端末で開く" last showed it; one never shown stays out of the window.
        let space: HerdrSpace? = if let remembered = home.loadState().herdrSpace {
            try? await hc.herdrSpace(remembered: remembered, name: terminalName, folder: homePath)
        } else { nil }
        let arguments = launchArguments(newSessionID: newSession, herdrSpace: space?.id)
        // Read after the await, so a heartbeat or routine time saved meanwhile is kept.
        var state = home.loadState()
        if arguments.contains("--session-id") { state.sessionID = newSession }
        if let space { state.herdrSpace = space.id }
        if arguments.contains("--session-id") || space != nil { try home.saveState(state) }
        let address = try await hc.launch(arguments)
        if let space {
            let hc = hc, name = terminalName
            Task { try? await hc.settleInHerdr(address, space: space, tabName: name) }
        }
        return address
    }

    func launchArguments(newSessionID: String = "new-session", herdrSpace: String? = nil) -> [String] {
        let homePath = home.url.standardizedFileURL.path
        var claude = home.loadConfig().agentCommand
        // Why not `claude --continue`: it exits with "No conversation found" in a
        // fresh home, and it would pick whichever session ran there last.
        if let id = home.loadState().sessionID, transcriptExists(id) {
            claude += ["--resume", id]
        } else {
            claude += ["--session-id", newSessionID]
        }
        let herdr = herdrSpace.map { ["--label", "herdr.space=\($0)"] } ?? []
        return ["run", "--bg", "--json", "--no-parent", "--keep",
                "--name", terminalName, "--label", "kazami.home=\(homePath)"] + herdr
            + ["--cwd", homePath, "--"] + claude
    }

    public func detail(_ address: String) async throws -> TerminalDetail {
        try await hc.detail(address)
    }

    @discardableResult public func send(_ address: String, text: String) async throws -> Bool {
        try await hc.send(address, text: text)
    }

    public func events(_ address: String) -> AsyncStream<HCEvent> {
        hc.events(address)
    }

    public func openInTerminal(_ address: String) async throws {
        if let space = try? await hc.adoptInHerdr(address, spaceName: terminalName, folder: home.url.standardizedFileURL.path, space: home.loadState().herdrSpace) {
            var state = home.loadState()
            state.herdrSpace = space
            try? home.saveState(state)
            return
        }
        try await hc.openViewer(address, spaceName: terminalName, folder: home.url.standardizedFileURL.path,
                                commandFile: home.url.appendingPathComponent(".kazami/attach.command"))
    }

    public func terminals() async throws -> [TerminalSummary] {
        try await hc.listTerminals()
    }

    /// Brings a terminal's Herdr pane forward, or opens a viewer when it has none.
    public func focus(_ terminal: String) async throws {
        // Why check here and not only where links are drawn: a link the agent wrote
        // by hand reaches this without Kazami having drawn it.
        guard Linkify.isTerminalWord(terminal), try await hc.listTerminals().contains(where: { $0.address == terminal || $0.name == terminal }) else {
            throw HCError.notFound("動いている端末 \(terminal)")
        }
        if (try? await hc.focusInHerdr(terminal)) != nil { return }
        try await hc.openViewer(terminal, spaceName: terminal, folder: home.url.standardizedFileURL.path,
                                commandFile: home.url.appendingPathComponent(".kazami/attach-\(terminal).command"))
    }
}
