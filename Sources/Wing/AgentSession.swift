import Foundation
import WingCore

@MainActor
final class AgentSession: ObservableObject {
    let home: AgentHome
    let runtime: AgentRuntime

    @Published private(set) var address: String?
    @Published private(set) var config: AgentConfig
    @Published private(set) var conversation = Conversation()
    @Published private(set) var status: AgentStatus?
    @Published private(set) var transcriptPath: String?
    @Published private(set) var exited = false
    @Published var lastError: String?
    @Published var attention = false
    @Published private(set) var answered: [String: String] = [:]
    @Published private(set) var heartbeatNote: String?
    var onFinding: ((ChatMessage) -> Void)?
    private(set) var lastLocalSend: Date?

    private var pid: Int?
    private var rootPid: Int?
    private var claudePid: Int?
    private var sessionID: String?
    private var tail: TranscriptTail?
    private var pollTimer: Timer?
    private var eventsTask: Task<Void, Never>?
    private var ticks = 0
    private var quietTicks = 0

    var mood: AgentMood { AgentMood(state: status?.state, exited: exited || address == nil && lastError != nil) }

    var displayMood: AgentMood { attention && mood == .idle ? .blocked : mood }

    private(set) var lastVoiceActivity: Date?

    var lastUserActivity: Date? {
        [lastLocalSend, conversation.lastUserMessageAt, lastVoiceActivity].compactMap { $0 }.max()
    }

    func noteVoiceActivity() {
        lastVoiceActivity = Date()
    }

    func sendHeartbeat(reasons: [String], now: Date = Date()) {
        guard let address else { return }
        var state = home.loadState()
        state.lastHeartbeat = now
        try? home.saveState(state)
        heartbeatNote = "最後の見回り \(Self.timeFormatter.string(from: now))（\(reasons.joined(separator: " / "))）"
        Task {
            do {
                try await runtime.send(address, text: HeartbeatPrompt.make(now: now, reasons: reasons))
            } catch {
                lastError = "見回りを送れませんでした: \(error.localizedDescription)"
            }
        }
    }

    func respond(to finding: ChatMessage, accept: Bool) {
        let reply = accept ? "やって" : "今はいい"
        answered[finding.id] = reply
        attention = false
        send(reply)
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    init(home: AgentHome, runtime: AgentRuntime) {
        self.home = home
        self.runtime = runtime
        self.config = home.loadConfig()
    }

    func start() {
        Task { await attach() }
        // Why not DispatchSource/FSEvents: Claude Code appends to the jsonl and also
        // switches to a new file on /clear; a short poll covers both with one code path.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func restart() {
        eventsTask?.cancel()
        address = nil
        exited = false
        pid = nil
        rootPid = nil
        claudePid = nil
        Task { await attach() }
    }

    func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let address else { return }
        lastLocalSend = Date()
        let id = conversation.addPending(trimmed)
        // Why not trust the terminal name alone: if claude exits, the kept terminal
        // falls back to a shell, and hc clears the agent status when that happens.
        guard status != nil, !exited else {
            conversation.markFailed(id, reason: "エージェントが動いていません。端末で開いて確かめてください")
            return
        }
        Task {
            do {
                try await runtime.send(address, text: trimmed)
            } catch let error as HCError {
                conversation.markFailed(id, reason: error.isBlocked ? "確認待ちのため送れませんでした。端末で開いて答えてください" : error.localizedDescription)
            } catch {
                conversation.markFailed(id, reason: error.localizedDescription)
            }
        }
    }

    func reloadSoul() {
        send("/clear")
    }

    func dismiss(_ id: UUID) {
        conversation.dismiss(id)
    }

    func openInTerminal() {
        guard let address else { return }
        Task {
            do {
                try await runtime.openInTerminal(address)
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    func updateConfig(_ new: AgentConfig) {
        do {
            try home.saveConfig(new)
            config = new
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func attach() async {
        do {
            try home.ensure()
            config = home.loadConfig()
            let address = try await runtime.ensureRunning()
            self.address = address
            let detail = try await runtime.detail(address)
            status = detail.status
            exited = detail.state != "live"
            pid = detail.foreground?.pid
            rootPid = detail.pid
            resolveTranscript()
            listen(address)
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func listen(_ address: String) {
        eventsTask?.cancel()
        eventsTask = Task { [weak self, runtime] in
            for await event in runtime.events(address) {
                guard let self else { return }
                switch event {
                case .status(let status):
                    self.status = status
                    self.lastError = nil
                case .foreground(let pid):
                    self.pid = pid
                    self.resolveTranscript()
                case .finished:
                    self.exited = true
                case .other:
                    break
                }
            }
        }
    }

    private func tick() {
        ticks += 1
        if ticks % 10 == 0 { resolveTranscript() }
        guard let tail else { return }
        var entries = tail.poll()
        let quiet = status?.state == "idle" || status?.state == "done"
        quietTicks = quiet && entries.isEmpty ? quietTicks + 1 : 0
        // Why not rely on turn_duration alone: some Claude Code sessions never write it,
        // and a heartbeat must not stay open forever when they do not.
        if conversation.heartbeatInProgress, quietTicks == 50 { entries.append(.turnEnded) }
        guard !entries.isEmpty else { return }
        let found = conversation.apply(entries)
        if let latest = found.last {
            attention = true
            onFinding?(latest)
        }
    }

    // Why not only the foreground pid: a terminal brought back by `hc keep` runs
    // claude under a resume shell, and hc then reports that shell as foreground.
    private func resolveTranscript() {
        let known = [pid, claudePid].compactMap { $0 }
        var pids = known
        if SessionLocator.firstSession(pids: known) == nil, let rootPid {
            pids = SessionLocator.descendants(of: rootPid, in: SessionLocator.processTable())
            claudePid = pids.first { SessionLocator.sessionID(pid: $0) != nil }
        }
        guard let id = SessionLocator.firstSession(pids: pids), id != sessionID || tail == nil,
              let url = SessionLocator.transcriptURL(sessionID: id)
        else { return }
        sessionID = id
        tail = TranscriptTail(url: url)
        transcriptPath = url.path
        var state = home.loadState()
        state.sessionID = id
        try? home.saveState(state)
        conversation.apply(tail?.poll() ?? [])
    }
}
