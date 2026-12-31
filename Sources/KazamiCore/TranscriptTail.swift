import Foundation

public struct LineBuffer {
    private var pending = Data()

    public init() {}

    public mutating func append(_ data: Data) -> [Data] {
        var lines: [Data] = []
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            guard let base = bytes.baseAddress else { return }
            var start = 0
            while let nl = memchr(base + start, 0x0A, bytes.count - start) {
                let end = UnsafeRawPointer(nl) - base
                pending.append(contentsOf: bytes[start..<end])
                if !pending.isEmpty { lines.append(pending) }
                pending = Data()
                start = end + 1
            }
            pending.append(contentsOf: bytes[start...])
        }
        return lines
    }
}

/// Reads the lines of a file from the last to the first, a chunk at a time.
struct BackwardLineReader {
    private let handle: FileHandle
    private let chunkBytes: Int
    /// Where the part of the file not read yet ends.
    private var position: UInt64
    /// The part of the file before this is not read.
    private let floor: UInt64
    /// The bytes read and not returned yet. They follow `position`.
    private var chunk = Data()
    /// The later parts of the line that `chunk` ends in the middle of, last part first.
    private var tails: [Data] = []

    init(handle: FileHandle, end: UInt64, chunkBytes: Int = 1 << 20, limit: UInt64 = .max) {
        self.handle = handle
        self.chunkBytes = chunkBytes
        position = end
        floor = end > limit ? end - limit : 0
    }

    /// Whether lines were left out because of the limit.
    var isCut: Bool { floor > 0 && position == floor && chunk.isEmpty && tails.isEmpty }

    /// The line before the last one returned, without its newline, or nil at the start of the
    /// file or, without the line that is cut there, at the limit. The first call gives what follows the file's last newline, which can be empty.
    mutating func next() throws -> Data? {
        while true {
            if let nl = lastNewline() {
                let line = joined(chunk[(nl + 1)...])
                chunk = chunk[..<nl]
                return line
            }
            if position == floor {
                if floor > 0 {
                    chunk = Data()
                    tails = []
                    return nil
                }
                guard !chunk.isEmpty || !tails.isEmpty else { return nil }
                let line = joined(chunk)
                chunk = Data()
                return line
            }
            if !chunk.isEmpty { tails.append(Data(chunk)) }
            let count = min(UInt64(chunkBytes), position - floor)
            position -= count
            try handle.seek(toOffset: position)
            chunk = try handle.read(upToCount: Int(count)) ?? Data()
            guard chunk.count == Int(count) else { throw CocoaError(.fileReadCorruptFile) }
        }
    }

    private func lastNewline() -> Int? {
        chunk.withUnsafeBytes { bytes in
            bytes.lastIndex(of: 0x0A).map { chunk.startIndex + $0 }
        }
    }

    private mutating func joined(_ head: Data) -> Data {
        var line = Data(head)
        for tail in tails.reversed() { line.append(tail) }
        tails = []
        return line
    }
}

/// How far back the chat goes when Kazami opens a transcript that is already there: over all of
/// the last `seconds`, and on until it has `messages` of what the user and the agent said.
/// It reads no more than the last `bytes`.
public struct TranscriptWindow: Sendable {
    public var seconds: TimeInterval
    public var messages: Int
    public var bytes: UInt64

    public init(seconds: TimeInterval = Conversation.questionLifetime, messages: Int = 200, bytes: UInt64 = 256 << 20) {
        self.seconds = seconds
        self.messages = messages
        self.bytes = bytes
    }
}

public final class TranscriptTail {
    public enum Problem: Equatable, Sendable {
        case missing
        case unreadable(String)
    }

    public let url: URL
    public private(set) var problem: Problem?
    /// Whether the first call reached the limit before it had all of the last `window.seconds`.
    public private(set) var leftOutRecent = false
    private let window: TranscriptWindow
    private var offset: UInt64 = 0
    private var buffer = LineBuffer()
    private var started = false

    public init(url: URL, window: TranscriptWindow = TranscriptWindow()) {
        self.url = url
        self.window = window
    }

    /// What was written since the last call. The first call, and one after the file got shorter,
    /// gives the end of the file as far back as `window` says.
    public func poll(now: Date = Date()) -> [TranscriptEntry] {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            problem = FileManager.default.fileExists(atPath: url.path) ? .unreadable(error.localizedDescription) : .missing
            return []
        }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd() else {
            problem = .unreadable(String(localized: "it cannot be read to the end"))
            return []
        }
        problem = nil

        if !started || end < offset {
            started = false
            do {
                let entries = try readBack(handle, from: end, now: now)
                started = true
                return entries
            } catch {
                problem = .unreadable(error.localizedDescription)
                return []
            }
        }
        guard end > offset else { return [] }

        try? handle.seek(toOffset: offset)
        guard let data = try? handle.read(upToCount: Int(end - offset)) else { return [] }
        offset += UInt64(data.count)
        return buffer.append(data).flatMap(TranscriptDecoder.decode(line:))
    }

    // Why not map the file into memory: Kazami would crash if the file got shorter meanwhile.
    private func readBack(_ handle: FileHandle, from end: UInt64, now: Date) throws -> [TranscriptEntry] {
        var reader = BackwardLineReader(handle: handle, end: end, limit: window.bytes)
        let unfinished = try reader.next() ?? Data()
        let since = now.addingTimeInterval(-window.seconds)
        var found: [[TranscriptEntry]] = []
        var said = 0, fromTurnStart = 0, coversTime = false, turnEnded = false, atTurnStart = false
        // Why not stop in the middle of a turn: what the agent said in a heartbeat would show in
        // the chat without the prompt that hides it.
        while !(coversTime && said >= window.messages && atTurnStart) {
            // Why not without a pool: the copies of all lines and chunks would stay until the end.
            let more = try autoreleasepool {
                guard let line = try reader.next() else { return false }
                var entries = TranscriptDecoder.decode(line: line)
                // Why not keep them all: what was queued before a turn ended has been taken or
                // removed since, and one that was removed would wait in the chat for good.
                if turnEnded { entries.removeAll { if case .queued = $0 { true } else { false } } }
                for entry in entries {
                    switch entry {
                    case .turnEnded:
                        turnEnded = true
                    case .message(let message), .command(let message):
                        if let at = message.timestamp, at < since { coversTime = true }
                        if message.isSaid { said += 1 }
                        atTurnStart = message.speaker != .agent && message.speaker != .note
                    case .queued, .scheduled, .unreachable:
                        break
                    }
                }
                if !entries.isEmpty { found.append(entries) }
                if atTurnStart { fromTurnStart = found.count }
                return true
            }
            if !more { break }
        }
        leftOutRecent = reader.isCut && !coversTime
        if reader.isCut, fromTurnStart > 0 { found.removeLast(found.count - fromTurnStart) }
        offset = end
        buffer = LineBuffer()
        _ = buffer.append(unfinished)
        return found.reversed().flatMap { $0 }
    }
}

private extension ChatMessage {
    /// Whether the user or the agent said it. The prompts of a heartbeat and an answer that
    /// there is nothing to say do not show in the chat.
    var isSaid: Bool {
        switch speaker {
        case .user: !HeartbeatPrompt.isPrompt(text) && !ReloadPrompt.isPrompt(text)
        case .agent: !HeartbeatPrompt.isOK(text)
        case .peer, .app, .note: false
        }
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

    public static func firstSession(pids: [Int], claudeHome: URL = defaultClaudeHome) -> String? {
        pids.lazy.compactMap { sessionID(pid: $0, claudeHome: claudeHome) }.first
    }

    public static func descendants(of root: Int, in table: [(pid: Int, ppid: Int)]) -> [Int] {
        var children: [Int: [Int]] = [:]
        for row in table { children[row.ppid, default: []].append(row.pid) }
        var result: [Int] = []
        var queue = [root]
        while !queue.isEmpty {
            let pid = queue.removeFirst()
            result.append(pid)
            queue.append(contentsOf: children[pid, default: []].sorted())
        }
        return result
    }

    public static func processTable() -> [(pid: Int, ppid: Int)] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-A", "-o", "pid=,ppid="]
        let pipe = Pipe()
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line in
            let cols = line.split(separator: " ").compactMap { Int($0) }
            return cols.count == 2 ? (cols[0], cols[1]) : nil
        }
    }
}
