import Foundation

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
        case .notFound(let tool): return "\(tool) が見つかりません"
        case .failed(let command, let code, let stderr):
            let detail = (try? JSONSerialization.jsonObject(with: Data(stderr.utf8))) as? [String: Any]
            let err = detail?["error"] as? [String: Any]
            let message = err?["message"] as? String ?? stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return "\(command) が失敗しました (exit \(code)): \(message)"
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

    public func send(_ terminal: String, text: String) async throws {
        _ = try await run(hcPath, ["send", "--json", terminal, text])
    }

    /// Shows the agent's own terminal in Herdr, so its sub-agents list under it.
    // Why not an `hc attach` viewer (as before): Herdr nests sub-agents under the
    // terminal whose address is their parent, and a viewer has another address.
    // Closing the pane now ends the agent; AgentRecovery brings it back with --resume.
    public func adoptInHerdr(_ terminal: String, spaceName: String, folder: String) async throws {
        guard let herdr = herdrAppPath else { throw HCError.notFound("herdr-app") }
        var layout = try await herdrLayout(herdr)
        if layout.place(of: terminal) == nil {
            var shell: String?
            let target: (space: String, tab: String)
            if let existing = layout.viewer(spaceName: spaceName) {
                target = existing
            } else {
                struct Created: Decodable { var space: String; var tab: String; var terminal: String? }
                let out = try await run(herdr, ["do", "space.new", HerdrAdopt.spaceRequest(name: spaceName, folder: folder)])
                let created = try JSONDecoder().decode(Created.self, from: out)
                target = (created.space, created.tab)
                shell = created.terminal
            }
            _ = try await run(hcPath, HerdrAdopt.labelArguments(terminal: terminal, space: target.space, tab: target.tab))
            for _ in 0..<20 where layout.place(of: terminal) == nil {
                try await Task.sleep(nanoseconds: 200_000_000)
                layout = try await herdrLayout(herdr)
            }
            var leftovers: [String] = []
            for other in layout.terminals(inTab: target.tab) where other.terminal != terminal {
                guard let pane = other.pane else { continue }
                if other.terminal == shell {
                    leftovers.append(pane)
                } else if let argv = try? await detail(other.terminal).argv, HerdrAdopt.isViewer(argv: argv, of: terminal) {
                    leftovers.append(pane)
                }
            }
            for pane in leftovers { _ = try? await run(herdr, ["do", "pane.close", "--pane", pane]) }
        }
        _ = try await run(herdr, ["do", "agent.focus", "--terminal", terminal])
        _ = try await run("/usr/bin/open", ["-b", "dev.herdr.app"])
    }

    private func herdrLayout(_ herdr: String) async throws -> HerdrLayout {
        try JSONDecoder().decode(HerdrLayout.self, from: try await run(herdr, ["ls"]))
    }

    // Why a viewer for terminals other than Kazami's own agent: a child's pane would end
    // it, and the children of the agent already list under it once it is adopted.
    public func openViewer(_ terminal: String, spaceName: String, folder: String, commandFile: URL) async throws {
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
            _ = try await run(herdr, ["do", "space.new", AttachView.herdrSpaceRequest(spaceName: spaceName, folder: folder, hcPath: hcPath, terminal: terminal)])
        }
        _ = try await run("/usr/bin/open", ["-b", "dev.herdr.app"])
    }

    public func events(_ terminal: String) -> AsyncStream<HCEvent> {
        stream(["events", "--json", "--terminal", terminal]) { HCEventDecoder.decode(line: $0, terminal: terminal).map { [$0] } ?? [] }
    }

    public func watchAll() -> AsyncStream<WatchEvent> {
        stream(["events", "--json"], decode: WatchDecoder.decode(line:))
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

    private func run(_ executable: String, _ args: [String]) async throws -> Data {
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
                    continuation.resume(returning: stdout)
                } else {
                    let name = ([URL(fileURLWithPath: executable).lastPathComponent] + args.prefix(1)).joined(separator: " ")
                    continuation.resume(throwing: HCError.failed(command: name, code: process.terminationStatus, stderr: String(decoding: stderr, as: UTF8.self)))
                }
            }
        }
    }
}
