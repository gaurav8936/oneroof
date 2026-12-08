"""roof-bridge 0.10.0 · Files (LAB-2825, LAB-2826, LAB-2827): the files a session made, for the phone to list and open.

Found three ways, every one read-only:
  agent   a path the agent wrote or named in its transcript (any folder: ~/Downloads, /tmp, the repo)
  folder  a new document under the session's folder (made after the session started; scripts the agent ran)
  shared  `roof-share <file>`: the agent (or you) sent it to the phone on purpose; this one also sends an alert

Only files made or changed after the session started count (a PDF the agent merely read is not its artifact), and only
document kinds (PDF, sheets, docs, slides, images, media, archives); text kinds (md, txt, json, html, …) only when shared.
Never served: anything under a secrets folder or with a secret-looking name, symlinks out of the found place, devices.
The phone reads a file in chunks (`content`), so it fits through the relay's 16 KB frames and survives a dropped link.
"""
import base64
import hashlib
import json
import os
import re
import stat
import subprocess
import threading
import time

HOME = os.path.expanduser("~")

KIND = {}
for _k, _exts in {
    "pdf": "pdf",
    "sheet": "xlsx xls xlsm csv tsv numbers ods",
    "doc": "docx doc pages rtf odt epub",
    "slides": "pptx ppt key odp",
    "image": "png jpg jpeg gif heic heif webp svg tiff tif bmp",
    "video": "mp4 mov m4v webm",
    "audio": "mp3 m4a wav aac flac",
    "archive": "zip",
}.items():
    for _e in _exts.split():
        KIND[_e] = _k
TEXT_KIND = {"md": "text", "markdown": "text", "txt": "text", "log": "text", "json": "data", "yaml": "data",
             "yml": "data", "html": "web", "htm": "web", "ipynb": "data", "xml": "data"}   # shared only
ALL_EXT = sorted(set(KIND) | set(TEXT_KIND), key=len, reverse=True)
MIME = {"pdf": "application/pdf", "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif",
        "heic": "image/heic", "webp": "image/webp", "svg": "image/svg+xml", "csv": "text/csv", "md": "text/markdown",
        "txt": "text/plain", "json": "application/json", "html": "text/html", "mp4": "video/mp4", "mov": "video/quicktime",
        "mp3": "audio/mpeg", "m4a": "audio/mp4", "zip": "application/zip",
        "xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "pptx": "application/vnd.openxmlformats-officedocument.presentationml.presentation"}

SKIP_DIRS = {"node_modules", ".git", ".worktrees", "build", ".build", "DerivedData", "__pycache__", ".venv", "venv",
             "Pods", ".next", ".nuxt", "coverage", ".cache", "target", ".gradle", ".terraform", "site-packages",
             "xcuserdata", ".swiftpm", ".idea", ".vscode", "vendor"}
# Never listed or served, whatever the agent wrote (keys, tokens, mail, the agents' own homes).
BLOCKED_DIRS = [os.path.join(HOME, p) for p in (".ssh", ".gnupg", ".aws", ".config", ".kube", ".docker", ".netrc",
                                                  "Library/Keychains", "Library/Mail", "Library/Messages",
                                                  "Library/Cookies", "Library/Application Support/One Roof",
                                                  "Library/Developer")]
_BLOCKED_LOW = [d.lower() for d in BLOCKED_DIRS]
# Not the agent's work: images you pasted into a session (One Roof's paste folder) and the phone's own uploads.
INPUT_DIRS = [os.path.join(HOME, "Library/Caches/OneRoof")]
BLOCKED_PART = re.compile(r"(^|/)(access_?admin|\.claude[^/]*|\.codex[^/]*|\.kimi[^/]*|\.gemini[^/]*|secrets?)(/|$)", re.I)
BLOCKED_NAME = re.compile(r"(\.p8|\.p12|\.pfx|\.pem|\.key|\.keychain(-db)?|\.kdbx|\.env(\..*)?|id_rsa.*|id_ed25519.*|"
                          r"\.netrc|\.npmrc|\.pypirc|(^|[_.-])keys?\.(json|txt|ya?ml|csv))$|"
                          r"(^|[_.-])(secrets?|tokens?|credentials?|passwords?|passwd|api[_.-]?keys?|private[_.-]?keys?|"
                          r"service[_.-]?account|session[_.-]?cookies?)([_.-]|$)", re.I)

FOLDER_MAX_VISIT = 6000   # directory entries looked at per folder scan
FOLDER_DEPTH = 5
LIST_MAX = 300
TRANSCRIPT_READ_MAX = 64 << 20   # bytes read per pass (a long transcript is read over several passes)
CHUNK_DEFAULT = 384 << 10
CHUNK_MAX = 1 << 20
RELAY_FILE_MAX = 25 << 20        # through the relay (16 KB frames, 50 MB a day per Mac); direct and Tailscale: no cap
FILE_MAX = 500 << 20
SOURCE_RANK = {"shared": 0, "agent": 1, "folder": 2}
KNOWN_TTL = 6 * 3600     # a listed file can be fetched for 6 hours after it was last listed

_ext_alt = "|".join(re.escape(e) for e in ALL_EXT)
# A path: absolute, ~/…, or relative (resolved against the session's folder). No spaces (roof-share takes those).
PATH_RE = re.compile(r"(?:(?<=[\s\"'`(=:\[,>])|(?<=\\n)|(?<=\\t)|(?<=\\r)|^)((?:~/|/|\./|\.\./)?[A-Za-z0-9_@%+\-][^\s\"'`<>|;*?(){}\[\],\\]*?\.(?:"
                     + _ext_alt + r"))(?![A-Za-z0-9_])", re.I)


def ext_of(path):
    return os.path.splitext(path)[1][1:].lower()


def kind_of(path):
    e = ext_of(path)
    return KIND.get(e) or TEXT_KIND.get(e) or "other"


def blocked(real):
    """True for a path the phone must never get (secrets, the agents' homes, mail, keychains)."""
    low = real.lower()   # APFS is case-insensitive: ~/.Config is ~/.config, and realpath keeps the case it was given
    if any(low == d or low.startswith(d + os.sep) for d in _BLOCKED_LOW):
        return True
    return bool(BLOCKED_PART.search(real) or BLOCKED_NAME.search(os.path.basename(real)))


def file_id(real):
    return hashlib.sha256(real.encode("utf-8", "surrogateescape")).hexdigest()[:20]


def _home_tilde(p):
    return "~" + p[len(HOME):] if p == HOME or p.startswith(HOME + os.sep) else p


def describe(real, st, source, sid=None, note=""):
    return {"id": file_id(real), "name": os.path.basename(real), "path": _home_tilde(real), "ext": ext_of(real),
            "kind": kind_of(real), "mime": MIME.get(ext_of(real), "application/octet-stream"), "size": st.st_size,
            "modified": round(st.st_mtime, 3), "version": "%d-%d" % (st.st_size, st.st_mtime_ns),
            "source": source, "sid": sid, "note": note[:300]}


def check(path, since=None, shared=False):
    """(real path, stat) when `path` is a file the phone may see, else None. `since`: made or changed at or after
    (minus a minute). Text kinds only when shared."""
    try:
        p = os.path.expanduser(path)
        if not os.path.isabs(p):
            return None
        real = os.path.realpath(p)
        if blocked(real):
            return None
        e = ext_of(real)
        if e not in KIND and not (shared and e in TEXT_KIND):
            return None
        st = os.stat(real)
        if not stat.S_ISREG(st.st_mode) or st.st_size == 0 or st.st_size > FILE_MAX:
            return None
        if since and max(st.st_mtime, getattr(st, "st_birthtime", 0)) < since - 60:
            return None
        return real, st
    except (OSError, ValueError):
        return None


def paths_in_text(text, cwd=None):
    """Every artifact-looking path named in `text`, absolute (relative ones resolved against cwd)."""
    out = []
    for m in PATH_RE.finditer(text):
        p = m.group(1)
        if p.startswith("~/"):
            p = os.path.join(HOME, p[2:])
        elif not p.startswith("/"):
            if not cwd:
                continue
            p = os.path.normpath(os.path.join(cwd, p))
        out.append(p)
    return out


class TranscriptScan:
    """Paths named in one transcript, read incrementally (each pass reads only what was appended)."""

    def __init__(self):
        self.offset = 0
        self.ino = None
        self.paths = {}   # path → first seen offset (order)
        self.lock = threading.Lock()

    def feed(self, path, cwd):
        with self.lock:
            try:
                st = os.stat(path)
            except OSError:
                return list(self.paths)
            if st.st_ino != self.ino or st.st_size < self.offset:   # replaced or truncated: start again
                self.ino, self.offset, self.paths = st.st_ino, 0, {}
            if st.st_size > self.offset:
                with open(path, "rb") as f:
                    f.seek(self.offset)
                    data = f.read(min(st.st_size - self.offset, TRANSCRIPT_READ_MAX))
                end = data.rfind(b"\n") + 1   # only whole lines; the rest is read next time
                if end == 0 and len(data) == TRANSCRIPT_READ_MAX:
                    end = len(data)
                text = data[:end].decode("utf-8", "replace").replace("\\/", "/")
                for p in paths_in_text(text, cwd):
                    self.paths.setdefault(p, self.offset)
                self.offset += end
            return list(self.paths)


def folder_scan(root, since, max_visit=FOLDER_MAX_VISIT, depth=FOLDER_DEPTH, tracked=None):
    """[(real, stat)] of documents under root made or changed since `since`. Hidden and build folders skipped.
    `tracked(paths)` → the subset git tracks: those are dropped (a checkout or pull touches committed icons and
    screenshots; a file the agent made and committed is still found through its transcript)."""
    out, seen = [], 0
    if not root or not os.path.isdir(root):
        return out
    real_root = os.path.realpath(root)
    if real_root in ("/", HOME) or blocked(real_root):   # a session in ~ or / would scan everything: skip
        return out
    stack = [(real_root, 0)]
    while stack and seen < max_visit:
        d, lvl = stack.pop()
        try:
            it = os.scandir(d)
        except OSError:
            continue
        with it:
            for e in it:
                seen += 1
                if seen >= max_visit:
                    break
                name = e.name
                try:
                    if e.is_dir(follow_symlinks=False):
                        if lvl + 1 < depth and not name.startswith(".") and name not in SKIP_DIRS:
                            stack.append((e.path, lvl + 1))
                        continue
                    if not e.is_file(follow_symlinks=False) or ext_of(name) not in KIND:
                        continue
                    st = e.stat(follow_symlinks=False)
                    if max(st.st_mtime, getattr(st, "st_birthtime", 0)) < since - 60:
                        continue
                except OSError:
                    continue
                hit = check(e.path, since)
                if hit:
                    out.append(hit)
    if tracked and out:
        known = tracked([p for p, _ in out])
        out = [h for h in out if h[0] not in known]
    return out


# ───────────────────────────── the outbox (roof-share) ─────────────────────────────
def read_outbox(path):
    """Every share ever written: [{path, sid, cwd, note, at, n}] (n = line number, for the alert watcher)."""
    out = []
    try:
        with open(path, "rb") as f:
            for i, line in enumerate(f):
                try:
                    o = json.loads(line)
                except ValueError:
                    continue
                if isinstance(o, dict) and o.get("path"):
                    o["n"] = i
                    out.append(o)
    except OSError:
        pass
    return out


def write_share(outbox, path, sid="", cwd="", note=""):
    """roof-share's half: one JSON line. Returns the entry (with the real path) or raises ValueError."""
    real = os.path.realpath(os.path.expanduser(path))
    if not os.path.isfile(real):
        raise ValueError("no such file: %s" % path)
    if blocked(real):
        raise ValueError("refused: %s looks like a secret or sits in a private folder" % path)
    if ext_of(real) not in KIND and ext_of(real) not in TEXT_KIND:
        raise ValueError("not a file kind the phone opens (.%s)" % ext_of(real))
    if os.path.getsize(real) > FILE_MAX:
        raise ValueError("too large (500 MB max)")
    entry = {"path": real, "sid": sid or "", "cwd": os.path.realpath(cwd) if cwd else "", "note": (note or "")[:300],
             "at": round(time.time(), 3)}
    os.makedirs(os.path.dirname(outbox), exist_ok=True)
    fd = os.open(outbox, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
    with os.fdopen(fd, "a") as f:
        f.write(json.dumps(entry) + "\n")
    return entry


def under(path, root, fold=False):
    if fold:
        path, root = path.lower(), (root or "").lower()
    return bool(root) and (path == root or path.startswith(root.rstrip(os.sep) + os.sep))


def share_owner(entry, sessions):
    """The session a share belongs to: its sid, else the session whose folder holds the cwd (newest launch wins)."""
    ids = {s["sid"] for s in sessions}
    if entry.get("sid") in ids:
        return entry["sid"]
    cwd = entry.get("cwd") or os.path.dirname(entry.get("path") or "")
    best = None
    for s in sessions:
        root = s.get("root")
        if root and (under(cwd, root) or under(entry.get("path") or "", root)):
            if best is None or (s.get("launched") or 0) > (best.get("launched") or 0):
                best = s
    return best["sid"] if best else None


# ───────────────────────────── the index ─────────────────────────────
class Index:
    """The files per session, cached for `ttl` seconds; transcripts read incrementally across calls."""

    def __init__(self, outbox, ttl=15.0, tracked=None):
        self.outbox = outbox
        self.tracked = tracked   # paths → set of those git tracks (roof_bridge passes a git ls-files call)
        self.ttl = ttl
        self.scans = {}    # transcript path → TranscriptScan
        self.cache = {}    # sid → (made at, [entries])
        self.known = {}    # id → (real path, sid, since, shared, listed at): what `content` may serve, for KNOWN_TTL
        self.lock = threading.Lock()

    def for_session(self, s, shares=None, now=None):
        """s = {sid, transcript, launched, root, cwd}. Entries newest first, one per file (best source kept)."""
        now = now or time.time()
        hit = self.cache.get(s["sid"])
        if hit and now - hit[0] < self.ttl:
            return hit[1]
        since = s.get("launched") or 0
        found = {}

        def add(real, st, source, note=""):
            i = file_id(real)
            cur = found.get(i)
            if cur is None or SOURCE_RANK[source] < SOURCE_RANK[cur["source"]]:
                e = describe(real, st, source, s["sid"], note or (cur or {}).get("note", ""))
                found[i] = e

        for e in shares if shares is not None else []:
            h = check(e["path"], None, shared=True)
            if h:
                add(h[0], h[1], "shared", e.get("note") or "")
        if s.get("transcript") and since:
            scan = self.scans.setdefault(s["transcript"], TranscriptScan())
            hits = []
            for p in scan.feed(s["transcript"], s.get("cwd") or s.get("root")):
                h = check(p, since)
                if h and not any(under(h[0], d, fold=True) for d in INPUT_DIRS):
                    hits.append(h)
            # A committed picture the agent touched is an app asset (icons, screenshots), not something to read on
            # the phone; committed documents (PDF, sheets, docs, decks) stay.
            media = [h[0] for h in hits if kind_of(h[0]) in ("image", "video", "audio")]
            known = self.tracked(media) if self.tracked and media else set()
            for real, st in hits:
                if real not in known:
                    add(real, st, "agent")
        if since:
            git = s.get("git")   # a repo: the whole tree (5 levels); any other folder: 2 levels (~/Projects holds every repo)
            for real, st in folder_scan(s.get("root") or s.get("cwd"), since, depth=FOLDER_DEPTH if git else 2,
                                        tracked=self.tracked):
                add(real, st, "folder")
        rows = sorted(found.values(), key=lambda e: e["modified"], reverse=True)[:LIST_MAX]
        with self.lock:
            self.cache[s["sid"]] = (now, rows)
            for i in [i for i, k in self.known.items() if k[1] == s["sid"]]:   # this session's list replaces its last one
                del self.known[i]
            for e in rows:
                shared = e["source"] == "shared"
                self.known[e["id"]] = (os.path.realpath(os.path.expanduser(e["path"])), s["sid"],
                                       None if shared else since, shared, now)
        return rows

    def unowned(self, shares):
        """Shares that match no session (sent from a plain shell): listed on their own."""
        rows = []
        for e in shares:
            h = check(e["path"], None, shared=True)
            if h:
                d = describe(h[0], h[1], "shared", None, e.get("note") or "")
                d["sharedAt"] = e.get("at")
                rows.append(d)
                with self.lock:
                    self.known[d["id"]] = (h[0], None, None, True, time.time())
        return rows

    def resolve(self, fid, now=None):
        """(real path, stat, sid) of a file listed in the last KNOWN_TTL seconds that still qualifies under the same
        rules it was listed by (made after its session started, text kinds only if shared), else None."""
        now = now or time.time()
        with self.lock:
            k = self.known.get(fid)
            if k and now - k[4] > KNOWN_TTL:
                del self.known[fid]
                k = None
        if not k:
            return None
        h = check(k[0], k[2], shared=k[3])
        if not h or file_id(h[0]) != fid:
            return None
        return h[0], h[1], k[1]


def merge(lists):
    """One list across sessions: a file found by several sessions appears once, with its best source."""
    best = {}
    for rows in lists:
        for e in rows:
            cur = best.get(e["id"])
            if cur is None or SOURCE_RANK[e["source"]] < SOURCE_RANK[cur["source"]]:
                best[e["id"]] = e
    return sorted(best.values(), key=lambda e: e.get("sharedAt") or e["modified"], reverse=True)[:LIST_MAX]


def read_chunk(real, st, offset, length):
    """{offset, length, size, version, data (base64), done}; the version lets the phone restart if the file changed."""
    length = max(1, min(int(length or CHUNK_DEFAULT), CHUNK_MAX))
    offset = max(0, int(offset or 0))
    if offset > st.st_size:
        raise ValueError("offset past the end")
    with open(real, "rb") as f:
        f.seek(offset)
        data = f.read(length)
    return {"offset": offset, "length": len(data), "size": st.st_size, "version": "%d-%d" % (st.st_size, st.st_mtime_ns),
            "data": base64.b64encode(data).decode(), "done": offset + len(data) >= st.st_size}


# ───────────────────────────── thumbnails (Quick Look on the Mac) ─────────────────────────────
THUMB_DIR = os.path.join(HOME, "Library/Caches/OneRoof/thumbs")
_thumb_lock = threading.Semaphore(2)


def thumbnail(real, st, size=240, qlmanage="/usr/bin/qlmanage"):
    """PNG bytes of the file's first page or frame (the Mac's Quick Look), cached by file version; None if it can't."""
    key = hashlib.sha256(("%s|%d|%d|%d" % (real, st.st_size, st.st_mtime_ns, size)).encode("utf-8", "surrogateescape")).hexdigest()[:24]
    out = os.path.join(THUMB_DIR, key + ".png")
    if os.path.isfile(out):
        with open(out, "rb") as f:
            return f.read()
    if not os.path.exists(qlmanage):
        return None
    os.makedirs(THUMB_DIR, exist_ok=True)
    work = os.path.join(THUMB_DIR, key + ".d")
    os.makedirs(work, exist_ok=True)
    with _thumb_lock:
        try:
            subprocess.run([qlmanage, "-t", "-s", str(size), "-o", work, real], capture_output=True, timeout=10)
        except (OSError, subprocess.TimeoutExpired):
            return None
    made = [f for f in os.listdir(work) if f.endswith(".png")]
    if not made:
        try:
            os.rmdir(work)
        except OSError:
            pass
        return None
    os.replace(os.path.join(work, made[0]), out)
    for f in os.listdir(work):
        try:
            os.remove(os.path.join(work, f))
        except OSError:
            pass
    try:
        os.rmdir(work)
    except OSError:
        pass
    with open(out, "rb") as f:
        return f.read()
