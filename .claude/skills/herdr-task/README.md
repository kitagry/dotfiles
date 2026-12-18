# herdr-task: running codex as the sub agent

The skill itself is in [SKILL.md](SKILL.md). This file is the checklist for a
machine whose sub agent is codex (the work machine). codex support was written
on a machine that has only Claude and agy, so none of the codex side has been
run yet. Go through it once and fix the scripts or SKILL.md where reality
differs.

## 1. Setup

1. Set the sub agent (machine-local, not in dotfiles):

   ```bash
   mkdir -p ~/.config/herdr-task
   echo 'sub_agent=codex' > ~/.config/herdr-task/config
   ```

2. Install the integrations, then check `herdr integration status` says
   `current` for both claude and codex:

   ```bash
   ~/.claude/skills/herdr-task/scripts/install-integrations.sh --dry-run
   ~/.claude/skills/herdr-task/scripts/install-integrations.sh
   herdr integration status
   ```

   - Check `git -C <dotfiles> status` is clean afterwards (the claude
     integration must not touch `~/.claude/settings.json`).
   - Note what `herdr integration install codex` wrote (`~/.codex/config.toml`
     hooks? `~/.codex/herdr-agent-state.sh`).

3. Trust: codex keeps per-project trust in `~/.codex/config.toml`
   (`[projects."<path>"] trust_level`). The human answers the dialog; scripts
   do not edit the file. Check whether trusting `~/tasks` once covers
   `~/tasks/<task>/<repo>` (start codex in a task worktree after
   `cd ~/tasks && codex`).

4. Model and effort are the human's call, in `~/.codex/config.toml` (not in
   dotfiles). Debugging and reviewing are what codex is for, so medium or
   higher effort is recommended.

## 2. Things to verify

`start-agent.sh --agent codex` starts codex with these arguments. Each one is
an assumption from `codex --help` (0.166.0), not something that has been run:

| Item | Assumed | Check |
|---|---|---|
| Sandbox | `--sandbox workspace-write` | Edits in the worktree go through without asking |
| Network | `-c sandbox_workspace_write.network_access=true` | `git push`, `gh pr create`, `curl` work from inside the sandbox |
| Approval | `--ask-for-approval on-request` | It asks only when it needs to leave the sandbox (e.g. writing `~/tasks/.inbox`? running `~/.claude/skills/herdr-task/scripts/task-report.sh`?) |
| Writes outside the worktree | — | `task-report.sh` / `note.sh` write under `~/tasks` and `~/notebook`; does that prompt every time? If so, consider `-c 'sandbox_workspace_write.writable_roots=[...]'` |
| `--continue` | `codex resume --last` followed by the flags above | The flags are accepted after `resume --last`, and it resumes the session of the pane's cwd |
| herdr state | integration `codex` | `herdr agent list` shows `idle` after startup, `working` during a turn, `blocked` on an approval prompt |
| Trust dialog | — | What does it say? `start-agent.sh` only detects Claude's and agy's; add codex's text to the `case` in `start-agent.sh` |
| Rules | `~/.codex/AGENTS.md` and `~/.codex/skills/herdr-task` (symlinks from dotfiles) | codex reports with `task-report.sh`, writes public repos in English, puts no session links in PRs |

## 3. Run one codex tab end to end

Use a throwaway task, not a real one:

```bash
S=~/.claude/skills/herdr-task/scripts
eval "$($S/task-create.sh codex-tab-test)"
eval "$($S/task-add-repo.sh codex-tab-test <some repo> --agent sub)"   # the TASK.md line gets ", agent: codex" in its (branch: ...)
$S/start-agent.sh "$PANE_ID" codex-tab-test-<label> --agent sub
$S/send-instruction.sh "$PANE_ID" "<a small change, then report with task-report.sh>"
$S/read-pane.sh "$PANE_ID" 60
```

Check:

1. `send-instruction.sh` confirms the prompt was received (the agent goes to `working`)
2. codex reports back with `task-report.sh` and the coordinator pane gets `[<label>] ...`
3. While codex waits on an approval prompt, `task-list.sh` / `read-pane.sh` make it visible
4. The review flow from SKILL.md: codex `/review` in its tab, then

   ```bash
   eval "$($S/review-pane.sh open "$PANE_ID" codex-tab-test-<label>)"
   $S/send-instruction.sh "$REVIEW_PANE_ID" "/code-review high --fix"
   $S/review-pane.sh close "$REVIEW_PANE_ID"
   ```

   The review pane opens to the right in the same worktree, Claude starts
   without a trust dialog, and closing it leaves the codex pane as it was.

Close the throwaway task with `task-close.sh codex-tab-test --force` (asks for
confirmation) and delete its branch.

### Restoring ACTIONS panes

At the first interactive fish prompt, the shell checks its own pane ID,
shell PID, ACTIONS label, workspace, tab and directory. A task viewer uses
`actions-view.sh`. The master workspace uses
`~/go/src/github.com/kitagry/master/bin/actions-pane.sh` so its rebuild loop
also resumes. The first shell of a newly created split gets
`HERDR_ACTIONS_CREATING=1` because task creation already starts its viewer.
Herdr drops split environment overrides when restoring panes.

Quitting the viewer leaves the shell available. The periodic watcher never
types into an existing pane. It reports shells that appear to have missed
restoration to the master inbox once per terminal and shell PID. A viewer
that ran and exited before the first check may also trigger this reminder.
If the server is still starting at login, the next tick checks again.
