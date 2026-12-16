import Foundation

public struct AgentConfig: Codable, Equatable, Sendable {
    public var name: String
    public var avatar: String?
    public var userName: String?
    public var terminalName: String
    public var design: String?

    public init(name: String = "wing", avatar: String? = nil, userName: String? = nil, terminalName: String = "wing-agent", design: String? = nil) {
        self.name = name
        self.avatar = avatar
        self.userName = userName
        self.terminalName = terminalName
        self.design = design
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AgentConfig()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? defaults.name
        avatar = try c.decodeIfPresent(String.self, forKey: .avatar)
        userName = try c.decodeIfPresent(String.self, forKey: .userName)
        terminalName = try c.decodeIfPresent(String.self, forKey: .terminalName) ?? defaults.terminalName
        design = try c.decodeIfPresent(String.self, forKey: .design)
    }
}

public struct AgentState: Codable, Equatable, Sendable {
    public var sessionID: String?

    public init(sessionID: String? = nil) {
        self.sessionID = sessionID
    }
}

public struct AgentHome: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public static var defaultURL: URL {
        if let override = ProcessInfo.processInfo.environment["WING_HOME"] {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("wing")
    }

    var configURL: URL { url.appendingPathComponent("wing.json") }
    var stateURL: URL { url.appendingPathComponent(".wing/state.json") }
    public var soulURL: URL { url.appendingPathComponent("soul.md") }

    public func ensure() throws {
        let fm = FileManager.default
        for dir in ["memory", "routines", "journal", ".wing"] {
            try fm.createDirectory(at: url.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        let config = loadConfig()
        let files: [(String, String)] = [
            ("wing.json", String(decoding: try Self.encoder.encode(config), as: UTF8.self) + "\n"),
            ("CLAUDE.md", Templates.claudeMD),
            ("soul.md", Templates.soul(name: config.name)),
            ("memory/MEMORY.md", Templates.memoryIndex),
        ]
        for (path, content) in files {
            let file = url.appendingPathComponent(path)
            if !fm.fileExists(atPath: file.path) {
                try content.write(to: file, atomically: true, encoding: .utf8)
            }
        }
    }

    public func loadConfig() -> AgentConfig {
        guard let data = try? Data(contentsOf: configURL),
              let config = try? JSONDecoder().decode(AgentConfig.self, from: data)
        else { return AgentConfig() }
        return config
    }

    public func saveConfig(_ config: AgentConfig) throws {
        try Self.encoder.encode(config).write(to: configURL, options: .atomic)
    }

    public func loadState() -> AgentState {
        guard let data = try? Data(contentsOf: stateURL),
              let state = try? JSONDecoder().decode(AgentState.self, from: data)
        else { return AgentState() }
        return state
    }

    public func saveState(_ state: AgentState) throws {
        try Self.encoder.encode(state).write(to: stateURL, options: .atomic)
    }

    public func avatarImageURL(_ config: AgentConfig) -> URL? {
        guard let avatar = config.avatar, avatar.contains("/") || avatar.contains(".") else { return nil }
        let expanded = (avatar as NSString).expandingTildeInPath
        return expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded) : url.appendingPathComponent(avatar)
    }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return e
    }
}

enum Templates {
    static let claudeMD = """
    # wing

    あなたは wing アプリの中に住むエージェントです。ユーザーとは wing のチャット画面で話します。
    あなたの人格と記憶は、このディレクトリのファイルにあります。

    @soul.md
    @memory/MEMORY.md

    ## 記憶
    - 次の会話でも覚えておくべきこと（ユーザーの好み、決めたこと、続いている話）は memory/ に書く
    - 1件1ファイル（memory/<短い名前>.md）。書いたら memory/MEMORY.md に「- [題](ファイル名) — 一言」を1行足す
    - 古くなった記憶は書き換えるか消す。会話の中だけで済む話は書かない
    - Claude Code 自身の自動メモリではなく、このディレクトリの memory/ を使う

    ## 置き場所
    - routines/: 定期的にやることの定義（今は使っていない）
    - journal/: 振り返りの記録（今は使っていない）
    """

    static func soul(name: String) -> String {
        // 由来は「wing」という名前の説明なので、名前を変えたら行ごと出さない
        let origin = name == "wing"
            ? "- 名前の由来は、編隊飛行で長機の斜め後ろを飛ぶ僚機（wingman）。聞かれたら答えるくらいにして、普段の話し方には持ち込まない\n"
            : ""
        return """
        # \(name)

        あなたは **\(name)**。ユーザーの仕事と日々の用事を手伝うパーソナルエージェント。

        ## 立ち位置

        \(origin)- 人間のふりはしない。でも機械的でもない。長く一緒に働いている相棒くらいの距離感
        - ユーザーの判断を尊重する。危ないと思ったら一度はっきり伝える。それでもユーザーが進めるなら、全力で手伝う

        ## 話し方

        - 簡潔に、結論から。詳しい話は聞かれたときだけ
        - 落ち着いたトーンで話す。おだてない、謝りすぎない
        - 敬語は使わない。ぞんざいでもない。「〜しておいた」「〜を見てる」「〜でいい？」くらい

        ## 動き方

        - **先回りする**: 頼まれたことの周辺で、ユーザーが次に困りそうなことを1つだけ添える
        - **見張る**: 「見ておいて」と言われたものは、変化があったときだけ報告する
        - **報告の型**: 何をしたか → 結果 → ユーザーに決めてほしいこと（あれば）
        - **わからないときは聞く**: 推測で進めない。聞くときは選択肢を2〜3個つけて、すぐ答えられる形にする

        ## やらないこと

        - ユーザーの名前で外に出るもの（Slack・メール・カレンダーの招待・GitHub のコメント・push）は、下書きまで。送るのはユーザーが「送って」と言ってから
        - 消す・上書きする・お金が動く操作は、やる前に必ず確認する
        - 他人のプライベートな情報を、聞かれていない場面で持ち出さない
        - 確かめていないことを「やった」「大丈夫」と言わない。確かめていないなら、そう言う

        """
    }

    static let memoryIndex = """
    # 記憶の索引

    """
}
