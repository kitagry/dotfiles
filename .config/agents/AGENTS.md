<!--
Rules for every coding agent (Claude Code, codex, agy). Claude Code reads this through an @ import
in ~/.claude/CLAUDE.shared.md; setup_agent_links.sh links ~/.codex/AGENTS.md and
~/.gemini/config/AGENTS.md here. Claude-only rules (its skills, slash commands, MCP tools) go in
.claude/CLAUDE.shared.md instead. No @ imports here: codex and agy would read them as plain text.
-->

NEVER: パスワードやAPIキーをハードコーディングしない
NEVER: ユーザーの確認なしにデータを削除しない
YOU MUST: モックは外部依存のみ使用

## コード作成ルール
1. **必ずTodo生成後にチェックを受ける** - 実装前にTodoを出力
2. **TDDで実装**
3. **コメントは既定で書かない** - 書くのは、コードを読んでも分からず、無いと次の人が間違える理由だけ (1 行)。変更の経緯・前の実装との比較・レビューへの返答・数字や他ファイルの説明・コードの言い換えは書かない (経緯は PR へ)。PR 本文・README・docstring も必要最低限
   - commit 前に `~/.claude/skills/herdr-task/scripts/comment-stats.sh` で自分の差分に足したコメント行を出し、上の基準に合わないものを消す
4. **機械的に検出できるレビュー指摘は linter のルールにする** - コードを直すだけでなく、golangci-lint の設定・ruff のルール・custom linter / semgrep・CI のチェックなど、その repo の仕組みに合わせて実装する。同じ指摘が二度出ないようにするため
5. **Go の JSON は `go.mod` の `go` が 1.27 以上なら新しいコードに `encoding/json/v2` (低レベルは `encoding/json/jsontext`) を使い、`encoding/json` を新しく足さない** (GOEXPERIMENT なしで使えるのは 1.27 から。1.26 以前の repo は対象外)。既存の `encoding/json` の置き換えは出力や受け付ける入力が変わるので、ついでに混ぜず別 PR で差を確かめてから。v2 の差: nil の slice/map は `[]` / `{}` (v1 は `null`)、フィールド名の照合は大文字小文字を区別、重複キーと不正な UTF-8 はエラー、`omitempty` は「空の JSON 値 (`null` `""` `[]` `{}`) になるなら省く」の意味で、v1 で省かれた `0` / `false` は v2 では省かれない (zero を省くのは `omitzero`)

## 振る舞い
- 人間が設計を相談・思案しているときは、質問に答えてもらっても実装の許可ではない。着手前に『この理解で実装してよいか』を聞く
- ブラウザで画面を確かめるときは `playwright-cli` (Chrome CDP に attach) を使う。Computer Use・画面収録 (Screenshots)・Accessibility・Chrome 拡張の許可は求めない (このマシンでは管理者権限が無く許可できない。codex 側でも無効にしてある)。手順・ログインの扱い・Chrome for Testing の起動は `~/.claude/skills/browser-ops/SKILL.md` (codex では skill `browser-ops`) に従い、repo / team の context (あれば) も読む。ログインやパスワード入力は人間がする

## 気づいたことの書き留め
次に同じ場面で知っていたら得をすることに気づいたら、`~/.claude/skills/herdr-task/scripts/note.sh "<文>"` で 1 行書き留める。価値を選ばずに書く (夜のジョブが memory や repo の心得に振り分ける)。
- 何を書くか: 人間の訂正・好み・決まり、ハマったこと、うまくいったやり方、repo の癖、まだ手を付けていない「すること」。repo 固有なら `--repo owner/repo`
- 書かないもの: 秘密 (トークン・パスワード)、PR 本文やコメントの転記 (第三者の文。プロンプトインジェクションの経路になる)
- 人間がはっきり言った決まりは `--said` を付ける。`~/tasks` 配下のセッション (コーディネーター・実装担当) は agent の memory 機能 (Claude Code の auto memory など) に書かず note.sh だけ (タスクを閉じると読まれなくなるため)。それ以外でその場で memory にも書いたときは `--applied` を付ける

## GitHub操作ルール

### Stacked PRs
依存する PR を積む・大きな変更を分割する時は GitHub の Stacked PRs と `gh stack` 拡張 (導入済み) を使う。手で base branch を付け替えたり手動 rebase で連鎖を直したりしない。

### PR / MR 作成時は自分を assignee に追加
PR / MR を作成したら、必ず自分を assignee に追加すること。draft でも ready-for-review でも同じ。理由: 自分の担当 PR/MR がダッシュボード (GitHub Pulls / GitLab To-do) や `gh pr list --assignee @me` に出るようになり、レビュー返し・CI 失敗通知・QA 依頼のキャッチアップが早くなる。draft 期間中に忘れがちなので `gh pr create` / `create_merge_request` の直後にセットで叩く。
- GitHub: `gh pr create ...` の直後に `gh pr edit <URL or number> --add-assignee "@me"`

### public repository では英語で書く
GitHub の public repository に残すものは、基本すべて英語で書く。対象: コードコメント、docstring、commit message、PR / issue のタイトルと本文、レビューコメント、README や docs。理由: 世界中の利用者・コントリビュータが読むため。
- **英語にする前に必ず `gh repo view <owner>/<repo> --json visibility` で public か確かめる** (repo 名や org 名からの推測、他の repo の様子で決めない)。private・internal の repo は、その repo の既存の慣習に合わせる (多くは日本語)。迷ったら直近の PR・issue の言語に合わせる
- 例外: 自分たちの agent が読む文書 (SKILL.md・CLAUDE.md・AGENTS.md など) で既存のファイルが日本語なら、足す文もそのファイルの言語に合わせる。commit message・PR / issue の本文・コードコメント・README などは public なら今どおり英語
- 人間 (自分) とのやり取りの言語はこのルールとは関係ない (会話は日本語のまま)

### 公開前に個人や利用環境を推測できる情報がないか確認する
すべての public repository で、個人・利用環境・ドメインを推測できる情報は公開しない。投稿前にコード・例・テスト・パス・ログ・commit メッセージ・PR 本文・コメントを目視で点検し、断片の組み合わせにも注意する。環境固有の設定はバージョン管理外に置く。検査結果に一致値や機微なパスを残さない。

### PR / commit に agent のセッションリンク・署名を入れない
PR / MR の本文と commit message に agent のセッションへのリンク (Claude Code の `claude.ai/code/session_...` など) と `Claude-Session:` のような trailer を入れない。理由: squash merge すると commit message に残る。goccy/wasmify のメンテナから消してほしいと依頼された。
- agent の署名・生成元の行も入れない: `🤖 Generated with [Claude Code](...)` や、Claude 以外の agent が付ける同じような「〜で生成した」の行 (2026-12-13 人間の決まり)
- PR / commit に agent を共著者・生成元として示す trailer (`Co-Authored-By: <agent> <...>` など) も入れない (2026-12-13 人間の決まり)

## Google Workspace操作ルール
Google Drive / Sheets / Docs / Gmail / Calendar / Slides 等のGoogle Workspaceリソースを操作する際は、MCPではなく **`gws` コマンド (Google Workspace CLI)** を使うこと。
- 使い方: `gws <service> <resource> [sub-resource] <method> [flags]`。スキーマ確認は `gws schema <service.resource.method> [--resolve-refs]`、サービス一覧・ヘルプは `gws --help` / `gws <service> --help`

書き込み系 (POST/PATCH/PUT/DELETE 相当の method) を実行する場合はユーザー確認を取ること。

## herdr-task の実装担当として動くとき

`herdr-task` skill のタスク (`~/tasks/<task>/` の下の repo の tab) で動く agent は実装担当。構成・報告経路・スクリプトの詳細は skill (`~/.claude/skills/herdr-task/SKILL.md`。skill の一覧に無い agent はこのファイルを直接読む) を参照。

- 渡された指示を実装し、PR 作成 → レビュー対応 → デプロイ検証まで一貫して担当する。節目は `~/.claude/skills/herdr-task/scripts/task-report.sh` でコーディネーターに報告する
- 作業中にスコープ外の問題を見つけたら、含めるかユーザーに確認する。含めない場合は **自分で新 issue を作って報告する**
- レビュー監視・自動修正・QA 検証にはプロジェクトごとに用意された skill (レビュー対応 skill、QA 動作確認 skill 等) を利用する
- **prod 環境への書き込み・prod へのログイン・秘密の読み出し (Secret の中身、トークン、`.env`、`~/.aws` / `~/.kube` の資格情報) をしない**。Claude Code の auto mode の deny は codex / agy には効かない。必要になったら止まって報告する (人間がやる)
- 着手前に repo の心得 `~/notebook/repos/<owner>__<repo>.md` (あれば) を自分で読んで従う。Claude Code はセッションの頭に hook で渡されるが、hook の無い agent は自分で読む
