#!/usr/bin/env python3
"""Start a restored viewer from its own shell. The periodic check only reports."""

import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(os.environ.get("HERDR_TASKS_ROOT") or Path.home() / "tasks")
MASTER = Path.home() / "go/src/github.com/kitagry/master"
SCRIPTS = Path(__file__).absolute().parent


def query(*args):
    reply = subprocess.check_output(
        ["herdr", *args], timeout=2, stderr=subprocess.DEVNULL
    )
    return json.loads(reply)["result"]


def labels():
    workspaces = {
        w["workspace_id"]: w.get("label")
        for w in query("workspace", "list")["workspaces"]
    }
    tabs = {
        (t["workspace_id"], t["tab_id"]): t.get("label")
        for t in query("tab", "list")["tabs"]
    }
    return workspaces, tabs


def viewer(pane, spaces, tabs):
    if pane.get("label") != "ACTIONS" or pane.get("agent"):
        return None
    ws = pane["workspace_id"]
    name = spaces.get(ws)
    tab = tabs.get((ws, pane["tab_id"]))
    cwd = Path(pane["cwd"]).resolve()
    if name == "master" and tab and cwd == MASTER.resolve():
        return [str(MASTER / "bin/actions-pane.sh")]
    if not name or not re.fullmatch("[a-z0-9][a-z0-9._-]*", name) or tab != "task":
        return None
    task = ROOT / name
    if (
        cwd == task.resolve()
        and (task / "TASK.md").is_file()
        and (task / "ACTIONS.md").is_file()
    ):
        return [str(SCRIPTS / "actions-view.sh"), str(cwd / "ACTIONS.md")]
    return None


def process(pane):
    return query("pane", "process-info", "--pane", pane["pane_id"])["process_info"]


ERRORS = (KeyError, TypeError, ValueError, OSError, subprocess.SubprocessError)


def start(pid):
    if Path.cwd() != MASTER.resolve() and Path.cwd().parent != ROOT.resolve():
        return
    for delay in (0, 0.2, 0.5):
        time.sleep(delay)
        try:
            pane = query("pane", "get", os.environ["HERDR_PANE_ID"])["pane"]
            if pane.get("label") and pane["label"] != "ACTIONS":
                return
            if not pane.get("label"):
                continue
            cmd = viewer(pane, *labels())
            if not cmd:
                continue
            # Nested shells and stale pane ids must not start another viewer.
            if (
                process(pane)["shell_pid"] != pid
                or Path(pane["cwd"]).resolve() != Path.cwd()
            ):
                return
            os.execv(cmd[0], cmd)
        except ERRORS:
            continue


def check():
    state = ROOT / ".actions-panes.json"
    previous = json.loads(state.read_text()) if state.exists() else {}
    spaces, tabs = labels()
    current = {}
    missing = []
    for pane in query("pane", "list")["panes"]:
        if not viewer(pane, spaces, tabs):
            continue
        key = pane["terminal_id"]
        try:
            info = process(pane)
            pid = info["shell_pid"]
            names = [p["name"] for p in info["foreground_processes"]]
            # Remember healthy shells as well. A later quit in that shell is intentional.
            if pid and ("yourturn" in names or previous.get(key) == pid):
                current[key] = pid
            elif (
                pid and pid == info["foreground_process_group_id"] and names == ["fish"]
            ):
                current[key] = pid
                missing.append(spaces[pane["workspace_id"]])
        except ERRORS:
            if key in previous:
                current[key] = previous[key]
    if missing:
        with (ROOT / ".inbox").open("a") as inbox:
            print(
                time.strftime("%F %T"),
                "master",
                "ACTIONS 表示の復旧を確認してください: " + ", ".join(sorted(missing)),
                sep="\t",
                file=inbox,
            )
    temp = state.with_suffix(".tmp")
    temp.write_text(json.dumps(current))
    temp.replace(state)


if __name__ == "__main__":
    if sys.argv[1:] == ["check"]:
        try:
            check()
        except ERRORS:
            sys.exit(1)
    elif len(sys.argv) == 3 and sys.argv[1] == "start":
        start(int(sys.argv[2]))
    else:
        sys.exit(2)
