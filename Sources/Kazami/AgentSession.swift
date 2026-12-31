import AppKit
import Foundation
import OSLog
import SwiftUI
import KazamiCore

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
    @Published private(set) var transcriptProblem: String?
    private(set) var usingHook = false
    private var attachedTranscriptAt: Date?
    private var transcriptWait = TranscriptWait(since: Date())
    @Published private(set) var answered: [String: String] = [:]
    @Published var heartbeatNote: String?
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

    private var hadStatus = false
    @Published private var retry: APIRetry?
    private var retryWatch = RetryWatch()

    var condition: AgentCondition {
        AgentCondition(status: status, exited: exited, error: lastError, attached: address != nil, hasTranscript: transcriptPath != nil, hadStatus: hadStatus, retry: retry)
    }

    /// The tooltip of the menu bar item and the floating character. `cue` is what the voice input is doing.
    func tooltip(voice cue: String?) -> String {
        condition.tooltip(name: config.name, cue: cue, attention: attention)
    }

    private(set) var lastVoiceActivity: Date?

    var lastUserActivity: Date? {
        [lastLocalSend, conversation.lastUserMessageAt, lastVoiceActivity].compactMap { $0 }.max()
    }

    func addLocalNote(_ text: String) {
        conversation.addLocalNote(text)
    }

    func noteVoiceActivity() {
        lastVoiceActivity = Date()
    }

    private var patrolFindings: [String: PatrolFinding] = [:]
    private var patrolStore: PatrolStore { PatrolStore(home: home) }
    var routineStore: RoutineStore { RoutineStore(home: home) }
    var requestPatrol: ((PatrolRequest) -> Void)?

    /// Shows the suggestions the patrol children left, and announces the ones new since
    /// Kazami last looked.
    func ingestPatrolFindings() {
        for var finding in patrolStore.findings(since: Date().addingTimeInterval(-3 * 86400)) where patrolFindings[finding.message.id] == nil {
            show(finding)
            guard finding.fresh == true else { continue }
            finding.fresh = nil
            patrolFindings[finding.message.id] = finding
            try? patrolStore.save(finding)
            try? home.appendPatrolLog(Patrol.logLine(suggested: finding), path: finding.log, title: finding.displayTitle)
            if finding.isBriefing, config.briefedAt == nil {
                var updated = home.loadConfig()
                updated.briefedAt = Date()
                try? updateConfig(updated)
            }
            attention = true
            onFinding?(finding.message)
        }
    }

    func finding(of message: ChatMessage) -> PatrolFinding? {
        patrolFindings[message.id]
    }

    /// A reply the user wrote in a suggestion's bubble instead of pressing a button.
    /// Returns false when it was not taken: no text, or the agent is not running, which a note in the chat says.
    func reply(to message: ChatMessage, text: String) -> Bool {
        let reply = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty, canAnswer() else { return false }
        guard let finding = patrolFindings[message.id] else {
            guard sendRecorded(reply, to: message) else { return false }
            attention = false
            return true
        }
        deliver(Patrol.replyMessage(finding, reply: reply, user: config.callName), answering: finding, with: reply)
        return true
    }

    /// Whether an answer can go to the agent now; a note in the chat says so when it cannot.
    private func canAnswer() -> Bool {
        if address != nil, Delivery.reachesAgent(status: status, exited: exited) { return true }
        addLocalNote(String(localized: "The agent is not running, so your reply was not sent. Open it in a terminal to check."))
        return false
    }

    /// Sends the answer to a suggestion, and records it once it is sent. When the send fails
    /// the suggestion opens again and a note keeps the answer's text.
    private func deliver(_ text: String, answering finding: PatrolFinding, with reply: String) {
        guard let address else { return }
        let id = finding.message.id
        answered[id] = reply
        attention = false
        Task {
            do {
                try await runtime.send(address, text: text)
                record(reply, for: finding)
            } catch {
                answered[id] = nil
                attention = true
                let reason = (error as? HCError)?.isBlocked == true ? String(localized: "the agent waits for a confirmation") : error.localizedDescription
                addLocalNote(String(localized: "Your reply to the patrol’s suggestion was not sent (\(reason)). Please answer again. The reply that was not sent: \(Patrol.shown(answer: reply))"))
            }
        }
    }

    private func record(_ reply: String, for finding: PatrolFinding) {
        var finding = finding
        finding.answer = reply
        patrolFindings[finding.message.id] = finding
        try? patrolStore.save(finding)
        try? home.appendJournal(Patrol.journalLine(finding, answer: reply, at: Date(), user: config.callName), at: Date())
        try? home.appendPatrolLog(Patrol.logLine(answered: finding, answer: reply, at: Date()), path: finding.log, title: finding.displayTitle)
    }

    /// The agent reply an answer goes to without a target: the last message, while
    /// nothing of the user's is waiting.
    var answerableMessageID: String? {
        guard conversation.pending.isEmpty,
              let last = conversation.messages.last(where: { $0.speaker != .note }),
              last.speaker == .agent
        else { return nil }
        return last.id
    }

    @Published private(set) var questionRecords = QuestionRecords()
    /// The time that says which questions are too old. It moves on when one gets so.
    // Why not the time of each drawing: the list and the bubbles are drawn at different times, and
    // would not show the same questions.
    @Published private var questionTime = Date()
    private var questionStore: QuestionStore { QuestionStore(home: home) }

    /// nil when the message offers no options.
    func questionState(of message: ChatMessage) -> QuestionState? {
        conversation.questionState(of: message, records: questionRecords, now: questionTime)
    }

    /// An answer from a question's own bubble. Only the latest question gets the bare answer.
    /// Returns false when the answer was not taken: no text, no agent yet, or a question that takes no answer any more.
    func choose(_ answer: String, for question: ChatMessage) -> Bool {
        let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, questionState(of: question)?.takesAnswer == true else { return false }
        return sendRecorded(text, to: question)
    }

    private func sendRecorded(_ answer: String, to message: ChatMessage) -> Bool {
        guard address != nil else { return false }
        let sent = outgoing(answer, to: message)
        questionRecords.answers[message.id] = QuestionRecords.Answer(answer: answer, sent: sent)
        try? questionStore.save(questionRecords)
        return send(sent)
    }

    /// The answer as it is sent, with what it answers when that is not the agent's last message.
    private func outgoing(_ answer: String, to message: ChatMessage) -> String {
        let time = Self.timeFormatter.string(from: message.timestamp ?? Date())
        return ReplyTarget.outgoing(answer, to: message, isLatest: answerableMessageID == message.id, time: time)
    }

    var unanswered: Unanswered {
        conversation.unanswered(records: questionRecords, now: questionTime, finding: finding(of:)) { answer(for: $0) != nil }
    }

    func closeQuestions(_ ids: [String]) {
        questionRecords.closed.formUnion(ids)
        try? questionStore.save(questionRecords)
    }

    /// The lead's answer to the first briefing: turn on the routines they picked.
    func enableRoutines(_ ids: [String], from message: ChatMessage) {
        guard var finding = patrolFindings[message.id] else { return }
        var enabled: [String] = []
        for id in ids {
            do {
                try routineStore.setEnabled(id, true)
                enabled.append(id)
            } catch {
                addLocalNote(error.localizedDescription)
            }
        }
        config = home.loadConfig()
        if enabled.isEmpty, !ids.isEmpty { return }
        let reply = Patrol.enabledReply(enabled.compactMap { RoutineCatalog.template($0)?.title })
        answered[message.id] = reply
        attention = false
        finding.answer = reply
        patrolFindings[message.id] = finding
        try? patrolStore.save(finding)
        try? home.appendJournal(Patrol.journalLine(finding, answer: reply, at: Date(), user: config.callName), at: Date())
        try? home.appendPatrolLog(Patrol.logLine(answered: finding, answer: reply, at: Date()), path: finding.log, title: finding.displayTitle)
        objectWillChange.send()
        if home.offersWatches { sendQuietly(WatchOffer.prompt(user: config.callName)) }
    }

    /// Why the last switch in the settings was refused.
    @Published var routineError: String?

    func setSelfImprove(_ on: Bool) {
        var new = home.loadConfig()
        new.heartbeat.selfImprove.turn(on: on, at: Date())
        do {
            try updateConfig(new)
            routineError = nil
        } catch {
            routineError = error.localizedDescription
        }
    }

    func setRoutine(_ id: String, enabled: Bool) {
        do {
            try routineStore.setEnabled(id, enabled)
            routineError = nil
        } catch {
            routineError = error.localizedDescription
        }
        config = home.loadConfig()
        objectWillChange.send()
    }

    private func show(_ finding: PatrolFinding) {
        patrolFindings[finding.message.id] = finding
        conversation.addFinding(finding.message, fresh: finding.fresh == true)
    }

    func answer(for message: ChatMessage) -> String? {
        if let finding = patrolFindings[message.id] { return answered[message.id] ?? finding.answer }
        return conversation.suggestionAnswer(to: message.id, records: questionRecords)
    }

    func respond(to message: ChatMessage, accept: Bool) {
        let reply = accept ? Patrol.acceptReply : Patrol.declineReply
        if accept, !canAnswer() { return }
        guard let finding = patrolFindings[message.id] else {
            if sendRecorded(reply, to: message) { attention = false }
            return
        }
        if accept {
            deliver(Patrol.acceptMessage(finding, user: config.callName), answering: finding, with: reply)
        } else {
            answered[message.id] = reply
            attention = false
            record(reply, for: finding)
        }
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
        lastError = nil
        hadStatus = false
        retryWatch.clear()
        showRetry()
        status = nil
        exited = false
        pid = nil
        rootPid = nil
        claudePid = nil
        Task { await attach() }
    }

    /// Returns false, and does nothing, when there is no text or no agent to send it to yet.
    /// A send that fails later stays in the chat with its text. `byUser` is false for what
    /// Kazami sends in its own time, which must not move the chat under the user.
    @discardableResult
    func send(_ text: String, byUser: Bool = true) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let address else { return false }
        lastLocalSend = Date()
        let id = conversation.addPending(trimmed, byUser: byUser)
        guard Delivery.reachesAgent(status: status, exited: exited) else {
            conversation.markFailed(id, reason: String(localized: "The agent is not running. Open it in a terminal to check."))
            return true
        }
        Task {
            do {
                try await runtime.send(address, text: trimmed)
            } catch let error as HCError {
                conversation.markFailed(id, reason: error.isBlocked ? String(localized: "Not sent, because the agent waits for a confirmation. Answer it in the terminal.") : error.localizedDescription)
            } catch {
                conversation.markFailed(id, reason: error.localizedDescription)
            }
        }
        return true
    }

    @Published private(set) var reload: ReloadFlow?

    var handoffURL: URL { home.url.appendingPathComponent(".kazami/handoff.md") }

    func reloadSoul() {
        guard reload == nil else { return }
        guard Delivery.reachesAgent(status: status, exited: exited) else {
            send("/clear", byUser: false)
            return
        }
        let now = Date()
        reload = ReloadFlow(requestedAt: now, sessionBefore: sessionID)
        sendQuietly(ReloadPrompt.handoffRequest(path: handoffURL.path, user: config.callName))
    }

    private func stepReload() {
        guard var flow = reload else { return }
        let modified = (try? handoffURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let idle = status?.state == "idle" || status?.state == "done"
        let action = flow.step(now: Date(), handoffModified: modified, agentIdle: idle, sessionID: sessionID)
        reload = flow
        switch action {
        case .clear(let written):
            if !written { addLocalNote(String(localized: "The agent wrote no handoff, so Kazami reloads without one.")) }
            send("/clear", byUser: false)
        case .resume:
            reload = nil
            let handoff = flow.isFresh(handoffModified: modified) ? try? String(contentsOf: handoffURL, encoding: .utf8) : nil
            let journal = (try? String(contentsOf: home.journalURL(for: Date()), encoding: .utf8)) ?? ""
            sendQuietly(ReloadPrompt.resume(handoff: handoff, timeline: ReloadPrompt.timeline(fromJournal: journal), user: config.callName))
        case .giveUp:
            reload = nil
            addLocalNote(String(localized: "The agent did not settle after the reload, so the handoff was not passed on (it is still in \(handoffURL.path))."))
        case nil:
            break
        }
    }

    // Why not send(): it shows the text as the lead's pending bubble until the transcript
    // has it, and Kazami's own requests are shown apart from the lead's words.
    private func sendQuietly(_ text: String) {
        guard let address, Delivery.reachesAgent(status: status, exited: exited) else {
            addLocalNote(String(localized: "The agent is not running, so Kazami’s request was not sent. Open it in a terminal to check."))
            return
        }
        Task {
            do {
                try await runtime.send(address, text: text)
            } catch {
                addLocalNote(String(localized: "Kazami’s request to the agent was not sent: \(error.localizedDescription)"))
            }
        }
    }

    @Published private(set) var terminalWords: [String: String] = [:]
    private static let linkLog = Logger(subsystem: "com.github.kenchan.kazami", category: "links")

    private func refreshTerminals() {
        Task {
            guard let list = try? await runtime.terminals() else { return }
            let words = Linkify.terminalWords(list)
            if words != terminalWords { terminalWords = words }
        }
    }

    /// Opens a link clicked in the chat, when `LinkOpening` allows it. Every way to open a link in a message ends here.
    // Why not leave file links to SwiftUI's default action: a clicked local path did not open,
    // and handling it here leaves a log line that shows whether the click arrived.
    func open(_ url: URL) -> OpenURLAction.Result {
        Self.linkLog.notice("open \(LinkOpening.logSummary(of: url), privacy: .public)")
        switch LinkOpening.of(url) {
        case .terminal(let terminal):
            focus(terminal)
        case .system:
            return .systemAction
        case .file(let file):
            if !NSWorkspace.shared.open(file) {
                Self.linkLog.error("NSWorkspace could not open the file")
                addLocalNote(String(localized: "Could not open: \(file.path)"))
            }
        case .reveal(let file):
            Self.linkLog.notice("revealed in Finder instead")
            NSWorkspace.shared.activateFileViewerSelecting([file])
            addLocalNote(String(localized: "Opening this file might run something, so Kazami shows it in Finder instead: \(file.lastPathComponent)"))
        case .refuse(let reason):
            Self.linkLog.notice("refused")
            addLocalNote(reason)
        }
        return .handled
    }

    private func focus(_ terminal: String) {
        guard terminal == address || terminalWords.values.contains(terminal) || terminalWords[terminal] != nil else {
            addLocalNote(String(localized: "\(terminal) is not a running terminal, so it was not opened."))
            return
        }
        Task {
            do {
                if terminal == address {
                    try await runtime.openInTerminal(terminal)
                } else {
                    try await runtime.focus(terminal)
                }
            } catch {
                addLocalNote(String(localized: "Could not bring \(terminal) to the front: \(error.localizedDescription)"))
            }
        }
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
                addLocalNote(String(localized: "Could not open it in a terminal: \(error.localizedDescription)"))
            }
        }
    }

    /// Reads kazami.json again for the settings. Returns why it cannot be saved to, if so.
    func reloadConfig() -> String? {
        config = home.loadConfig()
        return home.configProblem?.localizedDescription
    }

    func updateConfig(_ new: AgentConfig) throws {
        try home.saveConfig(new)
        config = new
    }

    /// Unreadable files the chat already names, so starting the agent again does not repeat them.
    private var notedProblems: [HomeError] = []

    private func attach() async {
        do {
            let problems = try home.ensure()
            for problem in problems where !notedProblems.contains(problem) { addLocalNote(problem.localizedDescription) }
            notedProblems = problems
            config = home.loadConfig()
            questionRecords = questionStore.load()
            let address = try await runtime.ensureRunning()
            self.address = address
            transcriptWait = TranscriptWait(since: Date())
            let detail = try await runtime.detail(address)
            // Picks up a space given by hand too, so the next agent started again goes there.
            var state = home.loadState()
            if state.remember(herdrLabels: detail.labels) { try? home.saveState(state) }
            hadStatus = detail.status != nil
            status = detail.status
            exited = detail.state != "live"
            pid = detail.foreground?.pid
            rootPid = detail.pid
            resolveTranscript()
            listen(address)
        } catch {
            lastError = error.localizedDescription
            // The line under the name has room for the start of it only.
            addLocalNote(error.localizedDescription)
        }
    }

    private func listen(_ address: String) {
        eventsTask?.cancel()
        eventsTask = Task { [weak self, runtime] in
            for await event in runtime.events(address) {
                guard let self else { return }
                switch event {
                case .status(let status):
                    if status != nil { self.hadStatus = true }
                    self.status = status
                    if status?.state != "working" {
                        self.retryWatch.clear()
                        self.showRetry()
                    }
                    self.lastError = nil
                case .foreground(let pid):
                    self.pid = pid
                    self.resolveTranscript()
                case .finished:
                    self.exited = true
                    self.recoverIfClosedInHerdr(address)
                case .other:
                    break
                }
            }
        }
    }

    private var recovery = AgentRecovery()

    private func recoverIfClosedInHerdr(_ address: String) {
        Task { [weak self, runtime] in
            guard let detail = try? await runtime.detail(address), AgentRecovery.wasClosedInHerdr(detail),
                  let self, self.address == address
            else { return }
            guard self.recovery.allow(at: Date()) else {
                self.conversation.addLocalNote(String(localized: "The agent’s tab in Herdr was closed several times in a row, so Kazami no longer starts the agent again."))
                return
            }
            self.conversation.addLocalNote(String(localized: "The agent’s tab in Herdr was closed, so Kazami started the agent again in the same conversation. The child agents that were running have stopped."))
            self.restart()
        }
    }

    private func tick() {
        ticks += 1
        if ticks % 10 == 0 { resolveTranscript() }
        if ticks % 50 == 1 { refreshTerminals() }
        if ticks % 15 == 0 { checkRetry() }
        if reload != nil, ticks % 5 == 0 { stepReload() }
        if ticks % 5 == 0 {
            let now = Date()
            if conversation.questionExpires(after: questionTime, by: now) { questionTime = now }
        }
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

    private func checkRetry() {
        let read = retryWatch.start(working: address != nil && !exited && status?.state == "working", now: Date())
        showRetry()
        guard let read, let address else { return }
        Task {
            let screen = try? await runtime.screen(address)
            retryWatch.finish(read, screen: screen)
            showRetry()
        }
    }

    private func showRetry() {
        if retry != retryWatch.retry { retry = retryWatch.retry }
    }

    private func resolveTranscript() {
        if let address, let hook = home.loadHookSession(terminal: address) {
            usingHook = true
            follow(sessionID: hook.sessionID, url: URL(fileURLWithPath: hook.transcriptPath))
        } else {
            usingHook = false
            resolveFromProcesses()
        }
        updateTranscriptProblem()
    }

    // Why not drop this fallback: an agent started before the SessionStart hook was
    // installed (or with hooks disabled) never writes .kazami/sessions/<terminal>.json until its
    // next start or /clear, and Kazami would otherwise show nothing for it.
    // Why not only the foreground pid: a terminal brought back by `hc keep` runs
    // claude under a resume shell, and hc then reports that shell as foreground.
    private func resolveFromProcesses() {
        let known = [pid, claudePid].compactMap { $0 }
        var pids = known
        if SessionLocator.firstSession(pids: known) == nil, let rootPid {
            pids = SessionLocator.descendants(of: rootPid, in: SessionLocator.processTable())
            claudePid = pids.first { SessionLocator.sessionID(pid: $0) != nil }
        }
        guard let id = SessionLocator.firstSession(pids: pids), let url = SessionLocator.transcriptURL(sessionID: id) else { return }
        follow(sessionID: id, url: url)
    }

    private func follow(sessionID id: String, url: URL) {
        guard id != sessionID || tail?.url != url else { return }
        sessionID = id
        tail = TranscriptTail(url: url)
        transcriptPath = url.path
        attachedTranscriptAt = Date()
        var state = home.loadState()
        state.sessionID = id
        try? home.saveState(state)
        conversation.apply(tail?.poll() ?? [])
        if tail?.leftOutRecent == true { addLocalNote(String(localized: "The transcript is large, so part of the last 24 hours was not read. Questions that wait for an answer may be missing from the list.")) }
        ingestPatrolFindings()
    }

    private func updateTranscriptProblem() {
        let next: String?
        guard address != nil, !exited else {
            if transcriptProblem != nil { transcriptProblem = nil }
            return
        }
        if let tail {
            switch tail.problem {
            case .unreadable(let reason):
                next = String(localized: "Cannot read the transcript: \(tail.url.path) (\(reason))")
            case .missing where conversation.pending.contains(where: { !$0.isFailed })
                && Date().timeIntervalSince(attachedTranscriptAt ?? .distantPast) > 15:
                next = String(localized: "Cannot find the transcript: \(tail.url.path)")
            default:
                next = nil
            }
        } else if transcriptWait.isTooLong(status: status, now: Date()) {
            next = String(localized: "Kazami does not know where the transcript is. The SessionStart hook (\(home.url.path)/.claude/settings.json) may not be running. “Reload personality and memory” (/clear) runs it.")
        } else {
            next = nil
        }
        if next != transcriptProblem { transcriptProblem = next }
    }
}
