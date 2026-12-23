import SwiftUI
import KazamiCore

/// The header's button that counts what waits for an answer and lists it.
// Why a view of its own: what is typed in the chat would otherwise count it again on every key.
struct UnansweredButton: View {
    @ObservedObject var session: AgentSession
    /// Messages with a reply being written.
    let drafts: Set<String>
    let onPick: (String) -> Void
    @State private var showing = false

    var body: some View {
        let unanswered = session.unanswered
        if unanswered.count > 0 {
            Button { showing = true } label: { Label("未返信 \(unanswered.count)", systemImage: "tray.full").labelStyle(.titleAndIcon) }
                .help("答えを待っている問いと提案の一覧")
                .popover(isPresented: $showing, arrowEdge: .bottom) {
                    UnansweredList(session: session, unanswered: unanswered, drafts: drafts, onPick: onPick)
                }
        }
    }
}

struct UnansweredList: View {
    @ObservedObject var session: AgentSession
    let unanswered: Unanswered
    let drafts: Set<String>
    let onPick: (String) -> Void
    @State private var picked: String?
    /// The questions to close once the user confirms it.
    @State private var closing: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Why not a ScrollView alone: in a popover it takes all the height it may have.
            ViewThatFits(in: .vertical) {
                items
                ScrollView { items }
            }
            footer
        }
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
                        }
                        CloseQuestionButton { session.closeQuestions([item.id]) }
                    }
                }
            }
            if !unanswered.suggestions.isEmpty {
                if !unanswered.questions.isEmpty { Divider().padding(.vertical, 4) }
                heading("見回りの提案 \(unanswered.suggestions.count)")
                ForEach(unanswered.suggestions) { item in
                    row(item) {
                        // The briefing asks which routines to turn on, which its bubble shows.
                        if session.finding(of: item.message)?.isBriefing != true {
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

    private func row(_ item: Unanswered.Item, @ViewBuilder answers: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                picked = item.id
                closing = []
                onPick(item.id)
            } label: {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.line).lineLimit(3).multilineTextAlignment(.leading)
                    Spacer()
                    if let at = item.message.timestamp { Text(Self.time(at)).font(.subheadline).foregroundStyle(.secondary) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("押すと会話のその場所へ移り、ここで答えられます")
            if picked == item.id { answers() }
        }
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
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = Calendar.current.isDateInToday(date) ? "H:mm" : "M/d H:mm"
        return f.string(from: date)
    }
}
