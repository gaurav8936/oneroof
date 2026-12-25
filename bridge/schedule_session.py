#!/usr/bin/env python3
"""ONR-111 · schedule a NEW One Roof session for one task at a clock time (the schedule-session skill's command).

    python3 bridge/schedule_session.py --at 23:00 --brief-file BRIEF.md --name "Production release" \
        [--agent claude] [--folder DIR] [--reviewer auto|codex|none|...] [--issue ONR-110] [--workstream CODE] \
        [--done-when TEXT] [--no-wake]

It hands the request to the One Roof app on this Mac (the app must be open), which saves the session and shows it as
"Scheduled · 11:00 PM"; at that time the app (or roofd, with Settings › Allow scheduled runs on) starts it with the
brief as its opening message. Unless --no-wake, it also writes a one-line owner script that wakes the Mac five minutes
before (pmset needs the owner's password, so an agent never runs it). Exit 0 only when the app says it is scheduled.
"""
import argparse
import datetime as dt
import json
import os
import shlex
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)   # ONR-203: lives next to macrequests.py; the schedule-session skill is a card in the agentic-engineering kit
import macrequests  # noqa: E402

# The app's own folder (where it reads requests). Not ONEROOF_DATA: on a One Roof Mac that names the release data folder
# (2026-12-17 validation: the command looked there, found no app.json and said One Roof was not open).
SUPPORT = os.environ.get("ONEROOF_SUPPORT") or os.path.expanduser("~/Library/Application Support/One Roof")


def parse_time(text):
    """Mirrors OneRoofCore ScheduleTime.parse: 23:00, 2300, 11pm, 11:30 PM, 9am -> (hour, minute) or None."""
    t = text.strip().lower().replace(".", "")
    half = None
    for suffix in ("am", "pm"):
        if t.endswith(suffix):
            half, t = suffix, t[:-2].strip()
    if ":" in t:
        parts = t.split(":")
    elif 3 <= len(t) <= 4 and half is None:
        parts = [t[:-2], t[-2:]]
    else:
        parts = [t, "0"]
    if len(parts) != 2 or not all(p.isdigit() and 1 <= len(p) <= 2 for p in parts):
        return None
    h, m = int(parts[0]), int(parts[1])
    if not 0 <= m <= 59:
        return None
    if half:
        if not 1 <= h <= 12:
            return None
        h = (0 if h == 12 else h) if half == "am" else (12 if h == 12 else h + 12)
    return (h, m) if 0 <= h <= 23 else None


def next_occurrence(h, m, now=None):
    now = now or dt.datetime.now()
    at = now.replace(hour=h, minute=m, second=0, microsecond=0)
    return at if at > now else at + dt.timedelta(days=1)


def wake_script(d, at):
    """A one-line owner script next to the brief: wake the Mac 5 minutes before the start (needs sudo: owner only)."""
    wake = at - dt.timedelta(minutes=5)
    os.makedirs(d, exist_ok=True)
    path = os.path.join(d, "wake-%s.sh" % at.strftime("%Y%m%d-%H%M"))
    with open(path, "w") as f:
        f.write("#!/usr/bin/env bash\n# ONR-111: wake this Mac before a scheduled One Roof session.\n")
        f.write("sudo pmset schedule wake %s && pmset -g sched\n" % shlex.quote(wake.strftime("%m/%d/%y %H:%M:%S")))
    os.chmod(path, 0o755)
    return path


def main(argv=None):
    ap = argparse.ArgumentParser(description="Schedule a new One Roof session for one task.")
    ap.add_argument("--at", required=True, help="23:00, 11pm or 11:30 PM (the next one)")
    ap.add_argument("--brief-file", required=True, help="the brief: the opening message the session starts with")
    ap.add_argument("--name", required=True, help="the session's name in the list")
    ap.add_argument("--agent", default="claude", help="lead agent (default claude)")
    ap.add_argument("--folder", default=os.getcwd(), help="where the session starts (default: here)")
    ap.add_argument("--reviewer", default="auto", help="auto (another family), an agent name, or none")
    ap.add_argument("--issue", default="", help="Linear issue key, e.g. ONR-110")
    ap.add_argument("--workstream", default="", help="project code, e.g. ONR-BUGS-AND-ASKS")
    ap.add_argument("--done-when", default="", help="one line: how the session knows it is done")
    ap.add_argument("--no-wake", action="store_true", help="do not write the wake script")
    a = ap.parse_args(argv)

    hm = parse_time(a.at)
    if not hm:
        print("error: --at takes a time: 23:00, 11pm or 11:30 PM", file=sys.stderr)
        return 2
    try:
        with open(a.brief_file) as f:
            brief = f.read().strip()
    except OSError as e:
        print("error: cannot read the brief: %s" % e, file=sys.stderr)
        return 2
    if not brief:
        print("error: the brief is empty", file=sys.stderr)
        return 2
    folder = os.path.abspath(os.path.expanduser(a.folder))
    brief_path = os.path.abspath(a.brief_file)
    # The opening message points at the brief file (it can be long and the owner can edit it until the start).
    prompt = ("This session was scheduled with the schedule-session skill. Read the brief in %s and do the task it "
              "describes, starting with its first step." % brief_path)
    if len(brief) <= 6000:
        prompt += "\n\n--- brief ---\n" + brief
    args = {"agent": a.agent, "folder": folder, "name": a.name, "prompt": prompt, "at": "%02d:%02d" % hm,
            "doneWhen": a.done_when, "issue": a.issue, "workstream": a.workstream}
    if a.reviewer == "none":
        args["review"] = "off"
    else:
        args["review"] = "on"
        if a.reviewer != "auto":
            args["reviewer"] = a.reviewer
    code, body = macrequests.ask(SUPPORT, "session.schedule", args=args, wait=15)
    print(json.dumps({"status": code, **body}, indent=1))
    ok = code == 200 and body.get("ok")
    if ok and not a.no_wake:
        at = next_occurrence(*hm)
        path = wake_script(os.path.dirname(brief_path), at)
        print("wake script (owner runs it once in the Terminal app; sudo asks for the password, so not with the ! prefix): bash %s" % path)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
