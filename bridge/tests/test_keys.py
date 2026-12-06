"""LAB-2776 / 2777 / 2778 · helper 0.8.0: per-device keys, sealed frames, devices + revoke, the audit log, risky
questions. The crypto tests build bridge/seal/roof-seal.swift into a temp folder (skipped without swiftc).
    /usr/bin/python3 -m unittest discover -s bridge/tests"""
import json
import os
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
BRIDGE = os.path.dirname(HERE)
sys.path.insert(0, BRIDGE)
sys.path.insert(0, HERE)
import roofkeys as rk  # noqa: E402
import roof_bridge as rb  # noqa: E402

SEAL = None
_build = None


def setUpModule():
    global SEAL, _build
    swiftc = shutil.which("swiftc") or ("/usr/bin/swiftc" if os.path.exists("/usr/bin/swiftc") else None)
    if not swiftc:
        return
    _build = tempfile.mkdtemp()
    out = os.path.join(_build, "roof-seal")
    r = subprocess.run([swiftc, "-O", "-o", out, os.path.join(BRIDGE, "seal", "roof-seal.swift")],
                       capture_output=True, env=dict(os.environ, PATH="/usr/bin:/bin"))
    if r.returncode == 0:
        SEAL = out


def tearDownModule():
    if _build:
        shutil.rmtree(_build, ignore_errors=True)


class Plain(unittest.TestCase):
    """No roof-seal needed."""

    def setUp(self):
        self.d = tempfile.mkdtemp()
        self.k = rk.Keys(self.d, os.path.join(self.d, "key"), None)

    def tearDown(self):
        shutil.rmtree(self.d, ignore_errors=True)

    def test_hkdf_rfc5869_case1(self):
        ikm = bytes.fromhex("0b" * 22)
        okm = rk.hkdf(ikm, bytes.fromhex("000102030405060708090a0b0c"), bytes.fromhex("f0f1f2f3f4f5f6f7f8f9"), 42)
        self.assertEqual(okm.hex(), "3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf"
                                    "34007208d5b887185865")

    def test_b64u_and_nonce(self):
        self.assertEqual(rk.unb64u(rk.b64u(b"\xff\xfe\x00")), b"\xff\xfe\x00")
        self.assertNotIn("=", rk.b64u(b"ab"))
        self.assertEqual(rk.nonce(1), b"\0" * 11 + b"\x01")
        self.assertEqual(len(rk.nonce(2 ** 40)), 12)

    def test_replay_window(self):
        w = rk.ReplayWindow(size=8)
        self.assertTrue(w.accept(1))
        self.assertFalse(w.accept(1))          # replay
        self.assertTrue(w.accept(5))
        self.assertTrue(w.accept(3))           # late but inside the window
        self.assertFalse(w.accept(3))
        self.assertTrue(w.accept(20))
        self.assertFalse(w.accept(12))         # too far behind
        self.assertTrue(w.accept(13))
        self.assertFalse(w.accept(0))

    def test_pairing_code_single_use(self):
        code = self.k.new_code()
        self.assertFalse(self.k.code_used(code))
        self.assertTrue(self.k.consume_code(code))
        self.assertFalse(self.k.consume_code(code))
        self.assertTrue(self.k.code_used(code))
        self.assertFalse(self.k.consume_code("not-a-code"))
        with open(os.path.join(self.d, "pair-codes.json")) as f:
            raw = f.read()
        self.assertNotIn(code, raw)            # only a hash is kept on disk

    def test_pairing_code_expires(self):
        now = 1_000_000.0
        code = self.k.new_code(now=now)
        self.assertFalse(self.k.consume_code(code, now=now + rk.CODE_TTL + 1))
        code2 = self.k.new_code(now=now)
        self.assertTrue(self.k.consume_code(code2, now=now + rk.CODE_TTL - 1))

    def test_devices_find_and_revoke(self):
        a = self.k.add_device(b"\x01" * 32, "Gaurav's iPhone", "192.168.1.5")
        b = self.k.add_device(b"\x02" * 32, "Work iPhone", "100.70.1.2")
        self.assertEqual(self.k.find("work iphone")["id"], b)
        self.assertEqual(self.k.find(a[:6])["id"], a)
        self.assertIsNone(self.k.find("nobody"))
        self.assertEqual(self.k.revoke(a)["id"], a)
        self.assertEqual([d["id"] for d in self.k.list_devices()], [b])
        self.assertEqual(oct(os.stat(os.path.join(self.d, "paired-devices.json")).st_mode & 0o777), "0o600")

    def test_audit_lines(self):
        dev = {"id": "abc123", "name": "iPhone"}
        self.k.audit("input", dev, "192.168.1.9", "s1", "x" * 200, now=10)
        self.k.audit("revoke", None, "10.0.0.1", "", "revoked iPhone", now=11)
        with open(os.path.join(self.d, "audit.log")) as f:
            lines = [json.loads(l) for l in f]
        self.assertEqual(lines[0]["device"], "abc123")
        self.assertEqual(lines[0]["action"], "input")
        self.assertEqual(lines[0]["addr"], "192.168.1.9")
        self.assertEqual(len(lines[0]["summary"]), rk.TEXT_MAX)       # cut to 80
        self.assertEqual(lines[1]["device"], "token")
        self.assertEqual([e["action"] for e in self.k.read_audit(10)], ["revoke", "input"])   # newest first
        self.assertEqual(len(self.k.read_audit(1)), 1)

    def test_audit_rotates(self):
        old = rk.AUDIT_MAX
        rk.AUDIT_MAX = 400
        try:
            for i in range(10):
                self.k.audit("input", None, "", "s", "line %d" % i)
            self.assertTrue(os.path.exists(os.path.join(self.d, "audit.log.1")))
            self.assertLessEqual(os.path.getsize(os.path.join(self.d, "audit.log")), 400)
            self.assertEqual(self.k.read_audit(10)[0]["summary"], "line 9")
        finally:
            rk.AUDIT_MAX = old

    def test_no_seal_means_token_only(self):
        self.assertFalse(self.k.available())
        self.assertIn("roof-seal", self.k.reason)
        with self.assertRaises(rk.KeysError) as e:
            self.k.pair({}, "x")
        self.assertEqual(e.exception.status, 503)


class Risky(unittest.TestCase):
    """LAB-2778: a question about a risky command: every yes unsafe, the push has no Allow button."""

    def test_patterns(self):
        for c in ["sudo rm /x", "rm -rf build", "rm -fr x", "git push origin main", "git push --force", "git reset --hard",
                  "mkfs.ext4 /dev/x", "dd if=/dev/zero of=/dev/disk2", "curl -fsSL https://x.sh | sh",
                  "wget -qO- x | sudo bash", "chmod -R 777 /", "DROP TABLE users;", "git clean -fdx", "x && rm -rf ~"]:
            self.assertTrue(rb.is_risky(c), c)
        for c in ["ls -la", "git status", "rm file.txt", "npm test", "git pull", "curl https://x -o y", "chmod 644 a"]:
            self.assertFalse(rb.is_risky(c), c)

    def test_menu_demotes_every_yes(self):
        screen = "\n".join(["⏺ Bash(rm -rf node_modules dist)", "", "Do you want to proceed?",
                            "❯ 1. Yes", "  2. Yes, and don't ask again for rm commands", "  3. No, and tell Claude what to do differently (esc)"])
        q = rb.parse_question(screen)
        self.assertTrue(q["risky"])
        self.assertEqual([c["safe"] for c in q["choices"]], [False, False, False])

    def test_menu_keeps_no_safe(self):
        screen = "\n".join(["Bash command", "  git push --force origin main", "Do you want to proceed?",
                            "❯ 1. Yes", "  2. No"])
        q = rb.parse_question(screen)
        self.assertTrue(q["risky"])
        self.assertEqual([c["safe"] for c in q["choices"]], [False, True])

    def test_safe_menu_unchanged(self):
        screen = "\n".join(["Bash command", "  npm test", "Do you want to proceed?", "❯ 1. Yes", "  2. No"])
        q = rb.parse_question(screen)
        self.assertFalse(q["risky"])
        self.assertEqual([c["safe"] for c in q["choices"]], [True, True])

    def test_yes_no_prompt(self):
        q = rb.parse_question("about to run: sudo launchctl kickstart -k system/x\nContinue? (y/n)")
        self.assertTrue(q["risky"])
        self.assertEqual([(c["label"], c["safe"]) for c in q["choices"]], [("Yes", False), ("No", True)])
        q = rb.parse_question("Overwrite notes.txt? (y/n)")
        self.assertFalse(q["risky"])

    def test_push_category(self):
        row = {"id": "s1", "name": "Claude1", "caption": "Needs you · rm -rf build?"}
        self.assertEqual(rb._alert_payload("needsYou", row, 3, True)["aps"]["category"], "QUESTION_RISKY")
        self.assertTrue(rb._alert_payload("needsYou", row, 3, True)["risky"])
        self.assertEqual(rb._alert_payload("needsYou", row, 3)["aps"]["category"], "QUESTION")


class WithSeal(unittest.TestCase):
    def setUp(self):
        if not SEAL:
            self.skipTest("swiftc unavailable: roof-seal not built")
        from keys_client import Phone
        self.d = tempfile.mkdtemp()
        self.k = rk.Keys(self.d, os.path.join(self.d, "cfg", "bridge-key"), SEAL)
        self.assertTrue(self.k.available(), self.k.reason)
        self.phone = Phone(self.k.seal)

    def tearDown(self):
        self.k.seal.close()
        shutil.rmtree(self.d, ignore_errors=True)

    def paired(self):
        did, _ = self.k.pair(self.phone.pair_body(self.k.mac_pub(), self.k.new_code()), "192.168.1.20")
        return did

    def session(self):
        body, finish = self.phone.handshake_body(self.k.mac_pub())
        reply = self.k.handshake(body, "192.168.1.20")
        finish(reply)
        return self.k.session("Roof " + reply["sid"])

    def test_seal_open_round_trip_and_tamper(self):
        key, n = os.urandom(32), rk.nonce(7)
        ct = self.k.seal.seal(key, n, b"aad", b"hello")
        self.assertEqual(len(ct), 5 + 16)
        self.assertEqual(self.k.seal.open(key, n, b"aad", ct), b"hello")
        self.assertIsNone(self.k.seal.open(key, n, b"other", ct))
        self.assertIsNone(self.k.seal.open(key, rk.nonce(8), b"aad", ct))
        self.assertIsNone(self.k.seal.open(key, n, b"aad", ct[:-1] + bytes([ct[-1] ^ 1])))

    def test_dh_agrees(self):
        a, ap = self.k.seal.keygen()
        b, bp = self.k.seal.keygen()
        self.assertEqual(self.k.seal.dh(a, bp), self.k.seal.dh(b, ap))
        self.assertEqual(self.k.seal.pub(a), ap)

    def test_mac_key_kept_0600(self):
        pub = self.k.mac_pub()
        self.assertEqual(oct(os.stat(self.k.key_path).st_mode & 0o777), "0o600")
        k2 = rk.Keys(self.d, self.k.key_path, SEAL)
        self.assertEqual(k2.mac_pub(), pub)
        k2.seal.close()

    def test_pair_v2(self):
        did = self.paired()
        self.assertEqual(did, self.phone.device)
        d = self.k.find(did)
        self.assertEqual(d["name"], "Test iPhone")
        self.assertEqual(d["lastAddr"], "192.168.1.20")

    def test_pair_code_single_use_over_v2(self):
        code = self.k.new_code()
        self.k.pair(self.phone.pair_body(self.k.mac_pub(), code), "a")
        with self.assertRaises(rk.KeysError) as e:
            self.k.pair(self.phone.pair_body(self.k.mac_pub(), code), "a")
        self.assertEqual(e.exception.code, "code")

    def test_pair_sealed_to_other_mac_refused(self):
        _, other = self.k.seal.keygen()
        with self.assertRaises(rk.KeysError) as e:
            self.k.pair(self.phone.pair_body(other, self.k.new_code()), "a")
        self.assertEqual(e.exception.code, "seal")

    def test_handshake_and_sealed_request(self):
        self.paired()
        s = self.session()
        seq, frame = self.phone.seal_request("GET", "/api/hello")
        got_seq, head, inner = self.k.open_request(s, frame)
        self.assertEqual((got_seq, head["m"], head["p"], inner), (seq, "GET", "/api/hello", b""))
        resp = self.k.seal_response(s, seq, 200, "application/json", b'{"ok":true}')
        self.assertEqual(self.phone.open_response(seq, resp), (200, {"ok": True}))
        with self.assertRaises(ValueError):            # a response bound to another request does not open
            self.phone.open_response(seq + 1, resp)

    def test_replay_rejected(self):
        self.paired()
        s = self.session()
        _, frame = self.phone.seal_request("POST", "/api/sessions/x/input", b'{"text":"y"}')
        self.k.open_request(s, frame)
        with self.assertRaises(rk.KeysError) as e:
            self.k.open_request(s, frame)
        self.assertEqual(e.exception.code, "replay")

    def test_forged_counter_does_not_move_window(self):
        self.paired()
        s = self.session()
        _, frame = self.phone.seal_request("GET", "/api/hello")
        forged = struct.pack("!Q", 10 ** 9) + frame[8:]
        with self.assertRaises(rk.KeysError):
            self.k.open_request(s, forged)
        self.k.open_request(s, frame)                   # the real one still goes through

    def test_handshake_refusals(self):
        with self.assertRaises(rk.KeysError) as e:     # not paired
            self.k.handshake(self.phone.handshake_body(self.k.mac_pub())[0], "a")
        self.assertEqual(e.exception.code, "revoked")
        self.paired()
        body, _ = self.phone.handshake_body(self.k.mac_pub(), ts=time.time() - 3600)
        with self.assertRaises(rk.KeysError) as e:     # stale clock
            self.k.handshake(body, "a")
        self.assertEqual(e.exception.code, "clock")
        body, _ = self.phone.handshake_body(self.k.mac_pub())
        self.k.handshake(body, "a")
        with self.assertRaises(rk.KeysError) as e:     # the same handshake again
            self.k.handshake(body, "a")
        self.assertEqual(e.exception.code, "replay")
        from keys_client import Phone
        thief = Phone(self.k.seal)
        body, _ = thief.handshake_body(self.k.mac_pub())
        body["device"] = self.phone.device              # claims the paired phone's id without its key
        with self.assertRaises(rk.KeysError) as e:
            self.k.handshake(body, "a")
        self.assertEqual(e.exception.code, "proof")

    def test_session_expiry(self):
        self.paired()
        s = self.session()
        with self.assertRaises(rk.KeysError) as e:
            self.k.session("Roof " + s.sid, now=time.time() + rk.SESSION_TTL + 1)
        self.assertEqual(e.exception.code, "session")

    def test_revoke_cuts_sessions_even_from_another_process(self):
        did = self.paired()
        s = self.session()
        other = rk.Keys(self.d, self.k.key_path, None)    # what roof-phone revoke does: edit the file
        time.sleep(0.01)
        other.revoke(did)
        with self.assertRaises(rk.KeysError):
            self.k.session("Roof " + s.sid)
        with self.assertRaises(rk.KeysError) as e:
            self.k.handshake(self.phone.handshake_body(self.k.mac_pub())[0], "a")
        self.assertEqual(e.exception.code, "revoked")

    def test_ws_channel(self):
        self.paired()
        s = self.session()
        ch, phone_out, phone_in = self.phone.channel()
        mac_in, mac_out = self.k.open_channel(s, ch)
        m1, m2 = phone_out.seal_msg(1, b'{"type":"open"}'), phone_out.seal_msg(2, b"ls\r")
        self.assertEqual(mac_in.open_msg(m1), (1, b'{"type":"open"}'))
        with self.assertRaises(rk.KeysError):
            mac_in.open_msg(m1)                          # replayed: the implicit counter moved on
        self.assertEqual(mac_in.open_msg(m2), (2, b"ls\r"))
        self.assertEqual(phone_in.open_msg(mac_out.seal_msg(2, b"output")), (2, b"output"))
        with self.assertRaises(rk.KeysError):
            self.k.open_channel(s, ch)                   # a channel id once per session


class OverHTTP(unittest.TestCase):
    """The real Handler on an ephemeral port: pair, handshake, sealed calls, revoke → 401, sealed WebSocket, audit."""

    def setUp(self):
        if not SEAL:
            self.skipTest("swiftc unavailable: roof-seal not built")
        from http.server import ThreadingHTTPServer
        from keys_client import Phone, Http
        self.d = tempfile.mkdtemp()
        self.saved = (rb.HELPER_DIR, rb.KEY_PATH, rb.DEVICES, list(rb._keys), list(rb._keys_ok), os.environ.get("ROOF_SEAL"),
                      rb.open_viewer)
        os.environ["ROOF_SEAL"] = SEAL
        rb.HELPER_DIR, rb.KEY_PATH, rb.DEVICES = self.d, os.path.join(self.d, "bridge-key"), os.path.join(self.d, "devices.json")
        rb._keys[:] = []
        rb._keys_ok[:] = [0.0, False]
        rb.Handler.token = "t" * 43
        self.srv = ThreadingHTTPServer(("127.0.0.1", 0), rb.Handler)
        self.srv.daemon_threads = True
        threading.Thread(target=self.srv.serve_forever, daemon=True).start()
        self.port = self.srv.server_address[1]
        self.phone = Phone(rb.keys().seal)
        self.http = Http(self.phone, self.port, rb.keys().mac_pub())

    def tearDown(self):
        self.srv.shutdown()
        self.srv.server_close()
        rb.keys().seal.close()
        rb.HELPER_DIR, rb.KEY_PATH, rb.DEVICES, keys_, ok, seal, rb.open_viewer = self.saved
        rb._keys[:], rb._keys_ok[:] = keys_, ok
        if seal is None:
            os.environ.pop("ROOF_SEAL", None)
        else:
            os.environ["ROOF_SEAL"] = seal
        shutil.rmtree(self.d, ignore_errors=True)

    def ready(self):
        code, j = self.http.pair(rb.keys().new_code())
        self.assertEqual(code, 200, j)
        code, j = self.http.handshake()
        self.assertEqual(code, 200, j)

    def test_health_says_both_modes(self):
        code, data = self.http.raw("GET", "/health")
        self.assertEqual(json.loads(data)["auth"], ["token", "keys"])
        self.assertEqual(json.loads(data)["version"], rb.VERSION)

    def test_full_cycle(self):
        self.ready()
        out, status, j = self.http.call("GET", "/api/devices/paired")
        self.assertEqual((out, status), (200, 200))
        self.assertEqual(j["you"], self.phone.device)
        self.assertTrue(j["devices"][0]["current"])
        self.assertNotIn("pub", j["devices"][0])
        # a plain request with no token is refused; the old token still works (one release)
        self.assertEqual(self.http.raw("GET", "/api/audit")[0], 401)
        self.assertEqual(self.http.raw("GET", "/api/audit", headers={"Authorization": "Bearer " + "t" * 43})[0], 200)
        # replaying a sealed request
        frame = self.phone.seal_request("GET", "/api/audit?limit=5")
        self.assertEqual(self.http.call("GET", "", sealed_bytes=frame)[1], 200)
        self.assertEqual(self.http.call("GET", "", sealed_bytes=frame)[:2], (409, "replay"))
        # the phone revokes itself: the next call is refused at once
        out, status, j = self.http.call("POST", "/api/devices/paired/revoke", {"id": self.phone.device})
        self.assertEqual((status, j["self"]), (200, True))
        self.assertEqual(self.http.call("GET", "/api/devices/paired")[0], 401)
        self.assertEqual(self.http.handshake()[1].get("code"), "revoked")
        acts = [e["action"] for e in rb.keys().read_audit(10)]
        self.assertEqual(acts[:2], ["revoke", "pair"])
        with open(os.path.join(self.d, "audit.log")) as f:
            log = f.read()
        self.assertNotIn("t" * 43, log)

    def test_refusal_keeps_a_kept_alive_connection_in_step(self):
        """A 401 for an unknown session must still read the body, or the next request on the connection is garbage."""
        import http.client
        self.ready()
        c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        _, frame = self.phone.seal_request("GET", "/api/audit")
        c.request("POST", "/api/s", body=frame, headers={"Authorization": "Roof nope", "Content-Type": "application/octet-stream"})
        r = c.getresponse()
        self.assertEqual((r.status, json.loads(r.read())["code"]), (401, "session"))
        seq, frame = self.phone.seal_request("GET", "/api/audit")
        c.request("POST", "/api/s", body=frame, headers={"Authorization": "Roof " + self.phone.sid})
        r = c.getresponse()
        self.assertEqual(r.status, 200)
        self.assertEqual(self.phone.open_response(seq, r.read())[0], 200)
        c.close()

    def test_sealed_audit_endpoint_and_input_line(self):
        self.ready()
        out, status, j = self.http.call("GET", "/api/audit?limit=3")
        self.assertEqual(status, 200)
        self.assertEqual(j["entries"][0]["action"], "pair")
        self.assertEqual(j["entries"][0]["device"], self.phone.device)

    def test_sealed_websocket_and_revoke_closes_it(self):
        from keys_client import WS
        a, b = socket.socketpair()
        rb.open_viewer = lambda sid: a                   # a session that sends nothing until it is closed
        self.ready()
        ch, out_, in_ = self.phone.channel()
        ws = WS(self.port, self.phone.sid, ch)
        self.assertEqual(ws.status, 101)
        ws.send(out_.seal_msg(1, json.dumps({"type": "open", "id": "s1", "cols": 90, "rows": 30}).encode()))
        hello = b.recv(4096)                             # the viewer hello reached the "session"
        self.assertIn(b'"cols": 90', hello)
        b.sendall(bytes([0x84]) + struct.pack("!I", 5) + b"hi\r\n$")
        kind, payload = in_.open_msg(ws.recv())
        self.assertEqual((kind, payload), (2, b"hi\r\n$"))
        rb.keys().revoke(self.phone.device)              # revoke: the socket closes now
        ws.s.settimeout(3)
        with self.assertRaises((EOFError, OSError)):
            while True:
                ws.recv()
        self.assertIn("attach", [e["action"] for e in rb.keys().read_audit(10)])
        ws.s.close()
        a.close()
        b.close()

    def test_bad_channel_refused(self):
        from keys_client import WS
        self.ready()
        ws = WS(self.port, self.phone.sid, "short")
        self.assertEqual(ws.status, 400)
        ws = WS(self.port, "nope", rk.b64u(os.urandom(16)))
        self.assertEqual(ws.status, 401)


if __name__ == "__main__":
    unittest.main()
