import AppKit
import SwiftUI
import KazamiArt
import KazamiCore

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if let session = model.session {
                ChatView(session: session)
            } else {
                Text(model.setupError ?? "hc を探しています…").foregroundStyle(.secondary).padding()
            }
        }
        .onAppear { model.openMainWindow = { openWindow(id: "main") } }
    }
}

struct ChatView: View {
    @ObservedObject var session: AgentSession
    @State private var draft = ""
    @State private var commandChoice = 0
    @State private var commandsDismissedFor: String?
    @State private var showingSettings = false
    @State private var showingJournal = false
    @FocusState private var inputFocused: Bool

    private var agentName: String { session.config.name }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if session.status?.state == "blocked" {
                BlockedBanner(status: session.status) { session.openInTerminal() }
            }
            if let problem = session.transcriptProblem {
                HStack(alignment: .top) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Text(problem).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.callout)
                .padding(10)
                .background(Color.red.opacity(0.1))
            }
            transcript
            Divider()
            input
        }
        .environment(\.terminalWords, session.terminalWords)
        .environment(\.openURL, OpenURLAction { session.open($0) })
        .onAppear { inputFocused = true }
        .sheet(isPresented: $showingSettings) { SettingsSheet(session: session) }
        .sheet(isPresented: $showingJournal) { JournalSheet(home: session.home) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            inputFocused = true
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Avatar(session: session)
            VStack(alignment: .leading, spacing: 2) {
                Text(agentName).font(.headline)
                HStack(spacing: 4) {
                    StatusDot(state: session.exited ? "exited" : session.status?.state)
                    Text(statusLine).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            Button("端末で開く") { session.openInTerminal() }
                .disabled(session.address == nil)
            Button { showingJournal = true } label: { Image(systemName: "book") }
                .help("見回りの記録（journal）")
            Button { showingSettings = true } label: { Image(systemName: "gearshape") }
                .help("設定")
        }
        .padding(10)
    }

    private var statusLine: String {
        if session.exited { return "終了しました" }
        if let error = session.lastError { return error }
        if session.address == nil { return "起こしています…" }
        guard let status = session.status else { return session.transcriptPath == nil ? "会話ログを探しています" : "" }
        return [status.state, status.msg].compactMap { $0 }.joined(separator: " · ")
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(session.conversation.messages) { m in
                        if let finding = session.finding(of: m), finding.isBriefing {
                            BriefingBubble(message: m, recommended: finding.routines ?? [], answer: session.answer(for: m),
                                           onEnable: { ids in session.enableRoutines(ids, from: m) },
                                           onReply: { session.reply(to: m, text: $0) })
                        } else if session.conversation.findings.contains(m.id) {
                            FindingBubble(message: m, finding: session.finding(of: m), answer: session.answer(for: m),
                                          onAnswer: { session.respond(to: m, accept: $0) },
                                          onReply: { session.reply(to: m, text: $0) })
                        } else {
                            Bubble(message: m, agentName: agentName, userName: session.config.userName,
                                   choicesActive: session.answerableMessageID == m.id,
                                   onChoose: { session.send($0) })
                        }
                    }
                    ForEach(session.conversation.pending) { p in
                        PendingBubble(item: p) { session.dismiss(p.id) }
                    }
                    if session.status?.state == "working" {
                        TypingIndicator(text: session.status?.msg)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(12)
            }
            .onChange(of: session.conversation.messages.count) { scrollToBottom(proxy) }
            .onChange(of: session.conversation.pending.count) { scrollToBottom(proxy) }
            .onChange(of: session.status?.state) { scrollToBottom(proxy) }
            .onAppear { scrollToBottom(proxy, animated: false) }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool = true) {
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("bottom", anchor: .bottom) }
            } else {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }

    private var commandSuggestions: [SlashCommand] {
        guard commandsDismissedFor != draft else { return [] }
        return SlashCommands.suggestions(for: draft, in: session.slashCommands)
    }

    private var input: some View {
        VStack(alignment: .leading, spacing: 0) {
            let suggestions = commandSuggestions
            if !suggestions.isEmpty {
                SlashCommandList(commands: suggestions, selected: min(commandChoice, suggestions.count - 1)) { choose($0) }
                    .padding(.horizontal, 10)
                    .padding(.top, 6)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("\(agentName) に話しかける（⌥↩ で改行、/ でコマンド）", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...8)
                    .focused($inputFocused)
                    .onSubmit(submit)
                    // Why not a separate key monitor: these keys are taken only while the
                    // list shows, so ⌥↩, IME confirmation and sending keep their usual paths.
                    .onKeyPress(keys: [.upArrow, .downArrow, .tab, .return, .escape]) { press in
                        handleCommandKey(press)
                    }
                    .onChange(of: draft) {
                        commandChoice = 0
                        if draft.hasPrefix("/") { session.refreshSlashCommands() }
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                Button(action: submit) { Image(systemName: "paperplane.fill") }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || session.exited)
            }
            .padding(10)
        }
    }

    private func handleCommandKey(_ press: KeyPress) -> KeyPress.Result {
        let suggestions = commandSuggestions
        guard !suggestions.isEmpty, press.modifiers.isEmpty else { return .ignored }
        let current = min(commandChoice, suggestions.count - 1)
        switch press.key {
        case .upArrow:
            commandChoice = (current + suggestions.count - 1) % suggestions.count
        case .downArrow:
            commandChoice = (current + 1) % suggestions.count
        case .tab:
            choose(suggestions[current])
        case .return:
            guard SlashCommands.returnCompletes(draft: draft, choice: suggestions[current]) else { return .ignored }
            choose(suggestions[current])
        case .escape:
            commandsDismissedFor = draft
        default:
            return .ignored
        }
        return .handled
    }

    private func choose(_ command: SlashCommand) {
        draft = SlashCommands.complete(command)
        inputFocused = true
    }

    private func submit() {
        let text = draft
        draft = ""
        session.send(text)
        inputFocused = true
    }
}

struct Bubble: View {
    let message: ChatMessage
    let agentName: String
    let userName: String?
    var choicesActive = false
    var onChoose: ((String) -> Void)? = nil
    @Environment(\.openURL) private var openURL
    @Environment(\.terminalWords) private var terminals
    @State private var expanded = false

    var body: some View {
        switch message.speaker {
        case .note:
            Text(message.text).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
        case .user:
            HStack {
                Spacer(minLength: 40)
                bubble(fill: Color.accentColor, foreground: .white, label: userName)
            }
        case .agent:
            HStack {
                bubble(fill: Color(nsColor: .controlBackgroundColor), foreground: .primary, label: nil)
                Spacer(minLength: 40)
            }
        case .app:
            HStack {
                bubble(fill: Color.secondary.opacity(0.12), foreground: .primary, label: "Kazami からエージェントへの依頼")
                Spacer(minLength: 40)
            }
        case .peer(let from):
            HStack {
                bubble(fill: Color.orange.opacity(0.15), foreground: .primary, label: from,
                       link: from.split(separator: " ").first.map(String.init).flatMap { terminals[$0] }.map { Linkify.focusURL(terminal: $0) })
                Spacer(minLength: 40)
            }
        }
    }

    private var folds: Bool {
        switch message.speaker {
        case .peer, .app: true
        default: false
        }
    }

    private func bubble(fill: Color, foreground: Color, label: String?, link: URL? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let label {
                if let link {
                    (Text("\(label)  ") + LinkIcons.text(for: .terminal) + Text(" Herdr で開く")).font(.caption2).foregroundStyle(Color.orange)
                        .onTapGesture { openURL(link) }
                        .help("Herdr でこの端末を前に出す")
                } else {
                    Text(label).font(.caption2).foregroundStyle(foreground.opacity(0.7))
                }
            }
            if folds, !expanded, let preview = message.foldedPreview() {
                // Why not fold the agent's replies too: they are the conversation; a child's
                // report or Kazami's request is relayed or acted on by the agent anyway.
                Button { expanded = true } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(preview).lineLimit(1).foregroundStyle(foreground)
                        Text("全文 \(Image(systemName: "chevron.down"))").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .help("押すと全文を開きます")
            } else if message.speaker == .agent, let onChoose, let choices = Choices.parse(message.text) {
                if !choices.body.isEmpty {
                    MessageText(text: choices.body).foregroundStyle(foreground)
                }
                ChoiceButtons(options: choices.options, active: choicesActive, onChoose: onChoose)
            } else {
                MessageText(text: message.text)
                    .foregroundStyle(foreground)
                if folds, message.foldedPreview() != nil {
                    Button { expanded = false } label: {
                        Text("畳む \(Image(systemName: "chevron.up"))").font(.caption2).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 14).fill(fill))
    }

    static func render(_ text: String, terminals: [String: String] = [:]) -> AttributedString {
        var attributed = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
        Linkify.apply(to: &attributed, terminals: terminals)
        return attributed
    }
}

private struct TerminalWordsKey: EnvironmentKey {
    static let defaultValue: [String: String] = [:]
}

extension EnvironmentValues {
    /// Running hc terminals' IDs and names, mapped to the ID, for linking them in messages.
    var terminalWords: [String: String] {
        get { self[TerminalWordsKey.self] }
        set { self[TerminalWordsKey.self] = newValue }
    }
}

/// A message body. Text with links is not made selectable.
struct MessageText: View {
    let text: String
    @Environment(\.terminalWords) private var terminals

    var body: some View {
        let rendered = Bubble.render(text, terminals: terminals)
        // Why not .textSelection(.enabled) on linked text: clicking a link in a selectable
        // SwiftUI Text spins forever inside NSTextView's link tracking (TextKit 2,
        // textSelectionsInteractingAtPoint). Such text stays a plain Text, whose links open
        // without NSTextView, and the context menu copies it instead.
        if rendered.runs.contains(where: { $0.link != nil }) {
            Self.marked(rendered)
                .contextMenu {
                    Button("テキストをコピー") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                    }
                }
        } else {
            Text(rendered).textSelection(.enabled)
        }
    }

    /// The text with an icon before each link that says where it leads.
    static func marked(_ attributed: AttributedString) -> Text {
        var result = Text("")
        var previous: URL?
        for run in attributed.runs {
            var piece = AttributedString(attributed[run.range])
            if let link = run.link, let kind = LinkKind.of(link) {
                if link != previous {
                    result = result + LinkIcons.text(for: kind)
                }
                if kind == .terminal { piece.font = .system(.body, design: .monospaced) }
            }
            previous = run.link
            result = result + Text(piece)
        }
        return result
    }
}

extension LinkKind {
    var symbol: String {
        switch self {
        case .terminal: "rectangle.on.rectangle"
        case .file: "doc"
        case .folder: "folder"
        case .slack: "number"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .googleDocument: "doc.text"
        case .googleSheet: "tablecells"
        case .googleSlides: "play.rectangle"
        case .googleDrive: "externaldrive"
        case .web: "globe"
        }
    }

    var color: Color { self == .terminal ? .orange : .accentColor }
}

/// Icons drawn before links, looked up once per kind.
@MainActor
enum LinkIcons {
    private static var cache: [LinkKind: Image] = [:]

    static func text(for kind: LinkKind) -> Text {
        if let image = image(for: kind) { return Text(image).baselineOffset(-2) }
        return Text(Image(systemName: kind.symbol)).foregroundColor(kind.color)
    }

    private static func image(for kind: LinkKind) -> Image? {
        if let cached = cache[kind] { return cached }
        let found: Image?
        switch kind.iconSource(appInstalled: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }) {
        case .app(let id):
            found = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map {
                Image(nsImage: sized(NSWorkspace.shared.icon(forFile: $0.path)))
            }
        case .githubMark:
            found = NSImage(data: Data(GitHubMark.svg.utf8)).map {
                $0.isTemplate = true
                return Image(nsImage: sized($0)).renderingMode(.template)
            }
        case .symbol:
            found = nil
        }
        if let found { cache[kind] = found }
        return found
    }

    private static func sized(_ image: NSImage) -> NSImage {
        image.size = NSSize(width: 14, height: 14)
        return image
    }
}

struct PendingBubble: View {
    let item: PendingSend
    let onDismiss: () -> Void

    var body: some View {
        HStack {
            Spacer(minLength: 40)
            VStack(alignment: .trailing, spacing: 2) {
                Text(item.text)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .foregroundStyle(.white)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Color.accentColor.opacity(item.isFailed ? 0.3 : 0.55)))
                HStack(spacing: 4) {
                    Text(caption).font(.caption2).foregroundStyle(item.isFailed ? .red : .secondary)
                    if item.isFailed {
                        Button("消す", action: onDismiss).buttonStyle(.link).font(.caption2)
                    }
                }
            }
        }
    }

    private var caption: String {
        switch item.state {
        case .sending: return "送信中…"
        case .queued: return "順番待ち"
        case .failed(let reason): return reason
        }
    }
}

struct TypingIndicator: View {
    let text: String?

    var body: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text(text ?? "考え中…").font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .padding(.vertical, 4)
    }
}

struct BlockedBanner: View {
    let status: AgentStatus?
    let onOpen: () -> Void

    var body: some View {
        HStack {
            Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
            Text(status?.msg ?? "確認を待っています（\(status?.kind ?? "blocked")）").lineLimit(2)
            Spacer()
            Button("端末で開く", action: onOpen).buttonStyle(.borderedProminent)
        }
        .padding(10)
        .background(Color.orange.opacity(0.12))
    }
}

struct StatusDot: View {
    let state: String?

    var body: some View {
        Circle().fill(color).frame(width: 8, height: 8)
    }

    private var color: Color {
        switch state {
        case "working": return .blue
        case "blocked": return .orange
        case "error", "exited": return .red
        case "done", "idle": return .green
        default: return .gray
        }
    }
}

struct Avatar: View {
    @ObservedObject var session: AgentSession

    var body: some View {
        Image(nsImage: CharacterLook.of(session).sprite(size: 72, mood: session.displayMood, phase: 0.25))
            .resizable()
            .frame(width: 40, height: 40)
    }
}

struct SettingsSheet: View {
    @ObservedObject var session: AgentSession
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft = AgentConfig()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("設定").font(.title3.bold())
            Form {
                TextField("名前", text: $draft.name)
                TextField("アバター（絵文字か画像のパス）", text: Binding(get: { draft.avatar ?? "" }, set: { draft.avatar = $0.isEmpty ? nil : $0 }))
                TextField("あなたの呼び名", text: Binding(get: { draft.userName ?? "" }, set: { draft.userName = $0.isEmpty ? nil : $0 }))
                Picker("キャラクターの絵", selection: Binding(get: { draft.design ?? CharacterDesign.named(nil).id }, set: { draft.design = $0 })) {
                    ForEach(CharacterDesign.all, id: \.id) { Text($0.title).tag($0.id) }
                }
                Toggle("デスクトップにキャラクターを出す", isOn: $model.floatingVisible)
            }
            Text("ホーム: \(session.home.url.path)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            HStack {
                Button("人格（soul.md）を開く") { NSWorkspace.shared.open(session.home.soulURL) }
                Button("ホームを Finder で開く") { NSWorkspace.shared.open(session.home.url) }
            }
            if let voice = model.voice {
                VoiceSettingsRow(voice: voice, settings: session.config.voice)
            }
            HStack {
                ForEach(PatrolKind.allCases, id: \.self) { kind in
                    Button("今すぐ\(kind.title)") {
                        session.requestPatrol?(.patrol(kind))
                        dismiss()
                    }
                }
            }
            Text("待ち: \(Int(session.config.heartbeat.intervalMinutes)) 分ごと・効率化: \(session.config.heartbeat.improve.times.joined(separator: "・"))（kazami.json の heartbeat で変更。窓口の子の見回りの係が回す）")
                .font(.caption).foregroundStyle(.secondary)
            if let note = session.heartbeatNote {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            RoutineSettings(session: session)
            HStack {
                Button(session.reload == nil ? "人格と記憶を読み直す" : "読み直し中…") {
                    session.reloadSoul()
                    dismiss()
                }
                .disabled(session.reload != nil)
                .help("引き継ぎを書いてもらってから /clear を送り、CLAUDE.md・soul.md・記憶を読み直させます。読み直したあと、引き継ぎと今日の journal の時刻つきの行を渡して続きから話せるようにします")
                if session.exited {
                    Button("起こし直す") {
                        session.restart()
                        dismiss()
                    }
                }
            }
            HStack {
                Spacer()
                Button("キャンセル") { dismiss() }
                Button("保存") {
                    session.updateConfig(draft)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { draft = session.config }
    }
}

struct VoiceSettingsRow: View {
    @ObservedObject var voice: VoiceInput
    let settings: VoiceSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let shortcut = voice.shortcutDisplay {
                Text("声の入力: \(shortcut) で開始・終了。\(Int(settings.silenceSeconds)) 秒黙るか、デスクトップのキャラクターをクリックでも終了（kazami.json の voice で変更）")
            } else if !settings.enabled {
                Text("声の入力: 無効（kazami.json の voice.enabled）")
            }
            if let problem = voice.problem {
                Text(problem).foregroundStyle(.red)
            }
            Button(voice.isActive ? "聞くのをやめる" : "聞き始める") { voice.toggle() }
                .controlSize(.small)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

/// A reply the user writes when none of the offered answers fits.
struct FreeReplyField: View {
    var placeholder = "ほかの答えを書く"
    var enabled = true
    let onSend: (String) -> Void
    @State private var draft = ""

    var body: some View {
        HStack(spacing: 6) {
            TextField(placeholder, text: $draft)
                .textFieldStyle(.roundedBorder)
                .onSubmit(send)
            Button("送る", action: send)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .controlSize(.small)
        .disabled(!enabled)
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        onSend(text)
    }
}

/// The options under an agent's reply, sent as the user's answer when pressed.
struct ChoiceButtons: View {
    let options: [String]
    let active: Bool
    let onChoose: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                    Button { onChoose(option) } label: {
                        Text(option).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(ChoiceButtonStyle())
                }
            }
            FreeReplyField(enabled: active, onSend: onChoose)
        }
        .disabled(!active)
        .padding(.top, 10)
        .padding(.bottom, 2)
    }
}

/// A bordered button that wraps a long option inside the bubble and stays as wide as a short one.
// Why not .bordered: macOS draws it on one line and cuts a long option off with "…".
struct ChoiceButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(configuration.isPressed ? 0.14 : 0.05)))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5))
            .contentShape(RoundedRectangle(cornerRadius: 7))
            .opacity(isEnabled ? 1 : 0.5)
    }
}

struct FindingBubble: View {
    let message: ChatMessage
    var finding: PatrolFinding? = nil
    let answer: String?
    let onAnswer: (Bool) -> Void
    var onReply: (String) -> Void = { _ in }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 6) {
                Label(finding.map { ($0.title == nil ? "見回り・" : "ルーチン・") + $0.displayTitle } ?? "見回り", systemImage: icon)
                    .font(.caption2).foregroundStyle(.secondary)
                MessageText(text: message.text)
                if let answer {
                    Text("→ \(answer)").font(.caption).foregroundStyle(.secondary)
                } else {
                    HStack {
                        Button("やって") { onAnswer(true) }.buttonStyle(.borderedProminent)
                        Button("今はいい") { onAnswer(false) }
                    }
                    .controlSize(.small)
                    FreeReplyField(placeholder: "ほかの返事を書く（窓口に届きます）", onSend: onReply)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.accentColor.opacity(0.12)))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.accentColor.opacity(0.35)))
            Spacer(minLength: 40)
        }
    }
}

extension FindingBubble {
    var icon: String {
        guard let finding else { return "binoculars" }
        if finding.title != nil { return "clock" }
        return finding.kind == .improve ? "wand.and.stars" : "binoculars"
    }
}

struct BriefingBubble: View {
    let message: ChatMessage
    let recommended: [String]
    let answer: String?
    let onEnable: ([String]) -> Void
    var onReply: (String) -> Void = { _ in }
    @State private var chosen: Set<String> = []
    @State private var touched = false

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 6) {
                Label("はじめまして", systemImage: "hand.wave").font(.caption2).foregroundStyle(.secondary)
                MessageText(text: message.text)
                if let answer {
                    Text("→ \(answer)").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(RoutineCatalog.all) { r in
                        Toggle(isOn: Binding(get: { selection.contains(r.id) }, set: { on in
                            touched = true
                            chosen = selection
                            if on { chosen.insert(r.id) } else { chosen.remove(r.id) }
                        })) {
                            Text(r.title + (recommended.contains(r.id) ? "（おすすめ）" : "")).font(.callout)
                        }
                        .toggleStyle(.checkbox)
                        .help(r.summary)
                    }
                    HStack {
                        Button("選んだものを有効にする") { onEnable(RoutineCatalog.all.map(\.id).filter(selection.contains)) }
                            .buttonStyle(.borderedProminent)
                            .disabled(selection.isEmpty)
                        Button("今はいい") { onEnable([]) }
                    }
                    .controlSize(.small)
                    FreeReplyField(placeholder: "ほかの返事を書く（窓口に届きます）", onSend: onReply)
                    Text("あとで設定画面からも入れ切りできます").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.accentColor.opacity(0.12)))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.accentColor.opacity(0.35)))
            Spacer(minLength: 40)
        }
    }

    private var selection: Set<String> { touched ? chosen : Set(recommended) }
}

struct RoutineSettings: View {
    @ObservedObject var session: AgentSession

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("ルーチン").font(.headline)
            ForEach(RoutineCatalog.all.filter { !$0.builtIn }) { r in
                HStack {
                    Toggle(isOn: Binding(get: { session.routineStore.isEnabled(r.id) }, set: { session.setRoutine(r.id, enabled: $0) })) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(r.title)
                            Text("\(routine(r.id)?.schedule ?? r.schedule) — \(r.summary)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if let routine = routine(r.id), routine.enabled {
                        Button("今すぐ") { session.requestPatrol?(.routine(routine)) }
                            .controlSize(.small)
                    }
                }
            }
            if let builtIn = RoutineCatalog.template(RoutineCatalog.waitingReminderID) {
                Text("\(builtIn.title)は待ちの巡回が受け持ちます（kazami.json の heartbeat.enabled）").font(.caption).foregroundStyle(.secondary)
            }
            Text("定義は \((session.home.url.appendingPathComponent("routines").path as NSString).abbreviatingWithTildeInPath)/ にあり、時刻（schedule）や手順は書き換えられます").font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func routine(_ id: String) -> Routine? {
        session.routineStore.routines().first { $0.id == id }
    }
}

struct JournalSheet: View {
    let home: AgentHome
    @Environment(\.dismiss) private var dismiss
    @State private var files: [URL] = []
    @State private var selected: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("見回りの記録").font(.title3.bold())
                Spacer()
                Picker("", selection: $selected) {
                    ForEach(files, id: \.self) { Text($0.deletingPathExtension().lastPathComponent).tag(Optional($0)) }
                }
                .frame(width: 160)
                Button("Finder で開く") { NSWorkspace.shared.open(home.url.appendingPathComponent("journal")) }
            }
            ScrollView {
                Text(selected.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "まだ記録はありません")
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button("閉じる") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560, height: 520)
        .onAppear {
            let dir = home.url.appendingPathComponent("journal")
            files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "md" }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }
            selected = files.first
        }
    }
}

/// The slash commands that match what the lead is typing, above the input.
struct SlashCommandList: View {
    let commands: [SlashCommand]
    let selected: Int
    let onChoose: (SlashCommand) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(commands.enumerated()), id: \.offset) { i, command in
                Button { onChoose(command) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("/\(command.name)").font(.system(.body, design: .monospaced))
                        if !command.argumentHint.isEmpty {
                            Text(command.argumentHint).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(command.description).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(i == selected ? Color.accentColor.opacity(0.2) : Color.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.2)))
    }
}
