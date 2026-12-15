#!/usr/bin/env python3
"""How much Claude and codex were used lately, and which agent a new tab should start with.

Both are weighted the same way, so the two numbers can be compared:
    weight = output * 5 + uncached input + cache reads / 10 (+ cache writes, Claude only)
Claude: ~/.claude/projects transcripts (each API response counted once).
codex:  ~/.codex/sessions rollouts (the last token_count of each session), plus the plan's
        limits that codex writes into them (5 hour and weekly used_percent).

usage:
  agent-usage.py [status] [--days 7] [--json]   both totals, codex's share and limits
  agent-usage.py brief [--days 7]               one line, for periodic checks and summaries
  agent-usage.py pick [--days 7]                prints "claude" or "codex" and why (exit 0)

pick decides the default agent of a new implementer tab, in this order:
  1. this machine's sub_agent is not codex          -> claude
  2. codex reached its limit (a window not yet reset) -> claude
  3. a limit window is >= 80% used                    -> claude
  4. codex's share of the last --days >= target       -> claude
  5. otherwise                                        -> codex
target is codex_share_target in ~/.config/herdr-task/config (percent, default 20; keep it low
until the codex plan is raised).

Test hooks: AGENT_USAGE_NOW (epoch seconds), CLAUDE_PROJECTS_DIR, CODEX_SESSIONS_DIR.
"""

import argparse
import json
import os
import re
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

LIMIT_NEAR = 80.0
DEFAULT_TARGET = 20.0


def now() -> float:
    return float(os.environ.get("AGENT_USAGE_NOW") or time.time())


def iso(ts: float) -> str:
    return datetime.fromtimestamp(ts, timezone.utc).strftime("%Y-%m-%dT%H:%M:%S")


def weight(out: int, uncached_in: int, cache_write: int, cache_read: int) -> int:
    return out * 5 + uncached_in + cache_write + cache_read // 10


def claude_usage(since: float) -> dict:
    root = Path(os.environ.get("CLAUDE_PROJECTS_DIR") or Path.home() / ".claude" / "projects")
    cutoff = iso(since)
    seen, t = set(), {"out": 0, "in": 0, "cache_write": 0, "cache_read": 0, "turns": 0}
    for f in root.glob("**/*.jsonl") if root.exists() else []:
        try:
            if f.stat().st_mtime < since:
                continue
            fh = f.open(errors="replace")
        except OSError:
            continue
        with fh:
            for line in fh:
                if '"usage"' not in line:
                    continue
                try:
                    rec = json.loads(line)
                except ValueError:
                    continue
                if not isinstance(rec, dict) or rec.get("type") != "assistant" or (rec.get("timestamp") or "") < cutoff:
                    continue
                msg = rec.get("message") or {}
                u = msg.get("usage")
                # One API response is written once per content block with the same usage.
                key = msg.get("id") or rec.get("requestId") or rec.get("uuid")
                if not isinstance(u, dict) or (key is not None and key in seen):
                    continue
                if key is not None:
                    seen.add(key)
                t["out"] += u.get("output_tokens") or 0
                t["in"] += u.get("input_tokens") or 0
                t["cache_write"] += u.get("cache_creation_input_tokens") or 0
                t["cache_read"] += u.get("cache_read_input_tokens") or 0
                t["turns"] += 1
    t["weight"] = weight(t["out"], t["in"], t["cache_write"], t["cache_read"])
    return t


def window_state(w: dict, at: float) -> dict:
    """A window whose reset time has passed holds nothing any more."""
    if not w:
        return {}
    resets = w.get("resets_at") or 0
    used = float(w.get("used_percent") or 0)
    return {
        "used_percent": 0.0 if resets and resets <= at else used,
        "window_minutes": w.get("window_minutes"),
        "resets_at": resets,
    }


def codex_usage(since: float) -> dict:
    root = Path(os.environ.get("CODEX_SESSIONS_DIR") or Path.home() / ".codex" / "sessions")
    cutoff = iso(since)
    t = {"out": 0, "in": 0, "cache_read": 0, "sessions": 0}
    newest_ts, newest_limits = "", None
    for f in root.glob("**/*.jsonl") if root.exists() else []:
        # A session file is written until its last turn, so mtime bounds what it can hold.
        try:
            if f.stat().st_mtime < since:
                continue
            fh = f.open(errors="replace")
        except OSError:
            continue
        # total_token_usage is cumulative for the whole session, so a session that began
        # before the cutoff is counted from the last total seen before it.
        base, last_total = {}, None
        with fh:
            for line in fh:
                if '"token_count"' not in line:
                    continue
                try:
                    rec = json.loads(line)
                    p = rec["payload"]
                    ts = rec.get("timestamp") or ""
                    rl_ = p.get("rate_limits")
                    info = p.get("info") or {}
                except (ValueError, KeyError, TypeError, AttributeError):
                    continue
                if rl_ and ts > newest_ts:
                    newest_ts, newest_limits = ts, rl_
                tot = info.get("total_token_usage")
                if tot:
                    if ts >= cutoff:
                        last_total = tot
                    else:
                        base = tot
        if last_total:
            def delta(key):
                return max((last_total.get(key) or 0) - (base.get(key) or 0), 0)
            cached = delta("cached_input_tokens")
            t["out"] += delta("output_tokens")
            t["in"] += max(delta("input_tokens") - cached, 0)
            t["cache_read"] += cached
            t["sessions"] += 1
    t["weight"] = weight(t["out"], t["in"], 0, t["cache_read"])
    at = now()
    rl = newest_limits or {}
    primary = window_state(rl.get("primary"), at)
    secondary = window_state(rl.get("secondary"), at)
    # reached_type is only meaningful while one of the windows is still running.
    reached = rl.get("rate_limit_reached_type")
    live = any(w and (w.get("resets_at") or 0) > at for w in (rl.get("primary"), rl.get("secondary")))
    t["limits"] = {
        "known": bool(newest_limits),
        "as_of": newest_ts,
        "plan": rl.get("plan_type"),
        "five_hour": primary,
        "weekly": secondary,
        "reached": reached if (reached and live) else None,
    }
    return t


def config_value(name: str) -> str:
    """Last `name=value` line of the herdr-task config (the same rule as lib.sh's sub_agent)."""
    cfg = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "herdr-task" / "config"
    found = ""
    try:
        for line in cfg.read_text().splitlines():
            m = re.match(r"\s*" + re.escape(name) + r"\s*=\s*([^\s#]*)", line)
            if m:
                found = m.group(1)
    except OSError:
        pass
    return found


def target_percent() -> float:
    try:
        return float(config_value("codex_share_target").rstrip("%"))
    except ValueError:
        return DEFAULT_TARGET


def sub_agent() -> str:
    return config_value("sub_agent")


def gather(days: float) -> dict:
    since = now() - days * 86400
    c, x = claude_usage(since), codex_usage(since)
    total = c["weight"] + x["weight"]
    share = 100.0 * x["weight"] / total if total else 0.0
    return {"days": days, "claude": c, "codex": x, "codex_share_percent": round(share, 1),
            "target_percent": target_percent()}


def pick(d: dict) -> tuple:
    if sub_agent() != "codex":
        return "claude", "this machine's sub_agent is not codex"
    lim = d["codex"]["limits"]
    if lim["reached"]:
        return "claude", f"codex reached its limit ({lim['reached']})"
    for name in ("five_hour", "weekly"):
        used = (lim[name] or {}).get("used_percent", 0)
        if used >= LIMIT_NEAR:
            return "claude", f"codex {name} limit is {used:.0f}% used"
    if d["codex_share_percent"] >= d["target_percent"]:
        return "claude", f"codex share {d['codex_share_percent']}% >= target {d['target_percent']:g}%"
    return "codex", f"codex share {d['codex_share_percent']}% < target {d['target_percent']:g}%"


def k(n: int) -> str:
    return f"{n / 1e6:.1f}M" if n >= 1e6 else f"{n / 1e3:.0f}k"


def limits_text(lim: dict) -> str:
    if not lim["known"]:
        return "limits unknown"
    parts = []
    for label, name in (("5h", "five_hour"), ("week", "weekly")):
        w = lim[name]
        if w:
            parts.append(f"{label} {w['used_percent']:.0f}%")
    if lim["reached"]:
        parts.append(f"REACHED ({lim['reached']})")
    return ", ".join(parts) or "limits unknown"


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("cmd", nargs="?", default="status", choices=["status", "brief", "pick"])
    ap.add_argument("--days", type=float, default=7)
    ap.add_argument("--json", action="store_true")
    a = ap.parse_args()
    d = gather(a.days)
    if a.cmd == "pick":
        agent, why = pick(d)
        print(f"{agent}  ({why})")
        return 0
    if a.json:
        print(json.dumps(d, indent=2))
        return 0
    c, x, days = d["claude"], d["codex"], f"{a.days:g}d"
    line = (f"agents {days}: codex {d['codex_share_percent']}% (target {d['target_percent']:g}%), "
            f"claude {k(c['weight'])} / codex {k(x['weight'])}, codex limits: {limits_text(x['limits'])}")
    if a.cmd == "brief":
        print(line)
        return 0
    print(line)
    print(f"  claude: out {k(c['out'])} in {k(c['in'])} cache_write {k(c['cache_write'])} "
          f"cache_read {k(c['cache_read'])} turns {c['turns']}")
    print(f"  codex:  out {k(x['out'])} in {k(x['in'])} cache_read {k(x['cache_read'])} sessions {x['sessions']}")
    print(f"  default for a new tab: {pick(d)[0]} ({pick(d)[1]})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
