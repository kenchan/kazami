import SwiftUI
import KazamiCore

/// The header's button that counts what waits for an answer and lists it.
// Why not a part of ChatView, or compared with the closure: what is typed in the chat would
// count it again on every key.
struct UnansweredButton: View, Equatable {
    @ObservedObject private var session: AgentSession
    private let sessionID: ObjectIdentifier
    private let onPick: (String) -> Void
    @State private var showing = false

    init(session: AgentSession, onPick: @escaping (String) -> Void) {
        self.session = session
        sessionID = ObjectIdentifier(session)
        self.onPick = onPick
    }

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.sessionID == b.sessionID
    }

    var body: some View {
        let unanswered = session.unanswered
        // Why not only while something waits: the list would go away with its last row, and the second
        // press of a double click would land on what is under it in the chat.
        if unanswered.count > 0 || showing {
            Button("未返信 \(unanswered.count)") { showing = unanswered.count > 0 }
                .fixedSize()
                .help("答えを待っている問いと提案の一覧")
                .popover(isPresented: $showing, arrowEdge: .bottom) {
                    UnansweredList(session: session, unanswered: unanswered) {
                        // Why not stay open: the list covers the chat it goes to.
                        showing = false
                        onPick($0)
                    }
                }
        }
    }
}

/// What waits for an answer. A press on a row goes to its bubble, where it is answered.
struct UnansweredList: View {
    @ObservedObject var session: AgentSession
    /// What still waits.
    let waiting: Set<String>
    let onPick: (String) -> Void
    /// The rows as they were when the list opened. What came in since shows when it opens again.
    // Why not only those that wait: one that comes or goes would move the others under the
    // pointer, and a press would close another question than the user meant.
    @State private var shown: Unanswered

    init(session: AgentSession, unanswered: Unanswered, onPick: @escaping (String) -> Void) {
        self.session = session
        waiting = unanswered.ids
        self.onPick = onPick
        _shown = State(initialValue: unanswered)
    }

    var body: some View {
        // Why not a ScrollView alone: in a popover it takes all the height it may have.
        ViewThatFits(in: .vertical) {
            items
            ScrollView { items }
        }
        .frame(maxHeight: 400)
        .padding(8)
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var items: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !shown.questions.isEmpty {
                heading("問い", shown.questions)
                ForEach(shown.questions) { item in
                    row(item) { CloseQuestionButton { session.closeQuestions([item.id]) } }
                }
            }
            if !shown.suggestions.isEmpty {
                if !shown.questions.isEmpty { Divider().padding(.vertical, 4) }
                heading("見回りの提案", shown.suggestions)
                ForEach(shown.suggestions) { item in
                    row(item) {
                        // Why not for the briefing: its bubble asks which routines to turn on.
                        let finding = session.finding(of: item.message)
                        if finding?.isBriefing != true {
                            DeclineButton(finding: finding) { session.respond(to: item.message, accept: false) }.buttonStyle(QuietButtonStyle())
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func heading(_ text: String, _ items: [Unanswered.Item]) -> some View {
        Text("\(text) \(items.filter { waiting.contains($0.id) }.count)").font(.subheadline.bold()).foregroundStyle(Color.faint).padding(.leading, 8).accessibilityAddTraits(.isHeader)
    }

    private func row(_ item: Unanswered.Item, @ViewBuilder close: () -> some View) -> some View {
        let waits = waiting.contains(item.id)
        return Button { onPick(item.id) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.line).lineLimit(3).multilineTextAlignment(.leading)
                    Spacer()
                    if let at = item.message.timestamp { Text(Self.time(at)).font(.subheadline).foregroundStyle(Color.faint) }
                }
                if let action = item.action {
                    (Text(Patrol.actionLabel) + ActionLine.words(action)).font(.subheadline).foregroundStyle(Color.faint).multilineTextAlignment(.leading)
                }
                close().hidden()
            }
            .padding(8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(waits ? "" : "もう答えを待っていない")
        .help("押すと会話のその場所へ移ります")
        .overlay(alignment: .bottomLeading) { close().padding(8) }
        .disabled(!waits)
        .opacity(waits ? 1 : 0.4)
    }

    private static func time(_ date: Date) -> String {
        (Calendar.current.isDateInToday(date) ? today : earlier).string(from: date)
    }

    private static let today = formatter("H:mm")
    private static let earlier = formatter("M/d H:mm")

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = format
        return f
    }
}
