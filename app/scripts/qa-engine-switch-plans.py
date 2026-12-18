#!/usr/bin/env python3
"""ONR-149 · Write the three engine-switch QA plans (one per engine, same scenarios) into app/Resources/qa/plans/.

Run from the repo root: python3 app/scripts/qa-engine-switch-plans.py
Each plan is run from QA › Run as its own tester session; the results sit side by side under QA (filter: plan).
"""
import json, pathlib

ENGINES = [
    ("native", "One Roof native (default)", "Native"),
    ("openai_agents", "OpenAI Agents SDK", "OpenAI Agents SDK"),
    ("langgraph", "LangGraph", "LangGraph"),
]
ROOT = pathlib.Path(__file__).resolve().parents[2]
OUT = ROOT / "app" / "Resources" / "qa" / "plans"
AX = "swift ~/Projects/labs/oneroof/app/scripts/ax-drive.swift <pid>"


def plan(wire: str, label: str, short: str) -> dict:
    other = "langgraph" if wire != "langgraph" else "openai_agents"
    other_label = dict((w, l) for w, l, _ in ENGINES)[other]
    unit = f"qa-{wire.replace('_', '-')}"
    wt = f"~/Projects/labs/oneroof/.worktrees/onr-qa-{unit}"
    s = []
    s.append(dict(id="build-01", area="release", issue="ONR-149", title="The installed app is the dev build under test",
        steps=["Run: bash ~/Projects/_common/scripts/release/oneroof-install.sh --check",
               "Note the installed and running versions and the commit after '+'."],
        expected="Installed and running versions match. For an 'after' run the build contains ONR-149 (the commit is on or after the ONR-149 landing; check with: git -C ~/Projects/labs/oneroof merge-base --is-ancestor <commit-of-ONR-149> <build commit>, or say which build you saw). For the 'before' run any 2.2.6 dev build is fine: record it.",
        evidence="The --check output."))
    s.append(dict(id="picker-01", area="engine-switch", issue="ONR-149", drivesUI=True, mayChange=True,
        title=f"Settings › Permissions › Orchestration engine offers three engines; select {label}",
        steps=[f"With ax-drive ({AX}): open Settings (menu One Roof › Settings…, find it with `menus`), open Permissions, dump `texts`.",
               "Find the Orchestration engine picker and list its options and the availability line under it.",
               f"Select \"{label}\" (press it), dump `texts` again and confirm it is selected.",
               "Close Settings."],
        expected=f"Three options: One Roof native (default), OpenAI Agents SDK, LangGraph. Native is marked default. The line under the picker says whether the selected engine is available (for the two Python engines: the runtime and its version). After selecting, \"{label}\" is the selected engine. A build with only two options (OpenAI SDK, LangGraph) FAILS this scenario.",
        evidence="Both texts dumps (the picker lines)."))
    s.append(dict(id="picker-02", area="engine-switch", issue="ONR-149",
        title="The choice is saved and reaches a new session",
        steps=["Read-only: python3 -c \"import plistlib,subprocess,json; d=plistlib.loads(subprocess.run(['defaults','export','io.github.gaurav8936.oneroof','-'],capture_output=True).stdout)['settings']; print(json.loads(d).get('orchestrationSDK'))\""],
        expected=f"orchestrationSDK is \"{wire}\".",
        evidence="The orchestrationSDK value (never print anything that looks like a key)."))
    s.append(dict(id="loop-01", area="review-loop", issue="ONR-149", drivesUI=True, mayChange=True,
        title=f"A real review loop runs end to end on {label}, with visible sessions",
        steps=[f"Make a throwaway worktree for the lead (never git init): bash ~/Projects/_common/scripts/worktree/wt-new.sh ONR-QA {unit} ~/Projects/labs/oneroof --no-install   (it prints the path, expected {wt}; if it exists, add -2, -3 …).",
               f"Start the lead INSIDE that worktree (New Session cannot pick a worktree folder; this is the iPad's session.new request, and the session shows in One Roof like any other): python3 ~/Projects/labs/oneroof/app/scripts/qa-start-lead.py {wire} <worktree path>. It must print 200 and ok.",
               "Watch 'QA engine " + wire + "' for up to 25 minutes: every ~2 minutes dump texts (AX_WINDOW=\"<window title>\" " + AX.replace("<pid>", "<pid>") + " texts aims at one window; titles are in the Window menu) and note the review pill (phase, round, engine).",
               "Read-only: sqlite3 -readonly ~/Library/Application\\ Support/One\\ Roof/sessions.sqlite \"select json from sessions where json like '%QA engine " + wire + "%'\" and print orchestration engine, reviewPhase, currentRound, engineDecisions, engineNotice for the lead."],
        expected=f"The pill names the engine \"{short}\". The lead's commit in its worktree starts a review round; the reviewers show under the lead and stay visible. Every decision is in orchestration.engineDecisions with engine \"{wire}\", which is pinned on the session. The loop ends in Passed or Needs decision within the round limit. A reviewer out of usage or signed out gives ERROR and the decision 'ask_owner' (Needs decision): that still counts as the engine deciding; record which reviewer failed and why.",
        evidence="The pill dumps over time, the left-tree lines, and the orchestration fields."))
    s.append(dict(id="loop-02", area="review-loop", issue="ONR-149", drivesUI=True, mayChange=True,
        title="The owner's next step after a settled round is applied once, on the same engine",
        steps=["Open the lead's review popover (its review pill) and press \"Run review now\" once (it exists in Needs decision and Passed).",
               "Wait up to 10 minutes, then read the orchestration fields as in loop-01."],
        expected=f"Exactly one new round starts on engine \"{wire}\" and ends in Passed or Needs decision; one new set of decision lines.",
        evidence="Before/after phase, round and decision lines."))
    s.append(dict(id="switch-01", area="engine-switch", issue="ONR-149", drivesUI=True, mayChange=True,
        title="Flipping the switch does not move a running session",
        steps=[f"With the loop-01 session still open, open Settings › Permissions and select \"{other_label}\". Close Settings.",
               "Read the loop-01 session's orchestration.engine again (as in loop-01).",
               f"Open File › New Session and check what engine its summary shows (dump texts), then press Cancel (do not start it).",
               f"Set the engine back to \"{label}\" in Settings."],
        expected=f"The running session keeps engine \"{wire}\" (pinned). New Session shows \"{other_label}\" for a new session. Setting it back works.",
        evidence="The engine field before/after and the New Session summary line."))
    s.append(dict(id="fallback-01", area="engine-switch", issue="ONR-149",
        title="If the Python runtime is missing, native takes over with a notice",
        steps=["Read-only: read the help page Contents/Resources/help/orchestration-engines.md in the app bundle (search for 'runtime' / 'fallback').",
               "Run the unit tests that cover it: cd ~/Projects/labs/oneroof/app && swift test --manifest-cache none --filter 'OrchestrationBridgeTests|EngineSwitchTests' 2>&1 | tail -5"],
        expected="The help says a missing or old runtime means new sessions start on native with a visible notice, and a running non-native session pauses its review with a notice (never silently switches). The tests pass.",
        evidence="The help lines and the test summary line."))
    s.append(dict(id="parity-01", area="engine-switch", issue="ONR-149",
        title="Engine parity tests pass",
        steps=["cd ~/Projects/labs/oneroof/orchestration && uv sync --frozen --python /opt/homebrew/opt/python@3.12/bin/python3.12 >/dev/null && uv run pytest -q 2>&1 | tail -3"],
        expected="All tests pass, including the review step tests for openai_agents and langgraph (same decisions for the same events).",
        evidence="The pytest summary line."))
    s.append(dict(id="cleanup-01", area="housekeeping", issue="ONR-149",
        title="Leave the sessions for the owner; note the worktree",
        steps=["Do NOT close the lead or reviewer sessions from loop-01 (the owner inspects them).",
               f"Record the worktree path ({wt}) and its commits: git -C {wt} log --oneline -3"],
        expected="Sessions stay visible; the worktree holds only qa-scratch commits.",
        evidence="The git log lines."))
    return dict(
        id=f"onr-engine-switch-{wire.replace('_', '-')}-20261217",
        title=f"Engine switch · {label}: same tests on each engine (ONR-149)",
        summary=f"The same scenarios run once per orchestration engine. This plan tests {label}. Native must match its 'before' baseline exactly; the two opt-in engines must reach the same outcomes.",
        project="ONR-LANGGRAPH", initiative="One Roof", issues=["ONR-148", "ONR-149"], agent="claude", skill="verifier",
        context=[
            "Reviewers may be out of usage or signed out: record it, never try to fix accounts.",
            "YOUR ONLY JOB IS THIS PLAN. Skip the usual session-start routine (no where-are-we, no handoff reading, no weekly goals, no Slack): start at scenario build-01 right away and finish with one results line per scenario.",
            "The app under test is /Applications/One Roof.app; its source is ~/Projects/labs/oneroof (decision: docs/projects/onr-langgraph/00_three-way-engine-switch.md, build plan: 05_build-plan.md).",
            f"Engine under test: {label} (wire value {wire}). The three engines: One Roof native (default, Swift), OpenAI Agents SDK (opt-in, Python sidecar), LangGraph (opt-in, Python sidecar).",
            f"Drive the app with the Accessibility API: {AX} menus | menu \"<Menu>\" \"<Item>\" | texts | tree [depth] | press \"<title>\". pid: pgrep -f '/Applications/One Roof.app/Contents/MacOS/OneRoof'. If Accessibility is not allowed, mark those scenarios blocked with that reason.",
            "Sessions: ~/Library/Application Support/One Roof/sessions.sqlite (table sessions: id, json, updated), read-only (sqlite3 -readonly).",
            "Subscription agents only (Claude, Codex, Antigravity); no paid API calls. Never read or print a key. Never push, merge or deploy. Leave the sessions you start open for the owner.",
            "If a scenario cannot run on this build (for example the 'before' build has no three-way picker), mark it fail or blocked with the reason: that is the baseline.",
        ],
        scenarios=s,
    )


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    for w, l, sh in ENGINES:
        p = plan(w, l, sh)
        (OUT / f"{p['id']}.json").write_text(json.dumps(p, indent=2, ensure_ascii=False) + "\n")
        print(OUT / f"{p['id']}.json", len(p["scenarios"]), "scenarios")
