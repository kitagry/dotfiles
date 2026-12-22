# Shared helpers for herdr-task scripts. Source it; do not execute.

# HERDR_TASKS_ROOT is overridable so a dry run can use a scratch directory
# without touching the real ~/tasks.
tasks_root() {
  printf '%s' "${HERDR_TASKS_ROOT:-$HOME/tasks}"
}

# Which scheduler install-watch.sh / uninstall-watch.sh drive: launchd on
# macOS, systemd elsewhere. WATCH_SCHEDULER overrides it so tests can exercise
# either branch on any OS.
watch_scheduler() {
  local s="${WATCH_SCHEDULER:-}"
  if [ -z "$s" ]; then
    case "$(uname -s)" in
      Darwin) s=launchd ;;
      *) s=systemd ;;
    esac
  fi
  case "$s" in
    launchd|systemd) printf '%s' "$s" ;;
    *) echo "ERROR: WATCH_SCHEDULER must be launchd or systemd (got: $s)" >&2; return 1 ;;
  esac
}

# Job names shared by install-watch.sh and uninstall-watch.sh.
WATCH_LAUNCHD_LABEL=com.herdr-task.watch
WATCH_SYSTEMD_UNIT=herdr-task-watch

systemd_user_unit_dir() {
  printf '%s/systemd/user' "${XDG_CONFIG_HOME:-$HOME/.config}"
}

# Machine-local settings, outside dotfiles: which sub agent this machine has
# (codex at work, agy at home) differs per machine.
herdr_task_config() {
  printf '%s/herdr-task/config' "${XDG_CONFIG_HOME:-$HOME/.config}"
}

# Prints the machine's sub agent (sub_agent=codex|agy in herdr_task_config).
# Prints nothing when it is not set; validating the value is resolve_agent's job.
sub_agent() {
  local f
  f=$(herdr_task_config)
  [ -f "$f" ] || return 0
  sed -n 's/^[[:space:]]*sub_agent[[:space:]]*=[[:space:]]*\([^[:space:]#]*\).*/\1/p' "$f" | tail -1
}

# agy keeps the folders it trusts in its own settings file, one entry per
# folder: trusting a parent (the tasks root) does not cover a worktree in it.
agy_settings_file() {
  printf '%s/.gemini/antigravity-cli/settings.json' "$HOME"
}

# Succeeds if <path> is in agy's trustedWorkspaces.
agy_is_trusted() { # <path>
  # any(), not index(): index() on a string value matches a substring.
  jq -e --arg p "$1" 'any(.trustedWorkspaces[]?; . == $p)' "$(agy_settings_file)" > /dev/null 2>&1
}

# Succeeds if the human may be spared agy's trust dialog for <path> (a task
# worktree or an adopted dir): its repo (the main repo of a linked worktree)
# is trusted by agy, or by Claude either itself or through an ancestor that
# neither contains nor sits inside the tasks root (a ghq dir, say). Claude's
# trust of the tasks root, or of $HOME above it, is only a convenience for
# placing worktrees there; nobody looked at what lands inside. So the tasks
# root and its ancestors never count, not even when <path>'s repo is one.
agy_trust_allowed() { # <path>
  local src common root a cands=()
  src=$(abs_path "$1") || return 1
  common=$(git -C "$src" rev-parse --path-format=absolute --git-common-dir 2> /dev/null || true)
  if [ -n "$common" ] && [ "$(basename "$common")" = ".git" ]; then
    src=$(dirname "$common")
  fi
  agy_is_trusted "$src" && return 0
  root=$(abs_path "$(tasks_root)") || return 1
  a="$src"
  while :; do
    if { [ "$a" = "$src" ] || ! path_within "$a" "$root"; } && ! path_within "$root" "$a"; then
      cands+=("$a")
    fi
    [ "$a" = / ] && break
    a=$(dirname "$a")
  done
  [ "${#cands[@]}" -gt 0 ] || return 1
  # One jq run for all candidates: ~/.claude.json can be megabytes.
  jq -e '(.projects // {}) as $pr | any($ARGS.positional[]; $pr[.].hasTrustDialogAccepted == true)' \
    "$HOME/.claude.json" --args "${cands[@]}" > /dev/null 2>&1
}

# Adds <path> to agy's trusted folders when agy_trust_allowed, and otherwise
# tells the human to answer agy's trust dialog in the pane.
agy_trust_if_allowed() { # <path>
  if agy_trust_allowed "$1"; then
    agy_trust_path "$1"
  else
    echo "NOTE: the repo of $1 is trusted neither by agy nor by Claude outside the tasks root; agy will ask to trust it, answer it in the pane" >&2
  fi
}

# Succeeds if <path> is <dir> or inside it.
path_within() { # <path> <dir>
  [ "$1" = "$2" ] || [ "$2" = / ] || case "$1" in "$2"/*) true ;; *) false ;; esac
}

# Rewrites agy's settings file with the jq <filter> (given $p = <path>). agy
# rewrites the file itself while it runs, so it is read right before the
# write, written to a temp file beside it and renamed over it; the filter
# keeps every other entry and setting. Returns 1 when the file is missing, a
# symlink, not a JSON object, or the write fails, and leaves it alone.
agy_settings_update() { # <filter> <path>
  local f tmp
  f=$(agy_settings_file)
  [ -f "$f" ] && [ ! -L "$f" ] || return 1
  jq -e 'type == "object"' "$f" > /dev/null 2>&1 || return 1
  tmp=$(mktemp "$f.XXXXXX") || return 1
  # cp -p first so the rename keeps the file's mode; jq then overwrites the content.
  if cp -p "$f" "$tmp" && jq --arg p "$2" "$1" "$f" > "$tmp" && mv "$tmp" "$f"; then
    return 0
  fi
  rm -f "$tmp"
  return 1
}

# Adds <path> to agy's trustedWorkspaces so a new agy tab starts without the
# trust dialog. The human allowed this only when agy_trust_allowed; callers
# check that. On failure the tab still works and agy just asks, so it only warns.
agy_trust_path() { # <path>
  agy_is_trusted "$1" && return 0
  # Idempotent: agy may have added it between the check above and the write.
  agy_settings_update '.trustedWorkspaces = ((.trustedWorkspaces // []) | if any(.[]; . == $p) then . else . + [$p] end)' "$1" \
    || echo "WARN: could not add $1 to agy's trustedWorkspaces ($(agy_settings_file)); agy will ask to trust it in the pane" >&2
}

# Drops <path> from agy's trustedWorkspaces once its worktree is removed, so a
# later worktree at the same path is not trusted by accident. Quietly does
# nothing when it is not there or the file can't be read.
agy_untrust_path() { # <path>
  agy_is_trusted "$1" || return 0
  agy_settings_update '.trustedWorkspaces |= map(select(. != $p))' "$1" \
    || echo "WARN: could not remove $1 from agy's trustedWorkspaces ($(agy_settings_file))" >&2
}

# The agent a new tab should start with by default: what agent-usage.py pick says (it weighs the
# Claude / sub agent usage share and the sub agent's limits). Prints the agent; the reason goes
# to stderr. Any failure (no python3, a crash) means claude, which is always available.
pick_agent() {
  local out
  out=$("$(dirname "${BASH_SOURCE[0]}")/agent-usage.py" pick 2>/dev/null) || out=""
  case "${out%% *}" in
    # agy cannot push or do destructive things, so only the coordinator picks it, for work that
    # does not need that (articles, research); it is never the default of an implementer tab.
    agy) echo "agent: claude  (pick says agy, which is only chosen explicitly: --agent agy)" >&2; printf 'claude' ;;
    claude|codex) echo "agent: ${out}" >&2; printf '%s' "${out%% *}" ;;
    *) echo "agent: claude  (agent-usage.py pick gave no answer)" >&2; printf 'claude' ;;
  esac
}

# The agent recorded in a TASK.md line: "agent: <name>" inside the first parenthesised group
# ("(branch: ..., base: ..., agent: codex)"), not in the status text the coordinator appends
# after it. A line without it is a claude tab.
agent_of_line() { # <line>
  if [[ "$1" =~ \(([^()]*)\) ]]; then
    case ", ${BASH_REMATCH[1]}," in
      *", agent: codex,"*) printf 'codex'; return 0 ;;
      *", agent: agy,"*) printf 'agy'; return 0 ;;
    esac
  fi
  printf 'claude'
}

# The agent recorded for the tab whose worktree is <cwd>: "agent: <name>" in its line of the task's
# TASK.md (task-add-repo.sh / task-adopt.sh write it; a line without it is a claude tab). Prints
# nothing when <cwd> is not a recorded worktree. The task directory itself (the coordinator's cwd)
# is claude. An adopted directory (outside the tasks root) is found by its path in the TASK.md lines.
recorded_agent() { # <cwd>
  local cwd="${1%/}" root rel task dir_label line label f
  [ -n "$cwd" ] || return 0
  root=$(tasks_root)
  case "$cwd" in
    "$root"/*)
      rel=${cwd#"$root"/}
      task=${rel%%/*}
      if [ "$rel" = "$task" ]; then printf 'claude'; return 0; fi
      dir_label=${rel#*/}
      dir_label=${dir_label%%/*}
      [ -f "$root/$task/TASK.md" ] || return 0
      # "- `<label>`: <repo> (branch: ..., agent: codex)"; the worktree dir is the label with
      # characters outside [A-Za-z0-9._-] replaced by "-".
      while IFS= read -r line; do
        case "$line" in "- \`"*) ;; *) continue ;; esac
        label=${line#- \`}
        label=${label%%\`*}
        if [ "$(printf '%s' "$label" | sed 's/[^A-Za-z0-9._-]/-/g')" = "$dir_label" ]; then
          agent_of_line "$line"
          return 0
        fi
      done < "$root/$task/TASK.md"
      ;;
    *)
      for f in "$root"/*/TASK.md; do
        [ -f "$f" ] || continue
        while IFS= read -r line; do
          case "$line" in
            "- \`"*"\`: $cwd (adopted,"*) agent_of_line "$line"; return 0 ;;
          esac
        done < "$f"
      done
      ;;
  esac
}

# Resolves an --agent value (claude, codex, agy, sub for the machine's sub agent, or auto for
# pick_agent) to the agent to run. Returns 2 with a message when it can't, so callers can pass
# it on as an argument error.
resolve_agent() { # <agent>
  local a="$1"
  if [ "$a" = auto ]; then
    a=$(pick_agent)
  fi
  if [ "$a" = sub ]; then
    a=$(sub_agent)
    if [ -z "$a" ]; then
      echo "ERROR: no sub agent is set for this machine; put sub_agent=codex or sub_agent=agy in $(herdr_task_config)" >&2
      return 2
    fi
    case "$a" in
      codex|agy) ;;
      *) echo "ERROR: sub_agent in $(herdr_task_config) must be codex or agy (got: $a)" >&2; return 2 ;;
    esac
  fi
  case "$a" in
    claude|codex|agy) printf '%s' "$a" ;;
    *) echo "ERROR: --agent must be claude, codex, agy, sub or auto (got: $a)" >&2; return 2 ;;
  esac
}

# Oldest htask the scripts work with. htask only ever adds commands and flags,
# so a newer one is fine (design: release htask first, then change the skill).
# 0.5.0 brings `htask taskmd`, which edits TASK.md for the task-* scripts.
HTASK_MIN_VERSION=0.5.0
# The lint hook and the watch's lint check skip an older htask instead of
# stopping, so they keep their own, lower floor: 0.4.3 is the first that
# reports items without an ID, which the hook explains how to fix.
HTASK_LINT_MIN_VERSION=0.4.3

# Succeeds when <version> ("0.2.0", "v0.2.0", or a Go pseudo-version such as
# "0.2.1-0.20261127-abcdef") is at least <min>. A version that is not X.Y.Z
# (a local `go build` says "dev") counts as new enough: it is someone's own build.
version_at_least() { # <version> <min>
  local v="${1#v}" a b i
  v=${v%%[-+]*}
  [[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 0
  IFS=. read -r -a a <<< "$v"
  IFS=. read -r -a b <<< "$2"
  for i in 0 1 2; do
    ((10#${a[i]} > 10#${b[i]})) && return 0
    ((10#${a[i]} < 10#${b[i]})) && return 1
  done
  return 0
}

# Prints the installed htask's version ("0.2.0"); fails when htask is missing
# or broken (e.g. a mise shim with no version set for the cwd).
htask_version() {
  local v
  command -v htask > /dev/null || return 1
  v=$(htask version 2> /dev/null) || return 1
  printf '%s' "${v#htask }"
}

# Fails, saying how to update, unless htask >= HTASK_MIN_VERSION is installed.
# There is no fallback to the old bash code (design: one implementation only).
require_htask() {
  local v
  if v=$(htask_version) && version_at_least "$v" "$HTASK_MIN_VERSION"; then
    return 0
  fi
  echo "ERROR: these scripts need htask >= $HTASK_MIN_VERSION (found: ${v:-none})." >&2
  echo "  Run: mise up github:kitagry/htask" >&2
  echo "  Within 24 hours of a release, mise's minimum_release_age holds it back; then run: mise install github:kitagry/htask@$HTASK_MIN_VERSION" >&2
  return 1
}

task_dir() {
  printf '%s/%s' "$(tasks_root)" "$1"
}

validate_task_name() {
  # The task name doubles as the git branch name and the herdr label, so keep
  # it to characters that are safe in both.
  if ! printf '%s' "$1" | grep -Eq '^[a-z0-9][a-z0-9._-]*$'; then
    echo "ERROR: task name must match ^[a-z0-9][a-z0-9._-]*\$ (got: $1)" >&2
    return 1
  fi
}

# Prints the task the current pane belongs to. herdr-task gives a tab
# HERDR_TASK through `herdr tab create --env`, but panes respawned when herdr
# restores the session lose it (herdr's own HERDR_WORKSPACE_ID stays), so fall
# back to the workspace label when <tasks_root>/<label> is a task dir. Fails
# silently when the pane is not in a task: callers decide what that means.
current_task() {
  local label
  if [ -n "${HERDR_TASK:-}" ]; then
    printf '%s' "$HERDR_TASK"
    return 0
  fi
  [ -n "${HERDR_WORKSPACE_ID:-}" ] || return 1
  label=$(workspace_label "$HERDR_WORKSPACE_ID" 2> /dev/null)
  validate_task_name "$label" 2> /dev/null || return 1
  [ -d "$(task_dir "$label")" ] || return 1
  printf '%s' "$label"
}

# Prints the label of workspace <workspace_id> (empty if not found).
workspace_label() { # <workspace_id>
  herdr workspace list \
    | jq -r --arg w "$1" '.result.workspaces[] | select(.workspace_id == $w) | .label' \
    | head -1
}

# Prints the label of the tab that holds <pane_id> (empty if not found).
pane_tab_label() { # <workspace_id> <pane_id>
  local tab_id
  tab_id=$(herdr pane list --workspace "$1" \
    | jq -r --arg p "$2" '.result.panes[] | select(.pane_id == $p) | .tab_id' \
    | head -1) || return
  [ -n "$tab_id" ] || return 0
  herdr tab list --workspace "$1" \
    | jq -r --arg t "$tab_id" '.result.tabs[] | select(.tab_id == $t) | .label'
}

# Prints the workspace_id whose label equals the task name (empty if none).
find_task_workspace() {
  herdr workspace list \
    | jq -r --arg label "$1" '.result.workspaces[] | select(.label == $label) | .workspace_id' \
    | head -1
}

# Succeeds if Claude Code would open <path> without the trust dialog, i.e. the
# path or one of its parents has been accepted. Claude Code judges a linked
# worktree by its main repo, so that is checked too. Reads ~/.claude.json only:
# writing it races with running Claude sessions that rewrite the same file.
is_trusted() {
  local p common
  p=$(abs_path "$1") || return 1
  common=$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)
  if [ -n "$common" ] && [ "$(basename "$common")" = ".git" ] \
    && [ "$(dirname "$common")" != "$p" ] \
    && is_trusted "$(dirname "$common")"; then
    return 0
  fi
  while :; do
    if jq -e --arg p "$p" '.projects[$p].hasTrustDialogAccepted == true' "$HOME/.claude.json" > /dev/null 2>&1; then
      return 0
    fi
    [ "$p" = "/" ] && return 1
    p=$(dirname "$p")
  done
}

# Absolute, symlink-resolved path that may not exist yet. `realpath -m` does this
# on GNU but macOS's realpath has no -m, so resolve the deepest existing parent.
abs_path() {
  local p="$1" rest=""
  case "$p" in /*) ;; *) p="$PWD/$p" ;; esac
  while [ ! -d "$p" ]; do
    rest="/$(basename "$p")$rest"
    p=$(dirname "$p")
  done
  # Without this a dir we cannot cd into would yield "$rest" alone, a wrong path.
  p=$(cd "$p" && pwd -P) || return 1
  printf '%s%s' "$p" "$rest"
}

# Appends <line> at the end of the "## Repos" section of TASK.md, so entries
# stay in added order.
append_repo_line() {
  htask taskmd add-repo "$1" "$2"
}

# Reports the task's repo tabs as the workspace's $repos sidebar token
# ([ui.sidebar.spaces] rows in herdr's config.toml). Task workspaces sit in a
# non-git dir, so the built-in branch/git_status rows are empty for them.
# Display-only, so a failure is not fatal.
report_repos() {
  local ws_id="$1" repos
  repos=$(herdr tab list --workspace "$ws_id" \
    | jq -r '[.result.tabs[] | select(.label != "task") | .label] | join(" ")')
  herdr workspace report-metadata "$ws_id" --source herdr-task --token "repos=$repos" > /dev/null \
    || echo "WARN: failed to report \$repos for $ws_id" >&2
}

# Worktree dir name for a tab label: "bqls#671" -> "bqls-671".
label_dir() {
  htask taskmd dir-name "$1"
}

# Prints the label of the tab of <ws_id> that <name> refers to. <name> is a tab
# label or its worktree dir name (what task-status.sh prints), so
# "example#123" and "example-123" both resolve to "example#123". Fails with
# no output if no tab matches.
resolve_tab_label() {
  local ws_id="$1" name="$2" l found=""
  while IFS= read -r l; do
    if [ "$l" = "$name" ]; then
      printf '%s' "$l"
      return 0
    fi
    if [ -z "$found" ] && [ "$(label_dir "$l")" = "$name" ]; then
      found="$l"
    fi
  done < <(herdr tab list --workspace "$ws_id" | jq -r '.result.tabs[].label')
  [ -n "$found" ] || return 1
  printf '%s' "$found"
}

# Prints the label of the "- `<label>`: ..." line of TASK.md that <name> (a
# label or its worktree dir name) refers to. Used when the task has no open
# workspace, so there are no tabs to resolve against. Falls back to <name>.
resolve_task_line_label() {
  htask taskmd label "$1" "$2"
}

# Succeeds if <label> is already a tab of the task or its dir exists.
label_taken() {
  local dir="$1" ws_id="$2" label="$3" d
  # Exits rather than returns: an empty dir name makes every label look taken
  # ("$dir/" exists), so task-add-repo's search for a free one would never end.
  if ! d=$(label_dir "$label") || [ -z "$d" ]; then
    echo "ERROR: htask taskmd dir-name failed for label '$label'" >&2
    exit 1
  fi
  [ -e "$dir/$d" ] && return 0
  herdr tab list --workspace "$ws_id" \
    | jq -e --arg l "$label" '.result.tabs | any(.label == $l)' > /dev/null
}

# Moves the "- `<label>`: ..." line (and the indented lines under it) from
# "## Repos" to the end of "## Done" (created at the end of the file if missing).
move_repo_line_to_done() {
  htask taskmd done "$1" "$2"
}

# Label task-create.sh gives the ACTIONS.md view pane of the "task" tab.
ACTIONS_PANE_LABEL=ACTIONS

# Prints the coordinator pane id of the task's "task" tab (empty if none).
# The tab also holds the ACTIONS.md view pane, which is never the
# coordinator. Among the rest, the pane running an agent wins over list order;
# the first pane is the fallback before Claude starts or after it exits.
task_pane() {
  local ws_id tab_id
  ws_id=$(find_task_workspace "$1")
  [ -n "$ws_id" ] || return 0
  tab_id=$(herdr tab list --workspace "$ws_id" \
    | jq -r '.result.tabs[] | select(.label == "task") | .tab_id' | head -1)
  [ -n "$tab_id" ] || return 0
  herdr pane list --workspace "$ws_id" \
    | jq -r --arg t "$tab_id" --arg skip "$ACTIONS_PANE_LABEL" '
        [.result.panes[] | select(.tab_id == $t and .label != $skip)]
        | ((map(select(.agent != null)) + .)[0].pane_id) // empty'
}

# Prints the agent JSON object running in <pane> (empty if none).
pane_agent() {
  herdr agent list | jq -c --arg p "$1" '.result.agents[] | select(.pane_id == $p)' | head -1
}

# Only task creation may consult live usage. A legacy task without a record
# must keep its machine default when restored.
new_coordinator_agent() { # [explicit agent]
  local f mode
  if [ -n "${1:-}" ]; then printf '%s' "$1"; return; fi
  f=$(herdr_task_config)
  [ -f "$f" ] || return 0
  mode=$(sed -n 's/^[[:space:]]*new_coordinator_agent[[:space:]]*=[[:space:]]*\([^[:space:]#]*\).*/\1/p' "$f" | tail -1)
  if [ "$mode" = pick ] && [ "$(sub_agent)" = codex ]; then
    pick_agent
  fi
}

# The tidy checks run three times a day, at 09:30, 13:30 and 17:30 JST. This prints the id of the latest
# slot that has started ("<JST date>-0930" ...), empty before 09:30. A check keeps the id of the slot it
# finished and runs again only when the id changes, so a missed time runs at the next watch tick.
# TIDY_NOW="<YYYY-MM-DD> <HHMM>" overrides the clock (tests).
tidy_slot_id() {
  local d hm
  if [ -n "${TIDY_NOW:-}" ]; then
    d=${TIDY_NOW% *}; hm=${TIDY_NOW#* }
  else
    d=$(TZ=Asia/Tokyo date +%F); hm=$(TZ=Asia/Tokyo date +%H%M)
  fi
  hm=$((10#$hm))
  if [ "$hm" -ge 1730 ]; then echo "$d-1730"
  elif [ "$hm" -ge 1330 ]; then echo "$d-1330"
  elif [ "$hm" -ge 930 ]; then echo "$d-0930"
  fi
}

# The machine's default coordinator agent: codex when herdr_task_config says coordinator_agent=codex
# and sub_agent=codex (codex is installed for this machine), else claude.
coordinator_default() {
  local f v
  f=$(herdr_task_config)
  [ -f "$f" ] || { echo claude; return; }
  v=$(sed -n 's/^[[:space:]]*coordinator_agent[[:space:]]*=[[:space:]]*\([^[:space:]#]*\).*/\1/p' "$f" | tail -1)
  if [ "$v" = codex ] && [ "$(sub_agent)" = codex ]; then echo codex; else echo claude; fi
}

# The agent that runs a task's coordinator: what <tasks_root>/<task>/.coordinator-agent says
# (codex or claude, machine-local, not in git), else the machine's default.
coordinator_agent() { # <task>
  local f v=""
  f="$(tasks_root)/$1/.coordinator-agent"
  [ -f "$f" ] && v=$(tr -d '[:space:]' < "$f")
  case "$v" in
    # A codex record is honoured only where codex is the machine's sub agent.
    codex) if [ "$(sub_agent)" = codex ]; then echo codex; else echo claude; fi ;;
    claude) echo claude ;;
    *) coordinator_default ;;
  esac
}

# The instruction that tells a codex coordinator its role (it has not read SKILL.md and has no
# Claude-side hooks).
coordinator_role_prompt() { # <task>
  printf '%s' "[master] あなたはタスク $1 のコーディネーター (codex)。まず ~/.claude/skills/herdr-task/SKILL.md のコーディネーターの節と、この task の TASK.md・ACTIONS.md・notes/ を読んで状態をつかむ。人間・master への返答、ACTIONS.md、報告は日本語。prod 書き込み・prod ログイン・秘密読み出しはしない (人間がやる)。/loop・CronCreate・ScheduleWakeup は使えない: 外の変化を待つ見張りは watch.d の check スクリプトに置き、1 回限りの予約は schedule-wake.sh を使う。prod の読み取り・集計や Claude 固有の skill / MCP が要る作業は master に頼まず、この task の repo tab (agent は agent-usage.py pick。start-agent.sh を --agent なしで。Claude 固有のものだけ --agent claude) に send-instruction.sh で回す (prod の読み取りは人間がこの task で OK していれば codex でよい。書き込み・ログイン・秘密の読み出しは禁止と指示に入れる)。master に頼むのは人間の判断・作業とタスクをまたぐことだけ。承認済みの範囲では節目を報告した後も master の返答を待たず次工程へ進む。新たな判断が必要な部分だけ止める。master に判断を相談する報告だけ本文の先頭に [consult] を付ける。読み終えたら現状 3 行を task-report.sh で master に報告する"
}

# Writes the record. An empty <agent> removes it (back to the machine default).
set_coordinator_agent() { # <task> <claude|codex|"">
  local f
  f="$(tasks_root)/$1/.coordinator-agent"
  if [ -n "$2" ]; then printf '%s\n' "$2" > "$f"; else rm -f "$f"; fi
}

# Prints the transcript (.jsonl) of the agent in <pane>: Claude Code's under ~/.claude/projects,
# else codex's rollout under ~/.codex/sessions. Located by the session id herdr tracks. Empty if
# unknown, or before the session's first message (the file is created lazily).
# A codex pane can have no session id (its SessionStart hook did not report one): then the newest
# rollout started in the pane's cwd is used.
pane_transcript() {
  local info sid kind cwd f best=""
  info=$(pane_agent "$1")
  sid=$(printf '%s' "$info" | jq -r '.agent_session.value // empty')
  kind=$(printf '%s' "$info" | jq -r '.agent // empty')
  if [ -n "$sid" ]; then
    for f in "$HOME"/.claude/projects/*/"$sid".jsonl "$HOME"/.codex/sessions/*/*/*/rollout-*-"$sid".jsonl; do
      [ -f "$f" ] && printf '%s\n' "$f" && return 0
    done
    return 0
  fi
  [ "$kind" = codex ] || return 0
  cwd=$(herdr pane get "$1" 2> /dev/null | jq -r '.result.pane.cwd // empty')
  [ -n "$cwd" ] || return 0
  # Newest first; the first line of a rollout is session_meta with the cwd it started in. Only
  # interactive sessions (source "cli") count: `codex exec` runs and review / guardian subagents
  # write rollouts in the same cwd, and are often newer than the pane's own session.
  for f in $(ls -t "$HOME"/.codex/sessions/*/*/*/rollout-*.jsonl 2> /dev/null | head -50); do
    if [ "$(head -1 "$f" | jq -r 'select(.payload.source == "cli") | .payload.cwd // empty' 2> /dev/null)" = "$cwd" ]; then
      best="$f"
      break
    fi
  done
  [ -n "$best" ] && printf '%s\n' "$best"
  return 0
}

# Prints the text of the last assistant message in <transcript> that has
# text, looking only at lines after <skip_lines>. Reads a codex rollout (named
# rollout-*.jsonl) through its turn-completed events, which hold the final message of the turn.
last_assistant_text() {
  local file="$1" skip="${2:-0}"
  case "$(basename "$file")" in
    rollout-*)
      tail -n +"$((skip + 1))" "$file" \
        | jq -c 'select(.type == "event_msg" and .payload.type == "task_complete")
                 | .payload.last_agent_message | select(. != null and . != "")' 2> /dev/null \
        | tail -1 | jq -r .
      ;;
    *)
      # -c keeps each message on one line so `tail -1` picks a whole message.
      tail -n +"$((skip + 1))" "$file" \
        | jq -c 'select(.type == "assistant")
                 | [.message.content[]? | select(.type == "text") | .text] | join("")
                 | select(. != "")' 2> /dev/null \
        | tail -1 | jq -r .
      ;;
  esac
}

# Succeeds when the pane shows Claude Code's "This session belongs to another organization"
# dialog. Its default answer is Exit, so a message typed into the pane (Enter) ends the agent.
# The visible screen is read, since the dialog can sit above the recent rows.
# Only a line that starts with the phrase counts (after box-drawing / marker characters):
# the same words in a diff, a SKILL.md or an agent's reply on screen (this repo's own tabs
# show them) must not block every send to the pane.
pane_org_dialog() { # <pane>
  local screen
  # Read into a variable first: `grep -q` quitting early would SIGPIPE herdr and, under
  # pipefail, turn a match into "no dialog".
  screen=$(herdr pane read "$1" --source visible 2>/dev/null) || return 1
  printf '%s\n' "$screen" | grep -qiE '^[^[:alnum:]]*This session belongs to another organization'
}

# Writes "agent: <agent>" into the TASK.md line of the tab whose worktree is <cwd> (inside the
# first parenthesised group, replacing an earlier "agent: ..."; claude removes it). Mirrors
# recorded_agent's lookup. Fails (nothing written) when the tab has no line.
set_recorded_agent() { # <cwd> <claude|codex|agy>
  local cwd="${1%/}" agent="$2" root rel task dir_label f tmp line label done_=0 hit
  root=$(tasks_root)
  case "$cwd" in
    "$root"/*)
      rel=${cwd#"$root"/}; task=${rel%%/*}
      [ "$rel" != "$task" ] || return 1
      dir_label=${rel#*/}; dir_label=${dir_label%%/*}
      f="$root/$task/TASK.md"
      ;;
    *) f=""; for tmp in "$root"/*/TASK.md; do [ -f "$tmp" ] && grep -qF "\`: $cwd (adopted," "$tmp" && f="$tmp" && break; done ;;
  esac
  [ -n "$f" ] && [ -f "$f" ] || return 1
  tmp=$(mktemp) || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    hit=0
    if [ "$done_" -eq 0 ]; then
      case "$line" in
        "- \`"*)
          label=${line#- \`}; label=${label%%\`*}
          if [ -n "${dir_label:-}" ]; then
            [ "$(printf '%s' "$label" | sed 's/[^A-Za-z0-9._-]/-/g')" = "$dir_label" ] && hit=1
          else
            case "$line" in *"\`: $cwd (adopted,"*) hit=1 ;; esac
          fi
          ;;
      esac
    fi
    if [ "$hit" -eq 1 ] && [[ "$line" =~ ^([^\(]*\([^\)]*)\)(.*)$ ]]; then
      local inner=${BASH_REMATCH[1]} rest=${BASH_REMATCH[2]}
      inner=$(printf '%s' "$inner" | sed -E 's/, agent: (codex|agy)//')
      [ "$agent" = claude ] || inner="$inner, agent: $agent"
      line="$inner)$rest"
      done_=1
    fi
    printf '%s\n' "$line" >> "$tmp"
  done < "$f"
  if [ "$done_" -eq 1 ]; then cat "$tmp" > "$f"; rm -f "$tmp"; return 0; fi
  rm -f "$tmp"
  return 1
}
