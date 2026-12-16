import Foundation

public struct VoiceSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var shortcut: String
    public var silenceSeconds: Double
    public var sendAfterSeconds: Double
    public var locale: String

    public init(enabled: Bool = true, shortcut: String = "ctrl+option+w", silenceSeconds: Double = 90, sendAfterSeconds: Double = 1.5, locale: String = "ja-JP") {
        self.enabled = enabled
        self.shortcut = shortcut
        self.silenceSeconds = silenceSeconds
        self.sendAfterSeconds = sendAfterSeconds
        self.locale = locale
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = VoiceSettings()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        shortcut = try c.decodeIfPresent(String.self, forKey: .shortcut) ?? d.shortcut
        silenceSeconds = try c.decodeIfPresent(Double.self, forKey: .silenceSeconds) ?? d.silenceSeconds
        sendAfterSeconds = try c.decodeIfPresent(Double.self, forKey: .sendAfterSeconds) ?? d.sendAfterSeconds
        locale = try c.decodeIfPresent(String.self, forKey: .locale) ?? d.locale
    }
}

/// A global shortcut in Carbon terms (virtual key code and modifier mask).
public struct Shortcut: Equatable, Sendable {
    public static let command: UInt32 = 0x0100
    public static let shift: UInt32 = 0x0200
    public static let option: UInt32 = 0x0800
    public static let control: UInt32 = 0x1000

    public let keyCode: UInt32
    public let modifiers: UInt32
    public let display: String

    private static let modifierNames: [String: (UInt32, String)] = [
        "ctrl": (control, "⌃"), "control": (control, "⌃"), "⌃": (control, "⌃"),
        "option": (option, "⌥"), "opt": (option, "⌥"), "alt": (option, "⌥"), "⌥": (option, "⌥"),
        "cmd": (command, "⌘"), "command": (command, "⌘"), "⌘": (command, "⌘"),
        "shift": (shift, "⇧"), "⇧": (shift, "⇧"),
    ]

    private static let keys: [String: UInt32] = [
        "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05, "z": 0x06, "x": 0x07, "c": 0x08, "v": 0x09,
        "b": 0x0B, "q": 0x0C, "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10, "t": 0x11, "1": 0x12, "2": 0x13, "3": 0x14,
        "4": 0x15, "6": 0x16, "5": 0x17, "9": 0x19, "7": 0x1A, "8": 0x1C, "0": 0x1D, "o": 0x1F, "u": 0x20, "i": 0x22,
        "p": 0x23, "l": 0x25, "j": 0x26, "k": 0x28, "n": 0x2D, "m": 0x2E, "space": 0x31,
        "f1": 0x7A, "f2": 0x78, "f3": 0x63, "f4": 0x76, "f5": 0x60, "f6": 0x61, "f7": 0x62, "f8": 0x64,
        "f9": 0x65, "f10": 0x6D, "f11": 0x67, "f12": 0x6F,
    ]

    public init?(_ text: String) {
        let parts = text.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let key = parts.last, let code = Self.keys[key] else { return nil }
        var mask: UInt32 = 0
        var symbols: [UInt32: String] = [:]
        for name in parts.dropLast() {
            guard let (bit, symbol) = Self.modifierNames[name] else { return nil }
            mask |= bit
            symbols[bit] = symbol
        }
        guard mask != 0 || key.hasPrefix("f") else { return nil }
        keyCode = code
        modifiers = mask
        display = [Self.control, Self.option, Self.shift, Self.command].compactMap { symbols[$0] }.joined() + (key == "space" ? "Space" : key.uppercased())
    }
}

public enum VoiceCue: Equatable, Sendable {
    case listening
    case hearing
    case sent
}

public enum VoiceAction: Equatable, Sendable {
    case send(String)
    case end(VoiceEndReason)
}

public enum VoiceEndReason: Equatable, Sendable {
    case silence
    case user
}

/// Turns a stream of transcription results into one message per utterance, and decides
/// when a voice session has been silent long enough to close.
public struct VoiceSessionState: Sendable {
    public let settings: VoiceSettings
    public private(set) var finals: [String] = []
    public private(set) var volatile = ""
    private var lastFinalAt: Date?
    private var lastSpeechAt: Date
    private var lastSentAt: Date?

    public init(settings: VoiceSettings, startedAt: Date) {
        self.settings = settings
        lastSpeechAt = startedAt
    }

    public func cue(at now: Date) -> VoiceCue {
        if !volatile.isEmpty || !finals.isEmpty { return .hearing }
        if let lastSentAt, now.timeIntervalSince(lastSentAt) < 2 { return .sent }
        return .listening
    }

    public mutating func heard(_ text: String, isFinal: Bool, at now: Date) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if isFinal {
            volatile = ""
            if !t.isEmpty {
                finals.append(t)
                lastFinalAt = now
                lastSpeechAt = now
            }
        } else {
            volatile = t
            if !t.isEmpty { lastSpeechAt = now }
        }
    }

    public mutating func tick(at now: Date) -> [VoiceAction] {
        var actions: [VoiceAction] = []
        if volatile.isEmpty, let lastFinalAt, now.timeIntervalSince(lastFinalAt) >= settings.sendAfterSeconds, let text = flush(at: now) {
            actions.append(.send(text))
        }
        if volatile.isEmpty, finals.isEmpty, now.timeIntervalSince(lastSpeechAt) >= settings.silenceSeconds {
            actions.append(.end(.silence))
        }
        return actions
    }

    public mutating func stop(at now: Date) -> [VoiceAction] {
        if !volatile.isEmpty {
            finals.append(volatile)
            volatile = ""
        }
        return (flush(at: now).map { [VoiceAction.send($0)] } ?? []) + [.end(.user)]
    }

    private mutating func flush(at now: Date) -> String? {
        defer {
            finals = []
            lastFinalAt = nil
        }
        let text = finals.joined()
        guard !text.isEmpty else { return nil }
        lastSentAt = now
        return text
    }
}
