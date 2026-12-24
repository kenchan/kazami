extension Templates {
    static let sharedRulesHeading = "## 文書（shared/）"

    // Why not look for the heading, as for the other sections: a home may already say in its
    // own words what goes in shared/, and a second set of rules would contradict it.
    static let sharedRulesMarker = "shared/"

    static let sharedRules = """
    \(sharedRulesHeading)
    ユーザーが後で読む文書（調べもの・下書き・計画など）は shared/ に置く。形式は Open Knowledge Format（OKF）v0.3（仕様: https://github.com/open-knowledge-format/open-knowledge-format/blob/dfef2d1572aba0f9a1b7d305f6cf02836b62cce1/SPEC.md）。この決まりは、この決まりに沿って作った .md（generated の by が `kazami/` で始まる）と、エージェントがその文書のために shared/attachments/ に作った添付（ユーザーが置いたファイルは、文書からつないでいても含めない）、これから作るものに当てはめる。shared/ にあるそれ以外のファイルは、頼まれなければ変えない・消さない（frontmatter も足さない）。見回りの係と見回り役は、文書も仕組みのファイルも作らない（書ける場所は見回りの決まりのとおり）。子に文書を作らせるときは、依頼にこの決まりと、このホームの shared/ と .kazami/ の絶対パスを書く
    - 先頭に frontmatter を付ける。必須は type（調べもの・計画・手順など、文書の種類）・title・description・status・generated（`generated: { by: "kazami/<モデルID>", at: "<日時>" }`）。元の資料があれば sources も書く（`sources: [{ resource: "<URL。shared/ の中のファイルなら、その文書から見た相対パス。それ以外は何の資料かを言葉で>", title: "<題名>" }]`）
    - generated は、中身（本文と、title・description・sources など内容を表す項目）を直したら、by を `kazami/<直したモデルのID>`、at を直した日時に変える。意味の変わらない直し（誤字・書式・リンク切れ）だけのときや、status・verified など状態を表す項目だけを変えたときは変えない
    - 日時は `2026-01-31T09:00:00+09:00` のように、時差まで書く。見積もらず、`date -Iseconds` の出力を使う
    - status は draft / stable / deprecated。作ったときは draft。verified を付けるとき、draft なら stable にする。その後に中身を直しても stable のまま（generated の at が進むので、前の確認は今の中身への確認ではなくなる）。書きかけに戻るほど書き直すときだけ draft に戻す
    - 用が済んだ文書は、頼まれなければ消さずに、status を deprecated にする。まだ使うか迷うものは変えない
    - verified は、ユーザーがその文書の今の中身について「読んだ」「OK」と言ったときだけ `verified: [{ by: "human:<id>", at: "<日時>" }]` で付ける。別の話への「OK」や自分の判断では付けない。「読んだ」「OK」と言われても、意味の変わる誤り（事実・数字・結論など）を指摘されたら付けない。もう一度 OK をもらったら、前のものを残して足す。OK と一緒に、そういう誤りではない直しも頼まれたら、先に verified を付けてから直す。その直しで generated を変えるなら、at を verified の at より後にする。<id> は macOS のユーザー名（`id -un` の出力）
    - ファイル名は YYYY-MM-DD-短い英語名.md。更新し続ける文書には日付を付けない。続きは新しいファイルにせず、元の文書を更新する（元がこの決まりの外のファイルなら、新しい文書を作って元へつなぐ）
    - 本文は「# 題名」で始め、その直後に結論を3行以内で書く
    - 文書どうしは [題名](ファイル名.md) でつなぐ。[[ ]] は使わない
    - shared/ にはユーザーが読むものだけを置く。エージェントが仕組みとして使うファイル（処理済みの一覧・前回の時刻など）はこのホームの .kazami/<用途の名前>/ に置く（patrol と sessions はアプリが使うので避ける）
    - 画像・ログ・スクリプトは shared/attachments/<文書のファイル名から .md を除いたもの>/ に置く。その文書のものではない同じ名前のフォルダが既にあれば、添付のフォルダ名の末尾に空いている番号（-2、-3…）を付ける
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
