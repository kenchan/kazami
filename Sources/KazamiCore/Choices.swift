import Foundation

/// Options the agent offers at the end of a reply, under a line that is only the marker.
public struct Choices: Equatable, Sendable {
    public static let marker = "【選択肢】"

    /// The reply without the options.
    public var body: String
    public var options: [String]

    // Why a marker instead of reading any closing list as options: replies often end
    // with a plain list of findings, which must not turn into buttons.
    public static func parse(_ text: String) -> Choices? {
        let lines = text.components(separatedBy: "\n")
        guard let at = lines.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces) == marker }) else { return nil }
        var options: [String] = []
        for line in lines[(at + 1)...] {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            guard trimmed.hasPrefix("- ") else { return nil }
            let option = trimmed.dropFirst(2).trimmingCharacters(in: .whitespaces)
            if !option.isEmpty { options.append(option) }
        }
        guard !options.isEmpty else { return nil }
        let body = lines[..<at].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return Choices(body: body, options: options)
    }
}
