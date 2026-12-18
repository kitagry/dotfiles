# herdr-task gives a task's tabs HERDR_TASK / HERDR_TASK_DIR through
# `herdr tab create --env`, but herdr respawns the panes without them when it
# restores a session. Restore them from the workspace label, so a Claude Code
# started here still sees $HERDR_TASK_DIR. Only inside herdr panes that lack
# them, so other shells start no process; any failure is ignored.
if test "$HERDR_ENV" = 1; and test -z "$HERDR_TASK"
    set -l script $HOME/.claude/skills/herdr-task/scripts/task-env.sh
    if test -x $script
        for kv in ($script 2>/dev/null)
            set -l parts (string split -m 1 = -- $kv)
            switch $parts[1]
                case HERDR_TASK HERDR_TASK_DIR
                    set -gx $parts[1] $parts[2]
            end
        end
    end
end

# Restored shells need the viewer only once. Exiting it must return to fish.
if status is-interactive; and test "$HERDR_ENV" = 1; and test -n "$HERDR_PANE_ID"; and test "$HERDR_ACTIONS_CREATING" != 1
    function __herdr_restore_actions_once --on-event fish_prompt
        functions -e __herdr_restore_actions_once
        set -l restore $HOME/.claude/skills/herdr-task/scripts/actions-restore.py
        if test -x "$restore"; and type -q herdr; and type -q python3
            "$restore" start $fish_pid
        end
    end
end
