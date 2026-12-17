#!/usr/bin/env bash
# Starts an agent (Claude Code, Codex or Antigravity CLI) in an already-open
# pane and waits until it's idle (past its own startup and at the input prompt).
#
# Usage: start-agent.sh <pane_id> <agent_name> [--agent claude|codex|agy|sub|auto] [--continue] [-- <agent args>...]
#   <agent_name> must be session-wide unique; use "<task>-<tab label>".
#   --agent    which agent to run. Default: the agent recorded for this pane's worktree in
#              the task's TASK.md ("agent: ..."; none recorded = claude), else "auto": what
#              agent-usage.py pick says (claude, or this machine's sub agent while its
#              share and limits allow). Pass --agent claude for work that must not go to
#              codex (prod, secrets) and for the coordinator. "sub" is this machine's
#              sub agent, sub_agent=codex|agy in ~/.config/herdr-task/config
#              (machine-local, not in dotfiles); exits 2 when it is not set.
#   --continue resumes the latest session of the pane's cwd (claude --continue,
#              codex resume --last, agy -c).
#   Everything after `--` is passed through to the agent as-is.
#
# codex and agy start with the approval settings the task decided on: writes in
# the working directory and the network are allowed, and they ask only to go
# outside the sandbox (codex: workspace-write + network + on-request; agy:
# --mode auto, plus task-report.sh / note.sh allowed through --settings).
# Passing your own sandbox / approval / mode / --settings flags after `--`
# replaces these defaults.
#
# Readiness (idle) comes from herdr's integration for that agent; run
# install-integrations.sh once per machine, or this times out.
#
# claude only: do not pass --mcp-config/--settings after `--` (rejected below).
# The pane's shell is fish, whose `claude` wrapper function
# (~/.config/fish/functions/claude.fish) already injects --mcp-config and (on
# NixOS) --settings '{"remoteControlAtStartup": true}'. Passing them again
# duplicates the command line and Remote Control silently stops working
# (confirmed incident).
#
# `herdr agent start` right after a tab is created can race the new pane's shell
# still initializing (`agent_pane_busy`), and its exit code is not reliable for
# that case (observed exit 0 with an `.error` field), so this checks the JSON body
# and retries instead of trusting $?.
set -uo pipefail

usage() {
  echo "usage: $0 <pane_id> <agent_name> [--agent claude|codex|agy|sub|auto] [--continue] [-- <agent args>...]" >&2
  exit 2
}

if [ $# -lt 2 ]; then
  usage
fi

pane_id="$1"
name="$2"
shift 2

script_dir=$(dirname "${BASH_SOURCE[0]}")
source "$script_dir/lib.sh"

agent=""
use_continue=0
extra_args=()
while [ $# -gt 0 ]; do
  case "$1" in
    --agent)
      [ $# -ge 2 ] || usage
      if [ -n "$agent" ]; then
        echo "ERROR: --agent given twice" >&2
        usage
      fi
      agent="$2"
      shift 2
      ;;
    --continue)
      use_continue=1
      shift
      ;;
    --)
      shift
      extra_args=("$@")
      break
      ;;
    *)
      echo "ERROR: unknown argument: $1" >&2
      usage
      ;;
  esac
done
if [ -z "$agent" ]; then
  pane_cwd=$(herdr pane get "$pane_id" 2>/dev/null | jq -r '.result.pane.cwd // empty' 2>/dev/null || true)
  agent=$(recorded_agent "$pane_cwd")
  if [ -n "$agent" ]; then
    echo "agent: $agent  (recorded in TASK.md for $pane_cwd)" >&2
  elif [ -z "$pane_cwd" ]; then
    # The lookup failed: do not hand a recorded tab (or the coordinator) to a new pick.
    echo "WARN: could not read the cwd of pane $pane_id; using claude (pass --agent to choose)" >&2
    agent=claude
  elif [ "$use_continue" -eq 1 ]; then
    # Resuming a session of an unrecorded pane: the session is whatever ran there, never a new pick.
    agent=claude
  else
    agent=auto
  fi
fi
agent=$(resolve_agent "$agent") || exit 2
# start-claude-agent.sh runs implementer tabs through here with the pick; its args are Claude's.
if [ "$agent" != claude ] && [ "${HERDR_CLAUDE_ARGS_ONLY:-}" = 1 ] && [ ${#extra_args[@]} -gt 0 ]; then
  echo "NOTE: dropping the args after -- (they were written for claude): ${extra_args[*]}" >&2
  extra_args=()
fi
if [ "$agent" != claude ]; then
  echo "NOTE: $agent tab. Put in its instruction: no prod writes / prod logins / secret reads (Claude's auto-mode denies do not apply). Work that needs those or a Claude-only skill: start it with --agent claude" >&2
fi

has_arg() { # <pattern>... ; succeeds if any extra arg matches one of the patterns
  local a p
  for a in ${extra_args[@]+"${extra_args[@]}"}; do
    for p in "$@"; do
      # shellcheck disable=SC2254 # $p is a glob on purpose
      case "$a" in $p) return 0 ;; esac
    done
  done
  return 1
}

agent_cmd=()
case "$agent" in
  claude)
    # The fish `claude` wrapper already injects these; passing them again breaks Remote Control.
    for a in ${extra_args[@]+"${extra_args[@]}"}; do
      case "$a" in
        --mcp-config | --mcp-config=* | --settings | --settings=*)
          echo "ERROR: $a is injected by the fish claude wrapper; do not pass it" >&2
          exit 2
          ;;
      esac
    done
    [ "$use_continue" -eq 1 ] && agent_cmd+=(--continue)
    ;;
  codex)
    # resume is a subcommand, so it goes before the flags.
    [ "$use_continue" -eq 1 ] && agent_cmd+=(resume --last)
    if ! has_arg '-s' '--sandbox' '--sandbox=*' '-a' '--ask-for-approval' '--ask-for-approval=*' \
      '--full-auto' '--dangerously-bypass-approvals-and-sandbox' '--yolo' \
      'sandbox_mode=*' 'approval_policy=*'; then
      agent_cmd+=(--sandbox workspace-write -c sandbox_workspace_write.network_access=true --ask-for-approval on-request)
    fi
    # A linked worktree keeps its git dir in the main repo (.git/worktrees/...), outside the
    # workspace-write roots, so commit / fetch fail; Go's module and build caches are outside too.
    # Unless the caller chose its own --add-dir, allow those (not the whole home).
    if ! has_arg '--add-dir' '--add-dir=*'; then
      wt_cwd=$(herdr pane get "$pane_id" 2> /dev/null | jq -r '.result.pane.cwd // empty' 2> /dev/null || true)
      # No pane cwd = no answer: git -C . would inspect the caller's repo, not the pane's.
      if [ -n "$wt_cwd" ]; then
        common=$(git -C "$wt_cwd" rev-parse --path-format=absolute --git-common-dir 2> /dev/null || true)
        gitdir=$(git -C "$wt_cwd" rev-parse --path-format=absolute --git-dir 2> /dev/null || true)
        if [ -n "$common" ] && [ "$common" != "$gitdir" ]; then
          agent_cmd+=(--add-dir "$common")
          # Only caches that exist (macOS and Linux locations): a missing --add-dir path may stop codex.
          for d in "$HOME/go/pkg" "$HOME/Library/Caches/go-build" "$HOME/.cache/go-build"; do
            [ -d "$d" ] && agent_cmd+=(--add-dir "$d")
          done
        fi
      fi
    fi
    ;;
  agy)
    if ! has_arg '--mode' '--mode=*' '--dangerously-skip-permissions'; then
      agent_cmd+=(--mode auto)
    fi
    [ "$use_continue" -eq 1 ] && agent_cmd+=(-c)
    # Auto mode asks before task-report.sh (it types into another agent's pane),
    # which would stall every report. Let the report and the note through, like
    # Claude's allowed-tools. --settings lasts for this session only and never
    # writes ~/.gemini. Rules match a literal command prefix, so both the
    # absolute and the ~ form of the path are listed.
    if ! has_arg '--settings' '--settings=*'; then
      abs_dir=$(cd "$script_dir" && pwd)
      allow=()
      for f in task-report.sh note.sh; do
        allow+=("command($abs_dir/$f)" "command(~/.claude/skills/herdr-task/scripts/$f)")
      done
      agent_cmd+=(--settings "$(jq -cn '{permissions: {allow: $ARGS.positional}}' --args "${allow[@]}")")
    fi
    ;;
esac
agent_cmd+=(${extra_args[@]+"${extra_args[@]}"})
agent_args=()
if [ ${#agent_cmd[@]} -gt 0 ]; then
  agent_args=(-- "${agent_cmd[@]}")
fi

max_attempts=5
attempt=0
start_json=""
while [ "$attempt" -lt "$max_attempts" ]; do
  attempt=$((attempt + 1))
  # bash 3.2 (macOS /bin/bash) treats "${arr[@]}" of an empty array as unbound under set -u.
  start_json=$(herdr agent start "$name" --kind "$agent" --pane "$pane_id" ${agent_args[@]+"${agent_args[@]}"} 2>&1)
  if ! printf '%s' "$start_json" | jq -e '.error' > /dev/null 2>&1; then
    break
  fi
  if [ "$(printf '%s' "$start_json" | jq -r '.error.code' 2>/dev/null)" = "agent_name_taken" ]; then
    holder=$(printf '%s' "$start_json" | jq -r '.error.message' | grep -o 'pane_id=[A-Za-z0-9:]*' | head -1 | cut -d= -f2)
    # An earlier attempt already started it here.
    if [ "$holder" = "$pane_id" ]; then
      start_json='{}'
    fi
    break
  fi
  sleep 1
done

if printf '%s' "$start_json" | jq -e '.error' > /dev/null 2>&1; then
  echo "ERROR: herdr agent start failed after $attempt attempt(s)" >&2
  echo "$start_json" >&2
  exit 1
fi

# A trust dialog never reports idle (agy's reports blocked). For claude,
# task-create.sh / task-add-repo.sh only allow trusted paths, so seeing it means
# the pane's cwd is outside them; agy trusts each folder on its own.
# Fail fast instead of waiting out the timeout. Not answered automatically:
# accepting trust is the user's call.
case "$agent" in
  claude) trust_text="trust this folder" ;;
  agy) trust_text="Do you trust the contents of this project" ;;
  *) trust_text="" ;;
esac
for _ in $(seq 1 30); do
  # The visible screen, not the recent rows: a dialog drawn at the top of a tall
  # new pane is on screen but outside the last rows of recent output.
  if [ -n "$trust_text" ] && herdr pane read "$pane_id" --source visible 2>/dev/null | grep -qF "$trust_text"; then
    echo "ERROR: $agent is asking to trust the pane's directory; answer it in the pane" >&2
    if [ "$agent" = agy ]; then
      # Checked with agy 1.5.30: trusting a parent such as the tasks root does not cover it.
      echo "  agy keeps trust per folder. task-add-repo.sh / task-adopt.sh --agent agy add a trusted repo's worktree" >&2
      echo "  for you; otherwise the human answers it once per folder" >&2
    fi
    exit 1
  fi
  if pane_org_dialog "$pane_id"; then
    echo "ERROR: $agent shows 'This session belongs to another organization'; the human answers it in the pane" >&2
    exit 5
  fi
  # done (a turn ended, e.g. after --continue) is at the input prompt too.
  if herdr agent wait "$pane_id" --until idle --until done --timeout 2000 > /dev/null 2>&1; then
    # agy rewrites its settings file while it runs; if it wrote back a copy
    # older than the entry task-add-repo.sh added, the next start asks again.
    if [ "$agent" = agy ] && [ -f "$(agy_settings_file)" ]; then
      cwd=$(herdr pane get "$pane_id" 2> /dev/null | jq -r '.result.pane.cwd // empty')
      if [ -n "$cwd" ] && ! agy_is_trusted "$cwd"; then
        echo "WARN: $cwd is no longer in agy's trustedWorkspaces ($(agy_settings_file)); the next agy start there will ask again" >&2
      fi
    fi
    exit 0
  fi
done

echo "ERROR: agent did not become idle within 60s" >&2
"$script_dir/read-pane.sh" "$pane_id" >&2
exit 1
