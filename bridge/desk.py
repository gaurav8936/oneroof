"""roof-bridge 0.11.0 · the iPad's desk (LAB-ONEROOF-IPAD v2): Home, Projects and the Inbox's loop items.

Read-only views over what the Mac already keeps, so the iPad can show the Mac's places without the Mac app's Swift:
  home(rows, ...)        the front page: what needs you, what runs, what just finished, last night's loops, the Mac
  loop_items(path)       loop outcomes waiting for a decision (staged) and the latest failed runs (Inbox › Loops)
  decided(path)          loop outcomes decided in the last days (Inbox › Decided)
  roadmap(linear, ...)   Linear teams → projects → milestones → open issues, with the Mac's key (it never leaves the Mac)
  set_state(linear, ..)  move one issue to a state by name (the one write; the route audits it)
Pure functions over their inputs (a board, a ledger path, a Linear call), so the tests need no network and no roofd.
"""
import os
import re
import sqlite3
import subprocess
import time

HOME = os.path.expanduser("~")
ISSUE_KEY = re.compile(r"^[A-Z][A-Z0-9]{1,9}-\d{1,6}$")


def ledger_path():
    """The loops ledger One Roof and the ae kit write (Workspace.sharedRoot/loops/ledger.sqlite)."""
    shared = os.environ.get("ONEROOF_SHARED") or os.path.join(os.environ.get("ONEROOF_PROJECTS") or os.path.join(HOME, "Projects"), "_common")
    return os.path.join(shared, "loops", "ledger.sqlite")


def _ledger(path):
    if not path or not os.path.exists(path):
        return None
    try:
        c = sqlite3.connect("file:%s?mode=ro" % path, uri=True, timeout=2)
        c.row_factory = sqlite3.Row
        return c
    except sqlite3.Error:
        return None


def _iso_ago(seconds):
    return time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime(time.time() - seconds))


def loop_runs(path, since_seconds=24 * 3600):
    """{total, failed, ok, spend, failedLoops: [{loop, started, summary}]} for runs started in the window."""
    out = {"total": 0, "failed": 0, "ok": 0, "spend": 0.0, "failedLoops": [], "ledger": False}
    c = _ledger(path)
    if c is None:
        return out
    out["ledger"] = True
    try:
        rows = c.execute("SELECT loop, started, result, cost_usd, summary FROM runs WHERE started >= ? ORDER BY started DESC",
                         (_iso_ago(since_seconds),)).fetchall()
    except sqlite3.Error:
        return out
    finally:
        c.close()
    seen = set()
    for r in rows:
        out["total"] += 1
        out["spend"] += r["cost_usd"] or 0.0
        res = (r["result"] or "").lower()
        if res in ("fail", "failed", "error", "stopped"):
            out["failed"] += 1
            if r["loop"] not in seen:
                seen.add(r["loop"])
                out["failedLoops"].append({"loop": r["loop"], "started": r["started"], "summary": (r["summary"] or "")[:240]})
        elif res in ("ok", "pass", "passed", "success", "done"):
            out["ok"] += 1
    out["spend"] = round(out["spend"], 2)
    return out


def loop_items(path, limit=60):
    """Loop outcomes that wait for a decision (status staged), newest first."""
    c = _ledger(path)
    if c is None:
        return {"items": [], "ledger": False}
    try:
        rows = c.execute("SELECT id, run_id, loop, kind, link, title, created, detail FROM outcomes WHERE status = 'staged' "
                         "ORDER BY created DESC LIMIT ?", (limit,)).fetchall()
    except sqlite3.Error:
        rows = []
    finally:
        c.close()
    return {"ledger": True, "items": [{"id": r["id"], "run": r["run_id"], "loop": r["loop"], "kind": r["kind"],
                                       "link": r["link"], "title": r["title"] or r["kind"], "created": r["created"],
                                       "detail": (r["detail"] or "")[:600]} for r in rows]}


def decided(path, days=7, limit=100):
    """Loop outcomes decided in the last `days` (approved, rejected, applied, merged, expired), newest first."""
    c = _ledger(path)
    if c is None:
        return {"items": [], "ledger": False}
    try:
        rows = c.execute("SELECT id, loop, kind, link, title, status, decided_by, decided_at, created FROM outcomes "
                         "WHERE status != 'staged' AND COALESCE(decided_at, created) >= ? "
                         "ORDER BY COALESCE(decided_at, created) DESC LIMIT ?", (_iso_ago(days * 86400), limit)).fetchall()
    except sqlite3.Error:
        rows = []
    finally:
        c.close()
    return {"ledger": True, "items": [{"id": r["id"], "loop": r["loop"], "kind": r["kind"], "link": r["link"],
                                       "title": r["title"] or r["kind"], "status": r["status"], "by": r["decided_by"],
                                       "at": r["decided_at"] or r["created"]} for r in rows]}


def mac_vitals():
    """Memory free %, swap used/total MB, disk free GB on the home volume. Best effort: missing values are None."""
    out = {"memoryFreePercent": None, "swapUsedMB": None, "swapTotalMB": None, "diskFreeGB": None, "diskTotalGB": None}
    try:
        p = subprocess.run(["/usr/bin/memory_pressure", "-Q"], capture_output=True, text=True, timeout=3)
        m = re.search(r"free percentage:\s*(\d+)%", p.stdout)
        if m:
            out["memoryFreePercent"] = int(m.group(1))
    except (OSError, subprocess.SubprocessError):
        pass
    try:
        p = subprocess.run(["/usr/sbin/sysctl", "-n", "vm.swapusage"], capture_output=True, text=True, timeout=2)
        t = re.search(r"total = ([\d.]+)M", p.stdout)
        u = re.search(r"used = ([\d.]+)M", p.stdout)
        if t and u:
            out["swapTotalMB"], out["swapUsedMB"] = int(float(t.group(1))), int(float(u.group(1)))
    except (OSError, subprocess.SubprocessError):
        pass
    try:
        st = os.statvfs(HOME)
        out["diskFreeGB"] = round(st.f_bavail * st.f_frsize / 1e9, 1)
        out["diskTotalGB"] = round(st.f_blocks * st.f_frsize / 1e9, 1)
    except OSError:
        pass
    return out


def _brief(r):
    return {k: r.get(k) for k in ("id", "name", "label", "caption", "seat", "agent", "status", "group", "tier", "needsYou",
                                  "question", "workstream", "elapsed", "isShell", "exited", "badge", "place", "cwd")}


def home(rows, ledger, vitals=None, now=None):
    """The front page as data. The lead story is the most pressing thing, in the Mac's order: a session that waits for
    you, then a loop that failed overnight, then the Mac short of memory, else a quiet night."""
    now = now or time.time()
    agents = [r for r in rows if not r.get("isShell")]
    needs = [r for r in rows if r.get("needsYou") and not r.get("exited")]
    working = [r for r in agents if not r.get("exited") and r.get("status") == "working"]
    live = [r for r in agents if not r.get("exited")]
    finished = [r for r in agents if r.get("exited") and not r.get("old")]
    loops = loop_runs(ledger)
    staged = loop_items(ledger, limit=20)
    vitals = vitals if vitals is not None else mac_vitals()
    stories = []
    if needs:
        stories.append({"kind": "needsYou", "title": "%d session%s wait%s for you" % (len(needs), "" if len(needs) == 1 else "s", "s" if len(needs) == 1 else ""),
                        "detail": " · ".join((r.get("name") or r.get("label") or "") for r in needs[:4]), "place": "needsYou"})
    if loops["failed"]:
        names = ", ".join(f["loop"] for f in loops["failedLoops"][:3])
        stories.append({"kind": "loopsFailed", "title": "%d loop run%s failed in the last day" % (loops["failed"], "" if loops["failed"] == 1 else "s"),
                        "detail": names, "place": "loops"})
    if staged["items"]:
        stories.append({"kind": "loopsDecide", "title": "%d loop outcome%s to decide" % (len(staged["items"]), "" if len(staged["items"]) == 1 else "s"),
                        "detail": " · ".join(i["title"] for i in staged["items"][:3]), "place": "needsYou"})
    free = vitals.get("memoryFreePercent")
    swap_u, swap_t = vitals.get("swapUsedMB"), vitals.get("swapTotalMB")
    if (free is not None and free < 18) or (swap_u and swap_t and swap_u > 0.85 * swap_t):
        stories.append({"kind": "mac", "title": "The Mac is short of memory",
                        "detail": "%s%% free · swap %s of %s MB" % (free, swap_u, swap_t), "place": "machine"})
    if not stories:
        stories.append({"kind": "quiet", "title": "A quiet desk", "detail": "Nothing waits for you; %d session%s running." % (len(working), "" if len(working) == 1 else "s"), "place": "sessions"})
    return {"generated": int(now), "lead": stories[0], "stories": stories[1:],
            "counts": {"needsYou": len(needs), "working": len(working), "live": len(live), "terminals": sum(1 for r in rows if r.get("isShell") and not r.get("exited")),
                       "finished": len(finished)},
            "needsYou": [_brief(r) for r in needs[:8]], "working": [_brief(r) for r in working[:8]],
            "finished": [_brief(r) for r in finished[:8]], "loops": loops, "mac": vitals}


# ─────────────────────────────── Projects (Linear) ───────────────────────────────
PROJECT_FIELDS = "id name url status{name type} health progress targetDate updatedAt lead{name} teams(first: 3){nodes{key name}}"


def code_of(name):
    return (name or "").split(" · ", 1)[0]


def _project(n):
    teams = [t.get("key") for t in ((n.get("teams") or {}).get("nodes") or [])]
    return {"id": n.get("id"), "code": code_of(n.get("name")), "name": n.get("name") or "", "url": n.get("url"),
            "status": (n.get("status") or {}).get("name"), "statusType": (n.get("status") or {}).get("type"),
            "health": n.get("health"), "progress": round((n.get("progress") or 0) * 100), "target": n.get("targetDate"),
            "updated": n.get("updatedAt"), "lead": (n.get("lead") or {}).get("name"), "teams": teams}


STATUS_ORDER = {"started": 0, "planned": 1, "backlog": 2, "paused": 3, "completed": 4, "canceled": 5}


def roadmap(linear, team=None):
    """Teams with their open projects (started, planned, backlog), started first, then by last update."""
    data = linear("query{teams(first: 50){nodes{key name}} projects(first: 120, filter: {status: {type: {in: [\"started\", \"planned\", \"backlog\", \"paused\"]}}}, orderBy: updatedAt){nodes{%s}}}" % PROJECT_FIELDS)
    teams = [{"key": t["key"], "name": t["name"], "projects": []} for t in ((data.get("teams") or {}).get("nodes") or [])]
    by = {t["key"]: t for t in teams}
    for n in (data.get("projects") or {}).get("nodes") or []:
        p = _project(n)
        for k in p["teams"][:1]:   # a project shows under its first team
            if k in by:
                by[k]["projects"].append(p)
    for t in teams:
        t["projects"].sort(key=lambda p: (STATUS_ORDER.get(p["statusType"] or "", 9), -(time.mktime(time.strptime(p["updated"][:19], "%Y-%m-%dT%H:%M:%S")) if p.get("updated") else 0)))
    teams = [t for t in teams if t["projects"] and (not team or t["key"] == team)]
    # The team with the most recently updated project first (where the work is now).
    teams.sort(key=lambda t: max((p.get("updated") or "") for p in t["projects"]), reverse=True)
    return {"teams": teams}


def project_detail(linear, code):
    """One project by its code: milestones (with progress) and its open issues grouped by milestone."""
    data = linear("query($n: String!){projects(first: 1, filter: {name: {startsWithIgnoreCase: $n}}){nodes{%s "
                  "projectMilestones{nodes{id name progress targetDate sortOrder}} "
                  "issues(first: 150, filter: {state: {type: {nin: [\"completed\", \"canceled\", \"duplicate\"]}}}){nodes{identifier title url priority "
                  "state{name type} projectMilestone{id name} labels{nodes{name}} assignee{name} updatedAt}}}}}" % PROJECT_FIELDS,
                  {"n": code})
    nodes = (data.get("projects") or {}).get("nodes") or []
    if not nodes:
        return None
    n = nodes[0]
    p = _project(n)
    ms = sorted(((n.get("projectMilestones") or {}).get("nodes") or []), key=lambda m: m.get("sortOrder") or 0)
    # A milestone's progress comes as a percent already (0–100); a project's as a fraction (0–1).
    groups = {m["id"]: {"id": m["id"], "name": m["name"], "progress": round(m.get("progress") or 0),
                        "target": m.get("targetDate"), "issues": []} for m in ms}
    loose = {"id": None, "name": "No milestone", "progress": None, "target": None, "issues": []}
    for i in (n.get("issues") or {}).get("nodes") or []:
        it = {"key": i.get("identifier"), "title": i.get("title") or "", "url": i.get("url"), "priority": i.get("priority"),
              "status": (i.get("state") or {}).get("name"), "statusType": (i.get("state") or {}).get("type"),
              "labels": [l.get("name") for l in ((i.get("labels") or {}).get("nodes") or [])],
              "assignee": (i.get("assignee") or {}).get("name"), "updated": i.get("updatedAt")}
        mid = (i.get("projectMilestone") or {}).get("id")
        (groups.get(mid) or loose)["issues"].append(it)
    p["milestones"] = [groups[m["id"]] for m in ms] + ([loose] if loose["issues"] else [])
    return p


def set_state(linear, key, state_name):
    """Move issue `key` to the team state named `state_name` (case-insensitive). Returns {key, status}."""
    if not ISSUE_KEY.match(key or ""):
        raise ValueError("bad issue key")
    data = linear("query($k: String!){issue(id: $k){id identifier team{states(first: 50){nodes{id name type}}}}}", {"k": key}, ttl=0)
    issue = data.get("issue") or {}
    states = ((issue.get("team") or {}).get("states") or {}).get("nodes") or []
    want = (state_name or "").strip().lower()
    st = next((s for s in states if s["name"].lower() == want), None)
    if not issue.get("id") or not st:
        raise ValueError("no state %r for %s" % (state_name, key))
    out = linear("mutation($id: String!, $s: String!){issueUpdate(id: $id, input: {stateId: $s}){success issue{identifier state{name}}}}",
                 {"id": issue["id"], "s": st["id"]}, ttl=0)
    res = out.get("issueUpdate") or {}
    if not res.get("success"):
        raise ValueError("Linear refused the change")
    return {"key": key, "status": ((res.get("issue") or {}).get("state") or {}).get("name") or st["name"],
            "states": [s["name"] for s in states]}


def states_for(linear, key):
    """The states an issue can move to (its team's), in Linear's order."""
    if not ISSUE_KEY.match(key or ""):
        raise ValueError("bad issue key")
    data = linear("query($k: String!){issue(id: $k){team{states(first: 50){nodes{name type position}}}}}", {"k": key})
    nodes = (((data.get("issue") or {}).get("team") or {}).get("states") or {}).get("nodes") or []
    return {"key": key, "states": [s["name"] for s in sorted(nodes, key=lambda s: s.get("position") or 0)]}
