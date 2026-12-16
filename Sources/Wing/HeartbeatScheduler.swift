import AppKit
import Combine
import UserNotifications
import WingCore

@MainActor
final class HeartbeatScheduler {
    private let model: AppModel
    private let client: HCClient?
    private let launchedAt = Date()
    private var timer: Timer?
    private var watchTask: Task<Void, Never>?
    private var filter = HeartbeatTriggerFilter(ignore: [], longTask: 180)
    private var triggers: [String] = []
    private var cancellables: Set<AnyCancellable> = []

    init(model: AppModel, client: HCClient?) {
        self.model = model
        self.client = client
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        model.$session.compactMap { $0 }.sink { [weak self] session in
            session.onFinding = { finding in Notifier.post(title: session.config.name, body: finding.text) }
            session.requestPatrol = { [weak self] reasons in self?.patrol(session, reasons: reasons) }
            self?.watch(session)
        }.store(in: &cancellables)
    }

    private func watch(_ session: AgentSession) {
        guard let client else { return }
        watchTask?.cancel()
        watchTask = Task { [weak self] in
            for await event in client.watchAll() {
                guard let self else { return }
                self.filter.ignore = Set([session.address].compactMap { $0 })
                self.filter.longTask = session.config.heartbeat.longTaskMinutes * 60
                if let reason = self.filter.consume(event, now: Date()), !self.triggers.contains(reason) {
                    self.triggers = Array((self.triggers + [reason]).suffix(5))
                }
            }
        }
    }

    private func tick() {
        guard let session = model.session, session.address != nil else { return }
        let decision = HeartbeatPolicy.decide(
            now: Date(),
            settings: session.config.heartbeat,
            lastBeat: session.home.loadState().lastHeartbeat ?? launchedAt,
            lastUserActivity: session.lastUserActivity,
            patrolRunning: session.patrolling,
            triggers: triggers)
        if case .beat(let reasons) = decision {
            triggers = []
            patrol(session, reasons: reasons)
        }
    }

    private func patrol(_ session: AgentSession, reasons: [String]) {
        guard let client, !session.patrolling else { return }
        let startedAt = Date()
        session.patrolStarted(reasons: reasons, at: startedAt)
        Task {
            let result = await Patrol.run(client: client, home: session.home, prompt: HeartbeatPrompt.make(now: startedAt, reasons: reasons))
            session.patrolFinished(result.outcome, reasons: reasons, startedAt: startedAt, problem: result.problem)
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
