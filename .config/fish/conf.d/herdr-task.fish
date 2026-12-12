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
