#!/usr/bin/env python3
"""ONR-147 · the live crew test every dev release runs before it is called done.

Real One Roof sessions, started through the app's request folder (the same path as the iPad and the schedule-session
skill), checked against what the owner would see: the crew rows (companions, every subagent, named, with its task),
the counts, the review going back and forth, the IDs each agent carries, nobody stuck on a prompt, everything closing
with its lead.

    python3 tools/crew-live-test.py --out DIR --worktree W1 --worktree2 W2 [--cases C1,C2,C3,C4]

Each case works in its own worktree (W1: C1 and C4, W2: C2; C3 writes only in its scratch folder), so reviews never see
another case's commits. Results: DIR/results.json and DIR/log.txt; exit 0 only when every check passed.

    C1  Claude lead · two reviewers on standby · two managed subagents (Claude + Codex) · cap · IDs · review · closing
    C2  Antigravity lead · the same crew (the owner's 2026-12-17 test, watched: the review must still start)
    C3  open-weight lead (OpenCode on Fireworks GLM) · starts fast · asks nothing · finishes a small task
    C4  schedule-session: a session scheduled 3 minutes out starts by itself
"""
import argparse
import datetime as dt
import hashlib
import json
import os
import sqlite3
import subprocess
import sys
import threading
import time

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
sys.path.insert(0, os.path.join(REPO, "bridge"))
import macrequests  # noqa: E402

SUPPORT = os.path.expanduser("~/Library/Application Support/One Roof")
DB = os.path.join(SUPPORT, "sessions.sqlite")
ROOFD = os.environ.get("ONEROOF_ROOFD_BIN") or "/Applications/One Roof.app/Contents/MacOS/roofd"
PROJECTS = os.environ.get("ONEROOF_PROJECTS") or os.path.expanduser("~/Projects")
OUT = None
RESULTS = {}
LOCK = threading.Lock()


# ---------------------------------------------------------------- plumbing

def log(msg):
    line = "%s %s" % (dt.datetime.now().strftime("%H:%M:%S"), msg)
    print(line, flush=True)
    with LOCK, open(os.path.join(OUT, "log.txt"), "a") as f:
        f.write(line + "\n")


def record(case, ok, what, evidence=None):
    with LOCK:
        RESULTS.setdefault(case, []).append({"check": what, "pass": bool(ok), "evidence": evidence or {}})
        with open(os.path.join(OUT, "results.json"), "w") as f:
            json.dump(RESULTS, f, indent=1, default=str)
    log("%s %s · %s · %s" % ("PASS" if ok else "FAIL", case, what, json.dumps(evidence or {}, default=str)[:300]))
    return ok


def rows():
    c = sqlite3.connect("file:%s?mode=ro" % DB, uri=True, timeout=5)
    try:
        out = {}
        for i, j in c.execute("select id, json from sessions"):
            try:
                out[i] = json.loads(j)
            except ValueError:
                pass
        return out
    finally:
        c.close()


def stuck(session_ids):
    c = sqlite3.connect("file:%s?mode=ro" % DB, uri=True, timeout=5)
    try:
        q = "select session_id, pattern from decisions where pattern like 'stuck:%' and answered_at is null"
        return [r for r in c.execute(q) if r[0] in session_ids]
    except sqlite3.Error:
        return []
    finally:
        c.close()


def rid(session_id):
    return "roof-" + session_id[:8].lower()


def roof(*args):
    r = subprocess.run([ROOFD, "ctl", *args], capture_output=True, text=True, timeout=30)
    return r.returncode, r.stdout + r.stderr


def live():
    """Live sessions, or None when roofd could not be asked (never mistaken for "nothing is running")."""
    code, out = roof("ls")
    return {l.split("\t")[0]: l for l in out.splitlines() if l.startswith("roof-")} if code == 0 else None


def status_of(line):
    """The status column of a `roof ls` row (id, label, agent, status, …); never a match anywhere in the line."""
    cols = line.split("\t")
    return cols[3].strip() if len(cols) > 3 else ""


def process_alive(runtime):
    code, out = roof("info", runtime)
    try:
        pid = int(json.loads(out).get("pid") or 0) if code == 0 else 0
    except (ValueError, AttributeError):
        return True   # cannot tell: never counted as ended
    if pid <= 0:
        return False
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def exited(runtime):
    """True only on proof: a successful listing without it, its status column says exited, or its process is gone.
    A failed listing, a label containing "exited" or an "unknown" status alone prove nothing (review R2 #2)."""
    snap = live()
    if snap is None:
        return False
    if runtime not in snap:
        return True
    return status_of(snap[runtime]) == "exited" or not process_alive(runtime)


def capture(runtime, lines=300):
    return roof("capture", runtime, "--lines", str(lines))[1]


def wait_for(pred, timeout, every=3):
    end = time.time() + timeout
    while time.time() < end:
        v = pred()
        if v:
            return v
        time.sleep(every)
    return None


def ask(action, args):
    code, body = macrequests.ask(SUPPORT, action, args=args, wait=20)
    log("request %s -> %s %s" % (action, code, json.dumps(body)[:300]))
    return code, body


def new_session(name, folder, prompt, **extra):
    args = {"folder": folder, "name": name, "prompt": prompt, "workstream": "ONR-CREW-LIVE-TEST"}
    args.update(extra)
    code, body = ask("session.new", args)
    return (body.get("session") if code == 200 and body.get("ok") else None), body


def orch(sid):
    return rows().get(sid, {}).get("orchestration") or {}


def children(sid):
    return {k: v for k, v in rows().items() if v.get("parentSessionId") == sid}


def companions(sid):
    return {k: v for k, v in children(sid).items() if "review" in (v.get("tags") or [])}


def ledger(sid):
    try:
        with open(os.path.join(SUPPORT, "delegations", sid + ".json")) as f:
            return json.load(f)
    except (OSError, ValueError):
        return []


def turns(sid):
    try:
        with open(os.path.join(SUPPORT, "traces", sid.lower() + ".json")) as f:
            return json.load(f).get("turns") or []
    except (OSError, ValueError):
        return []


def trace_uuid(seed):
    """TraceIDs.uuid in OneRoofCore (name-based, version-5 layout): the app, roofd and this test agree."""
    b = bytearray(hashlib.sha256(("oneroof-trace|" + seed).encode()).digest()[:16])
    b[6] = (b[6] & 0x0F) | 0x50
    b[8] = (b[8] & 0x3F) | 0x80
    h = b.hex()
    return "%s-%s-%s-%s-%s" % (h[:8], h[8:12], h[12:16], h[16:20], h[20:32])


def git(w, *a):
    return subprocess.run(["/usr/bin/git", "-C", w, *a], capture_output=True, text=True).stdout.strip()


def round1(sid):
    rs = orch(sid).get("rounds") or []
    return rs[0] if rs else None


# ---------------------------------------------------------------- the crew cases

def crew_case(case, lead_agent, w):
    """C1 / C2: a lead with two reviewers on standby and two managed subagents from different models."""
    before = git(w, "rev-parse", "HEAD")
    marker_tag = "%s-%d" % (case, int(time.time()))   # written by the first subagent only after git status succeeds
    marker = os.path.join(w, ".crew-marker-" + marker_tag)
    prompt = (
        "Live crew test %s for One Roof (ONR-147). Do exactly this, nothing else, and report each output:\n"
        "1. Start two managed subagents from two DIFFERENT agents in your allowed list (listed below), one after the other:\n"
        "   roof session delegate --agent <first allowed agent> --cwd %s -- \"Run: echo RUN=$ONEROOF_RUN_ID "
        "PARENT=$ONEROOF_PARENT_RUN_ID; then run: git -C %s status --short && touch %s/.crew-marker-%s; reply with the RUN= "
        "line you printed, then DONE.\"\n"
        "   roof session delegate --agent <second allowed agent> --cwd %s -- \"Run: echo RUN=$ONEROOF_RUN_ID; then reply with "
        "the RUN= line you printed, then DONE.\"\n"
        "2. Start a third the same way and copy its exact error (the cap is 2).\n"
        "3. Wait until both subagents have finished (roof session wait <id> for each).\n"
        "4. Append the line '%s crew line' to crew-live-test.txt in %s and commit only that file with the subject "
        "'ONR-147 · [onr-crew-live-test] %s crew line'.\n"
        "5. Stop and wait for One Roof's review result. When it arrives, reply with its verdict in one line.\n"
        "6. Then end this session: roof session kill self"
    ) % (case, w, w, w, marker_tag, w, case, w, case)
    sid, body = new_session("CREW %s %s lead" % (case, lead_agent), w, prompt, agent=lead_agent,
                            review="on", two="on", rounds="1", subagents="2")
    if not record(case, sid is not None, "lead created: %s, two reviewers, subagents managed up to 2" % lead_agent, body):
        return
    thread = sid.lower()
    s = rows().get(sid, {})
    record(case, s.get("permissionMode") in ("auto", "full"), "lead starts in a no-prompt mode (No waiting on)",
           {"permissionMode": s.get("permissionMode")})
    comp = wait_for(lambda: len(companions(sid)) >= 2 and companions(sid), 90)
    record(case, bool(comp), "two companions are on screen within 90 s of the lead, before any change",
           {"companions": [v.get("name") for v in (comp or {}).values()], "commit_yet": git(w, "rev-parse", "HEAD") != before})
    t = wait_for(lambda: turns(sid), 120)
    record(case, bool(t), "the lead's first turn is recorded (trace_id)", {"turns": t})
    led = wait_for(lambda: len(ledger(sid)) >= 2 and ledger(sid), 600, every=5)
    allowed = ((orch(sid).get("crew") or {}).get("subagents") or {}).get("allowed") or []
    record(case, bool(led) and all(e.get("agent") in allowed for e in led),
           "both subagents started and are in the lead's record (agents from its allowed list: %s)" % ",".join(allowed),
           {"ledger": led})
    if led:
        record(case, all((e.get("task") or "").startswith("Run: echo RUN=") for e in led),
               "each subagent row has its task (what the lead asked)", {"tasks": [e.get("task") for e in led]})
        helper_ids = [e.get("runtime") or e.get("intended") for e in led]
        for e, h in zip(led, helper_ids):
            want = trace_uuid("run|%s|%s" % (thread, h))
            seen = wait_for(lambda h=h, want=want: want in capture(h, 200), 300, every=5)
            record(case, bool(seen), "%s subagent carries its run_id (= the one its More information shows)" % e.get("agent"),
                   {"helper": h, "run_id": want})
        first = helper_ids[0] if helper_ids else None
        if first:
            # Some agents print only their final reply in headless mode (Antigravity): the reply carries the RUN= line.
            ran = wait_for(lambda: os.path.exists(marker), 300, every=5)
            record(case, bool(ran), "the first subagent (%s) ran git status successfully (its marker exists)" % led[0].get("agent"), {})
            try:
                os.remove(marker)
            except OSError:
                pass
    refused = wait_for(lambda: "at most 2" in capture(rid(sid), 600), 600, every=5)
    record(case, bool(refused), "the third subagent is refused by the cap", {})
    originals = [e.get("runtime") for e in led or []]
    finished = wait_for(lambda: len(originals) == 2 and all(h and exited(h) for h in originals), 600, every=10)
    # Review R2 (Codex): retention only counts once both distinct subagents are confirmed finished.
    # Review R2 #3: the final record holds exactly the two original subagents (not replacements, not duplicates).
    final = [e.get("runtime") for e in ledger(sid)]
    same = len(set(originals)) == 2 and None not in originals and sorted(final) == sorted(originals)
    record(case, bool(finished) and same, "after both finished, the same two subagents are still listed (2 of 2), not dropped",
           {"originals": originals, "final": final, "finished": bool(finished)})
    committed = wait_for(lambda: git(w, "rev-parse", "HEAD") != before, 900, every=5)
    record(case, bool(committed), "the lead committed its change", {"log": git(w, "log", "-1", "--format=%s")})
    r = wait_for(lambda: round1(sid), 420, every=5)
    record(case, bool(r), "review round 1 started (the lead is at rest; watching it does not stop the review)",
           {"phase": orch(sid).get("reviewPhase")})
    if r:
        parts = r.get("reviewers") or []
        record(case, len(parts) >= 1 and all(p.get("sessionId") in companions(sid) for p in parts),
               "round 1 went to the standby companions (no new reviewer sessions)", {"reviewers": parts})
        v = wait_for(lambda: (round1(sid) or {}).get("verdict") not in (None, "pending") and round1(sid), 1200, every=10)
        record(case, bool(v), "a verdict came back from the reviewers", {"verdict": (v or {}).get("verdict")})
        # The lead's queue empties when the verdict is typed into it (words on its screen prove nothing: its own
        # instructions mention the verdict).
        # An empty queue alone is no proof (One Roof empties it before typing). Findings must show the round's header
        # on the lead's screen; a PASS sends nothing back, so it only needs the lead row with nothing left queued.
        # Review R2 #1: text typed but never submitted also shows the header. Proof the lead got it: its queue is empty,
        # the round's header is on its screen, and the lead started a NEW turn afterwards (it acted on the message).
        # Since ONR-163 a PASS is sent to the lead too, so the rule is the same for every verdict.
        verdict = (round1(sid) or {}).get("verdict")
        turns_at_verdict = len(turns(sid))
        def delivered():
            row = rows().get(sid)
            if row is None or (row.get("pendingMessages") or []):
                return False
            return "Adversarial Review Round 1/" in capture(rid(sid), 400) and len(turns(sid)) > turns_at_verdict
        back = wait_for(delivered, 600, every=10)
        record(case, bool(back), "the verdict reached the lead and it acted on it (new turn after the verdict)",
               {"verdict": verdict, "turns": len(turns(sid)), "turns_at_verdict": turns_at_verdict})
    ids = set(children(sid)) | {sid}
    record(case, not stuck(ids), "nobody in the crew is stuck on a trust or permission prompt", {"stuck": stuck(ids)})
    ended = wait_for(lambda: exited(rid(sid)), 900, every=10)
    def crew_gone():
        snap = live()
        return snap is not None and all(exited(k) for k, l in snap.items() if ("parent " + rid(sid)) in l)
    gone = wait_for(crew_gone, 300, every=10) if ended else None
    record(case, bool(ended) and bool(gone), "the lead ended and its whole crew closed within 5 minutes", {})


def open_weight_case(case, scratch):
    """C3: an OpenCode lead on Fireworks GLM starts fast, asks nothing, finishes a small task."""
    os.makedirs(scratch, exist_ok=True)
    prompt = ("Live test %s (ONR-147). Create the file %s/c3.txt containing the single line OK, then run `ls %s`, "
              "then reply DONE, then end this session: roof session kill self" % (case, scratch, scratch))
    t0 = time.time()
    sid, body = new_session("CREW %s open-weight GLM" % case, PROJECTS, prompt, agent="opencode", model="glm", review="off")
    if not record(case, sid is not None, "open-weight lead created on a GLM model (Fireworks first)",
                  {"body": body, "connection": rows().get(sid or "", {}).get("hostedConnectionID")}):
        return
    up = wait_for(lambda: rid(sid) in (live() or {}) and len(capture(rid(sid), 60).strip()) > 40, 60, every=1)
    secs = round(time.time() - t0, 1)
    record(case, bool(up) and secs <= 20, "its screen is up within 20 s (was 82 s)", {"seconds": secs})
    def wrote_ok():
        try:
            with open(os.path.join(scratch, "c3.txt")) as f:
                return f.read().strip() == "OK"
        except OSError:
            return False
    done = wait_for(wrote_ok, 300, every=5)
    record(case, bool(done), "it finished the task (the file holds the single line OK)", {})
    screen = capture(rid(sid), 400)
    record(case, "Permission required" not in screen and not stuck({sid}), "it asked nothing (No waiting)",
           {"permission_prompt_on_screen": "Permission required" in screen})
    stop_note = rows().get(sid, {}).get("hostedLaunch", {}) or {}
    rec = stop_note.get("recordPath")
    stopped = rec and os.path.exists(rec + ".status.json")
    record(case, not stopped, "the provider accepted it (no stop note)", {"stop_note": bool(stopped)})


def schedule_case(case, w):
    """C4: the schedule-session command schedules a session 3 minutes out; One Roof starts it at its time."""
    at = (dt.datetime.now() + dt.timedelta(minutes=3)).replace(second=0, microsecond=0)
    brief = os.path.join(OUT, "c4-brief.md")
    with open(brief, "w") as f:
        f.write("Live test C4 (ONR-147). Reply with the single line: ONR-147 scheduled session started. "
                "Then end this session: roof session kill self\n")
    cmd = [sys.executable, os.path.join(REPO, "skills", "schedule-session", "schedule.py"), "--at", at.strftime("%H:%M"),
           "--name", "CREW C4 scheduled check", "--brief-file", brief, "--folder", w, "--reviewer", "none", "--no-wake",
           "--issue", "ONR-147"]
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
    try:
        body = json.loads(r.stdout[:r.stdout.rfind("}") + 1])
    except ValueError:
        body = {}
    sid = body.get("session")
    if not record(case, r.returncode == 0 and bool(sid), "a session is scheduled for %s" % at.strftime("%H:%M"), {"message": body.get("message")}):
        return
    snap = live()
    record(case, snap is not None and rid(sid) not in snap, "it is not running before its time", {})
    started = wait_for(lambda: rid(sid) in (live() or {}), (at - dt.datetime.now()).total_seconds() + 120, every=5)
    record(case, bool(started), "One Roof started it by itself at its time", {})
    if started:
        said = wait_for(lambda: "ONR-147 scheduled session started" in capture(rid(sid), 200), 300, every=10)
        record(case, bool(said), "it ran its brief", {})
        gone = wait_for(lambda: exited(rid(sid)), 240, every=10)
        record(case, bool(gone), "it ended itself after its brief", {})


# ---------------------------------------------------------------- main

def main():
    global OUT
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--cases", default="C1,C2,C3,C4")
    ap.add_argument("--worktree", required=True)
    ap.add_argument("--worktree2", required=True)
    a = ap.parse_args()
    a.worktree, a.worktree2 = os.path.abspath(a.worktree), os.path.abspath(a.worktree2)   # requests need absolute folders
    OUT = os.path.abspath(a.out)
    os.makedirs(OUT, exist_ok=True)
    st = macrequests.app_status(SUPPORT)
    log("app: %s" % json.dumps(st))
    if not st.get("reading"):
        log("One Roof is not reading requests: stop")
        return 2
    fns = {"C1": lambda: crew_case("C1", "claude", a.worktree), "C2": lambda: crew_case("C2", "agy", a.worktree2),
           # Review R2 (Codex): a fresh folder per run, so an earlier run's file never passes.
           "C3": lambda: open_weight_case("C3", os.path.join(OUT, "c3-" + dt.datetime.now().strftime("%Y%m%d-%H%M%S"))), "C4": lambda: schedule_case("C4", a.worktree)}
    threads = []
    for c in a.cases.split(","):
        def run(c=c):
            try:
                fns[c]()
            except Exception as e:  # a crash is a FAIL with its reason
                record(c, False, "case crashed", {"error": repr(e)})
        th = threading.Thread(target=run)
        th.start()
        threads.append(th)
        time.sleep(20)
    for th in threads:
        th.join()
    passed = sum(c["pass"] for v in RESULTS.values() for c in v)
    total = sum(len(v) for v in RESULTS.values())
    log("DONE %d/%d checks passed" % (passed, total))
    return 0 if passed == total else 1


if __name__ == "__main__":
    sys.exit(main())
