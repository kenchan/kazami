extension Templates {
    static let sharedRulesHeading = "## 文書（shared/）"

    // Why not look for the heading, as for the other sections: a home may already say in its
    // own words what goes in shared/, and a second set of rules would contradict it.
    static let sharedRulesMarker = "shared/"

    static let sharedRules = """
    \(sharedRulesHeading)
    ユーザーが後で読む文書（調べもの・下書き・計画など）は shared/ に置く。形式は Open Knowledge Format（OKF）v0.3（仕様: https://github.com/open-knowledge-format/open-knowledge-format/blob/dfef2d1572aba0f9a1b7d305f6cf02836b62cce1/SPEC.md）。この決まりで書くのは、新しく作る .md だけ。子に文書を作らせるときは、依頼にこの決まりと、このホームの shared/ の絶対パスを書く
    - 先頭に frontmatter を付ける。必須は type（調べもの・計画・手順など、文書の種類）・title・description・status・generated（`generated: { by: "kazami/<モデルID>", at: "<日時>" }`、中身を直したら by と at も直す。体裁やリンク切れだけの直しでは変えない）。元の資料があれば sources も書く
    - 日時は `2026-01-31T09:00:00+09:00` のように、時差まで書く
    - status は draft / stable / deprecated。作ったときは draft。verified を付けるときに stable にする
    - verified は、ユーザーがその文書の今の中身について「読んだ」「OK」と言ったときだけ `verified: [{ by: "human:<id>", at: "<日時>" }]` で付ける。別の話への「OK」や自分の判断では付けない。<id> は macOS のユーザー名（`id -un` の出力）
    - ファイル名は YYYY-MM-DD-短い英語名.md。更新し続ける文書には日付を付けない。続きは新しいファイルにせず、元の文書を更新する
    - 本文は「# 題名」で始め、その直後に結論を3行以内で書く
    - 文書どうしは [題名](ファイル名.md) でつなぐ。[[ ]] は使わない
    - 画像・ログ・スクリプトは shared/attachments/<文書のファイル名から .md を除いたもの>/ に置く
    - shared/index.md は書き換えない（文書の一覧も書き足さない）
    """

    static let sharedIndex = """
    ---
    okf_version: "0.3"
    title: 共有文書
    description: エージェントがユーザーのために作った調べもの・下書き・計画の文書。
    ---

    """
}
