"""roof-bridge · processes on terminals (LAB-2751 / LAB-2773 / LAB-2752, bridge 0.7.0).

The tmux, Terminal.app and iTerm2 sources only know a tty (or a pane's pid). This module answers, from one `ps` of
the processes that have a terminal (cached 2 s): which agent runs on that tty and since when, the shell that owns it,
its foreground process group (what Ctrl-C reaches), and a process's folder (`lsof -d cwd`). Standard library only.
"""
import os
import re
import subprocess
import threading
import time

AGENTS = ("claude", "codex", "kimi", "gemini", "agy", "opencode", "goose")
SHELLS = ("zsh", "bash", "fish", "sh", "dash", "ksh", "tcsh", "csh", "nu", "xonsh")
CACHE_S = 2.0
PS_ARGV = ["ps", "-aww", "-o", "pid=,ppid=,pgid=,stat=,tty=,etime=,command="]


def run(argv, timeout=3):
    """(exit code, stdout text, stderr text); (-1, "", why) on a timeout or a missing tool."""
    try:
        p = subprocess.run(argv, capture_output=True, timeout=timeout)
        return p.returncode, p.stdout.decode("utf-8", "replace"), p.stderr.decode("utf-8", "replace")
    except subprocess.TimeoutExpired:
        return -1, "", "timeout"
    except (OSError, subprocess.SubprocessError) as e:
        return -1, "", str(e)


def norm_tty(t):
    """'/dev/ttys003', 'ttys003' and 's003' all become 's003'."""
    t = (t or "").strip()
    if t.startswith("/dev/"):
        t = t[5:]
    if t.startswith("tty"):
        t = t[3:]
    return "" if t in ("", "??", "-") else t


def parse_etime(s):
    """ps etime '[[dd-]hh:]mm:ss' → seconds (None if unreadable)."""
    m = re.match(r"^(?:(\d+)-)?(?:(\d+):)?(\d+):(\d+)$", (s or "").strip())
    if not m:
        return None
    d, h, mi, se = (int(x) if x else 0 for x in m.groups())
    return ((d * 24 + h) * 60 + mi) * 60 + se


def proc_name(command):
    """The program a command line runs: 'claude', 'codex' (also when node runs it), '-zsh' → 'zsh'."""
    words = (command or "").split()
    if not words:
        return ""
    first = os.path.basename(words[0]).lstrip("-")
    if first in ("node", "bun", "deno", "python", "python3", "Python") and len(words) > 1:
        for w in words[1:3]:
            b = os.path.basename(w)
            b = re.sub(r"\.(js|mjs|cjs|py)$", "", b)
            if b in AGENTS or b == "cli":
                return b if b in AGENTS else ("claude" if "claude" in w else b)
    return first


def agent_of(command):
    n = proc_name(command)
    return n if n in AGENTS else None


def parse_ps(text, now=None):
    """Rows {pid, ppid, pgid, stat, tty, started, command, name} from PS_ARGV's output."""
    now = now or time.time()
    out = []
    for line in (text or "").splitlines():
        parts = line.split(None, 6)
        if len(parts) < 7:
            continue
        try:
            pid, ppid, pgid = int(parts[0]), int(parts[1]), int(parts[2])
        except ValueError:
            continue
        el = parse_etime(parts[5])
        out.append({"pid": pid, "ppid": ppid, "pgid": pgid, "stat": parts[3], "tty": norm_tty(parts[4]),
                    "started": (now - el) if el is not None else None, "command": parts[6],
                    "name": proc_name(parts[6])})
    return out


class Procs:
    """A cached view of the terminal processes. `runner(argv, timeout)` → (code, stdout, stderr) is injectable."""

    def __init__(self, runner=None, ttl=CACHE_S):
        self.runner = runner or run
        self.ttl = ttl
        self._snap = (0.0, [])
        self._cwd = {}
        self.lock = threading.Lock()

    def snapshot(self):
        with self.lock:
            if time.time() - self._snap[0] < self.ttl:
                return self._snap[1]
            code, out, _ = self.runner(PS_ARGV, 3)
            rows = parse_ps(out) if code == 0 else []
            self._snap = (time.time(), rows)
            return rows

    def on_tty(self, tty):
        t = norm_tty(tty)
        return [p for p in self.snapshot() if t and p["tty"] == t]

    def under(self, pid):
        """pid and every descendant (on any tty)."""
        rows = self.snapshot()
        kids = {}
        for p in rows:
            kids.setdefault(p["ppid"], []).append(p)
        me = [p for p in rows if p["pid"] == pid]
        out, todo = list(me), [pid]
        while todo:
            for k in kids.get(todo.pop(), []):
                out.append(k)
                todo.append(k["pid"])
        return out

    @staticmethod
    def _pick_agent(rows):
        """The outermost agent process (the first started) among rows: (agent, pid, started) or (None, None, None)."""
        found = [p for p in rows if p["name"] in AGENTS]
        if not found:
            return None, None, None
        pids = {p["pid"] for p in found}
        top = [p for p in found if p["ppid"] not in pids] or found
        p = min(top, key=lambda p: p["started"] or 0)
        return p["name"], p["pid"], p["started"]

    def agent_on_tty(self, tty):
        return self._pick_agent(self.on_tty(tty))

    def agent_under(self, pid):
        return self._pick_agent(self.under(pid))

    def names_on_tty(self, tty):
        return [p["name"] for p in self.on_tty(tty)]

    def shell_on_tty(self, tty):
        """The tty's login shell (the first shell started on it), else its oldest process: a row or None."""
        rows = self.on_tty(tty)
        sh = [p for p in rows if p["name"] in SHELLS]
        pool = sh or rows
        return min(pool, key=lambda p: p["started"] or 0) if pool else None

    def foreground_pgid(self, tty):
        """The tty's foreground process group (ps stat '+'): what Ctrl-C reaches."""
        fg = [p for p in self.on_tty(tty) if "+" in p["stat"]]
        if not fg:
            return None
        return max(fg, key=lambda p: p["started"] or 0)["pgid"]

    def cwd_of(self, pid):
        """A process's working folder (lsof, cached 5 s), or ""."""
        if not pid:
            return ""
        hit = self._cwd.get(pid)
        if hit and time.time() - hit[0] < 5:
            return hit[1]
        code, out, _ = self.runner(["lsof", "-a", "-p", str(int(pid)), "-d", "cwd", "-Fn"], 3)
        cwd = ""
        if code == 0:
            for line in out.splitlines():
                if line.startswith("n"):
                    cwd = line[1:]
                    break
        self._cwd[pid] = (time.time(), cwd)
        if len(self._cwd) > 256:
            self._cwd.clear()
        return cwd


def which(name, extra=("/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin")):
    """A tool on PATH or in the usual Homebrew folders (launchd gives a thin PATH)."""
    seen = []
    for d in (os.environ.get("PATH") or "").split(os.pathsep) + list(extra):
        if d and d not in seen:
            seen.append(d)
            p = os.path.join(d, name)
            if os.path.isfile(p) and os.access(p, os.X_OK):
                return p
    return None
