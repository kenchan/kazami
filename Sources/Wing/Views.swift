import AppKit
import SwiftUI
import WingCore

struct RootView: View {
    @State private var client: HCClient?
    @State private var session: ChiefSession?
    @State private var setupError: String?
    private let persona = Persona.load()

    var body: some View {
        Group {
            if let session {
                ChatView(session: session, persona: persona) { disconnect() }
            } else if let client {
                TerminalPicker(client: client) { connect($0) }
            } else {
                Text(setupError ?? "hc を探しています…").foregroundStyle(.secondary).padding()
            }
        }
        .task {
            do {
                let client = try HCClient.locate()
                self.client = client
                if let address = Self.launchTerminal {
                    let list = try await client.listTerminals()
                    if let t = list.first(where: { $0.address == address || $0.name == address }) { connect(t) }
                }
            } catch {
                setupError = error.localizedDescription
            }
        }
    }

    private static var launchTerminal: String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--terminal"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    private func connect(_ terminal: TerminalSummary) {
        guard let client else { return }
        let s = ChiefSession(terminal: terminal, client: client)
        s.start()
        session = s
    }

    private func disconnect() {
        session?.stop()
        session = nil
    }
}

struct TerminalPicker: View {
    let client: HCClient
    let onPick: (TerminalSummary) -> Void
    @State private var terminals: [TerminalSummary] = []
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("話す相手を選ぶ").font(.title3.bold())
                Spacer()
                Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
            }
            if let error { Text(error).foregroundStyle(.red) }
            List(terminals) { t in
                Button { onPick(t) } label: {
                    HStack {
                        StatusDot(state: t.status)
                        VStack(alignment: .leading) {
                            Text(t.name.map { "\($0) (\(t.address))" } ?? t.address).font(.body.bold())
                            Text(t.where ?? t.cwd ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Text(t.status ?? "").font(.caption).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding()
        .task { await load() }
    }

    private func load() async {
        do {
            terminals = try await client.listTerminals().filter(\.isClaude)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct ChatView: View {
    @ObservedObject var session: ChiefSession
    let persona: Persona
    let onLeave: () -> Void
    @State private var draft = ""
    @FocusState private var inputFocused: Bool

    private var agentName: String { persona.name ?? session.displayName }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if session.status?.state == "blocked" {
                BlockedBanner(status: session.status) { session.openInTerminal() }
            }
            transcript
            Divider()
            input
        }
        .onAppear { inputFocused = true }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            inputFocused = true
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Avatar(persona: persona, fallback: agentName, state: session.status?.state)
            VStack(alignment: .leading, spacing: 2) {
                Text(agentName).font(.headline)
                HStack(spacing: 4) {
                    StatusDot(state: session.exited ? "exited" : session.status?.state)
                    Text(statusLine).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            Button("端末で開く") { session.openInTerminal() }
            Button { onLeave() } label: { Image(systemName: "person.2") }
                .help("相手を選び直す")
        }
        .padding(10)
    }

    private var statusLine: String {
        if session.exited { return "終了しました" }
        if let error = session.lastError { return error }
        guard let status = session.status else { return session.transcriptPath == nil ? "会話ログを探しています" : "" }
        return [status.state, status.msg].compactMap { $0 }.joined(separator: " · ")
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(session.conversation.messages) { m in
                        Bubble(message: m, agentName: agentName, userName: persona.userName)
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

    private var input: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("\(agentName) に話しかける（⌥↩ で改行）", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...8)
                .focused($inputFocused)
                .onSubmit(submit)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
            Button(action: submit) { Image(systemName: "paperplane.fill") }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || session.exited)
        }
        .padding(10)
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
        case .peer(let from):
            HStack {
                bubble(fill: Color.orange.opacity(0.15), foreground: .primary, label: from)
                Spacer(minLength: 40)
            }
        }
    }

    private func bubble(fill: Color, foreground: Color, label: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let label { Text(label).font(.caption2).foregroundStyle(foreground.opacity(0.7)) }
            Text(Self.render(message.text))
                .textSelection(.enabled)
                .foregroundStyle(foreground)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 14).fill(fill))
    }

    static func render(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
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
    let persona: Persona
    let fallback: String
    let state: String?

    var body: some View {
        ZStack {
            Circle().fill(Color.accentColor.opacity(0.15))
            if let image {
                Image(nsImage: image).resizable().scaledToFill().clipShape(Circle())
            } else {
                Text(emoji ?? String(fallback.prefix(1)).uppercased()).font(.title2)
            }
        }
        .frame(width: 36, height: 36)
    }

    private var emoji: String? {
        guard let avatar = persona.avatar, !avatar.contains("/") else { return nil }
        return avatar
    }

    private var image: NSImage? {
        guard let path = persona.avatar, path.contains("/") else { return nil }
        return NSImage(contentsOfFile: (path as NSString).expandingTildeInPath)
    }
}
