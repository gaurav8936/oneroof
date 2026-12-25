"""roof-bridge 0.13.0 · the iPad's BUILD places (LAB-ONEROOF-IPAD v4): Intake, Factory, Agents, Evals and Train.

Read-only, from the same files and systems the Mac's studio reads (One Roof 2.1.3):
Intake   (LAB-2874)  the connected system's contract: /health, /intake/use-cases, /intake/intents, /control
                     (Acme Lab on localhost:8113 first, then the saved systems in studio-systems.json).
Factory  (LAB-2874)  the recipe library (the five built-ins of AgentRecipes.builtIn, then your own JSON files in
                     ~/Library/Application Support/OneRoof/recipes), past runs (factory-runs/*.json) with each recipe's
                     stats, and the system's cases and review queue when it is up.
Agents   (LAB-2874)  the performance record: agents-records.json (AgentRecordStore's cache of 30 days of transcripts)
                     → the kind × agent·model matrix (AgentMatrix.build) and the newest records.
Evals    (LAB-2874)  evals/evals.db (runs, scores) and evals/catalog.json (the benchmarks to explore).
Train    (LAB-2874)  studio-train/{jobs,datasets}.json and studio-registry.json (the model registry).
Starting runs, jobs and edits stays on the Mac (they open sessions and worktrees there).
"""
import json
import os
import re
import sqlite3
import time
import urllib.error
import urllib.request

ACME_LOCAL = {"id": "acme-local", "name": "Acme Lab", "baseURL": "http://localhost:8113", "placement": "this Mac"}
MIN_RECORDS = 5   # AgentMatrix.minRecords
KINDS = ["build", "fix", "change", "test", "review", "research", "write", "design", "data", "ops", "plan"]   # TaskKind

# AgentRecipes.builtIn (app/Sources/OneRoofCore/AgentRecipe.swift); tests/test_studio.py checks the ids still match.
PATTERNS = {"makerChecker": ("Maker → checker", "maker builds → checker reviews → back to the maker until the checker passes it"),
            "pipeline": ("Pipeline", "planner → builder → tester → writer"),
            "fanOutMerge": ("Fan-out → merge", "splitter → workers in parallel → merger checks the whole"),
            "twoAnswersJudge": ("Two answers → judge", "first and second answer alone → judge picks or combines"),
            "loopUntilCheck": ("Loop until the check passes", "builder → check → builder … until green or out of budget")}


def _role(name, agent, does, model=None, writes=("worktree",)):
    return {"name": name, "agent": agent, "model": model, "does": does, "writes": list(writes)}


BUILT_IN = [
    {"id": "maker-checker", "name": "Build it, another agent checks it", "pattern": "makerChecker",
     "summary": "A ticket's change, built by Claude and reviewed by Codex before it goes to QA.",
     "roles": [_role("maker", "claude", "Build the change the ticket asks for, with tests, in the worktree.", "opus"),
               _role("checker", "codex", "Review the maker's diff against the ticket's done-when: bugs, missing tests, scope creep. Pass or list what to fix.", writes=())],
     "finishLine": {"check": "swift test", "result": "qa"}, "budget": {"minutes": 90, "dollars": 15, "rounds": 3, "maxParallel": 1}},
    {"id": "ticket-pipeline", "name": "Ticket from plan to write-up", "pattern": "pipeline",
     "summary": "A well-defined ticket: plan it, build it, test it, write the evidence comment.",
     "roles": [_role("planner", "claude", "Read the ticket and the code; write the steps and the check that proves each.", "opus", ()),
               _role("builder", "claude", "Do the planner's steps in the worktree.", "sonnet"),
               _role("tester", "codex", "Run the checks, try to break the change, add the missing tests."),
               _role("writer", "claude", "Write the evidence comment: what changed, how it was checked, what is left.", "haiku", ())],
     "finishLine": {"check": "swift test", "result": "qa"}, "budget": {"minutes": 120, "dollars": 20, "rounds": 1, "maxParallel": 1}},
    {"id": "bug-sweep", "name": "Sweep a list of small bugs", "pattern": "fanOutMerge",
     "summary": "Many small, separate bugs: one worktree each, three at a time, merged and tested together.",
     "roles": [_role("splitter", "claude", "Split the list into parts that touch different files.", "sonnet", ()),
               _role("worker", "kimi", "Fix one part in its own worktree, with a test."),
               _role("merger", "claude", "Merge the parts, resolve conflicts, run the whole suite.", "opus")],
     "finishLine": {"check": "swift test", "result": "pr"}, "budget": {"minutes": 120, "dollars": 25, "rounds": 1, "maxParallel": 3}},
    {"id": "second-opinion", "name": "Two answers and a judge", "pattern": "twoAnswersJudge",
     "summary": "A design question or a hard bug: two agents answer alone, a third picks or combines.",
     "roles": [_role("first", "claude", "Answer the question with evidence from the code.", "opus", ()),
               _role("second", "codex", "Answer the same question alone, with evidence from the code.", writes=()),
               _role("judge", "claude", "Compare the two answers point by point; pick one or combine them, and say why.", "sonnet", ())],
     "finishLine": {"check": "test -s answer.md", "result": "report"}, "budget": {"minutes": 45, "dollars": 8, "rounds": 1, "maxParallel": 1}},
    {"id": "fix-until-green", "name": "Fix until the tests pass", "pattern": "loopUntilCheck",
     "summary": "A failing test or gate: fix and re-run until it is green or the budget runs out.",
     "roles": [_role("builder", "claude", "Read the failure, change the code (never the test's expectation), re-run.", "sonnet"),
               _role("checker", "codex", "Confirm the fix is real: the test still checks what it did before.", writes=())],
     "finishLine": {"check": "swift test", "result": "qa"}, "budget": {"minutes": 60, "dollars": 10, "rounds": 5, "maxParallel": 1}},
]


def _read_json(path):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def _get(url, timeout=2.5):
    try:
        with urllib.request.urlopen(url, timeout=timeout) as r:
            body = r.read(400000).decode("utf-8", "replace")
            try:
                return True, json.loads(body)
            except ValueError:
                return True, body[:4000]
    except Exception:   # noqa: BLE001 not up / not that path
        return False, None


def systems(support):
    """Acme Lab on this Mac first, then the saved systems (StudioSystems.load)."""
    out = [dict(ACME_LOCAL)]
    saved = _read_json(os.path.join(support, "studio-systems.json"))
    if isinstance(saved, dict):
        saved = saved.get("systems")
    for s in saved if isinstance(saved, list) else []:
        if isinstance(s, dict) and s.get("baseURL") and s.get("id") != "acme-local":
            out.append({k: s.get(k) for k in ("id", "name", "baseURL", "placement")})
    return out


def _pick(support, system_id, get):
    """The asked-for system, else the first that is up. Returns (system rows, chosen row or None)."""
    rows = []
    for s in systems(support):
        up, health = get(s["baseURL"].rstrip("/") + "/health")
        rows.append({"id": s["id"], "name": s.get("name"), "url": s["baseURL"].rstrip("/"), "placement": s.get("placement"),
                     "up": up, "health": health if up else None})
    chosen = next((r for r in rows if r["id"] == system_id), None) if system_id else None
    return rows, chosen or next((r for r in rows if r["up"]), None)


def _reads(base, paths, get):
    out, failed = {}, []
    for key, path in paths:
        ok, data = get(base + path)
        if ok:
            out[key] = data
        else:
            failed.append(path)
    return out, failed


def _list(v, key):
    if isinstance(v, list):
        return v
    if isinstance(v, dict) and isinstance(v.get(key), list):
        return v[key]
    return []


# ─────────────────────────────── Intake ───────────────────────────────

def intake(support, system_id=None, get=_get):
    rows, s = _pick(support, system_id, get)
    out = {"systems": rows, "system": s["id"] if s else None}
    if not s:
        out["note"] = "No system is running. Start Acme Lab on the Mac (docker compose up in its repo) or connect one in Intake."
        return out
    data, failed = _reads(s["url"], [("useCases", "/intake/use-cases"), ("intents", "/intake/intents"), ("control", "/control")], get)
    out["useCases"] = _list(data.get("useCases"), "use_cases")
    intents = data.get("intents")
    out["intents"] = _list(intents, "intents")
    out["dataClasses"] = _list(intents, "data_classes") if isinstance(intents, dict) else []
    out["threshold"] = intents.get("threshold") if isinstance(intents, dict) else None   # 0.22.0 · ONR-100 Intake › Examples
    out["control"] = data.get("control") if isinstance(data.get("control"), dict) else None
    out["failed"] = failed
    return out


# ─────────────────────────────── Factory ───────────────────────────────

def recipes(folder):
    """The built-ins, then your own JSON files (AgentRecipes.load); a file that cannot be read is skipped with a note."""
    out = [dict(r, builtIn=True) for r in BUILT_IN]
    skipped = []
    try:
        names = sorted(n for n in os.listdir(folder) if n.endswith(".json"))
    except OSError:
        names = []
    for n in names:
        r = _read_json(os.path.join(folder, n))
        if not isinstance(r, dict) or not r.get("id") or not isinstance(r.get("roles"), list):
            skipped.append("%s: not a recipe" % n)
        elif any(x["id"] == r["id"] for x in out):
            skipped.append("%s: id %s is already used" % (n, r["id"]))
        else:
            out.append(dict(r, builtIn=False))
    for r in out:
        title, steps = PATTERNS.get(r.get("pattern"), (r.get("pattern") or "", ""))
        r["patternTitle"], r["steps"] = title, steps
        agents = []
        for role in r.get("roles") or []:
            if role.get("agent") and role["agent"] not in agents:
                agents.append(role["agent"])
        r["agents"] = agents
    return out, skipped


FINISHED = ("passed", "failed", "stopped")   # FactoryRun.Status.finished


def runs(folder, limit=50):
    out = []
    try:
        names = [n for n in os.listdir(folder) if n.endswith(".json")]
    except OSError:
        names = []
    for n in names:
        r = _read_json(os.path.join(folder, n))
        if isinstance(r, dict):
            row = {k: r.get(k) for k in ("id", "recipeId", "recipeName", "pattern", "status", "startedAt", "finishedAt", "round",
                                         "outcome", "delivered", "dollars", "branch")}
            task = r.get("task") if isinstance(r.get("task"), dict) else {}
            row["task"] = task.get("title")
            row["ticket"] = task.get("ticket")
            row["team"] = [{"role": m.get("role"), "agent": m.get("agent"), "model": m.get("model")}
                           for m in (r.get("team") or []) if isinstance(m, dict)]
            out.append(row)
    out.sort(key=lambda r: str(r.get("startedAt") or ""), reverse=True)
    return out[:limit]


def recipe_stats(run_list):
    """RecipeStats.of: runs, finished, passed, pass rate and dollars per pass (only when every finished run has a cost)."""
    out = {}
    for r in run_list:
        out.setdefault(r.get("recipeId"), []).append(r)
    stats = {}
    for rid, rs in out.items():
        done = [r for r in rs if r.get("status") in FINISHED]
        passed = [r for r in done if r.get("status") == "passed"]
        costs = [r["dollars"] for r in done if isinstance(r.get("dollars"), (int, float))]
        stats[rid] = {"runs": len(rs), "finished": len(done), "passed": len(passed),
                      "passRate": (len(passed) / len(done)) if done else None,
                      "dollarsPerPass": (sum(costs) / len(passed)) if passed and len(costs) == len(done) else None}
    return stats


def factory(support, recipes_dir, system_id=None, get=_get):
    lib, skipped = recipes(recipes_dir)
    rs = runs(os.path.join(support, "factory-runs"))
    stats = recipe_stats(rs)
    for r in lib:
        r["stats"] = stats.get(r["id"], {"runs": 0, "finished": 0, "passed": 0, "passRate": None, "dollarsPerPass": None})
    out = {"recipes": lib, "skipped": skipped, "runs": rs,
           "inFlight": [r for r in rs if r.get("status") not in FINISHED]}
    rows, s = _pick(support, system_id, get)
    out["systems"], out["system"] = rows, s["id"] if s else None
    if s:
        data, _ = _reads(s["url"], [("cases", "/cases?limit=50"), ("systemRecipes", "/factory/recipes")], get)
        cases = _list(data.get("cases"), "cases")
        out["cases"] = cases
        out["reviewQueue"] = [c for c in cases if isinstance(c, dict) and str(c.get("status") or c.get("state") or "").lower()
                              in WAITING]
        out["systemRecipes"] = _list(data.get("systemRecipes"), "recipes")
    return out


WAITING = ("review", "needs_review", "needs review", "held", "escalated")
DECISIONS = ("approve", "correct", "reject", "escalate")


def decide(support, case_id, decision, system_id=None, get=_get, post=None, reviewer="One Roof reviewer (iPad)"):
    """A reviewer's answer to a case in the review queue: the same call the Mac's Factory › Review queue makes
    (`POST /cases/<id>/decision {decision, reviewer, note}`) on the chosen system (the first one up)."""
    if decision not in DECISIONS:
        raise ValueError("decision must be one of " + ", ".join(DECISIONS))
    if not re.match(r"^[A-Za-z0-9_.-]{1,80}$", case_id or ""):
        raise ValueError("bad case id")
    _, s = _pick(support, system_id, get)
    if not s:
        raise ValueError("no system is running")
    body = {"decision": decision, "reviewer": reviewer, "note": "from One Roof for iPad"}
    return (post or _post)(s["url"] + "/cases/%s/decision" % case_id, body)


def _post(url, body, timeout=10):
    req = urllib.request.Request(url, data=json.dumps(body).encode(), headers={"Content-Type": "application/json"}, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            data = r.read(200000).decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        raise ValueError("the system said %d: %s" % (e.code, e.read(300).decode("utf-8", "replace")))
    except Exception as e:   # noqa: BLE001 not up
        raise ValueError("the system did not answer: %s" % e)
    try:
        return json.loads(data)
    except ValueError:
        return {"ok": True, "body": data[:400]}


# ─────────────────────────────── Agents ───────────────────────────────

def _median(xs):
    s = sorted(xs)
    return s[len(s) // 2] if s else 0


def _tokens(r):
    return sum(sum(int(v or 0) for v in (t or {}).values()) for t in (r.get("tokens") or {}).values())


def agents(cache_file, days=30, now=None):
    """AgentMatrix.build over the cached records of the last `days` (ticket states are not known here, so no accept rate)."""
    now = now or time.time()
    since = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(now - days * 86400))
    cache = _read_json(cache_file) or {}
    recs = [r for r in (cache.get("records") or {}).values() if isinstance(r, dict) and str(r.get("end") or "") >= since]
    col = lambda r: "%s · %s" % (r.get("agent"), r.get("model"))   # noqa: E731
    counts = {}
    for r in recs:
        counts[col(r)] = counts.get(col(r), 0) + 1
    columns = sorted(counts, key=lambda c: (-counts[c], c))
    groups = {}
    for r in recs:
        groups.setdefault(r.get("kind") or "change", {}).setdefault(col(r), []).append(r)
    rows = []
    for kind in KINDS + sorted(k for k in groups if k not in KINDS):
        if kind not in groups:
            continue
        cells = {}
        for c, rs in groups[kind].items():
            fin = sum(1 for r in rs if r.get("endedOnAnswer"))
            cells[c] = {"records": len(rs), "finished": fin, "finishRate": fin / len(rs), "enough": len(rs) >= MIN_RECORDS,
                        "medianTokens": _median([_tokens(r) for r in rs]),
                        "medianActiveMinutes": round(_median([float(r.get("activeMinutes") or 0) for r in rs]), 1),
                        "ownerTurnsPerRecord": round(sum(int(r.get("ownerTurns") or 0) for r in rs) / len(rs), 2)}
        enough = {c: v for c, v in cells.items() if v["enough"]}
        best = max(enough, key=lambda c: (enough[c]["finishRate"], -enough[c]["medianTokens"])) if enough else None
        rows.append({"kind": kind, "title": "Data and ML" if kind == "data" else kind.capitalize(), "cells": cells, "best": best})
    recs.sort(key=lambda r: str(r.get("end") or ""), reverse=True)
    recent = [{"id": r.get("id"), "agent": r.get("agent"), "model": r.get("model"), "kind": r.get("kind"), "ask": (r.get("ask") or "")[:240],
               "start": r.get("start"), "end": r.get("end"), "activeMinutes": round(float(r.get("activeMinutes") or 0), 1),
               "tokens": _tokens(r), "ownerTurns": r.get("ownerTurns"), "toolCalls": r.get("toolCalls"),
               "tickets": (r.get("tickets") or [])[:6], "cwd": r.get("cwd"), "endedOnAnswer": bool(r.get("endedOnAnswer"))} for r in recs[:60]]
    return {"days": days, "records": len(recs), "columns": columns, "rows": rows, "minRecords": MIN_RECORDS, "recent": recent}


# ─────────────────────────────── Evals ───────────────────────────────

def evals(evals_dir, limit=80):
    out = {"runs": [], "counts": {}, "leaders": [], "catalog": None}
    cat = _read_json(os.path.join(evals_dir, "catalog.json"))
    if isinstance(cat, dict):
        bench = cat.get("benchmarks") or []
        groups = {}
        for b in bench:
            g = b.get("group") or b.get("category") or "Other"
            groups[g] = groups.get(g, 0) + 1
        out["catalog"] = {"count": len(bench), "groups": [{"name": k, "count": v} for k, v in sorted(groups.items(), key=lambda x: -x[1])],
                          "benchmarks": [{"folder": b.get("folder"), "title": b.get("title") or b.get("folder"), "group": b.get("group") or b.get("category"),
                                          "description": (b.get("description") or "")[:300], "sandbox": bool(b.get("sandbox")),
                                          "internet": bool(b.get("internet"))} for b in bench]}
    db = os.path.join(evals_dir, "evals.db")
    if not os.path.exists(db):
        return out
    c = sqlite3.connect("file:%s?mode=ro" % db, uri=True, timeout=3)
    c.row_factory = sqlite3.Row
    try:
        out["counts"] = {r["status"] or "unknown": r["n"] for r in c.execute("SELECT status, COUNT(*) AS n FROM runs GROUP BY status")}
        scores = {}
        for r in c.execute("SELECT run_id, scorer, metric, value FROM scores WHERE metric NOT IN ('stderr', 'std')"):
            scores.setdefault(r["run_id"], []).append({"scorer": r["scorer"], "metric": r["metric"], "value": r["value"]})
        for r in c.execute("SELECT id, task, model, agent, status, started, finished, cost, samples_done, samples_total, set_name, error, where_run "
                           "FROM runs ORDER BY started DESC LIMIT ?", (limit,)):
            row = dict(r)
            row["scores"] = scores.get(r["id"], [])
            row["error"] = (row.get("error") or "")[:300] or None
            out["runs"].append(row)
        best = {}
        for r in c.execute("SELECT r.task, r.model, s.value FROM runs r JOIN scores s ON s.run_id = r.id "
                           "WHERE r.status = 'done' AND s.metric IN ('accuracy', 'mean') ORDER BY r.started"):
            best[(r["task"], r["model"])] = r["value"]   # the newest result per task and model
        by_task = {}
        for (task, model), v in best.items():
            by_task.setdefault(task, []).append({"model": model, "value": v})
        out["leaders"] = [{"task": t, "models": sorted(ms, key=lambda m: -(m["value"] or 0))[:6]} for t, ms in sorted(by_task.items())]
    finally:
        c.close()
    return out


# ─────────────────────────────── Train ───────────────────────────────

def train(support):
    d = os.path.join(support, "studio-train")
    jobs = _read_json(os.path.join(d, "jobs.json"))
    datasets = _read_json(os.path.join(d, "datasets.json"))
    models = _read_json(os.path.join(support, "studio-registry.json"))
    jobs = sorted(jobs if isinstance(jobs, list) else [], key=lambda j: str(j.get("startedAt") or "9999"), reverse=True)
    datasets = sorted(datasets if isinstance(datasets, list) else [], key=lambda x: str(x.get("createdAt") or ""), reverse=True)
    models = sorted(models if isinstance(models, list) else [], key=lambda m: (str(m.get("name")), int(m.get("version") or 0)))
    return {"jobs": jobs, "datasets": datasets, "models": models,
            "note": None if (jobs or datasets or models) else "Nothing trained yet. Start a job from a template in Train on the Mac."}
