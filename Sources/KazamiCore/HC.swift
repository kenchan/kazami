import Foundation
import os

public struct AgentStatus: Codable, Equatable, Sendable {
    public var state: String
    public var msg: String?
    public var kind: String?
    public var app: String?

    public init(state: String, msg: String? = nil, kind: String? = nil, app: String? = nil) {
        self.state = state
        self.msg = msg
        self.kind = kind
        self.app = app
    }

    /// The state in the user's words; a state Kazami does not know stays as hc says it.
    public var title: String {
        switch state {
        case "working": String(localized: "Working")
        case "blocked": String(localized: "Needs a confirmation")
        case "error": String(localized: "Error")
        case "idle", "done": String(localized: "Idle")
        default: state
        }
    }

    /// What it says about the state, when it says anything.
    public var message: String? { msg?.isEmpty == false ? msg : nil }

    /// The line under the agent's name. Only an error brings its message: what the agent
    /// works on is under the chat, and what it waits for is in the banner.
    public var summary: String {
        guard state == "error", let message else { return title }
        return "\(title) · \(message)"
    }
}

/// What Kazami knows about the agent, in words. The last status stays after the agent is
/// gone, so whether it is comes first.
public struct AgentCondition: Equatable, Sendable {
    public var status: AgentStatus?
    public var exited: Bool
    public var error: String?
    public var attached: Bool
    public var hasTranscript: Bool
    /// hc gave a status since Kazami attached. One that is gone then means Claude exited to a shell.
    public var hadStatus: Bool
    /// The last retry seen. It counts only while the agent works.
    private var lastRetry: APIRetry?

    public init(status: AgentStatus?, exited: Bool = false, error: String? = nil, attached: Bool = true, hasTranscript: Bool = true, hadStatus: Bool = true, retry: APIRetry? = nil) {
        self.status = status
        self.exited = exited
        self.error = error
        self.attached = attached
        self.hasTranscript = hasTranscript
        self.hadStatus = hadStatus
        lastRetry = retry
    }

    private var running: Bool { !exited && error == nil && attached && status != nil }

    /// The state the agent is in now: the last one hc gave, "exited", or nil before Kazami is attached.
    public var state: String? { exited ? "exited" : attached ? status?.state : nil }

    /// Set while Claude Code waits to send a request again.
    public var retry: APIRetry? { running && state == "working" ? lastRetry : nil }

    /// The line under the agent's name.
    public var line: String {
        if exited { return String(localized: "Ended") }
        if let error { return error }
        guard attached else { return String(localized: "Starting…") }
        if let retry { return retry.title }
        if let status { return status.summary }
        if hadStatus { return String(localized: "Not running") }
        return hasTranscript ? String(localized: "Checking its state") : String(localized: "Looking for the transcript")
    }

    /// For a tooltip, where nothing else says what the agent works on or waits for.
    public var detail: String {
        if let retry { return retry.message }
        guard running, let status, status.state != "error", let message = status.message else { return line }
        return message
    }

    /// `cue` is what the voice input is doing, `attention` whether a suggestion waits for an answer.
    public func tooltip(name: String, cue: String?, attention: Bool) -> String {
        "\(name) — \(cue ?? (attention && running ? String(localized: "A patrol noticed something") : detail))"
    }
}

public struct TerminalSummary: Codable, Identifiable, Equatable, Sendable {
    public var address: String
    public var name: String?
    public var agent: String?
    public var cwd: String?
    public var status: String?
    public var `where`: String?

    public var id: String { address }

}

public struct TerminalDetail: Codable, Equatable, Sendable {
    public struct Foreground: Codable, Equatable, Sendable {
        public var pid: Int?
        public var name: String?
    }

    public var address: String
    public var name: String?
    public var title: String?
    public var pid: Int?
    public var state: String
    public var status: AgentStatus?
    public var foreground: Foreground?
    public var argv: [String]?
    public var labels: [String: String]?
    /// Why a finished terminal ended, such as "killed".
    public var reason: String?
}

public enum HCEvent: Equatable, Sendable {
    case status(AgentStatus?)
    case foreground(pid: Int?)
    case finished
    case other
}

public enum HCEventDecoder {
    public static func decode(line: Data, terminal: String) -> HCEvent? {
        guard let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let params = obj["params"] as? [String: Any],
              params["terminal"] as? String == terminal,
              let type = params["type"] as? String
        else { return nil }
        let data = params["data"] as? [String: Any] ?? [:]
        switch type {
        case "status":
            guard let s = data["status"] as? [String: Any], let state = s["state"] as? String else {
                return .status(nil)
            }
            return .status(AgentStatus(state: state, msg: s["msg"] as? String, kind: s["kind"] as? String, app: s["app"] as? String))
        case "foreground":
            return .foreground(pid: data["pid"] as? Int)
        case "finished", "removed":
            return .finished
        default:
            return .other
        }
    }
}

public enum HCError: Error, LocalizedError {
    case notFound(String)
    case failed(command: String, code: Int32, stderr: String)

    public var errorDescription: String? {
        switch self {
        case .notFound("hc"): return String(localized: "hc (herdr-core) was not found. Install it as https://github.com/herdrdev/herdr-core says, then open Kazami again.")
        case .notFound(let tool): return String(localized: "Could not find \(tool)")
        case .failed(let command, let code, let stderr):
            let detail = (try? JSONSerialization.jsonObject(with: Data(stderr.utf8))) as? [String: Any]
            let err = detail?["error"] as? [String: Any]
            let message = err?["message"] as? String ?? stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return String(localized: "\(command) failed (exit \(code)): \(message)")
        }
    }

    public var isBlocked: Bool {
        if case .failed(_, 9, _) = self { return true }
        return false
    }
}

public struct HCClient: Sendable {
    public let hcPath: String
    public let herdrAppPath: String?

    public init(hcPath: String, herdrAppPath: String?) {
        self.hcPath = hcPath
        self.herdrAppPath = herdrAppPath
    }

    public static func locate() throws -> HCClient {
        guard let hc = which("hc") else { throw HCError.notFound("hc") }
        return HCClient(hcPath: hc, herdrAppPath: which("herdr-app"))
    }

    static func which(_ tool: String) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let envPath = ProcessInfo.processInfo.environment["PATH"]?.split(separator: ":").map(String.init) ?? []
        let candidates = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"] + envPath
        return candidates.map { "\($0)/\(tool)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    // Why not inherit the environment as is: when kazami itself runs inside an hc
    // terminal, HC_TERMINAL_ID makes hc wrap sends in <hc from="..."> tags.
    static var childEnvironment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: "HC_TERMINAL_ID")
        return env
    }

    public func listTerminals() async throws -> [TerminalSummary] {
        struct Listing: Decodable { var terminals: [TerminalSummary] }
        let out = try await run(hcPath, ["ls", "--json"])
        return try JSONDecoder().decode(Listing.self, from: out).terminals
    }

    public func detail(_ terminal: String) async throws -> TerminalDetail {
        let out = try await run(hcPath, ["get", "--json", terminal])
        return try JSONDecoder().decode(TerminalDetail.self, from: out)
    }

    public func launch(_ arguments: [String]) async throws -> String {
        struct Launched: Decodable { var address: String }
        let out = try await run(hcPath, arguments)
        return try JSONDecoder().decode(Launched.self, from: out).address
    }

    public func remove(_ terminal: String) async {
        _ = try? await run(hcPath, ["kill", terminal])
        _ = try? await run(hcPath, ["rm", terminal])
    }

    // Why not a default for the limit below: HCCommands asks for this one, and its own, which finds no hc, would be used instead.
    public func screen(_ terminal: String) async throws -> String {
        try await screen(terminal, limit: RetryWatch.limit)
    }

    /// Ends hc and throws when it takes longer than `limit`, so that reads do not pile up.
    func screen(_ terminal: String, limit: TimeInterval) async throws -> String {
        String(decoding: try await run(hcPath, ["read", "--lines", "0", terminal], limit: limit), as: UTF8.self)
    }

    public func send(_ terminal: String, text: String) async throws {
        _ = try await run(hcPath, ["send", "--json", "--", terminal, text])
    }

    /// Shows the agent's own terminal in Herdr, so its sub-agents list under it, and
    /// returns the space it is in.
    // Why not an `hc attach` viewer (as before): Herdr nests sub-agents under the
    // terminal whose address is their parent, and a viewer has another address.
    // Closing the pane now ends the agent; AgentRecovery brings it back with --resume.
    public func adoptInHerdr(_ terminal: String, spaceName: String, folder: String, space remembered: String?) async throws -> String {
        guard let herdr = herdrAppPath else { throw HCError.notFound("herdr-app") }
        let id: String
        if let place = try await herdrLayout(herdr).place(of: terminal) {
            id = place.space
        } else {
            let space = try await herdrSpace(herdr, remembered: remembered, name: spaceName, folder: folder, focus: true)
            _ = try await run(hcPath, HerdrAdopt.labelArguments(terminal: terminal, space: space.id))
            try await settleInHerdr(terminal, space: space, tabName: spaceName)
            id = space.id
        }
        _ = try await run(herdr, ["do", "agent.focus", "--terminal", terminal])
        _ = try await run("/usr/bin/open", ["-b", "dev.herdr.app"])
        return id
    }

    /// Finds the space to show a terminal in, making it without moving the person there when it is gone.
    public func herdrSpace(remembered: String?, name: String, folder: String) async throws -> HerdrSpace {
        guard let herdr = herdrAppPath else { throw HCError.notFound("herdr-app") }
        return try await herdrSpace(herdr, remembered: remembered, name: name, folder: folder, focus: false)
    }

    private func herdrSpace(_ herdr: String, remembered: String?, name: String, folder: String, focus: Bool) async throws -> HerdrSpace {
        if let id = try await herdrLayout(herdr).space(remembered: remembered, name: name) {
            return HerdrSpace(id: id)
        }
        struct Created: Decodable { var space: String; var terminal: String? }
        let out = try await run(herdr, ["do", "space.new", HerdrAdopt.spaceRequest(name: name, folder: folder, focus: focus)])
        let created = try JSONDecoder().decode(Created.self, from: out)
        return HerdrSpace(id: created.space, shell: created.terminal)
    }

    /// Once a terminal labelled with `space` shows up, names its tab and closes what it replaces.
    // Why wait before closing the new space's shell: if it goes before the terminal's
    // tab appears, Herdr removes the whole space and the terminal stays hidden.
    public func settleInHerdr(_ terminal: String, space: HerdrSpace, tabName: String) async throws {
        guard let herdr = herdrAppPath else { throw HCError.notFound("herdr-app") }
        var layout = try await herdrLayout(herdr)
        for _ in 0..<25 where layout.place(of: terminal) == nil {
            try await Task.sleep(nanoseconds: 200_000_000)
            layout = try await herdrLayout(herdr)
        }
        guard let place = layout.place(of: terminal) else { throw HCError.notFound(String(localized: "the tab of \(terminal) in Herdr")) }
        _ = try await run(herdr, ["do", "tab.rename", HerdrAdopt.renameTabRequest(tab: place.tab, name: tabName)])
        var leftovers: [String] = []
        for other in layout.terminals(inSpace: space.id) where other.terminal != terminal {
            guard let pane = other.pane else { continue }
            if other.terminal == space.shell {
                leftovers.append(pane)
            } else if let argv = try? await detail(other.terminal).argv, HerdrAdopt.isViewer(argv: argv, of: terminal) {
                leftovers.append(pane)
            }
        }
        for pane in leftovers { _ = try? await run(herdr, ["do", "pane.close", "--pane", pane]) }
    }

    private func herdrLayout(_ herdr: String) async throws -> HerdrLayout {
        try JSONDecoder().decode(HerdrLayout.self, from: try await run(herdr, ["ls"]))
    }

    // Why a viewer for terminals other than Kazami's own agent: a child's pane would end
    // it, and the children of the agent already list under it once it is adopted.
    public func openViewer(_ terminal: String, spaceName: String, folder: String, commandFile: URL) async throws {
        guard Linkify.isTerminalWord(terminal) else { throw HCError.notFound(String(localized: "the terminal \(terminal)")) }
        if let herdr = herdrAppPath, (try? await showInHerdr(herdr, terminal: terminal, spaceName: spaceName, folder: folder)) != nil {
            return
        }
        try AttachView.commandFile(hcPath: hcPath, terminal: terminal).write(to: commandFile, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: commandFile.path)
        _ = try await run("/usr/bin/open", ["-a", "Terminal", commandFile.path])
    }

    public func focusInHerdr(_ terminal: String) async throws {
        guard let herdr = herdrAppPath else { throw HCError.notFound("herdr-app") }
        _ = try await run(herdr, ["do", "agent.focus", "--terminal", terminal])
        _ = try await run("/usr/bin/open", ["-b", "dev.herdr.app"])
    }

    private func showInHerdr(_ herdr: String, terminal: String, spaceName: String, folder: String) async throws {
        let layout = try JSONDecoder().decode(HerdrLayout.self, from: try await run(herdr, ["ls"]))
        if let viewer = layout.viewer(spaceName: spaceName) {
            _ = try await run(herdr, ["do", "space.select", "--id", viewer.space])
            _ = try await run(herdr, ["do", "tab.select", "--id", viewer.tab])
        } else {
            struct Created: Decodable { var tab: String? }
            let out = try await run(herdr, ["do", "space.new", AttachView.herdrSpaceRequest(spaceName: spaceName, folder: folder, hcPath: hcPath, terminal: terminal)])
            if let tab = try? JSONDecoder().decode(Created.self, from: out).tab {
                _ = try? await run(herdr, ["do", "tab.rename", HerdrAdopt.renameTabRequest(tab: tab, name: spaceName)])
            }
        }
        _ = try await run("/usr/bin/open", ["-b", "dev.herdr.app"])
    }

    public func events(_ terminal: String) -> AsyncStream<HCEvent> {
        stream(["events", "--json", "--terminal", terminal]) { HCEventDecoder.decode(line: $0, terminal: terminal).map { [$0] } ?? [] }
    }


    private func stream<T: Sendable>(_ arguments: [String], decode: @escaping @Sendable (Data) -> [T]) -> AsyncStream<T> {
        AsyncStream { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: hcPath)
            process.arguments = arguments
            process.environment = Self.childEnvironment
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            var buffer = LineBuffer()
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    continuation.finish()
                    return
                }
                for line in buffer.append(data) {
                    for item in decode(line) { continuation.yield(item) }
                }
            }
            continuation.onTermination = { _ in
                if process.isRunning { process.terminate() }
            }
            do {
                try process.run()
            } catch {
                continuation.finish()
            }
        }
    }

    private func run(_ executable: String, _ args: [String], limit: TimeInterval? = nil) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = args
            process.environment = Self.childEnvironment
            let out = Pipe()
            let err = Pipe()
            process.standardOutput = out
            process.standardError = err
            let group = DispatchGroup()
            var stdout = Data()
            var stderr = Data()
            group.enter()
            process.terminationHandler = { _ in group.leave() }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
                return
            }
            let name = ([URL(fileURLWithPath: executable).lastPathComponent] + args.prefix(1)).joined(separator: " ")
            let resumed = OSAllocatedUnfairLock(initialState: false)
            let finish: @Sendable (Result<Data, any Error>) -> Void = { result in
                let first = resumed.withLock { done in
                    defer { done = true }
                    return !done
                }
                if first { continuation.resume(with: result) }
            }
            if let limit {
                DispatchQueue.global().asyncAfter(deadline: .now() + limit) {
                    // Why not terminate(): a program that hangs may not act on it.
                    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                    // Why not wait for the output to end: a program that hc started can keep it open.
                    finish(.failure(HCError.failed(command: name, code: SIGKILL, stderr: "no answer in \(Int(limit)) s")))
                }
            }
            group.enter()
            DispatchQueue.global().async {
                stderr = err.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }
            group.enter()
            DispatchQueue.global().async {
                stdout = out.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }
            group.notify(queue: .global()) {
                if process.terminationStatus == 0 {
                    finish(.success(stdout))
                } else {
                    finish(.failure(HCError.failed(command: name, code: process.terminationStatus, stderr: String(decoding: stderr, as: UTF8.self))))
                }
            }
        }
    }
}
