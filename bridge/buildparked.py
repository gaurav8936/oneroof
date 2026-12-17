"""ONR-100 · The BUILD tabs the iPad still lacked after 1.4.0, read the way the Mac computes them (helper 0.22.0).

Agents › Architecture   AgentArchitecture.derive (OneRoofCore/AgentDesign/AgentRoles.swift) on a project's system recipe:
                        the orchestrator, planner, workers, adjudicators and gates, each role's contract, budget and stop
                        rule, the wiring problems, and the steps in DAG order. Agents › Agents and › Models: the project's
                        agents/*.yaml and models.yaml.
Evals › Models          The Mac's Models & Cost Intelligence page (UI/Evals/EvalsModelsView.swift): closed-weight labs on
                        subscription seats, the verified open-weight families with every provider route and price
                        (HostedModel.verified, via buildparked.json), and whether this Mac has each provider's key.
Intake › Examples       IntakeContract.from + tryExamples (OneRoofCore/IntakeContract.swift) on the running system's use
                        cases and intents: would every example be recognised (✓ above the threshold, ≈ best guess only,
                        ✕ missed), plus the contract's problems. Preview sends one request to the system's POST /intake.
Emulator › The system,  `oneroof-trials check` (cross-place checks X1–X12) and the file layout; data/MANIFEST.yaml; the
  The dataset,          emulator's endpoints and each role's mode (computed in code, or replayed from recordings).
  Endpoints and mocks
BUILD › Capabilities    Capability.status (OneRoofCore/Studio.swift) for the blueprint's 85 capabilities (buildparked.json)
                        against a snapshot of the running system, the same reads SystemSnapshot.take makes.

Read-only except the Intake preview, which only sends a request to the person's own running system (as the Mac's
"Send to intake" does). Nothing here calls a model.
"""
import json
import os
import subprocess

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, "buildparked.json")


def _read_json(path):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def _data():
    return _read_json(DATA) or {"capabilities": [], "hosted": [], "families": []}


def _listdir(p):
    try:
        return sorted(os.listdir(p))
    except OSError:
        return []


def _s(v):
    return v if isinstance(v, str) else None


def _strings(v):
    return [x for x in v if isinstance(x, str)] if isinstance(v, list) else []


def _num(v):
    return float(v) if isinstance(v, (int, float)) and not isinstance(v, bool) else None


def _obj(v):
    return v if isinstance(v, dict) else {}


def _arr(v):
    return v if isinstance(v, list) else []


# ─────────────────────────────── a system project (SystemProject.swift) ───────────────────────────────

def _stem(name):
    return os.path.splitext(name)[0]


def _folder(root, sub):
    """Every JSON file (and JSON-subset .yaml) in `root/sub`, sorted, as (name, value)."""
    out = []
    d = os.path.join(root, sub)
    for n in _listdir(d):
        if os.path.splitext(n)[1] in (".json", ".yaml", ".yml"):
            v = _read_json(os.path.join(d, n))
            if v is not None:
                out.append((n, v))
    return out


def load(root):
    recipes = []
    for n, v in _folder(root, "recipes"):
        if isinstance(v, dict):
            recipes.append(v if "id" in v else dict(v, id=v.get("recipe") or _stem(n)))
    agents = []
    for n, v in _folder(root, "agents"):
        if isinstance(v, dict):
            agents.append(v if "id" in v else dict(v, id=_stem(n)))
    models = None
    for f in ("models.yaml", "models.yml", "models.json"):
        models = _read_json(os.path.join(root, f))
        if models is not None:
            break
    models = _arr(_obj(models).get("models")) if isinstance(models, dict) else _arr(models)
    requests = []
    for _, v in _folder(root, "data/requests"):
        requests += v if isinstance(v, list) else [v]
    system = None
    for f in ("system.yaml", "system.yml", "system.json"):
        system = _read_json(os.path.join(root, f))
        if isinstance(system, dict):
            break
    return {"recipes": recipes, "agents": agents, "models": [m for m in models if isinstance(m, dict)],
            "requests": [r for r in requests if isinstance(r, dict)], "system": system if isinstance(system, dict) else {}}


def system_recipe(p):
    """DesignRun.recipe: the first recipe with stages that is not a builder."""
    return next((r for r in p["recipes"] if _arr(r.get("stages")) and r.get("kind") != "builder"), None)


# ─────────────────────────────── Agents › Architecture (AgentRoles.swift) ───────────────────────────────

PLANNER_TASKS, PLANNER_ROLES = {"plan"}, {"planner", "splitter"}
ADJUDICATOR_TASKS = {"critique", "judge"}
ADJUDICATOR_ROLES = {"critic", "judge", "checker", "checks", "tester", "guard", "verifier", "prover"}
CASE_INPUTS = {"request", "document", "controls"}
TIER_PRICES = {"lowest": 0.1, "low": 1, "medium": 3, "high": 15}   # ToolTiers.swift TierPrices.perThousand
TITLES = {"orchestrator": "Orchestrator", "planner": "Planner", "worker": "Worker", "adjudicator": "Adjudicator", "person": "Person"}
DECIDES = {"orchestrator": "what runs next, retries, and when a budget stops the run",
           "planner": "the parts and what each must say",
           "worker": "nothing beyond its own part",
           "adjudicator": "accept, revise once, or hand to a person, with the evidence",
           "person": "sign-off and anything the adjudicator hands up"}


def _by(d):
    return _s(d.get("by")) or ("code" if "command" in d else "model")


def kind(role, d):
    task = _s(d.get("task_type")) or ""
    if _by(d) == "person":
        return "person"
    if task in PLANNER_TASKS or role in PLANNER_ROLES:
        return "planner"
    if task in ADJUDICATOR_TASKS or role in ADJUDICATOR_ROLES:
        return "adjudicator"
    return "worker"


def budget(by, tier, timeout):
    if by == "code":
        return {"seconds": timeout if timeout is not None else 20, "costUnits": 0, "retries": 1}
    units = TIER_PRICES.get(tier or "", TIER_PRICES["low"]) * 4
    return {"seconds": 60 if tier in ("medium", "high") else 30, "costUnits": units, "retries": 1}


def _port(p, values=False):
    p = _obj(p)
    out = {"name": _s(p.get("name")) or "", "type": _s(p.get("type")) or "any", "required": True}
    if values and isinstance(p.get("values"), list):
        out["values"] = _strings(p.get("values"))
    return out


def derive(recipe, agents=(), models=()):
    """AgentArchitecture.derive, line for line."""
    role_defs = _obj(recipe.get("roles"))
    agent_by_id = {}
    for a in agents:
        if isinstance(a.get("id"), str) and a["id"] not in agent_by_id:
            agent_by_id[a["id"]] = a
    tier_by_model = {}
    for m in models:
        if isinstance(m.get("id"), str) and m["id"] not in tier_by_model:
            tier_by_model[m["id"]] = _s(m.get("cost_tier")) or ""
    gates = [{"id": _s(g.get("id")) or "", "asks": _s(g.get("asks")) or "a person", "answers": _strings(g.get("answers"))}
             for g in map(_obj, _arr(recipe.get("gates")))]
    gate_ids = {g["id"] for g in gates}
    escalate_to = {}
    for t in map(_obj, _arr(recipe.get("transitions"))):
        f, to = _s(t.get("from")), _s(t.get("to"))
        if not f or not to:
            continue
        w = _obj(t.get("when"))
        vals = _strings(w.get("equals") if isinstance(w.get("equals"), list) else [w.get("equals")]) + _strings(w.get("in"))
        if "escalate" in vals and f not in escalate_to and to != f:
            escalate_to[f] = to
    roles, planner_scopes = [], set()
    for st in map(_obj, _arr(recipe.get("stages"))):
        sid = _s(st.get("id"))
        if not sid:
            continue
        role_name = _s(st.get("role")) or sid
        d = _obj(role_defs.get(role_name))
        agent_id = _s(d.get("agent")) or role_name
        agent = _obj(agent_by_id.get(agent_id))
        by = _by(d)
        model = _s(d.get("model")) or _s(agent.get("model"))
        k = kind(role_name, d)
        ins = [_port(p) for p in _arr(st.get("inputs"))]
        outs = [_port(p, values=True) for p in _arr(st.get("outputs"))]
        if k == "planner":
            planner_scopes |= {o["name"] for o in outs if o["type"] == "scope"}
        cmd = d.get("command")
        tools = _strings(cmd if isinstance(cmd, list) else [cmd]) + _strings(agent.get("tools_context"))
        if k == "planner":
            stop = "stops when every part has a plan item, or escalates when the request cannot be planned"
        elif k == "adjudicator":
            stop = ("stops after one pass of its checks; any failure is evidence for the decision" if by == "code"
                    else "stops after one scored pass of the rubric; never blocks on its own")
        elif k == "person":
            stop = "the person's answer"
        else:
            stop = "stops when its declared outputs are filled (result ok), or returns escalate; never past its budget"
        roles.append({"id": sid, "role": role_name, "kind": k, "by": by, "agent": agent_id, "model": model,
                      "taskType": _s(d.get("task_type")), "does": _s(d.get("does")) or "", "inputs": ins, "outputs": outs,
                      "tools": tools, "dataClasses": _strings(_obj(agent.get("permissions")).get("data_classes")),
                      "budget": budget(by, tier_by_model.get(model) if model else None, _num(d.get("timeout"))),
                      "stopRule": stop, "escalatesTo": escalate_to.get(sid) or (gates[0]["id"] if gates else "a person"),
                      "fanOutOver": None})
    for r in roles:
        if r["kind"] == "worker":
            p = next((i for i in r["inputs"] if i["type"] == "scope" and i["name"] in planner_scopes), None)
            if p:
                r["fanOutOver"] = p["name"]
    minutes = _num(_obj(recipe.get("budget")).get("minutes"))
    orchestrator = {"id": "orchestrator", "role": "orchestrator", "kind": "orchestrator", "by": "code", "agent": "one-roof-dag-runner",
                    "model": None, "taskType": None,
                    "does": "Runs the plan as a DAG: starts each step when its inputs are ready, fans out per part, joins, retries once, "
                            "enforces budgets, and hands failures to the adjudicator.",
                    "inputs": [{"name": "request", "type": "request", "required": True}],
                    "outputs": [{"name": "run", "type": "record", "required": True}],
                    "tools": ["DagRunner", "RunStaging", "ContextPacks"], "dataClasses": [],
                    "budget": {"seconds": (minutes if minutes is not None else 4) * 60,
                               "costUnits": sum(r["budget"]["costUnits"] for r in roles), "retries": 0},
                    "stopRule": "stops when every reachable step is done, a step escalates, or the run budget is spent",
                    "escalatesTo": gates[0]["id"] if gates else "a person", "fanOutOver": None}
    roles.insert(0, orchestrator)
    problems, produced = [], set(CASE_INPUTS)
    for r in roles[1:]:
        produced |= {o["name"] for o in r["outputs"]}
    for r in roles[1:]:
        for i in r["inputs"]:
            if i["name"] not in produced:
                problems.append('%s: input "%s" is produced by no step' % (r["id"], i["name"]))
    if not any(r["kind"] == "adjudicator" for r in roles):
        problems.append("no adjudicator: every quality call falls to a person")
    if not any(r["kind"] == "worker" for r in roles):
        problems.append("no worker")
    ids = {r["id"] for r in roles}
    for r in roles[1:]:
        if gate_ids and r["escalatesTo"] != "end" and r["escalatesTo"] not in gate_ids and r["escalatesTo"] not in ids:
            problems.append('%s: escalates to "%s", which is neither a gate nor a step' % (r["id"], r["escalatesTo"]))
    for r in roles:
        r["title"], r["decides"] = TITLES[r["kind"]], DECIDES[r["kind"]]
    return {"recipeId": _s(recipe.get("recipe")) or _s(recipe.get("id")) or "", "recipeName": _s(recipe.get("name")) or "",
            "roles": roles, "gates": gates, "problems": problems}


def levels(arch):
    """The steps in DAG order: a step's level is one more than the deepest step that produces one of its inputs (the
    case's own inputs are ready at the start). Steps on one level can run together."""
    steps = [r for r in arch["roles"] if r["kind"] != "orchestrator"]
    makers = {}
    for r in steps:
        for o in r["outputs"]:
            if o["type"] != "result":
                makers.setdefault(o["name"], []).append(r["id"])
    level = {}
    for _ in range(len(steps) + 1):
        changed = False
        for r in steps:
            deps = [m for i in r["inputs"] if i["name"] not in CASE_INPUTS for m in makers.get(i["name"], []) if m != r["id"]]
            lv = 1 + max([level.get(d, 0) for d in deps] or [0])
            if level.get(r["id"]) != lv and lv <= len(steps):
                level[r["id"]], changed = lv, True
        if not changed:
            break
    out = {}
    for r in steps:
        out.setdefault(level.get(r["id"], 1), []).append(r["id"])
    return [{"level": k, "steps": v} for k, v in sorted(out.items())]


def architecture(plist, pid=None):
    """Agents › Architecture, Agents and Models for one project (the Mac falls back to the Proposal desk when the open
    project has no system recipe; the iPad lists the projects that have one)."""
    designable = []
    for p in plist:
        proj = load(p["path"])
        if system_recipe(proj):
            designable.append((p, proj))
    choices = [{"id": p["id"], "name": p["name"], "example": p.get("example", False)} for p, _ in designable]
    pick = next(((p, proj) for p, proj in designable if p["id"] == pid), None)
    if pick is None:
        pick = next(((p, proj) for p, proj in designable if os.path.basename(p["path"]) == "proposal-desk"), None) or \
            (designable[0] if designable else None)
    if not pick:
        return {"projects": choices, "project": None,
                "note": "No project here has a system recipe with stages; the Mac's Proposal desk example has one."}
    p, proj = pick
    arch = derive(system_recipe(proj), proj["agents"], proj["models"])
    agents = [{"id": a.get("id"), "type": _s(a.get("type")), "taskType": _s(a.get("task_type")), "model": _s(a.get("model")),
               "serving": _s(a.get("serving")), "harness": _s(a.get("harness")), "exam": _s(a.get("exam")),
               "instructions": (_s(a.get("instructions")) or "")[:600], "tools": _strings(a.get("tools_context")),
               "reads": _strings(_obj(a.get("permissions")).get("reads")), "writes": _strings(_obj(a.get("permissions")).get("writes")),
               "dataClasses": _strings(_obj(a.get("permissions")).get("data_classes")),
               "mock": _s(_obj(a.get("emulator")).get("mock"))}
              for a in proj["agents"] if isinstance(a.get("id"), str)]
    models = [{"id": m.get("id"), "kind": _s(m.get("kind")), "costTier": _s(m.get("cost_tier")), "serving": _s(m.get("serving")),
               "dataClasses": _strings(m.get("data_classes")), "versions": _strings(m.get("versions"))}
              for m in proj["models"] if isinstance(m.get("id"), str)]
    counts = {k: sum(1 for r in arch["roles"] if r["kind"] == k) for k in TITLES}
    return {"projects": choices, "project": p["id"], "projectName": p["name"], "readOnly": p.get("readOnly", True),
            "system": _s(proj["system"].get("name")) or p["name"], "architecture": arch, "levels": levels(arch), "counts": counts,
            "agents": agents, "models": models}


# ─────────────────────────────── Evals › Models (EvalsModelsView.swift) ───────────────────────────────

PROVIDERS = {"openrouter": "OpenRouter", "together": "Together AI", "fireworks": "Fireworks"}
CLOSED = [("claude", "Anthropic", "Opus · Sonnet · Haiku",
           "Flat subscription seats (supports multiple accounts, e.g. Claude1 + Claude2) with live 5h/7d quota tracking."),
          ("codex", "OpenAI", "Codex / GPT-5.x",
           "Flat ChatGPT Plus/Pro subscription seat with sandboxed auto-approve mode and live quota tracking."),
          ("agy", "Google DeepMind", "Gemini 2.5 / 3 Pro · Multi-model",
           "Replaces legacy Gemini CLI for Google models; full agentic skills, subagents, and workspace tooling.")]
GEMINI = ("gemini", "Google (Legacy CLI)", "Gemini API key",
          "Enabled via Settings › Agents › Optional / legacy CLI agents. Requires GEMINI_API_KEY in shell.")
FINDINGS = [
    ("Why OpenCode & Goose sit in front of API providers",
     "Together AI, Fireworks, and OpenRouter serve stateless LLM APIs only. OpenCode (fast coding TUI) and Goose (MCP + 4-button "
     "Inbox approvals) supply the local file-edit, shell, and approval loop inside One Roof's per-session ($1) and shared ($10) USD caps."),
    ("Tested & excluded (provider HTTP 400)",
     "Together AI rejected both Qwen/Qwen3-Coder-Next-FP8 and moonshotai/Kimi-K2.7-Code as not served on demand (HTTP 400 on both "
     "OpenCode and Goose). Use OpenRouter for Qwen3-Coder-Next, and Kimi Subscription or OpenRouter for Kimi K2.7 Code."),
]


def fmt(v):
    return ("%.3f" if v < 0.1 else "%.2f") % v


def families(data=None):
    """OpenWeightFamily.all: the known families in the Mac's order, then any new verified name, each with its routes
    sorted by input price; a family with no verified route has no card."""
    data = data or _data()
    by_name = {}
    for h in data["hosted"]:
        by_name.setdefault(h["name"], []).append(h)
    meta = list(data["families"])
    known = {m["name"] for m in meta}
    for n in sorted(k for k in by_name if k not in known):
        meta.append({"name": n, "lab": PROVIDERS.get(by_name[n][0]["provider"], ""), "note": "Verified open-weight coding model.",
                     "subscription": None})
    out = []
    for m in meta:
        routes = sorted(by_name.get(m["name"], []), key=lambda r: r["input"])
        if not routes:
            continue
        lowest = routes[0]["input"]
        if m["subscription"]:
            badge = "%s sub · $%s/M" % (m["subscription"].capitalize(), fmt(lowest))
        else:
            badge = "$%s / $%s per M" % (fmt(routes[0]["input"]), fmt(routes[0]["output"]))
        out.append(dict(m, routes=[dict(r, providerName=PROVIDERS.get(r["provider"], r["provider"])) for r in routes], badge=badge))
    return out


def cost_spread(fams):
    lines = []
    for f in fams:
        r = f["routes"]
        lo, hi = r[0], r[-1]
        if len(r) > 1 and lo["input"] > 0 and hi["input"] > lo["input"]:
            x = hi["input"] / lo["input"]
            lines.append("%s: %s $%s / $%s per M, ~%s× cheaper on input than %s ($%s)." % (
                f["name"], lo["providerName"], fmt(lo["input"]), fmt(lo["output"]), ("%.1f" if x < 10 else "%.0f") % x,
                hi["providerName"], fmt(hi["input"])))
    return " ".join(lines[:3]) if lines else "Each model is offered on one provider."


def models_page(settings, seats, hosted):
    """Evals › Models. `seats` is the helper's seat list (with signedIn), `hosted` workplus.hosted() (keys per provider)."""
    data = _data()
    fams = families(data)
    closed = list(CLOSED) + ([GEMINI] if settings.get("enableGeminiCLI") else [])
    labs = [{"agent": a, "lab": lab, "models": m, "note": note,
             "accounts": [{"id": s["id"], "label": s.get("label"), "signedIn": s.get("signedIn")} for s in seats if s.get("agent") == a]}
            for a, lab, m, note in closed]
    keys = {}
    for h in hosted:
        keys[h["provider"]] = keys.get(h["provider"], False) or bool(h.get("hasKey"))
    cheapest = min(data["hosted"], key=lambda h: h["input"]) if data["hosted"] else None
    return {"closed": labs, "families": fams, "routes": len(data["hosted"]),
            "providers": [{"id": k, "name": v, "hasKey": keys.get(k, False)} for k, v in PROVIDERS.items()],
            "cheapest": cheapest and {"name": cheapest["name"], "provider": PROVIDERS.get(cheapest["provider"]), "input": fmt(cheapest["input"])},
            "findings": [{"title": t, "body": b} for t, b in FINDINGS[:1]] +
                        [{"title": "Cost spreads across providers", "body": cost_spread(fams)}] +
                        [{"title": t, "body": b} for t, b in FINDINGS[1:]]}


# ─────────────────────────────── Intake › Examples (IntakeContract.swift) ───────────────────────────────

CHANNELS = ["rest", "upload", "mailbox", "webhook"]   # IntakeRequest.channels (StudioChecks.swift)


def contract_from(system, use_cases, intents):
    """IntakeContract.from(system:useCases:intents:) on the system's /intake/use-cases and /intake/intents answers."""
    ucs = []
    for u in map(_obj, _arr(use_cases)):
        recipe = _s(u.get("recipe"))
        restricted = u.get("restricted") if isinstance(u.get("restricted"), bool) else recipe is None
        ucs.append({"id": _s(u.get("id")) or "", "title": _s(u.get("title")) or "", "recipe": recipe,
                    "channels": _strings(u.get("channels")), "restricted": restricted})
    ins = []
    for i in map(_obj, _arr(intents.get("intents") if isinstance(intents, dict) else intents)):
        fallback = "person" if i.get("restricted") is True else "route"
        ins.append({"id": _s(i.get("id")) or "", "useCase": _s(i.get("use_case")) or "",
                    "risk": _s(i.get("risk")) or "medium",
                    "decision": _s(i.get("decision")) or _s(i.get("restriction")) or fallback,
                    "keywords": _strings(i.get("keywords")), "examples": _strings(i.get("examples"))})
    thr = _num(intents.get("threshold")) if isinstance(intents, dict) else None
    return {"system": system, "threshold": thr if thr is not None else 0.85, "useCases": ucs, "intents": ins}


def _valid_id(s):
    return bool(s) and all(c.islower() or c.isdigit() or c in "_-" for c in s)


def problems(c):
    out = []

    def dupes(ids):
        return sorted({i for i in ids if ids.count(i) > 1})
    ucs, ins = c["useCases"], c["intents"]
    out += ["two use cases are called %s" % d for d in dupes([u["id"] for u in ucs])]
    out += ["two intents are called %s" % d for d in dupes([i["id"] for i in ins])]
    out += ['use case id "%s": lower-case letters, digits, _ and -' % u["id"] for u in ucs if not _valid_id(u["id"])]
    out += ['intent id "%s": lower-case letters, digits, _ and -' % i["id"] for i in ins if not _valid_id(i["id"])]
    uc_ids = {u["id"] for u in ucs}
    out += ["intent %s names a use case that does not exist (%s)" % (i["id"], i["useCase"]) for i in ins if i["useCase"] not in uc_ids]
    out += ["intent %s: decision must be route, person or refuse" % i["id"] for i in ins if i["decision"] not in ("route", "person", "refuse")]
    out += ["intent %s: risk must be low, medium or high" % i["id"] for i in ins if i["risk"] not in ("low", "medium", "high")]
    out += ["use case %s is routable but names no recipe" % u["id"] for u in ucs if not u["restricted"] and not u["recipe"]]
    out += ["use case %s: channels must be some of %s" % (u["id"], ", ".join(CHANNELS))
            for u in ucs if not u["channels"] or not all(ch in CHANNELS for ch in u["channels"])]
    for i in ins:
        restricted = next((u for u in ucs if u["id"] == i["useCase"]), {}).get("restricted") is True
        if restricted and i["decision"] == "route":
            out.append("intent %s routes, but its use case is restricted (use person or refuse)" % i["id"])
        if i["risk"] == "high" and i["decision"] == "route":
            out.append("intent %s is high risk and routes to agents; high-risk intents go to a person" % i["id"])
        if not i["keywords"]:
            out.append("intent %s has no keywords" % i["id"])
        if len(i["examples"]) < 2:
            out.append("intent %s needs at least 2 examples" % i["id"])
    if not any(i["id"] == "out_of_scope" for i in ins):
        out.append("no out_of_scope intent: every system needs a real 'none of these'")
    if not 0.3 <= c["threshold"] <= 0.99:
        out.append("threshold must be between 0.3 and 0.99")
    return out


def weight(k):
    k = k.strip()
    return 0.6 if " " in k or len(k) > 9 else 0.45


def scores(c, text):
    t = " " + text.lower() + " "
    out = []
    for i in c["intents"]:
        hits = []
        for k in i["keywords"]:
            kw = k.lower().strip()
            at = t.find(kw) if kw else -1
            if at > 0 and not t[at - 1].isalnum():
                hits.append(k)
        if hits:
            p = 1.0
            for h in hits:
                p *= 1 - weight(h)
            out.append((i["id"], 1 - p))
    return sorted(out, key=lambda x: -x[1])


def classify(c, text):
    s = scores(c, text)
    return [i for i, v in s if v >= c["threshold"] - 1e-9], (s[0][0] if s else None)


def try_examples(c):
    out = []
    for i in c["intents"]:
        for e in i["examples"]:
            present, best = classify(c, e)
            confident = i["id"] in present
            ok = confident or (not present and best == i["id"])
            out.append({"intent": i["id"], "example": e, "got": present, "best": best, "ok": ok, "confident": confident,
                        "mark": "✓" if confident else ("≈" if ok else "✕")})
    return out


def intake_examples(snapshot_intake):
    """Intake › Examples from studio.intake()'s answer (the running system's use cases and intents)."""
    if not snapshot_intake.get("system"):
        return {"system": None, "note": snapshot_intake.get("note"), "systems": snapshot_intake.get("systems") or []}
    intents = {"intents": snapshot_intake.get("intents") or [], "threshold": snapshot_intake.get("threshold")}
    c = contract_from(snapshot_intake.get("system"), snapshot_intake.get("useCases") or [], intents)
    res = try_examples(c)
    confident = sum(1 for r in res if r["confident"])
    guessed = sum(1 for r in res if r["ok"] and not r["confident"])
    return {"system": c["system"], "systems": snapshot_intake.get("systems") or [], "threshold": c["threshold"],
            "useCases": len(c["useCases"]), "intents": len(c["intents"]), "results": res,
            "counts": {"examples": len(res), "recognised": confident, "guessed": guessed, "missed": len(res) - confident - guessed},
            "problems": problems(c),
            "note": "Keywords the system keeps in code are not in its API, so an intent with no keywords here may still be recognised on the system."}


# ─────────────────────────────── Emulator (V2Emulator.swift) ───────────────────────────────

ENDPOINTS = [
    ("GET /health", "answers if up; version"), ("POST /intake", "a request → intents, decision, reason, checks, case id"),
    ("GET /intake/use-cases · /intake/intents", "the menu and the intent catalogue"), ("GET · PUT /control", "the customer's controls"),
    ("GET /audit", "newest entries"), ("GET /cases · /cases/{id}", "case summaries; one case with steps"),
    ("POST /cases/{id}/run · /decision", "run the routed recipe; a reviewer's decision"), ("GET /factory/recipes", "the crews as the engine runs them"),
    ("GET /record · /record/work", "the record per role; work records"), ("GET /evals · POST /evals/{set} · GET /evals/runs/{id}", "golden sets, a run, its items (mode: emulator)"),
    ("GET /package · /package/bundle · /deploys", "manifest, bundle, where it runs (none for the emulator)"),
    ("POST /emulator/reset", "clear state; reload the project"), ("GET /emulator/status", "project, version, port, per-role mode"),
    ("GET /emulator/recordings", "per role: count, coverage"), ("PUT /emulator/slots/{role}", "mock, local file, hosted or command"),
    ("GET /emulator/trace/{case}", "every step: input, output, decided_by, real or mock, time"),
]
LAYOUT = [("system.yaml", "the system: id, name, data classes, purpose"), ("intake/use_cases.json", "the use cases"),
          ("intake/intents.json", "the intents and the route threshold"), ("intake/controls.defaults.yaml", "the customer's controls"),
          ("recipes", "the crews"), ("agents", "the agents"), ("models.yaml", "the model catalogue"), ("evals/sets", "the golden sets"),
          ("data/requests", "sample requests"), ("data/recordings", "model answers the emulator replays"),
          ("data/MANIFEST.yaml", "every data file with its class and source"), ("package/manifest.yaml", "what ships")]


def _count_lines(path):
    try:
        with open(path, encoding="utf-8") as f:
            return sum(1 for ln in f if ln.strip())
    except OSError:
        return 0


def _layout(root):
    out = []
    for rel, what in LAYOUT:
        p = os.path.join(root, rel)
        if os.path.isdir(p):
            n = len([x for x in _listdir(p) if not x.startswith(".")])
            out.append({"file": rel + "/", "ok": n > 0, "message": "%d files · %s" % (n, what) if n else "empty · " + what})
        elif os.path.exists(p):
            ok = _read_json(p) is not None or not rel.endswith((".json",))
            out.append({"file": rel, "ok": ok, "message": what if ok else "does not parse"})
        else:
            alt = next((a for a in (p.replace(".yaml", ".json"), p.replace(".yaml", ".yml")) if a != p and os.path.exists(a)), None)
            out.append({"file": rel, "ok": bool(alt), "message": what if alt else "missing · " + what})
    return out


def cross_place(root, bins, run=subprocess.run, tmp=None):
    """`oneroof-trials check --project ROOT --json OUT`: the cross-place checks X1–X12 the Mac's Checks card runs."""
    exe = next((b for b in bins if os.path.exists(b)), None)
    if not exe:
        return {"ran": False, "note": "the trials checker is not on this Mac (install One Roof)"}
    import tempfile
    fd, out = tempfile.mkstemp(suffix=".json", dir=tmp)
    os.close(fd)
    try:
        r = run([exe, "check", "--project", root, "--json", out], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, timeout=30)
        d = _read_json(out) or {}
    except (OSError, subprocess.SubprocessError) as e:
        return {"ran": False, "note": "the check did not run: %s" % e}
    finally:
        try:
            os.remove(out)
        except OSError:
            pass
    if not d:
        return {"ran": False, "note": ((getattr(r, "stderr", b"") or b"").decode("utf-8", "replace")[:300] or "no answer")}
    findings = [{"check": _s(f.get("check")) or "", "severity": _s(f.get("severity")) or "error", "message": _s(f.get("message")) or "",
                 "at": _strings(f.get("at"))} for f in map(_obj, _arr(d.get("problems")))]
    return {"ran": True, "checks": _strings(d.get("checks")), "errors": int(_num(d.get("errors")) or 0),
            "warnings": int(_num(d.get("warnings")) or 0), "ok": d.get("ok") is True, "coverage": _strings(d.get("coverage")),
            "problems": findings}


def emulator_parts(plist, pid, bins, run=subprocess.run):
    """Emulator › The system, The dataset, Endpoints and mocks, for one project."""
    choices = [{"id": p["id"], "name": p["name"], "readOnly": p.get("readOnly", True)} for p in plist]
    p = next((x for x in plist if x["id"] == pid), plist[0] if plist else None)
    if not p:
        return {"projects": [], "project": None, "note": "No system project on this Mac (One Roof's references are missing)."}
    root = p["path"]
    proj = load(root)
    man = _read_json(os.path.join(root, "data/MANIFEST.yaml"))
    files = [{"path": _s(f.get("path")) or "", "class": _s(f.get("class")) or "unclassified", "source": _s(f.get("source")) or "",
              "bytes": int(_num(f.get("bytes")) or 0)} for f in map(_obj, _arr(_obj(man).get("files")))]
    by_class = {}
    for f in files:
        by_class[f["class"]] = by_class.get(f["class"], 0) + 1
    roles = []
    rec_dirs = [os.path.join(root, "data/recordings"), os.path.join(root, "tools/recordings")]
    recipe = system_recipe(proj)
    role_defs = _obj((recipe or {}).get("roles"))
    agents = {a["id"]: a for a in proj["agents"]}
    for name, d in sorted(role_defs.items()):
        d = _obj(d)
        by = _by(d)
        agent = _obj(agents.get(_s(d.get("agent")) or name))
        mock = _s(_obj(agent.get("emulator")).get("mock"))
        if by == "code":
            roles.append({"name": name, "mode": "real code", "detail": " ".join(_strings(d.get("command") if isinstance(d.get("command"), list) else [d.get("command")])) or "code"})
        elif by == "person":
            roles.append({"name": name, "mode": "person", "detail": "a person answers at the gate"})
        else:
            n = 0
            if mock:
                n = max([_count_lines(os.path.join(root, mock))] + [_count_lines(os.path.join(dd, os.path.basename(mock))) for dd in rec_dirs])
            roles.append({"name": name, "mode": "recorded" if mock else "model",
                          "detail": "%s · %d recordings" % (_s(d.get("model")) or _s(agent.get("model")) or "model", n) if mock
                          else (_s(d.get("model")) or _s(agent.get("model")) or "model") + " · no recordings: real mode only"})
    return {"projects": choices, "project": p["id"], "projectName": p["name"], "readOnly": p.get("readOnly", True),
            "system": {"layout": _layout(root), "checks": cross_place(root, bins, run)},
            "dataset": {"files": files, "count": len(files), "bytes": sum(f["bytes"] for f in files), "byClass": by_class},
            "endpoints": [{"path": a, "does": b} for a, b in ENDPOINTS], "roles": roles,
            "requests": len(proj["requests"])}


# ─────────────────────────────── BUILD › Capabilities (Studio.swift) ───────────────────────────────

READ_PATHS = ["/health", "/intake/use-cases", "/intake/intents", "/control", "/audit?limit=20", "/cases?limit=50", "/factory/recipes",
              "/record", "/record/work?limit=200", "/evals", "/package", "/deploys"]
STAGES = ["intake", "factory", "agents", "evals", "train", "ship"]
LAST_INTAKE = {}   # system id → the newest intake answer sent from the iPad (SystemSnapshot.lastIntake)


def snapshot(base, get):
    """SystemSnapshot.take: every read path, then the newest case that has steps. `get(url)` is studio._get: (ok, body)."""
    bodies = {}
    for p in READ_PATHS:
        ok, v = get(base + p)
        if ok and v is not None:
            bodies[p.split("?")[0]] = v
    sample = None
    cases = _arr(_obj(bodies.get("/cases")).get("cases"))
    cid = next((c.get("id") for c in map(_obj, cases) if (_num(c.get("steps")) or 0) > 0), None)
    if isinstance(cid, str):
        ok, v = get(base + "/cases/%s" % cid)
        sample = v if ok else None
    return {"bodies": bodies, "sampleCase": sample}


def preview(system, channel, sender, text, post):
    """Intake › Preview: one request to the system's POST /intake, the Mac's "Send to intake" (shape checked first)."""
    if channel not in CHANNELS:
        raise ValueError("channel must be one of " + ", ".join(CHANNELS))
    text = (text or "").strip()
    if not text:
        raise ValueError("write what the customer sends")
    if len(text) > 20000 or len(sender or "") > 200:
        raise ValueError("the request is too long")
    if channel == "mailbox" and "@" not in (sender or ""):
        raise ValueError("a mailbox request needs the sender's address")
    body = {"channel": channel, "sender": sender or "studio", "text": text, "attachments": []}
    answer = post(system["url"] + "/intake", body)
    LAST_INTAKE[system["id"]] = answer
    return answer


def _at(v, path):
    for k in path.split("."):
        if not isinstance(v, dict):
            return None
        v = v.get(k)
    return v


def _text(v):
    return json.dumps(v, sort_keys=True, ensure_ascii=False, separators=(",", ":")) if v is not None else ""


def status(cap, snap, last_intake):
    missing = None
    bodies = snap.get("bodies") or {}
    for e in cap["evidence"]:
        k = e["kind"]
        if k == "endpoint":
            if bodies.get(e["path"]) is not None:
                return "live", "GET %s answers" % e["path"]
        elif k == "field":
            if _at(bodies.get(e["path"]), e["field"]) is not None:
                return "live", "%s has %s" % (e["path"], e["field"])
        elif k == "mentions":
            t = _text(bodies.get(e["path"])).lower()
            w = next((w for w in e["words"] if w.lower() in t), None) if t else None
            if w:
                return "live", "%s mentions %s" % (e["path"], w)
        elif k == "intake":
            if _at(last_intake, e["value"]) is not None:
                return "live", "the last intake answer has %s" % e["value"]
        elif k == "caseMentions":
            t = _text(snap.get("sampleCase")).lower()
            w = next((w for w in e["words"] if w.lower() in t), None) if t else None
            if w:
                return "live", "case %s shows %s" % (_obj(snap.get("sampleCase")).get("id") or "", w)
        elif k == "studio":
            return "studio", "One Roof: %s" % e["value"]
        elif k == "missing":
            missing = e["value"]
    if missing:
        return "missing", "not in this system yet · %s" % missing
    if any(e["kind"] == "intake" for e in cap["evidence"]) and last_intake is None:
        return "unproven", "try a request in Intake to prove it"
    return "unproven", "no evidence on this system"


def capabilities(place, system, snap, last_intake=None):
    """BUILD › Capabilities for one place (or every place when `place` is empty), against the picked system."""
    if place and place not in STAGES:
        raise ValueError("place must be one of " + ", ".join(STAGES))
    caps = [c for c in _data()["capabilities"] if not place or c["stage"] == place]
    rows, counts = [], {"live": 0, "studio": 0, "unproven": 0, "missing": 0}
    for c in caps:
        st, why = status(c, snap, last_intake)
        counts[st] += 1
        rows.append({"stage": c["stage"], "name": c["name"], "layer": c["layer"], "runsIn": c["runsIn"], "what": c["what"],
                     "acme": c["acme"], "where": c["where"], "status": st, "why": why})
    return {"place": place or None, "system": system, "reachable": "/health" in (snap.get("bodies") or {}),
            "capabilities": rows, "counts": dict(counts, total=len(rows), provided=counts["live"] + counts["studio"])}
