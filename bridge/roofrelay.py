"""roofrelay · LAB-2807 · helper 0.9.0 · the Mac's side of the relay (relay.zibajoon.com) and alerts through it.

When the phone cannot reach the Mac directly (cellular without Tailscale), it reaches it through the relay: a dumb
WebSocket pipe that sees only ciphertext, sizes and timing. The helper keeps ONE outbound WebSocket to the relay
(`wss://<relay>/v1/mac`, header `X-Roof-Mac: <mac id>`), reconnecting with backoff. The relay announces phone streams;
each stream carries exactly the sealed protocol of helper 0.8.0 (session-key, POST /api/s, GET /api/s/terminal), and
the helper runs every relayed request through the same Handler as a direct one (an in-process socket pair), so a
relayed request cannot do anything a direct sealed one cannot. Plain (token) routes are refused on relayed streams.

Alerts: a helper without a local apns.env sends each alert as a control message on the same connection; its text is
sealed to the phone's device key (X25519 box, label "oneroof/2 push"), so the relay and Apple see only "One Roof".

Wire format, two layers (bridge/README.md § 0.9.0 has the table):

* Relay layer (helper ↔ relay; the only part that depends on the relay server, all in RelayLink; relay/README.md is
  the source of truth):
    hello  relay → Mac {"type":"challenge","v":1,"e": b64u ephemeral X25519,"n": b64u 32-byte nonce}
           Mac → relay {"type":"hello","v":1,"mk": b64u M,"proof": b64u HMAC-SHA256(X25519(M, e),
                        "oneroof/relay hello v1" ‖ n ‖ mac id)}   → relay {"type":"ready",…} or a close (4001, 4009)
    text   relay → Mac {"type":"open","stream":n} · {"type":"close","stream":n,"reason"} ·
                       {"type":"push_result","id","status","reason"} · {"type":"warn"|"error",…}
    text   Mac → relay {"type":"close","stream":n} · {"type":"push","id","token","env","kind":"needsYou"|"finished",
                        "category","sealed"}
    binary both ways   stream id (4 bytes, big-endian) ‖ payload (payload ≤ 16 KB)
  The phone's own WebSocket (`wss://<relay>/v1/phone?mac=<id>`) carries just the payloads.
* Stream layer (phone ↔ helper, end to end; the relay never parses it):
    payload = flag (1 byte: 1 = more chunks follow, 0 = last) ‖ chunk   (chunks ≤ 15 KB, under the relay's 16 KB cap)
    message = the chunks joined: kind (1 byte) ‖ body
      1 REQ      id (4) ‖ {"m","p","h":{header: value}} ‖ "\\n" ‖ body          phone → Mac (an HTTP request)
      2 RES      id (4) ‖ {"s": status, "t": content type} ‖ "\\n" ‖ body      Mac → phone (its answer)
      3 WSOPEN   {"p","h"}                                                     phone → Mac (open a live view)
      4 WSOK     (empty)                                                       Mac → phone (the live view is open)
      5 WSMSG    one WebSocket message (a sealed live-view frame)              both ways
      6 WSCLOSE  {"s": status, "error"?} (status 0 = closed after opening)       both ways

Standard library only (Python 3.9). Never logs a key, a token or a payload.
"""
import base64
import hashlib
import hmac
import http.client
import json
import os
import random
import socket
import ssl
import struct
import threading
import time
from urllib.parse import urlparse

DEFAULT_HOST = "relay.zibajoon.com"
CHUNK = 15 * 1024             # stream-layer chunk; + 1 flag + 4 stream id stays under the relay's 16 KB frame cap
MESSAGE_MAX = 32 << 20        # a reassembled message (an image upload is the largest)
RELAY_ADDR = "relay"          # Handler.client_address[0] for relayed requests (audit, last address)
RELAY_PATHS = ("/api/pair", "/api/session-key", "/api/s", "/health")   # plain routes allowed on a relayed stream
RELAY_WS_PATH = "/api/s/terminal"
FORWARD_HEADERS = ("authorization", "content-type", "x-roof-channel")
REQ, RES, WSOPEN, WSOK, WSMSG, WSCLOSE = 1, 2, 3, 4, 5, 6
PROTOCOL = 1                  # the relay's protocol version (hello "v")
HELLO_LABEL = b"oneroof/relay hello v1"
WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"


# ─────────────────────────────── settings ───────────────────────────────

def setting(env=None, conf_path=None):
    """The relay's base URL, or None when it is off. ROOF_RELAY (env) wins: "off" turns it off, a host
    ("relay.example.com") means wss://host, a full ws:// or wss:// URL is used as is (tests). Else the first line of
    ~/.config/oneroof/relay (same forms; the helper never writes it), else relay.zibajoon.com."""
    env = os.environ if env is None else env
    raw = env.get("ROOF_RELAY")
    if raw is None:
        conf_path = conf_path or os.path.expanduser("~/.config/oneroof/relay")
        try:
            with open(conf_path) as f:
                raw = f.readline()
        except OSError:
            raw = None
    raw = (raw if raw is not None else DEFAULT_HOST).strip()
    if raw.lower() in ("", "off", "0", "no", "false", "none"):
        return None
    if "://" in raw:
        u = urlparse(raw)
        if u.scheme not in ("ws", "wss") or not u.netloc:
            return None
        return "%s://%s" % (u.scheme, u.netloc)
    return "wss://" + raw.strip("/")


def advertised(base):
    """What the pairing link and /api/hello carry: the bare host for wss (the phone adds wss://), else the URL."""
    if not base:
        return None
    return base[len("wss://"):] if base.startswith("wss://") else base


def mac_id(mac_pub):
    """The Mac's routing id at the relay: the first 16 hex digits of SHA-256 of its public key M."""
    return hashlib.sha256(mac_pub).hexdigest()[:16]


def b64u(b):
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def unb64u(s):
    s = (s or "").strip()
    return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))


def hello_proof(shared, nonce, macid):
    """HMAC-SHA256(key = X25519(M, the relay's ephemeral key), "oneroof/relay hello v1" ‖ nonce ‖ mac id): proves the
    connecting helper holds M, so nobody else can take this Mac's id at the relay."""
    return hmac.new(shared, HELLO_LABEL + nonce + macid.encode(), hashlib.sha256).digest()


# ─────────────────────────────── a minimal RFC 6455 endpoint ───────────────────────────────

def _mask(data, key):
    if not data:
        return data
    n = len(data)
    k = (key * (n // 4 + 1))[:n]
    return (int.from_bytes(data, "big") ^ int.from_bytes(k, "big")).to_bytes(n, "big")


class WSConn:
    """One WebSocket over an already-connected socket. client=True masks what it sends (RFC 6455 § 5.3)."""

    def __init__(self, sock, client=True, rest=b""):
        self.sock, self.client = sock, client
        self.buf = rest
        self.close_code = None    # the peer's close code, once it closed
        self.lock = threading.Lock()

    @classmethod
    def connect(cls, url, headers=None, timeout=15):
        """ws:// or wss:// URL → a connected WSConn. Raises OSError (or ssl.SSLError) on any failure."""
        u = urlparse(url)
        port = u.port or (443 if u.scheme == "wss" else 80)
        raw = socket.create_connection((u.hostname, port), timeout=timeout)
        try:
            if u.scheme == "wss":
                raw = ssl.create_default_context().wrap_socket(raw, server_hostname=u.hostname)
            key = base64.b64encode(os.urandom(16)).decode()
            path = (u.path or "/") + ("?" + u.query if u.query else "")
            lines = ["GET %s HTTP/1.1" % path, "Host: %s" % u.netloc, "Upgrade: websocket", "Connection: Upgrade",
                     "Sec-WebSocket-Key: " + key, "Sec-WebSocket-Version: 13"]
            lines += ["%s: %s" % kv for kv in (headers or {}).items()]
            raw.sendall(("\r\n".join(lines) + "\r\n\r\n").encode())
            status, hdrs, rest = read_head(raw)
            want = base64.b64encode(hashlib.sha1((key + WS_GUID).encode()).digest()).decode()
            if status != 101 or hdrs.get("sec-websocket-accept") != want:
                raise OSError("relay refused the connection (HTTP %s)" % status)
            raw.settimeout(None)
            return cls(raw, client=True, rest=rest)
        except BaseException:
            raw.close()
            raise

    def _read(self, n):
        while len(self.buf) < n:
            c = self.sock.recv(max(65536, n - len(self.buf)))
            if not c:
                raise EOFError
            self.buf += c
        out, self.buf = self.buf[:n], self.buf[n:]
        return out

    def send(self, payload, op=0x2):
        if isinstance(payload, str):
            payload = payload.encode()
        n = len(payload)
        b2 = 0x80 if self.client else 0
        if n < 126:
            head = struct.pack("!BB", 0x80 | op, b2 | n)
        elif n < 1 << 16:
            head = struct.pack("!BBH", 0x80 | op, b2 | 126, n)
        else:
            head = struct.pack("!BBQ", 0x80 | op, b2 | 127, n)
        if self.client:
            key = os.urandom(4)
            head, payload = head + key, _mask(payload, key)
        with self.lock:
            self.sock.sendall(head + payload)

    def send_text(self, s):
        self.send(s, op=0x1)

    def ping(self):
        self.send(b"", op=0x9)

    def recv(self):
        """(opcode, message) for the next text (1) or binary (2) message, or None on close. Pings are answered."""
        message, first = b"", None
        while True:
            b1, b2 = self._read(2)
            fin, op, n = b1 & 0x80, b1 & 0x0F, b2 & 0x7F
            if n == 126:
                n = struct.unpack("!H", self._read(2))[0]
            elif n == 127:
                n = struct.unpack("!Q", self._read(8))[0]
            if n > MESSAGE_MAX:
                return None
            key = self._read(4) if b2 & 0x80 else None
            data = self._read(n)
            if key:
                data = _mask(data, key)
            if op == 0x8:
                self.close_code = struct.unpack("!H", data[:2])[0] if len(data) >= 2 else 1005
                return None
            if op == 0x9:
                self.send(data, op=0xA)
                continue
            if op == 0xA:
                continue
            if first is None:
                first = op
            message += data
            if fin:
                return first, message

    def close(self):
        try:
            self.send(b"", op=0x8)
        except OSError:
            pass
        try:
            self.sock.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        try:
            self.sock.close()
        except OSError:
            pass


def read_head(sock, limit=64 << 10):
    """(status, {lower-case header: value}, bytes read past the head) of an HTTP response on `sock`."""
    buf = b""
    while b"\r\n\r\n" not in buf:
        c = sock.recv(4096)
        if not c:
            raise OSError("connection closed before the answer")
        buf += c
        if len(buf) > limit:
            raise OSError("answer head too large")
    head, _, rest = buf.partition(b"\r\n\r\n")
    lines = head.decode("latin-1").split("\r\n")
    try:
        status = int(lines[0].split()[1])
    except (IndexError, ValueError):
        raise OSError("bad answer")
    hdrs = {}
    for line in lines[1:]:
        k, _, v = line.partition(":")
        hdrs[k.strip().lower()] = v.strip()
    return status, hdrs, rest


# ─────────────────────────────── the stream layer ───────────────────────────────

def chunks(message):
    """A stream-layer message → relay payloads (flag ‖ chunk)."""
    out = []
    for i in range(0, max(len(message), 1), CHUNK):
        part = message[i:i + CHUNK]
        out.append(bytes([1 if i + CHUNK < len(message) else 0]) + part)
    return out


class Reassembler:
    def __init__(self):
        self.parts, self.size = [], 0

    def feed(self, payload):
        """A whole message once its last chunk arrives, else None. Raises ValueError past MESSAGE_MAX."""
        if not payload:
            return None
        self.parts.append(payload[1:])
        self.size += len(payload) - 1
        if self.size > MESSAGE_MAX:
            raise ValueError("message too large")
        if payload[0] == 1:
            return None
        m, self.parts, self.size = b"".join(self.parts), [], 0
        return m


def _head_body(b):
    head, _, body = b.partition(b"\n")
    try:
        h = json.loads(head)
    except ValueError:
        h = None
    return (h if isinstance(h, dict) else None), body


class Stream:
    """One phone stream. `serve(sock)` runs the helper's HTTP Handler on one end of a socket pair (blocking)."""

    def __init__(self, link, sid, serve):
        self.link, self.sid, self.serve = link, sid, serve
        self.reasm = Reassembler()
        self.ws = None            # WSConn to the local Handler while a live view is open
        self.opening = False      # WSOPEN seen, the Handler not answered yet: WSMSGs wait in `early`
        self.early = []
        self.wslock = threading.Lock()   # keeps early frames ahead of later ones
        self.closed = False

    def send(self, message):
        self.link.send_stream(self.sid, message)

    def feed(self, payload):
        try:
            m = self.reasm.feed(payload)
        except ValueError:
            return self.close(notify=True)
        if not m:
            return
        kind, body = m[0], m[1:]
        if kind == REQ and len(body) >= 4:
            threading.Thread(target=self._request, args=(body[:4], body[4:]), daemon=True).start()
        elif kind == WSOPEN and self.ws is None and not self.opening:
            self.opening = True
            threading.Thread(target=self._live, args=(body,), daemon=True).start()
        elif kind == WSMSG and self.opening:
            with self.wslock:
                if self.opening:
                    self.early.append(body)
                    return
            self.feed_ws(body)
        elif kind == WSMSG and self.ws is not None:
            self.feed_ws(body)
        elif kind == WSCLOSE and self.ws is not None:
            self._ws_done(notify=False)

    def feed_ws(self, body):
        if self.ws is not None:
            try:
                self.ws.send(body)
            except OSError:
                self._ws_done()

    def _pair(self):
        a, b = socket.socketpair()
        threading.Thread(target=self._serve_quiet, args=(b,), daemon=True).start()
        return a

    def _serve_quiet(self, sock):
        try:
            self.serve(sock)
        except Exception:
            pass
        finally:
            try:
                sock.close()
            except OSError:
                pass

    @staticmethod
    def _request_bytes(method, path, headers, body, extra=()):
        lines = ["%s %s HTTP/1.1" % (method, path), "Host: relay"]
        for k, v in (headers or {}).items():
            if str(k).lower() in FORWARD_HEADERS and "\r" not in str(v) and "\n" not in str(v):
                lines.append("%s: %s" % (k, v))
        lines += list(extra)
        return ("\r\n".join(lines) + "\r\n\r\n").encode() + body

    def _request(self, rid, rest):
        h, body = _head_body(rest)
        status, ctype, out = 400, "application/json", b'{"error":"bad relayed request"}'
        p = str((h or {}).get("p") or "")
        if h and isinstance(h.get("m"), str) and p.startswith("/") and " " not in p:
            a = self._pair()
            try:
                a.settimeout(120)
                a.sendall(self._request_bytes(h["m"].upper(), p, h.get("h"), body,
                                              ("Content-Length: %d" % len(body), "Connection: close")))
                r = http.client.HTTPResponse(a)
                r.begin()
                status, ctype, out = r.status, r.getheader("Content-Type") or "application/json", r.read()
            except (OSError, http.client.HTTPException) as e:
                status, out = 502, json.dumps({"error": "helper: %s" % e}).encode()
            finally:
                a.close()
        self.send(bytes([RES]) + rid + json.dumps({"s": status, "t": ctype}).encode() + b"\n" + out)

    def _live(self, rest):
        h, _ = _head_body(rest + b"\n")
        p = str((h or {}).get("p") or "")
        if p != RELAY_WS_PATH:
            self.opening = False
            self.send(bytes([WSCLOSE]) + json.dumps({"s": 404, "error": "not found"}).encode())
            return
        a = self._pair()
        try:
            key = base64.b64encode(os.urandom(16)).decode()
            a.sendall(self._request_bytes("GET", p, h.get("h"), b"", (
                "Upgrade: websocket", "Connection: Upgrade", "Sec-WebSocket-Key: " + key, "Sec-WebSocket-Version: 13")))
            status, hdrs, extra = read_head(a)
            if status != 101:
                n = int(hdrs.get("content-length") or 0)
                while len(extra) < n:
                    c = a.recv(n - len(extra))
                    if not c:
                        break
                    extra += c
                try:
                    err = json.loads(extra[:n] or b"{}")
                except ValueError:
                    err = {}
                a.close()
                self.opening = False
                self.send(bytes([WSCLOSE]) + json.dumps({"s": status, "error": err.get("error"),
                                                          "code": err.get("code")}).encode())
                return
            self.ws = WSConn(a, client=True, rest=extra)
        except OSError:
            a.close()
            self.opening = False
            self.send(bytes([WSCLOSE]) + b'{"s":502,"error":"helper did not answer"}')
            return
        self.send(bytes([WSOK]))
        ws = self.ws
        with self.wslock:
            for body in self.early:
                self.feed_ws(body)
            self.early, self.opening = [], False
        try:
            while True:
                m = ws.recv()
                if m is None:
                    break
                self.send(bytes([WSMSG]) + m[1])
        except (EOFError, OSError):
            pass
        if self.ws is ws:
            self._ws_done()

    def _ws_done(self, notify=True):
        ws, self.ws = self.ws, None
        if ws is not None:
            ws.close()
            if notify and not self.closed:
                self.send(bytes([WSCLOSE]) + b'{"s":0}')

    def close(self, notify=False):
        if self.closed:
            return
        self.closed = True
        self._ws_done(notify=False)
        if notify:
            self.link.close_stream(self.sid)


# ─────────────────────────────── the link to the relay ───────────────────────────────

class RelayLink:
    """The helper's one outbound WebSocket to the relay. run() never returns (a daemon thread): it connects,
    serves streams, and reconnects with backoff (relay/README.md: 1 s doubling to 60 s with jitter, reset after 5 minutes
    up; a refused hello (4001) waits 10 minutes, another helper holding the id (4009) at least 30 s)."""

    def __init__(self, base, mac_pub, dh, serve, version="", log=None, connect=None):
        """`dh(pub)` = X25519(the Mac's private key M, pub) (roof-seal); M itself never leaves roofkeys."""
        self.base, self.mac_pub, self.dh, self.serve, self.version = base, mac_pub, dh, serve, version
        self.macid = mac_id(mac_pub)
        self.log = log or (lambda s: None)
        self.connect_fn = connect or WSConn.connect
        self.ws = None
        self.streams = {}
        self.lock = threading.Lock()
        self.connected = threading.Event()
        self.stop = threading.Event()
        self.pending = {}         # push id → [Event, result]
        self.push_seq = 0
        self.last_error = None
        self.since = None
        self.push_ok = False      # the relay said it holds an APNs key ("ready".push)

    @property
    def url(self):
        return self.base + "/v1/mac"

    def status(self):
        return {"host": advertised(self.base), "connected": self.connected.is_set(), "error": self.last_error,
                "push": self.push_ok}

    def run(self):
        delay = 1.0
        while not self.stop.is_set():
            started = time.time()
            code = None
            try:
                ws = self.connect_fn(self.url, {"X-Roof-Mac": self.macid, "User-Agent": "roof-bridge/" + self.version})
                self.ws = ws
                self._hello(ws)
                self.since, self.last_error = time.time(), None
                self.connected.set()
                self.log("relay: connected to %s as %s" % (advertised(self.base), self.macid))
                self._pump(ws)
            except (OSError, EOFError, ValueError) as e:
                self.last_error = str(e)[:200]
            finally:
                code = self.ws.close_code if self.ws is not None else None
                self._down()
            if self.stop.is_set():
                break
            if time.time() - started > 300:
                delay = 1.0
            wait = delay * (0.75 + random.random() / 2)
            if code == 4001:     # the relay refused our proof of M: retrying in a loop won't help
                wait, self.last_error = 600.0, "relay refused the hello (4001)"
            elif code == 4009:   # another helper on this Mac holds the connection
                wait, self.last_error = max(wait, 30.0), "another helper holds this Mac's relay connection (4009)"
            self.log("relay: down (%s); retrying in %.0f s" % (self.last_error or "closed", wait))
            self.stop.wait(wait)
            delay = min(60.0, delay * 2)

    def _hello(self, ws):
        """challenge → hello (proof of M) → ready. Raises OSError when the relay refuses."""
        ws.sock.settimeout(15)
        m = ws.recv()
        if m is None or m[0] != 0x1:
            raise OSError("relay closed before its challenge")
        ch = json.loads(m[1])
        if ch.get("type") != "challenge":
            raise OSError("relay sent %s, not a challenge" % str(ch.get("type"))[:20])
        e, n = unb64u(ch.get("e")), unb64u(ch.get("n"))
        if len(e) != 32 or len(n) < 16:
            raise OSError("bad challenge")
        proof = hello_proof(self.dh(e), n, self.macid)
        ws.send_text(json.dumps({"type": "hello", "v": PROTOCOL, "mk": b64u(self.mac_pub), "proof": b64u(proof)}))
        m = ws.recv()
        if m is None:
            raise OSError("relay refused the hello")
        r = json.loads(m[1]) if m[0] == 0x1 else {}
        if r.get("type") != "ready":
            raise OSError("relay refused: %s" % (r.get("code") or r.get("type") or "?"))
        self.push_ok = bool(r.get("push"))
        ws.sock.settimeout(None)

    def _down(self):
        self.connected.clear()
        ws, self.ws = self.ws, None
        if ws is not None:
            ws.close()
        with self.lock:
            streams, self.streams = list(self.streams.values()), {}
            pend, self.pending = list(self.pending.values()), {}
        for s in streams:
            s.close()
        for ev, res in pend:
            res[:] = [0, "relay disconnected"]
            ev.set()

    def _keepalive(self, ws):
        while self.ws is ws and not self.stop.wait(25):
            try:
                ws.ping()
            except OSError:
                return

    def _pump(self, ws):
        threading.Thread(target=self._keepalive, args=(ws,), daemon=True).start()
        while True:
            m = ws.recv()
            if m is None:
                return
            op, data = m
            if op == 0x1:
                self._control(data)
            elif len(data) >= 4:
                sid = struct.unpack("!I", data[:4])[0]
                with self.lock:
                    s = self.streams.get(sid)
                if s is not None:
                    s.feed(data[4:])

    def _control(self, data):
        try:
            j = json.loads(data)
        except ValueError:
            return
        t = j.get("type")
        if t == "open":
            sid = int(j.get("stream") or 0)
            with self.lock:
                old = self.streams.pop(sid, None)
                self.streams[sid] = Stream(self, sid, self.serve)
            if old:
                old.close()
        elif t == "close":
            with self.lock:
                s = self.streams.pop(int(j.get("stream") or 0), None)
            if s:
                s.close()
        elif t in ("warn", "error"):
            self.log("relay %s: %s" % (t, str(j.get("code") or "")[:40]))
        elif t in ("push_result", "push-result"):
            with self.lock:
                p = self.pending.pop(str(j.get("id")), None)
            if p:
                p[1][:] = [int(j.get("status") or 0), str(j.get("reason") or "")]
                p[0].set()

    def send_stream(self, sid, message):
        ws = self.ws
        if ws is None:
            return
        head = struct.pack("!I", sid)
        try:
            for part in chunks(message):
                ws.send(head + part)
        except OSError:
            pass

    def close_stream(self, sid):
        with self.lock:
            self.streams.pop(sid, None)
        ws = self.ws
        if ws is not None:
            try:
                ws.send_text(json.dumps({"type": "close", "stream": sid}))
            except OSError:
                pass

    def push(self, token, env, kind, sealed, category="", timeout=15):
        """Send one alert through the relay: (APNs status, reason); (0, why) when the relay is down or silent.
        kind "needsYou" | "finished" (the relay shows only "A session needs you" / "… finished"), category QUESTION /
        QUESTION_RISKY or "", sealed = the real text for the phone's Notification Service Extension."""
        ws = self.ws
        if ws is None or not self.connected.is_set():
            return 0, "relay not connected"
        ev, res = threading.Event(), []
        with self.lock:
            self.push_seq += 1
            pid = "p%d" % self.push_seq
            self.pending[pid] = (ev, res)
        msg = {"type": "push", "id": pid, "token": token.lower(), "env": env, "kind": kind, "sealed": sealed}
        if category:
            msg["category"] = category
        try:
            ws.send_text(json.dumps(msg))
        except OSError as e:
            with self.lock:
                self.pending.pop(pid, None)
            return 0, str(e)
        if not ev.wait(timeout):
            with self.lock:
                self.pending.pop(pid, None)
            return 0, "no answer from the relay"
        return res[0], res[1]
