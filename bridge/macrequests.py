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
    "work.start": ("objective", "doneWhen", "repo", "budget"),
}
MAX_ARG = 8000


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


def ask(support, action, session=None, args=None, wait=WAIT, sleep=time.sleep, now=time.time):
    """Hands one action to the app. Returns (http status, body): 200 with the app's answer, 409 when the app is not
    reading (nothing written), 202 when it has not answered yet (it acts within two minutes or never)."""
    if action not in SESSION_ACTIONS + OTHER_ACTIONS:
        return 400, {"error": "unknown action %s" % action}
    if action in SESSION_ACTIONS and not session:
        return 400, {"error": "%s needs a session" % action}
    try:
        a = clean_args(action, args)
    except ValueError as e:
        return 400, {"error": str(e)}
    st = app_status(support, now())
    if not st["reading"]:
        return 409, {"ok": False, "error": st["note"], "app": st}
    if action not in st["actions"]:
        return 409, {"ok": False, "error": "This Mac's One Roof (%s) can't do that yet: update it." % (st["version"] or "?"), "app": st}
    d = folder(support)
    os.makedirs(d, exist_ok=True)
    rid = uuid.uuid4().hex
    req = {"id": rid, "action": action, "session": session, "args": a, "created": now()}
    tmp = os.path.join(d, ".%s.tmp" % rid)
    with open(tmp, "w") as f:
        json.dump(req, f)
    os.replace(tmp, os.path.join(d, rid + ".json"))   # atomic: the app never reads half a request
    res = os.path.join(d, rid + ".result.json")
    end = now() + wait
    while now() < end:
        if os.path.exists(res):
            try:
                with open(res) as f:
                    out = json.load(f)
            except (OSError, ValueError):
                sleep(0.1)
                continue
            try:
                os.remove(res)
            except OSError:
                pass
            body = {"ok": bool(out.get("ok")), "message": out.get("message") or "", "request": rid}
            if out.get("session"):
                body["session"] = out["session"]
            if out.get("steps") is not None:
                body["steps"] = out["steps"]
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
