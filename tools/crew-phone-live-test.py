#!/usr/bin/env python3
"""ONR-153 · the live check for the iPhone's Crew path (session.new with `crew`), separate from ONR-147's crew suite.

tools/crew-live-test.py starts its sessions on the legacy path (review/two/subagents); it never sends a Crew, so it
cannot prove what the iPhone 1.5.0 sends. This check goes through the helper's HTTP API exactly as the phone does:

  V0  the Mac advertises session.new.crew and the helper answers crewArgs=true (else NOT READY, exit 2: never a PASS)
  V1  a refused request (an unknown seat) answers ok=false and saves nothing
  V2  Reviewed + verified on a NON-default seat and a chosen model: the saved row has that account and model, a
      reviewer and a verifier on two different agents (neither the lead), the review loop on, subagents off
  V3  Team with an explicit helper list: Manual, cap 3, only the agents asked for
  Every session it starts is closed at the end (companions close with their lead).

    python3 tools/crew-phone-live-test.py --out DIR --folder <a scratch worktree> [--seat Claude2] [--model sonnet]

Results: DIR/results.json and DIR/log.txt; exit 0 only when every check passed, 2 when the Mac is not ready.
"""
import argparse
import datetime as dt
import json
import os
import sqlite3
import subprocess
import sys
import time
import urllib.error
import urllib.request
import uuid as uuidlib

SUPPORT = os.path.expanduser("~/Library/Application Support/One Roof")
DB = os.path.join(SUPPORT, "sessions.sqlite")
HELPER = os.path.join(SUPPORT, "bridge", "roof_bridge.py")
BASE = "http://127.0.0.1:%s/api" % os.environ.get("ROOF_BRIDGE_PORT", "3972")
OUT = None
RESULTS = []
STARTED = []


def log(msg):
    line = "%s %s" % (dt.datetime.now().strftime("%H:%M:%S"), msg)
    print(line, flush=True)
    with open(os.path.join(OUT, "log.txt"), "a") as f:
        f.write(line + "\n")


def record(check, ok, evidence=None):
    RESULTS.append({"check": check, "pass": bool(ok), "evidence": evidence or {}})
    with open(os.path.join(OUT, "results.json"), "w") as f:
        json.dump({"path": "session.new + crew (iPhone 1.5.0)", "checks": RESULTS}, f, indent=1, default=str)
    log("%s %s · %s" % ("PASS" if ok else "FAIL", check, json.dumps(evidence or {}, default=str)[:400]))
    return ok


def token():
    r = subprocess.run(["/usr/bin/python3", HELPER, "--print-token"], capture_output=True, text=True, timeout=20)
    return r.stdout.strip()


def call(method, path, body=None, tok=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(BASE + path, data=data, method=method,
                                 headers={"Authorization": "Bearer " + tok, "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return r.status, json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"{}")


def row(uuid):
    c = sqlite3.connect("file:%s?mode=ro" % DB, uri=True, timeout=5)
    try:
        for i, j in c.execute("select id, json from sessions"):
            if i.upper() == (uuid or "").upper():
                return json.loads(j)
    finally:
        c.close()
    return None


def count_rows():
    c = sqlite3.connect("file:%s?mode=ro" % DB, uri=True, timeout=5)
    try:
        return c.execute("select count(*) from sessions").fetchone()[0]
    finally:
        c.close()


def track(session):
    if session and session.upper() not in (x.upper() for x in STARTED):
        STARTED.append(session)


def start(tok, body, wait=150, sleep=None):
    """Review R4 (Codex #3) · one request id per start: a 202 (the app has it, not answered yet) is followed with the
    read-only GET /api/mac/requests/<op> until it answers, never sent again, and whatever session it launched is tracked."""
    op = uuidlib.uuid4().hex
    code, out = call("POST", "/mac/session", dict(body, op=op), tok)
    log("session.new %s -> %s %s" % (body.get("crew"), code, json.dumps(out)[:300]))
    end = time.time() + wait
    while code == 202 and time.time() < end:
        (sleep or time.sleep)(2)
        code, out = call("GET", "/mac/requests/%s" % op, None, tok)
        if out.get("queued"):
            code = 202
    if code == 202:
        log("session.new %s still not answered after %d s (op %s)" % (body.get("crew"), wait, op))
    if code == 200 and out.get("ok"):
        track(out.get("session"))
    return code, out


def close_all(tok):
    """Ends every session this check started (the crew closes with its lead), through the helper as the phone does;
    each one once. Runs in `finally`, so a failure part-way still closes what was started. Review R5 (Codex #4): every
    close is tried; only a close the helper confirms (200, not ok=false) drops a session from STARTED, and the ones left
    (a failed close, or a session the helper doesn't list) are returned, so the run fails instead of hiding them."""
    if not STARTED:
        return []
    time.sleep(5)
    code, out = call("GET", "/sessions", None, tok)
    rows = out.get("sessions") or [] if code == 200 else []
    for uuid in list(STARTED):
        r = next((x for x in rows if (x.get("uuid") or "").upper() == uuid.upper()), None)
        if not r:
            log("close %s: not in the helper's list (still unresolved)" % uuid)
            continue
        try:
            c, o = call("POST", "/sessions/%s/close" % r["id"], {}, tok)
        except Exception as e:   # one failed close never stops the others
            c, o = None, {"error": str(e)}
        log("close %s -> %s %s" % (r["id"], c, json.dumps(o)[:120]))
        if c == 200 and o.get("ok") is not False:
            STARTED.remove(uuid)
    return list(STARTED)


def main():
    global OUT
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--folder", required=True, help="a scratch worktree the sessions may work in")
    ap.add_argument("--seat", default="", help="a non-default seat id (default: the first Claude seat numbered 2 or more)")
    ap.add_argument("--model", default="sonnet", help="a CLI model the lead's agent accepts")
    a = ap.parse_args()
    OUT = os.path.abspath(a.out)
    os.makedirs(OUT, exist_ok=True)
    tok = token()
    if not tok:
        log("NOT READY · no helper token (is the helper installed?)")
        return 2

    # V0 · the Mac and the helper both take a Crew; otherwise this is the legacy path and nothing here may PASS.
    code, st = call("GET", "/mac/actions", None, tok)
    ready = code == 200 and st.get("reading") and "session.new.crew" in (st.get("actions") or []) and st.get("crewArgs") is True
    record("V0 the Mac advertises session.new.crew and the helper returns crewArgs=true", ready,
           {"version": st.get("version"), "actions": st.get("actions"), "crewArgs": st.get("crewArgs"), "roles": len(st.get("roles") or [])})
    if not ready:
        log("NOT READY · this Mac/helper is on the legacy path (install One Roof with ONR-154 and helper 0.23.2); exit 2")
        return 2

    rc = 1
    try:
        rc = run_checks(tok, a)
    finally:
        left = close_all(tok)
        record("every session this check started was closed", not left, {"unresolved": left})
    return rc if not left else 1


def run_checks(tok, a):
    code, seats = call("GET", "/seats", None, tok)
    claude = [s for s in (seats.get("seats") or []) if s.get("agent") == "claude"]
    seat = a.seat or next((s["id"] for s in claude if int(s.get("number") or 1) >= 2), "")
    if not record("a non-default Claude seat exists to launch on", bool(seat), {"seats": [s["id"] for s in claude], "picked": seat}):
        return 1
    base = {"agent": "claude", "folder": a.folder, "prompt": "Reply with the single word OK and do nothing else.",
            "rounds": 1, "review": True}

    # V1 · refused: an unknown seat saves nothing.
    n0 = count_rows()
    code, out = start(tok, dict(base, name="CREW-PHONE V1 refused", crew="reviewed", seat="Claude99"))
    record("V1 an unknown seat is refused with the reason and saves nothing", code == 200 and out.get("ok") is False
           and "Claude99" in (out.get("message") or "") and count_rows() == n0, {"answer": out, "rows_before": n0})

    # V2 · Reviewed + verified on the non-default seat and model.
    code, out = start(tok, dict(base, name="CREW-PHONE V2 verified", crew="verified", reviewer="auto", seat=seat, model=a.model))
    r = row(out.get("session")) if out.get("ok") else None
    record("V2 the Mac answered ok and saved the session", bool(r), {"answer": out})
    if r:
        crew = ((r.get("orchestration") or {}).get("crew") or {})
        comps = crew.get("companions") or []
        roles = [c.get("role") for c in comps]
        agents = [c.get("agent") for c in comps]
        record("V2 saved on the picked seat", r.get("account") == seat, {"account": r.get("account"), "seat": seat})
        record("V2 saved with the picked model", r.get("model") == a.model, {"model": r.get("model")})
        record("V2 a reviewer then a verifier, two different agents, neither the lead",
               roles == ["reviewer", "verifier"] and len(set(agents)) == 2 and "claude" not in agents, {"companions": comps})
        o = r.get("orchestration") or {}
        record("V2 the review loop is on and subagents are the model's own",
               o.get("adversarialReviewEnabled") is True and (crew.get("subagents") or {}).get("mode") == "off",
               {"review": o.get("adversarialReviewEnabled"), "subagents": crew.get("subagents")})

    # V3 · Team with an explicit helper list.
    code, out = start(tok, dict(base, name="CREW-PHONE V3 team", crew="team", helpers="codex"))
    r = row(out.get("session")) if out.get("ok") else None
    sub = (((r or {}).get("orchestration") or {}).get("crew") or {}).get("subagents") or {}
    record("V3 Team saves Manual helpers, cap 3, only the agents asked for",
           bool(r) and sub.get("mode") == "managed" and sub.get("cap") == 3 and sub.get("allowed") == ["codex"],
           {"answer": out, "subagents": sub})

    failed = [x for x in RESULTS if not x["pass"]]
    log("DONE · %d checks, %d failed" % (len(RESULTS), len(failed)))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
