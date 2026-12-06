#!/usr/bin/env python3
"""Scripted stand-ins for One Roof's builder crews in Trials (D95, LAB-2690 Q2). Never starts an agent.

One JSON request on stdin ({role, input: {case, outputs, …}}), one JSON answer on stdout (the plug-in slot contract). The role is the first argument:

  lead     reads the ticket: scope (large when the ticket says "large"), done_when (after "done when:"), a plan
  maker    "builds": its handoff names the ticket and the attempt (attempt n+1 after a send-back)
  fixer    the same as maker, for the fix-until-the-trials-pass loop
  checker  answers the recorded verdict for this ticket and attempt (verdicts.json "checker")
  finish   the finish line: the recorded verdict of the trials run for this ticket and attempt (verdicts.json "finish")

A verdict that is not recorded is FAIL, never a guessed PASS.
"""
import json, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))


def ticket(text):
    m = re.search(r"\bT-\d+\b", text or "")
    return m.group(0) if m else "T-?"


def attempt(handoff):
    m = re.search(r"attempt (\d+)", handoff or "")
    return int(m.group(1)) if m else 0


def recorded(kind, t, n):
    with open(os.path.join(HERE, "verdicts.json"), encoding="utf-8") as f:
        book = json.load(f).get(kind, {})
    seq = book.get(t, [])
    return seq[n - 1] if 0 < n <= len(seq) else None


def main():
    role = sys.argv[1] if len(sys.argv) > 1 else ""
    req = json.load(sys.stdin)
    req = req.get("input", req)  # the slot contract wraps the block's input: {role, input}
    case = req.get("case") or {}
    out = req.get("outputs") or {}
    text = case.get("text") or ""
    t = ticket(text)
    if role == "lead":
        ans = {"result": "ok", "scope": "large" if re.search(r"\blarge\b", text, re.I) else "small",
               "plan": f"{t}: one change, with tests", "summary": f"triaged {t}"}
        m = re.search(r"done when:\s*(.+)$", text, re.I)
        if m:
            ans["done_when"] = m.group(1).strip()
    elif role in ("maker", "fixer"):
        stage = "build" if role == "maker" else "fix"
        n = attempt(out.get(f"{stage}.handoff")) + 1
        ans = {"result": "ok", "handoff": f"{t} attempt {n}", "summary": f"{role}: {t} attempt {n} (scripted stand-in)"}
    elif role == "checker":
        n = attempt(out.get("build.handoff"))
        v = recorded("checker", t, n) or "FAIL"
        ans = {"result": "ok", "verdict": v, "reasons": [] if v == "PASS" else [f"{t} attempt {n}: recorded FAIL"],
               "summary": f"checker: {v} on {t} attempt {n} (recorded verdict)"}
    elif role == "finish":
        n = attempt(out.get("fix.handoff"))
        v = recorded("finish", t, n) or "FAIL"
        ans = {"verdict": v, "reasons": [] if v == "PASS" else [f"{t} attempt {n}: the trial set is still red (recorded)"]}
    else:
        print(json.dumps({"error": f"no stand-in for {role}"}))
        return 1
    print(json.dumps(ans))
    return 0


if __name__ == "__main__":
    sys.exit(main())
