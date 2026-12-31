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
                Text(model.setupError ?? String(localized: "Looking for hc…")).foregroundStyle(.secondary).padding()
            }
        }
        .onAppear { model.openMainWindow = { openWindow(id: "main") } }
    }
}

struct ChatView: View {
    @ObservedObject var session: AgentSession
    @State private var draft = ""
    // Why not a @State in each reply field: the LazyVStack drops it once the bubble scrolls away.
    @State private var replyDrafts: [String: String] = [:]
    @State private var showingSettings = false
    @State private var showingJournal = false
    @FocusState private var focus: ComposerID?
    @State private var place = ScrollPlace()
    @State private var hasUnseen = false
    /// The message picked in the list of unanswered ones, for the chat to go to.
    @State private var wanted: String?
    @State private var highlighted: String?
    // Why not always: the list closes on a press, and the second one of a double click would land
    // on an option in the chat and send it.
    @State private var takesPress = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var agentName: String { session.config.name }
    private var blocked: Bool { session.condition.state == "blocked" }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if blocked {
                BlockedBanner(status: session.status) { session.openInTerminal() }.allowsHitTesting(takesPress)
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
            input.allowsHitTesting(takesPress)
        }
        .environment(\.terminalWords, session.terminalWords)
        .environment(\.openURL, OpenURLAction { session.open($0) })
        .onAppear { focus = .chat }
        .sheet(isPresented: $showingSettings) { SettingsSheet(session: session) }
        .sheet(isPresented: $showingJournal) { JournalSheet(home: session.home) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if focus == nil { focus = .chat }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Avatar(session: session)
            VStack(alignment: .leading, spacing: 2) {
                Text(agentName).font(.headline)
                HStack(spacing: 4) {
                    StatusDot(state: session.condition.state).accessibilityHidden(true)
                    Text(session.condition.line).font(.subheadline).foregroundStyle(Color.faint).lineLimit(1).help(session.condition.line)
                }
            }
            Spacer()
            if !blocked {
                Button("Terminal") { session.openInTerminal() }
                    .disabled(session.address == nil)
            }
            UnansweredButton(session: session) { wanted = $0 }.equatable()
            Button { showingJournal = true } label: { Image(systemName: "book") }
                .accessibilityLabel("Patrol journal")
                .help("Patrol journal (journal/)")
            Button { showingSettings = true } label: { Image(systemName: "gearshape") }
                .accessibilityLabel("Settings")
                .help("Settings")
        }
        .padding(10)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(session.conversation.messages) { m in
                        Group {
                            if let finding = session.finding(of: m), finding.isBriefing {
                                BriefingBubble(message: m, recommended: finding.routines ?? [], answer: session.answer(for: m),
                                               reply: replyDraft(for: m),
                                               onEnable: { ids in session.enableRoutines(ids, from: m) },
                                               onReply: { session.reply(to: m, text: $0) })
                            } else if session.conversation.findings.contains(m.id) {
                                FindingBubble(message: m, finding: session.finding(of: m), answer: session.answer(for: m),
                                              reply: replyDraft(for: m),
                                              onAnswer: { session.respond(to: m, accept: $0) },
                                              onReply: { session.reply(to: m, text: $0) })
                            } else {
                                Bubble(message: m,
                                       question: session.questionState(of: m),
                                       reply: replyDraft(for: m),
                                       onChoose: { session.choose($0, for: m) },
                                       isLatest: m.id == session.conversation.latestQuestionID,
                                       onClose: { session.closeQuestions([m.id]) },
                                       onExpand: { reveal(Bubble.optionsID(m.id), proxy) })
                            }
                        }
                        .environment(\.pickedIn, m.id == highlighted ? place : nil)
                        .onAppear { place.drawn.insert(m.id) }
                        .onDisappear { place.drawn.remove(m.id) }
                    }
                    ForEach(session.conversation.pending) { p in
                        PendingBubble(item: p) { session.dismiss(p.id) }
                    }
                    if session.condition.state == "working" {
                        TypingIndicator(text: session.status?.message, retry: session.condition.retry)
                    }
                    PlaceMarker { marker in
                        place.end = marker
                        // Why not at once: it is in the window before it has its place.
                        DispatchQueue.main.async { moved() }
                    }
                    .frame(height: 1).id("bottom").accessibilityHidden(true)
                }
                .padding(12)
                .allowsHitTesting(takesPress)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .scrollView) } action: { _ in moved() }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSScrollView.willStartLiveScrollNotification)) { note in
                guard let view = note.object as? NSScrollView, view === place.scrollView else { return }
                place.follow.scrollBegan(top: view.contentView.bounds.minY)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSScrollView.didLiveScrollNotification)) { note in
                guard let view = note.object as? NSScrollView, view === place.scrollView else { return }
                place.follow.scrolled(top: view.contentView.bounds.minY, toEnd: place.toEnd)
                updateUnseen()
            }
            .background(Color(ChatPalette.ground))
            .overlay(alignment: .bottom) {
                if hasUnseen {
                    Button { jumpToBottom(proxy) } label: { Label("New messages", systemImage: "arrow.down") }
                        .buttonStyle(NewMessagesButtonStyle())
                        .help("Go to the end")
                        .allowsHitTesting(takesPress)
                        // Why not over the chat alone: it would cover the last line of the field the
                        // user writes in, which sits right above the chat's end.
                        .offset(y: 10)
                }
            }
            .zIndex(1)
            .onChange(of: session.conversation.arrived) {
                if place.follow.arrived(writing: replying) { scrollToBottom(proxy) }
                updateUnseen()
            }
            .onChange(of: wanted) {
                guard let id = wanted else { return }
                wanted = nil
                show(id, proxy)
            }
            .onChange(of: session.conversation.sent) { jumpToBottom(proxy) }
            .onChange(of: session.conversation.pending.count) { stayAtBottom(proxy) }
            .onChange(of: session.status?.state) { stayAtBottom(proxy) }
            .onAppear { scrollToBottom(proxy, animated: false) }
        }
    }

    private func moved() {
        place.follow.settled(top: place.scrollView?.contentView.bounds.minY ?? 0, toEnd: place.toEnd)
        updateUnseen()
    }

    private func updateUnseen() {
        guard hasUnseen != place.follow.unseen else { return }
        hasUnseen = place.follow.unseen
        if hasUnseen { AccessibilityNotification.Announcement(String(localized: "There are new messages")).post() }
    }

    private func stayAtBottom(_ proxy: ScrollViewProxy) {
        if place.follow.following, !replying { scrollToBottom(proxy) }
    }

    private func jumpToBottom(_ proxy: ScrollViewProxy) {
        // Why not leave the cursor in a bubble, also after an answer to another one: the chat moves
        // away from it, and it would hold the chat again at the next message.
        if replying { focus = .chat }
        place.follow.jump()
        updateUnseen()
        scrollToBottom(proxy)
    }

    /// Moves only as far as it takes to show all of the view with this id.
    private func reveal(_ id: String, _ proxy: ScrollViewProxy) {
        // Why not once: the options may not be laid out yet, and the chat would stay where it is.
        for delay in [0, 0.2] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) }
            }
        }
    }

    /// Goes to a message picked in the list, stops with its question and options in view, and marks
    /// it for some seconds.
    private func show(_ id: String, _ proxy: ScrollViewProxy) {
        let pick = place.follow.leave()
        highlighted = id
        takesPress = false
        // Why not all of a long interval: the chat would seem not to work.
        DispatchQueue.main.asyncAfter(deadline: .now() + min(NSEvent.doubleClickInterval, 1)) {
            if place.follow.isLatest(pick: pick) { takesPress = true }
        }
        approach(id, pick, proxy)
    }

    /// Goes nearer to a message until it is drawn, then stops at it.
    private func approach(_ id: String, _ pick: Int, _ proxy: ScrollViewProxy, by approach: ScrollApproach = ScrollApproach()) {
        guard place.follow.holds(pick: pick) else { return unmark(pick) }
        var approach = approach
        let ids = session.conversation.messages.map(\.id)
        let step = ids.firstIndex(of: id).map { goal in approach.next(to: goal, drawn: ids.indices.filter { place.drawn.contains(ids[$0]) }) }
        switch step ?? .end {
        case .move(let index): proxy.scrollTo(ids[index], anchor: .center)
        case .wait: break
        case .end: return stop(at: pick)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { self.approach(id, pick, proxy, by: approach) }
    }

    private func stop(at pick: Int) {
        // Why not once: the options open only now, and move what is around them.
        let steps: [(TimeInterval, () -> Void)] = [
            (0.02, { place.settleOnPicked() }),
            (0.1, { place.settleOnPicked() }),
            (0.3, { place.settleOnPicked() }),
            (0.4, {
                place.follow.reached(pick: pick, toEnd: place.toEnd)
                updateUnseen()
            }),
        ]
        for (delay, step) in steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                if place.follow.holds(pick: pick) { step() }
            }
        }
        unmark(pick)
    }

    private func unmark(_ pick: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard place.follow.isLatest(pick: pick) else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 1.5)) { highlighted = nil }
        }
    }

    private func replyDraft(for message: ChatMessage) -> ReplyDraft {
        let id = ComposerID.reply(message.id)
        return ReplyDraft(id: id, text: Binding(get: { replyDrafts[message.id] ?? "" }, set: { replyDrafts[message.id] = $0.isEmpty ? nil : $0 }),
                          focus: $focus, focused: focus == id)
    }

    private var replying: Bool {
        if case .reply = focus { return true }
        return false
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool = true) {
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("bottom", anchor: .bottom) }
                // Why not trust the animated move alone: the heights of messages not drawn yet are
                // guesses, so with several arriving in a row it stops short of the end.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    guard place.follow.following, !replying, place.toEnd > 1 else { return }
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            } else {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }

    private var input: some View {
        MessageComposer(placeholder: String(localized: "Message \(agentName) (⌥↩ for a new line)"), sendLabel: String(localized: "Send to \(agentName)"), text: $draft, lines: 1...8,
                        enabled: session.address != nil && !session.exited, id: .chat, focus: $focus,
                        hasShortcut: !replying, onSend: submit)
            .padding(10)
    }

    private func submit() {
        if session.send(draft) { draft = "" }
        focus = .chat
    }
}

/// Where the chat is scrolled to.
// Why not values in @State: the place changes on every frame of a scroll, and each
// change would draw the whole chat again.
@MainActor
final class ScrollPlace {
    var follow = ScrollFollow()
    /// The messages SwiftUI has laid out and not taken away since: those in view or just out of it.
    var drawn: Set<String> = []
    weak var end: NSView? {
        didSet { if let found = end?.enclosingScrollView { scrollView = found } }
    }
    private(set) weak var scrollView: NSScrollView?
    /// The bubble of the picked message, and what in it asks and answers.
    weak var bubble: NSView?
    weak var answer: NSView?

    /// Puts the picked bubble in the middle, or what asks and answers in view when it is taller than the window.
    // Why not scrollTo: one that finds the chat there already is kept by SwiftUI, and takes the chat
    // back once anything in it is drawn again.
    func settleOnPicked() {
        let answer = answer?.window == nil ? bubble : answer
        guard let bubble, let answer, bubble.window != nil, let scrollView, let content = scrollView.documentView else { return }
        let shown = scrollView.contentView.bounds
        func span(_ view: NSView) -> ClosedRange<CGFloat> {
            let frame = view.convert(view.bounds, to: content)
            return frame.minY...frame.maxY
        }
        let top = ScrollFollow.top(showing: span(bubble), answer: span(answer), from: shown.minY, height: shown.height, of: content.frame.height)
        guard abs(top - shown.minY) >= 1 else { return }
        scrollView.contentView.scroll(to: NSPoint(x: shown.minX, y: top))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// How far the end of the chat is below what is in view.
    // Why not the content's height: the heights of messages not drawn yet are guesses, and
    // with the last message in view it can still be a hundred points too tall. The marker is
    // laid out where the end is, and out of the window while the end is far away.
    var toEnd: CGFloat {
        guard let end, end.window != nil, let shown = scrollView?.contentView else { return .infinity }
        return end.convert(end.bounds, to: shown).maxY - shown.bounds.maxY
    }
}

/// An empty view that marks a place in the chat, such as its end. Its AppKit view gives the place, and the
/// scroll view whose notifications tell the user's scrolling from the app's.
// Why not take any move up as the user's: the animated move to the end also goes up for
// a moment, and SwiftUI's own scroll phases need macOS 15.
private struct PlaceMarker: NSViewRepresentable {
    let placed: (NSView) -> Void

    final class Marker: NSView {
        var placed: ((NSView) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { placed?(self) }
        }
    }

    func makeNSView(context: Context) -> Marker {
        let view = Marker()
        view.placed = placed
        return view
    }

    func updateNSView(_ view: Marker, context: Context) {}
}

/// The button over the chat that goes to its end.
struct NewMessagesButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color(ChatPalette.bubble)))
            .overlay(Capsule().fill(Color.primary.opacity(configuration.isPressed ? 0.1 : 0)))
            .overlay(Capsule().strokeBorder(Color(nsColor: .separatorColor)))
            .shadow(color: .black.opacity(0.2), radius: 4, y: 1)
            .contentShape(Capsule())
    }
}

struct Bubble: View {
    let message: ChatMessage
    var question: QuestionState? = nil
    var reply: ReplyDraft? = nil
    var onChoose: ((String) -> Bool)? = nil
    var isLatest = true
    var onClose: () -> Void = {}
    var onExpand: () -> Void = {}
    @Environment(\.openURL) private var openURL
    @Environment(\.terminalWords) private var terminals
    @Environment(\.pickedIn) private var pickedIn
    @State private var expanded = false
    /// How much of the text above the options the question takes, measured while the message is picked.
    @State private var questionHeight: CGFloat = 0

    var body: some View {
        switch message.speaker {
        case .note where message.saysUnreachable:
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red).accessibilityHidden(true)
                Text(message.text).textSelection(.enabled)
            }
            .font(.subheadline).frame(maxWidth: .infinity)
        case .note:
            Text(message.text).font(.subheadline).foregroundStyle(message.isLocalNote ? .primary : Color.faint).frame(maxWidth: .infinity)
        case .user:
            HStack {
                Spacer(minLength: 40)
                bubble(fill: Color.accentColor, foreground: .white, label: nil)
            }
        case .agent:
            HStack {
                bubble(fill: Color(ChatPalette.bubble), foreground: .primary, label: nil)
                Spacer(minLength: 40)
            }
        case .app:
            HStack {
                bubble(fill: Color(ChatPalette.quiet), foreground: .primary, label: String(localized: "Request from Kazami to the agent"))
                Spacer(minLength: 40)
            }
        case .peer(let from):
            HStack {
                bubble(fill: Color(ChatPalette.quiet), foreground: .primary, label: from,
                       link: from.split(separator: " ").first.map(String.init).flatMap { terminals[$0] }.map { Linkify.focusURL(terminal: $0) })
                Spacer(minLength: 40)
            }
        }
    }

    /// To scroll to the options alone: a long message can be taller than the window.
    static func optionsID(_ message: String) -> String { "options-" + message }

    private var textColor: NSColor { message.speaker == .user ? .white : .labelColor }

    private var folds: Bool {
        switch message.speaker {
        case .peer, .app: true
        default: false
        }
    }

    private func bubble(fill: Color, foreground: Color, label: String?, link: URL? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let label {
                HStack(spacing: 8) {
                    Text(label).font(.subheadline)
                    if let link {
                        Button { openURL(link) } label: { LinkIcons.text(for: .terminal) + Text(" Open in Herdr") }
                            .controlSize(.small)
                            .help("Bring this terminal to the front in Herdr")
                    }
                }
            }
            if folds, !expanded, let preview = message.foldedPreview() {
                // Why not fold the agent's replies too: they are the conversation; a child's
                // report or Kazami's request is relayed or acted on by the agent anyway.
                Button { expanded = true } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(preview).lineLimit(1).foregroundStyle(foreground)
                        Text("Show all \(Image(systemName: "chevron.down"))").font(.subheadline).foregroundStyle(Color.faint)
                    }
                }
                .buttonStyle(.plain)
                .help("Show the whole text")
            } else if message.speaker == .agent, let onChoose, let reply, let question, let choices = Choices.parse(message.text) {
                if !choices.body.isEmpty {
                    MessageText(text: choices.body, color: textColor)
                        .overlay(alignment: .bottomLeading) {
                            // Why not split the text there: it could not be selected across the split.
                            if pickedIn != nil {
                                MessageText(text: choices.question).hidden().allowsHitTesting(false).accessibilityHidden(true)
                                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { questionHeight = $0 }
                            }
                        }
                }
                ChoiceButtons(options: choices.options, state: question, isLatest: isLatest, isSuggestion: choices.isSuggestion, reply: reply, onChoose: onChoose, onClose: onClose, onExpand: onExpand)
                    .id(Self.optionsID(message.id))
                    .marksAnswer(above: questionHeight)
            } else if message.speaker == .user, let target = ReplyTarget.parse(message.text) {
                Text("\(Image(systemName: "arrowshape.turn.up.left")) \(target.shownLabel)")
                    .font(.subheadline).foregroundStyle(foreground)
                MessageText(text: target.body, color: textColor)
            } else {
                MessageText(text: message.text, color: textColor)
                if folds, message.foldedPreview() != nil {
                    Button { expanded = false } label: {
                        Text("Show less \(Image(systemName: "chevron.up"))").font(.subheadline).foregroundStyle(Color.faint)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .modifier(BubbleGround(fill: fill, bar: ChatPalette.bar(of: message, state: question).map { Color($0) }))
    }

    static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    static func render(_ text: String, terminals: [String: String] = [:]) -> AttributedString {
        var attributed = CodeFence.rendered(text, parse: inline)
        Linkify.apply(to: &attributed, terminals: terminals)
        return attributed
    }
}

private struct PickedKey: EnvironmentKey {
    static let defaultValue: ScrollPlace? = nil
}

extension EnvironmentValues {
    /// The chat's place, in the bubble just picked in the list of unanswered ones only.
    var pickedIn: ScrollPlace? {
        get { self[PickedKey.self] }
        set { self[PickedKey.self] = newValue }
    }
}

private struct AnswerMarker: ViewModifier {
    let above: CGFloat
    @Environment(\.pickedIn) private var pickedIn

    func body(content: Content) -> some View {
        content.background {
            if let pickedIn {
                PlaceMarker { pickedIn.answer = $0 }.padding(.top, -(above + 16)).padding(.bottom, -16).accessibilityHidden(true)
            }
        }
    }
}

struct BubbleGround: ViewModifier {
    let fill: Color
    /// Drawn along the left edge: the color of a suggestion's kind, or what `ChatPalette.bar` gives.
    var bar: Color? = nil
    @Environment(\.pickedIn) private var pickedIn
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: 14).fill(fill)
                    .overlay(alignment: .leading) { bar.frame(width: 4) }
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                if let pickedIn { PlaceMarker { pickedIn.bubble = $0 }.accessibilityHidden(true) }
                RoundedRectangle(cornerRadius: 14).fill(Color(ChatPalette.picked).opacity(pickedIn != nil ? ChatPalette.pickedOpacity(dark: scheme == .dark) : 0))
            }
            .overlay { if contrast == .increased { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.6)) } }
            // Why not the accent color: it marks what waits for an answer, and the user's own bubbles.
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.orange, lineWidth: 4).opacity(pickedIn != nil ? 1 : 0))
    }
}

extension Color {
    static let faint = Color(ChatPalette.faint)

    init(_ shade: ChatPalette.Shade) {
        self.init(nsColor: shade.color)
    }
}

extension View {
    /// These controls answer the message, with the question in the last `above` points over them.
    func marksAnswer(above: CGFloat = 0) -> some View {
        modifier(AnswerMarker(above: above))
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

/// A message body, selectable across its paragraphs, with links that open on a click. A selection
/// ends where a table begins or ends.
struct MessageText: View {
    let text: String
    var color: NSColor = .labelColor
    @Environment(\.terminalWords) private var terminals

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(MessageBlock.split(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .text(let part):
                    SelectableText(source: text, rendered: Bubble.render(part, terminals: terminals), color: color)
                case .table(let table):
                    SelectableTable(source: text, table: table, terminals: terminals, color: color)
                }
            }
        }
    }
}

extension MessageTextView {
    /// Links and selections that show on the user's own bubble, whose text is white.
    func suit(_ color: NSColor) {
        guard color == .white else { return }
        selectedTextAttributes = [.backgroundColor: NSColor.white.withAlphaComponent(0.35)]
        linkTextAttributes = [.foregroundColor: color, .underlineStyle: NSUnderlineStyle.single.rawValue, .cursor: NSCursor.pointingHand]
    }
}

private struct SelectableTable: NSViewRepresentable {
    let source: String
    let table: MarkdownTable
    let terminals: [String: String]
    let color: NSColor

    final class Coordinator {
        var shown: (MarkdownTable, [String: String], NSColor)?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> TableView { TableView() }

    func updateNSView(_ view: TableView, context: Context) {
        let openURL = context.environment.openURL
        view.text.onOpen = { openURL($0) }
        view.text.source = source
        // Why not compare the cells once they are read, as with a text: reading them takes most of the time.
        if let shown = context.coordinator.shown, shown == (table, terminals, color) { return }
        context.coordinator.shown = (table, terminals, color)
        view.text.suit(color)
        let own = color == .white
        let cells = table.rendered(parse: Bubble.inline) { Linkify.apply(to: &$0, terminals: terminals) }
        view.show(cells, alignments: table.alignments, color: color, rule: own ? .white.withAlphaComponent(0.5) : ChatPalette.rule.color,
                  ground: own ? .white.withAlphaComponent(0.15) : ChatPalette.header.color) { LinkIcons.attachment(for: $0, color: color) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: TableView, context: Context) -> CGSize? {
        nsView.size(fitting: proposal.width ?? .infinity)
    }
}

private struct SelectableText: NSViewRepresentable {
    let source: String
    let rendered: AttributedString
    let color: NSColor

    final class Coordinator {
        var shown: (AttributedString, NSColor)?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> MessageTextView { .make() }

    func updateNSView(_ view: MessageTextView, context: Context) {
        let openURL = context.environment.openURL
        view.onOpen = { openURL($0) }
        view.source = source
        if let shown = context.coordinator.shown, shown == (rendered, color) { return }
        context.coordinator.shown = (rendered, color)
        view.suit(color)
        view.show(MessageBody.attributed(rendered, color: color) { LinkIcons.attachment(for: $0, color: color) })
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MessageTextView, context: Context) -> CGSize? {
        nsView.size(fitting: proposal.width ?? .infinity)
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
}

/// Icons drawn before links, looked up once per kind.
@MainActor
enum LinkIcons {
    private static var cache: [LinkKind: NSImage] = [:]

    static func attachment(for kind: LinkKind, color: NSColor) -> NSTextAttachment? {
        let attachment = NSTextAttachment()
        if let image = image(for: kind) {
            // Why not the image's own height: SwiftUI's Text makes lines with these icons taller.
            let size = CGSize(width: image.size.width, height: image.size.height + 2)
            attachment.image = drawn(image, in: size, tint: image.isTemplate ? color : nil)
            attachment.bounds = CGRect(origin: CGPoint(x: 0, y: -2), size: size)
        } else if let symbol = NSImage(systemSymbolName: kind.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(textStyle: .body)) {
            let size = CGSize(width: symbol.size.width + 0.5, height: symbol.size.height)
            attachment.image = drawn(symbol, in: size, tint: color == .white ? color : ChatPalette.link.color)
            // Why not -2.5 for all: the tallest symbols would make their lines taller.
            attachment.bounds = CGRect(origin: CGPoint(x: 0, y: min(-2.5, NSFont.preferredFont(forTextStyle: .body).pointSize - size.height)), size: size)
        } else {
            return nil
        }
        return attachment
    }

    /// Drawn anew each time, so the tint follows light and dark mode.
    private static func drawn(_ image: NSImage, in size: CGSize, tint: NSColor?) -> NSImage {
        let result = NSImage(size: size, flipped: false) { rect in
            image.draw(in: CGRect(origin: .zero, size: image.size))
            if let tint {
                tint.set()
                rect.fill(using: .sourceAtop)
            }
            return true
        }
        result.cacheMode = .never
        return result
    }

    static func text(for kind: LinkKind) -> Text {
        if let image = image(for: kind) { return Text(Image(nsImage: image)).baselineOffset(-2) }
        return Text(Image(systemName: kind.symbol)).foregroundColor(Color(ChatPalette.link))
    }

    private static func image(for kind: LinkKind) -> NSImage? {
        if let cached = cache[kind] { return cached }
        let found: NSImage?
        switch kind.iconSource(appInstalled: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }) {
        case .app(let id):
            found = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map {
                sized(NSWorkspace.shared.icon(forFile: $0.path))
            }
        case .githubMark:
            found = NSImage(data: Data(GitHubMark.svg.utf8)).map {
                $0.isTemplate = true
                return sized($0)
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
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .foregroundStyle(item.isFailed ? Color.primary : .white)
                    .modifier(BubbleGround(fill: item.isFailed ? Color(ChatPalette.quiet) : Color.accentColor))
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if item.isFailed {
                        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red).accessibilityHidden(true)
                        Text(caption)
                        Button("Dismiss", action: onDismiss).buttonStyle(.link)
                    } else {
                        Text(caption).foregroundStyle(Color.faint)
                    }
                }
                .font(.subheadline)
            }
        }
    }

    private var caption: String {
        switch item.state {
        case .sending: return String(localized: "Sending…")
        case .queued: return String(localized: "Queued")
        case .failed(let reason): return reason
        }
    }
}

struct TypingIndicator: View {
    let text: String?
    var retry: APIRetry? = nil

    var body: some View {
        HStack(spacing: 6) {
            if let retry {
                Image(systemName: retry.isUnreachable ? "wifi.exclamationmark" : "exclamationmark.arrow.circlepath")
                    .foregroundStyle(.orange).accessibilityHidden(true)
                Text(retry.message).font(.subheadline).help(retry.reason)
            } else {
                ProgressView().controlSize(.small)
                Text(text ?? String(localized: "Thinking…")).font(.subheadline).foregroundStyle(Color.faint).lineLimit(2)
            }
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
            Text(status?.message ?? String(localized: "Waits for a confirmation")).lineLimit(2)
            Spacer()
            Button("Answer in terminal", action: onOpen).buttonStyle(.borderedProminent)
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
        case nil: return .gray
        default: return .green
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
    @State private var saveError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Settings").font(.title3.bold())
            Form {
                TextField("Name", text: $draft.name)
                TextField("Avatar (emoji or path)", text: Binding(get: { draft.avatar ?? "" }, set: { draft.avatar = $0.isEmpty ? nil : $0 }))
                TextField("What to call you", text: Binding(get: { draft.userName ?? "" }, set: { draft.userName = $0.isEmpty ? nil : $0 }))
                Picker("Character", selection: Binding(get: { draft.design ?? CharacterDesign.named(nil).id }, set: { draft.design = $0 })) {
                    ForEach(CharacterDesign.all, id: \.id) { Text($0.name).tag($0.id) }
                }
                Toggle("Show on the desktop", isOn: $model.floatingVisible)
            }
            Text("Home: \(session.home.url.path)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            HStack {
                Button("Open personality (soul.md)") { NSWorkspace.shared.open(session.home.soulURL) }
                Button("Open home in Finder") { NSWorkspace.shared.open(session.home.url) }
            }
            if let voice = model.voice {
                VoiceSettingsRow(voice: voice, settings: session.config.voice)
            }
            HStack {
                ForEach(PatrolKind.allCases, id: \.self) { kind in
                    Button("Run now: \(kind.name)") {
                        session.requestPatrol?(.patrol(kind))
                        dismiss()
                    }
                }
            }
            Text("Waiting patrol: every \(Int(session.config.heartbeat.intervalMinutes)) min. Efficiency patrol: \(session.config.heartbeat.improve.times.joined(separator: String(localized: ", "))). Change them under heartbeat in kazami.json. The patrol agents, started by the agent, run them.")
                .font(.caption).foregroundStyle(.secondary)
            if let note = session.heartbeatNote {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            SelfImproveRow(session: session)
            RoutineSettings(session: session)
            HStack {
                Button(session.reload == nil ? "Reload personality and memory" : "Reloading…") {
                    session.reloadSoul()
                    dismiss()
                }
                .disabled(session.reload != nil)
                .help("Asks the agent for a handoff, then sends /clear, so that it reads CLAUDE.md, soul.md and its memory again. After that it gets the handoff and today’s timed journal lines, to go on from there.")
                if session.exited {
                    Button("Start again") {
                        session.restart()
                        dismiss()
                    }
                }
            }
            if let saveError {
                Text(saveError).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") {
                    do {
                        // Why: the switches in this sheet save at once, so the draft's copy is older than what they set.
                        draft.heartbeat = session.config.heartbeat
                        try session.updateConfig(draft)
                        dismiss()
                    } catch {
                        saveError = error.localizedDescription
                    }
                }
                .keyboardShortcut(.defaultAction)
                // Why not let a second try save: draft may hold the defaults, and would
                // replace a file the user has fixed since the settings were opened.
                .disabled(saveError != nil)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear {
            saveError = session.reloadConfig()
            session.routineError = nil
            draft = session.config
        }
    }
}

struct VoiceSettingsRow: View {
    @ObservedObject var voice: VoiceInput
    let settings: VoiceSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let shortcut = voice.shortcutDisplay {
                Text("Voice input: \(shortcut) starts and ends it. \(Int(settings.silenceSeconds)) s of silence or a click on the desktop character ends it too. Change it under voice in kazami.json.")
            } else if !settings.enabled {
                Text("Voice input: off (voice.enabled in kazami.json)")
            }
            if let problem = voice.problem {
                Text(problem).foregroundStyle(.red)
            }
            Button(voice.isActive ? "Stop listening" : "Start listening") { voice.toggle() }
                .controlSize(.small)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

/// Which composer the user is writing in.
enum ComposerID: Hashable {
    case chat
    case reply(String)
}

/// The text and the focus of the answer field in one message's bubble.
struct ReplyDraft {
    let id: ComposerID
    @Binding var text: String
    let focus: FocusState<ComposerID?>.Binding
    let focused: Bool
}

/// A field for writing to the agent, with its send button. It grows with the text up to
/// `lines`, then scrolls. Return sends, ⌥↩ starts a new line.
struct MessageComposer: View {
    let placeholder: String
    let sendLabel: String
    @Binding var text: String
    let lines: ClosedRange<Int>
    var enabled = true
    let id: ComposerID
    let focus: FocusState<ComposerID?>.Binding
    /// Whether ⌘↩ sends this composer's text; one composer in the window has it at a time.
    let hasShortcut: Bool
    let onSend: () -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(placeholder, text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(lines)
                .focused(focus, equals: id)
                .onSubmit(onSend)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor)))
                .help("↩ sends, ⌥↩ starts a new line")
            Button(action: onSend) { Image(systemName: "paperplane.fill") }
                .keyboardShortcut(hasShortcut ? KeyboardShortcut(.return, modifiers: .command) : nil)
                .disabled(!enabled || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel(sendLabel)
                .help("Send")
        }
    }
}

/// A reply the user writes when none of the offered answers fits. The text stays when
/// `onSend` returns false; a send that fails later leaves it in the chat instead.
struct FreeReplyField: View {
    let placeholder: String
    let reply: ReplyDraft
    let onSend: (String) -> Bool

    var body: some View {
        MessageComposer(placeholder: placeholder, sendLabel: String(localized: "Send the reply to this bubble"), text: reply.$text, lines: 3...8,
                        id: reply.id, focus: reply.focus, hasShortcut: reply.focused, onSend: send)
    }

    private func send() {
        guard onSend(reply.text) else { return }
        reply.text = ""
        reply.focus.wrappedValue = .chat
    }
}

/// A reply field that shows as one line until it is wanted, for a suggestion that mostly gets a press.
struct FoldedReplyField: View {
    var label = String(localized: "Write another reply")
    let reply: ReplyDraft
    let onSend: (String) -> Bool
    @State private var opened = false

    var body: some View {
        if opened || reply.focused || !reply.text.isEmpty {
            FreeReplyField(placeholder: String(localized: "\(label) (goes to the agent)"), reply: reply, onSend: onSend)
        } else {
            Button {
                opened = true
                // Why not at once: the field is not there to take the cursor yet.
                DispatchQueue.main.async { reply.focus.wrappedValue = reply.id }
            } label: {
                Label("\(label)…", systemImage: "square.and.pencil")
            }
            .buttonStyle(QuietButtonStyle())
        }
    }
}

/// A button without a frame, in the color of faint text.
// Why not .borderless: its gray is hard to read on the bubbles.
struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(Color.faint).opacity(configuration.isPressed ? 0.5 : 1).contentShape(Rectangle())
    }
}

struct CloseQuestionButton: View {
    let action: () -> Void

    var body: some View {
        Button("Close without answering", action: action)
            .buttonStyle(QuietButtonStyle())
            .help("Nothing goes to the agent")
    }
}

/// The options under an agent's reply, sent as the user's answer when pressed. Once
/// answered, closed, a day old or passed by, one line says what happened. One that still waits
/// folds to a line too when a newer message has options. The line opens to the options: to
/// press while the question still takes an answer, else with the chosen one marked.
struct ChoiceButtons: View {
    let options: [String]
    let state: QuestionState
    let isLatest: Bool
    let isSuggestion: Bool
    let reply: ReplyDraft
    let onChoose: (String) -> Bool
    var onClose: () -> Void = {}
    /// The options came into view again under the line, and may be below the end of the window.
    var onExpand: () -> Void = {}
    @Environment(\.pickedIn) private var pickedIn
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch state {
            case .open:
                if !isLatest, isSuggestion {
                    outcome(String(localized: "Suggestion · \(options.count) options"), symbol: "lightbulb")
                } else if !isLatest {
                    outcome(String(localized: "Unanswered · \(options.count) options"), symbol: "questionmark.circle.fill", tint: Color(ChatPalette.link))
                }
            case .answered(let answer):
                outcome(answer, symbol: "checkmark.circle.fill", tint: Color(ChatPalette.link)).accessibilityLabel("Answered: \(answer)")
            case .closed:
                outcome(String(localized: "Closed without an answer"), symbol: "xmark.circle")
            case .expired:
                outcome(String(localized: "Closed after a day without an answer"), symbol: "clock")
            case .replaced:
                outcome(String(localized: "Replaced by another question"), symbol: "arrow.turn.down.right")
            case .withdrawn:
                outcome(String(localized: "Withdrawn by the agent"), symbol: "minus.circle")
            case .passed:
                outcome(String(localized: "Skipped without a choice"), symbol: "arrow.right.circle")
            }
            switch shown {
            case .answerable:
                answering
            case .readOnly:
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                        label(option, mark: chosen == option ? "checkmark.circle.fill" : nil)
                            .modifier(ChoiceChrome(emphasis: chosen == option ? .chosen : .faded))
                    }
                }
            case .folded:
                EmptyView()
            }
        }
        .onChange(of: pickedIn != nil, initial: true) { if pickedIn != nil { expanded = true } }
        .onChange(of: state) { _, new in
            // Why not at every change: a question opened to answer would close under the pointer
            // when the agent takes it back.
            if !new.takesAnswer || new == .open { expanded = false }
        }
        .padding(.top, state == .open && isLatest ? 10 : 4)
        .padding(.bottom, 2)
        // Why not leave it to the line above the options: the newest question has none.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(state == .open && !isSuggestion ? "Unanswered question" : "Options")
    }

    private var writing: Bool { state.takesAnswer && (reply.focused || !reply.text.isEmpty) }
    private var shown: QuestionState.Options { state.options(latest: isLatest, expanded: expanded, writing: writing) }

    @ViewBuilder private var answering: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                Button { _ = onChoose(option) } label: { label(option) }
                    .buttonStyle(ChoiceButtonStyle())
            }
        }
        FreeReplyField(placeholder: String(localized: "Write another answer (sent as the answer to this question)"), reply: reply, onSend: onChoose)
        CloseQuestionButton(action: onClose)
    }

    private var chosen: String? {
        if case .answered(let answer) = state { return answer }
        return nil
    }

    private func label(_ text: String, mark: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let mark { Image(systemName: mark).foregroundStyle(Color(ChatPalette.link)).accessibilityLabel("Chosen answer") }
            Text(text).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func outcome(_ text: String, symbol: String, tint: Color = .faint) -> some View {
        let line = HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
            Text(text).lineLimit(shown == .folded ? 1 : nil).multilineTextAlignment(.leading)
            if !writing {
                Image(systemName: shown == .folded ? "chevron.right" : "chevron.down").font(.subheadline).foregroundStyle(Color.faint)
                    .accessibilityHidden(true)
            }
        }
        if writing {
            line
        } else {
            Button {
                expanded.toggle()
                if expanded { onExpand() }
            } label: {
                line.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(shown != .folded ? "Options shown" : state.takesAnswer ? "Options hidden. You can still answer" : "Options hidden")
            .help(shown != .folded ? "Hide the options" : state.takesAnswer ? "Show the options. You can still answer" : "Show the options it had")
        }
    }
}

/// What the user answered to a suggestion.
struct AnsweredLine: View {
    let answer: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(ChatPalette.link)).accessibilityLabel("Answered")
            Text(answer).textSelection(.enabled)
        }
        .padding(.top, 4)
    }
}

/// The frame of an option: pressable, the chosen answer, or one not chosen.
struct ChoiceChrome: ViewModifier {
    enum Emphasis { case normal, pressed, chosen, faded }
    var emphasis: Emphasis = .normal

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(stroke, lineWidth: emphasis == .chosen ? 1 : 0.5))
            .contentShape(RoundedRectangle(cornerRadius: 7))
            .opacity(emphasis == .faded ? 0.6 : 1)
    }

    private var fill: Color {
        switch emphasis {
        case .pressed: Color.primary.opacity(0.14)
        case .chosen: Color(ChatPalette.link).opacity(0.12)
        default: Color.primary.opacity(0.05)
        }
    }

    private var stroke: Color { emphasis == .chosen ? Color(ChatPalette.link) : Color.primary.opacity(0.18) }
}

/// A bordered button that wraps a long option inside the bubble and stays as wide as a short one.
// Why not .bordered: macOS draws it on one line and cuts a long option off with "…".
struct ChoiceButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(ChoiceChrome(emphasis: configuration.isPressed ? .pressed : .normal))
    }
}

struct FindingBubble: View {
    let message: ChatMessage
    var finding: PatrolFinding? = nil
    let answer: String?
    let reply: ReplyDraft
    let onAnswer: (Bool) -> Void
    let onReply: (String) -> Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 6) {
                Label(finding?.heading ?? String(localized: "Patrol"), systemImage: icon)
                    .font(.subheadline.bold()).foregroundStyle(kindColor)
                MessageText(text: message.text)
                if let action = finding?.action { ActionLine(action: action).padding(.top, 6) }
                if let answer {
                    AnsweredLine(answer: Patrol.shown(answer: answer))
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        if finding?.isNotice != true {
                            HStack {
                                Button("Do it") { onAnswer(true) }.buttonStyle(AcceptButtonStyle())
                                    .accessibilityHint(finding?.action ?? "")
                                DeclineButton(finding: finding) { onAnswer(false) }
                            }
                        }
                        FoldedReplyField(label: finding?.isNotice == true ? String(localized: "Write a reply") : String(localized: "Write another reply"), reply: reply, onSend: onReply)
                    }
                    .marksAnswer()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .modifier(BubbleGround(fill: Color(ChatPalette.bubble), bar: kindColor))
            Spacer(minLength: 40)
        }
    }
}

/// What "Do it" does, right above the buttons.
struct ActionLine: View {
    let action: String

    var body: some View {
        (Text("Action: ").foregroundStyle(Color.faint) + Self.words(action).bold())
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The sentence, with what cannot be undone or leaves the machine marked by a sign and a color.
    static func words(_ action: String) -> Text {
        let (sentence, note) = Patrol.warning(in: action)
        guard let note else { return Text(sentence) }
        return Text(sentence) + Text(" \(Image(systemName: "exclamationmark.triangle.fill")) \(Patrol.shown(note: note))").foregroundStyle(Color(ChatPalette.warning))
    }
}

// Why not .borderedProminent: it turns gray while another app is in front, which is when a suggestion mostly comes.
struct AcceptButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.bold().foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 3)
            // Why darker than the accent color: white on it is hard to read at this size.
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor)
                .overlay(RoundedRectangle(cornerRadius: 6).fill(.black.opacity(configuration.isPressed ? 0.35 : 0.15))))
            .contentShape(RoundedRectangle(cornerRadius: 6))
    }
}

/// "Not now". Beside a line that says what "Do it" does, it says what it does too.
struct DeclineButton: View {
    let finding: PatrolFinding?
    let action: () -> Void

    var body: some View {
        Button(finding?.action == nil ? "Not now" : "Not now (does nothing)", action: action)
            .help("Nothing is done. Only your reply is recorded")
    }
}

extension FindingBubble {
    var kindColor: Color { Color(ChatPalette.kind(of: finding)) }

    var icon: String {
        guard let finding else { return "binoculars" }
        if finding.isWatch { return "eye" }
        if finding.title != nil { return "clock" }
        return finding.kind == .improve ? "wand.and.stars" : "binoculars"
    }
}

struct BriefingBubble: View {
    let message: ChatMessage
    let recommended: [String]
    let answer: String?
    let reply: ReplyDraft
    let onEnable: ([String]) -> Void
    let onReply: (String) -> Bool
    @State private var chosen: Set<String> = []
    @State private var touched = false

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 6) {
                Label("Nice to meet you", systemImage: "hand.wave").font(.subheadline.bold()).foregroundStyle(Color(ChatPalette.routine))
                MessageText(text: message.text)
                if let answer {
                    AnsweredLine(answer: Patrol.shown(answer: answer))
                } else {
                    ForEach(RoutineCatalog.all) { r in
                        Toggle(isOn: Binding(get: { selection.contains(r.id) }, set: { on in
                            touched = true
                            chosen = selection
                            if on { chosen.insert(r.id) } else { chosen.remove(r.id) }
                        })) {
                            (recommended.contains(r.id) ? Text("\(Text(r.name)) (recommended)") : Text(r.name)).font(.callout)
                        }
                        .toggleStyle(.checkbox)
                        .help(Text(r.about))
                    }
                    HStack {
                        Button("Turn on the chosen ones") { onEnable(RoutineCatalog.all.map(\.id).filter(selection.contains)) }
                            .buttonStyle(.borderedProminent)
                            .disabled(selection.isEmpty)
                        Button("Not now") { onEnable([]) }
                    }
                    .marksAnswer()
                    FoldedReplyField(reply: reply, onSend: onReply)
                    Text("You can turn them on and off later in Settings").font(.subheadline).foregroundStyle(Color.faint)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .modifier(BubbleGround(fill: Color(ChatPalette.bubble), bar: Color(ChatPalette.routine)))
            Spacer(minLength: 40)
        }
    }

    private var selection: Set<String> { touched ? chosen : Set(recommended) }
}

struct SelfImproveRow: View {
    @ObservedObject var session: AgentSession

    var body: some View {
        let settings = session.config.heartbeat.selfImprove
        let status = SelfImproveStatus.load(home: session.home, settings: settings)
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Toggle(isOn: Binding(get: { settings.enabled }, set: { session.setSelfImprove($0) })) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Self-improvement (suggestions only)")
                        Text("\(settings.schedule) — Looks back at how Kazami worked and suggests up to 3 things to fix. Changes nothing itself")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if settings.enabled, status.stopped == nil {
                    Button("Run now") { session.requestPatrol?(.selfImprove) }.controlSize(.small)
                }
            }
            if settings.enabled, let why = status.stopped {
                Text("Stopped: \(why)").font(.caption).foregroundStyle(.red)
            } else if settings.enabled, let last = status.lastRun {
                Text("Last run: \(last.formatted(date: .numeric, time: .shortened))").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct RoutineSettings: View {
    @ObservedObject var session: AgentSession

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Routines").font(.headline)
            ForEach(RoutineCatalog.all.filter { !$0.builtIn }) { r in
                HStack {
                    Toggle(isOn: Binding(get: { session.routineStore.isEnabled(r.id) }, set: { session.setRoutine(r.id, enabled: $0) })) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(r.name)
                            Text("\(routine(r.id)?.schedule ?? r.schedule) — \(Text(r.about))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if let routine = routine(r.id), routine.enabled {
                        Button("Run now") { session.requestPatrol?(.routine(routine)) }
                            .controlSize(.small)
                    }
                }
            }
            if let error = session.routineError {
                Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            if let builtIn = RoutineCatalog.template(RoutineCatalog.waitingReminderID) {
                Text("\(Text(builtIn.name)): the waiting patrol does this (heartbeat.enabled in kazami.json)").font(.caption).foregroundStyle(.secondary)
            }
            Text("They are defined in \((session.home.url.appendingPathComponent("routines").path as NSString).abbreviatingWithTildeInPath)/, where you can change the time (schedule) and the steps").font(.caption2).foregroundStyle(.secondary)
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
                Text("Patrol journal").font(.title3.bold())
                Spacer()
                Picker("", selection: $selected) {
                    ForEach(files, id: \.self) { Text($0.deletingPathExtension().lastPathComponent).tag(Optional($0)) }
                }
                .frame(width: 160)
                Button("Open in Finder") { NSWorkspace.shared.open(home.url.appendingPathComponent("journal")) }
            }
            ScrollView {
                Text(selected.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? String(localized: "No entries yet"))
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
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
