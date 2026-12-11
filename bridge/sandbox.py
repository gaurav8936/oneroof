"""roof-bridge 0.14.0 · the iPad's SANDBOX places (LAB-ONEROOF-IPAD v5): Emulator, Trials and Learn.

Read-only, from the files the Mac's places read (One Roof 2.1.3):
Emulator (LAB-2875)  the system project (Acme 2015: system.yaml, intake/use_cases.json, recipes/, data/MANIFEST.yaml) from the
                     installed app's Resources/references, else the repo copy; and the emulator's saved state per project
                     (emulator-state/<id>/state.json: cases with their run, steps and review, the audit trail, eval runs).
                     The emulator itself runs inside the Mac app; starting it stays on the Mac.
Trials   (LAB-2875)  stored trial runs (trial-runs/<project key>/<n>.json): each run's counts, and one run's scenarios and
                     faults with their result, baseline change and failed expectations.
Learn    (LAB-2875)  the Agentic Engineering catalog (the kit's content/catalog.json, else the app's saved copy): bands,
                     tracks and every card. The radio, writing and the narration player are the shared web page on the iPad.
"""
import json
import glob
import os
import re
import subprocess

HOME = os.path.expanduser("~")
APP_REFS = "/Applications/One Roof.app/Contents/Resources/references"
REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def _read_json(path):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def _brief(v, n=400):
    return (v or "")[:n] if isinstance(v, str) else v


# ─────────────────────────────── Emulator ───────────────────────────────

def project_roots(refs=(APP_REFS, os.path.join(REPO, "references"))):
    """System projects by id: the installed app's references first, then the repo's (a folder with system.yaml/json)."""
    out = {}
    for base in refs:
        try:
            names = sorted(os.listdir(base))
        except OSError:
            continue
        for n in names:
            root = os.path.join(base, n)
            for f in ("system.yaml", "system.json", "system.yml"):
                if n not in out and os.path.exists(os.path.join(root, f)):
                    out[n] = root
    return out


def _system(root):
    """system.yaml is JSON in the shipped references (a JSON subset of YAML); a real YAML file gives its top-level scalars."""
    for f in ("system.json", "system.yaml", "system.yml"):
        p = os.path.join(root, f)
        d = _read_json(p)
        if isinstance(d, dict):
            return d
        if os.path.exists(p):
            out = {}
            with open(p) as fh:
                for line in fh:
                    m = re.match(r"^([A-Za-z_]+):\s*(.+?)\s*$", line)
                    if m:
                        out[m.group(1)] = m.group(2).strip("'\"")
            return out
    return {}


def _count(path, ext=None):
    try:
        return sum(1 for n in os.listdir(path) if not n.startswith(".") and (ext is None or n.endswith(ext)))
    except OSError:
        return 0


def project(root):
    s = _system(root)
    uc = _read_json(os.path.join(root, "intake/use_cases.json"))
    uc = uc.get("use_cases") if isinstance(uc, dict) else uc
    data = {}
    for d in ("dockets", "documents", "requests", "recordings", "register"):
        n = _count(os.path.join(root, "data", d))
        if n:
            data[d] = n
    return {"id": s.get("id") or os.path.basename(root), "name": s.get("name") or os.path.basename(root), "version": s.get("version"),
            "customer": s.get("customer"), "purpose": s.get("purpose"), "regulators": s.get("regulators") or [],
            "archetypes": s.get("archetypes") or [], "dataClasses": s.get("data_classes") or [], "readOnly": bool(s.get("read_only")),
            "snapshotOf": s.get("snapshot_of"), "root": root,
            "useCases": [{"id": u.get("id"), "title": u.get("title"), "description": _brief(u.get("description"), 300)}
                         for u in (uc or []) if isinstance(u, dict)],
            "recipes": _count(os.path.join(root, "recipes")), "agents": _count(os.path.join(root, "agents")), "data": data}


def _case(c):
    run = c.get("run") if isinstance(c.get("run"), dict) else {}
    review = c.get("review") if isinstance(c.get("review"), dict) else {}
    steps = []
    for st in c.get("steps") or []:
        if isinstance(st, dict):
            steps.append({"role": st.get("role") or st.get("name") or st.get("step"), "model": st.get("model"),
                          "status": st.get("status") or st.get("result"), "ms": st.get("ms"),
                          "summary": _brief(st.get("summary") or st.get("output") if isinstance(st.get("summary") or st.get("output"), str) else None, 300)})
    return {"id": c.get("id"), "createdAt": c.get("created_at"), "useCase": c.get("use_case"), "recipe": c.get("recipe"),
            "state": c.get("state"), "channel": c.get("channel"), "sender": c.get("sender"), "text": _brief(c.get("text"), 600),
            "mode": run.get("mode"), "ms": run.get("ms"), "cost": run.get("cost_usd"), "steps": steps,
            "review": {k: review.get(k) for k in ("state", "queue", "reviewer", "decision") if k in review} or None}


def emulator(support, roots=None):
    roots = roots if roots is not None else project_roots()
    out = []
    for pid, root in roots.items():
        p = project(root)
        st = _read_json(os.path.join(support, "emulator-state", pid, "state.json")) or {}
        cases = [_case(c) for c in st.get("cases") or [] if isinstance(c, dict)]
        cases.sort(key=lambda c: c.get("createdAt") or 0, reverse=True)
        audit = [{"seq": a.get("seq"), "ts": a.get("ts"), "kind": a.get("kind"), "actor": a.get("actor"), "subject": a.get("subject"),
                  "detail": a.get("detail")} for a in (st.get("audit") or [])[-60:] if isinstance(a, dict)]
        audit.reverse()
        p.update({"cases": cases[:60], "audit": audit, "evalRuns": len(st.get("eval_runs") or []), "work": len(st.get("work") or []),
                  "saved": bool(st)})
        out.append(p)
    return {"projects": out, "note": None if out else "No system project on this Mac (One Roof's references are missing)."}


# ─────────────────────────────── Trials ───────────────────────────────

RUN_FIELDS = ("number", "at", "mode", "target", "set", "trigger", "passed", "failed", "changed", "skipped", "total", "seconds")


def _scenario(s):
    exp = s.get("expectations") or []
    failed = [e for e in exp if isinstance(e, dict) and str(e.get("result") or e.get("status") or "").lower() in ("fail", "failed")]
    return {"code": s.get("code"), "id": s.get("id"), "title": s.get("title"), "result": s.get("result"), "baseline": s.get("baseline"),
            "baselineDiff": [str(x)[:200] for x in (s.get("baseline_diff") or [])[:6]], "tags": s.get("tags") or [], "seconds": s.get("seconds"),
            "expectations": len(exp), "failedExpectations": [_brief(e.get("text") or e.get("expect") or e.get("id") or json.dumps(e), 240) for e in failed[:6]],
            "fault": str(s.get("code") or "").startswith("F-")}


def trials(support, key=None, number=None):
    base = os.path.join(support, "trial-runs")
    projects = []
    try:
        keys = [k for k in os.listdir(base) if os.path.isdir(os.path.join(base, k))]
    except OSError:
        keys = []
    for k in keys:
        runs = []
        for n in os.listdir(os.path.join(base, k)):
            m = re.match(r"^(\d+)\.json$", n)
            if not m:
                continue
            d = _read_json(os.path.join(base, k, n))
            if isinstance(d, dict):
                runs.append(dict({f: d.get(f) for f in RUN_FIELDS}, number=int(m.group(1)), project=(d.get("project") or {}).get("name")))
        if runs:
            runs.sort(key=lambda r: r["number"], reverse=True)
            projects.append({"key": k, "name": runs[0].get("project") or k, "runs": runs, "newest": max(str(r.get("at") or "") for r in runs)})
    projects.sort(key=lambda p: p["newest"], reverse=True)
    out = {"projects": [{k: v for k, v in p.items()} for p in projects[:40]], "run": None}
    pick = next((p for p in projects if p["key"] == key), None) if key else (projects[0] if projects else None)
    if pick:
        n = number if number is not None else pick["runs"][0]["number"]
        d = _read_json(os.path.join(base, pick["key"], "%d.json" % n))
        if isinstance(d, dict):
            scen = [_scenario(s) for s in d.get("scenarios") or [] if isinstance(s, dict)]
            out["run"] = dict({f: d.get(f) for f in RUN_FIELDS}, key=pick["key"], number=n, project=(d.get("project") or {}).get("name"),
                              scenarios=scen, problems=d.get("problems") or {})
    if not projects:
        out["note"] = "No trial has run on this Mac yet. Run one from Trials on the Mac (or `roof trials run`)."
    return out


TRIALS_BINS = ("/Applications/One Roof.app/Contents/MacOS/oneroof-trials", os.path.join(REPO, "app/.build/release/oneroof-trials"),
               os.path.join(REPO, "app/.build/debug/oneroof-trials"))


def start_trial(project_id=None, set_name=None, roots=None, bins=TRIALS_BINS, popen=subprocess.Popen):
    """Start `oneroof-trials run` on a system project in the background, mock mode only (no model is called, nothing is
    spent): the run is stored like one started on the Mac and shows in Trials when it finishes (a few seconds)."""
    roots = roots if roots is not None else project_roots()
    root = roots.get(project_id) if project_id else next(iter(roots.values()), None)
    if not root:
        raise ValueError("no system project on this Mac")
    if set_name and not re.match(r"^[A-Za-z0-9_.-]{1,40}$", set_name):
        raise ValueError("bad set name")
    exe = next((b for b in bins if os.path.exists(b)), None)
    if not exe:
        raise ValueError("the trials runner is not on this Mac (install One Roof)")
    cmd = [exe, "run", "--project", root, "--mode", "mock", "--target", "emulator", "--trigger", "One Roof for iPad"]
    if set_name:
        cmd += ["--set", set_name]
    popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    return {"ok": True, "started": True, "project": os.path.basename(root), "set": set_name or "all", "mode": "mock"}


# ─────────────────────────────── Learn ───────────────────────────────

def catalog_path():
    for p in (os.path.join(os.environ.get("ONEROOF_AE_PATH") or "", "content/catalog.json"),
              *sorted(c for c in glob.glob(os.path.join(HOME, "Projects", "*", "*", "content", "catalog.json"))
                      if os.path.exists(os.path.join(os.path.dirname(os.path.dirname(c)), "kit/loops/catalog.json"))),
              "/Applications/One Roof.app/Contents/Resources/agentic_engineering/learn/catalog.json"):
        if p and os.path.exists(p):
            return p
    return None


def learn(path=None):
    path = path or catalog_path()
    d = _read_json(path) if path else None
    if not isinstance(d, dict):
        return {"cards": [], "bands": [], "note": "The Agentic Engineering catalog is not on this Mac."}
    cards = [{"slug": c.get("slug"), "name": c.get("name"), "title": c.get("title") or c.get("name"), "subtitle": c.get("subtitle"),
              "kind": c.get("kind"), "track": c.get("track"), "description": _brief(c.get("description"), 400),
              "triggers": (c.get("triggers") or [])[:4], "seconds": c.get("est_seconds"), "status": c.get("status")}
             for c in d.get("cards") or [] if isinstance(c, dict) and c.get("status", "active") == "active"]
    bands = [{"id": b.get("id"), "n": b.get("n"), "zone": b.get("zone"), "title": b.get("title"), "subtitle": b.get("subtitle"),
              "definition": _brief(b.get("definition"), 500), "tracks": [t if isinstance(t, str) else t.get("id") for t in b.get("tracks") or []],
              "startHere": [s if isinstance(s, str) else s.get("slug") for s in b.get("start_here") or []]}
             for b in d.get("bands") or [] if isinstance(b, dict)]
    return {"title": d.get("title"), "edition": d.get("edition"), "counts": d.get("counts") or {}, "bands": bands, "cards": cards,
            "web": "https://zibajoon.com/learn"}
