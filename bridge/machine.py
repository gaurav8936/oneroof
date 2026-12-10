"""roof-bridge 0.12.0 · the Mac itself, for the iPad's Resources place and the localhost list (LAB-ONEROOF-IPAD v3).

  localhost(listen_raw, ps_raw, roots, own_ports)   every server listening on this Mac's loopback / all addresses,
                                                    with its process, the session that started it (if any) and,
                                                    for web servers, the page title (LAB-2863 / LAB-2864)
  chrome_localhost(osa)                              the Chrome tabs that point at localhost (asked for explicitly:
                                                    the first call makes macOS ask the owner to allow it)
  resources(ps_raw, roots, vitals)                   memory and CPU by app, by session, One Roof itself, the biggest
                                                    processes (the Mac's Resources place, LAB-2872)
  can_end(pid, info, me)                             the rule for "End process": never One Roof, roofd, this helper,
                                                    system processes or another user's
Pure functions over command output (ps, lsof, osascript), so the tests need no live Mac state.
"""
import os
import re
import socket
import subprocess
import threading

PS_ARGS = ["/bin/ps", "-axo", "pid=,ppid=,uid=,rss=,pcpu=,etime=,comm="]
LSOF_ARGS = ["/usr/sbin/lsof", "-iTCP", "-sTCP:LISTEN", "-P", "-n", "-Fpcn"]
DEV_COMMANDS = ("node", "python", "Python", "ruby", "deno", "bun", "java", "go", "php", "uvicorn", "gunicorn", "next-server",
                "vite", "hugo", "jekyll", "rails", "puma", "caddy", "nginx", "docker", "com.docker", "postgres", "redis-server",
                "mysqld", "esbuild", "astro", "remix", "flask", "streamlit", "jupyter")
# The Mac's rule (ResourceMonitor.endable + MacResources.keepApps): never One Roof's own processes, these apps, or
# anything under the system folders below.
NEVER_END = ("OneRoof", "One Roof", "roofd", "launchd", "WindowServer", "loginwindow", "kernel_task", "Finder", "Dock",
             "SystemUIServer", "ControlCenter", "NotificationCenter", "WindowManager", "Spotlight", "coreaudiod", "sshd",
             "tailscaled", "Tailscale")
SYSTEM_LISTENERS = ("ControlCenter", "rapportd", "sharingd", "AirPlayXPCHelper", "identityservicesd")
SYSTEM_PATHS = ("/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/", "/usr/bin/login")


def run(args, timeout=5):
    try:
        p = subprocess.run(args, capture_output=True, timeout=timeout)
        return p.stdout.decode("utf-8", "replace")
    except (OSError, subprocess.SubprocessError):
        return ""


def parse_ps(raw):
    """`ps -axo pid=,ppid=,uid=,rss=,pcpu=,etime=,comm=` → {pid: {pid, ppid, uid, rssMB, cpu, etime, path, name}}."""
    out = {}
    for line in raw.splitlines():
        f = line.split(None, 6)
        if len(f) < 7 or not f[0].isdigit():
            continue
        path = f[6].strip()
        name = os.path.basename(path)
        m = re.search(r"/([^/]+)\.app/", path)   # an app's helper processes count as the app
        out[int(f[0])] = {"pid": int(f[0]), "ppid": int(f[1]), "uid": int(f[2]), "rssMB": round(int(f[3]) / 1024, 1),
                          "cpu": float(f[4]), "etime": f[5], "path": path, "name": name, "app": m.group(1) if m else name}
    return out


def descendants(procs, root):
    kids = {}
    for p in procs.values():
        kids.setdefault(p["ppid"], []).append(p["pid"])
    seen, todo = set(), [root]
    while todo:
        p = todo.pop()
        if p not in seen:
            seen.add(p)
            todo.extend(kids.get(p, []))
    return seen


def owner_of(procs, roots):
    """{pid: (session id, session name)} for every process under a session's root pid."""
    out = {}
    for root, sess in roots.items():
        for pid in descendants(procs, root):
            out[pid] = sess
    return out


def parse_listen(raw):
    """`lsof -iTCP -sTCP:LISTEN -P -n -Fpcn` → [{port, pid, command, host}] (loopback or every address), one per port."""
    out, pid, cmd = {}, None, ""
    for line in raw.splitlines():
        if not line:
            continue
        tag, val = line[0], line[1:]
        if tag == "p":
            pid = int(val) if val.isdigit() else None
        elif tag == "c":
            cmd = val
        elif tag == "n" and ":" in val:
            host, _, port = val.rpartition(":")
            if host in ("127.0.0.1", "[::1]", "*", "localhost", "0.0.0.0", "[::]") and port.isdigit():
                out.setdefault(int(port), {"port": int(port), "pid": pid, "command": cmd,
                                           "host": "all" if host in ("*", "0.0.0.0", "[::]") else "loopback"})
    return sorted(out.values(), key=lambda x: x["port"])


TITLE = re.compile(rb"<title[^>]*>(.*?)</title>", re.I | re.S)


def probe(port, timeout=0.6):
    """(is_web, status line, page title) from one GET / on localhost:port. Never follows redirects."""
    try:
        with socket.create_connection(("127.0.0.1", port), timeout=timeout) as s:
            s.settimeout(timeout)
            s.sendall(b"GET / HTTP/1.0\r\nHost: localhost:%d\r\nUser-Agent: roof-bridge\r\nAccept: text/html\r\n\r\n" % port)
            data = b""
            while len(data) < 65536:
                c = s.recv(16384)
                if not c:
                    break
                data += c
                if b"</title>" in data.lower():
                    break
    except OSError:
        return False, None, None
    if not data.startswith(b"HTTP/"):
        return False, None, None
    status = data.split(b"\r\n", 1)[0].decode("latin-1")[:60]
    m = TITLE.search(data)
    title = re.sub(r"\s+", " ", m.group(1).decode("utf-8", "replace")).strip()[:120] if m else None
    return True, status, title


def localhost(listen_raw, procs, roots, own_ports=(), probe_fn=probe, me_uid=None):
    """Every listening server of this Mac's user (others' and system daemons are left out), newest first by port."""
    me_uid = os.getuid() if me_uid is None else me_uid
    owners = owner_of(procs, roots)
    rows = []
    for r in parse_listen(listen_raw):
        if r["port"] in own_ports:
            continue
        p = procs.get(r["pid"] or -1) or {}
        if p and p.get("uid") != me_uid:
            continue
        if (p.get("name") or r["command"]) in SYSTEM_LISTENERS:   # AirPlay and Continuity: not something you opened
            continue
        sess = owners.get(r["pid"])
        name = p.get("name") or r["command"]
        rows.append({"port": r["port"], "pid": r["pid"], "process": name, "app": p.get("app") or name,
                     "host": r["host"], "dev": any(name.startswith(d) or (p.get("app") or "").startswith(d) for d in DEV_COMMANDS),
                     "session": sess[0] if sess else None, "sessionName": sess[1] if sess else None,
                     "url": "http://localhost:%d/" % r["port"]})
    results = {}

    def look(row):
        results[row["port"]] = probe_fn(row["port"])
    threads = [threading.Thread(target=look, args=(row,), daemon=True) for row in rows[:40]]
    for t in threads:
        t.start()
    for t in threads:
        t.join(2)
    for row in rows:
        web, status, title = results.get(row["port"], (False, None, None))
        row.update({"web": web, "status": status, "title": title})
    # Web servers first (what you would open in Chrome), then the rest; within each, a session's first, then by port.
    rows.sort(key=lambda r: (not r["web"], r["session"] is None, not r["dev"], r["port"]))
    return rows


CHROME_SCRIPT = ('tell application "System Events" to set running to (exists process "Google Chrome")\n'
                 'if not running then return "NOT_RUNNING"\n'
                 'set out to ""\n'
                 'tell application "Google Chrome"\n'
                 '  repeat with w in windows\n'
                 '    repeat with t in tabs of w\n'
                 '      set out to out & (URL of t) & tab & (title of t) & linefeed\n'
                 '    end repeat\n'
                 '  end repeat\n'
                 'end tell\n'
                 'return out')
LOCAL_URL = re.compile(r"^https?://(localhost|127\.0\.0\.1|0\.0\.0\.0|\[::1\])(:(\d+))?(/|$)", re.I)


def parse_chrome(raw):
    """osascript output (URL<TAB>title per line) → the localhost tabs [{url, title, port}]."""
    tabs = []
    for line in raw.splitlines():
        url, _, title = line.partition("\t")
        m = LOCAL_URL.match(url.strip())
        if m:
            port = int(m.group(3)) if m.group(3) else (443 if url.lower().startswith("https") else 80)
            tabs.append({"url": url.strip(), "title": title.strip(), "port": port})
    return tabs


def chrome_localhost(osa=None):
    """{tabs, running, error}. The first call makes macOS ask the owner to let the helper control Chrome."""
    if osa is None:
        try:
            p = subprocess.run(["/usr/bin/osascript", "-e", CHROME_SCRIPT], capture_output=True, timeout=8)
        except (OSError, subprocess.SubprocessError) as e:
            return {"tabs": [], "running": None, "error": "osascript: %s" % e.__class__.__name__}
        if p.returncode != 0:
            err = p.stderr.decode("utf-8", "replace").strip()
            if "-1743" in err or "not allowed" in err.lower():
                err = "Allow the One Roof helper to control Chrome: System Settings › Privacy & Security › Automation"
            return {"tabs": [], "running": None, "error": err[:300]}
        osa = p.stdout.decode("utf-8", "replace")
    if osa.strip() == "NOT_RUNNING":
        return {"tabs": [], "running": False, "error": None}
    return {"tabs": parse_chrome(osa), "running": True, "error": None}


def resources(procs, roots, vitals, me_pid=None, top=25):
    """The Mac's Resources place as data: totals, by app, by session, One Roof itself, the biggest processes."""
    me_pid = os.getpid() if me_pid is None else me_pid
    owners = owner_of(procs, roots)
    by_app, by_session = {}, {}
    oneroof = {"rssMB": 0.0, "cpu": 0.0, "processes": 0}
    for p in procs.values():
        a = by_app.setdefault(p["app"], {"app": p["app"], "rssMB": 0.0, "cpu": 0.0, "processes": 0})
        a["rssMB"] += p["rssMB"]
        a["cpu"] += p["cpu"]
        a["processes"] += 1
        if p["app"] in ("One Roof", "OneRoof") or p["name"] in ("roofd", "OneRoof") or p["pid"] == me_pid:
            oneroof["rssMB"] += p["rssMB"]
            oneroof["cpu"] += p["cpu"]
            oneroof["processes"] += 1
        sess = owners.get(p["pid"])
        if sess:
            s = by_session.setdefault(sess[0], {"id": sess[0], "name": sess[1], "rssMB": 0.0, "cpu": 0.0, "processes": 0})
            s["rssMB"] += p["rssMB"]
            s["cpu"] += p["cpu"]
            s["processes"] += 1

    def tidy(d):
        d["rssMB"] = round(d["rssMB"], 1)
        d["cpu"] = round(d["cpu"], 1)
        return d
    apps = sorted((tidy(a) for a in by_app.values()), key=lambda a: -a["rssMB"])[:top]
    sessions = sorted((tidy(s) for s in by_session.values()), key=lambda s: -s["rssMB"])
    biggest = []
    for p in sorted(procs.values(), key=lambda p: -p["rssMB"])[:top]:
        q = {k: p[k] for k in ("pid", "name", "app", "rssMB", "cpu", "etime")}
        q["session"] = (owners.get(p["pid"]) or (None,))[0]
        q["canEnd"] = can_end(p["pid"], p, me_pid) is None
        biggest.append(q)
    return {"mac": vitals, "totalMB": round(sum(p["rssMB"] for p in procs.values()), 1), "processes": len(procs),
            "oneRoof": tidy(oneroof), "apps": apps, "sessions": sessions, "biggest": biggest}


def can_end(pid, info, me_pid=None, me_uid=None):
    """None when the iPad may end `pid`, else why not."""
    me_pid = os.getpid() if me_pid is None else me_pid
    me_uid = os.getuid() if me_uid is None else me_uid
    if not info:
        return "no such process"
    if pid in (0, 1, me_pid) or pid < 100:
        return "a system process"
    if info.get("uid") != me_uid:
        return "another user's process"
    name, app, path = info.get("name") or "", info.get("app") or "", info.get("path") or ""
    if any(name == n or app == n for n in NEVER_END) or any(path.startswith(p) or p == "/System/" and p in path for p in SYSTEM_PATHS):
        return "%s keeps the Mac or One Roof running" % (app or name)
    return None
