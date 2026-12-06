"""LAB-2807 · a fake relay for tests: the relay layer of bridge/roofrelay.py's docstring, nothing more.

    /v1/mac    (header X-Roof-Mac: <id>)  challenge → hello (proof of M, checked when a roof-seal is given) → ready;
                                          one Mac per id; text control + binary `stream id (4) ‖ payload`
    /v1/phone?mac=<id>                    one stream per WebSocket; binary payloads only

It records push messages (answering push-result with `push_status`) and never looks inside a payload. In-process
(FakeRelay().start()) for the Python tests, or `python3 fake_relay.py --port N` for the Swift phone test.
"""
import argparse
import json
import os
import socket
import struct
import sys
import threading
from urllib.parse import parse_qs, urlparse

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import roofrelay as rr  # noqa: E402

import base64  # noqa: E402
import hashlib  # noqa: E402
import hmac  # noqa: E402
import roofkeys as rk  # noqa: E402


def _read_request(sock):
    buf = b""
    while b"\r\n\r\n" not in buf:
        c = sock.recv(4096)
        if not c:
            raise OSError("closed")
        buf += c
    head, _, rest = buf.partition(b"\r\n\r\n")
    lines = head.decode("latin-1").split("\r\n")
    method, target = lines[0].split()[:2]
    hdrs = {}
    for line in lines[1:]:
        k, _, v = line.partition(":")
        hdrs[k.strip().lower()] = v.strip()
    return method, target, hdrs, rest


class FakeRelay:
    def __init__(self, port=0, seal=None):
        self.seal = seal        # roofkeys.Seal: verify the hello proof like the real relay
        self.srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self.srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.srv.bind(("127.0.0.1", port))
        self.srv.listen(16)
        self.port = self.srv.getsockname()[1]
        self.macs = {}          # mac id → WSConn
        self.phones = {}        # (mac id, stream) → WSConn
        self.pushes = []
        self.hellos = []
        self.push_status = 200
        self.push_reason = ""
        self.push_enabled = True
        self.refused_hellos = 0
        self.next_stream = 1
        self.bytes_seen = []    # every payload that crossed (tests check no plaintext crosses)
        self.lock = threading.Lock()

    @property
    def base(self):
        return "ws://127.0.0.1:%d" % self.port

    def start(self):
        threading.Thread(target=self._accept, daemon=True).start()
        return self

    def stop(self):
        try:
            self.srv.close()
        except OSError:
            pass
        for ws in list(self.macs.values()) + list(self.phones.values()):
            ws.close()

    def kick_macs(self):
        """Drop every Mac connection (the helper must reconnect)."""
        with self.lock:
            macs, self.macs = list(self.macs.values()), {}
        for ws in macs:
            ws.close()

    def _accept(self):
        while True:
            try:
                s, _ = self.srv.accept()
            except OSError:
                return
            threading.Thread(target=self._conn, args=(s,), daemon=True).start()

    def _upgrade(self, s, hdrs, rest):
        accept = base64.b64encode(hashlib.sha1((hdrs.get("sec-websocket-key", "") + rr.WS_GUID).encode()).digest()).decode()
        s.sendall(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                   "Sec-WebSocket-Accept: %s\r\n\r\n" % accept).encode())
        return rr.WSConn(s, client=False, rest=rest)

    def _conn(self, s):
        try:
            method, target, hdrs, rest = _read_request(s)
        except (OSError, ValueError):
            s.close()
            return
        u = urlparse(target)
        if u.path == "/healthz":
            s.sendall(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok")
            s.close()
            return
        if u.path == "/v1/mac":   # as the real relay: the hello is checked first, then "one connection per id"
            mid = hdrs.get("x-roof-mac", "")
            if len(mid) != 16:
                s.sendall(b"HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\n\r\n")
                s.close()
                return
            ws = self._upgrade(s, hdrs, rest)
            if not self._hello(ws, mid):
                self.refused_hellos += 1
                ws.close()
                return
            with self.lock:
                taken = mid in self.macs
                if not taken:
                    self.macs[mid] = ws
            if taken:
                ws.send_text(json.dumps({"type": "error", "code": "mac_busy"}))
                ws.close()
                return
            ws.send_text(json.dumps({"type": "ready", "v": 1, "mac": mid, "push": self.push_enabled}))
            return self._mac(mid, ws)
        if u.path == "/v1/phone":
            mid = (parse_qs(u.query).get("mac") or [""])[0]
            with self.lock:
                mac = self.macs.get(mid)
            if mac is None:
                s.sendall(b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n")
                s.close()
                return
            ws = self._upgrade(s, hdrs, rest)
            with self.lock:
                n = self.next_stream
                self.next_stream += 1
                self.phones[(mid, n)] = ws
            mac.send_text(json.dumps({"type": "open", "stream": n}))
            return self._phone(mid, n, ws)
        s.sendall(b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n")
        s.close()

    def _hello(self, ws, mid):
        if self.seal:
            epriv, epub = self.seal.keygen()
        else:
            epriv, epub = None, os.urandom(32)
        nonce = os.urandom(32)
        ws.send_text(json.dumps({"type": "challenge", "v": 1, "e": rr.b64u(epub), "n": rr.b64u(nonce)}))
        try:
            m = ws.recv()
            h = json.loads(m[1]) if m and m[0] == 0x1 else {}
        except (OSError, EOFError, ValueError):
            return False
        if h.get("type") != "hello" or h.get("v") != 1:
            return False
        mk = rr.unb64u(h.get("mk"))
        if rr.mac_id(mk) != mid:
            return False
        if self.seal:
            want = rr.hello_proof(self.seal.dh(epriv, mk), nonce, mid)
            return hmac.compare_digest(want, rr.unb64u(h.get("proof")))
        return True

    def _mac(self, mid, ws):
        try:
            while True:
                m = ws.recv()
                if m is None:
                    break
                op, data = m
                if op == 0x1:
                    j = json.loads(data)
                    if j.get("type") == "hello":
                        self.hellos.append(j)
                    elif j.get("type") == "push":
                        self.pushes.append(j)
                        ws.send_text(json.dumps({"type": "push_result", "id": j.get("id"),
                                                 "status": self.push_status, "reason": self.push_reason}))
                    elif j.get("type") == "close":
                        with self.lock:
                            p = self.phones.pop((mid, int(j.get("stream") or 0)), None)
                        if p:
                            p.close()
                elif len(data) >= 4:
                    n = struct.unpack("!I", data[:4])[0]
                    self.bytes_seen.append(data[4:])
                    with self.lock:
                        p = self.phones.get((mid, n))
                    if p:
                        try:
                            p.send(data[4:])
                        except OSError:
                            pass
        except (OSError, EOFError, ValueError):
            pass
        finally:
            with self.lock:
                if self.macs.get(mid) is ws:
                    del self.macs[mid]
                phones = [(k, v) for k, v in self.phones.items() if k[0] == mid]
                for k, _ in phones:
                    del self.phones[k]
            for _, p in phones:
                p.close()
            ws.close()

    def _phone(self, mid, n, ws):
        try:
            while True:
                m = ws.recv()
                if m is None:
                    break
                self.bytes_seen.append(m[1])
                with self.lock:
                    mac = self.macs.get(mid)
                if mac is None:
                    break
                mac.send(struct.pack("!I", n) + m[1])
        except (OSError, EOFError):
            pass
        finally:
            with self.lock:
                gone = self.phones.pop((mid, n), None) is not None
                mac = self.macs.get(mid)
            if gone and mac is not None:
                try:
                    mac.send_text(json.dumps({"type": "close", "stream": n}))
                except OSError:
                    pass
            ws.close()


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=0)
    ap.add_argument("--seal", default=os.environ.get("ROOF_SEAL"), help="roof-seal binary: verify hello proofs")
    a = ap.parse_args()
    r = FakeRelay(a.port, rk.Seal(a.seal) if a.seal else None).start()
    print(r.port, flush=True)
    threading.Event().wait()
