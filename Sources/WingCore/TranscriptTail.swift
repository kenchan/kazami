import Foundation

public struct LineBuffer {
    private var pending = Data()

    public init() {}

    public mutating func append(_ data: Data) -> [Data] {
        pending.append(data)
        var lines: [Data] = []
        while let nl = pending.firstIndex(of: 0x0A) {
            let line = pending[pending.startIndex..<nl]
            if !line.isEmpty { lines.append(Data(line)) }
            pending = Data(pending[pending.index(after: nl)...])
        }
        return lines
    }
}

public final class TranscriptTail {
    public let url: URL
    private let initialBytes: UInt64
    private var offset: UInt64 = 0
    private var buffer = LineBuffer()
    private var started = false

    public init(url: URL, initialBytes: UInt64 = 2_000_000) {
        self.url = url
        self.initialBytes = initialBytes
    }

    public func poll() -> [TranscriptEntry] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd() else { return [] }

        var skipFirstLine = false
        if !started {
            started = true
            if end > initialBytes {
                offset = end - initialBytes
                skipFirstLine = true
            }
        }
        if end < offset {
            offset = 0
            buffer = LineBuffer()
        }
        guard end > offset else { return [] }

        try? handle.seek(toOffset: offset)
        guard let data = try? handle.read(upToCount: Int(end - offset)) else { return [] }
        offset += UInt64(data.count)

        var lines = buffer.append(data)
        if skipFirstLine, !lines.isEmpty { lines.removeFirst() }
        return lines.flatMap(TranscriptDecoder.decode(line:))
    }
}

public enum SessionLocator {
    public static var defaultClaudeHome: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
    }

    public static func sessionID(pid: Int, claudeHome: URL = defaultClaudeHome) -> String? {
        let file = claudeHome.appendingPathComponent("sessions/\(pid).json")
        guard let data = try? Data(contentsOf: file),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }
        return obj["sessionId"] as? String
    }

    // Why not derive the project dir from cwd: Claude Code's path encoding is
    // undocumented and the session can move dirs; the sessionId is unique anyway.
    public static func transcriptURL(sessionID: String, claudeHome: URL = defaultClaudeHome) -> URL? {
        let projects = claudeHome.appendingPathComponent("projects")
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)
        else { return nil }
        return dirs
            .map { $0.appendingPathComponent("\(sessionID).jsonl") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    public static func transcriptURL(pid: Int, claudeHome: URL = defaultClaudeHome) -> URL? {
        sessionID(pid: pid, claudeHome: claudeHome).flatMap { transcriptURL(sessionID: $0, claudeHome: claudeHome) }
    }
}
