import AVFoundation
import AppKit
import Carbon.HIToolbox
import Combine
import Speech
import KazamiCore
import os

let voiceLog = Logger(subsystem: "com.github.kenchan.kazami", category: "voice")

final class GlobalHotKey {
    private var ref: EventHotKeyRef?
    private static var handlers: [UInt32: () -> Void] = [:]
    private static var installed = false
    private static var nextID: UInt32 = 1
    private let id: UInt32
    private(set) var status: OSStatus = noErr

    init?(_ shortcut: Shortcut, action: @escaping () -> Void) {
        id = Self.nextID
        Self.nextID += 1
        Self.installIfNeeded()
        var hotKeyRef: EventHotKeyRef?
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, EventHotKeyID(signature: 0x77696E67, id: id),
                                         GetEventDispatcherTarget(), 0, &hotKeyRef)
        voiceLog.notice("RegisterEventHotKey \(shortcut.display, privacy: .public) keyCode=\(shortcut.keyCode) modifiers=\(shortcut.modifiers) status=\(status)")
        guard status == noErr, let hotKeyRef else { return nil }
        ref = hotKeyRef
        Self.handlers[id] = action
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        Self.handlers[id] = nil
    }

    private static func installIfNeeded() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var key = EventHotKeyID()
            let s = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                      MemoryLayout<EventHotKeyID>.size, nil, &key)
            voiceLog.notice("hot key pressed id=\(key.id) status=\(s) handler=\(GlobalHotKey.handlers[key.id] != nil)")
            GlobalHotKey.handlers[key.id]?()
            return noErr
        }, 1, &spec, nil, nil)
        voiceLog.notice("InstallEventHandler status=\(status)")
    }
}

@MainActor
final class VoiceInput: ObservableObject {
    @Published private(set) var cue: VoiceCue?
    @Published private(set) var problem: String?
    @Published private(set) var shortcutDisplay: String?

    private let model: AppModel
    private var hotKey: GlobalHotKey?
    private var cancellables: Set<AnyCancellable> = []
    private var capture: AnyObject?
    private var state: VoiceSessionState?
    private var timer: Timer?
    private var starting = false
    private var stopping = false
    var onChange: (() -> Void)?

    var isActive: Bool { capture != nil || starting }

    init(model: AppModel) {
        self.model = model
        model.$session.compactMap { $0 }
            .flatMap { $0.$config.map(\.voice) }
            .removeDuplicates()
            .sink { [weak self] in self?.configure($0) }
            .store(in: &cancellables)
    }

    private func configure(_ settings: VoiceSettings) {
        voiceLog.notice("configure enabled=\(settings.enabled) shortcut=\(settings.shortcut, privacy: .public)")
        hotKey = nil
        shortcutDisplay = nil
        guard settings.enabled else { return }
        guard let shortcut = Shortcut(settings.shortcut) else {
            problem = String(localized: "Cannot read voice.shortcut: \(settings.shortcut)")
            return
        }
        hotKey = GlobalHotKey(shortcut) { [weak self] in
            MainActor.assumeIsolated { self?.toggle() }
        }
        if hotKey == nil {
            problem = String(localized: "Cannot register the shortcut \(shortcut.display) (another app may use it)")
        } else {
            shortcutDisplay = shortcut.display
        }
    }

    func toggle() {
        voiceLog.notice("toggle active=\(self.isActive) stopping=\(self.stopping)")
        if stopping { return }
        if isActive { stop() } else { start() }
    }

    func start() {
        guard !isActive, !stopping, let session = model.session else {
            voiceLog.notice("start skipped active=\(self.isActive) session=\(self.model.session != nil)")
            return
        }
        guard #available(macOS 26.0, *) else {
            voiceLog.error("start: macOS 26 required")
            problem = String(localized: "Voice input needs macOS 26 or later")
            return
        }
        voiceLog.notice("start session locale=\(session.config.voice.locale, privacy: .public)")
        starting = true
        problem = nil
        let settings = session.config.voice
        Task {
            do {
                let c = try await SpeechCapture.start(locale: Locale(identifier: settings.locale)) { [weak self] text, isFinal in
                    Task { @MainActor in self?.heard(text, isFinal: isFinal) }
                }
                guard starting else {
                    await c.stop()
                    return
                }
                starting = false
                capture = c
                voiceLog.notice("listening")
                state = VoiceSessionState(settings: settings, startedAt: Date())
                timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.tick() }
                }
                refresh()
            } catch {
                voiceLog.error("start failed: \(String(describing: error), privacy: .public)")
                starting = false
                problem = error.localizedDescription
                Notifier.post(title: String(localized: "Voice input could not start"), body: error.localizedDescription)
                refresh()
            }
        }
        refresh()
    }

    func stop() {
        if starting {
            starting = false
            refresh()
            return
        }
        guard #available(macOS 26.0, *), let c = capture as? SpeechCapture else { return }
        timer?.invalidate()
        timer = nil
        capture = nil
        stopping = true
        voiceLog.notice("stopping")
        // Why not finalize the analyzer first: that can take seconds, and the user who
        // ends the session wants what was heard sent now; later words are dropped.
        finish(state?.stop(at: Date()) ?? [])
        Task {
            await c.stop()
            stopping = false
            refresh()
        }
    }

    private func heard(_ text: String, isFinal: Bool) {
        guard capture != nil else { return }
        state?.heard(text, isFinal: isFinal, at: Date())
        model.session?.noteVoiceActivity()
    }

    private var phase: CGFloat = 0

    private func tick() {
        guard var s = state else { return }
        let actions = s.tick(at: Date())
        state = s
        phase = (phase + 0.05).truncatingRemainder(dividingBy: 1)
        for action in actions {
            switch action {
            case .send(let text):
                voiceLog.notice("send \(text.count) chars")
                model.session?.send(text)
            case .reheard(let text):
                model.session?.addLocalNote(String(localized: "Heard again as “\(text)” (not sent)"))
            case .end(let reason):
                voiceLog.notice("end \(String(describing: reason), privacy: .public)")
                stop()
            }
        }
        refresh()
    }

    private func finish(_ actions: [VoiceAction]) {
        for action in actions {
            switch action {
            case .send(let text): model.session?.send(text)
            case .reheard(let text): model.session?.addLocalNote(String(localized: "Heard again as “\(text)” (not sent)"))
            case .end: break
            }
        }
        state = nil
        refresh()
    }

    var animationPhase: CGFloat { phase }

    static func describe(_ cue: VoiceCue) -> String {
        switch cue {
        case .listening: String(localized: "Listening (a click or the shortcut ends it)")
        case .hearing: String(localized: "Hearing you")
        case .sent: String(localized: "Sent")
        }
    }

    private func refresh() {
        let next: VoiceCue? = starting ? .listening : state.map { $0.cue(at: Date()) }
        if next != cue { cue = next }
        onChange?()
    }
}

@available(macOS 26.0, *)
final class SpeechCapture: @unchecked Sendable {
    enum Failure: LocalizedError {
        case microphoneDenied
        case unsupportedLocale(String)
        case noAudioFormat

        var errorDescription: String? {
            switch self {
            case .microphoneDenied: String(localized: "Kazami is not allowed to use the microphone (System Settings > Privacy & Security > Microphone)")
            case .unsupportedLocale(let id): String(localized: "Speech recognition is not available for \(id)")
            case .noAudioFormat: String(localized: "Could not find an audio format for speech recognition")
            }
        }
    }

    private let engine = AVAudioEngine()
    private let analyzer: SpeechAnalyzer
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let results: Task<Void, Never>

    private init(analyzer: SpeechAnalyzer, input: AsyncStream<AnalyzerInput>.Continuation, results: Task<Void, Never>) {
        self.analyzer = analyzer
        self.input = input
        self.results = results
    }

    static func start(locale requested: Locale, onText: @escaping @Sendable (String, Bool) -> Void) async throws -> SpeechCapture {
        voiceLog.notice("microphone authorization before request: \(AVCaptureDevice.authorizationStatus(for: .audio).rawValue)")
        let granted = await AVCaptureDevice.requestAccess(for: .audio)
        voiceLog.notice("microphone access granted=\(granted)")
        guard granted else { throw Failure.microphoneDenied }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested) else {
            throw Failure.unsupportedLocale(requested.identifier)
        }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            voiceLog.notice("installing speech assets for \(locale.identifier, privacy: .public)")
            try await request.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw Failure.noAudioFormat }
        voiceLog.notice("analyzer format \(String(describing: format), privacy: .public)")
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let results = Task {
            do {
                for try await r in transcriber.results {
                    onText(String(r.text.characters), r.isFinal)
                }
            } catch {}
        }
        let capture = SpeechCapture(analyzer: analyzer, input: continuation, results: results)
        try await analyzer.start(inputSequence: stream)
        try capture.startEngine(to: format)
        return capture
    }

    private func startEngine(to format: AVAudioFormat) throws {
        let node = engine.inputNode
        let natural = node.outputFormat(forBus: 0)
        guard let converter = AVAudioConverter(from: natural, to: format) else { throw Failure.noAudioFormat }
        let input = self.input
        node.installTap(onBus: 0, bufferSize: 4096, format: natural) { buffer, _ in
            let ratio = format.sampleRate / natural.sampleRate
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
            var consumed = false
            var error: NSError?
            converter.convert(to: out, error: &error) { _, status in
                if consumed {
                    status.pointee = .noDataNow
                    return nil
                }
                consumed = true
                status.pointee = .haveData
                return buffer
            }
            if error == nil, out.frameLength > 0 { input.yield(AnalyzerInput(buffer: out)) }
        }
        voiceLog.notice("input format \(String(describing: natural), privacy: .public)")
        engine.prepare()
        try engine.start()
        voiceLog.notice("audio engine started")
    }

    func stop() async {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        input.finish()
        await analyzer.cancelAndFinishNow()
        results.cancel()
    }
}
