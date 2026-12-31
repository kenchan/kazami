/// What Kazami sends the agent once the first briefing is answered, so that it offers the watches.
// Why not ask in the briefing's own bubble: it already asks which routines to turn on.
public enum WatchOffer {
    static let marker = "[kazami 見張りの案内]"
    static var note: String { String(localized: "Asked the agent to offer watches") }

    public static func prompt(user: String = AgentConfig.defaultCallName) -> String {
        "\(marker) \(user)が初回のブリーフィングに答えた。WATCHES.md の「はじめての案内」のとおりに、見張りを勧める返事を1つ返して。\(user)の答えが来るまで、何も作らず、動かさない。"
    }

    public static func isPrompt(_ text: String) -> Bool {
        text.hasPrefix(marker)
    }
}
