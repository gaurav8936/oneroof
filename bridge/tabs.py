"""roof-bridge · Terminal.app and iTerm2 tabs as phone sessions (LAB-2773, bridge 0.7.0).

Every open tab (Terminal.app) or session (iTerm2) is listed with the id `tab:terminal:<window id>:<tab index>` or
`tab:iterm:<session id>`, read and typed into through AppleScript (`osascript`, always with a timeout). There is no
byte stream: reads are polled (`stream: false`) and the terminal WebSocket answers `no_stream`.

  list    one osascript per running app (cached 2 s): window id, tab index, tty, title, processes, visible text
  read    Terminal `contents` (visible) or `history` (scrollback) of the tab; iTerm2 `contents` of the session
  input   Terminal `do script "<line>" in tab`: it always submits a line, so text is held until Enter (or 1 s) and
          sent as one line; Ctrl-C becomes SIGINT to the tab's foreground process group. iTerm2 `write text … newline
          false`: typed as is, Enter included.
  signal  the tab's foreground process group (from ps by tty): what Ctrl-C reaches
  close   nothing: the bridge never closes a tab

Listing never launches an app: an app is asked only while its process runs (pgrep). Without the Automation
permission osascript fails with -1743 (or -1744 while macOS would have to ask): no tabs, and `permission()` says
"needs-permission" for /api/hello. The AppleScript strings are module constants and the runner is injectable, so the
tests run without either app. Standard library only.
"""
import hashlib
import os
import re
import threading
import time

import procs as _procs

CACHE_S = 2.0
IDLE_AFTER = 3.0
RS, US = "\x1e", "\x1f"
OSA_TIMEOUT = 5
BACKOFF_S = 30   # after a refusal or a timeout, leave the app alone this long (no pile of osascripts or prompts)
TERMINAL_ID_RE = re.compile(r"^tab:terminal:(\d{1,12}):(\d{1,4})$")
ITERM_ID_RE = re.compile(r"^tab:iterm:([A-Za-z0-9-]{1,64})$")
APPS = {"terminal": ("Terminal", "Terminal"), "iterm": ("iTerm2", "iTerm")}   # source → (process name, display)

# One record per tab: window id, tab index, tty, custom title, processes, busy, visible text.
TERMINAL_LIST = """on run argv
  set RS to (character id 30)
  set US to (character id 31)
  set out to ""
  if application "Terminal" is not running then return out
  tell application "Terminal"
    repeat with w in windows
      try
        set wid to id of w
        set i to 0
        repeat with t in tabs of w
          set i to i + 1
          set ct to ""
          try
            set ct to custom title of t
          end try
          set AppleScript's text item delimiters to ","
          set pr to ""
          try
            set pr to (processes of t) as text
          end try
          set AppleScript's text item delimiters to ""
          set c to ""
          try
            set c to contents of t
          end try
          set out to out & wid & US & i & US & (tty of t) & US & ct & US & pr & US & (busy of t) & US & c & RS
        end repeat
      end try
    end repeat
  end tell
  return out
end run"""

# argv: window id, tab index, "contents" | "history"
TERMINAL_READ = """on run argv
  tell application "Terminal"
    set t to tab ((item 2 of argv) as integer) of window id ((item 1 of argv) as integer)
    if item 3 of argv is "history" then return history of t
    return contents of t
  end tell
end run"""

# argv: window id, tab index, the line (do script submits it)
TERMINAL_INPUT = """on run argv
  tell application "Terminal"
    do script (item 3 of argv) in tab ((item 2 of argv) as integer) of window id ((item 1 of argv) as integer)
  end tell
  return "ok"
end run"""

# One record per session: id, name, tty, is processing, visible text.
ITERM_LIST = """on run argv
  set RS to (character id 30)
  set US to (character id 31)
  set out to ""
  if application id "com.googlecode.iterm2" is not running then return out
  tell application id "com.googlecode.iterm2"
    repeat with w in windows
      repeat with t in tabs of w
        repeat with s in sessions of t
          set c to ""
          try
            set c to contents of s
          end try
          set out to out & (id of s) & US & (name of s) & US & (tty of s) & US & (is processing of s) & US & c & RS
        end repeat
      end repeat
    end repeat
  end tell
  return out
end run"""

# argv: session id
ITERM_READ = """on run argv
  tell application id "com.googlecode.iterm2"
    repeat with w in windows
      repeat with t in tabs of w
        repeat with s in sessions of t
          if (id of s) is (item 1 of argv) then return contents of s
        end repeat
      end repeat
    end repeat
  end tell
  error "no such session" number -1728
end run"""

# argv: session id, text (typed as is, no newline added)
ITERM_INPUT = """on run argv
  tell application id "com.googlecode.iterm2"
    repeat with w in windows
      repeat with t in tabs of w
        repeat with s in sessions of t
          if (id of s) is (item 1 of argv) then
            tell s to write text (item 2 of argv) newline false
            return "ok"
          end if
        end repeat
      end repeat
    end repeat
  end tell
  error "no such session" number -1728
end run"""


class TabsError(Exception):
    pass


def osa_argv(script, *args):
    return ["osascript", "-e", script] + [str(a) for a in args]


def permission_error(err):
    return "-1743" in (err or "") or "-1744" in (err or "") or "not allowed to send" in (err or "").lower()


def parse_terminal(out):
    rows = []
    for rec in (out or "").split(RS):
        f = rec.split(US)
        if len(f) < 7:
            continue
        rows.append({"window": f[0].strip(), "tab": f[1].strip(), "tty": f[2].strip(), "title": f[3].strip(),
                     "processes": [p.strip() for p in f[4].split(",") if p.strip()], "busy": f[5].strip() == "true",
                     "text": US.join(f[6:])})
    return rows


def parse_iterm(out):
    rows = []
    for rec in (out or "").split(RS):
        f = rec.split(US)
        if len(f) < 5:
            continue
        rows.append({"session": f[0].strip(), "name": f[1].strip(), "tty": f[2].strip(),
                     "busy": f[3].strip() == "true", "text": US.join(f[4:]), "processes": []})
    return rows


def last_lines(text, n):
    lines = (text or "").replace("\r", "").split("\n")
    while lines and not lines[-1].strip():
        lines.pop()
    lines = lines[-n:] if n > 0 else []
    return "\n".join(lines) + ("\n" if lines else "")


class TabsBackend:
    name = "tabs"

    def __init__(self, runner=None, procs=None, question_fn=None, apps=("terminal", "iterm")):
        self.runner = runner or _procs.run
        self.procs = procs or _procs.Procs(self.runner)
        self.question_fn = question_fn
        self.apps = [a for a in apps if a in APPS]
        self._cache = (0.0, {})
        self._seen = {}
        self._pending = {}
        self._timers = {}
        self.state = {a: "unknown" for a in self.apps}   # ok | not-running | needs-permission | timeout | error
        self._quiet_until = {}
        self.lock = threading.Lock()

    def has(self, sid):
        return (sid or "").startswith("tab:")

    # ── the apps ──
    def running(self, app):
        code, out, _ = self.runner(["pgrep", "-x", APPS[app][0]], 2)
        return code == 0 and bool(out.strip())

    def _osa(self, app, script, *args, timeout=OSA_TIMEOUT):
        code, out, err = self.runner(osa_argv(script, *args), timeout)
        if code != 0:
            if permission_error(err):
                self.state[app] = "needs-permission"
                raise TabsError("%s: Automation permission needed (System Settings › Privacy & Security › "
                                "Automation › allow roof-bridge to control %s)" % (APPS[app][1], APPS[app][1]))
            self.state[app] = "timeout" if err == "timeout" else "error"
            raise TabsError("%s: %s" % (APPS[app][1], (err or "osascript failed").strip()[:200]))
        self.state[app] = "ok"
        return out[:-1] if out.endswith("\n") else out

    def _rows(self, fresh=False):
        with self.lock:
            if not fresh and time.time() - self._cache[0] < CACHE_S:
                return self._cache[1]
        rows = {}
        for app in self.apps:
            if not self.running(app):
                self.state[app] = "not-running"
                continue
            if time.time() < self._quiet_until.get(app, 0):
                continue   # refused or hung a moment ago: keep its state, ask again later
            try:
                out = self._osa(app, TERMINAL_LIST if app == "terminal" else ITERM_LIST)
            except TabsError:
                if self.state.get(app) in ("needs-permission", "timeout"):
                    self._quiet_until[app] = time.time() + BACKOFF_S
                continue
            if app == "terminal":
                for r in parse_terminal(out):
                    r["app"] = app
                    rows["tab:terminal:%s:%s" % (r["window"], r["tab"])] = r
            else:
                for r in parse_iterm(out):
                    if ITERM_ID_RE.match("tab:iterm:" + r["session"]):
                        r["app"] = app
                        rows["tab:iterm:" + r["session"]] = r
        rows = {k: r for k, r in rows.items() if not self.mirrors(r)}
        with self.lock:
            self._cache = (time.time(), rows)
        return rows

    def mirrors(self, r):
        """A tab that only shows another source (a tmux client, roof-phone attach): listed there, not twice."""
        for p in self.procs.on_tty(r["tty"]):
            if p["name"] == "tmux" or "roof-phone" in p["command"]:
                return True
        return "tmux" in r.get("processes", [])

    def permission(self):
        """For /api/hello: needs-permission if any running app refused us; else ok / not-running / unknown."""
        st = [self.state.get(a) for a in self.apps]
        if "needs-permission" in st or "timeout" in st:
            # a timeout is almost always macOS's first-time "control Terminal?" dialog, which blocks osascript
            return "needs-permission"
        if "ok" in st:
            return "ok"
        if st and all(s == "not-running" for s in st):
            return "not-running"
        return next((s for s in st if s not in ("unknown", None)), "unknown")

    def sources(self):
        """The tab sources with a running app we may talk to."""
        return [("terminal" if a == "terminal" else "iterm") for a in self.apps if self.state.get(a) == "ok"]

    def _row(self, sid):
        r = self._rows().get(sid) or self._rows(fresh=True).get(sid)
        if r is None:
            raise TabsError("no tab %s (closed, or no Automation permission)" % sid)
        return r

    # ── state ──
    def info_for(self, sid, r):
        now = time.time()
        app = r["app"]
        agent, apid, astart = self.procs.agent_on_tty(r["tty"])
        if agent is None:
            agent = next((p.lstrip("-") for p in r.get("processes", []) if p.lstrip("-") in _procs.AGENTS), None)
        text = r.get("text") or ""
        h = hashlib.sha1(text.encode("utf-8", "replace")).hexdigest()
        prev = self._seen.get(sid)
        if prev is None or prev[0] != h:
            self._seen[sid] = (h, now if prev is not None else 0.0)
        act = self._seen[sid][1]
        status, question = ("working" if now - act < IDLE_AFTER else "idle"), ""
        if agent and status == "idle" and self.question_fn:
            try:
                question = self.question_fn(last_lines(text, 60)) or ""
            except Exception:
                question = ""
            if question:
                status = "blocked"
        shell = self.procs.shell_on_tty(r["tty"])
        cwd = self.procs.cwd_of(apid) if apid else ""
        if not cwd and shell:
            cwd = self.procs.cwd_of(shell["pid"])
        display = APPS[app][1]
        label = (r.get("title") if app == "terminal" else r.get("name")) or ""
        if not label:
            label = "%s · %s" % (display, os.path.basename(cwd.rstrip("/")) or r["tty"].replace("/dev/", ""))
        return {
            "id": sid, "label": label, "title": "", "agent": agent, "kind": agent or "shell", "status": status,
            "ready": True, "question": question, "cwd": cwd, "pid": shell["pid"] if shell else None,
            "attached": True, "viewers": 0, "created": astart or (shell or {}).get("started"), "agentStarted": astart,
            "active": act or None, "command": ",".join(r.get("processes", [])), "backend": "tabs", "source": app,
            "stream": False, "tty": r["tty"], "busy": r.get("busy"),
        }

    # ── roofd's methods ──
    def call(self, method, params=None, timeout=None):
        p = params or {}
        fn = getattr(self, "m_" + (method or ""), None)
        if fn is None:
            raise TabsError("unknown method %s" % method)
        return fn(p)

    def m_list(self, p):
        return {"sessions": [self.info_for(sid, r) for sid, r in self._rows().items()]}

    def m_info(self, p):
        sid = p.get("id")
        return self.info_for(sid, self._row(sid))

    def m_read(self, p):
        sid = p.get("id")
        n = max(0, min(int(p.get("lines") or 300), 2000))
        r = self._row(sid)
        m = TERMINAL_ID_RE.match(sid)
        if m:
            text = self._osa("terminal", TERMINAL_READ, m.group(1), m.group(2), "contents" if n <= 60 else "history")
        else:
            text = self._osa("iterm", ITERM_READ, ITERM_ID_RE.match(sid).group(1))
        return {"id": sid, "text": last_lines(text, n)}

    def _interrupt(self, r, sig=2):
        pg = self.procs.foreground_pgid(r["tty"])
        if not pg:
            raise TabsError("nothing in the foreground of that tab")
        try:
            os.killpg(pg, sig)
        except OSError as e:
            raise TabsError("signal failed: %s" % e)

    def _terminal_line(self, sid, line):
        m = TERMINAL_ID_RE.match(sid)
        self._osa("terminal", TERMINAL_INPUT, m.group(1), m.group(2), line)

    def _flush_later(self, sid):
        t = self._timers.pop(sid, None)
        if t:
            t.cancel()

        def fire():
            with self.lock:
                line = self._pending.pop(sid, "")
                self._timers.pop(sid, None)
            if line:
                try:
                    self._terminal_line(sid, line)
                except TabsError:
                    pass
        t = threading.Timer(1.0, fire)
        t.daemon = True
        self._timers[sid] = t
        t.start()

    def m_input(self, p):
        sid = p.get("id")
        r = self._row(sid)
        text = p.get("text") or ""
        if p.get("data"):
            import base64
            text = base64.b64decode(p["data"]).decode("utf-8", "replace")
        if r["app"] == "iterm":
            if text:
                self._osa("iterm", ITERM_INPUT, ITERM_ID_RE.match(sid).group(1), text)
            return {"ok": True}
        # Terminal.app: whole lines only (do script submits); Ctrl-C is a signal; other control keys cannot be sent
        if "\x03" in text:
            self._interrupt(r)
            text = text.replace("\x03", "")
        text = re.sub(r"\x1b\[[0-9;]*[A-Za-z]|\x1b.?", "", text)   # arrows, Esc, Shift-Tab: not possible here
        lines = []
        with self.lock:
            buf = self._pending.pop(sid, "") + text
            parts = re.split(r"\r\n|\r|\n", buf)
            lines, rest = parts[:-1], parts[-1]
            rest = re.sub(r"[\x00-\x08\x0b-\x1f\x7f]", "", rest)
            if rest:
                self._pending[sid] = rest
        if lines:
            t = self._timers.pop(sid, None)
            if t:
                t.cancel()
        for line in lines:
            self._terminal_line(sid, re.sub(r"[\x00-\x08\x0b-\x1f\x7f]", "", line))
        if rest:
            self._flush_later(sid)
        return {"ok": True, "lines": len(lines), "held": bool(rest)}

    def m_seen(self, p):
        self._row(p.get("id"))
        return {"ok": True}

    def m_signal(self, p):
        self._interrupt(self._row(p.get("id")), int(p.get("signal") or 2))
        return {"ok": True}

    def m_close(self, p):
        self._row(p.get("id"))
        return {"ok": True, "detached": True}   # never closes the user's tab

    def m_create(self, p):
        raise TabsError("open tabs in Terminal or iTerm2; the phone lists them here")

    def m_hello(self, p):
        return {"backend": "tabs", "sessions": len(self._rows())}


# 0.21.0 · ONR-95 · BrowserTabs.listScript. Only called on explicit "Show browser tabs".
def browser_tabs(runner=_procs.run):
    browsers = ("Google Chrome", "Chromium", "Brave Browser", "Microsoft Edge", "Arc",
                "Vivaldi", "Opera", "Safari", "Safari Technology Preview")
    for app in browsers:
        if runner(["/usr/bin/pgrep", "-x", app])[0]:
            continue
        safari = app.startswith("Safari")
        active = "index of current tab of w" if safari else "active tab index of w"
        title = "name" if safari else "title"
        script = f'''if application "{app}" is not running then return ""
set fs to character id 31
set rs to character id 30
set outputText to ""
tell application "{app}"
    repeat with w in windows
        set wid to id of w
        set ai to {active}
        set urls to URL of every tab of w
        set names to {title} of every tab of w
        repeat with i from 1 to count of urls
            set u to item i of urls
            if u is missing value then set u to ""
            set outputText to outputText & wid & fs & i & fs & (i = ai) & fs & u & fs & (item i of names) & rs
        end repeat
    end repeat
end tell
return outputText'''
        rc, out, err = runner(osa_argv(script), timeout=OSA_TIMEOUT)
        if rc:
            msg = ("Allow the helper to control " + app + " in Privacy & Security › Automation."
                   if permission_error(err) else "Could not read tabs. Pull to retry.")
            yield app, [], msg
            continue
        fields = [r.split(US, 4) for r in out.split(RS)]
        yield app, [r for r in fields if len(r) == 5], "No tabs open."
