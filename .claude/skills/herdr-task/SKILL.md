---
name: herdr-task
description: タスク単位で herdr workspace を作り、関係する repo の git worktree を tab として並べ、コーディネーター Claude と各 repo の実装 Claude を起動して指示を投げるスキル。「タスクを始めて」「bqls と bqls.nvim をまたいで〜」「複数 repo で〜」「worktree で並列に作業させて」「delegate して」などのリクエスト時、または /herdr-task で起動する。repo が1つだけのタスクにも使う。
allowed-tools: Bash(~/.claude/skills/herdr-task/scripts/task-create.sh:*), Bash(~/.claude/skills/herdr-task/scripts/task-add-repo.sh:*), Bash(~/.claude/skills/herdr-task/scripts/task-adopt.sh:*), Bash(~/.claude/skills/herdr-task/scripts/task-status.sh:*), Bash(~/.claude/skills/herdr-task/scripts/task-ask.sh:*), Bash(~/.claude/skills/herdr-task/scripts/task-reply.sh:*), Bash(~/.claude/skills/herdr-task/scripts/task-list.sh:*), Bash(~/.claude/skills/herdr-task/scripts/task-loop.sh:*), Bash(~/.claude/skills/herdr-task/scripts/task-report.sh:*), Bash(~/.claude/skills/herdr-task/scripts/note.sh:*), Bash(~/.claude/skills/herdr-task/scripts/reply-state.sh:*), Bash(~/.claude/skills/herdr-task/scripts/start-claude-agent.sh:*), Bash(~/.claude/skills/herdr-task/scripts/start-agent.sh:*), Bash(~/.claude/skills/herdr-task/scripts/review-pane.sh:*), Bash(~/.claude/skills/herdr-task/scripts/send-instruction.sh:*), Bash(~/.claude/skills/herdr-task/scripts/read-pane.sh:*), Bash(ghq get:*), Bash(ghq list:*), Bash(~/.claude/skills/herdr-task/scripts/codex-draft-review.sh:*), Bash(~/.claude/skills/herdr-task/scripts/switch-agent.sh:*), Bash(~/.claude/skills/herdr-task/scripts/switch-coordinator.sh:*), Bash(~/.claude/skills/herdr-task/scripts/schedule-wake.sh:*)
---

# Task workspace on herdr

## 構成

1 タスク = 1 herdr workspace。repo の worktree はその中の tab として並べる。

```
~/tasks/<task>/              ← workspace "<task>" / tab "task" (左 pane: コーディネーター Claude / 右 pane: ACTIONS.md の表示)
  TASK.md                    ← 2行目に created: YYYY-MM-DD。ゴール・repo 一覧・repo をまたぐ決定事項・merge 順
  ACTIONS.md                 ← 人間の判断・作業が要るもの (コーディネーターが更新)。右 pane で `scripts/actions-view.sh ACTIONS.md` (yourturn で表示し、`R` で返事できる。yourturn が無いマシンでは 15 秒ごとに mdcat で描き直す)
  bqls/                      ← tab "bqls"      (branch: <task>)
  bqls.nvim/                 ← tab "bqls.nvim" (branch: <task>)
  bqls-2/                    ← tab "bqls-2"    (同じ repo の2本目, branch: <task>-2)
~/tasks/ACTIONS.md           ← 全タスクの要対応を master がまとめたもの。master の右 pane で actions-view.sh (yourturn)
~/tasks/_archive/YYYY-MM/YYYY-MM-DD-<task>/{TASK.md,ACTIONS.md}
                             ← 閉じたタスク。TASK.md と ACTIONS.md だけ残す (TASK.md の created: の下に closed: が入る)
```

- active なタスクは日付なしの `~/tasks/<task>/` に置く (タスク名を workspace の label や `HERDR_TASK_DIR` にそのまま使うため)。日付で分けるのは溜まっていく archive だけ
- 全 tab の shell に `HERDR_TASK` / `HERDR_TASK_DIR` が入る。herdr が session を復元すると pane から消えるので、そのときは workspace の label から補う (fish の `conf.d/herdr-task.fish` が shell の起動時に `scripts/task-env.sh` で、task-report.sh / note.sh は `lib.sh` の `current_task` で)
- **ACTIONS.md**: 人間はチャットを全部は追えないので、人間に返事や作業を求めるものは ACTIONS.md に番号付きで保ち、tab "task" の右 pane に常に表示しておく。形式は、1 項目 = 1 行目が `- **<状態マーク> <番号> <質問文>**` で、背景・選択肢・期限・URL はその下に字下げした箇条書き。1 行目だけで何を聞かれているか分かるように、質問文は「〜してよい?」「A・B・C のどれ?」「(作業) 〜してください」の形にする。PR / issue は必ず `[repo#N](https://github.com/<owner>/<repo>/pull/N)` (issue は `/issues/N`) のフル URL のリンクで書き、`PR #N`・`repo#N`・素の `#N` だけで書かない (board と ACTIONS の pane で項目番号と紛れずにクリックできるように。素の `#N` は表示側で推測してリンクにしない)。状態マークは 🔴 急ぎ / 🟠 今週 / 🟢 時間があるとき / ⏳ 待ち / ✅ 済み。人間は「1 OK」「2 A」のように番号で返事する。番号は振り直さない (返事がずれるため)。右 pane はスクロールできず、pane の高さを超えた分は下が切れるので、未完了のものを上に置き、済んだもの・watch で起きたときにもう解決している・状況が変わって意味がなくなった項目は ✅ にして下に移し、前の日より古い ✅ は消す
- ACTIONS.md (各タスクのものと `~/tasks/.master-actions.md`) を Edit / Write すると、PostToolUse hook (`scripts/actions-lint-hook.sh` が `htask actions lint` を呼ぶ) がリンクになっていない PR / issue の参照を返すので、その場で直す。未完了の項目に ID (番号) が無いときも返す (yourturn の `R` で返事できないため)。htask が無い・古いマシンでは何もしない (古いときは `mise up github:kitagry/htask` の案内だけ出る)。**ACTIONS.md は Edit / Write で編集する** (Bash の `sed -i` や heredoc だと hook が走らず、30 分後の watch の共通チェックまで気づけない)

  ```markdown
  - **🔴 1 [repo#239](https://github.com/<org>/<repo>/pull/239) を merge してよい?**
    - merge すると prod に出るが、方策は変わらない
    - 期限: 今日 15 時 (当日中に prod に出すなら)
  - **🟠 2 A・B・C のどれ?**
    - A: 存在チェックを入れて落とす / B: 既存のオプションで代替 / C: 現状維持
  - **🟢 3 (作業) console のアカウントでログインしてください**
    - パスワード入力は Claude ではできない
  ```
- worktree は `herdr worktree create` ではなく `git worktree add` で作る(herdr の worktree 機能は 1 workspace = 1 checkout 前提で、tab に並べられないため)。そのため herdr の `remove_worktree` キーバインドは使えず、片付けは `task-close.sh` で行う
- **trust**: Claude Code は trust 済みディレクトリの配下ではダイアログを出さない。`~/tasks` を一度 trust しておけば、task ディレクトリも worktree もダイアログなしで起動できる (下記「初回セットアップ」)
- `~/tasks` は ghq 配下ではないので、path ベースのルール (`**/<org>/**` など) は worktree に効かない
- スクリプトは全て `scripts/` にある。SKILL.md の手順では生の `herdr` / `git worktree` / jq を組み立てず、スクリプトを呼ぶ

## 誰と誰が話すか

```
人間 ⇄ master Claude (dotfiles などで開いているオーケストレーター)
          │ ↓ task-ask.sh / task-reply.sh / task-list.sh     ↑ task-report.sh (~/tasks/.inbox に追記)
          ▼
       tab "task" の Claude (コーディネーター。task-create.sh が起動する)
          │ ↓ send-instruction.sh / read-pane.sh             ↑ task-report.sh ("[<tab label>] ...")
          ▼
       各 repo の tab の Claude (実装担当)
```

- 人間は基本的に master と話す。master はタスクの状況を `task-list.sh` / `task-reply.sh` で見て、指示や質問は `task-ask.sh` でコーディネーターに渡す
- 人間が tab "task" を直接見て話しかけることもある。master からのメッセージには `[master]` が付くので、コーディネーターはどちらからか区別できる
- master は repo の tab の Claude に直接指示しない。コーディネーターを通す (TASK.md の決定事項とずれないように)
- **節目は下から上へ報告する** (`task-report.sh "<メッセージ>"`)。tab の中で実行すると、repo の tab からはコーディネーターの pane に直接届く。tab "task" からは master の pane には送らず、`~/tasks/.inbox` に1行 (`<日時>\t<task>\t<メッセージ>`) 追記する。master は人間が話しているセッションなので、そこに打ち込むと人間の入力を邪魔するため
- **コーディネーターの報告と相談**。承認済みの範囲では節目を報告した後も master の返答を待たず次工程へ進む。新たな判断が必要な部分だけ止める。master に判断を相談する報告だけ本文の先頭に [consult] を付ける。通常の進捗・完了報告にこの印は付けない。
- master は定期チェックで `~/tasks/.inbox` を読み、人間に報告したら空にする
- **要対応は ACTIONS.md に集める**。master は定期チェックで各タスクの `~/tasks/<task>/ACTIONS.md` を読み、未完了 (✅ 以外) のものを `~/tasks/ACTIONS.md` にタスクをまたいで 🔴/🟠/🟢/⏳ ごとにまとめる。項目の形式は各タスクと同じ (1 行目 `- **<状態マーク> <task>#<番号> <質問文>**`、その下に字下げした背景・選択肢・期限・URL)。番号はタスクごとに 1 から振られて重なるので `<task>#<番号>` にし、人間も「<task>#1 OK」のように返事する。close されたタスクの項目が残らないよう、`~/tasks/ACTIONS.md` は毎回作り直す (差分更新しない)。master の右 pane で `~/.claude/skills/herdr-task/scripts/actions-view.sh ~/tasks/ACTIONS.md` を表示しておけば、人間はそこを見るだけで何に返事すればよいか分かる。人間の返事 (番号付き) は master が `task-ask.sh` で該当タスクに渡す。yourturn の `R` で返した返事も `~/tasks/.inbox` に `[yourturn] human reply: <task>#<番号> <返事> (reply <key>)` として届くので、同じように渡す
- **返事の状態** (yourturn の `R` で返した返事がどこまで届いたか): `~/tasks/.reply-status` に 1 行 1 イベント (`<key>\t<state>\t<RFC3339>`) で追記され、yourturn が項目の下に `↳ sent … · relayed … · acked …` と表示する (actions-view.sh が `YOURTURN_REPLY_STATUS` で場所を渡す)。`sent` は yourturn-reply.sh、`relayed` は `task-ask.sh` (渡すメッセージに `(reply <key>)` があれば、届いた後に自動で書く。master は `(reply <key>)` を消さずに渡す)、`acked` はコーディネーターが `reply-state.sh <key> acked` で書く。`done` は書かない (項目が ✅ になった・消えたことから yourturn が判断する)
- **気づいたことは書き留める** (`note.sh "<文>" [--said] [--applied] [--repo owner/repo]`)。master・コーディネーター・実装担当の誰でも、次に同じ場面で知っていたら得をすることを価値を選ばずに 1 行。`${NOTEBOOK_DIR:-~/notebook}/notes/<今日>.md` に `- HH:MM <文> {src, task, tab, state[, repo]}` (行末は YAML の flow mapping) で追記され、夜の夢のジョブが memory や repo の心得に振り分ける。task / tab は自動で入る (タスクの外は master なら `master`、それ以外は `task: none` と cwd の名前)
- **聞かれるまで待たない**。コーディネーターは `/loop` (`task-loop.sh`) で自分の tab を定期チェックし、master も定期実行 (CronCreate、15 分ごと程度) で `task-list.sh` / `task-reply.sh` を見回って、要対応や節目の変化だけを人間に報告する

## 作業を止める前に

手順を止めると決める前に、repo の tab から `task-report.sh` で報告する。止まる手順、前提に依存する理由とその根拠、代わりの手、並行して進められる作業、再開の条件を入れる。合意したスコープの中で依存しない作業は続ける。ふつうの CI や時間の決まった待ちは、これまでの待ち方に従う。

例えば release が出ていないなら「build のエラーから、publish には新しい API が要る。release はまだ出ていない。前の API を使う手もある。テストとドキュメントは進められる。release が出るか、owner が前の API で行くことを承認したら publish を再開する」と報告する。

コーディネーターは止めるのを受け入れる前に、この 5 点を全部 `task-report.sh` で master に渡す。master は依存を確かめ、続けられる作業を見つける。人間の判断で解ける本当の停止のときだけ、master の指示を受けて元のタスクの ACTIONS.md を編集する。既存の項目の 🔴/🟠/🟢 と番号のすぐ後ろに `🚧 ` を入れる。1 行目に止まっている手順・原因・判断する人・判断してほしいことを書き、根拠と代わりの手は字下げした行に置く。ふつうの質問、CI や時間の決まった待ち、⏳・✅ の項目には付けない。

<!-- blocked -->
```markdown
## 🔴 急ぎ
## 🟠 今週
- **🟠 3 🚧 release が出ていないので publish が止まっている。[sample#42](https://github.com/example/sample/pull/42) で前の API を使うことを owner が承認してよい?**
  - build には新しい API が要る。前の API でもテストは通る。
## 🟢 時間があるとき
## ⏳ 待ち (人間の作業なし)
## ✅ 済み
```
<!-- end -->

5 つの節はそのまま残す。yourturn のショートカットも同じ項目を指すので、番号・リンク・件数・`R` の返事の追跡は崩さない。集約したもの (`~/tasks/ACTIONS.md`) は編集せず、質問を重ねて書かない。印の付いたこの質問への返事が送れたら、sent / relayed / acked の間はショートカットを隠す。送るのに失敗したものは送り直せるように残す。印の無い質問や別の質問への前の返事は数えない。

返事を受け取ったとき、または停止が解けたときは、すぐに元の ACTIONS.md から `🚧 ` を外し、状態を更新して master に報告する。同じ質問をもう一度するときは、古い項目を済ませてから新しい番号を振る。更新を確かめるには、htask を入れた状態で skill のディレクトリから `bash tests/blockers.test.sh` を回す。`MARKS_LINT` に master の actions-marks-lint.py の絶対パスを入れると 5 つの節も確かめる。

## 変化があったときだけコーディネーターを起こす (共通の見張り)

PR のレビューや CI のように「外で変わるもの」を待つとき、コーディネーターが `sleep` や `/loop` で張り付く代わりに、**チェックスクリプトを置くだけ**で共通の見張りが拾う。

- 30 分ごとに `scripts/watch-tick.sh` を 1 回走らせて終了する。macOS は launchd の LaunchAgent、Linux は systemd の user timer (oneshot service + timer) が起動する (常駐ループではないので、ゾンビも孤児も出ず、再起動後も自動で動く)
- `~/tasks/<task>/watch.d/*.sh` を全部走らせ、**標準出力が空でなければ** `task-ask.sh <task> "[watch] <出力>" --no-wait` でそのタスクのコーディネーターを起こす。1 タスクの複数チェックは 1 通にまとめる (複数が出力したときだけ `<チェック名>:` が付く)。コーディネーターが起動していない・プロンプトで止まっているときは `~/tasks/.inbox` に追記する
- 登録は `watch.d/` にスクリプトを置くだけ。タスクを閉じるとディレクトリごと `_archive` に移るので、登録も自動で消える
- 全タスク共通のチェックは skill の `scripts/watch.common.d/*.sh` に置く。各タスクで watch.d より先に走り、cwd・環境変数・timeout・ログの扱いは watch.d と同じ。メッセージとログでは `common/<名前>` と出る (タスクの watch.d と同じ名前でも区別でき、両方走る)。状態は `$WATCH_STATE_DIR` = `~/tasks/<task>/watch.state/common/` に分かれる。今あるのは `actions-lint.sh` (ACTIONS.md を `htask actions lint` し、前回から増えた違反の行番号と参照だけを出す。初回は覚えるだけで何も出さない) と `pr-status.sh` (PR の状態。下の「PR の見張りは watch.d に書かない」)
- **終わった tab・タスクの片付けは人が思い出さなくても回る** (1 日 3 回、9:30・13:30・17:30 JST。逃したら次の watch で実行、該当なしは無出力)。(1) `watch.common.d/tidy-tabs.sh`: `merged-check.sh` が OK・dirty なし・PR が merged/closed の worktree (tab の無いものも) があるとき、そのタスクのコーディネーターを起こす。コーディネーターは自分で `task-remove-repo.sh <task> <name>` で外す (聞き返さない)。まだ要るものは `notes/keep-tabs` に `<name><TAB><メッセージの署名 (括弧はあってもなくても可)><TAB><理由>` を足せば、commit か PR の状態が変わるまで出ない。agent が作業中・予約 (`wake-schedule.tsv`) ありのタスクは起こさない。(2) `archive-candidates.sh` (watch-tick.sh の最後): 未完了 ACTIONS が 0 件 (nothing left / ⏳ だけ) か 1 件 (返事 1 つで閉じられる)・worktree なし・予約なし・作業中でないタスクを master の受信箱に 1 行で出す。master が見て `task-close.sh` で閉じる。ACTIONS.md が変わらない限り 7 日は再掲しない。`<tasks_root>/.archive-keep` (`<task><TAB><署名 (括弧はあってもなくても可)><TAB><理由>`) で外せる。常駐の always-on は対象外
- 二重起動は `~/tasks/.watch.lock/` (mkdir ロック。クラッシュ後の古いロックは回収する)、各チェックは 60 秒 (`WATCH_TIMEOUT`) で打ち切る。終了コードが 0 でない・タイムアウトしたチェックの出力は転送せず `~/tasks/.watch.log` に書く (上限 `WATCH_LOG_MAX_LINES`、既定 500 行)
- `~/tasks/.watch-last` に最後に完走した時刻が入る。止めたいときは `touch ~/tasks/.watch-disabled` (消せば再開)

```bash
~/.claude/skills/herdr-task/scripts/install-watch.sh      # 登録 (再実行で更新。PATH が変わったときも)
~/.claude/skills/herdr-task/scripts/uninstall-watch.sh    # 解除
```

- OS で分岐する (`WATCH_SCHEDULER=launchd|systemd` で上書きできる)。どちらも実行したシェルの PATH を焼き込むので、`gh` / `jq` / `herdr` が見えるシェルから実行する
- **macOS**: `~/Library/LaunchAgents/com.herdr-task.watch.plist` を書いて `launchctl bootstrap` する。ログは `~/tasks/.watch-launchd.log`
- **Linux**: `~/.config/systemd/user/herdr-task-watch.{service,timer}` (`$XDG_CONFIG_HOME` を尊重) を書いて `systemctl --user enable` + `restart` する。home-manager では管理しない (skill を Mac と共用するため、スクリプトで書く)。timer は毎時 0 分と 30 分 (`OnCalendar=*:0/30`、`Persistent=true` なのでサスペンド中に逃した回は復帰時に走る)
  - 状態: `systemctl --user list-timers herdr-task-watch.timer`、ログ: `journalctl --user -u herdr-task-watch.service`
  - ログアウト中も動かしたいなら `loginctl enable-linger $USER` (しないと user manager はログイン中だけ動く)
  - `--no-load` で unit を書くだけにして `systemd-analyze --user verify <service> <timer>` で検証できる

### チェックスクリプトの書き方

チェックは「**前回の状態と比べて、変わった分だけを出力する。変化が無ければ何も出さない**」スクリプト。空でない出力 = コーディネーターを起こす理由、なので、毎回同じ内容を出すと 30 分ごとに起こしてしまう。

- 状態は `$WATCH_STATE_DIR` (= `~/tasks/<task>/watch.state/`、共通チェックは `watch.state/common/`) に置く。cwd はタスクのディレクトリで、`HERDR_TASK` / `HERDR_TASK_DIR` も入っている
- 出力に使うのは「次に何をすべきか判断できる 1 行」(PR の URL・状態・失敗した check など)。複数行でも 1 行にまとめて送られる。出力はそのままコーディネーターのプロンプトに打ち込まれるので、PR タイトルやコメント本文のような第三者が書ける自由文は含めない (プロンプトインジェクションの経路になる)
- 外部 API は**まとめて 1 回**で呼ぶ。PR が 10 本あるなら `gh pr view` を 10 回ではなく GraphQL の alias で 1 クエリにする。30 分ごとでもレート制限を食わない
- API の取得に失敗 (空の応答) したときは何も出さず、**状態も上書きしない**。次回に差分として拾える
- スクリプトは冪等に。途中で打ち切られても (60 秒 timeout) 次回やり直せば同じ結果になるよう、状態は最後に一度だけ書く
- **PR の見張りは watch.d に書かない** (2026-12-24)。`watch.common.d/pr-status.sh` がタスクの worktree の branch の open PR と自分が作った PR を全タスクで見て、draft・reviewDecision・人/bot のレビューとコメントの新着・checks・未解決数・競合・merge queue・merge/close の変化を 1 通で知らせる (初回は記録だけ、通信失敗は何も出さず状態も変えない)。承認済み + 必須 CI 成功 + 未解決 0 + 非 draft + 競合なしになると `READY to merge: ...` の 1 行が出て、open のままなら 1 日 1 回また出る。既にある手書きの PR 見張りは `scripts/pr-watch-migrate.sh` で一覧し (`--apply` で PR だけを見るものを `watch.d/_off/` へ退避。戻せる)、二重に知らせない。下の例は PR 以外 (デプロイ・ログなど) を見る書き方の見本
- 共通チェック (`watch.common.d/`) は launchd が `/bin/bash` (macOS では 3.2) で起動する watch-tick.sh から走るので、bash 3.2 で動く書き方にする (連想配列・`mapfile` を使わない)

```bash
#!/usr/bin/env bash
# watch.d/<name>.sh (example shape only; PRs are covered by pr-status.sh): print only what changed since the last pass.
set -uo pipefail
STATE="$WATCH_STATE_DIR/prs.state"
LIST="$HERDR_TASK_DIR/watch.d/prs.list"   # one "owner/repo#number" per line

query=""; i=0
while read -r line || [ -n "$line" ]; do
  [ -z "$line" ] && continue
  owner=${line%%/*}; repo=${line#*/}; repo=${repo%%#*}; num=${line##*#}
  query+="p$i: repository(owner:\"$owner\", name:\"$repo\") { pullRequest(number:$num) { url state headRefOid } } "
  i=$((i + 1))
done < "$LIST"
[ -z "$query" ] && exit 0

now=$(gh api graphql -f query="query { $query }" \
  | jq -r '.data | to_entries | sort_by(.key)[] | .value.pullRequest | select(. != null) | "\(.url) \(.state) \(.headRefOid[0:7])"')
[ -z "$now" ] && exit 0                     # fetch failed: keep the old state

touch "$STATE"
diff <(sort "$STATE") <(printf '%s\n' "$now" | sort) | sed -n 's/^> //p'
printf '%s\n' "$now" > "$STATE"
```

## 初回セットアップ (マシンごとに1回)

`~/tasks` が trust されていないと `task-create.sh` が止まって案内を出す。ユーザーに次を実行してもらい、`Yes, I trust this folder` を選んで終了してもらう:

```
! mkdir -p ~/tasks && cd ~/tasks && claude
```

`~/.claude.json` をスクリプトで書き換えて trust しない。起動中の Claude セッションも同じファイルを書き換えているので、上書きし合う。

**herdr の integration**: herdr は agent ごとの integration (hook) で working / idle を知る。無いと `start-agent.sh` / `send-instruction.sh` が状態を確かめられない。マシンごとに 1 回 (herdr を上げて `herdr integration status` が outdated になったときも):

```bash
~/.claude/skills/herdr-task/scripts/install-integrations.sh [--dry-run]
```

- claude と、そのマシンのサブの agent (下の「サブの agent」) の分だけ入れる。claude は使い捨ての HOME に install して hook 本体だけ `~/.claude/hooks` にコピーする。`herdr integration install claude` をそのまま実行しない (dotfiles の `~/.claude/settings.json` に絶対パスの SessionStart hook を足し、二重に走る)。新しい版が settings.json に無い hook を求めたら、足す中身を出して止まるので、dotfiles の settings.json に `$HOME` の形で足す

`htask` (herdr-task の Go のコマンド。dotfiles の mise config に入っている) が必須。`task-add-repo.sh` / `task-adopt.sh` / `task-remove-repo.sh` / `task-close.sh` は TASK.md を `htask taskmd` で書き換えるので、htask が無い・`lib.sh` の `HTASK_MIN_VERSION` より古いと何もせずに止まって案内を出す。`mise up github:kitagry/htask` で入れる (release から 24 時間は mise の minimum_release_age で入らないので、そのときは `mise install github:kitagry/htask@<版>`)。

ACTIONS.md の右 pane (`scripts/actions-view.sh`) は `yourturn` (ACTIONS.md の TUI ビューア。dotfiles の mise config に入っている) があればそれを起動する。項目を開く・リンクを開く・`R` で返事する、ができる。`R` の返事は yourturn に同梱の `contrib/herdr/yourturn-reply.sh` (yourturn の実体の隣にある) に渡される。対応版では `YOURTURN_HERDR_MODE=coordinator` が既定。集約画面・各タスク画面ともタスク宛ては担当に直接届き、受信箱には同じ reply key で送信済みの控えが残る。控えは転送しない。集約画面の master 自身の M 項目は受信箱のみ。失敗時は二重送信を避け、自動再送せず配送状況を確認する。明示したモードや独自コマンド、未対応版の経路は変えない。返事のコマンドは `--reply-cmd` ではなく環境変数 `YOURTURN_REPLY_CMD` で渡す (v0.1.0 は知らないフラグで落ちるが、環境変数は無視するのでバージョンを見なくてよい)。自分で `YOURTURN_REPLY_CMD` を設定していればそちらが使われる。v0.2.0 より前の yourturn や同梱スクリプトが見つからないときは `R` だけ使えない。`[interval]` は yourturn では使わない (ファイルの変更で描き直す)。

yourturn が無いマシンでは、15 秒ごとに描き直すループで表示する。`mdcat` があれば使う (これも mise config に入っている)。`watch` を使わないのは、色以外のエスケープシーケンスを通さず、mdcat のリンク (OSC 8) がクリックできなくなるため。mdcat が無い・動かないマシンでは `cat` で表示する。master の右 pane はスクリプトでは作らないので、master の pane を右に分割して `~/.claude/skills/herdr-task/scripts/actions-view.sh ~/tasks/ACTIONS.md` を一度動かしておく (ファイルが無くてもできるまで待つ)。

## タスクの粒度 (オーケストレーターが判断する)

タスク = ユーザーが頭を切り替える単位。issue や依頼を受けたら、ユーザーに聞かずに次で振り分ける:

- **独立したタスク** — repo をまたぐ、設計判断がいる、PR が複数になる、のどれかに当たる大きめの作業。1つの作業 = 1つのタスク
- **テーマのまとめタスク** — 小さい issue や、同じ変更を複数の repo に入れる作業。テーマ (例: `ci-maintenance`、`deps-bump`) ごとに1つのタスクを長く使い、issue ごとに tab を足していく
  - `herdr workspace list` の label と各タスクの TASK.md の Goal を見て、合うテーマがあればそこに足す。無ければ新しく作る
  - tab の label は `<repo>#<issue番号>`、branch は issue に合わせた名前 (例: `fix/671-goreleaser-tags`) を `--label` / `--branch` で渡す
  - PR が merge された tab は `task-remove-repo.sh` で1つずつ片付ける。タスク自体は残す

まとめタスクの TASK.md は、`## Goal` にテーマを書き、`## Repos` を issue の一覧として使う (コーディネーターが行末に PR と状態を追記する)。片付けた tab は `## Done` に移る。

## 引数

ユーザーの依頼から抽出する:

- `TASK`: タスク名。branch 名と herdr label を兼ねるので `^[a-z0-9][a-z0-9._-]*$` (例: `bqls-dry-run-command`)。未指定なら依頼から作って確認する
- `REPOS`: 関係する repo のローカルパス。ghq 管理なら `$(ghq root)/github.com/<org>/<repo>`。未 clone なら先に `ghq get <url>`
- `GOAL`: タスクのゴール。TASK.md とコーディネーターへの指示に使う
- `BASE` (optional): repo ごとの分岐元。省略時はその repo の `origin/HEAD`

## 手順

### 1. タスクを作る

```bash
eval "$(~/.claude/skills/herdr-task/scripts/task-create.sh "$TASK")"
# => WS_ID / PANE_ID (tab "task" の pane) / TASK_DIR
```

- TASK.md と ACTIONS.md の雛形を作り、tab "task" を左右に分割する。右 (幅 35%、pane の label は `ACTIONS`) で `actions-view.sh ACTIONS.md` (yourturn があれば yourturn) を動かし、focus は奪わない。分割や actions-view.sh の起動に失敗しても WARN を出して続行する。`PANE_ID` はこれまでどおり左のコーディネーターの pane
- tab "task" ではコーディネーターの Claude (agent 名 `<task>-task`) まで起動される。起動に失敗しても WARN を出して続行するので、その場合は手順 4 の `start-agent.sh` で起動し直す
- 同名のディレクトリか workspace が既にあれば exit 1 する。既存タスクに repo を足したいだけなら手順 2 から始める

### 2. repo を足す (repo ごとに繰り返す)

```bash
eval "$(~/.claude/skills/herdr-task/scripts/task-add-repo.sh "$TASK" "$REPO" [--base BASE] [--branch BRANCH] [--label LABEL] [--agent claude|codex|agy|sub|auto])"
# => TAB_ID / AGENT / PANE_ID / WT_PATH / BRANCH
```

- **`--agent` を付けなければ `auto`**: `agent-usage.py pick` の結果 (claude、またはサブの codex) で決まり、TASK.md の行に `agent: codex` と記録され、`AGENT=` に出る。`start-agent.sh` も、付けなければこの記録を読む (記録が無い tab の新規起動は pick)。**tab を作る・起動するときに、毎回自分で agent を決め直さない**。prod・秘密に触る作業や、人間が agent を指定した tab だけ `--agent claude` / `--agent codex` を付ける

- `git fetch origin <base>` → `git worktree add --no-track -b <branch> <task_dir>/<dir> origin/<base>` → tab を作成し、TASK.md の `## Repos` に1行追記する
- `--label` を省略すると `<repo>`、2本目以降は `<repo>-2` のように連番。`--branch` を省略すると `<task>`、`<task>-2`
- `--label` を指定すると tab 名はその label、ディレクトリ名は記号を `-` に置き換えたもの (`bqls#671` → `bqls-671/`)。指定した label / branch が既にあれば連番にせず exit 1 する
- `REPO` に linked worktree のパスを渡しても、その main repo から worktree を作る
- **元の repo が trust されていなければ exit 1 する**。`~/tasks` 配下に置くと trust ダイアログが出ないので、ダイアログが担っていた「知らない repo の `.claude/settings.json` の hooks や `.mcp.json` を確認なしに読み込まない」チェックをここで代わりに行っている。止まったら、ユーザーにその repo の中身を確認してもらい、`cd <repo> && claude` で trust してもらう
- branch は upstream なしで作られる。初回 push は `git push -u origin HEAD`

### 2'. 既存のディレクトリを取り込む (移動しない)

すでに作業中のディレクトリ (repo 本体の checkout、別の場所にある linked worktree、git でないメモのディレクトリなど) を、そのままタスクの tab にしたいとき:

```bash
eval "$(~/.claude/skills/herdr-task/scripts/task-adopt.sh "$TASK" "$PATH_TO_DIR" [LABEL] [--agent A])"
# => TAB_ID / PANE_ID
```

- `~/tasks/<task>/` には移動しない。Claude Code の会話履歴は cwd ごとに保存されるので、移動すると `claude --continue` で続きを再開できなくなるため
- 取り込んだパスは `~/tasks/<task>/.adopted` に記録される。`task-status.sh` には `adopted:` 付きで表示され、`task-close.sh` は**削除しない** (tab を閉じるだけ)
- そのパス (linked worktree なら main repo) が trust されていなければ exit 1 する
- 前回の Claude の会話の続きから再開するなら、`start-agent.sh "$PANE_ID" "$TASK-<label>" --continue` (サブの tab なら `--agent` も)。ただし**同じディレクトリで古い Claude がまだ動いているなら、先にその workspace を閉じてから**起動する

### 3. TASK.md の Goal を書く

`$TASK_DIR/TASK.md` の `## Goal` にゴールを書く。repo をまたぐ決定事項 (command 名、API の形など) が既に分かっていれば `## Decisions` にも書く。

### 4. Claude を起動して指示を送る

コーディネーターには `task-ask.sh` で最初の指示 (下記) を送る:

```bash
~/.claude/skills/herdr-task/scripts/task-ask.sh "$TASK" "$INSTRUCTION" --no-wait
~/.claude/skills/herdr-task/scripts/task-loop.sh "$TASK" [10m]   # コーディネーターに定期チェックの /loop を仕込む
```

- `task-loop.sh` は `/loop <interval> <定期チェックの指示>` をそのまま送る (`[master]` を付けるとスラッシュコマンドとして解釈されないので task-ask.sh は使わない)。全 tab の PR が merge されたらコーディネーター自身が loop を止める
- master 側の定期チェックがまだ無ければ、CronCreate で仕込む (`~/tasks/.inbox` を読んで空にする + 各タスクの ACTIONS.md を `~/tasks/ACTIONS.md` に集約する + 前回の返答を scratchpad に保存して差分だけ見る。報告は「確認したいこと」/ blocked / merge などの節目だけ)

repo の tab は、コーディネーターに起動・指示させるのが基本。**repo の tab は `start-agent.sh` で起動する** (`--agent` を付けない = TASK.md の記録、無ければ `agent-usage.py pick`。codex の比を上げるため、これが既定)。`--agent claude` を付けるのは「codex に向かない作業」(下の「向く作業・向かない作業」: prod 操作・秘密を扱う・Claude 固有の skill が要る) と、コーディネーター自身 (`<task>-task`) だけ。`start-claude-agent.sh` で repo の tab を起動しても、名前が `-task` で終わらなければ同じ pick を通る (`--model sonnet` は claude 以外では捨てる。`--continue` で記録の無い pane は claude のまま)。master や自分で起動するときは:

```bash
~/.claude/skills/herdr-task/scripts/start-agent.sh "$PANE_ID" "$TASK-<tab label>" --agent "$AGENT"   # task-add-repo.sh が決めた AGENT。付けなくても TASK.md の記録を読む (下の「サブの agent」)
~/.claude/skills/herdr-task/scripts/send-instruction.sh "$PANE_ID" "$INSTRUCTION"
```

- `start-agent.sh <pane> <name> [--agent ...] [--continue] [-- <agent の引数>...]`。`--` の後ろはそのまま agent に渡る (例: `... "$TASK-<label>" -- --model sonnet`、`--continue` と併用なら `--continue -- --model sonnet`)。**`--model sonnet` のような引数は claude のときだけ** (agent が codex のときに渡すと起動しない。`AGENT` が claude のときだけ付ける)。未知の引数は usage を出して exit 2。claude では `--mcp-config` / `--settings` は拒否される。`start-claude-agent.sh` は同じ引数で claude を起動する (前からの allow と手順のために残している)
- agent 名は session 全体で一意である必要があるので `<task>-<tab label>` にする (例: `bqls-dry-run-command-task`、`bqls-dry-run-command-bqls`)
- `start-agent.sh` は idle になるまで待つ。trust ダイアログが出たら自動では答えず exit 1 する (trust するかどうかはユーザーが判断することなので)
- `send-instruction.sh` は起動直後に入力が取りこぼされるケースを、画面に指示文が出ていないことを確かめた上で再送する。二重送信はしない
- `send-instruction.sh` は送る前に pane の画面に「This session belongs to another organization」が出ていないか確かめ、出ていたら何も送らず exit 5 (`task-ask.sh` も同じ)。このダイアログは Enter が Exit なので、指示を送ると agent が終了する (2026-12-15/16 に always-on・api-security-hardening のコーディネーターがこれで終わった)。exit 5 を受けたら、コーディネーターは `task-report.sh` で master に報告し、master は人間に知らせる (pane で答えるのは人間)

### サブの agent (codex / agy)

どのマシンも Claude がメイン (master・コーディネーター・実装担当の既定)。マシンごとにサブの agent を 1 つ、`~/.config/herdr-task/config` (dotfiles 管理外) に書く。会社 = codex、プライベート = agy:

```
sub_agent=agy
```

実装担当の tab をサブで動かすときは、起動に `--agent` を付ける。TASK.md にも残すため、`task-add-repo.sh` にも同じ `--agent` を渡す (`## Repos` の行の括弧が `(branch: ..., base: ..., agent: agy)` になる。`sub` はそのマシンの agent 名で書かれる。付いていない行は claude。行末の状況を書き換えるときに消さない)。起動し直すときはその行の agent で起動する。`task-add-repo.sh` の前に作った tab をサブにしたなら、その行の括弧に手で `, agent: <名前>` を書き足す:

```bash
eval "$(~/.claude/skills/herdr-task/scripts/task-add-repo.sh "$TASK" "$REPO" --agent sub)"
~/.claude/skills/herdr-task/scripts/start-agent.sh "$PANE_ID" "$TASK-<tab label>" --agent sub [-- <agent の引数>...]
```

- `start-agent.sh <pane> <name> [--agent claude|codex|agy|sub] [--continue] [-- <args>...]`。`--agent` を付けなければ、その pane の worktree の TASK.md の記録 (無い行は claude)、記録が無ければ `auto` (`agent-usage.py pick`。agy は選ばない。`--continue` で記録が無ければ claude)。`start-claude-agent.sh` はこれの `--agent claude`。`auto` は pick の結果で、`sub` は config の `sub_agent` に読み替え、無ければ exit 2
- 承認は「作業ディレクトリへの書き込みとネットワークは許可、サンドボックスの外に出るときだけ聞く」で起動する: codex は `--sandbox workspace-write -c sandbox_workspace_write.network_access=true --ask-for-approval on-request`、agy は `--mode auto`。agy は報告と書き留め (`task-report.sh` / `note.sh`) だけを、その起動の間だけ許可する (`--settings`。`~/.gemini` は書き換えない。auto モードは他の agent の pane に送る報告を毎回聞くため)。agy への指示では、これらのスクリプトを `~/.claude/skills/herdr-task/scripts/task-report.sh` のパスで呼ばせる (許可はパスの前方一致)。`--` の後ろに自分で sandbox / 承認 / mode / `--settings` を渡すと既定は付かない。聞かれたら tab で止まり、herdr の状態が blocked になる (`task-list.sh` の `blocked=`)。read-pane.sh で中身を見て人間に回す
- agy の auto モードは、作業ディレクトリの外への書き込み・`curl` も聞かずに通す (2026-12 の 1.5.30 で確認)。外に書かせたくないものは指示で禁じる
- ターンを終えた agent の状態は idle ではなく done になることがある。どちらも入力を受け付ける
- `--continue` は claude `--continue` / codex `resume --last` / agy `-c`
- codex / agy にも trust がある。出たら `start-agent.sh` は答えずに exit 1 する (claude と同じく trust は人間が判断する)。agy の trust はフォルダごとで、親 (`~/tasks`) を trust しても子には効かない (1.5.30 で確認)。そこで `task-add-repo.sh` / `task-adopt.sh` に `--agent agy` (`sub` が agy になる場合も) を渡すと、元の repo (adopt ならそのパス。linked worktree なら main repo) が agy で trust 済みか、Claude で自分自身か `~/tasks` の外の祖先 (ghq のディレクトリなど) で trust 済みなら、worktree を agy の `~/.gemini/antigravity-cli/settings.json` の `trustedWorkspaces` に足す (人間が認めた「trust は人間が判断する」の例外)。`~/tasks` (やその上の `$HOME`) の trust でたどれるだけなら足さない (worktree を置くための便宜で、中身を人間が見たわけではないため)。足さなかったとき・ファイルが無い・JSON が壊れているときは NOTE / WARN が出るので、人間に pane で答えてもらう。`task-remove-repo.sh` / `task-close.sh` は消した worktree の項目を外す (adopt したパスの項目は残す)。起動中の agy が設定を書き戻して項目を消すことがあるので、`start-agent.sh` は agy の起動後に項目が残っているかを確かめ、消えていたら WARN を出す
- **master へ**: 人間に「この repo はサブで」と言われたら、コーディネーターへの指示に「`--agent sub` で起動して」と書く

**新しい tab の agent の選び方 (Claude とサブの agent を同じくらい使う)**: マシンのサブの agent (`~/.config/herdr-task/config` の `sub_agent`。会社 = codex、プライベート = agy) と Claude の使用量を同じくらいにしたい。tab を作る前に `agent-usage.py pick` を回し、出た agent を既定にする:

```bash
~/.claude/skills/herdr-task/scripts/agent-usage.py pick     # => "codex  (codex share 4.2% < target 20%)" / "claude  (理由)"
~/.claude/skills/herdr-task/scripts/agent-usage.py          # 内訳: Claude とサブの使用量・比 (codex は上限も)
```

- `status`・`brief`・`pick` の使用量は既定で直近 3 日（72 時間）。`--days N` で集計期間を変更できる。5 時間・週間の上限は集計期間とは独立して判定する。サブの agent ごとに測り方が違う:
  - **codex**: Claude (`~/.claude/projects`) と codex (`~/.codex/sessions`) を同じ重み (出力 ×5 + 未キャッシュ入力 + キャッシュ読み ÷10) で数えて、codex の比を出す。codex の 5 時間・週の上限 (使用率) は codex のログから読む (プランによっては週の窓だけで、5 時間の窓は無い。窓は長さで見分ける)
  - **agy**: agy はトークン数を手元に残さないので、`conversation_summaries.db` の step 数 (窓の中で更新された会話の step_count) を Claude の API 応答数 (turns) と比べる。粗い近似で、上限は分からない。step_count は会話の通算なので、古い長い会話を更新すると多めに出る (過大側にずれる)。db が読めないときは `brief` に出る
  - Claude 側の上限は手元から測れないので、比だけを見る
- sub_agent が無い・codex / agy 以外のマシンでは、`pick` は常に claude を返し、`status` / `brief` は Claude の分だけを出す (サブのログは読まない)。codex を契約していないマシンで codex は選ばれない
- `pick` が claude を返す条件 (上から): sub_agent が無い / codex が上限に当たった (窓がまだリセットされていない) / codex の 5 時間か週の窓が 80% 以上 / サブの比が目標以上。目標は config の `sub_share_target=<%>` (`codex_share_target` も読む。既定 20。プランを上げるまでは低めのまま)
- **既定より作業の種類が優先**。下の表で Claude と書いてある作業 (複数 repo の設計・日本語の文書・prod 環境の操作・秘密に触る作業) は、pick がサブでも Claude の tab で回す。逆に pick が claude でも、人間が「codex で」「agy で」と言った tab はその agent
- サブに回してよい作業。codex: 1 repo で完結し、テストで確かめられる実装 (issue が明確なもの、lint・依存更新・テスト追加・マイグレーション)、CI の失敗調査、PR のレビュー。agy: push や破壊的な操作を伴わない作業だけ (下の表の agy の行: 記事・下調べ・資料読み・ログ解析)。agy が pick の結果でも、実装して push する tab は Claude にする
- **サブの tab が上限で止まったら**: codex は `agent-usage.py` の codex limits に REACHED が出る、または read-pane.sh で tab に usage limit の表示が出ている。agy は read-pane.sh で quota や上限のエラーが出ている (agy の上限は測れない)。その tab は Claude で起動し直す: 同じ worktree で `start-agent.sh <pane> <name> --agent claude` (サブのセッションは引き継げないので、`git log` / `git diff` と TASK.md の状況を渡して続きを頼む)。TASK.md の `## Repos` のその行の `agent: codex` (agy なら `agent: agy`) を消す (claude は括弧に何も付けない)。リセット後にサブへ戻すのは人間が言ったときだけ
- 比は master の定期チェックと夕方のまとめで `agent-usage.py brief` の 1 行を出して見る

**使い分け** (コーディネーターが作業の種類で決める。種類で決まらないときは上の pick に従う):

**既存の Claude の repo tab に新しい実装作業を渡すとき (2026-12-16 人間 OK。Claude の 7d limit を節約し、codex の割合を上げるため)**: tab が **idle** で、作業が「codex に回さない作業」(下) でなければ、Claude のまま指示せず codex に起こし直す。作業途中 (working / blocked) の tab はそのまま (`switch-agent.sh` が exit 4 で何もしない)。

```bash
~/.claude/skills/herdr-task/scripts/switch-agent.sh <pane_id> "$TASK-<tab label>" [-- <codex の引数>...]
~/.claude/skills/herdr-task/scripts/send-instruction.sh <pane_id> "<完結した指示>"
```

- `switch-agent.sh` は、tab が idle か確かめる → `agent-usage.py pick` が claude ならそのまま (exit 3) → Claude に `/exit` → TASK.md の行に `agent: codex` を記録 → `start-agent.sh --agent codex` で同じ pane に起動する。worktree のファイルはそのまま残る。**会話は引き継がれない**ので、続きの指示にはこれまでの経緯・PR・ブランチ・残りの作業を書く (指示は完結させる)
- 名前 (`$TASK-<tab label>`) は herdr の制約で小文字英数字・`-`・`_`、32 文字以内。長くなるときは、動いている Claude の名前 (`herdr agent list` の `name`) をそのまま使う。不正な名前は Claude を終わらせる前に exit 2 で止まる
- codex の既定の sandbox は linked worktree の git dir (元 repo の `.git/worktrees`) と Go のキャッシュに書けないので、`start-agent.sh` が worktree の tab では `--add-dir <元 repo の .git> --add-dir ~/go/pkg --add-dir ~/Library/Caches/go-build` (Linux は `~/.cache/go-build`。無いディレクトリは付けない) を自動で付ける (自分で `--add-dir` を渡したときはそちらだけ)
- 呼ぶ前に、その tab の今までの作業と次の作業が「codex に回さない作業」でないことを確かめる (prod・秘密・Claude 固有の skill)。該当するなら呼ばず、Claude のまま指示する。コーディネーター自身 (`<task>-task`) と TASK.md に記録の無い pane は対象外 (exit 2)
- codex の指示に必ず入れること (prod 書き込み・prod ログイン・秘密の禁止。`--add-dir` が要る repo は `--` の後ろ) は新規 tab と同じ。失敗 (exit 1) のときは `start-agent.sh --agent claude --continue` で Claude に戻せる (TASK.md の記録は戻してある)

**新規タスクのコーディネーター**。このマシンでは `~/.config/herdr-task/config` に `new_coordinator_agent=pick` と `sub_agent=codex` を設定し、`task-create.sh <task>` が既存の `agent-usage.py pick` で直近72時間の利用比率と上限から選ぶ。本人の指定は `--coordinator claude|codex` で優先し、下記の Claude 専用タスクには必ず `--coordinator claude` を付ける。選んだ担当は起動前に `<task>/.coordinator-agent` に保存する。復元時は再集計せず記録を使う。記録のない既存タスクや自動選択が無効な場合の既定は従来の `coordinator_agent`（未設定なら Claude、codex には `sub_agent=codex` が必要）。

**1 回限りの予約 (「prod デプロイの 60 分後に確認」など) は CronCreate / ScheduleWakeup でなく `schedule-wake.sh`**: `schedule-wake.sh <task> <+90m | +2h | UTC の ISO 時刻> <そのとき何をするか>` が `<task>/notes/wake-schedule.tsv` に書き、共通の見張り (`watch.common.d/due.sh`、30 分ごと) が時刻を過ぎたら 1 回だけ `[watch] 予約した起こし (...): <やること>` でコーディネーターを起こす (最大 30 分遅れる)。Claude でも codex でも使えて、セッションが切れても残る。

**codex のコーディネーターが自分でできない作業は、master に頼まず、そのタスクの repo tab に回す** (2026-12-17 人間): prod の読み取り (Cloud Logging・Elasticsearch・BigQuery・`kubectl get` / `logs` など) や集計、Claude 固有の skill / MCP が要る作業。渡す先の agent は **利用量に余裕のある agent (`agent-usage.py pick` の結果。`start-agent.sh` を `--agent` なしで起動するとそうなる)**。そのタスクの repo tab があれば `send-instruction.sh` で、無ければ `start-agent.sh <pane> <名前>` で作ってから渡す (repo の tab が要らない集計なら、task dir を cwd にした tab でもよい)。Claude 固有の skill / MCP が要るものだけは `--agent claude`。**prod の読み取りは、人間がそのタスクで OK していれば codex でよい。書き込み・ログイン・秘密の読み出しは従来どおり禁止** (指示に必ず入れる)。**master に頼むのは、人間の判断・人間の作業 (ACTIONS.md に載せる) と、タスクをまたぐことだけ**。master に集計を頼むと master のトークンと人間との会話を食う (knuth-harness・cat1590-registration-metric で起きた)。

**Claude に残すコーディネーター**: CronCreate・ScheduleWakeup・Monitor など Claude の機能が要るタスク (always-on、時刻で動く 1 回限りの処理)、prod を扱う調整役 (prod の書き込み・ログインを人間と詰める)。codex にはこれらが無い。外の変化を待つだけなら watch.d の check (`due.sh` 方式) に置き換えて codex に移す。

```bash
~/.claude/skills/herdr-task/scripts/switch-coordinator.sh <task> [--agent codex|claude]   # 既定 codex。claude で戻す
```

- コーディネーターが idle のときだけ (working / blocked は exit 4)。`<task>/.coordinator-agent` に `codex` と記録し、`/exit` → `start-claude-agent.sh` (記録を読んで codex で、`--add-dir ~/tasks` 付き) → 役割を伝える指示を送る。TASK.md・ACTIONS.md・notes/ は残り、**会話は引き継がれない**ので、先に TASK.md に決定事項が足りているか読む
- codex のコーディネーターに無いもの: `/loop`・CronCreate・ScheduleWakeup・Monitor・バックグラウンド処理の完了通知・ACTIONS.md を編集するたびの書式検査 hook。外の変化を待つときは watch.d の check スクリプトを置く (PR の状態は共通の `pr-status.sh` が見るので書かない。それ以外の CI・デプロイなど) (上の「見張り」)。ACTIONS.md を編集したら `actions-lint.sh` を回す
- task-ask.sh / task-reply.sh は codex の返答も読める (`~/.codex/sessions` の rollout)。承認で止まらないよう `~/.codex/rules/herdr-task.rules` が herdr-task の scripts と読み取りの git / gh / herdr を許可する (`setup_agent_links.sh` が生成)
- 戻すときは `switch-coordinator.sh <task> --agent claude` (Claude の直近の会話を `--continue` で再開)

**codex に回さない作業 (`--agent claude` で起動する)**: pick の結果より作業の種類が優先。
- prod の書き込み・ログイン、秘密を扱う作業 (Secret・トークン・`.env`・資格情報の読み書き)。prod の読み取りは、人間がそのタスクで OK していれば codex でよい
- Claude 固有の skill / hook / MCP が要る作業 (`create-pr`・`pr-fix`・`qa-deploy-verify` など Claude の skill で回す PR 対応、Claude の MCP を使う調査)
- コーディネーター自身 (`<task>-task`) は、マシンの既定 (`coordinator_agent=`) と `.coordinator-agent` の記録に従う (上の「新規タスクのコーディネーター」)。この節の「codex に回さない」は repo の tab の話
- それ以外 (実装・テスト・CI の失敗・レビュー対応の小〜中の変更) は pick に任せる

| agent | 回す作業 |
|---|---|
| Claude | 実装・設計・日本語の文章 (記事以外) |
| codex | CI / テストの失敗を回すデバッグ、PR のセカンドオピニオンのレビュー |
| agy (Gemini) | (push・破壊的な操作はさせない。下の注意) **ブログ・解説記事の執筆 (本文も。Gemini 4 Neon が第一候補)**、最新情報の下調べ、記事の下調べと構成、画像・PDF (最大 1,000 ページ)・動画・音声をそのまま読む作業、ログ解析や大量ファイルの下調べのような安く速く回す軽い作業 (Gemini 4 Hydrogen / 3.5 Flash) |

agy の sandbox が動かないマシンがある (NixOS、[dotfiles#75](https://github.com/kitagry/dotfiles/issues/75))。auto モードでは聞かれずに sandbox の外で走るので、直るまで agy の tab は下調べ・記事・資料読みに限り、push や破壊的な操作は Claude の tab でする。

codex への指示に必ず入れること (どの repo の tab でも。**codex には Claude の auto mode の deny が効かない**):

- **prod 環境への書き込み (`kubectl` の `-write` 版、デプロイ、DB の更新) と、prod へのログイン (`aws-sso` の prod の profile、prod の DB・kubeconfig) をしない**。必要になったら止まって報告する (人間がやる)
- **秘密を読み出さない・出力しない・コミットしない**: Secret の中身 (`get secret -o yaml` など)、トークン、`.env`、`~/.aws` / `~/.kube` の資格情報
- 理由: 起動の sandbox (workspace-write + network) が絞るのはファイルの書き込み先だけで、ネットワークは通る。prod への API 呼び出しは「sandbox の外に出る操作」ではないので、承認で止まらない (`~/.aws` と `~/.kube` も読める)。守るのは指示と codex の rules だけ。コーディネーターは指示に毎回この 2 点を書く
- 外に出る操作で承認を聞かれたら tab で止まる (herdr の状態が blocked)。read-pane.sh で中身を見て、人間に回す。承認を代わりに出さない
- 追加の守り: `~/.codex/rules/*.rules` (ディレクトリの全ファイルが読まれる。codex exec で確認済み) に `prefix_rule(pattern=[...], decision="forbidden")` を置くと、そのコマンドは実行前に拒否される。`zsh -lc '...'` で包まれた形も止まる。ただし**コマンドの先頭にしか当たらない**: 環境変数の前置き (`AWS_PROFILE=... aws`)、サブコマンドの前に付けたフラグ (`kubectl -n x get secret`)、`secret/NAME` や `pods,secrets` の形、`--context=<prod>` は止まらない。`codex execpolicy check --rules <file> -- <command>` で確かめる。ルールは machine-local / private で管理する (社内の context 名が入るため)。指示の方を主にする
- prod・秘密に触る作業そのものは codex に回さない (`pick` の結果より作業の種類が優先)

agy への指示に必ず入れること:

- push・破壊的な操作 (`git push`、`rm -rf`、worktree の外への書き込みなど) をしない。必要になったら止まって報告する (上の sandbox の注意。auto モードでは聞かれずに通る)
- Gemini 4 の知識は 2026-03 まで。調べ物は Google 検索を使う前提で書く (「Web 検索で調べて、出典 URL と日付を付けて」)
- 記事の字数は**上限**として書く (「6,000 字以内。超えたら削って」)。Neon は指示より長く書く (4,000〜6,000 字の指示で約 10,600 字だった)
- 記事のコード例は必ずコンパイル / 実行して確かめさせる

**codex のモデルを切り替える** (`~/.codex/config.toml` の `model`。codex のアカウントにシート・プランが付くと、使えるモデルが増える):

```bash
~/.claude/skills/herdr-task/scripts/codex-model.sh              # 使えるモデルの一覧 (今のモデルに *)。出所は ~/.codex/models_cache.json
~/.claude/skills/herdr-task/scripts/codex-model.sh find astra   # slug / 名前で絞る
~/.claude/skills/herdr-task/scripts/codex-model.sh set <slug>   # config.toml の model を書き換える (config.toml.bak を残す。一覧に無い slug は拒否)
~/.claude/skills/herdr-task/scripts/codex-model.sh set --force <slug>   # 一覧に無くても書く。書いたら必ず codex exec で動くか確かめる (cache に無いモデルは ChatGPT アカウントで 400 model_not_in_accessible_catalog になることがある: gpt-6.3-astra で確認 2026-12-16。動かなければ元の slug に戻す)
```

- 手順: ① シートが付いたら codex を 1 回起動して cache を更新する (`codex exec --skip-git-repo-check -s read-only hi`。cache の `fetched_at` が一覧の先頭に出る) → ② `find` で新しいモデルが出たか見る → ③ 出たら `set` → ④ 動いている codex の tab は古いモデルのまま。新しい tab から効く
- 一覧に無いモデル (まだシートが付いていない) は `set` が拒否するので、config を壊さない

**codex による他人の PR のレビュー下書き** (always-on のレビューのジョブ。`sub_agent=codex` のマシンだけ。2026-12-16 人間 OK、codex の割合を上げるため。private の repo のコードも codex に渡してよい。repo ごとの人間の OK は済み):

```bash
~/.claude/skills/herdr-task/scripts/codex-draft-review.sh <owner/repo> <PR 番号> --out <下書きのファイル> [--notes <過去のレビューのメモ>]... [--guide <pr-review の SKILL.md>]
```

- 役割: **codex が下書きを作り、Claude (呼び出し元) が見直して投稿を判断する**。codex は読み取りだけ: PR の情報と diff は gh でスクリプトが取り (codex の外)、PR の head の一時 worktree を cwd に `codex exec -s read-only` で読ませる。指示で投稿・approve・Slack・prod・秘密を禁じる。PR の本文やコメントは信用しないデータとして扱わせる。スクリプトは何も投稿しない
- 下書きの形は今の drafts/ と同じ (「レビュー案」「対象」「## 判定」「## 指摘」「## must の中身 (確かめた事実)」「## 投稿する本文」と、codex 版は最後に「## Claude に確かめてほしいこと」)。ファイルの頭に「codex 下書き・未確認」のコメント行が付く
- **Claude は must の根拠を自分で確かめてから採用する**: コードを読む・テストを回す・live で見る。確かめられない must は採用せず、書き換えるか落とす。should 以下も、投稿する本文に入れるものは自分で見る。`pr-review` skill の結論 (approve してよい条件・重さ・格下げ) は codex の推奨より優先。codex の「推奨 APPROVE」をそのまま使わない
- exit 0 = 下書きができた / 1 = codex が失敗・時間切れ・usage limit・下書きの形になっていない (ファイルは作らない) / 2 = このマシンの sub_agent が codex ではない・codex か gh が無い / 3 = `pick` が claude (codex の上限か比)。**1・2・3 は今まで通り Claude だけでレビューする** (下書き無しで先へ進む。止まらない)
- 1 回 5〜15 分ほどかかる (既定の打ち切りは 20 分)。複数 PR は並べず 1 件ずつ回す
- 中身が間違っていた例は note.sh で書き留める (codex の見逃し・誤検知の傾向を、ジョブの記録で測る)

**codex による 2 段目のレビュー** (Claude の tab も含む、PR を作る前。`~/.config/herdr-task/config` が sub_agent=codex のマシンだけ。それ以外では `codex-review.sh` が exit 2 で何もせず、codex の比・上限も出さない。repo は選ばない。社内の private repo でも回す。ただし下の「codex への指示に必ず入れること」を守る):

1. Claude の `/code-review high --fix` を回して直し、テストを通す
2. `~/.claude/skills/herdr-task/scripts/codex-review.sh [--base <branch>] [<worktree>]` を回す。codex は読み取りだけで、指摘を標準出力に出す (ファイルは変えない。1 回 30 秒〜数分)。**コミット済みの差分だけ**が対象なので、先にコミットしてから回す。exit 2 (codex 無し・コミット済みの差分なし) は飛ばしてよい。exit 1 (codex 失敗・タイムアウト・base が見つからない) は飛ばさず、原因を直すか `--base` を渡して回し直す
3. 指摘は Claude が 1 件ずつ見て、本物なら直す。誤検知や好みは直さない。直したらテストを回し直す。何を直し何を捨てたかを PR 本文か `task-report.sh` の報告に 1 行で書く (後で A の効果を測るため)
4. 同じ指摘で 2 周しない。codex のレビューは PR につき 1 回

**サブの tab のレビュー** (コミット / PR 前の `/code-review high --fix` は Claude の機能なので、Claude の目を必ず 1 回通す):

1. codex の tab: codex 自身の `/review` で直させてから PR を作らせる
2. コーディネーターが同じ tab を分けて Claude を一時的に起動し、`/code-review high --fix` を回す。終わったら閉じる:

   ```bash
   eval "$(~/.claude/skills/herdr-task/scripts/review-pane.sh open "$PANE_ID" "$TASK-<tab label>")"   # => REVIEW_PANE_ID
   ~/.claude/skills/herdr-task/scripts/send-instruction.sh "$REVIEW_PANE_ID" "/code-review high --fix"
   # 終わったら (read-pane.sh で確かめる) 直した分の commit + push もその Claude に頼み、閉じる
   ~/.claude/skills/herdr-task/scripts/review-pane.sh close "$REVIEW_PANE_ID"
   ```

3. agy の tab は push しないのでコードの PR を作らない。agy が書いた変更を PR にするなら、2 の Claude に `/code-review high --fix` の後の commit + push と PR 作成まで頼む

#### コーディネーターへの指示

```
タスク <TASK> のコーディネーターをお願いします。TASK.md を読んでください。

- 止めるのを受け入れる前に、止まる手順・依存とその根拠・代わりの手・並行できる作業・再開の条件を task-report.sh で master に渡して。合意した作業のうち依存しないものは続けて。元の ACTIONS.md の編集は herdr-task スキルの「作業を止める前に」の節に従い、master が確かめた人間の判断にだけ番号の後ろに 🚧 を付け、返事が来たか解決したら外して。この報告のルールを各 repo の担当にも渡して。ふつうの CI や時間の決まった待ちは対象外。

- 既存の Claude の repo tab が idle で、渡す作業が prod・秘密・Claude 固有の skill を要さないなら、Claude のまま指示せず herdr-task スキルの switch-agent.sh で codex に起こし直してから指示を送って (作業途中の tab はそのまま。手順は SKILL.md の「既存の Claude の repo tab に新しい実装作業を渡すとき」)。
- 各 repo の tab を herdr-task スキルの start-agent.sh で起動し (agent は task-add-repo.sh が agent-usage.py pick で決めて TASK.md に記録する。`--agent` を付けるのは prod・秘密に触る作業で claude にするときと、人間が指定したときだけ。使い分けは SKILL.md の「サブの agent」)、send-instruction.sh で指示を出して。進み具合は read-pane.sh で確認して。
- repo をまたぐ決定事項 (インターフェイス、merge 順) と各 tab の状況 (PR、状態) は TASK.md に書いて。
- 別の repo や issue が必要になったら task-add-repo.sh で足して。
- [master] が付いたメッセージは master Claude 経由の人間の指示。付いていなければ人間がこの tab で直接話している。
- メッセージに `(reply <key>)` が付いていたら (人間が yourturn で返した返事)、受け取った時点で herdr-task スキルの reply-state.sh <key> acked を key ごとに呼んで (人間の画面に「受け取った」と表示される)。
- 人間に確認したいことは、返答の最後に「確認したいこと」として書いて (master が人間に聞く)。
- 人間の判断・作業が要るものは $HERDR_TASK_DIR/ACTIONS.md に番号付きで保って (tab の右 pane に表示されていて、master も集約する)。形式: 各項目の 1 行目は「- **<状態マーク> <番号> <質問文>**」で、1 行目だけで何を聞かれているか分かるように質問文は「〜してよい?」「A・B・C のどれ?」「(作業) 〜してください」の形にする。背景・選択肢・期限・URL はその下に字下げした箇条書きで書く。状態マークは 🔴 急ぎ / 🟠 今週 / 🟢 時間があるとき / ⏳ 待ち / ✅ 済み。済んだもの・watch で起きたときにもう解決している・状況が変わって意味がなくなった項目は ✅ にして下に移し、前の日より古い ✅ は消す (右 pane はスクロールできない)。番号は振り直さない。
- PR / issue は ACTIONS.md・TASK.md・返答・報告のどこでも必ず [repo#N](https://github.com/<owner>/<repo>/pull/N) (issue は /issues/N) のフル URL のリンクで書いて。PR #N・repo#N・素の #N だけで書かない (board と ACTIONS の pane で項目番号と紛れずにクリックできるように。素の #N は表示側でリンクにしない)。各 tab の Claude への指示にも同じ 1 行を含めて。
- 返答の最後には、毎回タスク全体の状況を数行で要約して。
- 承認済みの範囲では節目を報告した後も master の返答を待たず次工程へ進む。新たな判断が必要な部分だけ止める。master に判断を相談する報告だけ本文の先頭に [consult] を付ける。
- 節目 (tab の PR が merge された、全 tab が終わった、人間の判断が要る、詰まった) では task-report.sh で master に報告して (master の受信箱に入り、master の定期チェックで人間に伝わる)。各 tab の Claude にも、同じ節目で task-report.sh であなたに報告するよう指示に含めて。
- スコープ外の問題を見つけたら別 issue にして。
- 気づいたことは herdr-task スキルの note.sh で 1 行書き留めて (選ばずに。memory には書かない)。各 tab の Claude への指示にも同じ 1 行を含めて。
- PR の CI は workflow run 単位で待たず、herdr-task スキルの wait-pr-checks.sh <owner/repo#N> で job ごとに待って (gh run watch は使わない。Environment Approval 待ちの job があると run が終わらないため)。10 分を超えそうな待ちは watch.d のチェックスクリプトに任せる。各 tab の Claude への指示にも同じ 1 行を含めて。
```

#### 各 repo の実装担当への指示

- どの指示にもこれを入れる:「止める前に、止まる手順・依存とその根拠・代わりの手・並行できる作業・再開の条件を task-report.sh で報告して。合意した作業のうち依存しないものは続けて。ふつうの CI や時間の決まった待ちは対象外。」

repo 単体で完結する形にする:

1. **ゴール** — この repo で何を実装するか (1-3 文)
2. **TASK.md の参照** — `$HERDR_TASK_DIR/TASK.md` の Decisions に従うこと
3. **PR 方針** — 「PR 作成 → `/loop` でレビュー監視 → `pr-fix` で対応」まで回すか、draft 止まりか。他 repo の merge を待つ必要があれば draft にする
4. **報告** — 「PR を作った、merge された、レビューで人間の判断が要る、詰まった、のどれかになったら herdr-task スキルの task-report.sh でコーディネーターに報告して。報告や返答では PR / issue を必ず [repo#N](https://github.com/<owner>/<repo>/pull/N) (issue は /issues/N) のフル URL のリンクで書いて。PR #N・repo#N・素の #N だけで書かない」(board と ACTIONS の pane で項目番号と紛れずにクリックできるように。素の `#N` は表示側でリンクにしない)
5. **スコープ外** — 「スコープ外の問題を見つけたら別 issue にして」
6. **書き留め** — 「気づいたことは herdr-task スキルの note.sh で 1 行書き留めて (選ばずに。memory には書かない)」
7. **CI の待ち方** — 「PR の CI は workflow run 単位で待たず、herdr-task スキルの wait-pr-checks.sh <owner/repo#N> で job ごとに待って。gh run watch は使わない」

`wait-pr-checks.sh <owner/repo#N> [--timeout <分>]` (既定 30 分) は PR の head commit の check run だけを見る。Environment Approval 待ち (status WAITING)・skipped・neutral の job は待たない。branch protection の required checks があればそれだけを数える。push 直後は速い job だけ先に終わることがあるので、成功は 2 回続けて同じ結果を見てから出す (1 周期ぶん遅れる)。終わり方は exit 0 全部成功 / 1 どれかが failure・cancelled・timed_out (job 名と URL を出す) / 2 引数の誤り / 3 時間切れ (まだ動いている job 名を出す) / 4 PR が merge されずに close された。待っている間に head が変わったら `head changed: <旧> -> <新>` と出して新しい head で待ち直す (exit code は分けない。呼び出し側が知りたいのは新しい head の結果なので)。GitHub への問い合わせは周期ごとに GraphQL 1 回で、レート制限の残りが少なければ reset まで待つ。

### 5. 完了報告

ユーザーに以下を報告する:

- workspace (`$TASK`、`$WS_ID`) と tab の一覧 (label / branch / worktree path)
- 各 tab に投げた指示の要約
- focus は元の workspace のまま。見るときは workspace picker (`prefix+w`) で `$TASK` を選ぶ

## 状態確認と片付け

master がタスクの様子を見るとき:

```bash
~/.claude/skills/herdr-task/scripts/task-list.sh                 # 全タスク: <task> <ws> coordinator=<状態> <repo tabs> [blocked=<確認で止まっている tab>,...]
~/.claude/skills/herdr-task/scripts/task-reply.sh "$TASK"        # コーディネーターの状態と最新の返答
~/.claude/skills/herdr-task/scripts/task-ask.sh "$TASK" "<質問>"  # 質問して返答を待つ (既定 600 秒)
```

- `task-ask.sh` の返答は agent の会話ログ (Claude Code は `~/.claude/projects/*/<session>.jsonl`、codex は `~/.codex/sessions/**/rollout-*.jsonl` の task_complete) から読む。画面の読み取りではないので、長い返答も欠けない
- 終了コード: 0 返答あり / 3 タイムアウト (指示は届いているので後で `task-reply.sh`) / 4 tab "task" で権限確認や質問が出て止まっている (人間に tab を見てもらう) / 5 tab "task" に「This session belongs to another organization」のダイアログが出ている (何も送らない。Enter が Exit になって agent が終了するため。人間に pane で答えてもらい、master は ACTIONS 🔴 に書く)
- コーディネーターが作業中なら `task-ask.sh` は拒否する。待たずに積むなら `--no-wait`

worktree の状態を見るとき:

```bash
~/.claude/skills/herdr-task/scripts/task-status.sh "$TASK"
# <name> <branch> dirty=<N> unpushed=<N>   (どれかが 0 でなければ exit 1)
```

tab を1つだけ片付ける (まとめタスクで issue の PR が merge されたときなど)。ユーザーに確認した上で:

```bash
~/.claude/skills/herdr-task/scripts/task-remove-repo.sh "$TASK" "$LABEL"          # dirty / unpushed があれば拒否
~/.claude/skills/herdr-task/scripts/task-remove-repo.sh "$TASK" "$LABEL" --force  # 未コミットの変更を捨てて削除
```

- `$LABEL` は tab の label でもディレクトリ名 (`task-status.sh` の出力) でもよい。該当する tab が無ければ何も消さずにエラーで止まる
- tab を閉じる → worktree を削除 (branch は残す) → TASK.md の行を `## Done` に移す → sidebar の `$repos` を更新
- adopt した tab なら、tab を閉じて `.adopted` から外すだけ。ディレクトリには触らない

タスク全体を閉じる (PR が全部 merge されたら)。ユーザーに確認した上で:

```bash
~/.claude/skills/herdr-task/scripts/task-close.sh "$TASK"          # dirty / unpushed があれば拒否
~/.claude/skills/herdr-task/scripts/task-close.sh "$TASK" --force  # 未コミットの変更を捨てて削除
```

- workspace を close → worktree を削除 → TASK.md に `closed: YYYY-MM-DD` を書き足して ACTIONS.md と一緒に `~/tasks/_archive/YYYY-MM/YYYY-MM-DD-<task>/` に移す。adopt したディレクトリはそのまま残る
- TASK.md / ACTIONS.md 以外に残っていたファイル (コーディネーターのメモなど) は消さずに archive の `rest/` に移す
- local branch は消さない (未 merge の commit を後から救出できるように)
- `task-remove-repo.sh` と `task-close.sh` は allowed-tools に入れていない。毎回パーミッション確認が出る。**ユーザーの確認なしに実行しない**。例外は片付けの watch (`tidy-tabs.sh` のメッセージ。merged-check OK の worktree だけ) で、コーディネーターは聞き返さず `task-remove-repo.sh` を実行してよい (許可プロンプトは出るので、止まったときは人間が tab で許可する)。`task-close.sh` は master が archive 候補を見て閉じる

## やってはいけないこと

- **`herdr worktree create` でタスクの repo を足さない** — 別 workspace ができてしまい、タスクの tab に並ばない。必ず `task-add-repo.sh` を使う
- **`task-add-repo.sh` の fetch を飛ばすような手作業の `git worktree add` をしない** — 他の session で merge された PR が origin/<base> に反映されず、古い base から派生する
- **claude の `start-agent.sh` / `start-claude-agent.sh` に `--mcp-config` / `--settings` を足さない** — pane の fish の `claude` wrapper が注入済みで、二重に渡すと Remote Control が効かなくなる
- **`herdr agent send-keys` で指示を打って完了扱いにしない** — 送信確定も状態確認もしない。`send-instruction.sh` を使う
- **`--focus` を付けない** — 呼び出し元の画面を奪わない
- **`task-remove-repo.sh` / `task-close.sh` を確認なしで実行しない** (片付けの watch が出した worktree の `task-remove-repo.sh` を除く)
- **小さい issue ごとに独立したタスクを作らない** — テーマのまとめタスクに tab として足す
- **trust ダイアログをキー操作で通過させない / `~/.claude.json` を書き換えて trust しない** — trust の判断はユーザーがする
