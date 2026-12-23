import SwiftUI
import KazamiCore

/// The header's button that counts what waits for an answer and lists it.
// Why not a part of ChatView, or compared with the closure: what is typed in the chat would
// count it again on every key.
struct UnansweredButton: View, Equatable {
    @ObservedObject private var session: AgentSession
    private let sessionID: ObjectIdentifier
    /// Messages with a reply being written.
    private let drafts: Set<String>
    private let onPick: (String) -> Void
    @State private var showing = false

    init(session: AgentSession, drafts: Set<String>, onPick: @escaping (String) -> Void) {
        self.session = session
        sessionID = ObjectIdentifier(session)
        self.drafts = drafts
        self.onPick = onPick
    }

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.sessionID == b.sessionID && a.drafts == b.drafts
    }

    var body: some View {
        let unanswered = session.unanswered
        // Why not leave `showing` to the popover: it goes away with the button, and could open
        // by itself with the next question.
        Group {
            if unanswered.count > 0 {
                Button("未返信 \(unanswered.count)") { showing = true }
                    .fixedSize()
                    .help("答えを待っている問いと提案の一覧")
                    .popover(isPresented: $showing, arrowEdge: .bottom) {
                        UnansweredList(session: session, unanswered: unanswered, drafts: drafts, onPick: onPick)
                    }
            }
        }
        .onChange(of: unanswered.count == 0) { showing = false }
    }
}

struct UnansweredList: View {
    @ObservedObject var session: AgentSession
    let all: Unanswered
    let drafts: Set<String>
    let onPick: (String) -> Void
    // Why not show what comes in while the list is open: the rows would move under the pointer,
    // and a press would send another answer than the user meant.
    @State private var known: Set<String>
    @State private var picked: String?
    /// The questions to close once the user confirms it.
    @State private var closing: [String] = []

    private var unanswered: Unanswered { all.only(known) }

    init(session: AgentSession, unanswered: Unanswered, drafts: Set<String>, onPick: @escaping (String) -> Void) {
        self.session = session
        all = unanswered
        self.drafts = drafts
        self.onPick = onPick
        _known = State(initialValue: unanswered.ids)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Why not a ScrollView alone: in a popover it takes all the height it may have.
            ViewThatFits(in: .vertical) {
                items
                ScrollViewReader { proxy in
                    ScrollView { items }
                        .onAppear { if let picked { proxy.scrollTo(picked, anchor: .top) } }
                        .onChange(of: picked) { if let picked { proxy.scrollTo(picked, anchor: .top) } }
                }
            }
            footer
            let added = all.count - unanswered.count
            if added > 0 {
                Divider().padding(.vertical, 4)
                Button("新しい \(added)件を出す") { known = all.ids }.buttonStyle(.borderless).padding(.horizontal, 8)
            }
        }
        .onChange(of: all.ids) { if known.isDisjoint(with: all.ids) { known = all.ids } }
        .padding(8)
        .frame(width: 340)
        .frame(maxHeight: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var items: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !unanswered.questions.isEmpty {
                heading("問い \(unanswered.questions.count)")
                ForEach(unanswered.questions) { item in
                    row(item) {
                        ForEach(Array(item.options.enumerated()), id: \.offset) { _, option in
                            Button { _ = session.choose(option, for: item.message) } label: {
                                Text(option).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            }
                            .buttonStyle(ChoiceButtonStyle())
                            .disabled(session.address == nil)
                        }
                        CloseQuestionButton { session.closeQuestions([item.id]) }
                    }
                }
            }
            if !unanswered.suggestions.isEmpty {
                if !unanswered.questions.isEmpty { Divider().padding(.vertical, 4) }
                heading("見回りの提案 \(unanswered.suggestions.count)")
                ForEach(unanswered.suggestions) { item in
                    // Why not answer the briefing here: it asks which routines to turn on, and its
                    // bubble has those.
                    let isBriefing = session.finding(of: item.message)?.isBriefing == true
                    row(item, answerable: !isBriefing) {
                        if !isBriefing {
                            HStack {
                                Button("やって") { session.respond(to: item.message, accept: true) }
                                Button("今はいい") { session.respond(to: item.message, accept: false) }
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.subheadline.bold()).foregroundStyle(.secondary).padding(.leading, 8).accessibilityAddTraits(.isHeader)
    }

    private func row(_ item: Unanswered.Item, answerable: Bool = true, @ViewBuilder answers: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                picked = item.id
                closing = []
                onPick(item.id)
            } label: {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.line).lineLimit(picked == item.id ? nil : 3).multilineTextAlignment(.leading)
                    Spacer()
                    if let at = item.message.timestamp { Text(Self.time(at)).font(.subheadline).foregroundStyle(.secondary) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(picked == item.id ? .isSelected : [])
            .help(answerable ? "押すと会話のその場所へ移り、ここで答えられます" : "押すと会話のその場所へ移ります")
            if picked == item.id {
                if let body = item.body { MessageText(text: body) }
                answers()
            }
        }
        .id(item.id)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(picked == item.id ? 0.05 : 0)))
    }

    @ViewBuilder private var footer: some View {
        let older = picked.map { unanswered.questions(before: $0, keeping: drafts).map(\.id) } ?? []
        if !closing.isEmpty {
            Divider().padding(.vertical, 4)
            HStack {
                Text("\(closing.count)件を答えずに閉じます")
                Spacer()
                Button("やめる") { closing = [] }
                Button("閉じる") {
                    session.closeQuestions(closing)
                    closing = []
                }
            }
            .padding(.horizontal, 8)
        } else if !older.isEmpty {
            Divider().padding(.vertical, 4)
            Button("これより前の問い \(older.count)件をまとめて閉じる…") { closing = older }
                .buttonStyle(.borderless)
                .help("選んだ問いより前の問いを、答えずに閉じます。見回りの提案と、返事を書きかけの問いは残ります")
                .padding(.horizontal, 8)
        }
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
