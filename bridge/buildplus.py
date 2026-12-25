"""roof-bridge 0.20.0 · the places the Mac gained after iPad v7 (ONR-IPHONE · iPad parity with One Roof 2.2.6).

Read-only, from the same files the Mac's pages read:
Tools        (Mac 2.2.0, LAB-2982)  the catalog: the open project's `tools/*.json|yaml` contracts (JSON syntax), the built-in
                                    and human tools (ToolRunner.swift BuiltInTools, HumanTools.swift), imported MCP tools
                                    (`tools-mcp/<server>.json`), connector actions; MCP servers to import (the project's
                                    `.mcp.json`, `~/.claude.json`) and the project's conversation designs.
Experiments  (Mac 2.2.0, LAB-3007)  experiment files (`*.experiment.yaml|json`: the project's `experiments/`, the example the
                                    app ships, the evals data folder) and every run folder the runner wrote
                                    (`evals/experiments/<id>/`: experiment.json, summary.json, runs.jsonl).
Connectors   (Settings › Connectors, LAB-2988)  `connections.yaml` (JSON syntax) in One Roof's data folder, or the starter
                                    set a new Mac sees.
Trying a call, running tests, importing a server, running an experiment and editing a connection stay on the Mac (they
run code, call models or touch the Keychain there).
"""
import json
import os
import re

HOME = os.path.expanduser("~")
APP_RES = "/Applications/One Roof.app/Contents/Resources"

# ToolRunner.swift `BuiltInTools.all` and HumanTools.swift `HumanTools.all`; tests/test_buildplus.py checks the ids still match.
BUILT_IN = [
    ("oneroof.list_files", "List files", "List the files in a folder of the open project (read-only).", "none"),
    ("oneroof.read_file", "Read a file", "Read one text file of the open project (read-only, at most 64 KB).", "none"),
    ("oneroof.json_get", "Read a JSON value", "Read one value from a JSON file of the open project by its dotted path.", "none"),
    ("oneroof.clock", "Today's date", "Today's date and time on this Mac (no side effects).", "none"),
]
HUMAN = [
    ("ask", "Ask a question", "Ask the person one question and wait for their answer in words."),
    ("confirm", "Confirm an action", "Show the action about to happen and wait for yes or no. Nothing writes until the person says yes."),
    ("choose", "Choose from options", "Offer a short list of options and wait for the person to pick one."),
    ("form", "Fill a form", "Ask for several named values at once (each field a label and a type)."),
    ("preview", "Show a preview", "Show what will be sent or written, for the person to read before it goes."),
]
# ConnectorService (Connections.swift): raw value → (title, kind, default secret)
SERVICES = {
    "gmail": ("Gmail", "oauth-app", "keychain:google-oauth"), "google-calendar": ("Google Calendar", "oauth-app", "keychain:google-oauth"),
    "google-drive": ("Google Drive", "oauth-app", "keychain:google-oauth"), "slack": ("Slack", "api", "keychain:slack-bot-token"),
    "linear": ("Linear", "api", "oneroof-linear:"), "github": ("GitHub", "api", "gh-cli:"), "postgres": ("Postgres", "database", "keychain:postgres"),
    "sqlite": ("SQLite", "database", "none"), "http": ("HTTP / REST", "http", "none"), "mcp": ("MCP server", "mcp-stdio", "none"),
}
STARTER = ["gmail", "google-calendar", "google-drive", "slack", "linear", "github", "postgres", "sqlite", "http"]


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


def _home_rel(p):
    return "~" + p[len(HOME):] if p and p.startswith(HOME) else p


# MARK: Connectors

def connections(support):
    """Settings › Connectors: the registry, or the starter set (the Mac writes nothing until something changes)."""
    path = os.environ.get("ONEROOF_CONNECTIONS") or os.path.join(support, "connections.yaml")
    d = _read_json(path)
    out, starter = [], not isinstance(d, dict)
    if isinstance(d, dict):
        for c in d.get("connections") or []:
            # Connection.parse: an entry with no id or an unknown service is skipped, never an error for the whole file
            if isinstance(c, dict) and isinstance(c.get("id"), str) and c["id"] and isinstance(c.get("service"), str) \
                    and c["service"] in SERVICES:
                out.append(_conn(c))
    else:
        for s in STARTER:
            c = {"id": s, "service": s}
            if s == "sqlite":
                c = {"id": "sqlite-example", "service": s, "title": "SQLite · example desks"}
            elif s == "http":
                c = {"id": "http-example", "service": s, "title": "HTTP · GitHub's public API", "endpoint": "https://api.github.com"}
            out.append(_conn(c))
        if os.path.exists(os.path.join(APP_RES, "examples/mcp-servers/desk-notes/server.py")):
            out.append(_conn({"id": "mcp-desk-notes", "service": "mcp", "title": "MCP · desk notes (example)", "secret": "none"}))
    return {"file": _home_rel(path), "starter": starter, "connections": out}


def _allowed(c):
    """Connection.parse: an absent `allowed` means every project; a list keeps its strings; anything else (null, a string,
    an object) reads as an empty list, which allows no project."""
    if "allowed" not in c:
        return ["*"]
    v = c.get("allowed")
    return [x for x in v if isinstance(x, str)] if isinstance(v, list) else []


def may_be_used(c, project):
    """Connection.mayBeUsed(in:): "*", the project folder's name, or its full path. An empty list allows no project."""
    allowed = _allowed(c)
    if "*" in allowed:
        return True
    return bool(project) and (os.path.basename(project.rstrip("/")) in allowed or project in allowed)


def _conn(c):
    title, kind, secret = SERVICES[c["service"]]
    h = c.get("health") if isinstance(c.get("health"), dict) else {}
    return {"id": c["id"], "service": c["service"], "title": c.get("title") or title, "kind": c.get("kind") or kind,
            "account": c.get("account"), "endpoint": c.get("endpoint"), "secret": c.get("secret") or secret,
            "allowed": _allowed(c), "scopes": c.get("scopes") or [],
            "status": h.get("status") or "untested", "detail": h.get("detail") or "not tested yet", "checked": h.get("checked")}


# MARK: Tools

def _contract(v, group, path=None):
    run = v.get("run") if isinstance(v.get("run"), dict) else {}
    side = v.get("side_effects") or v.get("sideEffects") or "none"
    perms = v.get("permissions") if isinstance(v.get("permissions"), dict) else {}
    cost = v.get("cost") if isinstance(v.get("cost"), dict) else {}
    return {"id": v.get("id", ""), "name": v.get("name") or v.get("id", ""), "summary": v.get("summary") or v.get("description") or "",
            "version": v.get("version") or "", "kind": v.get("kind") or run.get("kind") or "", "group": group,
            "sideEffects": side if isinstance(side, str) else "write", "approval": perms.get("approval") or v.get("approval") or "",
            # oneroof:tools@1 keeps these nested (ToolContract.swift): permissions.approval, cost.class
            "cost": cost.get("class") or v.get("cost_class") or "", "file": path,
            "input": sorted((v.get("input") or {}).get("properties", {}).keys()) if isinstance(v.get("input"), dict) else []}


def tools(support, project=None):
    """The Tools place: catalog groups in the Mac's order, MCP servers to import, conversations, findings."""
    groups = {"This project": [], "Built in": [], "MCP servers": [], "Connectors": []}
    findings = []
    ids = set()
    for i, n, s, side in BUILT_IN:
        groups["Built in"].append({"id": i, "name": n, "summary": s, "version": "1.0.0", "kind": "builtin", "group": "Built in",
                                   "sideEffects": side, "approval": "none", "cost": "free", "file": None, "input": []})
    for ui, n, s in HUMAN:
        groups["Built in"].append({"id": "human." + ui, "name": n, "summary": s, "version": "1.0.0", "kind": "human", "group": "Built in",
                                   "sideEffects": "none", "approval": "none", "cost": "free", "file": None, "input": []})
    ids |= {t["id"] for t in groups["Built in"]}
    conversations = []
    if project and os.path.isdir(project):
        tdir = os.path.join(project, "tools")
        for n in _listdir(tdir):
            if not n.endswith((".yaml", ".yml", ".json")):
                continue
            v = _read_json(os.path.join(tdir, n))
            if not isinstance(v, dict) or not v.get("id"):
                findings.append({"ok": False, "tool": n, "message": n + " is not a contract One Roof can read here (the Mac checks it in full)"})
                continue
            if v["id"] in ids:
                findings.append({"ok": False, "tool": v["id"], "message": v["id"] + " clashes with a built-in tool's id"})
                continue
            ids.add(v["id"])
            groups["This project"].append(_contract(v, "This project", "tools/" + n))
        for n in _listdir(os.path.join(project, "conversations")):
            if n.endswith((".yaml", ".json")):
                v = _read_json(os.path.join(project, "conversations", n))
                if isinstance(v, dict):
                    steps = v.get("steps") or []
                    conversations.append({"id": v.get("id") or n.rsplit(".", 1)[0], "title": v.get("name") or v.get("title") or v.get("id") or n,
                                          "steps": len(steps), "tools": sorted({s.get("tool") for s in steps if isinstance(s, dict) and s.get("tool")})})
    mdir = os.environ.get("ONEROOF_TOOLS_MCP_DIR") or os.path.join(support, "tools-mcp")
    imported = []
    for n in _listdir(mdir):
        v = _read_json(os.path.join(mdir, n)) if n.endswith(".json") else None
        if not isinstance(v, dict):
            continue
        server = v.get("server") or n[:-5]
        ts = [t for t in v.get("tools") or [] if isinstance(t, dict) and t.get("name")]
        imported.append({"server": server, "name": v.get("server_name") or v.get("serverName") or server, "imported": v.get("imported"),
                         "source": v.get("source") or "", "tools": len(ts)})
        for t in ts:
            tid = "mcp.%s.%s" % (server, t["name"])
            if tid not in ids:
                ids.add(tid)
                groups["MCP servers"].append({"id": tid, "name": t["name"], "summary": (t.get("description") or "").strip()[:240],
                                              "version": "", "kind": "mcp", "group": "MCP servers", "sideEffects": "unknown",
                                              "approval": "", "cost": "", "file": None,
                                              "input": sorted(((t.get("inputSchema") or {}).get("properties") or {}).keys())})
    for c in connections(support)["connections"]:
        if c["status"] in ("ok", "connected") and may_be_used(c, project):
            tid = "connector." + c["id"]
            groups["Connectors"].append({"id": tid, "name": c["title"], "summary": "Actions through %s (%s)." % (c["title"], c["kind"]),
                                         "version": "", "kind": "connector", "group": "Connectors", "sideEffects": "depends",
                                         "approval": "", "cost": "", "file": None, "input": []})
    return {"project": _home_rel(project) if project else None,
            "groups": [{"name": g, "tools": ts} for g, ts in groups.items() if ts],
            "servers": mcp_servers(project), "imported": imported, "conversations": conversations, "findings": findings}


def mcp_servers(project=None):
    """MCP servers One Roof can import from (MCPServers.discover): the project's .mcp.json, then ~/.claude.json."""
    out, seen = [], set()

    def add(block, source):
        if not isinstance(block, dict):
            return
        for name, s in sorted(block.items()):
            if name in seen or not isinstance(s, dict):
                continue
            seen.add(name)
            kind = "http" if s.get("url") else "stdio"
            out.append({"id": name, "source": source, "kind": kind,
                        "command": s.get("url") or " ".join([os.path.basename(str(s.get("command") or ""))] + [str(a) for a in (s.get("args") or [])][:3])})
    if project:
        v = _read_json(os.path.join(project, ".mcp.json"))
        if isinstance(v, dict):
            add(v.get("mcpServers"), os.path.basename(project) + "/.mcp.json")
    v = _read_json(os.path.join(HOME, ".claude.json"))
    if isinstance(v, dict):
        add(v.get("mcpServers"), "~/.claude.json")
    return out


# MARK: Experiments

_SCALAR = re.compile(r"^(\s*)([A-Za-z_][\w-]*):\s*(.*?)\s*(?:#.*)?$")


def experiment_file(path, source):
    """The list fields of a *.experiment.yaml (ExperimentFileInfo.read): id, title, system name/step/task_type, models, the
    incumbent, repeats, budget.max_usd. JSON files are read whole; YAML through a small block reader (no PyYAML here)."""
    if path.endswith(".json"):
        v = _read_json(path)
        if not isinstance(v, dict) or not v.get("id"):
            return None
        models = v.get("models") or []
        sys_ = v.get("system") or {}
        return {"path": _home_rel(path), "id": v["id"], "title": v.get("title") or v["id"], "system": sys_.get("name", ""),
                "step": sys_.get("step", ""), "taskType": sys_.get("task_type", ""),
                "models": [m if isinstance(m, str) else m.get("id") for m in models if m],
                "incumbent": next((m.get("id") for m in models if isinstance(m, dict) and m.get("incumbent")), None),
                "repeats": int(v.get("repeats") or 1), "maxUSD": (v.get("budget") or {}).get("max_usd"), "source": source}
    try:
        with open(path) as f:
            lines = f.read().splitlines()
    except OSError:
        return None
    top, section, models, inc, cur = {}, None, [], None, None
    sub = {"system": {}, "budget": {}}
    for raw in lines:
        if not raw.strip() or raw.lstrip().startswith("#"):
            continue
        indent = len(raw) - len(raw.lstrip())
        if indent == 0:
            m = _SCALAR.match(raw)
            section = m.group(2) if m else None
            if m and m.group(3) and not m.group(3).startswith(("|", ">")):
                top[m.group(2)] = m.group(3).strip("'\"")
            continue
        s = raw.strip()
        if section in sub:
            m = _SCALAR.match(raw)
            if m and indent <= 4 and m.group(3):
                sub[section][m.group(2)] = m.group(3).strip("'\"")
        elif section == "models":
            if s.startswith("- "):
                item = s[2:].strip()
                m = re.match(r"(?:\{\s*)?id:\s*([^,}#\s]+)", item)
                cur = (m.group(1) if m else item.split("#")[0].strip()).strip("'\"")
                if cur:
                    models.append(cur)
                if "incumbent: true" in item:
                    inc = cur
            elif s.startswith("incumbent:") and "true" in s and cur:
                inc = cur
    if not top.get("id"):
        return None
    try:
        reps = int(top.get("repeats") or 1)
    except ValueError:
        reps = 1
    try:
        mx = float(sub["budget"].get("max_usd")) if sub["budget"].get("max_usd") else None
    except ValueError:
        mx = None
    return {"path": _home_rel(path), "id": top["id"], "title": top.get("title") or top["id"], "system": sub["system"].get("name", ""),
            "step": sub["system"].get("step", ""), "taskType": sub["system"].get("task_type", ""), "models": models,
            "incumbent": inc, "repeats": reps, "maxUSD": mx, "source": source}


def _is_exp(n):
    return n.endswith((".experiment.yaml", ".experiment.yml", ".experiment.json"))


def experiments(support, project=None, examples=None):
    """The Experiments place's list: experiment files and run folders (newest first), each run summed from summary.json."""
    data = os.environ.get("ONEROOF_EVALS_DIR") or os.path.join(support, "evals")
    # ExperimentsCenter.examples: the Proposal desk's experiments, then the runner's commented example
    examples = examples if examples is not None else [os.path.join(APP_RES, "examples/proposal-desk/experiments"),
                                                      os.path.join(APP_RES, "evals/experiments")]
    files, seen = [], set()

    def scan(d, source):
        for n in _listdir(d):
            p = os.path.join(d, n)
            if _is_exp(n) and p not in seen:
                f = experiment_file(p, source)
                if f:
                    seen.add(p)
                    files.append(f)
    if project:
        scan(os.path.join(project, "experiments"), "project")
    for e in examples:
        scan(e, "example")
    root = os.path.join(data, "experiments")
    scan(root, "yours")
    runs = []
    for n in _listdir(root):
        folder = os.path.join(root, n)
        if not os.path.exists(os.path.join(folder, "experiment.json")):
            continue
        r = run_summary(folder)
        if r:
            runs.append(r)
    runs.sort(key=lambda r: r.get("mtime") or 0, reverse=True)
    return {"files": files, "runs": runs, "dataDir": _home_rel(data)}


def run_summary(folder, detail=False):
    exp = _read_json(os.path.join(folder, "experiment.json"))
    if not isinstance(exp, dict):
        return None
    s = _read_json(os.path.join(folder, "summary.json")) or {}
    models_in = [m if isinstance(m, str) else m.get("id") for m in exp.get("models") or [] if m]
    runs_path = os.path.join(folder, "runs.jsonl")
    try:
        mtime = os.path.getmtime(runs_path if os.path.exists(runs_path) else folder)
    except OSError:
        mtime = 0
    sys_ = exp.get("system") or {}
    models = []
    for mid in models_in:
        m = (s.get("models") or {}).get(mid) or {}
        models.append({"model": mid, "passRate": m.get("pass_rate"), "invalidRate": m.get("invalid_rate"), "fails": m.get("fails"),
                       "meanCost": m.get("mean_cost_usd"), "totalCost": m.get("total_cost_usd"), "p50": m.get("p50_latency_s"),
                       "p95": m.get("p95_latency_s"), "cells": m.get("cells"), "scored": m.get("scored"),
                       "onFront": mid in (s.get("pareto_front") or []), "incumbent": mid == s.get("incumbent")})
    reqs = 0
    try:
        with open(os.path.join(folder, "requests.jsonl")) as f:
            reqs = sum(1 for line in f if line.strip())
    except OSError:
        pass
    out = {"key": os.path.basename(folder.rstrip("/")),   # the run folder: unique, and what /api/experiments/<key> opens
           "id": exp.get("id") or os.path.basename(folder), "title": exp.get("title") or exp.get("id") or "", "folder": _home_rel(folder),
           "system": sys_.get("name", ""), "step": sys_.get("step", ""), "taskType": sys_.get("task_type", ""),
           "incumbent": s.get("incumbent"), "repeats": int(exp.get("repeats") or 1), "requests": reqs,
           "cells": s.get("cells"), "scored": s.get("scored"), "expected": reqs * len(models_in) * max(1, int(exp.get("repeats") or 1)),
           "totalCost": s.get("total_cost_usd"), "quality": s.get("quality_measure"), "generated": s.get("generated"),
           "front": s.get("pareto_front") or [], "models": models, "mock": bool(models_in) and all(m.startswith("mock/") for m in models_in),
           "summarised": bool(s), "mtime": mtime}
    if detail:
        per = []
        for rid, r in sorted((s.get("per_request") or {}).items()):
            per.append({"request": rid, "best": r.get("best"), "bestPassRate": r.get("best_pass_rate"), "cheapestPassing": r.get("cheapest_passing"),
                        "candidates": [{"model": c.get("model"), "passRate": c.get("pass_rate"), "meanCost": c.get("mean_cost_usd")} for c in r.get("candidates") or []]})
        out["perRequest"] = per
        out["matrix"] = [{"request": m.get("request_id"), "kind": m.get("kind"), "model": m.get("model"), "passRate": m.get("pass_rate"),
                          "n": m.get("n"), "invalid": m.get("invalid"), "failed": m.get("failed"), "meanCost": m.get("cost_usd_mean"),
                          "latency": m.get("latency_s_mean")} for m in s.get("matrix") or []]
    return out


def experiment_run(support, run_id):
    data = os.environ.get("ONEROOF_EVALS_DIR") or os.path.join(support, "evals")
    if not run_id or "/" in run_id or run_id.startswith("."):
        return None
    folder = os.path.join(data, "experiments", run_id)
    return run_summary(folder, detail=True) if os.path.isdir(folder) else None


# MARK: Projects

def projects(references, defaults=None, examples_dir=None):
    """ProjectCenter's list (V2Projects.swift): the bundled reference(s), the example desks the app bundles (a folder with
    system.yaml under Resources/examples), then the person's own projects (`studio.projects`) that still exist.
    references: {id: path} (sandbox.project_roots()). Returns [{"id", "name", "path", "example", "readOnly"}], ids unique."""
    out, seen = [], set()

    def add(pid, name, path, example, ro):
        if path in seen:
            return
        seen.add(path)
        base, n = pid, 2
        while any(o["id"] == pid for o in out):
            pid, n = "%s-%d" % (base, n), n + 1
        out.append({"id": pid, "name": name, "path": path, "example": example, "readOnly": ro})
    for pid, path in (references or {}).items():
        add(pid, pid, path, False, True)
    ex = examples_dir if examples_dir is not None else os.path.join(APP_RES, "examples")
    for n in _listdir(ex):
        p = os.path.join(ex, n)
        if os.path.exists(os.path.join(p, "system.yaml")):
            add(n, n.replace("-", " ").capitalize(), p, True, True)
    blob = (defaults or {}).get("studio.projects")
    try:
        mine = json.loads(blob) if isinstance(blob, (bytes, str)) else []
    except ValueError:
        mine = []
    for m in mine if isinstance(mine, list) else []:
        if isinstance(m, dict) and m.get("path") and os.path.isdir(m["path"]):
            add(os.path.basename(m["path"].rstrip("/")), m.get("name") or os.path.basename(m["path"]), m["path"], False, bool(m.get("readOnly")))
    return out


def project_path(plist, pid):
    """The picked project's folder: by id, else the first project (the Mac opens its current one)."""
    return next((p["path"] for p in plist if p["id"] == pid), plist[0]["path"] if plist else None)
