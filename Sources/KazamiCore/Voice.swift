import Foundation

public struct VoiceSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var shortcut: String
    public var silenceSeconds: Double
    public var pause: UtterancePause
    public var locale: String

    public init(enabled: Bool = true, shortcut: String = "ctrl+option+w", silenceSeconds: Double = 90, pause: UtterancePause = UtterancePause(), locale: String = "ja-JP") {
        self.enabled = enabled
        self.shortcut = shortcut
        self.silenceSeconds = silenceSeconds
        self.pause = pause
        self.locale = locale
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = VoiceSettings()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        shortcut = try c.decodeIfPresent(String.self, forKey: .shortcut) ?? d.shortcut
        silenceSeconds = try c.decodeIfPresent(Double.self, forKey: .silenceSeconds) ?? d.silenceSeconds
        pause = try c.decodeIfPresent(UtterancePause.self, forKey: .pause) ?? d.pause
        locale = try c.decodeIfPresent(String.self, forKey: .locale) ?? d.locale
    }
}

/// How long to wait after the speaker pauses before sending, judged from how the
/// Japanese transcript ends: a finished sentence or request goes out quickly, a
/// sentence that is clearly going on (a connective, a comma, a filler) waits longer.
public struct UtterancePause: Codable, Equatable, Sendable {
    public enum Ending: String, Equatable, Sendable {
        case closed
        case open
        case unclear
    }

    public var closedSeconds: Double
    public var openSeconds: Double
    public var unclearSeconds: Double
    public var closedPunctuation: [String]
    public var openPunctuation: [String]
    public var periods: [String]
    public var closedEndings: [String]
    public var openEndings: [String]
    public var ambiguousEndings: [String]
    public var fillers: [String]

    public init(closedSeconds: Double = 1.0, openSeconds: Double = 4.0, unclearSeconds: Double = 2.0,
                closedPunctuation: [String] = ["？", "！", "?", "!"],
                openPunctuation: [String] = ["、", "，", ","],
                periods: [String] = ["。", "．", "."],
                closedEndings: [String] = ["です", "ます", "でした", "ました", "ください", "下さい", "して", "しといて", "しておいて",
                                           "お願い", "お願いします", "頼む", "だよ", "だね", "よね", "かな", "ですか", "ますか"],
                openEndings: [String] = ["けど", "けれど", "けども", "が", "から", "し", "たら", "れば", "ので", "のに",
                                         "ながら", "とか", "それから", "それと", "あと", "あとは"],
                ambiguousEndings: [String] = ["て", "で"],
                fillers: [String] = ["えーと", "えっと", "ええと", "えー", "あの", "あのー", "その", "うーん", "まあ", "なんか"]) {
        self.closedSeconds = closedSeconds
        self.openSeconds = openSeconds
        self.unclearSeconds = unclearSeconds
        self.closedPunctuation = closedPunctuation
        self.openPunctuation = openPunctuation
        self.periods = periods
        self.closedEndings = closedEndings
        self.openEndings = openEndings
        self.ambiguousEndings = ambiguousEndings
        self.fillers = fillers
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = UtterancePause()
        closedSeconds = try c.decodeIfPresent(Double.self, forKey: .closedSeconds) ?? d.closedSeconds
        openSeconds = try c.decodeIfPresent(Double.self, forKey: .openSeconds) ?? d.openSeconds
        unclearSeconds = try c.decodeIfPresent(Double.self, forKey: .unclearSeconds) ?? d.unclearSeconds
        closedPunctuation = try c.decodeIfPresent([String].self, forKey: .closedPunctuation) ?? d.closedPunctuation
        openPunctuation = try c.decodeIfPresent([String].self, forKey: .openPunctuation) ?? d.openPunctuation
        periods = try c.decodeIfPresent([String].self, forKey: .periods) ?? d.periods
        closedEndings = try c.decodeIfPresent([String].self, forKey: .closedEndings) ?? d.closedEndings
        openEndings = try c.decodeIfPresent([String].self, forKey: .openEndings) ?? d.openEndings
        ambiguousEndings = try c.decodeIfPresent([String].self, forKey: .ambiguousEndings) ?? d.ambiguousEndings
        fillers = try c.decodeIfPresent([String].self, forKey: .fillers) ?? d.fillers
    }

    // Why not trust a trailing 。: the recognizer appends one to partial results even
    // after けど or a filler, so it only settles endings the words leave open to doubt.
    public func ending(of text: String) -> Ending {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if closedPunctuation.contains(where: t.hasSuffix) { return .closed }
        if openPunctuation.contains(where: t.hasSuffix) { return .open }
        var period = false
        while let p = periods.first(where: t.hasSuffix) {
            t = String(t.dropLast(p.count)).trimmingCharacters(in: .whitespaces)
            period = true
        }
        if fillers.contains(where: t.hasSuffix) { return .open }
        let closed = closedEndings.filter(t.hasSuffix).map(\.count).max() ?? 0
        let open = openEndings.filter(t.hasSuffix).map(\.count).max() ?? 0
        let ambiguous = ambiguousEndings.filter(t.hasSuffix).map(\.count).max() ?? 0
        if closed > 0 || open > 0 {
            if closed >= max(open, ambiguous) { return .closed }
            if open >= ambiguous { return .open }
        }
        if ambiguous > 0 { return period ? .closed : .open }
        return period ? .closed : .unclear
    }

    public func wait(for text: String) -> Double {
        switch ending(of: text) {
        case .closed: closedSeconds
        case .open: openSeconds
        case .unclear: unclearSeconds
        }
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
    /// The recognizer settled on different words than were already sent; shown, not sent.
    case reheard(String)
    case end(VoiceEndReason)
}

public enum VoiceEndReason: Equatable, Sendable {
    case silence
    case user
}

/// Turns a stream of transcription results into messages, one per utterance, and decides
/// when a voice session has been silent long enough to close. Text that has stopped
/// changing goes out after the pause its ending calls for, without waiting for the
/// recognizer to finalize; when the final result arrives, only what was not sent yet follows.
public struct VoiceSessionState: Sendable {
    public let settings: VoiceSettings
    public private(set) var finals: [String] = []
    public private(set) var volatile = ""
    private var sentOfSegment = ""
    private var lastChangeAt: Date?
    private var lastSpeechAt: Date
    private var lastSentAt: Date?
    private var reheard: [String] = []

    public init(settings: VoiceSettings, startedAt: Date) {
        self.settings = settings
        lastSpeechAt = startedAt
    }

    public var pendingText: String {
        finals.joined() + unsent(volatile)
    }

    public func cue(at now: Date) -> VoiceCue {
        if !pendingText.isEmpty { return .hearing }
        if let lastSentAt, now.timeIntervalSince(lastSentAt) < 2 { return .sent }
        return .listening
    }

    public mutating func heard(_ text: String, isFinal: Bool, at now: Date) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { lastSpeechAt = now }
        if isFinal {
            let rest: String
            // Why not send the corrected final: the early text already reached the agent,
            // and a second, slightly different instruction could make it act twice.
            if !sentOfSegment.isEmpty, !Self.normalized(t).hasPrefix(sentOfSegment), !sentOfSegment.hasPrefix(Self.normalized(t)) {
                reheard.append(t)
                rest = ""
            } else {
                rest = unsent(t)
            }
            sentOfSegment = ""
            volatile = ""
            if !rest.isEmpty {
                finals.append(rest)
                lastChangeAt = now
            }
        } else if t != volatile {
            volatile = t
            lastChangeAt = now
        }
    }

    public mutating func tick(at now: Date) -> [VoiceAction] {
        var actions: [VoiceAction] = reheard.map(VoiceAction.reheard)
        reheard = []
        let text = pendingText
        if !text.isEmpty, let lastChangeAt, now.timeIntervalSince(lastChangeAt) >= settings.pause.wait(for: text) {
            actions.append(.send(send(at: now)))
        }
        if pendingText.isEmpty, now.timeIntervalSince(lastSpeechAt) >= settings.silenceSeconds {
            actions.append(.end(.silence))
        }
        return actions
    }

    public mutating func stop(at now: Date) -> [VoiceAction] {
        let notes = reheard.map(VoiceAction.reheard)
        reheard = []
        return notes + (pendingText.isEmpty ? [] : [VoiceAction.send(send(at: now))]) + [.end(.user)]
    }

    private mutating func send(at now: Date) -> String {
        let text = pendingText
        finals = []
        if !volatile.isEmpty { sentOfSegment = Self.normalized(volatile) }
        lastChangeAt = nil
        lastSentAt = now
        return text
    }

    private func unsent(_ text: String) -> String {
        guard !sentOfSegment.isEmpty else { return text }
        let n = Self.normalized(text)
        guard n.hasPrefix(sentOfSegment) else { return "" }
        var matched = 0
        var index = text.startIndex
        while index < text.endIndex, matched < sentOfSegment.count {
            if !Self.ignored(text[index]) { matched += 1 }
            index = text.index(after: index)
        }
        return String(text[index...].drop(while: Self.ignored))
    }

    private static func ignored(_ c: Character) -> Bool {
        c.isWhitespace || c.isPunctuation
    }

    private static func normalized(_ text: String) -> String {
        String(text.filter { !ignored($0) })
    }
}
