"""LAB-2807 · helper 0.9.0: the relay client (roofrelay.py) against an in-process fake relay, the stream layer, the
sealed push box, and alerts through the relay. The relayed traffic runs through the real Handler (keys mode)."""
import json
import os
import shutil
import socket
import struct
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
import roofrelay as rr  # noqa: E402
import roof_bridge as rb  # noqa: E402
import test_keys  # noqa: E402  (builds roof-seal once)
from fake_relay import FakeRelay  # noqa: E402


def setUpModule():
    test_keys.setUpModule()


def tearDownModule():
    test_keys.tearDownModule()


def wait_for(fn, timeout=5.0):
    end = time.time() + timeout
    while time.time() < end:
        if fn():
            return True
        time.sleep(0.02)
    return False


class RelayPhone:
    """The phone's side of the stream layer, in Python (the app does the same in RelayTransport.swift)."""

    def __init__(self, base, macid):
        self.ws = rr.WSConn.connect(base + "/v1/phone?mac=" + macid)
        self.ws.sock.settimeout(10)
        self.reasm = rr.Reassembler()
        self.rid = 0

    def send(self, message):
        for part in rr.chunks(message):
            self.ws.send(part)

    def next(self):
        while True:
            m = self.ws.recv()
            if m is None:
                raise EOFError
            msg = self.reasm.feed(m[1])
            if msg is not None:
                return msg

    def request(self, method, path, body=b"", headers=None):
        self.rid += 1
        rid = struct.pack("!I", self.rid)
        head = json.dumps({"m": method, "p": path, "h": headers or {}}).encode()
        self.send(bytes([rr.REQ]) + rid + head + b"\n" + body)
        msg = self.next()
        assert msg[0] == rr.RES and msg[1:5] == rid, msg[:8]
        h, _, out = msg[5:].partition(b"\n")
        return json.loads(h), out

    def close(self):
        self.ws.close()


class Settings(unittest.TestCase):
    def test_setting_forms(self):
        d = tempfile.mkdtemp()
        try:
            conf = os.path.join(d, "relay")
            self.assertEqual(rr.setting({}, conf), "wss://relay.zibajoon.com")
            self.assertIsNone(rr.setting({"ROOF_RELAY": "off"}, conf))
            self.assertEqual(rr.setting({"ROOF_RELAY": "relay.example.com"}, conf), "wss://relay.example.com")
            self.assertEqual(rr.setting({"ROOF_RELAY": "ws://127.0.0.1:9/x"}, conf), "ws://127.0.0.1:9")
            self.assertIsNone(rr.setting({"ROOF_RELAY": "http://x"}, conf))
            with open(conf, "w") as f:
                f.write("my.relay.net\n")
            self.assertEqual(rr.setting({}, conf), "wss://my.relay.net")
            self.assertEqual(rr.setting({"ROOF_RELAY": "off"}, conf), None)
            with open(conf, "w") as f:
                f.write("off\n")
            self.assertIsNone(rr.setting({}, conf))
        finally:
            shutil.rmtree(d)
        self.assertEqual(rr.advertised("wss://relay.zibajoon.com"), "relay.zibajoon.com")
        self.assertEqual(rr.advertised("ws://127.0.0.1:9"), "ws://127.0.0.1:9")
        self.assertEqual(rr.mac_id(b"\x01" * 32), __import__("hashlib").sha256(b"\x01" * 32).hexdigest()[:16])

    def test_chunks_round_trip(self):
        for n in (0, 1, rr.CHUNK - 1, rr.CHUNK, rr.CHUNK + 1, 3 * rr.CHUNK + 7):
            msg = os.urandom(n)
            parts = rr.chunks(msg)
            self.assertTrue(all(len(p) <= rr.CHUNK + 1 for p in parts))
            r = rr.Reassembler()
            got = [r.feed(p) for p in parts]
            self.assertTrue(all(g is None for g in got[:-1]))
            self.assertEqual(got[-1], msg)

    def test_mask_matches_bytewise(self):
        data, key = os.urandom(1000), os.urandom(4)
        self.assertEqual(rr._mask(data, key), bytes(c ^ key[i % 4] for i, c in enumerate(data)))


class WithRelay(unittest.TestCase):
    """Fake relay + RelayLink + the real Handler (keys mode, temp folder), no TCP listener for the helper at all."""

    def setUp(self):
        if not test_keys.SEAL:
            self.skipTest("swiftc unavailable: roof-seal not built")
        from keys_client import Phone
        self.d = tempfile.mkdtemp()
        self.saved = (rb.HELPER_DIR, rb.KEY_PATH, rb.DEVICES, list(rb._keys), list(rb._keys_ok), os.environ.get("ROOF_SEAL"),
                      rb.open_viewer, rb.RELAY, os.environ.get("ROOF_RELAY"))
        os.environ["ROOF_SEAL"] = test_keys.SEAL
        rb.HELPER_DIR, rb.KEY_PATH, rb.DEVICES = self.d, os.path.join(self.d, "bridge-key"), os.path.join(self.d, "devices.json")
        rb._keys[:] = []
        rb._keys_ok[:] = [0.0, False]
        rb.Handler.token = "t" * 43
        self.relay = FakeRelay(seal=rk.Seal(test_keys.SEAL)).start()
        os.environ["ROOF_RELAY"] = self.relay.base
        self.mac = rb.keys().mac_pub()
        self.macid = rr.mac_id(self.mac)
        self.link = rb.start_relay()
        self.assertIsNotNone(self.link)
        self.assertTrue(self.link.connected.wait(5), self.link.last_error)
        self.phone = Phone(rb.keys().seal)

    def tearDown(self):
        self.link.stop.set()
        self.relay.stop()
        self.relay.seal.close()
        rb.keys().seal.close()
        (rb.HELPER_DIR, rb.KEY_PATH, rb.DEVICES, keys_, ok, seal, rb.open_viewer, rb.RELAY, relay) = self.saved
        rb._keys[:], rb._keys_ok[:] = keys_, ok
        for k, v in (("ROOF_SEAL", seal), ("ROOF_RELAY", relay)):
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
        shutil.rmtree(self.d, ignore_errors=True)

    # the phone over the relay: pair, handshake, sealed calls
    def ready(self, rp):
        h, out = rp.request("POST", "/api/pair", json.dumps(self.phone.pair_body(self.mac, rb.keys().new_code())).encode(),
                            {"Content-Type": "application/json"})
        self.assertEqual(h["s"], 200, out)
        body, finish = self.phone.handshake_body(self.mac)
        h, out = rp.request("POST", "/api/session-key", json.dumps(body).encode(), {"Content-Type": "application/json"})
        self.assertEqual(h["s"], 200, out)
        finish(json.loads(out))

    def call(self, rp, method, path, body=b""):
        seq, frame = self.phone.seal_request(method, path, body)
        h, out = rp.request("POST", "/api/s", frame, {"Authorization": "Roof " + self.phone.sid,
                                                       "Content-Type": "application/octet-stream"})
        if h["s"] != 200:
            return h["s"], json.loads(out)
        return self.phone.open_response(seq, out)

    def test_hello_and_health_name_the_relay(self):
        self.assertEqual(self.relay.refused_hellos, 0)   # the proof of M verified
        self.assertEqual(rb.relay_status(), {"host": self.relay.base, "connected": True, "error": None, "push": True})
        self.assertEqual(rb.relay_host(), self.relay.base)

    def test_sealed_calls_through_the_relay(self):
        rp = RelayPhone(self.relay.base, self.macid)
        try:
            self.ready(rp)
            status, j = self.call(rp, "GET", "/api/devices/paired")
            self.assertEqual(status, 200)
            self.assertEqual(j["you"], self.phone.device)
            self.assertEqual(j["devices"][0]["lastAddr"], "relay")
            status, j = self.call(rp, "GET", "/api/hello")
            self.assertEqual((j["relay"], j["relayUp"], j["bridge"]), (self.relay.base, True, rb.VERSION))
            # a request larger than one relay frame (reassembled on the Mac), answered in order
            status, j = self.call(rp, "POST", "/api/devices/paired/revoke", json.dumps({"id": "x" * 40000}).encode())
            self.assertEqual(status, 404)
            self.assertEqual(self.call(rp, "GET", "/api/audit?limit=2")[0], 200)
            self.assertEqual(rb.keys().read_audit(1)[0]["addr"], "relay")
        finally:
            rp.close()
        # nothing the phone sent or got back crossed the relay in the clear (the session id travels, like direct)
        crossed = b"".join(self.relay.bytes_seen)
        self.assertNotIn(b"/api/devices/paired", crossed)
        self.assertNotIn(b"lastAddr", crossed)

    def test_plain_routes_refused_through_the_relay(self):
        rp = RelayPhone(self.relay.base, self.macid)
        try:
            h, out = rp.request("GET", "/api/audit", headers={"Authorization": "Bearer " + "t" * 43})
            self.assertEqual((h["s"], json.loads(out)["code"]), (403, "relay"))
            h, out = rp.request("GET", "/health")
            self.assertEqual(h["s"], 200)
            self.assertEqual(json.loads(out)["relay"]["connected"], True)
        finally:
            rp.close()

    def test_sealed_live_view_through_the_relay_and_revoke_closes_it(self):
        a, b = socket.socketpair()
        rb.open_viewer = lambda sid: a
        rp = RelayPhone(self.relay.base, self.macid)
        try:
            self.ready(rp)
            rp2 = RelayPhone(self.relay.base, self.macid)   # a second stream, as the app opens one per live view
            ch, out_, in_ = self.phone.channel()
            rp2.send(bytes([rr.WSOPEN]) + json.dumps({"p": "/api/s/terminal", "h": {
                "Authorization": "Roof " + self.phone.sid, "X-Roof-Channel": ch}}).encode())
            # the phone may send its sealed "open" before WSOK arrives: the Mac keeps it until the socket is up
            rp2.send(bytes([rr.WSMSG]) + out_.seal_msg(1, json.dumps({"type": "open", "id": "s1", "cols": 90, "rows": 30}).encode()))
            self.assertEqual(rp2.next(), bytes([rr.WSOK]))
            b.settimeout(5)
            self.assertIn(b'"cols": 90', b.recv(4096))
            b.sendall(bytes([0x84]) + struct.pack("!I", 5) + b"hi\r\n$")
            m = rp2.next()
            self.assertEqual(m[0], rr.WSMSG)
            self.assertEqual(in_.open_msg(m[1:]), (2, b"hi\r\n$"))
            rp2.send(bytes([rr.WSMSG]) + out_.seal_msg(1, json.dumps({"type": "input", "data": "bHM="}).encode()))
            self.assertEqual(b.recv(4096), bytes([2]) + struct.pack("!I", 2) + b"ls")
            rb.keys().revoke(self.phone.device)
            while True:
                m = rp2.next()
                if m[0] == rr.WSCLOSE:
                    break
            rp2.close()
        finally:
            rp.close()
            a.close()
            b.close()

    def test_bad_live_view_is_refused_with_status(self):
        rp = RelayPhone(self.relay.base, self.macid)
        try:
            rp.send(bytes([rr.WSOPEN]) + json.dumps({"p": "/api/s/terminal", "h": {"Authorization": "Roof nope",
                                                                                  "X-Roof-Channel": rk.b64u(os.urandom(16))}}).encode())
            m = rp.next()
            self.assertEqual(m[0], rr.WSCLOSE)
            self.assertEqual(json.loads(m[1:])["s"], 401)
            rp.send(bytes([rr.WSOPEN]) + b'{"p": "/api/sessions/x/terminal", "h": {}}')
        finally:
            rp.close()

    def test_relay_refuses_a_helper_without_the_mac_key(self):
        """Someone who knows the Mac id but not M cannot take its place at the relay."""
        k = rb.keys()
        other_priv, other_pub = k.seal.keygen()
        thief = rr.RelayLink(self.relay.base, self.mac, lambda pub: k.seal.dh(other_priv, pub), rb.serve_relayed, "x")
        threading.Thread(target=thief.run, daemon=True).start()
        try:
            self.assertTrue(wait_for(lambda: self.relay.refused_hellos >= 1, 5))
            self.assertFalse(thief.connected.is_set())
        finally:
            thief.stop.set()

    def test_no_relayed_alerts_when_the_relay_has_no_apns_key(self):
        self.link.push_ok = False
        saved = rb.apns_config
        rb.apns_config = lambda: (None, "no apns.env")
        try:
            self.assertEqual(rb.push_status()["via"], None)
        finally:
            rb.apns_config = saved
            self.link.push_ok = True

    def test_reconnects_after_the_relay_drops_it(self):
        self.relay.kick_macs()
        self.assertTrue(wait_for(lambda: not self.link.connected.is_set(), 3))
        self.assertTrue(wait_for(lambda: self.link.connected.is_set(), 6), self.link.last_error)
        rp = RelayPhone(self.relay.base, self.macid)
        try:
            self.assertEqual(rp.request("GET", "/health")[0]["s"], 200)
        finally:
            rp.close()

    def test_sealed_push_box_and_push_through_the_relay(self):
        k = rb.keys()
        did, _ = k.pair(self.phone.pair_body(self.mac, k.new_code()), "192.168.1.20")
        sealed = k.seal_push(did, {"title": "Build needs you", "body": "Allow rm -rf build?"})
        pt = rk.open_box(k.seal, self.phone.priv, self.phone.pub, sealed)
        self.assertEqual(json.loads(pt)["title"], "Build needs you")
        other = test_keys.rk  # a different key cannot open it
        from keys_client import Phone
        stranger = Phone(k.seal)
        self.assertIsNone(other.open_box(k.seal, stranger.priv, stranger.pub, sealed))
        self.assertIsNone(k.seal_push("nope", {"title": "x"}))
        status, reason = self.link.push("AB" * 32, "production", "needsYou", sealed, "QUESTION")
        self.assertEqual((status, reason), (200, ""))
        p = self.relay.pushes[-1]
        self.assertEqual((p["token"], p["env"], p["kind"], p["category"], p["sealed"]),
                         ("ab" * 32, "production", "needsYou", "QUESTION", sealed))
        self.assertIsInstance(p["id"], str)
        self.assertNotIn("rm -rf", json.dumps(p))

    def test_watcher_sends_sealed_alerts_through_the_relay_without_apns_env(self):
        k = rb.keys()
        did, _ = k.pair(self.phone.pair_body(self.mac, k.new_code()), "192.168.1.20")
        rb.add_device({"token": "cd" * 32, "env": "production"}, did)
        rb.add_device({"token": "ef" * 32, "env": "sandbox"})   # a token-mode registration: no key, no relayed alert
        saved = (rb.apns_config, rb.board, rb.question)
        rows = [{"id": "s1", "name": "Build", "live": True, "status": "working", "caption": "", "isShell": False}]
        rb.apns_config = lambda: (None, "no apns.env")
        rb.board = lambda: rows
        rb.question = lambda sid: {"choices": [{"label": "Yes"}, {"label": "No"}], "risky": True}
        try:
            st = {}
            self.assertEqual(rb.watch_once(st, now=100), (None, []))   # first scan seeds
            rows[0] = dict(rows[0], needsYou=True, caption="Needs you · Allow rm -rf build?")
            conf, jobs = rb.watch_once(st, now=102)
            self.assertIsNone(conf)
            self.assertEqual(len(jobs), 1)
            self.assertEqual(rb.push_status()["via"], "relay")
            rb._deliver_relay(jobs)
            p = self.relay.pushes[-1]
            self.assertEqual((p["token"], p["kind"], p["category"]), ("cd" * 32, "needsYou", "QUESTION_RISKY"))
            j = json.loads(rk.open_box(k.seal, self.phone.priv, self.phone.pub, p["sealed"]))
            self.assertEqual((j["title"], j["body"], j["sid"], j["choices"], j["risky"]),
                             ("Build needs you", "Allow rm -rf build?", "s1", 2, True))
            self.assertNotIn("s1", json.dumps({x: y for x, y in p.items() if x != "sealed"}))
            # a dead token answer drops the registration
            self.relay.push_status, self.relay.push_reason = 410, "Unregistered"
            rb._deliver_relay(jobs)
            self.assertNotIn("cd" * 32, rb.load_devices())
        finally:
            rb.apns_config, rb.board, rb.question = saved


if __name__ == "__main__":
    unittest.main()
