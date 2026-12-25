#!/usr/bin/env python3
"""ONR-149 QA: start the loop-01 lead INSIDE its worktree (the New Session sheet cannot pick a worktree folder).
Same request the iPad and tools/crew-live-test.py use (session.new); the session shows in One Roof like any other.
Usage: python3 app/scripts/qa-start-lead.py <engine wire> <worktree path>"""
import json, os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "bridge"))
import macrequests
wire, wt = sys.argv[1], os.path.abspath(os.path.expanduser(sys.argv[2]))
prompt = ("Create qa-scratch/stats.py with a function mean(xs) that returns the arithmetic mean of a list of numbers, plus "
          "qa-scratch/test_stats.py with two pytest tests. Commit both with the message 'ONR-149 · [onr-langgraph] engine %s stats'. "
          "Touch nothing else. When a reviewer sends findings, fix them and commit again with the same message tag." % wire)
code, body = macrequests.ask(os.path.expanduser("~/Library/Application Support/One Roof"), "session.new",
                             args={"folder": wt, "name": "QA engine %s" % wire, "prompt": prompt, "workstream": "ONR-LANGGRAPH",
                                   "agent": "claude", "review": "on", "two": "on", "rounds": "3"}, wait=20)
print(code, json.dumps(body)[:400])
