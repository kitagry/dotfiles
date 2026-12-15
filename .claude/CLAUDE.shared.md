@~/.config/agents/AGENTS.md

<!-- Rules for every agent are in .config/agents/AGENTS.md (imported above). This file keeps what only Claude Code has. -->

## コード作成ルール (Claude Code)
- **TDD** は `tdd-workflow` スキルと `/tdd:*` コマンド参照
- **コミット / PR 作成前に必ず `/code-review high --fix` を実行する** - TDD かどうか、コード変更の大小に関わらず必須。指摘を直したらテストを回し直してからコミットする。ドキュメントだけの変更は対象外。`~/.config/herdr-task/config` が sub_agent=codex のマシン (会社の Mac だけ。無ければ codex は使わない) で、指示や repo の心得が求めた repo (試行中) では、その後に `codex-review.sh` で 2 段目のレビューも回す (手順は herdr-task skill の「codex による 2 段目のレビュー」)

## 振る舞い (Claude Code)
- SendFeedback ツールは使わない

## コード知識
プロジェクトの知識は `CLAUDE.local.md` に記録。定期的に見直して古い情報を削除。

## GitHub操作ルール (Claude Code)
GitHubのPR/Issue/レビューコメント等を読み取る際は、`gh api` や `gh pr view` ではなく **必ず GitHub MCP ツールを使う**こと。
- PR本体・レビュー・インラインコメント取得: `mcp__github__pull_request_read`
- Issue取得: `mcp__github__issue_read`
- 一覧: `mcp__github__list_pull_requests` / `list_issues` / `list_commits` / `list_branches` / `list_releases` / `list_tags` / `list_issue_types`
- 検索: `mcp__github__search_pull_requests` / `search_issues` / `search_code` / `search_repositories` / `search_users`
- その他: `mcp__github__get_file_contents` / `get_commit` / `get_me` / `get_label` / `get_latest_release` / `get_release_by_tag` / `get_tag` / `get_team_members` / `get_teams`

settings.json で許可済みは個別ツール名のみ（**ワイルドカードは効かない** ので注意）。許可されていない読み取り系MCPを使いたい場合は明示的に追加すること。理由: `gh api` を許可するとPOST等の書き込みも通ってしまうため、settings.jsonではMCPの読み取り系のみを個別許可している。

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
