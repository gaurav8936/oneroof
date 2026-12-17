"""roof-bridge 0.21.0 · ONR-96 (iPad lane D): QA › Run, Train › Router and Factory › Agent runs for the iPad.

Read-only, from the files the Mac's pages read:
QA › Run      (Mac ONR-89, Core/QARun.swift)  `<support>/qa/plans/<id>.json` and `<support>/qa/runs/<id>/run.json` +
              `results.jsonl` (one JSON object per scenario, written by the tester session). Filters as the Mac's
              QARunFilter: project, initiative, plan (runs) and area, verdict (results). Counts follow QARunView: only
              results for scenarios in the run's own snapshot count; others are shown as "unknown".
Train › Router (Core/Experiments/ModelRouterV0.swift RouterStore)  `<project>/train/registry/router.json` and
              `router-exam.json`, or One Roof's `studio-train/router/<project folder>/` for a read-only project.
Factory › Agent runs (Core/AgentDesign/RunStaging.swift)  `<support>/agent-design-runs/<id>/`: run.json and its
              timeline, escalations and decisions files, whichever exist.
Starting a QA run and training the router stay on the Mac: the Mac app owns the tester session and the training.
"""
import json
import os

VERDICTS = ("pass", "fail", "blocked", "skipped")


def _read_json(path):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def _listdir(d):
    try:
        return sorted(os.listdir(d))
    except OSError:
        return []


def _s(v, n=2000):
    return v[:n] if isinstance(v, str) else ""


def _scenario(s):
    if not isinstance(s, dict) or not isinstance(s.get("id"), str):
        return None
    return {"id": s["id"], "title": _s(s.get("title"), 300), "area": _s(s.get("area"), 80) or "general",
            "issue": _s(s.get("issue"), 40) or None,
            "steps": [_s(x, 600) for x in (s.get("steps") or []) if isinstance(x, str)][:30],
            "expected": _s(s.get("expected"), 1200), "evidence": _s(s.get("evidence"), 600) or None,
            "mayChange": s.get("mayChange") is True, "drivesUI": s.get("drivesUI") is True}


def _plan(d, file_id):
    if not isinstance(d, dict):
        return None
    scen = [x for x in (_scenario(s) for s in (d.get("scenarios") or []) if isinstance(d.get("scenarios"), list)) if x]
    return {"id": _s(d.get("id"), 200) or file_id, "title": _s(d.get("title"), 300) or file_id,
            "summary": _s(d.get("summary"), 2000), "project": _s(d.get("project"), 120),
            "initiative": _s(d.get("initiative"), 120) or None,
            "issues": [x for x in (d.get("issues") or []) if isinstance(x, str)][:60] if isinstance(d.get("issues"), list) else [],
            "agent": _s(d.get("agent"), 40) or None, "skill": _s(d.get("skill"), 80) or None,
            "scenarios": scen, "areas": sorted({s["area"] for s in scen})}


def _results(path):
    out = {}
    try:
        f = open(path)
    except OSError:
        return out
    with f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                r = json.loads(line)
            except ValueError:
                continue
            if not isinstance(r, dict) or not isinstance(r.get("scenario"), str) or r.get("verdict") not in VERDICTS:
                continue   # QAStore skips lines it cannot decode the same way
            row = {"scenario": r["scenario"], "verdict": r["verdict"], "summary": _s(r.get("summary"), 2000),
                   "evidence": _s(r.get("evidence"), 1000) or None, "at": _s(r.get("at"), 40) or None}
            out[r["scenario"]] = row   # review R1 #7: a re-test replaces the first (QARun), in first-seen order
    return list(out.values())


def qa(support, project=None, initiative=None, plan=None, area=None, verdict=None):
    """The QA › Run page: plans, runs (newest first) with their results, and the filter choices."""
    base = os.environ.get("ONEROOF_QA_DIR") or os.path.join(support, "qa")
    plans = []
    for f in _listdir(os.path.join(base, "plans")):
        if f.endswith(".json") and not f.startswith("."):
            p = _plan(_read_json(os.path.join(base, "plans", f)), f[:-5])
            if p:
                plans.append(p)
    by_id = {p["id"]: p for p in plans}
    runs = []
    for rid in _listdir(os.path.join(base, "runs")):
        rec = _read_json(os.path.join(base, "runs", rid, "run.json"))
        if not isinstance(rec, dict):
            continue
        snap = [x for x in (_scenario(s) for s in rec.get("scenarios") or []) if x] if isinstance(rec.get("scenarios"), list) else None
        results = _results(os.path.join(base, "runs", rid, "results.jsonl"))
        ids = {s["id"] for s in snap} if snap is not None else None
        known = [r for r in results if ids is None or r["scenario"] in ids]
        unknown = [r for r in results if ids is not None and r["scenario"] not in ids]
        count = rec.get("scenarioCount") if isinstance(rec.get("scenarioCount"), int) else len(snap or [])
        pending = max(0, count - len({r["scenario"] for r in known}))
        pl = by_id.get(rec.get("planId"))
        area_of = {s["id"]: s["area"] for s in (snap if snap is not None else (pl or {}).get("scenarios", []))}
        shown = [dict(r, area=area_of.get(r["scenario"])) for r in known
                 if (not area or area_of.get(r["scenario"]) == area) and (not verdict or r["verdict"] == verdict)]
        runs.append({"id": _s(rec.get("id"), 200) or rid, "planId": _s(rec.get("planId"), 200),
                     "planTitle": _s(rec.get("planTitle"), 300), "project": _s(rec.get("project"), 120),
                     "initiative": _s(rec.get("initiative"), 120) or None, "sessionId": _s(rec.get("sessionId"), 80) or None,
                     "sessionName": _s(rec.get("sessionName"), 200) or None, "startedAt": _s(rec.get("startedAt"), 40),
                     "scenarioCount": count, "pending": pending, "finished": pending == 0,
                     "counts": {v: sum(1 for r in known if r["verdict"] == v) for v in VERDICTS},
                     "results": shown, "unknown": unknown, "scenarios": snap})
    every = runs
    runs = [r for r in runs if (not project or r["project"] == project) and (not initiative or r["initiative"] == initiative)
            and (not plan or r["planId"] == plan)]
    runs.sort(key=lambda r: r["startedAt"], reverse=True)
    return {"plans": plans, "runs": runs[:100],
            "filters": {"projects": sorted({r["project"] for r in every if r["project"]} | {p["project"] for p in plans if p["project"]}),
                        "initiatives": sorted({x for x in [r["initiative"] for r in every] + [p["initiative"] for p in plans] if x}),
                        "plans": [{"id": p["id"], "title": p["title"]} for p in plans],
                        "areas": sorted({a for p in plans for a in p["areas"]} | {s["area"] for r in every for s in (r["scenarios"] or [])}),
                        "verdicts": list(VERDICTS)},
            "note": None if plans or every else "No QA plan on this Mac yet. Plans are defined in QA on the Mac."}


def router_folder(project_root, support):
    """RouterStore.folder: the project's train/registry when it is writable and not read_only, else One Roof's copy."""
    reg = os.path.join(project_root, "train/registry")
    ro = False
    d = _read_json(os.path.join(project_root, "system.yaml"))   # review R1 #5: system.yaml is usually JSON
    if isinstance(d, dict):
        ro = d.get("read_only") is True or str(d.get("read_only")).lower() in ("true", "yes")
    else:
        try:
            with open(os.path.join(project_root, "system.yaml")) as f:
                ro = any(l.split("#")[0].strip().replace(" ", "").replace('"', "").rstrip(",").lower()
                         in ("read_only:true", "read_only:yes") for l in f)
        except OSError:
            pass
    if not ro and project_root and os.access(project_root, os.W_OK):
        return reg
    return os.path.join(support, "studio-train/router", os.path.basename(project_root.rstrip("/")))


def router(support, project_root):
    """Train › Router: per-step routes (candidates with state, LCB, cost), fitness moves, and the exam report."""
    if not project_root:
        return {"router": None, "exams": [], "note": "Pick a project."}
    folder = router_folder(project_root, support)
    r = _read_json(os.path.join(folder, "router.json"))
    ex = _read_json(os.path.join(folder, "router-exam.json"))
    if not isinstance(r, dict):
        return {"router": None, "exams": [], "folder": folder,
                "note": "No router trained for this project yet. Train it from Train › Router on the Mac (it needs experiment runs)."}
    steps = []
    for st in r.get("steps") or []:
        if not isinstance(st, dict):
            continue
        cands = [{"model": _s(c.get("model"), 200), "n": c.get("n") or 0, "passes": c.get("passes") or 0,
                  "invalid": c.get("invalid") or 0, "lcb": c.get("lcb"), "meanCost": c.get("meanCost"),
                  "medianLatency": c.get("medianLatency"), "state": _s(c.get("state"), 30)}
                 for c in (st.get("candidates") or []) if isinstance(c, dict)]
        steps.append({"step": _s(st.get("step"), 200), "taskType": _s(st.get("taskType"), 80),
                      "incumbent": _s(st.get("incumbent"), 200), "candidates": cands})
    moves = [{k: m.get(k) for k in ("step", "model", "from", "to", "n", "lcb", "at", "why")}
             for m in (r.get("fitness") or []) if isinstance(m, dict)]
    exams = [e for e in ex if isinstance(e, dict)] if isinstance(ex, list) else []
    return {"router": {"trainedAt": _s(r.get("trainedAt"), 40), "rule": _s(r.get("rule"), 400),
                       "sources": [x for x in (r.get("sources") or []) if isinstance(x, str)][:40],
                       "thresholds": r.get("thresholds") if isinstance(r.get("thresholds"), dict) else {},
                       "steps": steps, "fitness": moves[-60:]},
            "exams": exams[:40], "folder": folder}


def design_runs(support, limit=40):
    """Factory › Agent runs: each staged design run, newest first, with what it holds."""
    base = os.path.join(support, "agent-design-runs")
    runs = []
    for rid in _listdir(base):
        d = os.path.join(base, rid)
        if rid.startswith(".") or not os.path.isdir(d):
            continue
        meta = _read_json(os.path.join(d, "run.json")) or _read_json(os.path.join(d, "manifest.json")) or {}
        files = _listdir(d)
        try:
            mtime = os.path.getmtime(d)
        except OSError:
            mtime = 0
        runs.append({"id": rid, "title": _s(meta.get("title") or meta.get("name") or meta.get("objective"), 300) or rid,
                     "state": _s(meta.get("state") or meta.get("status"), 40) or None,
                     "stage": _s(meta.get("stage"), 80) or None, "files": files[:60], "mtime": mtime,
                     "escalations": sum(1 for f in files if "escalat" in f), "decisions": sum(1 for f in files if "decision" in f or "adjudic" in f)})
    runs.sort(key=lambda r: r["mtime"], reverse=True)
    return {"runs": runs[:limit],
            "note": None if runs else "No agent design run on this Mac yet. Start one from Factory › Agent run on the Mac."}
