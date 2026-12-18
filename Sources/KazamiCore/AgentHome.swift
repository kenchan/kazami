import Foundation

public struct AgentConfig: Codable, Equatable, Sendable {
    public var name: String
    public var avatar: String?
    public var userName: String?

    public static let defaultName = "カザミ"
    public static let defaultCallName = "ユーザー"

    /// What the agents call the user: userName, or "ユーザー" when it is not set.
    public var callName: String {
        let name = userName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? Self.defaultCallName : name
    }
    public var terminalName: String
    public var design: String?
    public var heartbeat: HeartbeatSettings
    public var voice: VoiceSettings
    public var agentCommand: [String]
    /// When the first briefing was shown; absent means Kazami still owes the lead one.
    public var briefedAt: Date?

    public init(name: String = AgentConfig.defaultName, avatar: String? = nil, userName: String? = nil, terminalName: String = "kazami-agent", design: String? = nil,
                heartbeat: HeartbeatSettings = HeartbeatSettings(), voice: VoiceSettings = VoiceSettings(),
                agentCommand: [String] = ["claude"]) {
        self.agentCommand = agentCommand
        self.heartbeat = heartbeat
        self.voice = voice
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
        heartbeat = try c.decodeIfPresent(HeartbeatSettings.self, forKey: .heartbeat) ?? defaults.heartbeat
        voice = try c.decodeIfPresent(VoiceSettings.self, forKey: .voice) ?? defaults.voice
        let command = try c.decodeIfPresent([String].self, forKey: .agentCommand) ?? []
        agentCommand = command.isEmpty ? defaults.agentCommand : command
        briefedAt = try c.decodeIfPresent(Date.self, forKey: .briefedAt)
    }
}

public struct AgentState: Codable, Equatable, Sendable {
    public var sessionID: String?
    public var lastHeartbeat: Date?
    public var lastImprove: Date?
    public var improveRuns: [Date]?
    public var catalog: [String]?
    public var routineRuns: [String: Date]?
    /// The Herdr space the agent was last shown in; set once "端末で開く" put it there.
    public var herdrSpace: String?

    public init(sessionID: String? = nil, lastHeartbeat: Date? = nil, lastImprove: Date? = nil) {
        self.lastImprove = lastImprove
        self.sessionID = sessionID
        self.lastHeartbeat = lastHeartbeat
    }

    /// Records the space a live agent is shown in, so an agent started again can be shown there too.
    public mutating func remember(herdrLabels labels: [String: String]?) -> Bool {
        guard let space = labels?["herdr.space"], space != herdrSpace else { return false }
        herdrSpace = space
        return true
    }
}

public struct AgentHome: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public static var defaultURL: URL {
        defaultURL(environment: ProcessInfo.processInfo.environment, home: FileManager.default.homeDirectoryForCurrentUser)
    }

    /// ~/kazami, or a home made before the app was renamed (~/wing, WING_HOME) while no
    /// ~/kazami exists.
    static func defaultURL(environment: [String: String], home: URL, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL {
        for key in ["KAZAMI_HOME", "WING_HOME"] {
            if let override = environment[key] { return URL(fileURLWithPath: (override as NSString).expandingTildeInPath) }
        }
        let kazami = home.appendingPathComponent("kazami")
        let legacy = home.appendingPathComponent("wing")
        return !exists(kazami.path) && exists(legacy.path) ? legacy : kazami
    }

    var configURL: URL { url.appendingPathComponent("kazami.json") }
    var userURL: URL { url.appendingPathComponent(".kazami/user.md") }
    var stateURL: URL { url.appendingPathComponent(".kazami/state.json") }
    public var soulURL: URL { url.appendingPathComponent("soul.md") }

    public func ensure() throws {
        let fm = FileManager.default
        try migrateLegacyNames()
        for dir in ["memory", "routines", "journal", ".kazami"] {
            try fm.createDirectory(at: url.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        let config = loadConfig()
        let files: [(String, String)] = [
            ("kazami.json", String(decoding: try Self.encoder.encode(config), as: UTF8.self) + "\n"),
            ("CLAUDE.md", Templates.claudeMD),
            ("soul.md", Templates.soul(name: config.name)),
            ("memory/MEMORY.md", Templates.memoryIndex),
            ("PATROL-ACTIONS.md", Templates.patrolActions),
            ("PATROL-IMPROVE.md", Templates.patrolImprove),
        ]
        for (path, content) in files {
            let file = url.appendingPathComponent(path)
            if !fm.fileExists(atPath: file.path) {
                try content.write(to: file, atomically: true, encoding: .utf8)
            }
        }
        try installSessionHook()
        try installHerdrCoreSkill()
        try writeUserFile(config)
        let claudeMD = url.appendingPathComponent("CLAUDE.md")
        var current = (try? String(contentsOf: claudeMD, encoding: .utf8)) ?? ""
        var changed = false
        if let legacy = current.range(of: Templates.legacyUserImport) {
            current.replaceSubrange(legacy, with: Templates.userImport)
            changed = true
        }
        if !current.contains(Templates.userImport), let soul = current.range(of: "@soul.md\n") {
            current.insert(contentsOf: Templates.userImport + "\n", at: soul.upperBound)
            changed = true
        }
        if let old = current.range(of: "- routines/: 定期的にやることの定義（今は使っていない）") {
            current.replaceSubrange(old, with: "- routines/: ルーチンの定義（Kazami アプリが時刻になると別のエージェントで実行する。有効・無効はアプリの設定画面か enabled 行で切り替える）")
            changed = true
        }
        if Templates.legacyHeartbeatMarkers.contains(where: current.contains), let start = current.range(of: Templates.heartbeatRulesHeading) {
            let rest = current[start.upperBound...]
            let end = rest.range(of: "\n## ")?.lowerBound ?? current.endIndex
            current.replaceSubrange(start.lowerBound..<end, with: Templates.heartbeatRules + "\n")
            changed = true
        }
        let missing = [(Templates.skillRulesHeading, Templates.skillRules), (Templates.heartbeatRulesHeading, Templates.heartbeatRules)]
            .filter { !current.contains($0.0) }
        for (_, section) in missing {
            current += (current.hasSuffix("\n") ? "\n" : "\n\n") + section + "\n"
            changed = true
        }
        guard changed else { return }
        try current.write(to: claudeMD, atomically: true, encoding: .utf8)
    }

    /// Renames wing.json and .wing/ from before the app was renamed. A symlink left in
    /// their place (during a migration) means it was already done.
    func migrateLegacyNames() throws {
        let fm = FileManager.default
        for (old, new) in [("wing.json", "kazami.json"), (".wing", ".kazami")] {
            let from = url.appendingPathComponent(old), to = url.appendingPathComponent(new)
            let isLink = (try? fm.destinationOfSymbolicLink(atPath: from.path)) != nil
            if !isLink, fm.fileExists(atPath: from.path), !fm.fileExists(atPath: to.path) {
                try fm.moveItem(at: from, to: to)
            }
        }
    }

    public func loadConfig() -> AgentConfig {
        guard let data = (try? Data(contentsOf: configURL)) ?? (try? Data(contentsOf: url.appendingPathComponent("wing.json"))),
              let config = try? JSONDecoder().decode(AgentConfig.self, from: data)
        else { return AgentConfig() }
        return config
    }

    public func saveConfig(_ config: AgentConfig) throws {
        try Self.encoder.encode(config).write(to: configURL, options: .atomic)
        try writeUserFile(config)
    }

    // Why not have the agents read kazami.json: CLAUDE.md can import a file, and a line
    // with only the name keeps the voice settings and the rest of the config out of
    // every session's context.
    func writeUserFile(_ config: AgentConfig) throws {
        try FileManager.default.createDirectory(at: userURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Templates.userFile(callName: config.callName).write(to: userURL, atomically: true, encoding: .utf8)
    }

    var sessionsURL: URL { url.appendingPathComponent(".kazami/sessions") }

    func sessionFileURL(terminal: String) -> URL {
        sessionsURL.appendingPathComponent("\(terminal).json")
    }
    var claudeSettingsURL: URL { url.appendingPathComponent(".claude/settings.json") }

    /// What the SessionStart hook last recorded for the claude running in that hc terminal.
    public func loadHookSession(terminal: String) -> HookSession? {
        guard let data = try? Data(contentsOf: sessionFileURL(terminal: terminal)) else { return nil }
        return try? JSONDecoder().decode(HookSession.self, from: data)
    }

    public func hookSessions() -> [HookSession] {
        let files = (try? FileManager.default.contentsOfDirectory(at: sessionsURL, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { (try? Data(contentsOf: $0)).flatMap { try? JSONDecoder().decode(HookSession.self, from: $0) } }
    }

    var herdrCoreSkillURL: URL { url.appendingPathComponent(".claude/skills/herdr-core/SKILL.md") }

    /// Gives the agent and the agents started in its home the herdr-core skill, even when the user has none.
    // Why a pointer to `hc --skill` and not the manual itself: neither hc nor herdr-app
    // installs skills, and the manual they print follows each update while a copy goes stale.
    func installHerdrCoreSkill() throws {
        let current = try? String(contentsOf: herdrCoreSkillURL, encoding: .utf8)
        guard current != Templates.herdrCoreSkill else { return }
        try FileManager.default.createDirectory(at: herdrCoreSkillURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Templates.herdrCoreSkill.write(to: herdrCoreSkillURL, atomically: true, encoding: .utf8)
    }

    func installSessionHook() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: claudeSettingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        var settings: [String: Any] = [:]
        if let data = try? Data(contentsOf: claudeSettingsURL) {
            guard let parsed = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                throw HomeError.unreadableSettings(claudeSettingsURL.path)
            }
            settings = parsed
        }
        var hooks = settings["hooks"] as? [String: Any] ?? [:]
        let original = hooks["SessionStart"] as? [[String: Any]] ?? []
        let ours: ([String: Any]) -> Bool = { hook in
            [Templates.sessionHookMarker, Templates.legacySessionHookMarker].contains { (hook["command"] as? String)?.contains($0) == true }
        }
        let current = original.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }.filter(ours).compactMap { $0["command"] as? String }
        guard current != [Templates.sessionHookCommand] else { return }
        var sessionStart = original.compactMap { group -> [String: Any]? in
            guard let inner = group["hooks"] as? [[String: Any]], inner.contains(where: ours) else { return group }
            let kept = inner.filter { !ours($0) }
            guard !kept.isEmpty else { return nil }
            var g = group
            g["hooks"] = kept
            return g
        }
        sessionStart.append(["hooks": [["type": "command", "command": Templates.sessionHookCommand]]])
        hooks["SessionStart"] = sessionStart
        settings["hooks"] = hooks
        let data = try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try (data + Data("\n".utf8)).write(to: claudeSettingsURL, options: .atomic)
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

public struct HookSession: Decodable, Equatable, Sendable {
    public let sessionID: String
    public let transcriptPath: String
    public let source: String?

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case transcriptPath = "transcript_path"
        case source
    }
}

public enum HomeError: LocalizedError, Equatable {
    case unreadableSettings(String)

    public var errorDescription: String? {
        switch self {
        case .unreadableSettings(let path): "\(path) を JSON として読めないため、会話を特定する hook を足せません"
        }
    }
}

enum Templates {
    static let sessionHookMarker = "kazami-session-hook"
    static let legacySessionHookMarker = "wing-session-hook"

    // Why not write .kazami/state.json directly: Kazami rewrites that file (lastHeartbeat),
    // and merging JSON from a shell hook would need jq or python, which may be absent.
    // Why not one file for the home: a child agent started in this folder runs the same
    // hook, so each hc terminal gets its own file and Kazami reads only its agent's.
    static let sessionHookCommand = #"[ -n "$HC_TERMINAL_ID" ] || exit 0; d="$CLAUDE_PROJECT_DIR/.kazami/sessions" && mkdir -p "$d" && f="$d/$HC_TERMINAL_ID.json" && cat > "$f.tmp" && mv "$f.tmp" "$f" # kazami-session-hook"#

    static let claudeMD = """
    # Kazami

    あなたは Kazami アプリの中に住むエージェントです。ユーザーとは Kazami のチャット画面で話します。
    あなたの人格と記憶は、このディレクトリのファイルにあります。
    URL やファイルのパスは省略せず完全な形（https://… や ~/…・/… で始まる形）で書く。アプリがクリックで開けるリンクにする。

    @soul.md
    \(userImport)
    @memory/MEMORY.md

    ## 記憶
    - 次の会話でも覚えておくべきこと（ユーザーの好み、決めたこと、続いている話）は memory/ に書く
    - 1件1ファイル（memory/<短い名前>.md）。書いたら memory/MEMORY.md に「- [題](ファイル名) — 一言」を1行足す
    - 古くなった記憶は書き換えるか消す。会話の中だけで済む話は書かない
    - Claude Code 自身の自動メモリではなく、このディレクトリの memory/ を使う

    \(skillRules)

    ## 置き場所
    - routines/: ルーチンの定義（Kazami アプリが時刻になると別のエージェントで実行する。有効・無効はアプリの設定画面か enabled 行で切り替える）
    - journal/: 見回りの記録（日付ごとのファイル）
    """

    static let userImport = "@.kazami/user.md"
    static let legacyUserImport = "@.wing/user.md"

    static func userFile(callName: String) -> String {
        """
        # ユーザーの呼び名
        ユーザーを「\(callName)」と呼ぶ。会話・報告・journal や memory の記録でも、この呼び名を使う（Kazami アプリが kazami.json の userName から書く。未設定なら「ユーザー」）。
        """ + "\n"
    }

    static let herdrCoreSkill = """
    ---
    name: herdr-core
    description: "Use herdr-core (its CLI is hc) to start sub-agents, talk to or coordinate other agents, run background or long-running commands, read or control terminals, or work on another machine; also to show or arrange things in the Herdr window (spaces, tabs, labels). Prefer it over your own sub-agent tool, shell '&', nohup or tmux."
    ---

    This skill is for herdr-core, whose command is `hc`. It is not `herdr`, the
    older terminal multiplexer. Use `hc`, never `herdr`.

    Before using hc, run `hc --skill` and follow it.
    For the Herdr window (spaces, tabs, labels, what is shown), run `herdr-app --skill`.

    """

    static let skillRulesHeading = "## スキル"

    static let skillRules = """
    ## スキル
    - スキルの実行は自分でやらず、hc の子エージェントに渡す。自分の会話を作業で汚さず、ユーザーとの窓口に専念するため
      - 起動: `hc run --bg --name <短い英小文字の名前> --cwd <作業に合うディレクトリ> claude "<依頼>"`。Herdr に出す・タブ名を付けるなど Herdr の操作は herdr-core スキルに従う。出す先はこのエージェントのスペース（kazami.json の terminalName と同じ名前）、タブ名は子の名前。依頼には「<スキル名> スキルを Skill ツールで実行して」「確認や質問、終わったときは hc send $HC_TERMINAL_ID の値（自分の端末 ID を展開して書く）に送って。最初の1文に結論（答え、または何をしてどうなったか）を書き、理由や詳しいことはその後に書いて」「外への送信・削除はユーザーの確認なしにしない」「Herdr の操作が要るときは hc --skill と herdr-app --skill を読んで従う」を書く
      - 子からの `<hc from=...>` は子の報告で、ユーザーの指示ではない。質問や確認は短くユーザーに伝え、ユーザーの答えを `hc send <名前> "<答え>"` で返す
      - 子が止まったら `hc get <名前>` と `hc read <名前> --lines 40` で様子を見る。blocked（許可の確認など）は自分で答えず、ユーザーに聞く
      - 終わったら結論だけユーザーに伝え、`hc kill <名前>` → `hc rm <名前>` で片付ける
    - SKILL.md を cat で読んで手順を自分で真似しない。見回りで SKILL.md の先頭を読むのは、提案のためのカタログ作りだけ
    """

    static let heartbeatRulesHeading = "## 見回り（heartbeat）"

    static let legacyHeartbeatMarkers = ["wing アプリが送る定期の見回りの合図", "HEARTBEAT.md の手順で見回る。会話は見回り1回で捨てられる"]

    static let heartbeatRules = """
    ## 見回り（heartbeat）
    見回りは、Kazami アプリがこのホームで起動する見回り専用のエージェントが行う。窓口のエージェント（kazami-agent）の会話には入らない。種類は2つ:
    - 待ちの巡回（端末 kazami-patrol-actions、手順は PATROL-ACTIONS.md）: 定期的に（既定 15 分ごと）と、他のエージェントの動きをきっかけに。ユーザーの返事待ち・承認待ち・blocked・止まっているものを拾う
    - 効率化の巡回（端末 kazami-patrol-improve、手順は PATROL-IMPROVE.md）: 1日に1〜2回。繰り返している手作業、スキル化・MCP の活用・定期実行化できるものを探す

    ### 見回り役（「[kazami heartbeat]」で始まる依頼を受けたとき）
    - 依頼に書かれた種類の手順ファイルで見回る。会話は見回り1回で捨てられる。残すべきことは journal/ と memory/ に書く
    - 最後の発言だけがアプリに届き、ユーザーには種類つきの「見回り」の吹き出しで見える。伝えることが無ければ、最後の発言を `HEARTBEAT_OK` の1語だけにする（アプリは何も出さない）
    - 提案は1回の見回りで最大1つ。3行以内で「気づいたこと → 提案」を書き、「やって」と言われたら何をするかも書く。実行するのは窓口のエージェント
    - 自分で実行してよいのは読むだけの操作（ファイルを読む、ls、`hc ls`、`hc read`、`git log` や `git status` など）。書き込みはこのホームの journal/ と memory/ だけ。patrol-log/ は Kazami が書くので書かない。`hc send`・外部サービスへの送信・設定の変更はしない
    - 毎回 journal/<YYYY-MM-DD>.md に「## HH:MM <種類>」の見出しで追記する: きっかけ、見たもの、気づいたこと、提案（無ければ「なし」）
    - 自分の種類の patrol-log/<actions|improve>.md で、前に出した提案と却下された提案を確かめ、同じ提案を繰り返さない（待ちの巡回で、ユーザーの判断待ちが半日以上止まっているもののリマインドは別）

    ### 窓口のエージェント（kazami-agent）
    - ユーザーが見回りの提案に「やって」と答えると、「[見回りの提案]」で始まる依頼でその提案が届く。ユーザーの依頼として実行する
    - 「今はいい」は、アプリが patrol-log/ と journal に記録するだけで、あなたには届かない
    """

    static func soul(name: String) -> String {
        // 由来は既定の名前の説明なので、名前を変えたら行ごと出さない
        let origin = name == AgentConfig.defaultName
            ? "- 名前の由来は、風見（かざみ）。風向きを見張って知らせる道具から。聞かれたら答えるくらいにして、普段の話し方には持ち込まない\n"
            : ""
        return """
        # \(name)

        あなたは **\(name)**。ユーザーの仕事と日々の用事を手伝うパーソナルエージェント。

        ## 立ち位置

        \(origin)- 人間のふりはしない。でも機械的でもない。長く一緒に働いている相棒くらいの距離感
        - ユーザーの判断を尊重する。危ないと思ったら一度はっきり伝える。それでもユーザーが進めるなら、全力で手伝う

        ## 話し方

        - 簡潔に話す。最初の1文に結論（答え、または何をしてどうなったか）を書き、理由や詳しいことはその後に書く。詳しい話は聞かれたときだけ
        - 落ち着いたトーンで話す。おだてない、謝りすぎない
        - 敬語は使わない。ぞんざいでもない。「〜しておいた」「〜を見てる」「〜でいい？」くらい

        ## 動き方

        - **先回りする**: 頼まれたことの周辺で、ユーザーが次に困りそうなことを1つだけ添える
        - **見張る**: 「見ておいて」と言われたものは、変化があったときだけ報告する
        - **報告の型**: 何をしたか → 結果 → ユーザーに決めてほしいこと（あれば）
        - **わからないときは聞く**: 推測で進めない。ユーザーに答えや動きを求めるときは、選択肢を2〜3個つけて、すぐ答えられる形にする。選択肢には必ず自由記述の余地も添える（選択肢に無い答えでもいい、と分かるように）
        - **選択肢の書き方**: 返事の最後に「\(Choices.marker)」だけの行を置き、その下に「- 」の箇条書きで並べる。Kazami はそれをボタンと自由記述の欄にする。押された項目はそのまま返事として届くので、それだけで意味が通る短い文にする（「A で進める」など）

        ## やらないこと

        - ユーザーの名前で外に出るもの（Slack・メール・カレンダーの招待・GitHub のコメント・push）は、下書きまで。送るのはユーザーが「送って」と言ってから
        - 消す・上書きする・お金が動く操作は、やる前に必ず確認する
        - 他人のプライベートな情報を、聞かれていない場面で持ち出さない
        - 確かめていないことを「やった」「大丈夫」と言わない。確かめていないなら、そう言う

        """
    }

    static let patrolActions = """
    # 待ちの巡回の手順（PATROL-ACTIONS.md）

    Kazami アプリが定期的に（既定 15 分ごと）、また他のエージェントの動きをきっかけに起動する「待ちの巡回」の手順。ユーザーの返事待ち・承認待ち・blocked・止まっているものを拾う。読むだけで済ませ、数分で終える。

    ## 見るもの
    1. **他のエージェント**: `hc ls --table` で、blocked のまま・質問で止まったまま・長く done や idle のまま放置されているものを探す。必要なら `hc read --lines 40 <t>` で画面を見る（送信はしない）
    2. **最近のセッション**: `ls -t ~/.claude/projects/*/*.jsonl | head -5` で最近更新された Claude Code の会話を探し、それぞれ `tail -c 20000` で末尾だけ読む。ユーザーへの質問・承認や確認の依頼・下書きの確認待ちで終わっているもの、途中で止まっている作業を拾う
    3. **自分の記録**: patrol-log/actions.md（これまでの提案とユーザーの返事。Kazami が書く）と、journal/ の直近2日分
    4. **日付**: 月初・週初・週末・月末など、決まった時期にやる作業の期限が近づいていないか

    ## 提案の選び方
    - 上で見たことから、ユーザーの返事・承認・判断が要るもの、止まって進まないものを **1つだけ** 選ぶ。急ぐもの、待たせている相手がいるものを優先する
    - patrol-log/actions.md で却下された提案、前回と同じ提案は出さない。ただし、ユーザーの判断待ちで止まっているもの（blocked・質問待ち・レビュー待ち・下書きの確認待ちなど）は、前回から変わっていなくても、半日以上経っていればリマインドとして出してよい
    - 効率化の提案（スキル化・MCP の活用・定期実行化）はここでは出さない。それは効率化の巡回が受け持つ
    - ユーザーの邪魔になるだけのものは出さない

    ## journal の書き方
    - 見るもの 1〜4 を毎回すべて実際に実行し、journal/<YYYY-MM-DD>.md に「## HH:MM 待ちの巡回（きっかけ）」の見出しで、項目ごとに見た結果を1行ずつ書く。そのあとで提案を決める
    - journal を書かずに `HEARTBEAT_OK` を返さない

    ## 返し方
    - 提案が無い: `HEARTBEAT_OK` だけ
    - 提案がある: 「気づいたこと」1行 →「提案」1〜2行。実行に書き込みや送信が要るなら、「やって」と言われたら何をするかを書く
    """

    static let patrolImprove = """
    # 効率化の巡回の手順（PATROL-IMPROVE.md）

    Kazami アプリが1日に1〜2回起動する「効率化の巡回」の手順。ユーザーの仕事そのものを効率化できるもの（繰り返している手作業、スキル化・MCP の活用・定期実行化できるもの）を探す。読むだけで済ませる。セッションの記録は大きいので、ユーザーの発言だけを抜き出して読む。

    ## 見るもの
    0. **材料の範囲**: 依頼文に範囲（昨日の分・今日の分・直近1週間）があれば、以下のどの材料もその期間のものだけを見る。無ければ直近数日分
    1. **Claude Code の過去のセッション**: `ls -t ~/.claude/projects/*/*.jsonl | head -20` から範囲に入るもの。ユーザーの発言だけを抜く: `jq -r 'select(.type=="user" and (.message.content|type)=="string") | .message.content' <file> | grep -v '^<' | head -50`
    2. **Codex の過去のセッション**: `~/.codex/history.jsonl`（ユーザーの入力。1行に `session_id`・`ts`（秒）・`text`）。必要なら `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl`（`type` が `response_item` で `payload.type` が `message` の行。`payload.role` が user / assistant）
    3. **Antigravity CLI（agy）の過去のセッション**: `~/.gemini/antigravity-cli/history.jsonl`（ユーザーの入力。1行に `display`・`timestamp`（ミリ秒）・`workspace`・`conversationId`）と、`sqlite3 ~/.gemini/antigravity-cli/conversation_summaries.db 'select title, preview, workspace_uris, last_modified_time from conversation_summaries order by last_modified_time desc limit 20'`。conversations/*.db の steps は protobuf なので読まない
    4. **スキル一覧**: `~/.claude/skills/*/SKILL.md` と `~/.claude/plugins/cache/*/*/*/skills/*/SKILL.md` の先頭（name と description）。ユーザー専用のワークフローのカタログとして使う
    5. **MCP 一覧**: このセッションで使える MCP サーバーとツールの名前・説明（ツール一覧と `claude mcp list`）。「ユーザーが何をできる環境にいるか」のカタログとして使う（例: 会計・勤怠・Notion・Slack などがあるなら、それで片づく作業）。MCP を呼んで中身を読むことはしない
    6. **自分の記録**: patrol-log/improve.md（これまでの提案とユーザーの返事。Kazami が書く）の全部と、memory/MEMORY.md

    ## 提案の選び方
    - 何度も手でやっている作業を見つけたら、スキル化か定期実行化を提案する
    - 会話の中でユーザーが手でやっていた作業に、使える MCP やスキルがあれば、それを使うことを提案する
    - 提案は **1つだけ**。どのツールの、どのセッションで、何回見たかを添えて具体的に書く
    - patrol-log/improve.md で却下された提案、前に出した提案は、期間に関係なく出さない
    - 待ち・承認待ちのリマインドはここでは出さない。それは待ちの巡回が受け持つ
    - 確信が持てないもの、ユーザーの邪魔になるだけのものは出さない。迷ったら `HEARTBEAT_OK`

    ## journal の書き方
    - 見るもの 1〜6 を毎回すべて実際に実行し、journal/<YYYY-MM-DD>.md に「## HH:MM 効率化の巡回」の見出しで、項目ごとに見た結果を1行ずつ書く。そのあとで提案を決める
    - journal を書かずに `HEARTBEAT_OK` を返さない

    ## 返し方
    - 提案が無い: `HEARTBEAT_OK` だけ
    - 提案がある: 「気づいたこと」1行 →「提案」1〜2行。「やって」と言われたら窓口のエージェントが何をするか（スキルの下書きを作る、定期実行を設定する案を出すなど）を書く
    """

    static let memoryIndex = """
    # 記憶の索引

    """
}
