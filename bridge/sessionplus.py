"""roof-bridge · ONR-93 (iPad lane A): the open session's own tabs, as the Mac's V2 session strip and Plan panel show them.

Read-only, from the same records the Mac reads (the saved sessions in One Roof's store, the live board, the agent's
transcript, the process table):
Agents     G-03  Agent Analysis: who started whom (primary, reviewers/companions, helpers) and what passed between them
                 (Core/ReviewSessions.swift `AgentTrace.build`, V2/AgentAnalysisView.swift).
Tabs       G-14  the strip: Terminal, the session's own Shell n tabs (Board.splitTerminals: live terminals whose parent is
                 this session), Files, Changes, Crew n, Viewer, Agents (when `hasAgentTree`) (V2/V2SessionTabs.swift).
Subagents  G-14  Claude's subagents from its transcript and `<session>/subagents/*.jsonl` (Core/Subagents.swift
                 `ClaudeTranscript.subagents`); other agents keep no such record and say so.
Crew       ONR-87 the lead, its companions with their roles (agent-routing/companions.json, your own copy first), the
                 subagent policy (off / managed, cap, started) (Core/Crew.swift `CrewSummary.of`, Delegation.swift).
Plan       G-37  Plan panel tabs Ticket · Notes · Usage (UI/PlanPanelView.swift, ResourcesView `SessionResourcesTab`).
View       ONR-90 a finished session read-only: its conversation, subagents and companions (All sessions › View).
Editing notes, attaching issues, delegating and resuming stay on the Mac.
"""
import calendar
import json
import os
import re
import time

HOME = os.path.expanduser("~")
APP_RES = "/Applications/One Roof.app/Contents/Resources"
CHECKOUT_RES = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "app", "Resources")
APPLE_EPOCH = 978307200   # Swift's default Date encoding counts from 2001-01-01

# Session.swift AgentKind.displayName
NAMES = {"claude": "Claude", "codex": "Codex", "gemini": "Gemini", "agy": "Antigravity", "kimi": "Kimi",
         "opencode": "OpenCode", "goose": "Goose", "hermes": "Hermes", "shell": "Terminal"}
HOSTED = ("opencode", "goose")
# Delegation.command: the agents that can run as a managed helper
DELEGABLE = ("claude", "codex", "kimi", "gemini", "agy", "opencode")   # ONR-131: open-weight helpers on OpenCode
TRIGGER_LABEL = {"plan": "on the plan", "eachChange": "after each change", "end": "at the end"}
REVIEWER = {"id": "reviewer", "title": "Reviewer", "trigger": "eachChange",
            "about": "Finds what is wrong with each change before you see it.",
            "instructions": "You are an independent, adversarial QA & code reviewer. Assume there is a real bug, missing edge "
                            "case, broken invariant, missing/removed test, or scope leak until proven otherwise by reading the "
                            "diff and running relevant checks."}
ROLE_LABEL = {"primary": "Primary", "subagent": "Sub-agent", "reviewer": "Reviewer", "terminal": "Terminal"}

TAIL_BYTES = 2 * 1024 * 1024   # the main transcript's tail the Mac reads too (subagents far back keep their files)
SUB_HEAD = 64 * 1024
SUB_TAIL = 1024 * 1024
QUIET_DONE = 5 * 60            # ClaudeTranscript.quietDone
STALE_DONE = 60 * 60           # ClaudeTranscript.staleDone


def display(agent):
    return NAMES.get(agent or "shell", (agent or "").capitalize() or "Terminal")


def is_agent(agent):
    return bool(agent) and agent != "shell"


def when(v):
    """A saved date as epoch seconds: ISO 8601 (with or without fractions / zone) or Swift's reference-date number."""
    if v is None or v == "":
        return None
    if isinstance(v, (int, float)):
        return float(v) + (APPLE_EPOCH if v < 900000000 else 0)
    s = str(v).strip()
    m = re.match(r"(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)(\.\d+)?(Z|[+-]\d\d:?\d\d)?$", s)
    if not m:
        return None
    t = calendar.timegm(tuple(int(m.group(i)) for i in range(1, 7)) + (0, 0, 0))
    t += float(m.group(7) or 0)
    z = m.group(8)
    if z and z != "Z":
        sign = 1 if z[0] == "+" else -1
        hh, mm = int(z[1:3]), int(z[-2:])
        t -= sign * (hh * 3600 + mm * 60)
    return t


def _up(v):
    return (v or "").upper() or None


def board_id(d):
    """The id the phone uses for a saved session (roof_bridge.board): its runtime id, else "store-xxxxxxxx"."""
    return d.get("herdrAgent") or "store-" + (d.get("id") or "")[:8].lower()


def find(saved, sid):
    """The saved session behind a board id, a runtime id or the Mac's own id."""
    for d in saved:
        if d.get("herdrAgent") == sid or board_id(d) == sid or (d.get("id") or "").upper() == (sid or "").upper():
            return d
    return None


def _status(d, row):
    """SessionStatus, as the board row says it (needsYou · running · exited · planned · next · doNotUse)."""
    if row is not None:
        if row.get("needsYou"):
            return "needsYou"
        if row.get("exited"):
            return "exited"
        g = row.get("group")
        if g in ("planned", "next", "dnu"):
            return {"dnu": "doNotUse"}.get(g, g)
        return "running" if row.get("live") else (row.get("status") or "running")
    if d.get("herdrAgent") or d.get("launchedAt"):
        return "exited"
    return d.get("lifecycle") or "planned"


STATUS_LABEL = {"needsYou": "Needs you", "running": "Running", "exited": "Exited", "planned": "Planned", "next": "Up next",
                "doNotUse": "Do not use", "idle": "Idle", "blocked": "Needs you", "working": "Running", "done": "Done"}


def items(saved, rows):
    """The Mac's sessionItems as small dicts: one per saved session that is not archived, keyed by its own id."""
    by_uuid = {_up(r.get("uuid")): r for r in rows or [] if r.get("uuid")}
    out = []
    for d in saved or []:
        if d.get("archived") or not d.get("id"):
            continue
        u = _up(d["id"])
        row = by_uuid.get(u)
        st = _status(d, row)
        out.append({"uuid": u, "id": (row or {}).get("id") or board_id(d), "name": d.get("name") or "Session",
                    "agent": d.get("agent") or "shell", "tags": [str(t).strip().lower() for t in d.get("tags") or []],
                    "parent": _up(d.get("parentSessionId")), "created": when(d.get("createdAt")) or 0,
                    "status": st, "statusLabel": STATUS_LABEL.get(st, st.capitalize()), "live": bool(row and row.get("live")),
                    "orchestration": d.get("orchestration"), "cwd": (row or {}).get("cwd") or (d.get("repoPath") or "").replace(HOME, "~", 1),
                    "model": d.get("model")})
    return out


# ─────────────────────────────── Review loop records (SessionOrchestration.swift) ───────────────────────────────

def round_limit(o):
    crew = (o or {}).get("crew")
    n = (crew or {}).get("roundsPerChange") if crew else (o or {}).get("maxReviewRounds")
    return max(1, min(5, int(n or 3)))


def _parts(r):
    """A round's reviewers (ONR-48), or the one reviewer of a round saved before."""
    if r.get("reviewers"):
        return r["reviewers"]
    return [{"agent": r.get("reviewerAgent"), "sessionId": r.get("reviewerSessionId"), "verdict": r.get("verdict"),
             "summary": r.get("summary") or "", "details": r.get("details") or ""}]


def _verdict(v):
    return (v or "pending").upper()


# ─────────────────────────────── G-03 · Agent Analysis (AgentTrace.build) ───────────────────────────────

def is_review(it):
    return "review" in it["tags"]


def role(it, is_root):
    if is_root:
        return "primary"
    if is_review(it):
        return "reviewer"
    return "subagent" if is_agent(it["agent"]) else "terminal"


def has_agent_tree(it, all_items):
    """AppModel.hasAgentTree: the session started a session, or one started it, or it ran a review round."""
    if it["parent"] and is_agent(it["agent"]):
        return True
    if ((it.get("orchestration") or {}).get("rounds") or []):
        return True
    return any(c["parent"] == it["uuid"] and is_agent(c["agent"]) for c in all_items)


def agents(saved, rows, sid, include_terminals=False):
    """The whole tree the session belongs to (from its root), depth first, and the timeline between them."""
    its = items(saved, rows)
    by = {i["uuid"]: i for i in its}
    me = find(saved, sid)
    if not me or _up(me.get("id")) not in by:
        return None
    parent_of = {i["uuid"]: i["parent"] for i in its if i["parent"] and i["parent"] in by and i["parent"] != i["uuid"]}
    cur, seen = _up(me["id"]), {_up(me["id"])}
    while cur in parent_of and parent_of[cur] not in seen:   # SessionTree.root, cycle-safe
        cur = parent_of[cur]
        seen.add(cur)
    root = cur
    kids = {}
    for i in its:
        p = parent_of.get(i["uuid"])
        if p:
            kids.setdefault(p, []).append(i)
    orch = by[root].get("orchestration") or {}
    rounds = orch.get("rounds") or []

    def rounds_text(u):
        out = []
        for r in rounds:
            v = next((p for p in r.get("reviewers") or [] if _up(p.get("sessionId")) == u), None)
            if v is not None:
                out.append("R%s %s" % (r.get("round"), _verdict(v.get("verdict"))))
            elif _up(r.get("reviewerSessionId")) == u:
                out.append("R%s %s" % (r.get("round"), _verdict(r.get("verdict"))))
        return " · ".join(out)

    nodes, walked = [], set()

    def walk(i, depth):
        if i["uuid"] in walked:
            return
        walked.add(i["uuid"])
        rl = role(i, i["uuid"] == root)
        if rl != "terminal" or include_terminals:
            nodes.append({"id": i["id"], "uuid": i["uuid"], "parent": by[parent_of[i["uuid"]]]["id"] if i["uuid"] in parent_of else None,
                          "depth": depth, "name": i["name"], "agent": i["agent"], "agentName": display(i["agent"]),
                          "role": rl, "roleLabel": ROLE_LABEL[rl], "status": i["status"], "statusLabel": i["statusLabel"],
                          "started": i["created"], "rounds": rounds_text(i["uuid"]),
                          "delegated": i["name"].startswith("delegate-"), "focus": i["uuid"] == _up(me["id"])})
        for c in sorted(kids.get(i["uuid"], []), key=lambda c: c["created"]):
            walk(c, depth + 1)

    walk(by[root], 0)
    id_of = {n["uuid"]: n["id"] for n in nodes}
    root_id = by[root]["id"]
    events = []
    for n in nodes:
        if n["parent"] is not None:
            events.append({"id": "start:" + n["id"], "at": n["started"], "kind": "started", "from": n["parent"], "to": n["id"],
                           "text": "%s started: %s (%s)" % (n["roleLabel"], n["name"], n["agentName"])})
    limit = round_limit(orch)
    for r in rounds:
        parts = _parts(r)
        for v in parts:
            note = v.get("sessionNote")
            events.append({"id": "ask:%s:%s" % (r.get("round"), v.get("agent")), "at": when(r.get("startedAt")) or 0,
                           "kind": "reviewAsked", "from": root_id, "to": id_of.get(_up(v.get("sessionId")), ""),
                           "text": "Round %s: review asked of %s" % (r.get("round"), display(v.get("agent"))) + (" (%s)" % note if note else "")})
        end = when(r.get("finishedAt"))
        if end is not None:
            events.append({"id": "verdict:%s" % r.get("round"), "at": end, "kind": "verdict",
                           "from": id_of.get(_up(parts[0].get("sessionId")), "") if parts else "", "to": root_id,
                           "text": "Round %s verdict: %s — %s" % (r.get("round"), _verdict(r.get("verdict")), r.get("summary") or "")})
            if r.get("verdict") == "findings" and int(r.get("roundInChange") or r.get("round") or 0) < limit:
                events.append({"id": "fix:%s" % r.get("round"), "at": end + 0.001, "kind": "findingsSent", "from": root_id,
                               "to": root_id, "text": "Round %s findings sent back to the coder" % r.get("round")})
    events.sort(key=lambda e: e["at"])
    return {"root": root_id, "focus": by[_up(me["id"])]["id"], "nodes": nodes, "events": events,
            "stats": {"sessions": len(nodes), "helpers": sum(1 for n in nodes if n["role"] == "subagent"),
                      "reviewerSessions": sum(1 for n in nodes if n["role"] == "reviewer"), "rounds": len(rounds),
                      "findingsRounds": sum(1 for r in rounds if r.get("verdict") == "findings"),
                      "passed": orch.get("reviewPhase") == "passed"}}


# ─────────────────────────────── G-14 · the session strip (V2SessionTabs) ───────────────────────────────

def shells(saved, rows, sid):
    """Board.splitTerminals: the live terminals opened from this session (its Shell n tabs), oldest first."""
    me = find(saved, sid)
    if not me:
        return []
    u = _up(me.get("id"))
    mine = [i for i in items(saved, rows) if i["parent"] == u and not is_agent(i["agent"]) and i["status"] != "exited"]
    mine.sort(key=lambda i: i["created"])
    return [{"id": i["id"], "title": "Shell %d" % (n + 1), "name": i["name"], "cwd": i["cwd"], "live": i["live"]}
            for n, i in enumerate(mine)]


def tabs(saved, rows, sid, subagent_count=0, changes=0, offers=0):
    """The strip above the session: Terminal · Shell n … · Files · Changes n · Crew n · Viewer n · Agents."""
    me = find(saved, sid)
    sh = shells(saved, rows, sid) if me else []
    out = [{"id": "terminal", "title": "Terminal"}]
    out += [{"id": "shell", "title": s["title"], "session": s["id"]} for s in sh]
    out += [{"id": "files", "title": "Files"},
            {"id": "changes", "title": "Changes %d" % changes if changes else "Changes", "count": changes},
            {"id": "crew", "title": "Crew %d" % subagent_count if subagent_count else "Crew", "count": subagent_count},
            {"id": "viewer", "title": "Viewer %d" % offers if offers else "Viewer", "count": offers}]
    tree = False
    if me:
        its = items(saved, rows)
        mine = next((i for i in its if i["uuid"] == _up(me.get("id"))), None)
        tree = bool(mine and has_agent_tree(mine, its))
    if tree:
        out.append({"id": "agents", "title": "Agents"})
    return {"tabs": out, "shells": sh, "agentTree": tree, "saved": me is not None}


# ─────────────────────────────── G-14 · Subagents (ClaudeTranscript.subagents) ───────────────────────────────

def _lines(n, s):
    return 0 if not s else len(s.split("\n"))


def _notifications(text):
    """`<task-notification>` … `<tool-use-id>X</tool-use-id>` … `<status>…</status>` → [(id, status)]."""
    if "<task-notification>" not in text:
        return []
    out = []
    for chunk in text.split("<task-notification>")[1:]:
        block = chunk.split("</task-notification>")[0]
        i = re.search(r"<tool-use-id>(.*?)</tool-use-id>", block, re.S)
        if not i or not i.group(1).strip():
            continue
        s = re.search(r"<status>(.*?)</status>", block, re.S)
        out.append((i.group(1).strip(), s.group(1).strip() if s else "completed"))
    return out


def _async_launch(obj, result):
    r = obj.get("toolUseResult")
    if isinstance(r, dict) and (r.get("status") == "async_launched" or r.get("isAsync") is True):
        return True
    c = result.get("content")
    text = c if isinstance(c, str) else "".join(x.get("text") or "" for x in c or [] if isinstance(x, dict))
    return text.startswith("Async agent launched")


class _Builder:
    TASK_TOOLS = ("Task", "Agent")
    HANDBACK = ("SubagentHandback",)

    def __init__(self):
        self.tasks, self.order, self.uuid_group, self.handbacks = {}, [], {}, {}

    def task(self, tid, owner, name, asked, model, started):
        t = self.tasks.get(tid)
        if t:
            if t["owner"] is None and owner and owner != tid:
                t["owner"] = owner
            t["asked"] = t["asked"] or asked
            t["model"] = t["model"] or model
            t["started"] = min(t["started"], started)
            return t
        t = {"id": tid, "owner": owner, "name": name, "asked": asked, "model": model, "started": started, "ended": None,
             "tokens": 0, "assigned": False, "lastText": None, "touched": {}, "touchOrder": []}
        self.tasks[tid] = t
        self.order.append(tid)
        return t

    @staticmethod
    def touch(t, path, added=0, removed=0, read=False):
        if path not in t["touched"]:
            t["touched"][path] = {"path": path, "added": 0, "removed": 0, "read": False}
            t["touchOrder"].append(path)
        f = t["touched"][path]
        f["added"] += added
        f["removed"] += removed
        f["read"] = f["read"] or read

    @staticmethod
    def end(t, at):
        if t["ended"] is None or at < t["ended"]:
            t["ended"] = at

    def consume(self, jsonl, forced=None):
        last = None
        for line in jsonl.split("\n"):
            if not line.startswith("{"):
                continue
            try:
                obj = json.loads(line)
            except ValueError:
                continue
            if not isinstance(obj, dict):
                continue
            at = when(obj.get("timestamp")) or 0
            msg = obj.get("message") if isinstance(obj.get("message"), dict) else None
            content = (msg or {}).get("content")
            content = [c for c in content if isinstance(c, dict)] if isinstance(content, list) else []
            self._notes(obj, at)
            group = None
            if forced and forced in self.tasks:
                group = forced
            elif obj.get("isSidechain") is True:
                p = obj.get("parentToolUseID") or obj.get("parent_tool_use_id")
                if p in self.tasks:
                    group = p
                elif obj.get("parentUuid") in self.uuid_group:
                    group = self.uuid_group[obj["parentUuid"]]
                else:
                    group = next((i for i in self.order if self.tasks[i]["ended"] is None and not self.tasks[i]["assigned"]), None)
            t = self.tasks.get(group) if group else None
            if t:
                t["assigned"] = True
                if obj.get("uuid"):
                    self.uuid_group[obj["uuid"]] = group
                m = (msg or {}).get("model")
                if isinstance(m, str) and (not t["model"] or t["model"] == "inherit"):
                    t["model"] = m
                u = (msg or {}).get("usage")
                if isinstance(u, dict):
                    t["tokens"] += sum(int(u.get(k) or 0) for k in ("input_tokens", "output_tokens", "cache_creation_input_tokens"))
                if (msg or {}).get("role") == "assistant":
                    texts = [c.get("text") for c in content if c.get("type") == "text" and c.get("text")]
                    if texts:
                        t["lastText"] = texts[-1]
            if forced and (msg or {}).get("role"):
                types = [c.get("type") for c in content]
                last = (at, msg["role"] == "assistant" and "text" in types and "tool_use" not in types)
            for c in content:
                kind = c.get("type")
                if kind == "tool_use":
                    name, tid = c.get("name"), c.get("id")
                    if not name or not tid:
                        continue
                    inp = c.get("input") if isinstance(c.get("input"), dict) else {}
                    if name in self.TASK_TOOLS:
                        self.task(tid, group, inp.get("description") or inp.get("subagent_type") or "subagent",
                                  inp.get("prompt") or "", inp.get("model") or "", at)
                    elif name in self.HANDBACK and (forced or group):
                        self.handbacks[tid] = forced or group
                    elif t and (inp.get("file_path") or inp.get("notebook_path")):
                        path = inp.get("file_path") or inp.get("notebook_path")
                        if name == "Read":
                            self.touch(t, path, read=True)
                        elif name == "Write":
                            self.touch(t, path, added=_lines(0, inp.get("content")))
                        elif name == "Edit":
                            self.touch(t, path, _lines(0, inp.get("new_string")), _lines(0, inp.get("old_string")))
                        elif name == "MultiEdit":
                            for e in inp.get("edits") or []:
                                if isinstance(e, dict):
                                    self.touch(t, path, _lines(0, e.get("new_string")), _lines(0, e.get("old_string")))
                elif kind == "tool_result":
                    tid = c.get("tool_use_id")
                    if not tid:
                        continue
                    if tid in self.handbacks and self.handbacks[tid] in self.tasks:
                        self.end(self.tasks[self.handbacks[tid]], at)
                        continue
                    tt = self.tasks.get(tid)
                    if tt is None or _async_launch(obj, c):
                        continue
                    if tt["ended"] is None:
                        tt["ended"] = at
        return last

    def _notes(self, obj, at):
        texts = []
        if obj.get("type") == "queue-operation" and isinstance(obj.get("content"), str):
            texts.append(obj["content"])
        a = obj.get("attachment")
        if isinstance(a, dict) and isinstance(a.get("prompt"), str):
            texts.append(a["prompt"])
        m = obj.get("message")
        if isinstance(m, dict) and m.get("role") == "user" and isinstance(m.get("content"), str):
            texts.append(m["content"])
        for text in texts:
            for tid, st in _notifications(text):
                if st != "running" and tid in self.tasks:
                    self.end(self.tasks[tid], at)

    def finish(self):
        def depth(t):
            d, cur, n = 1, t["owner"], 0
            while cur in self.tasks and n < 32:
                d += 1
                cur = self.tasks[cur]["owner"]
                n += 1
            return d
        ordered = sorted(enumerate(self.order), key=lambda p: (self.tasks[p[1]]["started"], p[0]))
        out = []
        for _, tid in ordered:
            t = self.tasks[tid]
            out.append({"id": t["id"], "parent": t["owner"], "name": t["name"], "model": t["model"], "asked": t["asked"],
                        "tokens": t["tokens"], "started": t["started"], "ended": t["ended"],
                        "status": "running" if t["ended"] is None else "done", "inferred": False,
                        "touched": [t["touched"][p] for p in t["touchOrder"]], "depth": depth(t), "lastText": t["lastText"]})
        return out


def _first_entry(jsonl):
    for line in jsonl.split("\n"):
        if not line.startswith("{"):
            continue
        try:
            obj = json.loads(line)
        except ValueError:
            continue
        at = when((obj or {}).get("timestamp")) if isinstance(obj, dict) else None
        if at is None:
            continue
        m = obj.get("message") if isinstance(obj.get("message"), dict) else {}
        asked = ""
        if m.get("role") == "user":
            c = m.get("content")
            asked = c if isinstance(c, str) else "\n".join(x.get("text") or "" for x in c or [] if isinstance(x, dict) and x.get("text"))
        return at, asked
    return None


def claude_subagents(main, files, now=None):
    """ClaudeTranscript.subagents(main:files:): `files` = [{"meta": dict|None, "head": str, "tail": str, "modified": epoch}]."""
    now = now or time.time()
    b = _Builder()
    seeded = []
    for f in files:
        m = f.get("meta") or {}
        tid = m.get("toolUseId") or ""
        if not tid:
            continue
        first = _first_entry(f.get("head") or f.get("tail") or "")
        b.task(tid, None, m.get("description") or m.get("agentType") or "subagent", first[1] if first else "",
               m.get("model") or "", first[0] if first else (f.get("modified") or now))
        seeded.append((f, tid))
    b.consume(main or "")
    for f in files:
        if not (f.get("meta") or {}).get("toolUseId"):
            b.consume(f.get("tail") or "")
    for f, tid in seeded:
        last = b.consume(f.get("tail") or "", forced=tid)
        t = b.tasks.get(tid)
        if not t or t["ended"] is not None or not f.get("modified"):
            continue
        quiet = now - f["modified"]
        if last and last[1] and quiet >= QUIET_DONE:
            b.end(t, last[0])
        elif quiet >= STALE_DONE:
            b.end(t, last[0] if last else f["modified"])
    return b.finish()


def _read_part(path, head=None, tail=None):
    try:
        with open(path, "rb") as fh:
            if head:
                return fh.read(head).decode("utf-8", "replace")
            size = os.fstat(fh.fileno()).st_size
            if tail and size > tail:
                fh.seek(size - tail)
                data = fh.read().decode("utf-8", "replace")
                return data.split("\n", 1)[1] if "\n" in data else ""
            return fh.read().decode("utf-8", "replace")
    except OSError:
        return ""


def subagent_files(transcript):
    """`<project folder>/<session id>/subagents/*.jsonl` next to a Claude transcript, with their `.meta.json`."""
    folder = transcript[:-len(".jsonl")] + "/subagents" if transcript.endswith(".jsonl") else transcript + "/subagents"
    try:
        names = sorted(n for n in os.listdir(folder) if n.endswith(".jsonl"))
    except OSError:
        return []
    out = []
    for n in names[-200:]:
        p = os.path.join(folder, n)
        meta = None
        try:
            with open(p[:-len(".jsonl")] + ".meta.json", "rb") as fh:
                meta = json.loads(fh.read().decode("utf-8", "replace"))
                meta = meta if isinstance(meta, dict) else None
        except (OSError, ValueError):
            meta = None
        try:
            modified = os.path.getmtime(p)
        except OSError:
            modified = None
        out.append({"meta": meta, "head": _read_part(p, head=SUB_HEAD), "tail": _read_part(p, tail=SUB_TAIL), "modified": modified})
    return out


def summary_line(subs):
    """SubagentTree.summary: "2 running · 3 done"."""
    running = sum(1 for s in subs if s["ended"] is None)
    done = len(subs) - running
    return " · ".join(x for x in ("%d running" % running if running else "", "%d done" % done if done else "") if x)


def touched(subs):
    """V2SubagentsTab.touched: files every subagent touched, summed per path."""
    seen = {}
    for s in subs:
        for f in s["touched"]:
            m = seen.setdefault(f["path"], {"path": f["path"], "added": 0, "removed": 0, "read": False})
            m["added"] += f["added"]
            m["removed"] += f["removed"]
            m["read"] = m["read"] or f["read"]
    return sorted(seen.values(), key=lambda f: f["path"])


def subagents(agent, transcript, now=None):
    """The Subagents (Crew) cards for one session. Claude is exact; others have no record the helper can read."""
    if agent != "claude":
        return {"subagents": [], "touched": [], "summary": "", "exact": False,
                "note": "%s keeps no subagent record; the Mac infers its helpers from the processes it starts." % display(agent)
                if is_agent(agent) else "A terminal has no subagents."}
    if not transcript:
        return {"subagents": [], "touched": [], "summary": "", "exact": True, "note": "No transcript found for this session yet."}
    subs = claude_subagents(_read_part(transcript, tail=TAIL_BYTES), subagent_files(transcript), now)
    for s in subs:
        if s["lastText"] and len(s["lastText"]) > 600:
            s["lastText"] = s["lastText"][:599] + "…"
        if len(s["asked"]) > 4000:
            s["asked"] = s["asked"][:3999] + "…"
    # running first, then by start (V2SubagentsTab's order)
    subs.sort(key=lambda s: (0 if s["ended"] is None else 1, s["started"]))
    return {"subagents": subs, "touched": touched(subs), "summary": summary_line(subs), "exact": True, "note": None}


# ─────────────────────────────── ONR-87 · Crew (CrewSummary.of) ───────────────────────────────

def roles_path(home=HOME, bundled=(APP_RES, CHECKOUT_RES)):
    """AEFolder.routingFile: your own copy in ~/.config/oneroof/agent-routing wins, then the app's, then the checkout's."""
    mine = os.path.join(home, ".config/oneroof/agent-routing/companions.json")
    if os.path.isfile(mine):
        return mine
    for b in bundled:
        p = os.path.join(b, "agent-routing", "companions.json")
        if os.path.isfile(p):
            return p
    return None


def load_roles(path=None):
    """CompanionRoles.load: the config's roles; the reviewer is always there."""
    path = path if path is not None else roles_path()
    roles = []
    try:
        with open(path, "rb") as fh:
            roles = [r for r in json.loads(fh.read().decode("utf-8")).get("roles") or []
                     if isinstance(r, dict) and r.get("id") and r.get("trigger") in TRIGGER_LABEL]
    except (OSError, ValueError, TypeError, AttributeError):
        roles = []
    if not any(r["id"] == "reviewer" for r in roles):
        roles.insert(0, dict(REVIEWER))
    return roles


def role_of(rid, roles):
    r = next((r for r in roles if r["id"] == rid), None)
    if r:
        return r
    if rid == "reviewer":
        return REVIEWER
    return {"id": rid, "title": rid.capitalize(), "trigger": "eachChange", "instructions": REVIEWER["instructions"]}


def crew_setup(o):
    """SessionOrchestration.crewSetup: the saved Crew, else (saved before ONR-85) the one its old fields describe."""
    o = o or {}
    if isinstance(o.get("crew"), dict):
        c = o["crew"]
        sub = c.get("subagents") or {}
        return {"companions": [x for x in c.get("companions") or [] if isinstance(x, dict)],
                "roundsPerChange": max(1, min(5, int(c.get("roundsPerChange") or 3))),
                "subagents": {"mode": sub.get("mode") or "off", "cap": max(0, int(sub.get("cap") or 0)),
                              "allowed": list(sub.get("allowed") or []), "auto": bool(sub.get("auto"))}}
    comps = []
    if o.get("adversarialReviewEnabled"):
        if o.get("reviewerAgent"):
            comps.append({"id": "reviewer-1", "role": "reviewer", "agent": o["reviewerAgent"], "model": o.get("reviewerModel")})
        s = o.get("secondReviewerAgent")
        if o.get("dualReview") and s and s != o.get("reviewerAgent"):
            comps.append({"id": "reviewer-2", "role": "reviewer", "agent": s})
    helpers = [x.get("agent") for x in o.get("delegationRoster") or [] if isinstance(x, dict) and x.get("agent")]
    return {"companions": comps, "roundsPerChange": max(1, min(5, int(o.get("maxReviewRounds") or 3))),
            "subagents": {"mode": "off", "cap": max(0, int(o.get("maxSubagents") or 0)), "allowed": helpers, "auto": False}}


def crew(d, roles, delegated, helpers=None):
    """The Crew tab's header: the lead, one line per companion (now, verdict), the subagent policy and its counter."""
    o = d.get("orchestration") or {}
    setup = crew_setup(o)
    last = (o.get("rounds") or [None])[-1] if o.get("rounds") else None
    lines = []
    for c in setup["companions"]:
        r = role_of(c.get("role") or "reviewer", roles)
        part = next((p for p in (last or {}).get("reviewers") or [] if p.get("agent") == c.get("agent")), None)
        v = (part or {}).get("verdict")
        verdict = {"pass": "PASSED", "findings": "FINDINGS", "error": "ERROR"}.get(v)
        if r["trigger"] != "eachChange":
            now = "not run yet (%s)" % TRIGGER_LABEL[r["trigger"]]
        elif o.get("reviewPhase") == "reviewing" and v == "pending":
            now = "checking change %d" % (o.get("changeCount") or 1)
        elif not o.get("adversarialReviewEnabled") or (o.get("reviewPhase") or "inactive") == "inactive":
            now = "off"
        else:
            now = "waiting for the next change"
        lines.append({"id": c.get("id"), "role": r["id"], "title": r["title"], "about": r.get("about"),
                      "trigger": r["trigger"], "triggerLabel": TRIGGER_LABEL[r["trigger"]], "runsNow": r["trigger"] == "eachChange",
                      "agent": c.get("agent"), "agentName": display(c.get("agent")), "model": c.get("model"),
                      "now": now, "verdict": verdict, "session": (part or {}).get("sessionId")})
    sub = setup["subagents"]
    managed = sub["mode"] == "managed"
    text = "Subagents %d of %d (managed)" % (delegated, sub["cap"]) if managed else "Subagents: the agent's own, unlimited"
    cur = int(o.get("currentRound") or 0)
    limit = round_limit(o)
    rounds = None
    if cur > 0:
        rounds = "Change %d · round %d of %d" % (o.get("changeCount") or 1, max(0, cur - int(o.get("changeStartRound") or 0)), limit)
    agent = d.get("agent") or "shell"
    return {"lead": {"agent": agent, "agentName": display(agent), "model": d.get("model"), "account": d.get("account")},
            "companions": lines, "noCompanions": "No companions: nobody checks this session's work." if not lines else None,
            "subagents": {"mode": sub["mode"], "cap": sub["cap"], "started": delegated, "allowed": sub["allowed"],
                          "allowedNames": [display(a) for a in sub["allowed"]], "auto": sub["auto"], "text": text,
                          "left": max(0, sub["cap"] - delegated) if managed else None,
                          "builtInOff": managed and agent == "claude"},
            "helpers": helpers or [], "rounds": rounds, "roundsPerChange": limit,
            "askAfter": "Ask me after %d round%s on one change" % (limit, "" if limit == 1 else "s"),
            "reviewPhase": o.get("reviewPhase") or "inactive", "roles": [{"id": r["id"], "title": r["title"], "about": r.get("about"),
                                                                           "trigger": r["trigger"]} for r in roles]}


def delegated(saved, rows, sid):
    """Helpers this session started through One Roof's door: its children labelled "delegate-…" (Delegation.isDelegated)."""
    me = find(saved, sid)
    if not me:
        return []
    u = _up(me.get("id"))
    return [{"id": i["id"], "name": i["name"], "agent": i["agent"], "agentName": display(i["agent"]), "status": i["status"],
             "statusLabel": i["statusLabel"], "started": i["created"]}
            for i in sorted(items(saved, rows), key=lambda i: i["created"]) if i["parent"] == u and i["name"].startswith("delegate-")]


# ─────────────────────────────── G-37 · Plan panel: Ticket · Notes · Usage ───────────────────────────────

def tickets(d):
    """Session.allTickets: the first ticket, then the others (key, id, team)."""
    out = []
    if d.get("ticket"):
        out.append({"key": d["ticket"], "id": d.get("ticketId"), "team": d.get("ticketTeam")})
    for t in d.get("moreTickets") or []:
        if isinstance(t, dict) and t.get("key") and t["key"].upper() not in (x["key"].upper() for x in out):
            out.append({"key": t["key"], "id": t.get("id"), "team": t.get("team")})
    return out


def usage(procs, root_pid, limit=40):
    """SessionResourcesTab: the session's holder and everything under it, memory and CPU (nil when it is not running)."""
    if not root_pid or root_pid not in procs:
        return None
    kids = {}
    for p in procs.values():
        kids.setdefault(p["ppid"], []).append(p["pid"])
    rows, seen = [], set()

    def walk(pid, depth):
        if pid in seen or pid not in procs:
            return
        seen.add(pid)
        p = procs[pid]
        rows.append({"pid": pid, "name": p["name"], "depth": depth, "rssMB": p["rssMB"], "cpu": p["cpu"], "etime": p["etime"],
                     "role": "holder" if depth == 0 else ("agent" if depth == 1 else "child")})
        for k in sorted(kids.get(pid, [])):
            walk(k, depth + 1)
    walk(root_pid, 0)
    return {"rssMB": round(sum(r["rssMB"] for r in rows), 1), "cpu": round(sum(r["cpu"] for r in rows), 1),
            "processes": len(rows), "holderMB": rows[0]["rssMB"], "list": rows[:limit], "more": max(0, len(rows) - limit)}


def plan(d, row, ctx, use):
    """Ticket · Notes · Usage for one session (the Mac's Plan panel), read-only."""
    d = d or {}
    agent = d.get("agent") or (row or {}).get("agent") or "shell"
    return {"ticket": {"tickets": (ctx or {}).get("tickets") or [dict(t, title="", status=None, url=None) for t in tickets(d)],
                       "linear": bool((ctx or {}).get("linear")), "project": (ctx or {}).get("project"),
                       "workstream": d.get("workstream") or (ctx or {}).get("workstream") or "",
                       "objective": d.get("objective") or "", "opening": (d.get("openingMessage") or "") if is_agent(agent) else None,
                       "openingLabel": ("Opening message (sent when the agent is ready)" if not d.get("launchedAt") else "Opening message")
                       if is_agent(agent) else None,
                       "args": " ".join(d.get("agentArgs") or []) if is_agent(agent) else None,
                       "empty": "No Linear issue yet." if not tickets(d) and not (ctx or {}).get("tickets") else None},
            "notes": {"text": d.get("notes") or "", "saved": bool(d), "note": None if d else
                      "This session has no One Roof record on the Mac, so it has no notes."},
            "usage": use if use else {"running": False,
                                      "text": "This session is not running, so it uses no memory or CPU." if not (row or {}).get("live")
                                      else "Starting: its processes show here in a few seconds."}}


# ─────────────────────────────── ONR-90 · View a finished session ───────────────────────────────

def view(d, row, timeline, subs, crew_out, tree):
    """All sessions › View: the session read-only (its conversation, subagents, companions); starts nothing."""
    d = d or {}
    agent = d.get("agent") or (row or {}).get("agent") or "shell"
    return {"session": {"id": (row or {}).get("id") or (board_id(d) if d else None), "name": d.get("name") or (row or {}).get("name") or "Session",
                        "agent": agent, "agentName": display(agent), "model": d.get("model"),
                        "place": (row or {}).get("place") or (d.get("repoPath") or "").replace(HOME, "~", 1),
                        "objective": d.get("objective") or "", "started": when(d.get("launchedAt")) or when(d.get("createdAt")),
                        "exited": bool((row or {}).get("exited", True)), "tickets": [t["key"] for t in tickets(d)],
                        "archived": bool(d.get("archived"))},
            "readOnly": True, "conversation": timeline, "subagents": subs, "crew": crew_out, "agents": tree,
            "resume": "Resume starts the agent again on the Mac (All sessions › Resume); View never does."}
