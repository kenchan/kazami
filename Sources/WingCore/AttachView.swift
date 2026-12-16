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
        public var status: String?
    }

    public var spaces: [Space]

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
