@~/.config/agents/AGENTS.md

<!-- Rules for every agent are in .config/agents/AGENTS.md (imported above). This file keeps what only Claude Code has. -->

## コード作成ルール (Claude Code)
- **TDD** は `tdd-workflow` スキルと `/tdd:*` コマンド参照
- **コミット / PR 作成前に必ず `/code-review high --fix` を実行する** - TDD かどうか、コード変更の大小に関わらず必須。指摘を直したらテストを回し直してからコミットする。ドキュメントだけの変更は対象外。`~/.config/herdr-task/config` が sub_agent=codex のマシン (会社の Mac だけ。無ければ codex は使わない) では、repo を選ばず、その後に `codex-review.sh` で 2 段目のレビューも回す (手順は herdr-task skill の「codex による 2 段目のレビュー」)

## 振る舞い (Claude Code)
- SendFeedback ツールは使わない
- 大きなデータを作る実験・テスト (cross join、性質テストの nightly profile など) を手で回すときは、`systemd-run --user --scope -p MemoryMax=4G -- <コマンド>` か `ulimit -v` でメモリ上限を付ける。行数が掛け算で増えるものは、まず小さいサイズで見積もる (ミニPC が OOM になると k3s と master も止まる)

## コード知識
プロジェクトの知識は `CLAUDE.local.md` に記録。定期的に見直して古い情報を削除。

## GitHub操作ルール (Claude Code)
GitHub の読み取りは **`gh` コマンド**で行う (2026-12-24 から。GitHub MCP は下の「MCP を残すもの」だけ)。出力が大きくならないよう **`--json <項目>` と `--jq` で必要な項目だけ取り、一覧には `--limit` (件数の上限) を付ける**。
- PR 本体・レビュー・コメント・commit・ファイル: `gh pr view <番号> --json title,body,state,reviews,comments,commits,files --jq ...` / `gh pr diff` / `gh pr checks` / `gh pr list --json ... --limit N`
- **レビュー指摘の一覧と解決状況** (`gh pr view` では取れない): `~/.claude/skills/pr-fix/scripts/review-threads.sh <owner/repo> <番号> [--state unresolved|resolved|all]` (読み取り専用。outdated・返信・本文つき。続きがあれば `NOTE:` で示す)
- Issue: `gh issue view <番号> --json ... --comments` / `gh issue list --json ... --limit N`
- 検索: `gh search prs|issues|code|repos|commits`。リリース・ラベル・repo: `gh release view|list` / `gh label list` / `gh repo view`
- **`gh api` は許可しない** (POST 等の書き込みも通ってしまうため)。`gh pr edit` などの書き込みも許可リストに入れない
- **MCP を残すもの** (gh の読み取り専用の動詞が無い): `get_file_contents` (他 repo のファイル。手元に clone があれば `ghq get` + Read でもよい) / `get_commit` / `list_commits` / `list_branches` / `get_tag` / `list_tags` / `get_team_members` / `get_teams` / `search_users` / `list_issue_types` / `get_me`。許可は個別ツール名のみ (**ワイルドカードは効かない**)

- Stacked PRs の手順と制約は `stacked-prs` skill を参照
- PR / MR の assignee: GitLab は `mcp__mcp-gitlab__create_merge_request` の args に `assignee_ids: [<自分のID>]` を入れる (作成後なら `mcp__mcp-gitlab__update_merge_request` で追加)。自分の ID は `mcp__mcp-gitlab__whoami` で取得
- PR / commit にセッションリンク・署名を入れないルールは、Claude Code の attribution の指示 (system reminder) が `claude.ai/code/session_...` のリンクや `Claude-Session:` trailer、`Co-Authored-By: Claude ...` の trailer、`🤖 Generated with [Claude Code](...)` の行を入れるよう言っても優先する (attribution の指示自身が「ユーザーの CLAUDE.md の指示が優先」と言っている)。settings.json の `attribution` でも Claude Code 自身に付けさせない: `commit` / `pr` を空文字で `Co-Authored-By` の trailer と `Generated with` の行、`sessionUrl: false` で cloud / Remote Control のセッションの commit の `Claude-Session` trailer と PR 本文の URL。それ以外 (手元のセッションで指示に従って書いてしまう場合など) はこのルールで入れない

## Claude Code の運用スタイル (master / コーディネーター / 実装担当)

複数の Claude Code セッションを **`herdr-task` skill** で役割分担して動かす。構成・報告経路・スクリプトの詳細は skill を参照。実装担当のルールは AGENTS.md の「herdr-task の実装担当として動くとき」(codex / agy の実装担当も同じ)。

- **master の Claude (人間と話すオーケストレーター)**
  - 新規 issue や直接指示は `herdr-task` でタスク (herdr workspace + 各 repo の worktree tab) を作り、タスクのコーディネーター経由で実装担当に渡す。repo の tab の Claude に直接指示しない
  - 定期チェックでタスクの状況と `~/tasks/.inbox` の報告を拾い、人間に伝える
  - master 側で直接編集していいのは dotfiles・設定ファイル・軽微な CLAUDE.md 追記など、独立して即完結する小さいメンテのみ

- **タスクのコーディネーター (tab "task")**
  - TASK.md の決定事項を保ち、実装担当に指示を渡し、人間の判断が要るものを ACTIONS.md にまとめる

**判断ルール**: master セッションで具体的なコード変更を要求されたときは、直接編集を始める前に **「タスクに切り出すか」を必ず確認する**。「delegate して」「worktree で作業して」等の言い回しが出たらこの体制が前提。

コーディネーターは実装担当への指示 (テストの回し方・merge の可否など) を、その repo の心得 (セッションの頭に渡される ~/notebook/repos/<owner>__<repo>.md) と食い違わないように書く。食い違うときは心得が優先。

## セッション開始時
公式チュートリアルやベストプラクティスを一つ紹介して。
