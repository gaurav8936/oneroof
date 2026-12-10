"""roof-bridge · the Viewer through the Mac (LAB-2891, LAB-2892).

The iPad and iPhone Viewer load pages THROUGH this Mac: the helper is an authenticated HTTP proxy, and the app's web
view sends every request to it (iOS 17 WKWebsiteDataStore.proxyConfigurations). A page keeps its real address
(http://localhost:5173, https://grafana.corp), so a page that calls another localhost port and a host only this Mac's
VPN can reach both work, which the per-port previews (LAB-2666) could not do.

Pure functions only (parsing, auth, what a session offers), so the tests need no sockets:
  extract(text)                     the http(s) addresses a session printed, newest first (twin of WebViewerLinks.extract)
  offers(ports, printed)            what the Viewer offers (twin of WebViewerOffers.merge)
  parse_request(head)               a proxy request's first line and headers → what to do
  auth_ok(headers, user, key)       Proxy-Authorization: Basic user:key
  forward_head(req, upgrade)        an absolute-form request rewritten for the origin server
"""
import base64
import hmac
import re
from urllib.parse import urlsplit, urlunsplit

ANSI = re.compile(r"\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(\x07|\x1b\\)")
URL = re.compile(r"https?://[^\s<>\"'`|\\^{}]+", re.I)
TRAILING = ".,;:!?)]}>'\"*`"
LOOPBACK = ("0.0.0.0", "127.0.0.1", "::", "::1", "[::]", "[::1]")
# WebKit never sends localhost / 127.0.0.1 / [::1] to a proxy (measured 2026-12-08: it always connects directly, and
# on a phone that is the phone). The app rewrites them to this name, which does go through the proxy, and the proxy
# connects to the Mac's own localhost. A *.localhost origin is a secure context, like localhost.
LOOPBACK_ALIAS = "mac.localhost"


def dial_host(host):
    """Where the proxy connects for a requested host: the Mac's localhost for the alias (and its subdomains)."""
    h = (host or "").lower().rstrip(".")
    return "localhost" if h == LOOPBACK_ALIAS or h.endswith("." + LOOPBACK_ALIAS) else host


def normalise(raw):
    s = raw
    while s and s[-1] in TRAILING:
        if s[-1] == ")" and s.count("(") >= s.count(")"):
            break
        s = s[:-1]
    try:
        u = urlsplit(s)
        host = u.hostname
        port = u.port
    except ValueError:
        return None
    if u.scheme.lower() not in ("http", "https") or not host:
        return None
    host = "localhost" if host.lower() in LOOPBACK or "[%s]" % host in LOOPBACK else host.lower()
    netloc = host + (":%d" % port if port else "")
    return urlunsplit((u.scheme.lower(), netloc, u.path or "/", u.query, u.fragment))


def extract(text):
    """Every printed address, normalised, newest (last printed) first, each once."""
    plain = ANSI.sub("", text or "")
    out, seen = [], set()
    for m in reversed(list(URL.finditer(plain))):
        n = normalise(m.group(0))
        if n and n not in seen:
            seen.add(n)
            out.append(n)
    return out


def is_local(url):
    h = (urlsplit(url).hostname or "").lower()
    return h == "localhost" or h.endswith(".localhost") or h in ("127.0.0.1", "0.0.0.0", "::1")


def port_of(url):
    u = urlsplit(url)
    try:
        return u.port or {"http": 80, "https": 443}.get(u.scheme.lower())
    except ValueError:
        return None


def offers(ports, printed, limit=12):
    """ports: [{port, command, pid}] listening in the session; printed: extract(...). Servers first (at the newest
    printed address on that port, so a printed path is kept), then other printed addresses; a printed localhost
    address on a port nothing listens on is left out (the server stopped)."""
    out, used = [], set()
    listening = {p["port"] for p in ports}
    for p in ports:
        hit = next((u for u in printed if is_local(u) and port_of(u) == p["port"]), None)
        url = hit or "http://localhost:%d/" % p["port"]
        used.add(url)
        out.append({"url": url, "source": "server", "command": p.get("command") or ""})
    for u in printed:
        if u in used or (is_local(u) and port_of(u) not in listening):
            continue
        used.add(u)
        out.append({"url": u, "source": "printed", "command": ""})
    return out[:limit]


# ─────────────────────────────── the proxy's requests ───────────────────────────────

class BadRequest(ValueError):
    pass


def parse_request(head):
    """The request head (bytes before CRLFCRLF) → dict(method, host, port, target, version, headers[(k, v)], tunnel).
    CONNECT host:port is a tunnel; an absolute-form request (GET http://host:port/path) is forwarded; anything else
    (origin-form) is refused: this is a proxy, not a web server."""
    lines = head.decode("latin-1").split("\r\n")
    try:
        method, target, version = lines[0].split(" ", 2)
    except ValueError:
        raise BadRequest("bad request line")
    headers = []
    for l in lines[1:]:
        if not l:
            continue
        k, _, v = l.partition(":")
        headers.append((k.strip(), v.strip()))
    if method.upper() == "CONNECT":
        host, _, port = target.rpartition(":")
        host = host.strip("[]")
        if not host or not port.isdigit() or not 0 < int(port) < 65536:
            raise BadRequest("bad CONNECT target")
        return {"method": "CONNECT", "host": host, "port": int(port), "target": target, "version": version,
                "headers": headers, "tunnel": True}
    u = urlsplit(target)
    if u.scheme.lower() != "http" or not u.hostname:
        raise BadRequest("only absolute http:// requests (https goes through CONNECT)")
    try:
        port = u.port or 80
    except ValueError:
        raise BadRequest("bad port")
    path = urlunsplit(("", "", u.path or "/", u.query, ""))
    return {"method": method, "host": u.hostname, "port": port, "target": path, "version": version,
            "headers": headers, "tunnel": False}


def basic(user, key):
    return "Basic " + base64.b64encode(("%s:%s" % (user, key)).encode()).decode()


def auth_ok(headers, user, key):
    want = basic(user, key).encode()
    for k, v in headers:
        if k.lower() == "proxy-authorization" and hmac.compare_digest(v.strip().encode(), want):
            return True
    return False


def forward_head(req):
    """The head sent to the origin for an absolute-form request: origin-form path, no Proxy-* headers, one request
    per connection (Connection: close) unless it is a WebSocket upgrade."""
    hs = req["headers"]
    upgrade = any(k.lower() == "connection" and "upgrade" in v.lower() for k, v in hs)
    out = ["%s %s %s" % (req["method"], req["target"], req["version"])]
    has_host = False
    for k, v in hs:
        kl = k.lower()
        if kl.startswith("proxy-") or (kl in ("connection", "keep-alive") and not upgrade):
            continue
        if kl == "host":
            has_host = True
        out.append("%s: %s" % (k, v))
    if not has_host:
        out.append("Host: %s" % (req["host"] + ("" if req["port"] == 80 else ":%d" % req["port"])))
    if not upgrade:
        out.append("Connection: close")
    return ("\r\n".join(out) + "\r\n\r\n").encode("latin-1")


DENY = (b"HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm=\"One Roof\"\r\n"
        b"Content-Length: 0\r\nConnection: close\r\n\r\n")


def error_page(status, message):
    body = ("<!doctype html><meta charset=utf-8><title>One Roof Viewer</title>"
            "<body style=\"font-family:-apple-system;margin:40px;color:#333\"><h3>%s</h3><p>%s</p>" % (status, message)).encode()
    return ("HTTP/1.1 %s\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: %d\r\nConnection: close\r\n\r\n"
            % (status, len(body))).encode() + body
