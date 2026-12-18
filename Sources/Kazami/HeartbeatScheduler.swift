import AppKit
import Combine
import UserNotifications
import KazamiCore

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
            session.requestPatrol = { [weak self] kind, reasons in self?.patrol(kind, session, reasons: reasons) }
            session.requestRoutine = { [weak self] routine in self?.runRoutine(routine, session) }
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

    private var ticks = 0
    private var signals = ImproveSignals()
    private var briefingTried = false

    private func tick() {
        guard let session = model.session, session.address != nil else { return }
        let now = Date()
        let config = session.config
        var state = session.home.loadState()
        let decision = HeartbeatPolicy.decide(
            now: now,
            settings: config.heartbeat,
            lastBeat: state.lastHeartbeat ?? launchedAt,
            lastUserActivity: session.lastUserActivity,
            patrolRunning: session.isRunning(.actions),
            triggers: triggers)
        if case .beat(let reasons) = decision {
            triggers = []
            run(.patrol(.actions), session, reasons: reasons, prompt: HeartbeatPrompt.make(kind: .actions, now: now, reasons: reasons, user: session.config.callName))
        }

        if ticks % 10 == 0 { refreshSignals(session, state: &state) }
        ticks += 1
        let runsToday = (state.improveRuns ?? []).filter { Calendar.current.isDate($0, inSameDayAs: now) }.count
        if let reasons = ImprovePolicy.decide(now: now, heartbeat: config.heartbeat, lastImprove: state.lastImprove ?? launchedAt,
                                              runsToday: runsToday, signals: signals, running: session.isRunning(.improve)) {
            state.catalog = ImproveProbe(agentHome: session.home.url).catalog()
            try? session.home.saveState(state)
            signals.catalogAdded = []
            signals.newSessions = 0
            run(.patrol(.improve), session, reasons: reasons, prompt: HeartbeatPrompt.make(kind: .improve, now: now, reasons: reasons, user: session.config.callName))
        }

        for (routine, _) in session.routineStore.due(now: now, lastRuns: state.routineRuns ?? [:], since: .distantPast) {
            runRoutine(routine, session)
        }

        if config.briefedAt == nil, !briefingTried {
            briefingTried = true
            run(.briefing, session, reasons: ["初回"], prompt: RoutinePrompt.briefing(now: now, user: session.config.callName))
        }
    }

    private func refreshSignals(_ session: AgentSession, state: inout AgentState) {
        let probe = ImproveProbe(agentHome: session.home.url)
        let catalog = probe.catalog()
        if state.catalog == nil {
            state.catalog = catalog
            try? session.home.saveState(state)
        }
        signals = ImproveSignals(
            lastActivity: [probe.lastTyped(), session.lastUserActivity].compactMap { $0 }.max(),
            newSessions: probe.newSessions(since: state.lastImprove ?? launchedAt),
            catalogAdded: catalog.filter { !(state.catalog ?? catalog).contains($0) })
    }

    private func runRoutine(_ routine: Routine, _ session: AgentSession) {
        run(.routine(routine), session, reasons: [routine.schedule], prompt: RoutinePrompt.routine(routine, now: Date(), user: session.config.callName))
    }

    private func patrol(_ kind: PatrolKind, _ session: AgentSession, reasons: [String]) {
        run(.patrol(kind), session, reasons: reasons, prompt: HeartbeatPrompt.make(kind: kind, now: Date(), reasons: reasons, user: session.config.callName))
    }

    private func run(_ job: PatrolJob, _ session: AgentSession, reasons: [String], prompt: String) {
        guard let client, !session.isRunning(job) else { return }
        let startedAt = Date()
        session.jobStarted(job, reasons: reasons, at: startedAt)
        Task {
            let result = await Patrol.run(job: job, client: client, home: session.home, prompt: prompt)
            session.jobFinished(job, result.outcome, reasons: reasons, startedAt: startedAt, problem: result.problem)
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
