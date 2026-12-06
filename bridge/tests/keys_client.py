"""LAB-2776 · a phone in Python: the iPhone's side of pairing v2, the handshake, sealed requests and sealed WebSockets,
built on roof-seal (the same CryptoKit calls the app makes). Used by the unit tests and the :3978 smoke; it is a
reference for the byte format in bridge/README.md § 0.8.0, not part of the installed helper."""
import base64
import hashlib
import json
import os
import socket
import struct
import sys
import time
import urllib.error
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import roofkeys as rk  # noqa: E402


class Phone:
    def __init__(self, seal, name="Test iPhone"):
        self.seal = seal
        self.priv, self.pub = seal.keygen()
        self.name = name
        self.device = rk.device_id(self.pub)
        self.sid = None
        self.c2s = self.s2c = None
        self.seq = 0

    # pairing v2: {v:2, e, box}
    def pair_body(self, mac_pub, code):
        ep_priv, ep = self.seal.keygen()
        k = rk.hkdf(self.seal.dh(ep_priv, mac_pub), ep + mac_pub, b"oneroof/2 pair", 32)
        pt = json.dumps({"code": code, "device": rk.b64u(self.pub), "name": self.name}).encode()
        return {"v": 2, "e": rk.b64u(ep), "box": rk.b64u(self.seal.seal(k, rk.ZERO_NONCE, b"oneroof/2 pair", pt))}

    # the handshake: returns the request body and a finish(reply) that installs the session
    def handshake_body(self, mac_pub, ts=None):
        ep_priv, ep = self.seal.keygen()
        h0 = hashlib.sha256(b"oneroof/2 hs" + self.pub + mac_pub + ep).digest()
        es, ss = self.seal.dh(ep_priv, mac_pub), self.seal.dh(self.priv, mac_pub)
        proof = self.seal.seal(rk.hkdf(es + ss, h0, b"proof", 32), rk.ZERO_NONCE, h0,
                               json.dumps({"ts": int(time.time() if ts is None else ts)}).encode())
        body = {"v": 2, "device": self.device, "e": rk.b64u(ep), "proof": rk.b64u(proof)}

        def finish(reply):
            em = rk.unb64u(reply["e"])
            ee, se = self.seal.dh(ep_priv, em), self.seal.dh(self.priv, em)
            h1 = hashlib.sha256(h0 + em + reply["sid"].encode()).digest()
            okm = rk.hkdf(es + ss + ee + se, h1, b"oneroof/2 session", 96)
            if self.seal.open(okm[64:], rk.ZERO_NONCE, h1, rk.unb64u(reply["confirm"])) != b"ok":
                raise ValueError("the Mac did not prove its key")
            self.sid, self.c2s, self.s2c, self.seq = reply["sid"], okm[:32], okm[32:64], 0
        return body, finish

    def seal_request(self, method, path, body=b"", ctype="application/json", seq=None):
        if seq is None:
            self.seq += 1
            seq = self.seq
        pt = json.dumps({"m": method, "p": path, "t": ctype}).encode() + b"\n" + body
        return seq, struct.pack("!Q", seq) + self.seal.seal(self.c2s, rk.nonce(seq), ("oneroof/2 req " + self.sid).encode(), pt)

    def open_response(self, seq, data):
        pt = self.seal.open(self.s2c, rk.nonce(seq), ("oneroof/2 res " + self.sid).encode(), data)
        if pt is None:
            raise ValueError("bad sealed response")
        head, _, inner = pt.partition(b"\n")
        h = json.loads(head)
        return h["s"], (json.loads(inner) if inner and "json" in (h.get("t") or "") else inner)

    def channel(self):
        ch = os.urandom(16)
        okm = rk.hkdf(self.c2s + self.s2c, ch, b"oneroof/2 ws", 64)
        aad = ("oneroof/2 ws " + self.sid).encode()
        return rk.b64u(ch), rk.Channel(self.seal, okm[:32], aad), rk.Channel(self.seal, okm[32:], aad)


class Http:
    """The phone over real HTTP to a helper on 127.0.0.1:<port>."""

    def __init__(self, phone, port, mac_pub):
        self.p, self.port, self.mac = phone, port, mac_pub

    def raw(self, method, path, data=None, headers=None):
        req = urllib.request.Request("http://127.0.0.1:%d%s" % (self.port, path), data=data, method=method,
                                     headers=headers or {})
        try:
            with urllib.request.urlopen(req, timeout=10) as r:
                return r.status, r.read()
        except urllib.error.HTTPError as e:
            return e.code, e.read()

    def post_json(self, path, obj):
        code, data = self.raw("POST", path, json.dumps(obj).encode(), {"Content-Type": "application/json"})
        return code, json.loads(data or b"{}")

    def pair(self, code):
        return self.post_json("/api/pair", self.p.pair_body(self.mac, code))

    def handshake(self):
        body, finish = self.p.handshake_body(self.mac)
        code, reply = self.post_json("/api/session-key", body)
        if code == 200:
            finish(reply)
        return code, reply

    def call(self, method, path, obj=None, sealed_bytes=None):
        """(outer status, inner status or error code, inner body)."""
        body = json.dumps(obj).encode() if obj is not None else b""
        seq, frame = sealed_bytes or self.p.seal_request(method, path, body)
        code, data = self.raw("POST", "/api/s", frame, {"Authorization": "Roof " + self.p.sid,
                                                         "Content-Type": "application/octet-stream"})
        if code != 200:
            return code, json.loads(data or b"{}").get("code"), json.loads(data or b"{}")
        s, inner = self.p.open_response(seq, data)
        return code, s, inner


class WS:
    """A minimal RFC 6455 client for the sealed terminal: binary frames, masked, one message per frame."""

    def __init__(self, port, sid, channel):
        self.s = socket.create_connection(("127.0.0.1", port), timeout=10)
        key = base64.b64encode(os.urandom(16)).decode()
        self.s.sendall(("GET /api/s/terminal HTTP/1.1\r\nHost: 127.0.0.1\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                        "Sec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\nAuthorization: Roof %s\r\n"
                        "X-Roof-Channel: %s\r\n\r\n" % (key, sid, channel)).encode())
        head = b""
        while b"\r\n\r\n" not in head:
            c = self.s.recv(1)
            if not c:
                break
            head += c
        self.status = int(head.split(b" ")[1]) if head else 0

    def send(self, data):
        mask = os.urandom(4)
        n = len(data)
        h = struct.pack("!BB", 0x82, 0x80 | n) if n < 126 else struct.pack("!BBH", 0x82, 0x80 | 126, n)
        self.s.sendall(h + mask + bytes(c ^ mask[i % 4] for i, c in enumerate(data)))

    def _read(self, n):
        b = b""
        while len(b) < n:
            c = self.s.recv(n - len(b))
            if not c:
                raise EOFError
            b += c
        return b

    def recv(self):
        b1, b2 = self._read(2)
        n = b2 & 0x7F
        if n == 126:
            n = struct.unpack("!H", self._read(2))[0]
        elif n == 127:
            n = struct.unpack("!Q", self._read(8))[0]
        data = self._read(n)
        if b1 & 0x0F == 0x8:
            raise EOFError
        return data
