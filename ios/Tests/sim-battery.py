#!/usr/bin/env python3.11
"""ONR-52 · the simulator battery: the real iPhone app, in ONE simulator, against a throwaway session of every agent.

Owner 12-14, after the Antigravity flashing regression: "a full battery of comprehensive tests on the simulator for all
agents, and only then you certify and push". For each agent this script:
  1. starts a throwaway session with roofd (in ~/Projects, the agent's read-only/plan mode) and, for agents, asks it one
     tiny question (subscription seat, no tools) so there is a conversation to read;
  2. plays the Mac window: attaches with roofd at 169×72 and answers the terminal queries the way the Mac's terminal does
     (the kitty keyboard query, device attributes, cursor position), and presses a key (focus-in) every 12 s, which
     takes the size back to the Mac;
  3. watches the session's size from outside (a passive follow viewer that never takes it);
  4. runs UITests/SimBattery.swift test_1_live_session in the simulator (open, steady, swipes, flicks, sideways);
  5. judges: no size flapping (two size changes within 1.5 s), at most one take by the phone, the UI checks all PASS.
Then test_2 (the session list's review families) once. The user's own sessions are never opened or resized.

  python3.11 ios/Tests/sim-battery.py                 all agents on the iPhone simulator
  python3.11 ios/Tests/sim-battery.py agy claude      some agents
  DEVICE="iPad Pro 13-inch (M5)" python3.11 …         on the iPad simulator
  --no-build                                          reuse the last build-for-testing
Results: ios/build/sim-battery/<device>/summary.md (+ screenshots, per-agent result lines).
"""
import base64, json, os, pty, re, select, shutil, signal, struct, subprocess, sys, termios, threading, time, fcntl, uuid
import shlex
import urllib.parse as up

import websocket

HERE = os.path.dirname(os.path.abspath(__file__))
IOS = os.path.dirname(HERE)
REPO = os.path.dirname(IOS)
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "bridge"))
import roof_bridge as rb  # noqa: E402  (the helper's own roofd client and session environment)

ROOFD = "/Applications/One Roof.app/Contents/MacOS/roofd"
RENV = dict(os.environ, ROOFD_DIR=os.path.expanduser("~/Library/Application Support/One Roof/roofd"))
TOKEN = open(os.path.expanduser("~/.config/oneroof/bridge-token")).read().strip()
PORT = int(os.environ.get("ROOF_BRIDGE_PORT", "3972"))
DEVICE = os.environ.get("DEVICE", "iPhone 17 Pro")
GUARD = os.path.expanduser("~/Projects/_common/agent-guard/bin")
PROMPT = "Print the numbers 1 to 120, one per line, as plain text only. Do not use any tools or files."


def open_simulator_window(dev):
    """ONR-70: show the simulator on this Mac. Xcode 27 renamed Simulator to Device Hub (inside Xcode); `open -a
    Simulator` failed silently, so the 'visible' runs never showed a window. Fail loudly if neither opens."""
    dev_dir = subprocess.run(["xcode-select", "-p"], capture_output=True, text=True).stdout.strip()
    for app in (os.path.join(os.path.dirname(dev_dir), "Applications", "DeviceHub.app"),
                os.path.join(dev_dir, "Applications", "Simulator.app")):
        if os.path.isdir(app):
            subprocess.run(["open", app, "--args", "-CurrentDeviceUDID", dev], check=True)
            return app
    sys.exit("no Simulator / Device Hub app found in " + dev_dir)


def stop_recording(rec):
    if rec is not None and rec.poll() is None:
        rec.send_signal(signal.SIGINT)
        try:
            rec.wait(timeout=20)
        except subprocess.TimeoutExpired:
            rec.kill()


def needs_turns(agent, signin):
    """Review R3: follow-up turns (and the rail checks that need them) only for an agent whose conversation the phone
    reads (READABLE) and that is signed in; never for shell, Kimi or a session stuck at sign-in."""
    return agent in READABLE and not signin


def follow_up_prompt(k):
    """ONR-69 review R2: a follow-up whose answer is computed, so the echoed prompt can never count as the reply."""
    return f"What is 100 + {k + 2}? Reply with only the number, nothing else."


def follow_up_answered(screen_text, k):
    """True only when the agent's answer ({102 + k}) appears AFTER the echoed prompt and the agent is done."""
    prompt = follow_up_prompt(k)
    if prompt[:30] not in screen_text:
        return False
    tail = screen_text.split(prompt[:30])[-1]
    tail = tail.split("\n", 1)[1] if "\n" in tail else ""   # skip the rest of the prompt's own line
    if re.search(r"Generating|Thinking|Working|esc to interrupt", tail, re.I):
        return False
    # Review R4 #2: only an answer line that is just the number counts (after the agent's ⏺/•/> marks), never
    # "102 tokens used" or a number inside other text.
    want = str(102 + k)
    for line in tail.splitlines():
        if re.sub(r"^[\s⏺•●◆▸>│|*-]+|[\s.]+$", "", line) == want:
            return True
    return False


RAIL_CHECKS = ("a drag on the rail shows a turn preview", "a swipe 34 pt from the edge is a scroll, never a preview")


def rail_checks_passed(lines):
    """Review R4 #1: a readable --turns run must show BOTH rail checks as PASS lines (a stale test runner that only
    logs the old INFO skip, or one check missing, is not proof)."""
    return all(any(" PASS " in l and c in l for l in lines) for c in RAIL_CHECKS)

READABLE = {"claude", "codex", "agy"}   # Gemini is out of scope (owner 12-14: not used)   # the bridge reads their records (ONR-38)
AGENTS = {   # argv as One Roof starts them, in a mode that cannot change anything
    "claude": (["/opt/homebrew/bin/claude", "--permission-mode", "plan"], {"CLAUDE_CODE_NO_FLICKER": "1"}),
    "codex": ([f"{GUARD}/codex", "--sandbox", "read-only", "--ask-for-approval", "never"], {}),
    "agy": ([f"{GUARD}/agy"], {}),
    "kimi": ([f"{GUARD}/kimi"], {}),
    "shell": (["/bin/zsh", "-l"], {}),
}


def roofd(*a, timeout=20):
    return subprocess.run([ROOFD, *a], env=RENV, capture_output=True, text=True, timeout=timeout)


def screen(sid):
    return roofd("read", sid).stdout


def udid():
    out = subprocess.run(["xcrun", "simctl", "list", "devices", "available"], capture_output=True, text=True).stdout
    m = re.search(re.escape(DEVICE) + r" \(([0-9A-F-]{36})\)", out)
    if not m:
        sys.exit(f"no simulator named {DEVICE}")
    return m.group(1)


def pair_link():
    link = subprocess.run(["bash", os.path.join(REPO, "bridge/pair.sh"), "--link"], capture_output=True, text=True).stdout.strip()
    p = up.urlsplit(link)
    q = dict(up.parse_qsl(p.query))
    port = q["hosts"].split(",")[0].rsplit(":", 1)[1]
    q["hosts"] = "127.0.0.1:" + port + "," + q["hosts"]
    return "oneroof://pair?" + up.urlencode(q, quote_via=up.quote, safe="")


class MacStandIn(threading.Thread):
    """The Mac window: roofd attach in a 169×72 pty; answers terminal queries like the Mac's terminal; presses a key
    (focus-in, which the holder counts as a keypress) every `every` seconds."""

    def __init__(self, sid, every=12.0):
        super().__init__(daemon=True)
        self.sid, self.every, self.stop, self.answered, self.keys = sid, every, False, {}, 0
        self.key_times = []            # when each Mac key was pressed (time.time())

    def run(self):
        pid, fd = pty.fork()
        if pid == 0:
            os.execve(ROOFD, ["roofd", "attach", self.sid], RENV)
        fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 72, 169, 0, 0))
        last_key, tail = time.time(), b""
        try:
            while not self.stop:
                r, _, _ = select.select([fd], [], [], 0.1)
                if r:
                    try:
                        d = os.read(fd, 65536)
                    except OSError:
                        break
                    buf = tail + d
                    for q, a in ((b"\x1b[?u", b"\x1b[?0u"), (b"\x1b[c", b"\x1b[?62;22c"), (b"\x1b[6n", b"\x1b[1;1R")):
                        k = buf.count(q) - tail.count(q)
                        if k > 0:
                            os.write(fd, a * k)
                            self.answered[q] = self.answered.get(q, 0) + k
                    tail = buf[-8:]
                if time.time() - last_key > self.every:
                    os.write(fd, b"\x1b[I")
                    self.keys += 1
                    last_key = time.time()
                    self.key_times.append(last_key)
        finally:
            try:
                os.write(fd, b"")
                os.kill(pid, 15)
                os.waitpid(pid, 0)
            except Exception:
                pass


MAC_SIZE = (169, 72)


def judge_sizes(sizes, key_times, watch_ok=True, mac=MAC_SIZE, within=1.5):
    """ONR-70 (owner 12-15: "the Mac scrolls right after I open it on the phone"): opening a session on the phone only
    watches, so the session keeps the Mac's size the whole time; any other size is the phone moving the Mac."""
    if not watch_ok:
        return "the size watch was not connected for the whole test (nothing observed)"
    if not sizes:
        return "no size seen (the watch never heard one)"
    mac = tuple(mac)
    off = [(t, tuple(x)) for t, x in sizes if tuple(x) != mac]
    if off:
        return f"the phone changed the Mac's size by only opening ({len(off)} time(s), first {off[0][1]} at {off[0][0]})"
    return None


def judge_takeover(sizes, key_times, watch_ok=True, mac=MAC_SIZE, within=1.5):
    """ONR-52 review: the size verdict for one agent, or the reason it fails. `sizes`: the passive watch's
    [(time, (cols, rows))]; `key_times`: when the Mac stand-in pressed a key (same clock). Passes only an observed,
    stable takeover: a healthy watch saw the phone take the size (sizes that are not the Mac's: its own, then with its
    rail), a Mac key came AFTER that, the size returned to the Mac's after that key, and it stayed the Mac's to the
    end (the 14 Dec regression retook it 0.2 s after every Mac key)."""
    if not watch_ok:
        return "the size watch was not connected for the whole test (nothing observed)"
    if not sizes:
        return "no size seen (the watch never heard one)"
    mac = tuple(mac)
    s = [(t, tuple(x)) for t, x in sizes]
    flaps = sum(1 for a, b, c in zip(s, s[1:], s[2:]) if c[1] == a[1] and c[0] - a[0] < within)
    if flaps:
        return f"{flaps} size flap(s): the screens fought over the size"
    took = next((i for i, (_, x) in enumerate(s) if x != mac), None)
    if took is None:
        return "the phone never took the size (nothing was tested)"
    key = next((k for k in sorted(key_times) if k > s[took][0]), None)
    if key is None:
        return "no Mac keypress after the phone took the size (the hand-back was never tested)"
    back = next((i for i in range(took, len(s)) if s[i][1] == mac and s[i][0] >= key - 0.05), None)   # 50 ms clock slack
    if back is None:
        return f"the Mac pressed a key at {key} but did not get its size back (last {s[-1][1]})"
    again = [(t, x) for t, x in s[back:] if x != mac]
    if again:
        return f"the phone retook the size {len(again)} time(s) after the Mac took it back (first at {again[0][0]})"
    return None


def list_verdict(xcode_ok, lines):
    """ONR-52 review: the session-list family check. PASS only when the strip was found and all three checks passed
    (toggle, the review rows show under their primary, and back); no family on the Mac is INCOMPLETE, never PASS."""
    if any(" FAIL " in l or "WAIT-TIMEOUT" in l for l in lines) or (not xcode_ok and not any(" SKIP " in l for l in lines)):
        return "FAIL"
    if any(" SKIP " in l for l in lines):
        return "INCOMPLETE"
    return "PASS" if xcode_ok and sum(" PASS " in l for l in lines) >= 3 else "FAIL"


class SizeWatch(threading.Thread):
    """A passive follow viewer (never takes the size): logs every size the session has (time.time(), (cols, rows)),
    and the bytes it draws. `ok`: it connected and stayed connected until asked to stop (ONR-52 review: a watcher that
    died early saw nothing, and nothing must not pass)."""

    def __init__(self, sid):
        super().__init__(daemon=True)
        self.sid, self.stop, self.sizes, self.bytes = sid, False, [], []
        self.connected, self.broke = False, None

    @property
    def ok(self):
        return self.connected and self.broke is None

    def run(self):
        try:
            ws = websocket.create_connection(
                f"ws://127.0.0.1:{PORT}/api/sessions/{self.sid}/terminal?cols=53&rows=49&follow=1",
                header=[f"Authorization: Bearer {TOKEN}"], timeout=1)
        except Exception as e:
            self.broke = f"could not connect: {e}"
            return
        self.connected = True
        while not self.stop:
            try:
                op, d = ws.recv_data()
            except websocket.WebSocketTimeoutException:
                continue
            except Exception as e:
                self.broke = f"disconnected: {e}"
                break
            now = time.time()
            if op == websocket.ABNF.OPCODE_TEXT:
                j = json.loads(d)
                if j.get("type") == "size":
                    sz = (j["cols"], j["rows"])
                    if not self.sizes or self.sizes[-1][1] != sz:
                        self.sizes.append((now, sz))   # full precision: compared with key times
                elif j.get("type") in ("exit", "error"):
                    self.broke = f"session {j.get('type')}"
            else:
                self.bytes.append((now, len(d)))
        ws.close()

    def flaps(self, within=1.5):
        """A size that comes back to the one before within `within` s (A → B → A): two screens fighting over it.
        A → B → B' (the phone took it, then its rail appeared) is not a flap."""
        s = self.sizes
        return sum(1 for a, b, c in zip(s, s[1:], s[2:]) if c[1] == a[1] and c[0] - a[0] < within)


def helper_fds():
    pid = subprocess.run(["pgrep", "-f", f"roof_bridge.py --port {PORT}"], capture_output=True, text=True).stdout.split()
    if not pid:
        return -1
    return len(subprocess.run(["lsof", "-p", pid[0]], capture_output=True, text=True).stdout.splitlines())


LOG = os.path.expanduser("~/Library/Application Support/One Roof/bridge/bridge.log")


def helper_errors(sid):
    """The helper's 5xx answers for this session (a 500 is a bug; the phone shows it as nothing at all)."""
    try:
        return [l.strip() for l in open(LOG, errors="replace") if sid in l and re.search(r'" 5\d\d |^.* 500 (GET|POST)', l)]
    except OSError:
        return []


def build(dev):
    subprocess.run(["xcodegen", "generate"], cwd=IOS, check=True, capture_output=True)
    r = subprocess.run(["xcodebuild", "-project", "OneRoofPhone.xcodeproj", "-scheme", "OneRoofSimBattery",
                        "-destination", f"platform=iOS Simulator,id={dev}", "-derivedDataPath", "build/sb-dd",
                        "-clonedSourcePackagesDirPath", "build/spm", "build-for-testing"],
                       cwd=IOS, capture_output=True, text=True, env=dict(os.environ, PATH="/usr/bin:/bin:/usr/sbin:/sbin:" + os.environ["PATH"]))
    if r.returncode:
        print("\n".join(l for l in r.stdout.splitlines() if "error:" in l)[-4000:])
        sys.exit("BUILD FAILED")


def run_test(dev, test, env, log):
    tenv = dict(os.environ, **{"TEST_RUNNER_" + k: v for k, v in env.items()})
    r = subprocess.run(["xcodebuild", "-project", "OneRoofPhone.xcodeproj", "-scheme", "OneRoofSimBattery",
                        "-destination", f"platform=iOS Simulator,id={dev}", "-derivedDataPath", "build/sb-dd",
                        "-clonedSourcePackagesDirPath", "build/spm", "test-without-building",
                        f"-only-testing:OneRoofUITests/SimBattery/{test}",
                        "-test-timeouts-enabled", "YES", "-default-test-execution-time-allowance", "420"],
                       cwd=IOS, capture_output=True, text=True, env=tenv, timeout=600)
    open(log, "w").write(r.stdout + r.stderr)
    return r.returncode == 0


def start_session(agent):
    """As the phone's + does (roof_bridge.new_session): the daemon's create with the agent's kind, the login shell
    around the agent, and the question as the `opening` the holder types once the agent is ready."""
    argv, extra = AGENTS[agent]
    sid = f"roof-sb{agent[:4]}{uuid.uuid4().hex[:4]}"
    env = rb.session_env()
    env.update(extra)
    if agent != "shell":
        cmd = " ".join(shlex.quote(a) for a in argv)
        argv = ["/bin/zsh", "-l", "-i", "-c", "%s; exec /bin/zsh -l -i" % cmd]
    params = {"id": sid, "label": f"ONR-52 battery: {agent} (throwaway)", "cwd": os.path.expanduser("~/Projects"),
              "env": env, "argv": argv, "cols": 169, "rows": 72, "kind": agent}
    if agent != "shell":
        params["opening"] = PROMPT
    rb.ROOFD.call("create", params, timeout=15)
    return sid


def main():
    names = [a for a in sys.argv[1:] if not a.startswith("-") and not a.isdigit()] or list(AGENTS)
    # ONR-69: --turns N adds N short follow-up prompts so the rail has turns to preview; --visible opens the Simulator
    # window on this Mac and records the run to <out>/<agent>-run.mp4 (owner 12-15: "I want to see it").
    TURNS = int(sys.argv[sys.argv.index("--turns") + 1]) if "--turns" in sys.argv else 0
    VISIBLE = "--visible" in sys.argv
    RAIL = "--rail" in sys.argv   # ONR-71: the turn bar is off by default; --rail tests it on
    dev = udid()
    out = os.path.join(IOS, "build", "sim-battery", DEVICE.replace(" ", "-"))
    shutil.rmtree(out, ignore_errors=True)
    os.makedirs(out)
    swap = subprocess.run(["sysctl", "-n", "vm.swapusage"], capture_output=True, text=True).stdout.strip()
    print(f"device {DEVICE} ({dev}) · swap {swap}")
    booted = subprocess.run(["xcrun", "simctl", "list", "devices", "booted"], capture_output=True, text=True).stdout
    others = [l.strip() for l in booted.splitlines() if "Booted" in l and dev not in l]
    if others:
        sys.exit(f"another simulator is running (one at a time): {others}")
    if "--no-build" not in sys.argv:
        print("building …", flush=True)
        build(dev)
    link = pair_link()
    rows = []
    for agent in names:
        t0, fd0 = time.time(), helper_fds()
        rec = None
        sid = start_session(agent)
        print(f"── {agent}: {sid}", flush=True)
        try:
            time.sleep(10)
            scr = screen(sid)
            signin = re.search(r"Failed to sign in|Sign in with Google|to authenticate|Use Gemini API Key|Enter Gemini API Key|Paste your API key", scr)   # no conversation to read
            blocked = re.search(r"trust (this|the contents)|Do you trust|log ?in|sign in|WRONG ACCOUNT|API key", scr, re.I)
            if agent != "shell":
                for _ in range(45):           # the answer, so there is a conversation to read
                    time.sleep(2)
                    after = screen(sid).split(PROMPT[-20:])[-1]
                    if re.search(r"\b120\b", after) and not re.search(r"Generating|Thinking|Working|esc to interrupt", after, re.I):
                        break
            else:
                roofd("input", sid, "seq 1 200", "--submit")   # history for the shell to scroll
                time.sleep(2)
            turns_done = 0
            readable = needs_turns(agent, signin)   # review R3: only where the phone can read the conversation
            if readable:
                for k in range(TURNS):        # ONR-69: more turns on the rail (short answers, subscription seats)
                    ask = follow_up_prompt(k)
                    roofd("input", sid, ask, "--submit")
                    for _ in range(30):
                        time.sleep(2)
                        if follow_up_answered(screen(sid), k):
                            turns_done += 1
                            break
            open(os.path.join(out, f"{agent}-mac-screen-before.txt"), "w").write(screen(sid))
            mac, watch = MacStandIn(sid), SizeWatch(sid)
            mac.start(); watch.start()
            time.sleep(2)
            if VISIBLE:
                open_simulator_window(dev)
                rec = subprocess.Popen(["xcrun", "simctl", "io", dev, "recordVideo", "--force", os.path.join(out, f"{agent}-run.mp4")],
                                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            ok = run_test(dev, "test_1_live_session",
                          {"SB_PAIR": link, "SB_SID": sid, "SB_AGENT": agent, "SB_OUT": out, "SB_MAC_SIZE": "%dx%d" % MAC_SIZE,
                           "SB_READABLE": "1" if agent in READABLE and not signin else "0", "SB_TURNS": str(TURNS if readable else 0), "SB_RAIL": "1" if RAIL else "0"}, os.path.join(out, f"{agent}-xcodebuild.log"))
            time.sleep(1)
            stop_recording(rec)
            rec = None
            mac.stop = watch.stop = True
            mac.join(3); watch.join(3)
            lines = open(os.path.join(out, f"results-{agent}.txt")).read().splitlines() if os.path.exists(os.path.join(out, f"results-{agent}.txt")) else []
            fails = [l for l in lines if " FAIL " in l or "WAIT-TIMEOUT" in l]
            flaps = watch.flaps()
            kb = sum(n for _, n in watch.bytes) / 1024
            span = max(1, (watch.bytes[-1][0] - watch.bytes[0][0]) if watch.bytes else 1)
            size_why = judge_takeover(watch.sizes, mac.key_times, watch.ok)   # ONR-71: ONR-29 take on open restored
            size_ok = size_why is None
            errs = helper_errors(sid)
            fd1 = helper_fds()
            verdict = "PASS" if ok and not fails and size_ok and not errs and fd1 - fd0 < 30 else "FAIL"
            if verdict == "PASS" and RAIL and readable and TURNS and not rail_checks_passed(lines):
                verdict = "INCOMPLETE"   # review R4 #1: no proof both rail gestures were tested
            if verdict == "PASS" and readable and turns_done < TURNS:
                verdict = "INCOMPLETE"   # ONR-69 review R2: the rail checks need the turns that were asked for
            rows.append((agent, verdict, len([l for l in lines if " PASS " in l]), len(fails), flaps, len(watch.sizes), mac.keys,
                         len(errs), f"{fd0}→{fd1}",
                         f"{kb / span:.0f} KB/s", ("NOT SIGNED IN: reading not tested" if signin else "blocked: " + blocked.group(0) if blocked else
                                                   f"turns {turns_done}/{TURNS} answered" if TURNS else ""), int(time.time() - t0)))
            open(os.path.join(out, f"{agent}-sizes.json"), "w").write(json.dumps({"sizes": watch.sizes, "mac_keys": mac.keys, "key_times": mac.key_times,
                                                                                  "answered": {k.decode(errors='replace'): v for k, v in mac.answered.items()}}))
            print(f"   {verdict} · UI fails {len(fails)} · size changes {len(watch.sizes)} (flaps {flaps}) · mac keys {mac.keys} · {kb / span:.0f} KB/s", flush=True)
            if size_why:
                print("    size:", size_why, flush=True)
            for l in fails:
                print("   ", l[:300], flush=True)
            for l in errs[:5]:
                print("    helper:", l[:300], flush=True)
        finally:
            stop_recording(rec)   # ONR-69 review R2: never left running after a failure
            roofd("close", sid)
    ok2 = run_test(dev, "test_2_session_list_families", {"SB_PAIR": link, "SB_AGENT": "list", "SB_OUT": out}, os.path.join(out, "list-xcodebuild.log"))
    lst = open(os.path.join(out, "results-list.txt")).read() if os.path.exists(os.path.join(out, "results-list.txt")) else ""
    listed = list_verdict(ok2, lst.splitlines())
    with open(os.path.join(out, "summary.md"), "w") as f:
        f.write(f"# ONR-52 simulator battery · {DEVICE} · {time.strftime('%Y-%m-%d %H:%M')}\n\n")
        f.write("| agent | verdict | UI checks passed | UI fails | size flaps | size changes | Mac keypresses | helper 5xx | helper files | redraw | note | s |\n|---|---|---|---|---|---|---|---|---|---|---|---|\n")
        for r in rows:
            f.write("| " + " | ".join(str(x) for x in r) + " |\n")
        f.write(f"\nSession list families: {listed}\n\n```\n{lst}```\n")
    print(open(os.path.join(out, "summary.md")).read())
    subprocess.run(["xcrun", "simctl", "shutdown", dev], capture_output=True)
    sys.exit(0 if all(r[1] == "PASS" for r in rows) and listed == "PASS" else 1)   # INCOMPLETE is not a pass


if __name__ == "__main__":
    main()
