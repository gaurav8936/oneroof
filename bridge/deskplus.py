"""ONR-94 · read-only Inbox, Flashback and capacity for the iPad desk."""
import datetime as dt
import json
import math
import subprocess
from bisect import bisect_left
from pathlib import Path
import re
import sqlite3
import time

import desk
import runplace


def obj(value):
    return value if isinstance(value, dict) else {}


def parse(raw):
    try:
        return json.loads(raw)
    except (ValueError, TypeError):
        return None


def rows(path, sql, args=()):
    db = None
    try:
        db = runplace._store(path)
        return [dict(r) for r in db.execute(sql, args)] if db else []
    except sqlite3.Error:
        return []
    finally:
        if db:
            db.close()


def stamp(value):
    try:
        if isinstance(value, (float, int)):
            return value if math.isfinite(value) else None
        return dt.datetime.fromisoformat(value.replace("Z", "+00:00")).timestamp()
    except (AttributeError, ValueError, OverflowError, OSError, TypeError):
        return None


HALTS = ("error:", "failed", "✗", "blocked", "cannot continue", "can't continue", "needs your approval",
         "need your approval", "sign in", "log in", "permission denied", "gate fail", "stopped:")


def plan_text(plan):
    blocks = [str(plan.get("objective") or "")]
    if plan.get("done_when"):
        blocks.append("Done when · " + str(plan["done_when"]))
    steps = plan.get("steps")
    for n, step in enumerate(steps if isinstance(steps, list) else [], 1):
        step = obj(step)
        who = " · ".join(str(step[k]) for k in ("agent", "account", "model") if step.get(k))
        lines = [f"{n}. {step.get('title') or 'Step'}", who, step.get("prompt")]
        if step.get("done_when"):
            lines.append("Done when · " + str(step["done_when"]))
        blocks.append("\n".join(str(line) for line in lines if line))
    for key in ("risks", "questions"):
        if isinstance(plan.get(key), list) and plan[key]:
            blocks.append(key.title() + "\n• " + "\n• ".join(map(str, plan[key])))
    return "\n\n".join(filter(None, blocks)) or "No plan steps saved on the Mac."


def inbox(store, board):
    live = {s["id"]: s for s in board if not s.get("exited")}
    # Decision.sessionId is the saved UUID. The phone addresses roofd by runtime ID.
    runtime = {str(s["uuid"]).lower(): sid for sid, s in live.items() if s.get("uuid")}
    cards = {}
    for d in rows(store, "SELECT * FROM decisions WHERE answered_at IS NULL ORDER BY asked_at,id"):
        sid = d.get("session_id")
        sid = runtime.get(str(sid).lower(), sid)
        if d.get("answer") is not None or sid not in live or sid in cards:
            continue
        pattern = str(d.get("pattern") or "")
        why = str(d.get("why") or "")
        if pattern.startswith("asked:"):
            kind, tier = "question", 1
        elif pattern.startswith("finished:"):
            kind, tier = "finished", 0 if any(w in why.lower() for w in HALTS) else 2
        elif pattern.startswith("ask:") and parse(d.get("choices_json")):
            kind, tier = "menu", 0
        else:
            kind, tier = "permission", 0
        cards[sid] = dict(id=sid, kind=kind, tier=tier, at=stamp(d.get("asked_at")),
                          title=str(d.get("command") or why or kind))
    for sid, s in live.items():
        if s.get("needsYou") and sid not in cards:
            cards[sid] = dict(id=sid, kind="waiting", tier=2, at=stamp(s.get("lastActive") or s.get("active")), title="Waiting for you")
    for row in rows(store, "SELECT id,json,updated FROM objectives"):
        o = obj(parse(row["json"]))
        if o.get("status") == "review" and isinstance(o.get("plan"), dict):
            key = "plan:" + str(row["id"])
            cards[key] = dict(id=key, kind="plan", tier=0, at=stamp(o.get("createdAt")) or stamp(row["updated"]),
                              title=str(o.get("title") or "Plan"), detail=plan_text(o["plan"]))
    return {"cards": sorted(cards.values(), key=lambda c: (c["tier"], -(c["at"] or 0)))}


def decided(store, ledger, days):
    out = desk.decided(ledger, days)
    out["sessions"] = []
    for d in rows(store, "SELECT * FROM decisions WHERE answered_at >= ? ORDER BY answered_at DESC LIMIT 200",
                  (time.time() - days * 86400,)):
        if stamp(d.get("answered_at")) is None:
            continue
        out["sessions"].append(dict(id=str(d["id"]), session=str(d.get("session_name") or d.get("session_id")),
                                    title=str(d.get("command") or d.get("why") or d.get("kind")),
                                    answer=str(d.get("chosen") or d.get("reply") or d.get("answer") or "Answered"),
                                    at=stamp(d["answered_at"])))
    return out


def field(expr, lo, hi):
    values = set()
    for term in expr.split(","):
        span, _, step = term.partition("/")
        bounds = [lo, hi] if span == "*" else list(map(int, span.split("-")))
        if step and len(bounds) == 1:
            bounds.append(hi)
        if len(bounds) > 2 or not lo <= bounds[0] <= bounds[-1] <= hi or int(step or 1) < 1:
            raise ValueError
        values.update(range(bounds[0], bounds[-1] + 1, int(step or 1)))
    return values


def missed(expr, runs, now):
    """LoopsV7Data: seven days, ten minutes' grace, five minutes early allowed."""
    if isinstance(expr, str) and expr.startswith("cron "):
        expr = expr[5:]
    if not runs or not isinstance(expr, str) or len(expr.split()) != 5:
        return []
    try:
        minutes, hours, days, months, weekdays = [field(x, *bounds) for x, bounds in zip(
            expr.split(), [(0, 59), (0, 23), (1, 31), (1, 12), (0, 7)])]
    except ValueError:
        return []
    start = max(now - 604800, runs[0] + 60)
    expected = []
    for offset in range(8):
        day = dt.datetime.fromtimestamp(start) + dt.timedelta(days=offset)
        day_ok = day.day in days
        weekday_ok = bool({day.isoweekday(), day.isoweekday() % 7} & weekdays)
        both = expr.split()[2] != "*" and expr.split()[4] != "*"
        if day.month in months and ((day_ok or weekday_ok) if both else (day_ok and weekday_ok)):
            for h in sorted(hours):
                for m in sorted(minutes):
                    t = day.replace(hour=h, minute=m, second=0, microsecond=0).timestamp()
                    if start <= t < now - 600:
                        expected.append(t)
    missing = []
    for i, t in enumerate(expected):
        gap = expected[i+1] - t if i+1 < len(expected) else 3600
        j = bisect_left(runs, t - 300)
        if j == len(runs) or runs[j] >= t + min(max(300, gap * .95), 5400):
            missing.append(t)
    return missing if missing and missing[-1] > runs[-1] else []


def loop_items(ledger, kit_list=None, now=None):
    out = desk.loop_items(ledger, limit=-1)
    out["alerts"] = []
    root = Path(ledger).parent
    now = now or time.time()
    history = {}
    for r in rows(ledger, "SELECT loop,started,result FROM runs WHERE started >= ? ORDER BY started",
                  (desk._iso_ago(8 * 86400),)):
        t = stamp(r["started"])
        if t and t >= now - 604800:
            history.setdefault(r["loop"], []).append((t, r["result"]))
    if kit_list is None:
        try:
            kit_list = obj(parse(runplace.kit(["list", "--json"]))).get("loops")
        except (ValueError, OSError, subprocess.SubprocessError):
            kit_list = []
    if not isinstance(kit_list, list):
        kit_list = []
    kit = {k["name"]: k for k in (kit_list or []) if isinstance(obj(k).get("name"), str)}
    names = set(kit) | {p.parent.name for p in root.glob("*/loop.json")}
    for name in sorted(names):
        if not re.fullmatch(r"[A-Za-z0-9._-]{1,80}", name) or name in (".", ".."):
            continue
        spec = obj(runplace._read_json(root / name / "loop.json"))
        st = obj(runplace._read_json(root / name / "state.json"))
        state = st.get("state")
        last, seen = stamp(st.get("lastRunAt")), stamp(st.get("failureSeenAt"))
        active = obj(obj(st.get("run")).get("active"))
        alert = dict(id=name, title=str(spec.get("title") or name), at=last or stamp(spec.get("createdAt")))
        if state == "failed" and (seen is None or (last and last > seen)):
            alert.update(kind="failed", detail=str(st.get("stopReason") or "Stopped at a limit"))
        elif state == "needsYou":
            alert.update(kind="asks", detail="The round’s agent waits for an answer in its terminal.",
                         session=str(active.get("runtimeId") or active.get("sessionId") or ""), at=stamp(active.get("started")) or last)
        else:
            k = kit.get(name, {})
            if state in ("running", "paused", "stopped", "failed") or not k.get("on", True):
                continue
            trigger = obj(spec.get("trigger"))
            at = obj(trigger.get("at"))
            cron = spec.get("externalSchedule") or trigger.get("cron")
            if at and not cron:
                cron = "%s %s * * *" % (at.get("minute"), at.get("hour"))
            if k.get("scheduler") != "roofd":
                cron = k.get("schedule") or cron
            runs = history.get(name, [])
            if not runs or runs[-1][1] in ("fail", "failed", "error"):
                continue
            missing = missed(cron, [r[0] for r in runs], now)
            if not missing:
                continue
            alert.update(kind="missed", detail="Missed %d scheduled runs · %s" % (len(missing), cron),
                         at=missing[0])
        out["alerts"].append(alert)
    return out


def flashback(support, date=""):
    root = Path(support) / "flashback/digest"
    days = sorted((p.stem for p in root.glob("*.json") if re.fullmatch(r"\d{4}-\d\d-\d\d", p.stem)), reverse=True)
    date = date or next(iter(days), "")
    digest = obj(runplace._read_json(root / (date + ".json"))) if date in days else {}
    items, by_id, sessions = [], {}, {}
    for row in rows(Path(support) / "sessions.sqlite", "SELECT json FROM sessions"):
        saved = obj(parse(row["json"]))
        if saved.get("herdrAgent"):
            for key in ("conversationPath", "conversationId", "id"):
                if saved.get(key):
                    sessions[str(saved[key])] = str(saved["herdrAgent"])
    for i in digest.get("items") if isinstance(digest.get("items"), list) else []:
        if not isinstance(obj(i).get("text"), str):
            continue
        sources = []
        for source in i.get("sources") if isinstance(i.get("sources"), list) else []:
            if not isinstance(source, dict):
                continue
            chip = {key: str(source.get(key) or "") for key in ("kind", "ref", "label", "url")}
            if chip["kind"] == "session":
                ref = chip["ref"]
                chip["ref"] = sessions.get(str(source.get("path"))) or sessions.get(ref.split(":")[-1], ref)
            sources.append(chip)
        items.append(dict(text=i["text"], section=str(i.get("section")), detail=str(i.get("detail") or ""),
                          sources=sources))
        by_id[str(i.get("id"))] = i["text"]
    heads = digest.get("headlines")
    highlights = [by_id[k] for k in heads if isinstance(k, str) and k in by_id] if isinstance(heads, list) else []
    return dict(days=days, date=date, items=items, highlights=highlights)


def codex(folder):
    try:
        files = sorted((folder / "sessions").rglob("*.jsonl"), key=lambda p: p.stat().st_mtime, reverse=True)
        fallback = None
        for p in files[:40]:
            with p.open("rb") as f:
                f.seek(max(0, p.stat().st_size - 524288))
                for line in reversed(f.readlines()):
                    if b'"rate_limits"' in line:
                        row = obj(parse(line))
                        limits = obj(row.get("payload")).get("rate_limits") or row.get("rate_limits")
                        if not isinstance(limits, dict):
                            continue
                        primary, secondary = obj(limits.get("primary")), obj(limits.get("secondary"))
                        if primary.get("used_percent") is None and secondary.get("used_percent") is None:
                            continue
                        updated = stamp(row.get("timestamp")) or p.stat().st_mtime
                        limit_id = (limits.get("limit_id") or "").lower()
                        if not limit_id or limit_id == "codex":
                            return limits, updated
                        if fallback is None:
                            fallback = (limits, updated)
        if fallback is not None:
            return fallback
    except OSError:
        pass
    return {}, None


def usage(support, home):
    now = time.time()
    by_name = {}

    def consider(name, five, week, updated):
        ts = stamp(updated) or 0
        if five is None and week is None:
            return
        cur = by_name.get(name)
        if cur is None or ts >= cur["_ts"]:
            by_name[name] = dict(name=name, five=five, week=week, stale=now - ts > 21600, _ts=ts)

    def add(name, limits, updated):
        def percent(key, alt):
            win = obj(limits.get(key) or limits.get(alt))
            reset = stamp(win.get("resets_at") or win.get("resetsAt"))
            if reset is not None and reset <= now:
                return None
            v = win.get("used_percentage", win.get("used_percent"))
            return max(0, min(100, v)) if isinstance(v, (float, int)) and math.isfinite(v) else None
        consider(name, percent("five_hour", "primary"), percent("seven_day", "secondary"), updated)

    for p in sorted((Path(support) / "usage").glob("*.json")):
        data = obj(runplace._read_json(p))
        add(p.stem, obj(data.get("rate_limits")), data.get("updated"))
    for folder in Path(home).glob(".codex*"):
        if re.fullmatch(r"\.codex(-\d+)?", folder.name):
            add("Codex" + folder.name[7:], *codex(folder))
    live = obj(runplace._read_json(Path(support) / "usage-live.json"))
    for item in live.get("seats") if isinstance(live.get("seats"), list) else []:
        row = obj(item)
        name = row.get("seat")
        if not isinstance(name, str) or not name:
            continue
        def live_pct(key, reset_key):
            reset = stamp(row.get(reset_key))
            if reset is not None and reset <= now:
                return None
            v = row.get(key)
            return max(0, min(100, v)) if isinstance(v, (float, int)) and math.isfinite(v) else None
        consider(name, live_pct("five_hour", "five_hour_resets"), live_pct("seven_day", "seven_day_resets"),
                 row.get("updated") or live.get("updated"))

    seats = [{k: v for k, v in s.items() if k != "_ts"} for s in by_name.values()]
    return dict(seats=sorted(seats, key=lambda s: -max(s["five"] or 0, s["week"] or 0)))


def home(board, ledger, support, user, issues=None):
    page = desk.home(board, ledger)
    page.update(usage(support, user))
    page["flash"] = flashback(support)
    stories = []
    for seat in page["seats"]:
        peak = max(seat["five"] or 0, seat["week"] or 0)
        if not seat["stale"] and peak >= 75:
            stories.append(dict(kind="seat", title="%s is at %.0f%%" % (seat["name"], peak),
                                detail="Check usage before starting another session.", place="sessions"))
    if issues:
        for issue in issues:
            if issue and re.search("review|block", issue.get("status") or "", re.I):
                stories.append(dict(kind="issue", title=issue["key"] + " · " + issue["title"],
                                    detail=issue["status"], place="work"))
                break
    if stories and page["lead"]["kind"] == "quiet":
        page["lead"] = stories.pop(0)
    page["stories"].extend(stories)
    return page
