"""roof-bridge 0.5.0 unit tests (no network, no roofd): python3 -m unittest discover -s bridge/tests"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import roof_bridge as rb  # noqa: E402

FIX = os.path.join(HERE, "fixtures")


def fixture(name):
    with open(os.path.join(FIX, name)) as f:
        return f.read()


def der_int(v):
    b = v.to_bytes((v.bit_length() + 7) // 8 or 1, "big")
    if b[0] & 0x80:
        b = b"\0" + b
    return b"\x02" + bytes([len(b)]) + b


def raw_to_der(raw):
    body = der_int(int.from_bytes(raw[:32], "big")) + der_int(int.from_bytes(raw[32:], "big"))
    return b"\x30" + bytes([len(body)]) + body


class DerToRaw(unittest.TestCase):
    def test_high_bit_and_short_integers(self):
        r = (0xFF << 248) | 5          # high bit set: DER adds a 0x00 pad
        s = 0x1234                     # short: raw left-pads to 32 bytes
        raw = rb.der_to_raw(raw_to_der(r.to_bytes(32, "big") + s.to_bytes(32, "big")))
        self.assertEqual(len(raw), 64)
        self.assertEqual(int.from_bytes(raw[:32], "big"), r)
        self.assertEqual(int.from_bytes(raw[32:], "big"), s)

    def test_rejects_garbage(self):
        with self.assertRaises(ValueError):
            rb.der_to_raw(b"\x31\x00")

    @unittest.skipUnless(os.path.exists("/usr/bin/openssl"), "needs openssl")
    def test_jwt_signature_verifies(self):
        d = tempfile.mkdtemp()
        try:
            key, pub = os.path.join(d, "k.p8"), os.path.join(d, "k.pub")
            subprocess.run(["/usr/bin/openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", key + ".ec"],
                           check=True, capture_output=True)
            subprocess.run(["/usr/bin/openssl", "pkcs8", "-topk8", "-nocrypt", "-in", key + ".ec", "-out", key],
                           check=True, capture_output=True)
            subprocess.run(["/usr/bin/openssl", "ec", "-in", key, "-pubout", "-out", pub], check=True, capture_output=True)
            rb._jwt_cache[:] = [0.0, "", ""]
            jwt = rb.apns_jwt({"APNS_KEY_ID": "ABC123DEFG", "APNS_TEAM_ID": "NP93NS36XB", "APNS_KEY_PATH": key})
            head, claims, sig = jwt.split(".")
            pad = lambda s: s + "=" * (-len(s) % 4)
            self.assertEqual(json.loads(rb.base64.urlsafe_b64decode(pad(head))), {"alg": "ES256", "kid": "ABC123DEFG"})
            raw = rb.base64.urlsafe_b64decode(pad(sig))
            self.assertEqual(len(raw), 64)
            with open(os.path.join(d, "sig"), "wb") as f:
                f.write(raw_to_der(raw))
            v = subprocess.run(["/usr/bin/openssl", "dgst", "-sha256", "-verify", pub, "-signature", os.path.join(d, "sig")],
                               input=("%s.%s" % (head, claims)).encode(), capture_output=True)
            self.assertIn(b"Verified OK", v.stdout)
            self.assertEqual(rb.apns_jwt({"APNS_KEY_ID": "ABC123DEFG", "APNS_TEAM_ID": "x", "APNS_KEY_PATH": key}), jwt)  # cached
        finally:
            rb._jwt_cache[:] = [0.0, "", ""]
            shutil.rmtree(d)


def row(sid, status="idle", needs=False, live=True, shell=False, name=None):
    return {"id": sid, "name": name or sid, "status": status, "needsYou": needs, "live": live, "isShell": shell,
            "seat": "Claude1", "caption": "Needs you · Run tests?" if needs else "working on it"}


class Transitions(unittest.TestCase):
    def test_first_scan_is_silent(self):
        state, ev = rb.transitions(None, [row("a", needs=True), row("b", "working")])
        self.assertEqual(ev, [])
        self.assertEqual(state["a"][0], "needsYou")

    def test_needs_you_and_finished_once(self):
        s, _ = rb.transitions(None, [row("a", "working"), row("b", "working"), row("t", "working", shell=True)])
        s, ev = rb.transitions(s, [row("a", "blocked", needs=True), row("b", "idle"), row("t", "idle", shell=True)])
        self.assertEqual(sorted((k, r["id"]) for k, r in ev), [("finished", "b"), ("needsYou", "a")])
        s, ev = rb.transitions(s, [row("a", "blocked", needs=True), row("b", "idle")])
        self.assertEqual(ev, [])   # no repeat while nothing changes

    def test_exit_counts_as_finished_new_rows_do_not_alert(self):
        s, _ = rb.transitions(None, [row("a", "working")])
        s, ev = rb.transitions(s, [row("a", "exited", live=False), row("new", needs=True)])
        self.assertEqual([(k, r["id"]) for k, r in ev], [("finished", "a")])

    def test_alert_payload(self):
        p = rb._alert_payload("needsYou", row("roof-1", needs=True, name="Fix bug"), 3)
        self.assertEqual(p["aps"]["alert"]["title"], "Fix bug needs you")
        self.assertEqual(p["aps"]["alert"]["body"], "Run tests?")
        self.assertEqual((p["aps"]["category"], p["aps"]["thread-id"], p["sid"], p["choices"]), ("QUESTION", "roof-1", "roof-1", 3))
        self.assertEqual(rb._alert_payload("finished", row("roof-1", name="X"))["aps"]["alert"]["title"], "X finished")

    def test_live_activity(self):
        st, ev, c = rb.live_activity_step(None, [row("a", "working")], 0)
        self.assertIsNone(ev)   # seed
        st, ev, c = rb.live_activity_step(st, [row("a", "blocked", needs=True)], 2)
        self.assertEqual((ev, c["needs"], c["working"], c["top"][0]["id"]), ("update", 1, 0, "a"))
        st, ev, c = rb.live_activity_step(st, [row("a", "idle")], 4)
        self.assertEqual(ev, "update")
        st, ev, _ = rb.live_activity_step(st, [row("a", "idle")], 30)
        self.assertIsNone(ev)
        st, ev, _ = rb.live_activity_step(st, [row("a", "idle")], 65)
        self.assertEqual(ev, "end")
        st, ev, _ = rb.live_activity_step(st, [row("a", "idle")], 70)
        self.assertIsNone(ev)   # ended once


class Questions(unittest.TestCase):
    def q(self, name):
        return rb.parse_question(fixture(name))

    def test_claude_permission(self):
        q = self.q("claude_permission.txt")
        self.assertEqual(q["text"], "Do you want to proceed?")
        self.assertEqual([(c["text"], c["safe"]) for c in q["choices"]], [("1", True), ("2", False), ("3", True)])

    def test_claude_ask_user_question(self):
        q = self.q("claude_ask_user_question.txt")
        self.assertTrue(q["text"].startswith("What is Monday"))
        self.assertEqual(q["choices"][0]["label"], "Agent Air demo-ready")
        self.assertTrue(q["choices"][4].get("freeText"))
        self.assertFalse(any(c["safe"] for c in q["choices"]))

    def test_codex_shortcuts(self):
        q = self.q("codex_approval.txt")
        self.assertEqual(q["text"], "Would you like to run the following command?")
        self.assertEqual([(c["label"], c["text"], c.get("key"), c["safe"]) for c in q["choices"]],
                         [("Yes, proceed", "y", None, True),
                          ("Yes, and don't ask again for commands that start with `git -C labs/oneroof push`", "p", None, False),
                          ("No, and tell Codex what to do differently", "", "esc", False)])

    def test_kimi_confirms_with_enter(self):
        q = self.q("kimi_approval.txt")
        self.assertEqual(q["text"], "Run this command?")
        self.assertEqual([(c["text"], c.get("key"), c["safe"]) for c in q["choices"]],
                         [("1", "enter", False), ("2", "enter", False), ("3", "enter", True), ("4", "enter", False)])
        self.assertTrue(q["risky"])   # LAB-2778: the command above is rm -rf, so "Approve once" needs the app (Face ID)

    def test_antigravity(self):
        q = self.q("agy_file_access.txt")
        self.assertEqual([c["label"] for c in q["choices"]], ["Yes, allow access", "No, deny access"])
        self.assertTrue(all(c["safe"] for c in q["choices"]))

    def test_generic_yn(self):
        q = self.q("generic_yn.txt")
        self.assertEqual(q["text"], "Proceed with the upgrade?")
        self.assertEqual([(c["text"], c["key"]) for c in q["choices"]], [("y", "enter"), ("n", "enter")])

    def test_no_question_and_numbered_prose(self):
        self.assertEqual(self.q("codex_idle_no_question.txt"), {"text": "", "choices": []})
        prose = "Here is the plan:\n1. Build the bridge\n2. Test it\n3. Ship it\n\n> \n"
        self.assertEqual(rb.parse_question(prose)["choices"], [])

    def test_choice_safe(self):
        for label, safe in [("Yes", True), ("No", True), ("Approve once", True), ("Yes, proceed", True),
                            ("Yes, and don't ask again for this command", False), ("Always allow", False),
                            ("Approve for this session", False), ("Drop it (Recommended)", False)]:
            self.assertEqual(rb.choice_safe(label), safe, label)


class Timelines(unittest.TestCase):
    def test_claude(self):
        v = rb.parse_transcript(os.path.join(FIX, "claude_small.jsonl"), "claude").view()
        self.assertEqual((v["turns"], v["steps"]), (2, 7))
        self.assertEqual([m["kind"] for m in v["milestones"]], ["prompt", "plan", "commit", "compact", "prompt"])
        m0 = v["milestones"][0]
        self.assertEqual(m0["title"], "Add a chat box to every page")
        self.assertEqual([(s["id"], s["kind"], s["title"], s["ok"]) for s in m0["steps"]],
                         [("m0s0", "read", "page-chat.ts", True), ("m0s1", "edit", "page-chat.ts", True),
                          ("m0s2", "test", "python3 -m pytest tests -q", False)])
        self.assertEqual(v["milestones"][2]["title"], "ABC-1 · [x] page chat")
        self.assertEqual(v["milestones"][4]["steps"][0]["ok"], None)   # no result yet
        self.assertEqual(v["last"], "m4s0")

    def test_codex(self):
        v = rb.parse_transcript(os.path.join(FIX, "codex_small.jsonl"), "codex").view()
        self.assertEqual((v["turns"], v["steps"]), (2, 6))
        self.assertEqual([m["kind"] for m in v["milestones"]], ["prompt", "commit", "compact", "prompt"])
        self.assertEqual([(s["kind"], s["ok"]) for s in v["milestones"][0]["steps"]],
                         [("reply", True), ("command", True), ("test", False)])

    def test_codex_legacy(self):
        v = rb.parse_transcript(os.path.join(FIX, "codex_legacy_small.jsonl"), "codex").view()
        self.assertEqual([(s["kind"], s["title"], s["ok"]) for s in v["milestones"][0]["steps"]],
                         [("command", "cat handoff.txt; echo ===", True), ("reply", "Here is where we are.", True),
                          ("command", "ls", False), ("edit", "b.py", True)])

    def test_since_and_incremental(self):
        src = os.path.join(FIX, "claude_small.jsonl")
        with open(src, "rb") as f:
            lines = f.readlines()
        d = tempfile.mkdtemp()
        try:
            p = os.path.join(d, "t.jsonl")
            with open(p, "wb") as f:
                f.writelines(lines[:10])
                f.write(lines[10][:20])   # a half-written line waits
            tl = rb.timeline_for(p, "claude")
            first = tl.view()
            self.assertEqual(first["last"], "m0s2")
            self.assertIsNone(first["milestones"][0]["steps"][2]["ok"])
            with open(p, "ab") as f:
                f.write(lines[10][20:])
                f.writelines(lines[11:])
            tl2 = rb.timeline_for(p, "claude")
            self.assertIs(tl2, tl)   # same parse, grown from the offset
            full = rb.parse_transcript(src, "claude").view()
            self.assertEqual(json.dumps(tl2.view()["milestones"]), json.dumps(full["milestones"]))
            since = tl2.view(since="m0s2")
            self.assertEqual(since["since"], "m0s2")
            self.assertTrue(since["milestones"][0]["partial"])
            self.assertEqual([m["id"] for m in since["milestones"]], ["m0", "m1", "m2", "m3", "m4"])
            self.assertEqual(since["milestones"][0]["steps"], [])
            self.assertEqual(rb.timeline_since(full["milestones"], "m4s0")[0]["steps"][0]["id"], "m4s0")  # still pending
            # a milestone seen before its steps: all of its steps come with the next poll (review fix)
            m4 = rb.timeline_since(full["milestones"], "m4")
            self.assertEqual([m["id"] for m in m4], ["m4"])
            self.assertEqual(len(m4[0]["steps"]), len(full["milestones"][4]["steps"]))
        finally:
            rb._tl_cache.clear()
            shutil.rmtree(d)

    def test_step_detail(self):
        src = os.path.join(FIX, "claude_small.jsonl")
        orig = rb.find_transcript
        rb.find_transcript = lambda sid: ("claude", src, None)
        try:
            e = rb.step_detail("roof-x", "m0s1")
            self.assertEqual((e["kind"], e["title"]), ("edit", "page-chat.ts"))
            self.assertIn("-export const x = 1", e["text"])
            self.assertIn("+export const x = 2", e["text"])
            self.assertIn("File updated", e["text"])
            t = rb.step_detail("roof-x", "m0s2")
            self.assertIn("$ python3 -m pytest tests -q", t["text"])
            self.assertIn("result (error)", t["text"])
            self.assertIn("Add a chat box", rb.step_detail("roof-x", "m0")["text"])
            with self.assertRaises(KeyError):
                rb.step_detail("roof-x", "m9s9")
        finally:
            rb.find_transcript = orig
            rb._tl_cache.clear()


class Changes(unittest.TestCase):
    def test_safe_rel(self):
        d = tempfile.mkdtemp()
        try:
            os.makedirs(os.path.join(d, "src"))
            os.symlink("/etc", os.path.join(d, "out"))
            self.assertEqual(rb.safe_rel(d, "src/a.py"), os.path.join(os.path.realpath(d), "src/a.py"))
            for bad in ("../x", "src/../../x", "/etc/passwd", "~/x", "out/hosts", "", ".", "a\0b"):
                self.assertIsNone(rb.safe_rel(d, bad), bad)
        finally:
            shutil.rmtree(d)

    def test_porcelain_and_numstat(self):
        st = rb.parse_porcelain_z(" M a.py\0R  new.py\0old.py\0?? notes.txt\0")
        self.assertEqual(st, [(" M", "a.py"), ("R ", "new.py"), ("??", "notes.txt")])
        ns = rb.parse_numstat_z("3\t1\ta.py\0-\t-\timg.png\0" "2\t0\t\0old.py\0new.py\0")
        self.assertEqual(ns, {"a.py": (3, 1), "img.png": (None, None), "new.py": (2, 0)})


class Preview(unittest.TestCase):
    KEY = "k" * 32

    def test_key_then_cookie(self):
        self.assertEqual(rb.preview_auth("/app?x=1&k=" + self.KEY, "", self.KEY), ("redirect", "/app?x=1"))
        self.assertEqual(rb.preview_auth("/?k=" + self.KEY, "", self.KEY), ("redirect", "/"))
        self.assertEqual(rb.preview_auth("/assets/a.js", "theme=dark; orpk=" + self.KEY, self.KEY), ("ok", None))

    def test_denied(self):
        self.assertEqual(rb.preview_auth("/?k=wrong", "", self.KEY)[0], "deny")
        self.assertEqual(rb.preview_auth("/", "", self.KEY)[0], "deny")
        self.assertEqual(rb.preview_auth("/", "orpk=nope", self.KEY)[0], "deny")

    def test_cookie_stripped_upstream(self):
        self.assertEqual(rb._strip_cookie("a=1; orpk=zz; b=2"), "a=1; b=2")
        self.assertEqual(rb._strip_cookie("a=1; orpk3000=zz"), "a=1")
        # two previews at once: each has its own cookie (review fix)
        self.assertEqual(rb.preview_auth("/", "orpk3001=other; orpk3000=" + self.KEY, self.KEY, "orpk3000"), ("ok", None))
        self.assertEqual(rb.preview_auth("/", "orpk3001=" + self.KEY, self.KEY, "orpk3000")[0], "deny")

    def test_lsof_parse(self):
        raw = "p100\ncnode\nn127.0.0.1:5173\nn[::1]:5173\np101\ncpython3\nn*:8000\nn192.168.1.5:9000\n"
        self.assertEqual(rb.parse_lsof_listen(raw), [{"port": 5173, "command": "node", "pid": 100},
                                                     {"port": 8000, "command": "python3", "pid": 101}])


class Attach(unittest.TestCase):
    def test_name(self):
        taken = {"phone-20261204-101500-1.png", "phone-20261204-101500-2.png"}
        self.assertEqual(rb.attach_name("20261204-101500", "png", taken.__contains__), "phone-20261204-101500-3.png")
        self.assertEqual(rb.attach_name("20261204-101500", "jpg", taken.__contains__), "phone-20261204-101500-1.jpg")
        self.assertEqual(rb.attach_name("20261204-101500", "heic", taken.__contains__), "phone-20261204-101500-3.heic")
        self.assertEqual(rb.ATTACH_EXT["image/jpeg"], "jpg")

    def test_typed(self):
        self.assertEqual(rb.attach_typed("/Users/o/Library/Caches/OneRoof/pastes/p.png"),
                         "/Users/o/Library/Caches/OneRoof/pastes/p.png ")
        self.assertEqual(rb.attach_typed("/Users/o/Library/Application Support/p.png"),
                         "'/Users/o/Library/Application Support/p.png' ")


class Devices(unittest.TestCase):
    def test_store_and_remove(self):
        d = tempfile.mkdtemp()
        orig = rb.DEVICES
        rb.DEVICES = os.path.join(d, "bridge", "devices.json")
        try:
            tok = "ab" * 32
            self.assertEqual(rb.add_device({"token": tok, "env": "production", "kinds": {"finished": False}}), 1)
            self.assertEqual(oct(os.stat(rb.DEVICES).st_mode & 0o777), "0o600")
            dv = rb.load_devices()[tok]
            self.assertEqual((dv["env"], dv["kinds"]), ("production", {"needsYou": True, "finished": False, "file": True}))
            with self.assertRaises(ValueError):
                rb.add_device({"token": "not-hex"})
            self.assertTrue(rb.remove_device(tok))
            self.assertEqual(rb.load_devices(), {})
        finally:
            rb.DEVICES = orig
            shutil.rmtree(d)


class Watcher(unittest.TestCase):
    """watch_once and _deliver with board, config and curl stubbed: the whole push path without the network."""

    def setUp(self):
        self.d = tempfile.mkdtemp()
        self.saved = {k: getattr(rb, k) for k in ("DEVICES", "board", "apns_config", "question", "_run", "_jwt_cache")}
        rb.DEVICES = os.path.join(self.d, "devices.json")
        rb.apns_config = lambda: ({"APNS_KEY_ID": "K", "APNS_TEAM_ID": "T", "APNS_KEY_PATH": "/x",
                                   "APNS_TOPIC": "io.example.app"}, None)
        rb.question = lambda sid: {"text": "Run?", "choices": [{}, {}, {}]}
        rb._jwt_cache[:] = [1e18, "K", "JWT-SECRET"]   # a cached token: no openssl call
        self.tok, self.la = "ab" * 32, "cd" * 32
        rb.add_device({"token": self.tok, "env": "sandbox", "liveActivityToken": self.la, "kinds": {"finished": False}})

    def tearDown(self):
        for k, v in self.saved.items():
            setattr(rb, k, v)
        rb._jwt_cache[:] = [0.0, "", ""]
        shutil.rmtree(self.d)

    def test_alerts_respect_kinds_and_live_activity(self):
        boards = [[row("a", "working"), row("b", "working")],
                  [row("a", "blocked", needs=True), row("b", "idle")]]
        rb.board = lambda: boards.pop(0)
        st = {}
        conf, jobs = rb.watch_once(st, now=100)
        self.assertEqual(jobs, [])   # seeding scan
        conf, jobs = rb.watch_once(st, now=102)
        alerts = [j for j in jobs if j[2] == "alert"]
        self.assertEqual([(j[7], j[8]) for j in alerts], [("needsYou", "a")])   # "finished" is off for this device
        self.assertEqual(alerts[0][3]["choices"], 3)
        la = [j for j in jobs if j[2] == "liveactivity"]
        self.assertEqual(la[0][0], self.la)
        self.assertEqual(la[0][6], "io.example.app.push-type.liveactivity")
        self.assertEqual(la[0][3]["aps"]["content-state"]["needs"], 1)

    def test_deliver_uses_stdin_config_and_drops_dead_tokens(self):
        calls = []

        def fake_run(argv, cwd=None, timeout=5, data=None, env=None):
            calls.append((argv, data))
            return 0, b'{"reason":"BadDeviceToken"}400'
        rb._run = fake_run
        job = (self.tok, "sandbox", "alert", {"aps": {}}, "needsYou-a", 10, None, "needsYou", "a")
        rb._deliver(rb.apns_config()[0], [job])
        argv, cfg = calls[0]
        self.assertNotIn("JWT-SECRET", " ".join(argv))
        self.assertNotIn(self.tok, " ".join(argv))
        self.assertIn(b"authorization: bearer JWT-SECRET", cfg)
        self.assertIn(b"api.sandbox.push.apple.com/3/device/" + self.tok.encode(), cfg)
        self.assertIn(b"apns-collapse-id: needsYou-a", cfg)
        self.assertEqual(rb.load_devices(), {})   # BadDeviceToken: dropped

    def test_push_off_without_devices(self):
        rb.remove_device(self.tok)
        rb.board = lambda: self.fail("board read with nobody to tell")
        self.assertEqual(rb.watch_once({}, now=1)[1], [])


class PhoneSeats(unittest.TestCase):
    def test_workstream_keeps_04_format(self):
        d = tempfile.mkdtemp()
        orig = rb.PHONE_SEATS
        rb.PHONE_SEATS = os.path.join(d, "phone-seats.json")
        try:
            rb._remember_phone_seat("phone-1", "Claude2", "LAB-X")
            m = rb._phone_seats()
            self.assertEqual(m["phone-1"], "Claude2")   # a 0.4.0 bridge reads this as before
            self.assertEqual(m["ws:phone-1"], "LAB-X")
        finally:
            rb.PHONE_SEATS = orig
            shutil.rmtree(d)



class ReviewFixes(unittest.TestCase):
    def test_dead_live_activity_token_is_removed(self):
        d = tempfile.mkdtemp()
        old = rb.DEVICES
        try:
            rb.DEVICES = os.path.join(d, "devices.json")
            dev, la = "ab" * 32, "cd" * 40
            rb.add_device({"token": dev, "env": "sandbox", "liveActivityToken": la})
            self.assertTrue(rb.remove_device(la, live_activity_only=True))
            self.assertFalse(rb.load_devices()[dev].get("liveActivityToken"))
            self.assertIn(dev, rb.load_devices())
        finally:
            rb.DEVICES = old
            shutil.rmtree(d)

    def test_odd_transcript_line_does_not_wedge_the_map(self):
        d = tempfile.mkdtemp()
        try:
            p = os.path.join(d, "t.jsonl")
            good = {"type": "user", "timestamp": "2026-12-04T10:00:00Z", "message": {"role": "user", "content": "hello"}}
            with open(p, "w") as f:
                f.write(json.dumps(good) + "\n" + json.dumps({"type": "user", "message": "x", "origin": "x"}) + "\n")
                f.write(json.dumps(dict(good, message={"role": "user", "content": "second"})) + "\n")
            tl = rb.Timeline("claude")
            with open(p, "rb") as f:
                tl.read_from(f)
            with open(p, "rb") as f:
                tl.read_from(f)   # nothing new: no duplicates
            self.assertEqual([m["title"] for m in tl.milestones if m["kind"] == "prompt"], ["hello", "second"])
        finally:
            shutil.rmtree(d)

class RouteNames(unittest.TestCase):
    """ONR-232: route() calls module functions by name (projects() for GET /api/projects); a local of the same name
    shadows them for the whole function (UnboundLocalError, 0.23.0 to 0.24.0)."""

    def test_route_does_not_shadow_module_functions(self):
        local = set(rb.Handler.route.__code__.co_varnames)
        shadowed = sorted(n for n in local if callable(getattr(rb, n, None)) and not isinstance(getattr(rb, n), type))
        self.assertNotIn("projects", local)
        self.assertEqual(shadowed, [], "locals in route() hide module functions: %s" % shadowed)


if __name__ == "__main__":
    unittest.main()
