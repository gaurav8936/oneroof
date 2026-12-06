"""roofkeys · LAB-2776 / 2777 / 2778 · per-device keys, sealed frames, paired devices and the audit log (helper 0.8.0).

The direct path between the One Roof iPhone app and this Mac, without a shared token:

* Pairing v2: the QR carries the Mac's long-term X25519 public key (M) and a one-time code (10 minutes, single use).
  The phone makes its own key (D) and sends {code, D, name} sealed to M; a valid code is the Mac's consent (it only
  ever travels in the QR on this Mac's screen), so the device is added at once and shows in `roof-phone devices`.
* Sessions: a Noise-KK-like handshake (four X25519 agreements, HKDF-SHA256) gives a session id and two keys, one per
  direction, valid an hour. Every HTTP request is one sealed POST to /api/s that carries the real method, path and
  body inside; every WebSocket message is sealed with keys made fresh for that connection. ChaCha20-Poly1305 with
  counter nonces; requests use a sliding replay window, WebSockets an implicit in-order counter.
* Revoking a device drops its sessions and closes its WebSockets at once (the helper watches the devices file, so a
  revoke from `roof-phone revoke` in another process takes effect within a second).
* Every phone action goes to an append-only JSON-lines audit log (rotated at 5 MB).

Byte-level format: bridge/README.md § "0.8.0 · Keys, revoke, audit". X25519 and ChaCha20-Poly1305 come from the
roof-seal co-process (bridge/seal/roof-seal.swift, CryptoKit, the same code the phone runs); HKDF is here.
Standard library only (Python 3.9). Never logs or prints a key, a code or a token.
"""
import base64
import fcntl
import hashlib
import hmac
import json
import os
import secrets
import struct
import subprocess
import threading
import time

PROTO = "oneroof/2"
CODE_TTL = 600            # a pairing code lives 10 minutes
SESSION_TTL = 3600        # a session key lives an hour; the phone makes a new one when it is refused
SESSIONS_PER_DEVICE = 8   # the oldest goes when a phone opens a ninth
WINDOW = 1024             # requests may arrive out of order (the phone tries several addresses at once)
CLOCK_SKEW = 300          # a handshake's timestamp must be within 5 minutes of the Mac's clock
AUDIT_MAX = 5 << 20       # audit.log rotates to audit.log.1 at 5 MB
TEXT_MAX = 80             # never more than 80 characters of typed text in the audit log
ZERO_NONCE = b"\0" * 12


class KeysError(Exception):
    """A refusal the phone sees: (HTTP status, code, message)."""

    def __init__(self, status, code, message):
        Exception.__init__(self, message)
        self.status, self.code = status, code


def b64u(b):
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def unb64u(s):
    s = (s or "").strip()
    return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))


def hkdf(ikm, salt, info, n):
    """RFC 5869 HKDF-SHA256 (CryptoKit's HKDF<SHA256> on the phone gives the same bytes)."""
    prk = hmac.new(salt or b"\0" * 32, ikm, hashlib.sha256).digest()
    out, t, i = b"", b"", 1
    while len(out) < n:
        t = hmac.new(prk, t + info + bytes([i]), hashlib.sha256).digest()
        out += t
        i += 1
    return out[:n]


def nonce(counter):
    """12-byte ChaCha20-Poly1305 nonce: 4 zero bytes, then the counter as a big-endian uint64."""
    return b"\0\0\0\0" + struct.pack("!Q", counter)


def device_id(pub):
    """A device's id: the first 12 hex digits of SHA-256 of its public key (the same phone re-pairing keeps it)."""
    return hashlib.sha256(pub).hexdigest()[:12]


# MARK: roof-seal, the CryptoKit co-process

def find_seal(here):
    """The roof-seal binary: $ROOF_SEAL, next to the helper (installed), or bridge/seal/roof-seal (a checkout)."""
    for p in (os.environ.get("ROOF_SEAL"), os.path.join(here, "roof-seal"), os.path.join(here, "seal", "roof-seal")):
        if p and os.path.isfile(p) and os.access(p, os.X_OK):
            return p
    return None


PUSH_LABEL = (PROTO + " push").encode()


def seal_box(seal, dpub, pt, label=PUSH_LABEL):
    """An anonymous box to a device key (as pairing v2, the other way round): a fresh E per message."""
    epriv, epub = seal.keygen()
    k = hkdf(seal.dh(epriv, dpub), epub + dpub, label, 32)
    return b64u(epub + seal.seal(k, ZERO_NONCE, label, pt))


def open_box(seal, dpriv, dpub, box, label=PUSH_LABEL):
    """The other end of seal_box (tests; the phone does this in Swift). None when it does not open."""
    raw = unb64u(box)
    if len(raw) < 32 + 16:
        return None
    epub = raw[:32]
    k = hkdf(seal.dh(dpriv, epub), epub + dpub, label, 32)
    return seal.open(k, ZERO_NONCE, label, raw[32:])


class SealError(Exception):
    pass


class Seal:
    """One long-lived `roof-seal serve`: a JSON line in, a JSON line out, one at a time (a lock), restarted if it dies."""

    def __init__(self, path):
        self.path = path
        self.lock = threading.Lock()
        self.proc = None

    def _start(self):
        self.proc = subprocess.Popen([self.path, "serve"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=subprocess.DEVNULL, bufsize=0)

    def call(self, req):
        line = (json.dumps(req) + "\n").encode()
        with self.lock:
            for attempt in (0, 1):
                if self.proc is None or self.proc.poll() is not None:
                    self._start()
                try:
                    self.proc.stdin.write(line)
                    self.proc.stdin.flush()
                    out = self.proc.stdout.readline()
                    if out:
                        break
                except (BrokenPipeError, OSError):
                    pass
                self.proc.kill()
                self.proc.wait()
                self.proc = None
            else:
                raise SealError("roof-seal is not answering")
        j = json.loads(out)
        if "error" in j:
            raise SealError(j["error"])
        return j

    def ping(self):
        return self.call({"op": "ping"}).get("ok") is True

    def keygen(self):
        j = self.call({"op": "keygen"})
        return base64.b64decode(j["priv"]), base64.b64decode(j["pub"])

    def pub(self, priv):
        return base64.b64decode(self.call({"op": "pub", "priv": base64.b64encode(priv).decode()})["pub"])

    def dh(self, priv, pub):
        return base64.b64decode(self.call({"op": "dh", "priv": base64.b64encode(priv).decode(),
                                           "pub": base64.b64encode(pub).decode()})["shared"])

    def seal(self, key, nonce_, aad, pt):
        e = lambda b: base64.b64encode(b).decode()
        return base64.b64decode(self.call({"op": "seal", "key": e(key), "nonce": e(nonce_), "aad": e(aad), "pt": e(pt)})["ct"])

    def open(self, key, nonce_, aad, ct):
        """The plaintext, or None when the tag does not verify."""
        e = lambda b: base64.b64encode(b).decode()
        try:
            return base64.b64decode(self.call({"op": "open", "key": e(key), "nonce": e(nonce_), "aad": e(aad), "ct": e(ct)})["pt"])
        except SealError as x:
            if str(x) == "auth":
                return None
            raise

    def close(self):
        with self.lock:
            if self.proc:
                for f in (self.proc.stdin, self.proc.stdout):
                    try:
                        f.close()
                    except OSError:
                        pass
                try:
                    self.proc.wait(2)
                except subprocess.TimeoutExpired:
                    self.proc.kill()
            self.proc = None


# MARK: files shared with roof-phone (another process): a lock file, read-modify-write

class Locked:
    """A JSON file several processes edit: flock on <path>.lock around each read-modify-write; writes are atomic."""

    def __init__(self, path, default):
        self.path, self.default = path, default

    def read(self):
        try:
            with open(self.path) as f:
                return json.load(f)
        except (OSError, ValueError):
            return json.loads(json.dumps(self.default))

    def write(self, obj):
        os.makedirs(os.path.dirname(self.path), exist_ok=True)
        tmp = "%s.%d.tmp" % (self.path, os.getpid())
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w") as f:
            json.dump(obj, f, indent=1)
        os.replace(tmp, self.path)

    def edit(self, fn):
        """fn(obj) changes obj in place and returns a result; the file is written back."""
        os.makedirs(os.path.dirname(self.path), exist_ok=True)
        with open(self.path + ".lock", "a") as lk:
            fcntl.flock(lk, fcntl.LOCK_EX)
            try:
                obj = self.read()
                out = fn(obj)
                self.write(obj)
                return out
            finally:
                fcntl.flock(lk, fcntl.LOCK_UN)

    def mtime(self):
        try:
            return os.stat(self.path).st_mtime_ns
        except OSError:
            return 0


class ReplayWindow:
    """Accepts each counter once: anything newer than the highest seen, or up to WINDOW behind it and not seen yet."""

    def __init__(self, size=WINDOW):
        self.size, self.top, self.bits = size, 0, 0
        self.lock = threading.Lock()

    def accept(self, n):
        with self.lock:
            if n <= 0:
                return False
            if n > self.top:
                self.bits = ((self.bits << (n - self.top)) | 1) & ((1 << self.size) - 1)
                self.top = n
                return True
            off = self.top - n
            if off >= self.size or (self.bits >> off) & 1:
                return False
            self.bits |= 1 << off
            return True


class Session:
    """One handshake's keys: requests in with c2s, answers out with s2c; WebSockets derive their own pair."""

    def __init__(self, sid, device, c2s, s2c, ttl=SESSION_TTL):
        self.sid, self.device, self.c2s, self.s2c = sid, device, c2s, s2c
        self.expires = time.time() + ttl
        self.window = ReplayWindow()
        self.channels = set()
        self.lock = threading.Lock()

    def channel_keys(self, channel):
        """(phone→Mac key, Mac→phone key) for one WebSocket; `channel` is 16 random bytes the phone picks."""
        okm = hkdf(self.c2s + self.s2c, channel, (PROTO + " ws").encode(), 64)
        return okm[:32], okm[32:]


class Channel:
    """One direction of a sealed WebSocket: an implicit counter from 0 (TCP keeps order, so a replayed, dropped or
    reordered message fails its tag)."""

    def __init__(self, seal, key, aad):
        self.seal, self.key, self.aad, self.n = seal, key, aad, 0
        self.lock = threading.Lock()

    def seal_msg(self, kind, payload):
        with self.lock:
            ct = self.seal.seal(self.key, nonce(self.n), self.aad, bytes([kind]) + payload)
            self.n += 1
        return ct

    def open_msg(self, ct):
        with self.lock:
            pt = self.seal.open(self.key, nonce(self.n), self.aad, ct)
            if pt is None or not pt:
                raise KeysError(400, "seal", "bad sealed frame")
            self.n += 1
        return pt[0], pt[1:]


# MARK: the Mac's side

class Keys:
    """Everything keys-mode on this Mac. Paths: the Mac key next to the token, the rest in the helper folder."""

    def __init__(self, helper_dir, key_path, seal_path):
        self.helper_dir, self.key_path = helper_dir, key_path
        self.seal = Seal(seal_path) if seal_path else None
        self.devices = Locked(os.path.join(helper_dir, "paired-devices.json"), {"devices": []})
        self.codes = Locked(os.path.join(helper_dir, "pair-codes.json"), {"codes": []})
        self.audit_path = os.path.join(helper_dir, "audit.log")
        self.sessions = {}          # sid → Session
        self.sockets = {}           # device id → set of live WebSocket sockets (closed on revoke)
        self.seen_eph = {}          # handshake ephemeral keys seen lately → expiry (a replayed handshake is refused)
        self.lock = threading.Lock()
        self.audit_lock = threading.Lock()
        self._mac = None
        self._known = None          # (mtime, {id: device}) cache of the devices file
        self.reason = None          # why keys mode is off, for /api/hello

    # -- availability and the Mac's key --

    def available(self):
        if self.seal is None:
            self.reason = "roof-seal is not installed (install.sh builds it with swiftc)"
            return False
        try:
            if not self.seal.ping():
                raise SealError("no ping")
            self.mac_key()
            self.reason = None
            return True
        except (SealError, OSError, ValueError) as e:
            self.reason = "roof-seal failed: %s" % e
            return False

    def mac_key(self):
        """(private, public): made on first use, kept 0600 next to the bridge token."""
        if self._mac:
            return self._mac
        os.makedirs(os.path.dirname(self.key_path), exist_ok=True)
        with open(self.key_path + ".lock", "a") as lk:
            fcntl.flock(lk, fcntl.LOCK_EX)
            try:
                try:
                    with open(self.key_path) as f:
                        j = json.load(f)
                    self._mac = (unb64u(j["priv"]), unb64u(j["pub"]))
                except (OSError, ValueError, KeyError):
                    priv, pub = self.seal.keygen()
                    fd = os.open(self.key_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
                    with os.fdopen(fd, "w") as f:
                        json.dump({"v": 2, "priv": b64u(priv), "pub": b64u(pub)}, f)
                    self._mac = (priv, pub)
            finally:
                fcntl.flock(lk, fcntl.LOCK_UN)
        return self._mac

    def mac_pub(self):
        return self.mac_key()[1]

    # -- pairing codes (roof-phone pair makes them; the helper uses them up) --

    def new_code(self, ttl=CODE_TTL, now=None):
        now = time.time() if now is None else now
        code = secrets.token_urlsafe(16)
        h = hashlib.sha256(code.encode()).hexdigest()

        def add(o):
            o["codes"] = [c for c in o.get("codes", []) if c.get("exp", 0) > now] + [{"h": h, "exp": now + ttl}]
        self.codes.edit(add)
        return code

    def code_used(self, code):
        """True once the code has been used (roof-phone pair waits for this)."""
        h = hashlib.sha256(code.encode()).hexdigest()
        return not any(c.get("h") == h for c in self.codes.read().get("codes", []))

    def consume_code(self, code, now=None):
        now = time.time() if now is None else now
        h = hashlib.sha256((code or "").encode()).hexdigest()

        def use(o):
            live = [c for c in o.get("codes", []) if c.get("exp", 0) > now]
            hit = any(hmac.compare_digest(c.get("h", ""), h) for c in live)
            o["codes"] = [c for c in live if c.get("h") != h]
            return hit
        return self.codes.edit(use)

    # -- paired devices --

    def known(self):
        """{id: device} from the devices file, re-read when it changes (a revoke from roof-phone in another process)."""
        m = self.devices.mtime()
        if self._known is None or self._known[0] != m:
            ds = {d["id"]: d for d in self.devices.read().get("devices", []) if d.get("id")}
            self._known = (m, ds)
            self._drop_unknown(ds)
        return self._known[1]

    def _drop_unknown(self, ds):
        with self.lock:
            for sid in [s for s, v in self.sessions.items() if v.device not in ds]:
                del self.sessions[sid]
            gone = [d for d in self.sockets if d not in ds]
            socks = [s for d in gone for s in self.sockets.pop(d)]
        for s in socks:
            _shut(s)

    def list_devices(self):
        return sorted(self.known().values(), key=lambda d: d.get("added", 0))

    def find(self, who):
        """A device by id (or a unique id prefix of 4+) or by name (case-insensitive)."""
        ds = self.list_devices()
        hits = [d for d in ds if d["id"] == who] or [d for d in ds if len(who) >= 4 and d["id"].startswith(who)] \
            or [d for d in ds if d.get("name", "").lower() == (who or "").lower()]
        if len(hits) > 1:
            raise KeysError(409, "ambiguous", "more than one device matches %r: use its id" % who)
        return hits[0] if hits else None

    def add_device(self, pub, name, addr, now=None):
        now = time.time() if now is None else now
        did = device_id(pub)
        name = (name or "iPhone").strip()[:60] or "iPhone"

        def add(o):
            ds = [d for d in o.get("devices", []) if d.get("id") != did]
            ds.append({"id": did, "name": name, "pub": b64u(pub), "added": now, "lastSeen": now, "lastAddr": addr})
            o["devices"] = ds
        self.devices.edit(add)
        return did

    def revoke(self, who):
        """Remove a device; its sessions and WebSockets end now. Returns the removed device, or None."""
        d = self.find(who)
        if d is None:
            return None
        self.devices.edit(lambda o: o.__setitem__("devices", [x for x in o.get("devices", []) if x.get("id") != d["id"]]))
        self.known()
        return d

    def touch(self, did, addr, now=None):
        """Last seen / last address: written at most once a minute per device (and on every address change)."""
        now = time.time() if now is None else now
        d = self.known().get(did)
        if d is None or (now - d.get("lastSeen", 0) < 60 and d.get("lastAddr") == addr):
            return

        def upd(o):
            for x in o.get("devices", []):
                if x.get("id") == did:
                    x["lastSeen"], x["lastAddr"] = now, addr
        self.devices.edit(upd)

    # -- pair v2: POST /api/pair --

    def pair(self, body, addr):
        """{v:2, e, box} → the new device's id. box = seal({code, device, name}) with a key from DH(e, M)."""
        if not self.available():
            raise KeysError(503, "no_keys", "keys are not available on this Mac (%s)" % self.reason)
        try:
            e = unb64u(body.get("e"))
            box = unb64u(body.get("box"))
        except (ValueError, TypeError):
            raise KeysError(400, "bad", "bad pairing request")
        if len(e) != 32:
            raise KeysError(400, "bad", "bad pairing request")
        priv, mpub = self.mac_key()
        k = hkdf(self.seal.dh(priv, e), e + mpub, (PROTO + " pair").encode(), 32)
        pt = self.seal.open(k, ZERO_NONCE, (PROTO + " pair").encode(), box)
        if pt is None:
            raise KeysError(400, "seal", "the pairing request was not sealed to this Mac's key: scan its code again")
        try:
            j = json.loads(pt)
            dpub = unb64u(j["device"])
        except (ValueError, KeyError, TypeError):
            raise KeysError(400, "bad", "bad pairing request")
        if len(dpub) != 32:
            raise KeysError(400, "bad", "bad device key")
        if not self.consume_code(j.get("code")):
            raise KeysError(403, "code", "that pairing code has expired or was already used: run roof-phone pair again")
        did = self.add_device(dpub, j.get("name"), addr)
        return did, (j.get("name") or "iPhone").strip()[:60]

    # -- LAB-2807 (0.9.0): an alert sealed to one phone's device key, for the relay's alert server --

    def seal_push(self, did, obj):
        """b64u(E ‖ seal(k, zero nonce, "oneroof/2 push", JSON obj)), k = HKDF(DH(E, D), E ‖ D, "oneroof/2 push", 32):
        only the phone holding D (its Notification Service Extension) can read the alert. None for an unknown device."""
        d = self.known().get(did)
        if d is None or not self.available():
            return None
        dpub = unb64u(d.get("pub"))
        if len(dpub) != 32:
            return None
        return seal_box(self.seal, dpub, json.dumps(obj, separators=(",", ":")).encode())

    # -- the session handshake: POST /api/session-key --

    def handshake(self, body, addr, now=None):
        """Noise-KK-like. Phone: ephemeral E_p, static D. Mac: static M, ephemeral E_m.
            h0 = SHA256("oneroof/2 hs" ‖ D ‖ M ‖ E_p)
            proof = seal(HKDF(DH(E_p,M) ‖ DH(D,M), h0, "proof"), zero nonce, aad h0, {"ts": unix seconds})
            h1 = SHA256(h0 ‖ E_m ‖ sid)
            c2s ‖ s2c ‖ confirm = HKDF(DH(E_p,M) ‖ DH(D,M) ‖ DH(E_p,E_m) ‖ DH(D,E_m), h1, "oneroof/2 session", 96)
            reply confirm = seal(confirm, zero nonce, aad h1, "ok")"""
        now = time.time() if now is None else now
        if not self.available():
            raise KeysError(503, "no_keys", "keys are not available on this Mac (%s)" % self.reason)
        d = self.known().get(body.get("device") or "")
        if d is None:
            raise KeysError(401, "revoked", "this iPhone is not paired with this Mac (or was removed): pair again")
        try:
            ep = unb64u(body.get("e"))
            proof = unb64u(body.get("proof"))
        except (ValueError, TypeError):
            raise KeysError(400, "bad", "bad handshake")
        if len(ep) != 32:
            raise KeysError(400, "bad", "bad handshake")
        priv, mpub = self.mac_key()
        dpub = unb64u(d["pub"])
        h0 = hashlib.sha256((PROTO + " hs").encode() + dpub + mpub + ep).digest()
        es, ss = self.seal.dh(priv, ep), self.seal.dh(priv, dpub)
        pt = self.seal.open(hkdf(es + ss, h0, b"proof", 32), ZERO_NONCE, h0, proof)
        if pt is None:
            raise KeysError(401, "proof", "handshake proof does not verify")
        try:
            ts = float(json.loads(pt).get("ts"))
        except (ValueError, TypeError, AttributeError):
            raise KeysError(400, "bad", "bad handshake")
        if abs(ts - now) > CLOCK_SKEW:
            raise KeysError(401, "clock", "the iPhone's clock and the Mac's differ by more than 5 minutes")
        with self.lock:
            self.seen_eph = {k: v for k, v in self.seen_eph.items() if v > now}
            if ep in self.seen_eph:
                raise KeysError(401, "replay", "handshake replayed")
            self.seen_eph[ep] = now + 2 * CLOCK_SKEW
        em_priv, em = self.seal.keygen()
        sid = b64u(secrets.token_bytes(16))
        ee, se = self.seal.dh(em_priv, ep), self.seal.dh(em_priv, dpub)
        h1 = hashlib.sha256(h0 + em + sid.encode()).digest()
        okm = hkdf(es + ss + ee + se, h1, (PROTO + " session").encode(), 96)
        s = Session(sid, d["id"], okm[:32], okm[32:64])
        with self.lock:
            self.sessions = {k: v for k, v in self.sessions.items() if v.expires > now}
            mine = sorted((v for v in self.sessions.values() if v.device == d["id"]), key=lambda v: v.expires)
            for old in mine[:max(0, len(mine) - SESSIONS_PER_DEVICE + 1)]:
                self.sessions.pop(old.sid, None)
            self.sessions[sid] = s
        self.touch(d["id"], addr, now)
        confirm = self.seal.seal(okm[64:], ZERO_NONCE, h1, b"ok")
        return {"sid": sid, "e": b64u(em), "ttl": SESSION_TTL, "confirm": b64u(confirm)}

    def session(self, auth, now=None):
        """The live session for `Authorization: Roof <sid>`, or a KeysError (401 session / revoked)."""
        now = time.time() if now is None else now
        sid = auth[5:].strip() if auth.startswith("Roof ") else ""
        self.known()   # a revoke from roof-phone drops sessions here
        with self.lock:
            s = self.sessions.get(sid)
            if s is not None and s.expires <= now:
                del self.sessions[sid]
                s = None
        if s is None:
            raise KeysError(401, "session", "session expired: make a new one")
        return s

    def device(self, did):
        return self.known().get(did) or {"id": did, "name": "?"}

    # -- sealed HTTP: POST /api/s --

    def open_request(self, s, body):
        """body = seq (8 bytes) ‖ seal(c2s, nonce(seq), "oneroof/2 req " + sid, header JSON ‖ \\n ‖ inner body)
        → (seq, header dict, inner body)."""
        if len(body) < 8 + 16:
            raise KeysError(400, "seal", "bad sealed request")
        seq = struct.unpack("!Q", body[:8])[0]
        pt = self.seal.open(s.c2s, nonce(seq), ("%s req %s" % (PROTO, s.sid)).encode(), body[8:])
        if pt is None:
            raise KeysError(400, "seal", "bad sealed request")
        if not s.window.accept(seq):   # only after the tag verifies: a forged counter cannot move the window
            raise KeysError(409, "replay", "request replayed")
        head, _, inner = pt.partition(b"\n")
        try:
            h = json.loads(head)
        except ValueError:
            raise KeysError(400, "seal", "bad sealed request")
        if not isinstance(h, dict) or not isinstance(h.get("m"), str) or not str(h.get("p", "")).startswith("/"):
            raise KeysError(400, "seal", "bad sealed request")
        return seq, h, inner

    def seal_response(self, s, seq, status, ctype, data):
        """seal(s2c, nonce(request seq), "oneroof/2 res " + sid, {"s": status, "t": type} ‖ \\n ‖ body)."""
        pt = json.dumps({"s": status, "t": ctype}).encode() + b"\n" + data
        return self.seal.seal(s.s2c, nonce(seq), ("%s res %s" % (PROTO, s.sid)).encode(), pt)

    # -- sealed WebSockets --

    def open_channel(self, s, channel_b64):
        """(phone→Mac Channel, Mac→phone Channel) for a new WebSocket; a channel id is used once per session."""
        try:
            ch = unb64u(channel_b64)
        except (ValueError, TypeError):
            ch = b""
        if len(ch) != 16:
            raise KeysError(400, "bad", "bad channel id")
        with s.lock:
            if ch in s.channels:
                raise KeysError(409, "replay", "channel replayed")
            s.channels.add(ch)
        kc, ks = s.channel_keys(ch)
        aad = ("%s ws %s" % (PROTO, s.sid)).encode()
        return Channel(self.seal, kc, aad), Channel(self.seal, ks, aad)

    def hold_socket(self, did, sock):
        with self.lock:
            self.sockets.setdefault(did, set()).add(sock)

    def drop_socket(self, did, sock):
        with self.lock:
            self.sockets.get(did, set()).discard(sock)

    def watch(self, stop=None, every=1.0):
        """Background: re-read the devices file every second so a revoke from roof-phone closes WebSockets at once."""
        while not (stop and stop.is_set()):
            try:
                self.known()
            except Exception:
                pass
            time.sleep(every)

    # -- the audit log --

    def audit(self, action, device=None, addr="", session="", summary="", now=None):
        """One JSON line per phone action. `summary` is cut to 80 characters; never a key, code or token."""
        rec = {"ts": round(time.time() if now is None else now, 3), "device": (device or {}).get("id", "token"),
               "name": (device or {}).get("name", "token pairing"), "addr": addr or "", "action": action,
               "session": session or "", "summary": _cut(summary)}
        line = json.dumps(rec, ensure_ascii=False) + "\n"
        with self.audit_lock:
            os.makedirs(self.helper_dir, exist_ok=True)
            try:
                if os.path.getsize(self.audit_path) + len(line) > AUDIT_MAX:
                    os.replace(self.audit_path, self.audit_path + ".1")
            except OSError:
                pass
            fd = os.open(self.audit_path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
            with os.fdopen(fd, "a") as f:
                f.write(line)

    def read_audit(self, limit=100):
        """The newest `limit` records, newest first (this file, then audit.log.1 when that is not enough)."""
        out = []
        for p in (self.audit_path, self.audit_path + ".1"):
            try:
                with open(p) as f:
                    lines = f.readlines()
            except OSError:
                continue
            for ln in reversed(lines):
                try:
                    out.append(json.loads(ln))
                except ValueError:
                    continue
                if len(out) >= limit:
                    return out
        return out


def _cut(s):
    s = " ".join(str(s or "").split())
    return s if len(s) <= TEXT_MAX else s[:TEXT_MAX - 1] + "…"


def _shut(sock):
    import socket as _socket
    try:
        sock.shutdown(_socket.SHUT_RDWR)
    except OSError:
        pass
