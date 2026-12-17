"""roof-bridge 0.15.0 · the iPad's full-parity pieces (LAB-ONEROOF-IPAD v6): every Settings pane and the Workbench canvas.

Settings (LAB-2876)  the Mac app's preferences (its defaults domain, key `settings`: one JSON blob), grouped into the Mac's
                     twelve Settings panes (SettingsView.v2Panes) with secrets left out. Read-only: the Mac app owns the
                     domain and writes it back whole, so a change from the iPad would be lost; changing stays on the Mac.
Workbench (LAB-2876) the system map the Mac draws (SystemMap.graph): intake's six steps, then each recipe of the system
                     project as its stages (blocks), transitions (wires), gates (people) and writes, read from
                     recipes/*.yaml. The iPad lays it out, pans, zooms and lets you draw on it with the Pencil; its
                     structure is read-only, as on the Mac (GraphEditor.structureLock).
"""
import json
import os
import plistlib
import re
import subprocess

BUNDLE = "io.github.gaurav8936.oneroof"
PANES = ["General", "Appearance", "Seats & accounts", "Notifications", "On-device model", "Foundations", "Learn", "Shortcuts",
         "Updates", "Permissions", "Linear", "Evals", "Connectors"]   # 0.20.0: Connectors (Mac 2.2.0, LAB-2988)
# Which pane shows a key (SettingsView's v2 panes); a key not listed goes to General.
PANE_OF = {
    # ONR-97 · hostedRuntime contains kitDirectory, storageDirectory and baseConfigPath.
    "enableGeminiCLI": "Seats & accounts", "shellCards": "Permissions", "linearWorkspaces": "Linear",
    "kitDirectory": "Seats & accounts", "storageDirectory": "Seats & accounts", "baseConfigPath": "Seats & accounts",
    "lookName": "Appearance", "followSystemAppearance": "Appearance", "tintRows": "Appearance", "stickerStyle": "Appearance",
    "ui2": "Appearance", "ui2Chosen": "Appearance", "panelThemes": "Appearance",
    "accounts": "Seats & accounts", "removedAccounts": "Seats & accounts", "agents": "Seats & accounts", "hostedRuntime": "Seats & accounts",
    "hostedConnections": "Seats & accounts", "reviewOtherFamily": "Seats & accounts",
    "notifyNeedsYou": "Notifications", "notifyDone": "Notifications", "notifyLongCommands": "Notifications", "longCommandSeconds": "Notifications",
    "dockBadge": "Notifications", "dockHidden": "Notifications", "menuBarExtra": "Notifications",
    "localModelAutoStart": "On-device model", "localModelPath": "On-device model", "captionsModel": "On-device model",
    "projectsPath": "Foundations", "commonPath": "Foundations", "agenticEngineeringPath": "Foundations",
    "learnFolders": "Learn", "learnAutoAdvance": "Learn",
    "shortcuts": "Shortcuts", "globalHotkey": "Shortcuts",
    "startupCheck": "Updates", "setupDone": "Updates",
    "permissionModes": "Permissions", "permissionFlags": "Permissions", "permissionDefaultsVersion": "Permissions",
    "terminalApprovalCard": "Permissions", "stepReview": "Permissions", "doneWhenRequired": "Permissions",
    "evalsRedesign": "Evals",
}
SECRET = re.compile(r"(key|token|secret|password|auth|credential)", re.I)


def _redact(v, depth=0):
    if isinstance(v, dict):
        return {k: ("•••" if SECRET.search(k) and isinstance(x, str) and x else _redact(x, depth + 1)) for k, x in v.items()}
    if isinstance(v, list):
        return [_redact(x, depth + 1) for x in v[:40]]
    if isinstance(v, str) and len(v) > 400:
        return v[:400] + "…"
    return v


def read_defaults(bundle=BUNDLE):
    """The app's defaults domain as a dict (`defaults export`), {} when the app never ran."""
    try:
        p = subprocess.run(["/usr/bin/defaults", "export", bundle, "-"], capture_output=True, timeout=10)
        return plistlib.loads(p.stdout) if p.returncode == 0 and p.stdout else {}
    except Exception:   # noqa: BLE001 no domain / bad plist
        return {}


def settings(domain=None, linear_key=os.path.expanduser("~/.config/linear-commit-hook/api-key"),
             support=os.path.expanduser("~/Library/Application Support/One Roof")):
    d = domain if domain is not None else read_defaults()
    blob = d.get("settings")
    try:
        s = json.loads(blob) if isinstance(blob, (bytes, str)) else (blob if isinstance(blob, dict) else {})
    except ValueError:
        s = {}
    panes = {p: [] for p in PANES}
    for k in sorted(s):
        if SECRET.search(k):
            continue
        panes[PANE_OF.get(k, "General")].append({"key": k, "value": _redact(s[k])})
    panes["Linear"].append({"key": "apiKeyOnThisMac", "value": os.path.exists(linear_key)})
    import workplus
    home = os.path.dirname(os.path.dirname(os.path.dirname(linear_key)))
    for wid, (name, path) in workplus.workspaces(home, linear_key).items():
        panes["Linear"].append({"key": "workspace." + wid, "label": name,
                                "value": wid + (" · Key present" if workplus.linear_key(path) else " · Missing key on Mac")})
    for k, values in workplus.mapping(home).items():
        panes["Linear"].append({"key": k, "value": values or "Mac defaults"})
    evals = {k: d[k] for k in sorted(d) if k.startswith("evals.") and not SECRET.search(k)}
    for k, v in evals.items():
        panes["Evals"].append({"key": k, "value": _redact(v) if not isinstance(v, bytes) else "(data)"})
    try:   # 0.20.0 · Settings › Connectors: one line per connection (buildplus.py reads connections.yaml)
        import buildplus
        for c in buildplus.connections(support)["connections"]:
            # keyed by the connection's id (unique); `label` is shown as written (the iPad never splits it into words)
            panes["Connectors"].append({"key": "connector." + c["id"], "label": c["title"],
                                        "value": "%s · %s · %s" % (c["status"], c["secret"], ", ".join(c["allowed"]) or "no project")})
    except Exception:  # noqa: BLE001  (the pane stays empty rather than failing every pane)
        pass
    return {"panes": [{"name": p, "items": panes[p]} for p in PANES], "read": bool(s),
            "note": None if s else "One Roof has not saved its settings on this Mac yet."}


# ─────────────────────────────── Workbench ───────────────────────────────

INTAKE = [("intake.schema", "requests", "data", "schema check"), ("intake.input_gate", "input gate", "code", "checks · real"),
          ("intake.intent_scoring", "recogniser", "code", "intent scoring · rules"),
          ("intake.allowed", "allowed?", "code", "restrictions · controls"), ("intake.decision", "decision", "code", "route · person · refuse")]


def _read(path):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def recipe_graph(path):
    """One recipe file as blocks and wires: stages (with their role's agent and model), gates (people), writes and the end."""
    d = _read(path)
    if not isinstance(d, dict) or not isinstance(d.get("stages"), list):
        return None
    rid = d.get("recipe") or os.path.splitext(os.path.basename(path))[0]
    roles = d.get("roles") or {}
    blocks, wires = [], []
    for s in d["stages"]:
        if not isinstance(s, dict):
            continue
        r = roles.get(s.get("role") or s.get("id")) or {}
        blocks.append({"id": "%s/%s" % (rid, s["id"]), "label": s["id"], "kind": r.get("by") or "code", "agent": r.get("agent"),
                       "model": r.get("model"), "inputs": [i.get("name") for i in s.get("inputs") or [] if isinstance(i, dict)],
                       "outputs": [o.get("name") if isinstance(o, dict) else o for o in s.get("outputs") or []],
                       "canOnly": r.get("can_only")})
    for g in d.get("gates") or []:
        if isinstance(g, dict):
            blocks.append({"id": "%s/%s" % (rid, g.get("id")), "label": g.get("id"), "kind": "person", "agent": g.get("asks"),
                           "model": None, "inputs": g.get("shows") or [], "outputs": g.get("answers") or [], "canOnly": None})
    for w in d.get("writes") or []:
        if isinstance(w, dict):
            blocks.append({"id": "%s/%s" % (rid, w.get("id")), "label": w.get("id"), "kind": "write", "agent": w.get("system"),
                           "model": None, "inputs": sorted((w.get("fields") or {}).keys())[:8], "outputs": [], "canOnly": None})
    ids = {b["id"] for b in blocks}
    for t in d.get("transitions") or []:
        if not isinstance(t, dict):
            continue
        a, b = "%s/%s" % (rid, t.get("from")), "%s/%s" % (rid, t.get("to"))
        if b not in ids and t.get("to") in ("finish", "end"):
            b = "%s/finish" % rid
            if b not in ids:
                blocks.append({"id": b, "label": "finish", "kind": "finish", "agent": None, "model": None, "inputs": [], "outputs": [], "canOnly": None})
                ids.add(b)
        if a in ids and b in ids:
            when = t.get("when") or {}
            wires.append({"id": "%s/%s" % (rid, t.get("id") or "%s>%s" % (t.get("from"), t.get("to"))), "from": a, "to": b,
                          "says": t.get("says"), "when": "%s = %s" % (when.get("output"), when.get("equals")) if when.get("output") else None})
    for g in d.get("gates") or []:   # a gate's answers lead to its writes / finish
        if isinstance(g, dict):
            for ans in ("on_approve", "on_correct"):
                tgt = "%s/%s" % (rid, g.get(ans))
                if tgt in ids:
                    wires.append({"id": "%s/%s>%s" % (rid, g.get("id"), g.get(ans)), "from": "%s/%s" % (rid, g.get("id")), "to": tgt,
                                  "says": ans.replace("on_", ""), "when": None})
    return {"id": rid, "name": d.get("name") or rid, "useCase": d.get("use_case"), "pattern": d.get("pattern"), "lead": d.get("lead"),
            "dataClass": d.get("data_class"), "blocks": blocks, "wires": wires,
            "file": os.path.relpath(path, os.path.dirname(os.path.dirname(path)))}


def workbench(root):
    recipes = []
    rdir = os.path.join(root, "recipes")
    try:
        names = sorted(n for n in os.listdir(rdir) if n.endswith((".yaml", ".yml", ".json")) and ".layout." not in n and ".notes." not in n)
    except OSError:
        names = []
    for n in names:
        g = recipe_graph(os.path.join(rdir, n))
        if g:
            recipes.append(g)
    uc = _read(os.path.join(root, "intake/use_cases.json"))
    uc = uc.get("use_cases") if isinstance(uc, dict) else (uc or [])
    person = [u.get("id") for u in uc if isinstance(u, dict) and not u.get("recipe")]
    intake = [{"id": i, "label": l, "kind": k, "sub": s} for i, l, k, s in INTAKE]
    intake += [{"id": "intake.refused", "label": "refused", "kind": "finish", "sub": "the input gate or a restriction"},
               {"id": "intake.person", "label": "with a person", "kind": "person", "sub": " · ".join(person) or "restricted requests"}]
    routes = [{"from": "intake.decision", "to": "%s/%s" % (r["id"], r["blocks"][0]["label"]) if r["blocks"] else None,
               "useCase": r["useCase"], "recipe": r["id"]} for r in recipes]
    return {"root": root, "intake": intake, "recipes": recipes, "routes": [x for x in routes if x["to"]], "readOnly": True}
