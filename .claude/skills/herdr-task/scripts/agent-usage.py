#!/usr/bin/env python3
"""How much Claude and this machine's sub agent were used lately, and which agent a new tab
should start with. The sub agent is sub_agent in ~/.config/herdr-task/config: codex at work,
agy (antigravity) at home. No sub_agent (or anything else): only Claude is shown, and pick
always says claude.

Claude: ~/.claude/projects transcripts (each API response counted once).
codex:  ~/.codex/sessions rollouts (the last token_count of each session), plus the plan's
        limits codex writes into them (5 hour and weekly used_percent). Compared with Claude by
        one token weight: output * 5 + uncached input + cache reads / 10 (+ cache writes, Claude).
agy:    ~/.gemini/antigravity-cli/conversation_summaries.db keeps no token counts, so agy is
        measured in steps (its step_count per conversation changed in the window) against
        Claude's API responses ("turns"). That is a rough proxy, and agy's limits are unknown.

usage:
  agent-usage.py [status] [--days 3] [--json]   both totals, the sub agent's share (and limits)
  agent-usage.py brief [--days 3]               one line, for periodic checks and summaries
  agent-usage.py pick [--days 3]                prints the agent and reason, or exits 3 at the primary Codex limit

When both agent settings select Codex, only an exhausted limit blocks Codex. Otherwise:
  1. no sub agent (not codex / agy)                      -> claude
  2. codex reached its limit (a window not yet reset)    -> claude
  3. a codex limit window is >= 80% used                 -> claude
  4. the sub agent's share of the last --days >= target  -> claude
  5. otherwise                                           -> the sub agent
target is sub_share_target in the config (percent, default 20; codex_share_target is also read).
Keep it low until the codex plan is raised.

Test hooks: AGENT_USAGE_NOW (epoch seconds), CLAUDE_PROJECTS_DIR, CODEX_SESSIONS_DIR, AGY_DB.
"""

import argparse
import json
import os
import re
import sqlite3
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
    # An idle session can still hold the latest weekly limit after its usage ages out.
    scan_since = min(since, now() - 7 * 86400)
    for f in root.glob("**/*.jsonl") if root.exists() else []:
        try:
            if f.stat().st_mtime < scan_since:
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
    # Name the windows by their length, not by primary/secondary: a plan can have only a weekly
    # window (self_serve_business_prolite: primary = 10080 minutes, no secondary).
    primary, secondary = {}, {}
    for pos, w in (("primary", rl.get("primary")), ("secondary", rl.get("secondary"))):
        if not w:
            continue
        minutes = w.get("window_minutes")
        # Without a length (older logs), fall back to the position: primary = 5 hour, secondary = weekly.
        weekly = minutes >= 7 * 24 * 60 if isinstance(minutes, (int, float)) and minutes > 0 else pos == "secondary"
        if weekly:
            secondary = window_state(w, at)
        else:
            primary = window_state(w, at)
    # reached_type is only meaningful while one of the windows is still running.
    reached = rl.get("rate_limit_reached_type")
    windows = (rl.get("primary"), rl.get("secondary"))
    if reached in ("primary", "secondary") and config_value("primary_agent") == "codex":
        windows = (rl.get(reached),)
    live = any(w and (w.get("resets_at") or 0) > at for w in windows)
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
    for name in ("sub_share_target", "codex_share_target"):
        v = config_value(name)
        if v:
            try:
                return float(v.rstrip("%"))
            except ValueError:
                break
    return DEFAULT_TARGET


def sub_agent() -> str:
    a = config_value("sub_agent")
    return a if a in ("codex", "agy") else ""


def agy_usage(since: float) -> dict:
    """Steps of the conversations agy touched in the window. step_count is a conversation's
    lifetime total (the db keeps nothing per window), so an old long conversation that is
    touched again is counted whole: an overestimate, never an underestimate."""
    db = Path(os.environ.get("AGY_DB") or Path.home() / ".gemini" / "antigravity-cli" / "conversation_summaries.db")
    t = {"steps": 0, "conversations": 0, "weight": 0, "readable": True}
    try:
        con = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
        rows = con.execute("select step_count, last_modified_time from conversation_summaries").fetchall()
        con.close()
    except sqlite3.Error:
        # No db yet (agy never used) or a schema this script does not know: say so, do not show 0%.
        t["readable"] = db.exists() is False
        return t
    for steps, modified in rows:
        try:
            # "2026-12-15 13:42:00+09:00" or RFC 3339 ("Z"); a stamp without an offset is taken as UTC.
            when = datetime.fromisoformat(str(modified).strip().replace("Z", "+00:00"))
            if when.tzinfo is None:
                when = when.replace(tzinfo=timezone.utc)
        except ValueError:
            t["readable"] = False
            continue
        if when.timestamp() >= since:
            t["steps"] += int(steps or 0)
            t["conversations"] += 1
    t["weight"] = t["steps"]
    return t


def gather(days: float) -> dict:
    since = now() - days * 86400
    c = claude_usage(since)
    sub = sub_agent()
    d = {"days": days, "claude": c, "sub_agent": sub, "sub": None, "unit": "",
         "sub_share_percent": 0.0, "target_percent": target_percent()}
    # Without a sub agent there is nothing to compare with: do not read ~/.codex or ~/.gemini at all.
    if sub == "codex":
        x, base, unit = codex_usage(since), c["weight"], "tokens"
    elif sub == "agy":
        x, base, unit = agy_usage(since), c["turns"], "steps"
    else:
        return d
    total = base + x["weight"]
    d.update(sub=x, unit=unit, sub_share_percent=round(100.0 * x["weight"] / total, 1) if total else 0.0)
    return d


def pick(d: dict) -> tuple:
    name = d["sub_agent"]
    if not name:
        return "claude", "this machine has no sub agent (sub_agent is not codex or agy)"
    if name == "codex":
        primary = config_value("primary_agent") == "codex"
        fallback = None if primary else "claude"
        lim = d["sub"]["limits"]
        if lim["reached"]:
            return fallback, f"codex reached its limit ({lim['reached']})"
        for window in ("five_hour", "weekly"):
            used = (lim[window] or {}).get("used_percent", 0)
            if used >= (100 if primary else LIMIT_NEAR):
                return fallback, f"codex {window} limit is {used:.0f}% used"
        if primary:
            return "codex", "primary_agent=codex"
    share, target = d["sub_share_percent"], d["target_percent"]
    if share >= target:
        return "claude", f"{name} share {share}% >= target {target:g}%"
    return name, f"{name} share {share}% < target {target:g}%"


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
    ap.add_argument("--days", type=float, default=3, help="rolling usage window in days (default: 3, i.e. 72 hours)")
    ap.add_argument("--json", action="store_true")
    a = ap.parse_args()
    d = gather(a.days)
    if a.cmd == "pick":
        agent, why = pick(d)
        if agent is None:
            print(f"blocked: {why}", file=sys.stderr)
            return 3
        print(f"{agent}  ({why})")
        return 0
    if a.json:
        print(json.dumps(d, indent=2))
        return 0
    c, x, name, days = d["claude"], d["sub"], d["sub_agent"], f"{a.days:g}d"
    if x is None:
        print(f"agents {days}: claude {k(c['weight'])} (no sub agent on this machine)")
    elif name == "codex":
        print(f"agents {days}: codex {d['sub_share_percent']}% (target {d['target_percent']:g}%), "
              f"claude {k(c['weight'])} / codex {k(x['weight'])}, codex limits: {limits_text(x['limits'])}")
    else:
        print(f"agents {days}: agy {d['sub_share_percent']}% by steps (target {d['target_percent']:g}%), "
              f"claude {c['turns']} turns / agy {x['steps']} steps, agy limits unknown"
              + ("" if x["readable"] else " (agy db unreadable: the steps may be understated)"))
    if a.cmd == "status":
        print(f"  claude: out {k(c['out'])} in {k(c['in'])} cache_write {k(c['cache_write'])} "
              f"cache_read {k(c['cache_read'])} turns {c['turns']}")
        if name == "codex":
            print(f"  codex:  out {k(x['out'])} in {k(x['in'])} cache_read {k(x['cache_read'])} sessions {x['sessions']}")
        elif name == "agy":
            print(f"  agy:    steps {x['steps']} conversations {x['conversations']}")
        agent, why = pick(d)
        print(f"  default for a new tab: {agent or 'blocked'} ({why})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
