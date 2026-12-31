import AppKit
import Combine
import UserNotifications
import KazamiCore

/// Shows what the window agent's patrol children leave in .kazami/patrol/, and passes the
/// lead's "Run now" on to them. It starts no agent itself.
@MainActor
final class HeartbeatScheduler {
    private let model: AppModel
    private let client: HCClient?
    private var countFrom = Date()
    private var lastTick = Date()
    private var timer: Timer?
    private var cancellables: Set<AnyCancellable> = []
    private var warnedStale = false
    private var warnedLate = false

    init(model: AppModel, client: HCClient?) {
        self.model = model
        self.client = client
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        model.$session.compactMap { $0 }.sink { [weak self] session in
            session.onFinding = { finding in Notifier.post(title: session.config.name, body: finding.text) }
            session.requestPatrol = { [weak self] request in self?.ask(request, session) }
        }.store(in: &cancellables)
    }

    private func tick() {
        guard let session = model.session else { return }
        session.ingestPatrolFindings()
        let now = Date()
        // Why start counting again after a gap: the Mac slept, and so did the children's
        // crons; their first run after waking is still on its way.
        if now.timeIntervalSince(lastTick) > 120 { countFrom = now }
        lastTick = now
        let alive = PatrolAlive(home: session.home)
        session.heartbeatNote = alive.note(now: now)
        // The watches run even with the heartbeat turned off.
        let late = session.address != nil && !alive.isOff && alive.isWatchLate(now: now, since: countFrom)
        if late, !warnedLate { session.addLocalNote(PatrolAlive.lateWatchNote) }
        warnedLate = late
        guard session.address != nil, session.config.heartbeat.enabled, !alive.isOff else {
            warnedStale = false
            return
        }
        let stale = alive.isStale(now: now, settings: session.config.heartbeat, since: countFrom)
        if stale, !warnedStale {
            session.addLocalNote(PatrolAlive.staleNote)
        }
        warnedStale = stale
    }

    private func ask(_ request: PatrolRequest, _ session: AgentSession) {
        guard let client else { return }
        Task {
            do {
                try await client.send(request.terminalName, text: request.message)
                session.addLocalNote(String(localized: "Asked the patrol agent to run: \(request.title)"))
            } catch {
                session.addLocalNote(String(localized: "Could not ask the patrol agent (\(request.terminalName)). Tell the agent: “Start the patrol agents.”"))
            }
        }
    }
}

enum Notifier {
    @MainActor static func requestPermission() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func post(title: String, body: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}

final class NotificationOpener: NSObject, UNUserNotificationCenterDelegate {
    let open: @MainActor () -> Void

    init(open: @escaping @MainActor () -> Void) {
        self.open = open
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await open()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
