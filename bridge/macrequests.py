"""0.23.0 · ONR-98 · the iPad's Mac-only actions, handed to the One Roof app through a folder it reads every second.

The app owns the state these actions change (a session's review loop, its name, stickers and issues, a launch with
its review orchestrator, an agentless work plan), so the helper never edits it: it writes one request file into
~/Library/Application Support/One Roof/phone-requests/<id>.json and waits a few seconds for <id>.result.json, which
the app writes after doing the action with the same function its own button calls (OneRoofCore/PhoneRequests.swift).
app.json, rewritten by the app every few seconds, says it is reading the folder and which actions it takes; with the
app closed (or an older app) nothing is written and the iPad is told why.
"""
import json
import os
import re
import time
import uuid

FOLDER = "phone-requests"
FRESH = 15          # app.json older than this: the app is not reading the folder
WAIT = 8            # seconds the helper waits for the app's answer
SESSION_ACTIONS = ("review.goOn", "review.stop", "session.rename", "session.sticker", "session.issue")
OTHER_ACTIONS = ("session.new", "work.plan", "work.start")
ARG_KEYS = {
    "session.rename": ("name",),
    "session.sticker": ("sticker",),
    "session.issue": ("issue",),
    "session.new": ("agent", "folder", "name", "prompt", "doneWhen", "review", "reviewer", "rounds", "two", "subagents"),
    "work.plan": ("objective", "doneWhen", "repo", "budget"),
    "work.start": ("objective", "doneWhen", "repo", "budget", "fingerprint"),   # review R2: the previewed plan
}
MAX_ARG = 8000
OP_RE = re.compile(r"\A[A-Za-z0-9-]{8,64}\Z")   # R3: \Z, so "abcdefgh\n" is refused (Swift's validId refuses it)


def folder(support):
    return os.path.join(support, FOLDER)


def _pid_alive(pid):
    try:
        os.kill(int(pid), 0)
        return True
    except (OSError, ValueError, TypeError):
        return False


def app_status(support, now=None):
    """{reading, version, actions, note}: whether the app reads the folder now, and what it can do."""
    now = time.time() if now is None else now
    try:
        with open(os.path.join(folder(support), "app.json")) as f:
            a = json.load(f)
    except (OSError, ValueError):
        return {"reading": False, "version": None, "actions": [],
                "note": "This Mac's One Roof is older than 2.2.6 or not open: update and open it to act from the iPad."}
    fresh = now - float(a.get("at") or 0) <= FRESH and (a.get("pid") is None or _pid_alive(a.get("pid")))
    acts = [x for x in (a.get("actions") or []) if isinstance(x, str)]
    return {"reading": bool(fresh), "version": a.get("version"), "actions": acts if fresh else [],
            "note": None if fresh else "Open One Roof on the Mac: it takes these actions."}


def clean_args(action, args):
    """Only the keys the action takes, as one-line-or-text strings of bounded length."""
    out = {}
    for k in ARG_KEYS.get(action, ()):
        v = (args or {}).get(k)
        if v is None:
            continue
        if isinstance(v, bool):
            v = "on" if v else "off"
        v = str(v)
        if len(v) > MAX_ARG:
            raise ValueError("%s is too long" % k)
        out[k] = v
    return out


def _answer(path, rid):
    """The app's result file as the helper's body (None while it is half written)."""
    try:
        with open(path) as f:
            out = json.load(f)
    except (OSError, ValueError):
        return None
    body = {"ok": bool(out.get("ok")), "message": out.get("message") or "", "request": rid}
    for k in ("session", "steps", "fingerprint"):
        if out.get(k) is not None:
            body[k] = out[k]
    return body


def _publish(d, rid, req):
    """Writes <rid>.json only if it is not there yet (R3 #7: concurrent retries of one op): each caller writes its own
    temporary file, then hard-links it into place, which fails for everyone but the first. True when this call wrote it."""
    tmp = os.path.join(d, ".%s.%s.tmp" % (rid, uuid.uuid4().hex))
    with open(tmp, "w") as f:
        json.dump(req, f)
    try:
        os.link(tmp, os.path.join(d, rid + ".json"))
        return True
    except FileExistsError:
        return False
    finally:
        try:
            os.remove(tmp)
        except OSError:
            pass


def ask(support, action, session=None, args=None, wait=WAIT, sleep=time.sleep, now=time.time, op=None, check=False):
    """Hands one action to the app. Returns (http status, body): 200 with the app's answer, 409 when the app is not
    reading (nothing written), 202 when it has not answered yet (it acts within two minutes or never).

    Review R2 (Codex #3): `op` is the caller's operation id (one per confirmed Start). It becomes the request id, so a
    retry never writes a second request: it waits on the first, or replays the first answer, which is kept.
    R3 (Codex #6): `check=True` (the iPad's "Check again") never writes anything: the answer, still waiting (202), or
    404 when the Mac has no record of the operation (never sent, or its answer was swept after a day)."""
    if action not in SESSION_ACTIONS + OTHER_ACTIONS:
        return 400, {"error": "unknown action %s" % action}
    if action in SESSION_ACTIONS and not session:
        return 400, {"error": "%s needs a session" % action}
    if check and not op:
        return 400, {"error": "check needs op"}
    if op is not None and not OP_RE.match(str(op)):
        return 400, {"error": "op is 8-64 letters, digits or dashes"}
    try:
        a = clean_args(action, args)
    except ValueError as e:
        return 400, {"error": str(e)}
    d = folder(support)
    rid = str(op) if op else uuid.uuid4().hex
    req_path, res = os.path.join(d, rid + ".json"), os.path.join(d, rid + ".result.json")
    if op and os.path.exists(res):   # a retry of an answered operation: the same answer, nothing done again
        body = _answer(res, rid)
        if body is not None:
            return 200, dict(body, replayed=True)
    if check and not os.path.exists(req_path):
        if os.path.exists(res):
            body = _answer(res, rid)
            if body is not None:
                return 200, dict(body, replayed=True)
        return 200, {"ok": False, "unknown": True, "request": rid,
                     "message": "The Mac has no record of this Start (answers are kept for a day). Check its Work window before planning again."}
    if not (op and os.path.exists(req_path)):   # a retry of a waiting operation writes nothing new
        st = app_status(support, now())
        if not st["reading"]:
            return 409, {"ok": False, "error": st["note"], "app": st}
        if action not in st["actions"]:
            return 409, {"ok": False, "error": "This Mac's One Roof (%s) can't do that yet: update it." % (st["version"] or "?"), "app": st}
        os.makedirs(d, exist_ok=True)
        _publish(d, rid, {"id": rid, "action": action, "session": session, "args": a, "created": now()})   # atomic, first wins
    end = now() + wait
    while now() < end:
        if os.path.exists(res):
            body = _answer(res, rid)
            if body is None:
                sleep(0.1)
                continue
            if not op:   # an operation's answer is kept for retries (the app sweeps it after a day)
                try:
                    os.remove(res)
                except OSError:
                    pass
            return 200, body
        sleep(0.1)
    return 202, {"ok": True, "queued": True, "request": rid,
                 "message": "Sent to One Roof on the Mac; it hasn't answered yet."}


def mac_row(board_id, saved_for):
    """The Mac's row id for a board id: a saved session's id, else the adopted row ("herdr:<runtime id>")."""
    d = saved_for(board_id)
    if d and d.get("id"):
        return d["id"]
    return board_id
