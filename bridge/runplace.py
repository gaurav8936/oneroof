"""roof-bridge 0.12.0 · the iPad's RUN places (LAB-ONEROOF-IPAD v3): Loops, Trace and Ship.

Loops  (LAB-2871)  every loop the Mac knows: the kit's (`python -m ae.loops list --json` in the kit repo) and One Roof's own
                   (`<shared>/loops/<id>/loop.json` + state.json), each with its family, schedule, state, last result and
                   its last 7 days from the ledger. Actions as the Mac does them: Run now (kit: `ae.loops run <name>
                   --scheduled` in the background; One Roof: runRequested in state.json under the loop's .lock, roofd picks
                   it up on its 30 s tick), Pause / Resume / Stop (One Roof loops), On / Off (kit loops: `ae.loops on|off`),
                   and approve / reject a staged outcome (the ledger write `ae loops ledger --decide` makes). A commit or PR
                   outcome is approved only on the Mac (its approve runs the tests and the judge first).
Trace  (LAB-2872)  History: 30 days of key moments from sessions.sqlite (feed, history_events, decisions) with session names;
                   the action log (answered decisions, always-allow rules); Cost: the ledger's cost per loop and per day.
Ship   (LAB-2873)  the studio's systems (Acme Lab on localhost:8113 and saved ones): up or not, health, package, deploys.
                   Promote stays on the Mac (its gates: exams, trials, soak, approvals).
"""
import fcntl
import glob
import json
import os
import re
import sqlite3
import subprocess
import time
import urllib.request

HOME = os.path.expanduser("~")
FAMILIES = {"sentinel": "Watch", "prober": "Watch", "auditor": "Check", "judge": "Check", "reporter": "Report",
            "researcher": "Report", "writer": "Report", "fixer": "Improve", "refresher": "Improve", "learner": "Improve"}
ONE_ROOF_STATES = ("running", "waiting", "paused", "needsYou", "done", "failed", "stopped")
DECIDE_TO = ("approved", "rejected")


def family(kind):
    return FAMILIES.get((kind or "").strip().lower(), "Other")


def kit_repo(marker="kit/loops/catalog.json"):
    """Find a configured AE checkout or discover one in the workspace."""
    configured = os.environ.get("ONEROOF_AE_PATH")
    projects = os.environ.get("PROJECTS_ROOT", os.path.join(HOME, "Projects"))
    checkouts = sorted(glob.glob(os.path.join(projects, "*", "*")))
    for p in [configured, *checkouts]:
        if p and os.path.isfile(os.path.join(os.path.expanduser(p), marker)):
            return os.path.expanduser(p)
    return None


def kit_python(repo):
    venv = os.path.join(repo, ".venv/bin/python")
    return venv if os.path.exists(venv) else "/usr/bin/python3"


def kit(args, timeout=20, background=False):
    """`python -m ae.loops <args>` in the kit repo. Background: started and left running (a loop round can be long)."""
    repo = kit_repo()
    if not repo:
        raise ValueError("the ae kit is not on this Mac")
    cmd = [kit_python(repo), "-m", "ae.loops"] + args
    if background:
        subprocess.Popen(cmd, cwd=repo, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        return ""
    p = subprocess.run(cmd, cwd=repo, capture_output=True, timeout=timeout)
    if p.returncode != 0:
        raise ValueError((p.stderr or p.stdout).decode("utf-8", "replace").strip()[-300:] or "ae.loops failed")
    return p.stdout.decode("utf-8", "replace")


def yaml_field(path, key):
    """One top-level `key: value` from a loop's YAML (no YAML library on the stock python)."""
    try:
        with open(os.path.expanduser(path)) as f:
            for line in f:
                m = re.match(r"^%s:\s*(.+?)\s*$" % re.escape(key), line)
                if m:
                    return m.group(1).strip().strip("'\"")
    except OSError:
        pass
    return None


def _ledger(path, write=False):
    if not path or not os.path.exists(path):
        return None
    c = sqlite3.connect(path if write else "file:%s?mode=ro" % path, uri=not write, timeout=3)
    c.row_factory = sqlite3.Row
    return c


def week(ledger, days=7):
    """{loop: [{day, runs, failed, trial}]} for the last `days` days (oldest first), from the ledger's runs."""
    c = _ledger(ledger)
    if c is None:
        return {}
    since = time.strftime("%Y-%m-%d", time.localtime(time.time() - (days - 1) * 86400))
    out = {}
    try:
        for r in c.execute("SELECT loop, substr(started, 1, 10) AS day, mode, result FROM runs WHERE substr(started, 1, 10) >= ?", (since,)):
            d = out.setdefault(r["loop"], {})
            e = d.setdefault(r["day"], {"day": r["day"], "runs": 0, "failed": 0, "trial": 0})
            e["runs"] += 1
            if (r["mode"] or "live") != "live":
                e["trial"] += 1
            elif (r["result"] or "").lower() in ("fail", "failed", "error"):
                e["failed"] += 1
    finally:
        c.close()
    days_list = [time.strftime("%Y-%m-%d", time.localtime(time.time() - (days - 1 - i) * 86400)) for i in range(days)]
    return {loop: [d.get(day, {"day": day, "runs": 0, "failed": 0, "trial": 0}) for day in days_list] for loop, d in out.items()}


def staged_counts(ledger):
    c = _ledger(ledger)
    if c is None:
        return {}
    try:
        return {r["loop"]: r["n"] for r in c.execute("SELECT loop, COUNT(*) AS n FROM outcomes WHERE status = 'staged' GROUP BY loop")}
    finally:
        c.close()


def _read_json(path):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def one_roof_loops(root):
    """One Roof's own loops: folders with a loop.json."""
    out = []
    try:
        names = sorted(os.listdir(root))
    except OSError:
        return out
    for n in names:
        d = os.path.join(root, n)
        spec = _read_json(os.path.join(d, "loop.json"))
        if not isinstance(spec, dict):
            continue
        st = _read_json(os.path.join(d, "state.json")) or {}
        trig = spec.get("trigger") or {}
        out.append({"name": spec.get("id") or n, "title": spec.get("title") or spec.get("name") or n, "origin": "One Roof",
                    "engine": "roofd", "kind": spec.get("kind"), "family": family(spec.get("kind")), "goal": spec.get("goal"),
                    "schedule": trig.get("cron") or trig.get("when") or trig.get("kind") if isinstance(trig, dict) else str(trig),
                    "on": st.get("state") not in ("stopped", "paused"), "mode": "live", "state": st.get("state"),
                    "last": st.get("lastRunAt"), "result": None, "stopReason": st.get("stopReason"),
                    "pinned": bool(spec.get("pinned")), "canPause": True})
    return out


def loops(root, ledger, kit_list=None):
    """Every loop, One Roof's own first, then the kit's that are on, then the rest; each with its week and staged count."""
    rows = one_roof_loops(root)
    mine = {r["name"] for r in rows}
    if kit_list is None:
        try:
            kit_list = json.loads(kit(["list", "--json"])).get("loops", [])
        except (ValueError, OSError, subprocess.SubprocessError):
            kit_list = []
    for k in kit_list:
        if k.get("name") in mine:
            continue
        kind = yaml_field(k["path"], "kind") if k.get("path") else None
        st = _read_json(os.path.join(root, k["name"], "state.json")) or {}
        rows.append({"name": k["name"], "title": k.get("title") or k["name"], "origin": k.get("origin") or "Kit", "engine": "kit",
                     "kind": kind, "family": family(kind), "goal": yaml_field(k["path"], "goal") if k.get("path") else None,
                     "schedule": k.get("schedule"), "on": bool(k.get("on")), "mode": k.get("mode") or "",
                     "state": st.get("state"), "last": k.get("last"), "result": k.get("result"),
                     "stopReason": None, "pinned": False, "canPause": False})
    wk, staged = week(ledger), staged_counts(ledger)
    for r in rows:
        r["week"] = wk.get(r["name"]) or []
        r["staged"] = staged.get(r["name"], 0)
        r["failedThisWeek"] = sum(d["failed"] for d in r["week"])
    rows.sort(key=lambda r: (r["origin"] != "One Roof", not r["on"], -r["failedThisWeek"], r["name"]))
    return {"loops": rows, "kit": kit_repo() is not None}


def _update_state(root, name, change):
    """Change a One Roof loop's state.json under its .lock (as LoopStore.update does)."""
    d = os.path.join(root, name)
    if not os.path.exists(os.path.join(d, "loop.json")):
        raise ValueError("%s is not a One Roof loop" % name)
    with open(os.path.join(d, ".lock"), "a+") as lk:
        fcntl.flock(lk, fcntl.LOCK_EX)
        path = os.path.join(d, "state.json")
        st = _read_json(path) or {}
        change(st)
        tmp = path + ".tmp"
        with open(tmp, "w") as f:
            json.dump(st, f, indent=2, sort_keys=True)
        os.replace(tmp, path)
        return st


def act(root, name, action, kit_fn=None):
    """run | pause | resume | stop | on | off for one loop. Returns {name, action, state}."""
    kit_fn = kit_fn or kit
    if not re.match(r"^[A-Za-z0-9._-]{1,80}$", name or ""):
        raise ValueError("bad loop name")
    own = os.path.exists(os.path.join(root, name, "loop.json"))
    if action == "run":
        if own:
            def run(st):
                st["runRequested"] = True
                if st.get("state") not in ("running", "waiting", "needsYou"):
                    st["state"] = "waiting"
            return {"name": name, "action": action, "state": _update_state(root, name, run).get("state")}
        kit_fn(["run", name, "--scheduled"], background=True)
        return {"name": name, "action": action, "state": "started"}
    if action in ("on", "off"):
        if own:
            raise ValueError("on/off is for kit loops; use pause or stop")
        kit_fn([action, name])
        return {"name": name, "action": action, "state": action}
    if not own:
        raise ValueError("pause, resume and stop are for One Roof's own loops; a kit loop is switched on or off")
    if action == "pause":
        def pause(st):
            if st.get("state") in ("stopped",):
                raise ValueError("the loop is stopped")
            st["state"] = "paused"
        return {"name": name, "action": action, "state": _update_state(root, name, pause).get("state")}
    if action == "resume":
        def resume(st):
            if st.get("state") in ("paused", "stopped"):
                st["state"] = "running" if (st.get("run") or {}).get("active") else "waiting"
        return {"name": name, "action": action, "state": _update_state(root, name, resume).get("state")}
    if action == "stop":
        def stop(st):
            st["state"] = "stopped"
            st["runRequested"] = False
            st["stopReason"] = "Stopped by you (iPad)"
        out = _update_state(root, name, stop)
        with open(os.path.join(root, name, "rounds.jsonl"), "a") as f:   # the Mac appends a stop line too
            f.write(json.dumps({"kind": "stop", "note": "Stopped by you (iPad)", "ended": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())}) + "\n")
        return {"name": name, "action": action, "state": out.get("state")}
    raise ValueError("unknown action")


def decide(ledger, outcome_id, status, by="iPad", reason=None):
    """Approve or reject one staged outcome (LoopLedger.decide). A commit or PR is approved only on the Mac."""
    if status not in DECIDE_TO:
        raise ValueError("status must be approved or rejected")
    c = _ledger(ledger, write=True)
    if c is None:
        raise ValueError("no loops ledger on this Mac")
    try:
        row = c.execute("SELECT id, kind, status, detail FROM outcomes WHERE id = ?", (int(outcome_id),)).fetchone()
        if row is None:
            raise ValueError("no such outcome")
        if row["status"] != "staged":
            raise ValueError("already %s" % row["status"])
        if status == "approved" and row["kind"] in ("commit", "pr"):
            raise ValueError("approve a %s on the Mac: its approve runs the tests and the judge first" % row["kind"])
        detail = row["detail"]
        if reason:
            try:
                d = json.loads(detail) if detail else {}
                if not isinstance(d, dict):
                    d = {"text": d}
            except ValueError:
                d = {"text": detail}
            d["reason"] = reason
            detail = json.dumps(d)
        now = time.strftime("%Y-%m-%dT%H:%M:%S%z")
        c.execute("UPDATE outcomes SET status = ?, decided_by = ?, decided_at = ?, detail = ? WHERE id = ?",
                  (status, by, now, detail, row["id"]))
        c.commit()
        return {"id": row["id"], "status": status}
    finally:
        c.close()


# ─────────────────────────────── Trace ───────────────────────────────
def _store(path):
    if not path or not os.path.exists(path):
        return None
    c = sqlite3.connect("file:%s?mode=ro" % path, uri=True, timeout=3)
    c.row_factory = sqlite3.Row
    return c


def _tables(c):
    return {r[0] for r in c.execute("SELECT name FROM sqlite_master WHERE type = 'table'")}


def history(store, days=30, q="", kind="", limit=300):
    """Key moments, newest first: [{at, session, name, kind, text}] from feed, history_events and decisions."""
    c = _store(store)
    if c is None:
        return {"moments": [], "store": False}
    since = time.time() - days * 86400
    try:
        t = _tables(c)
        parts, args = [], []
        if "feed" in t:
            parts.append("SELECT at, session_id, kind, text FROM feed WHERE at >= ?")
            args.append(since)
        if "history_events" in t:
            parts.append("SELECT at, session_id, kind, text FROM history_events WHERE at >= ?")
            args.append(since)
        if "decisions" in t:
            parts.append("SELECT asked_at, session_id, 'asked', COALESCE(command, why, '') FROM decisions WHERE asked_at >= ?")
            args.append(since)
        if not parts:
            return {"moments": [], "store": True}
        where, wargs = [], []
        if q:
            where.append("text LIKE ?")
            wargs.append("%" + q + "%")
        if kind:
            where.append("kind = ?")
            wargs.append(kind)
        sql = "SELECT at, session_id, kind, text FROM (%s)%s ORDER BY at DESC LIMIT ?" % (
            " UNION ALL ".join(parts), (" WHERE " + " AND ".join(where)) if where else "")
        rows = c.execute(sql, args + wargs + [limit]).fetchall()
        names = {}
        if "history_sessions" in t:
            names = {r["session_id"]: r["name"] for r in c.execute("SELECT session_id, name FROM history_sessions")}
        kinds = {}
        for r in rows:
            kinds[r["kind"]] = kinds.get(r["kind"], 0) + 1
        return {"store": True, "kinds": kinds, "moments": [{"at": r["at"], "session": r["session_id"],
                                                            "name": names.get(r["session_id"]) or r["session_id"],
                                                            "kind": r["kind"], "text": (r["text"] or "")[:400]} for r in rows]}
    finally:
        c.close()


def action_log(store, days=30, limit=200):
    """Answered decisions (what the agents asked, what was answered) and the always-allow rules."""
    c = _store(store)
    if c is None:
        return {"decisions": [], "rules": [], "store": False}
    try:
        t = _tables(c)
        decisions, rules = [], []
        if "decisions" in t:
            for r in c.execute("SELECT asked_at, answered_at, session_name, agent, kind, command, why, risk, answer, chosen, reply, repo "
                               "FROM decisions WHERE answered_at IS NOT NULL AND asked_at >= ? ORDER BY asked_at DESC LIMIT ?",
                               (time.time() - days * 86400, limit)):
                decisions.append({"asked": r["asked_at"], "answered": r["answered_at"], "session": r["session_name"],
                                  "agent": r["agent"], "kind": r["kind"], "command": (r["command"] or "")[:300],
                                  "why": (r["why"] or "")[:300], "risk": r["risk"],
                                  "answer": r["chosen"] or r["answer"] or r["reply"], "repo": r["repo"]})
        if "decision_rules" in t:
            rules = [{"id": r["id"], "pattern": r["pattern"], "repo": r["repo"], "created": r["created_at"]}
                     for r in c.execute("SELECT id, pattern, repo, created_at FROM decision_rules ORDER BY created_at DESC")]
        return {"store": True, "decisions": decisions, "rules": rules}
    finally:
        c.close()


def cost(ledger, days=30):
    """Loop spend from the ledger: total, by loop, by day."""
    c = _ledger(ledger)
    if c is None:
        return {"total": 0, "byLoop": [], "byDay": [], "ledger": False}
    since = time.strftime("%Y-%m-%d", time.localtime(time.time() - days * 86400))
    try:
        by_loop = [{"loop": r["loop"], "usd": round(r["usd"] or 0, 2), "runs": r["n"]} for r in c.execute(
            "SELECT loop, SUM(cost_usd) AS usd, COUNT(*) AS n FROM runs WHERE substr(started,1,10) >= ? GROUP BY loop ORDER BY usd DESC", (since,))]
        by_day = [{"day": r["day"], "usd": round(r["usd"] or 0, 2), "runs": r["n"]} for r in c.execute(
            "SELECT substr(started,1,10) AS day, SUM(cost_usd) AS usd, COUNT(*) AS n FROM runs WHERE substr(started,1,10) >= ? GROUP BY day ORDER BY day", (since,))]
    finally:
        c.close()
    return {"ledger": True, "total": round(sum(x["usd"] for x in by_loop), 2), "byLoop": by_loop, "byDay": by_day}


# ─────────────────────────────── Ship ───────────────────────────────
ACME_LOCAL = {"id": "acme-local", "name": "Acme Lab", "baseURL": "http://localhost:8113", "placement": "this Mac"}


def _get(url, timeout=2.5):
    try:
        with urllib.request.urlopen(url, timeout=timeout) as r:
            body = r.read(200000).decode("utf-8", "replace")
            try:
                return True, json.loads(body)
            except ValueError:
                return True, body[:4000]
    except Exception:   # noqa: BLE001 not up / not that path
        return False, None


def ship(support):
    """The studio's systems (Acme Lab on this Mac, then saved ones) and what each one says about its package and deploys."""
    systems = [dict(ACME_LOCAL)]
    saved = _read_json(os.path.join(support, "studio-systems.json"))
    if isinstance(saved, list):
        systems += [s for s in saved if isinstance(s, dict) and s.get("baseURL") and s.get("id") != "acme-local"]
    elif isinstance(saved, dict):
        systems += [s for s in saved.get("systems", []) if isinstance(s, dict) and s.get("baseURL") and s.get("id") != "acme-local"]
    out = []
    for s in systems:
        base = s["baseURL"].rstrip("/")
        up, health = _get(base + "/health")
        row = {"id": s.get("id"), "name": s.get("name"), "url": base, "placement": s.get("placement"), "up": up, "health": health}
        if up:
            for p in ("package", "deploys", "evals"):
                ok, data = _get(base + "/" + p)
                row[p] = data if ok else None
        out.append(row)
    return {"systems": out}
