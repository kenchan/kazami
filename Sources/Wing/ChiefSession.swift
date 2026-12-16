import Foundation
import WingCore

@MainActor
final class ChiefSession: ObservableObject {
    let terminal: TerminalSummary
    let client: HCClient

    @Published private(set) var conversation = Conversation()
    @Published private(set) var status: AgentStatus?
    @Published private(set) var title: String?
    @Published private(set) var transcriptPath: String?
    @Published private(set) var exited = false
    @Published var lastError: String?

    private var pid: Int?
    private var sessionID: String?
    private var tail: TranscriptTail?
    private var pollTimer: Timer?
    private var eventsTask: Task<Void, Never>?
    private var ticks = 0

    init(terminal: TerminalSummary, client: HCClient) {
        self.terminal = terminal
        self.client = client
    }

    var displayName: String { terminal.name ?? terminal.address }

    func start() {
        Task { await refreshDetail() }
        eventsTask = Task { [weak self, client, address = terminal.address] in
            for await event in client.events(address) {
                guard let self else { return }
                switch event {
                case .status(let status):
                    self.status = status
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
        // Why not DispatchSource/FSEvents: Claude Code appends to the jsonl and also
        // switches to a new file on /clear; a short poll covers both with one code path.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func stop() {
        pollTimer?.invalidate()
        eventsTask?.cancel()
    }

    func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let id = conversation.addPending(trimmed)
        Task {
            do {
                try await client.send(terminal.address, text: trimmed)
            } catch let error as HCError {
                conversation.markFailed(id, reason: error.isBlocked ? "確認待ちのため送れませんでした。端末で開いて答えてください" : error.localizedDescription)
            } catch {
                conversation.markFailed(id, reason: error.localizedDescription)
            }
        }
    }

    func dismiss(_ id: UUID) {
        conversation.dismiss(id)
    }

    func openInTerminal() {
        Task {
            do {
                try await client.focus(terminal.address)
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    private func refreshDetail() async {
        do {
            let detail = try await client.detail(terminal.address)
            status = detail.status
            title = detail.title
            exited = detail.state != "live"
            pid = detail.foreground?.pid
            resolveTranscript()
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func tick() {
        ticks += 1
        if ticks % 10 == 0 { resolveTranscript() }
        guard let tail else { return }
        let entries = tail.poll()
        if !entries.isEmpty { conversation.apply(entries) }
    }

    private func resolveTranscript() {
        guard let pid, let id = SessionLocator.sessionID(pid: pid), id != sessionID || tail == nil,
              let url = SessionLocator.transcriptURL(sessionID: id)
        else { return }
        sessionID = id
        tail = TranscriptTail(url: url)
        transcriptPath = url.path
    }
}
