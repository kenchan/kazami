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

    /// The space to show the agent in: the one it was in while it still exists, else one with its name.
    // Why not the remembered id alone: Herdr drops a space once its last tab is gone, so
    // an agent stopped together with its children comes back to a space with a new id.
    public func space(remembered: String?, name: String) -> String? {
        if let remembered, spaces.contains(where: { $0.id == remembered }) { return remembered }
        return spaces.first { $0.name == name }?.id
    }

    public func terminals(inSpace id: String) -> [Terminal] {
        spaces.first { $0.id == id }?.tabs.flatMap(\.terminals) ?? []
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
        "#!/bin/sh\nexec \(shellQuoted(hcPath)) attach \(shellQuoted(terminal))\n"
    }

    static func shellQuoted(_ word: String) -> String {
        "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

public enum HerdrAdopt {
    public static func spaceRequest(name: String, folder: String, focus: Bool) -> String {
        let request: [String: Any] = ["name": name, "folder": folder, "focus": focus]
        let data = try! JSONSerialization.data(withJSONObject: request, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    // Why no herdr.tab: the agent gets a tab of its own, which Herdr makes, instead of
    // landing in whichever tab of the space a child already has.
    public static func labelArguments(terminal: String, space: String) -> [String] {
        ["label", terminal, "herdr.space=\(space)"]
    }

    public static func renameTabRequest(tab: String, name: String) -> String {
        let data = try! JSONSerialization.data(withJSONObject: ["id": tab, "name": name], options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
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
