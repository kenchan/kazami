import Foundation

public struct HerdrLayout: Decodable, Equatable, Sendable {
    public struct Space: Decodable, Equatable, Sendable {
        public var id: String
        public var name: String?
        public var tabs: [Tab]
    }

    public struct Tab: Decodable, Equatable, Sendable {
        public var id: String
        public var name: String?
        public var terminals: [Terminal]
    }

    public struct Terminal: Decodable, Equatable, Sendable {
        public var terminal: String
        public var pane: String?
        public var status: String?
    }

    public var spaces: [Space]

    public func place(of terminal: String) -> (space: String, tab: String)? {
        for space in spaces {
            for tab in space.tabs where tab.terminals.contains(where: { $0.terminal == terminal }) {
                return (space.id, tab.id)
            }
        }
        return nil
    }

    public func terminals(inTab id: String) -> [Terminal] {
        spaces.flatMap(\.tabs).first { $0.id == id }?.terminals ?? []
    }

    public func viewer(spaceName: String) -> (space: String, tab: String)? {
        for space in spaces where space.name == spaceName {
            if let tab = space.tabs.first(where: { !$0.terminals.isEmpty }) {
                return (space.id, tab.id)
            }
        }
        return nil
    }
}

public enum AttachView {
    public static func herdrSpaceRequest(spaceName: String, folder: String, hcPath: String, terminal: String) -> String {
        let request: [String: Any] = [
            "name": spaceName,
            "folder": folder,
            "argv": [hcPath, "attach", terminal],
            "focus": true,
        ]
        let data = try! JSONSerialization.data(withJSONObject: request, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    public static func commandFile(hcPath: String, terminal: String) -> String {
        "#!/bin/sh\nexec '\(hcPath)' attach '\(terminal)'\n"
    }
}

public enum HerdrAdopt {
    public static func spaceRequest(name: String, folder: String) -> String {
        let request: [String: Any] = ["name": name, "folder": folder, "focus": true]
        let data = try! JSONSerialization.data(withJSONObject: request, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    public static func labelArguments(terminal: String, space: String, tab: String) -> [String] {
        ["label", terminal, "herdr.space=\(space)", "herdr.tab=\(tab)"]
    }

    /// Whether a terminal is an `hc attach` viewer of `terminal`, however a shell wraps it.
    public static func isViewer(argv: [String], of terminal: String) -> Bool {
        argv.count >= 2 && argv[argv.count - 2] == "attach" && argv.last == terminal
    }
}

/// When Kazami starts its agent again by itself after the agent's Herdr pane was closed.
public struct AgentRecovery: Equatable, Sendable {
    public static let window: TimeInterval = 600
    public static let limit = 3
    public private(set) var restarts: [Date] = []

    public init() {}

    /// A pane close ends the terminal as "killed"; only a terminal Kazami put in Herdr is
    /// brought back, so an `hc kill` of an agent that was never shown there stays final.
    public static func wasClosedInHerdr(_ detail: TerminalDetail) -> Bool {
        detail.state != "live" && detail.reason == "killed" && detail.labels?["herdr.space"] != nil
    }

    public mutating func allow(at now: Date) -> Bool {
        restarts = restarts.filter { now.timeIntervalSince($0) < Self.window }
        guard restarts.count < Self.limit else { return false }
        restarts.append(now)
        return true
    }
}
