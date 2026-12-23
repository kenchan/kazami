import AppKit
import Combine
import SwiftUI
import KazamiArt
import KazamiCore

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var session: AgentSession?
    @Published private(set) var setupError: String?
    @Published var floatingVisible = FloatingCharacterController.isEnabled
    var openMainWindow: (() -> Void)?
    var voice: VoiceInput?

    func start() {
        do {
            let home = AgentHome(url: AgentHome.defaultURL)
            let runtime = HCClaudeRuntime(home: home, terminalName: home.loadConfig().terminalName, hc: try HCClient.locate())
            let s = AgentSession(home: home, runtime: runtime)
            s.start()
            session = s
        } catch {
            setupError = error.localizedDescription
        }
    }

    func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        openMainWindow?()
    }
}

struct CharacterLook {
    let design: CharacterDesign
    let image: NSImage?

    @MainActor private static var cache: (config: AgentConfig, look: CharacterLook)?

    @MainActor static func of(_ session: AgentSession) -> CharacterLook {
        if let cache, cache.config == session.config { return cache.look }
        let look = CharacterLook(config: session.config, home: session.home)
        cache = (session.config, look)
        return look
    }

    init(config: AgentConfig, home: AgentHome) {
        design = CharacterDesign.named(config.design)
        image = home.avatarImageURL(config).flatMap { NSImage(contentsOf: $0) }
    }

    func sprite(size: CGFloat, mood: AgentMood, phase: CGFloat, voice: VoiceCue? = nil) -> NSImage {
        guard let image else { return CharacterArt.image(design, size: size, mood: mood, style: .sprite, phase: phase, voice: voice) }
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let inset = rect.insetBy(dx: size * 0.08, dy: size * 0.08).offsetBy(dx: 0, dy: mood == .offline ? 0 : sin(phase * .pi * 2) * size * 0.025)
            NSBezierPath(ovalIn: inset).addClip()
            image.draw(in: inset, from: .zero, operation: .sourceOver, fraction: mood == .offline ? 0.45 : 1)
            if let ctx = NSGraphicsContext.current?.cgContext {
                ctx.resetClip()
                if mood == .blocked { CharacterArt.draw(design, in: ctx, rect: rect, mood: .blocked, style: .alertOnly, tint: .black) }
                if let voice { CharacterArt.drawVoiceBadge(ctx, rect: rect, cue: voice, phase: phase) }
            }
            return true
        }
    }

    func menuImage(mood: AgentMood, voice: VoiceCue? = nil) -> NSImage {
        guard let image else { return CharacterArt.image(design, size: 18, mood: mood, style: .menuGlyph, voice: voice) }
        let small = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            NSBezierPath(ovalIn: rect).addClip()
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: mood == .offline ? 0.45 : 1)
            if let voice, let ctx = NSGraphicsContext.current?.cgContext {
                ctx.resetClip()
                ctx.setStrokeColor(CharacterArt.voiceColor(voice))
                ctx.setLineWidth(2)
                ctx.strokeEllipse(in: rect.insetBy(dx: 1, dy: 1))
            }
            return true
        }
        return small
    }
}

@MainActor
final class StatusItemController {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var cancellables: Set<AnyCancellable> = []

    init(model: AppModel) {
        item.button?.target = self
        item.button?.action = #selector(clicked)
        model.$session.compactMap { $0 }.sink { [weak self] session in
            guard let self else { return }
            session.objectWillChange.receive(on: RunLoop.main).prepend(()).sink { [weak self, weak session] _ in
                guard let self, let session else { return }
                DispatchQueue.main.async { self.update(session) }
            }.store(in: &self.cancellables)
        }.store(in: &cancellables)
        model.voice?.$cue.removeDuplicates().sink { [weak self, weak model] _ in
            DispatchQueue.main.async { if let session = model?.session { self?.update(session) } }
        }.store(in: &cancellables)
        self.model = model
    }

    private weak var model: AppModel?

    private func update(_ session: AgentSession) {
        let look = CharacterLook.of(session)
        let voice = model?.voice?.cue
        item.button?.image = look.menuImage(mood: session.displayMood, voice: voice)
        item.button?.toolTip = "\(session.config.name) — \(voice.map(VoiceInput.describe) ?? (session.attention ? "見回りで気づいたことがあります" : AgentStatus.tooltip(session.status, gone: session.mood == .offline)))"
    }

    @objc private func clicked() {
        model?.showMainWindow()
    }
}

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class FloatingCharacterController {
    static let originKey = "floatingCharacterOrigin"
    static let enabledKey = "floatingCharacterEnabled"
    private let size: CGFloat = 84
    private let panel: FloatingPanel
    private let view: CharacterView
    private var cancellables: Set<AnyCancellable> = []
    private var timer: Timer?
    private weak var session: AgentSession?
    private weak var voice: VoiceInput?

    init(model: AppModel) {
        let origin = Self.savedOrigin() ?? Self.defaultOrigin(size: size)
        panel = FloatingPanel(contentRect: NSRect(origin: origin, size: NSSize(width: size, height: size)),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        view = CharacterView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        panel.contentView = view
        view.onClick = { [weak model] in
            if let voice = model?.voice, voice.isActive { voice.stop() } else { model?.showMainWindow() }
        }
        self.voice = model.voice
        model.voice?.onChange = { [weak self] in self?.draw() }
        view.onMoved = { origin in
            UserDefaults.standard.set(NSStringFromPoint(origin), forKey: Self.originKey)
        }

        model.$session.compactMap { $0 }.sink { [weak self] session in
            guard let self else { return }
            self.session = session
            session.objectWillChange.receive(on: RunLoop.main).prepend(()).sink { [weak self] _ in
                DispatchQueue.main.async { self?.refresh() }
            }.store(in: &self.cancellables)
        }.store(in: &cancellables)
        model.$floatingVisible.sink { [weak self] in self?.setVisible($0) }.store(in: &cancellables)
    }

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    func setVisible(_ visible: Bool) {
        UserDefaults.standard.set(visible, forKey: Self.enabledKey)
        if visible { panel.orderFrontRegardless() } else { panel.orderOut(nil) }
    }

    private func refresh() {
        guard let session else { return }
        let animating = session.mood == .working
        if animating, timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.draw() }
            }
        } else if !animating {
            timer?.invalidate()
            timer = nil
        }
        draw()
    }

    private var phase: CGFloat = 0

    private func draw() {
        guard let session else { return }
        if session.mood == .working { phase = (phase + 0.03).truncatingRemainder(dividingBy: 1) }
        let look = CharacterLook.of(session)
        let cue = voice?.cue
        view.image = look.sprite(size: size, mood: session.displayMood, phase: cue == .hearing ? voice?.animationPhase ?? 0 : (session.mood == .working ? phase : 0.25), voice: cue)
        view.toolTip = "\(session.config.name) — \(cue.map(VoiceInput.describe) ?? (session.attention ? "見回りで気づいたことがあります" : AgentStatus.tooltip(session.status, gone: session.mood == .offline)))"
    }

    private static func savedOrigin() -> NSPoint? {
        guard let s = UserDefaults.standard.string(forKey: originKey) else { return nil }
        let p = NSPointFromString(s)
        return NSScreen.screens.contains { $0.visibleFrame.insetBy(dx: -40, dy: -40).contains(p) } ? p : nil
    }

    private static func defaultOrigin(size: CGFloat) -> NSPoint {
        let frame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        return NSPoint(x: frame.maxX - size - 24, y: frame.minY + 24)
    }
}

final class CharacterView: NSView {
    var image: NSImage? { didSet { needsDisplay = true } }
    var onClick: (() -> Void)?
    var onMoved: ((NSPoint) -> Void)?
    private var dragStart: NSPoint?
    private var windowStart: NSPoint?
    private var dragged = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        image?.draw(in: bounds)
    }

    override func mouseDown(with event: NSEvent) {
        dragStart = NSEvent.mouseLocation
        windowStart = window?.frame.origin
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStart, let windowStart, let window else { return }
        let now = NSEvent.mouseLocation
        let dx = now.x - dragStart.x, dy = now.y - dragStart.y
        if abs(dx) + abs(dy) > 3 { dragged = true }
        if dragged { window.setFrameOrigin(NSPoint(x: windowStart.x + dx, y: windowStart.y + dy)) }
    }

    override func mouseUp(with event: NSEvent) {
        if dragged, let origin = window?.frame.origin {
            onMoved?(origin)
        } else {
            onClick?()
        }
        dragStart = nil
    }
}
