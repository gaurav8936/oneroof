#!/usr/bin/env python3
"""ONR-202 · last call and continue: start the NEXT One Roof session with this session's setup.

    python3 bridge/continue_session.py --handoff-file <the NEXT-SESSION-opening-message.txt last call wrote> \\
        [--times N] [--from SESSION] [--lead AGENT [--lead-model M] [--seat S]] \\
        [--reviewer AGENT [--reviewer-model M] | --no-review] [--name NAME] [--dry-run]

The One Roof app (it must be open) copies the setup of --from (default: this session, $ONEROOF_SESSION): lead agent,
seat, model and permission mode, the review and delegation set-up (reviewers, rounds, Crew, helpers, engine), folder
and issue. It starts the new session fresh, opening with a message that points at the handoff file.

The chain is bounded. --times N (default 1, at most 100) is how many sessions are still to come, counting the one this
starts. The new session is told how many it may start after itself (N-1); at 0 it ends with a plain last call. The
count only goes down, so a chain always ends.

--dry-run asks the app what it would start, and starts nothing. Exit 0 only when the app says it started (or would).
"""
import argparse
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import macrequests  # noqa: E402

SUPPORT = os.environ.get("ONEROOF_SUPPORT") or os.path.expanduser("~/Library/Application Support/One Roof")
MAX_TIMES = 100  # owner 2026-12-22 (was 10); mirrors OneRoofCore SessionContinuation.maxChain
PROJECTS = os.path.expanduser("~/Projects")


def opening(handoff_path, left_after):
    """The new session's opening message: read the handoff, do the work, then end or continue the chain."""
    if left_after > 0:
        close = ("3. When the work is done, or you are close to the end of your context, run the "
                 "last-call-and-continue skill with --times %d. You may start %d more session%s after yourself; "
                 "the count only goes down, never up." % (left_after, left_after, "" if left_after == 1 else "s"))
    else:
        close = ("3. When the work is done, run a plain last call (the last-call skill). Do NOT continue: this is the "
                 "last session of the chain.")
    return ("You continue the work of the previous session (last call and continue).\n\n"
            "1. Read the handoff: %s. It is your brief: start with its first step.\n"
            "2. Do the leftover work it lists, under the same rules as before.\n"
            "%s" % (handoff_path, close))


def build_args(a, handoff_path):
    left_after = a.times - 1
    args = {"prompt": opening(handoff_path, left_after), "chain": str(left_after)}
    if a.name:
        args["name"] = a.name
    if a.lead:
        args["agent"] = a.lead
    if a.lead_model:
        args["model"] = a.lead_model
    if a.seat:
        args["seat"] = a.seat
    if a.no_review:
        args["review"] = "off"
    elif a.reviewer:
        args["reviewer"] = a.reviewer
    if a.reviewer_model:
        args["reviewerModel"] = a.reviewer_model
    if a.dry_run:
        args["dryRun"] = "on"
    return args


def check_handoff(path):
    """The handoff must be a non-empty file inside ~/Projects (work never lives outside it)."""
    full = os.path.realpath(os.path.expanduser(path))
    if not full.startswith(os.path.realpath(PROJECTS) + os.sep):
        return None, "the handoff must be inside ~/Projects (it is %s)" % path
    try:
        with open(full, encoding="utf-8") as f:
            if not f.read().strip():
                return None, "the handoff is empty: %s" % path
    except OSError as e:
        return None, "cannot read the handoff: %s" % e
    return full, None


def parse(argv):
    ap = argparse.ArgumentParser(description="Start the next One Roof session with this session's setup (ONR-202).")
    ap.add_argument("--handoff-file", required=True, help="the opening-message file the last call wrote")
    ap.add_argument("--times", type=int, default=1, help="sessions still to come, counting this one (1-%d)" % MAX_TIMES)
    ap.add_argument("--from", dest="source", default=os.environ.get("ONEROOF_SESSION", ""),
                    help="the session to continue (default: $ONEROOF_SESSION)")
    ap.add_argument("--lead", help="a different lead agent (claude, codex, gemini, opencode …)")
    ap.add_argument("--lead-model", help="the lead's model (an open-weight lead: glm, deepseek, kimi …)")
    ap.add_argument("--seat", help="the lead's seat (account)")
    ap.add_argument("--reviewer", help="a different reviewer agent")
    ap.add_argument("--reviewer-model", help="the reviewer's model")
    ap.add_argument("--no-review", action="store_true", help="turn the review loop off")
    ap.add_argument("--name", help="the new session's name (default: the old name · continued)")
    ap.add_argument("--dry-run", action="store_true", help="ask what it would start; start nothing")
    return ap.parse_args(argv)


def main(argv=None):
    a = parse(argv)
    if not 1 <= a.times <= MAX_TIMES:
        print("error: --times is 1 to %d (a chain always ends)" % MAX_TIMES, file=sys.stderr)
        return 2
    if a.no_review and (a.reviewer or a.reviewer_model):
        print("error: --no-review and --reviewer do not go together", file=sys.stderr)
        return 2
    if not a.source:
        print("error: no session to continue: run inside a One Roof session, or pass --from", file=sys.stderr)
        return 2
    path, err = check_handoff(a.handoff_file)
    if err:
        print("error: " + err, file=sys.stderr)
        return 2
    code, body = macrequests.ask(SUPPORT, "session.continue", session=a.source, args=build_args(a, path), wait=15)
    print(json.dumps({"status": code, **body}, indent=1))
    return 0 if code == 200 and body.get("ok") else 1


if __name__ == "__main__":
    raise SystemExit(main())
