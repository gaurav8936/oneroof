"""ONR-93 · sessionplus.py: the open session's Agents, Shell n, Subagents, Crew, Plan tabs and View, as the Mac shows them."""
import json
import os
import re
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import sessionplus as sp  # noqa: E402

REPO = os.path.dirname(os.path.dirname(HERE))
LEAD = "AAAAAAAA-0000-0000-0000-000000000001"
REV = "BBBBBBBB-0000-0000-0000-000000000002"
HELP = "CCCCCCCC-0000-0000-0000-000000000003"
SHELL = "DDDDDDDD-0000-0000-0000-000000000004"
GONE = "EEEEEEEE-0000-0000-0000-000000000005"


def orch(**kw):
    o = {"adversarialReviewEnabled": True, "reviewerAgent": "codex", "maxReviewRounds": 3, "reviewPhase": "reviewing",
         "currentRound": 2, "changeCount": 1, "changeStartRound": 0, "maxSubagents": 2, "delegationRoster": [],
         "rounds": [
             {"round": 1, "reviewerAgent": "codex", "reviewerSessionId": REV, "verdict": "findings", "summary": "2 bugs",
              "details": "1. a\n2. b", "startedAt": "2026-12-16T10:00:00Z", "finishedAt": "2026-12-16T10:05:00Z"},
             {"round": 2, "reviewerAgent": "codex", "reviewerSessionId": REV, "verdict": "pending", "summary": "",
              "details": "", "startedAt": "2026-12-16T10:10:00Z",
              "reviewers": [{"agent": "codex", "sessionId": REV, "verdictPath": "/v", "verdict": "pending", "summary": "", "details": "",
                             "sessionNote": "same reviewer, next round"}]}]}
    o.update(kw)
    return o


def saved():
    return [
        {"id": LEAD, "name": "Fix login", "agent": "claude", "herdrAgent": "roof-lead", "createdAt": "2026-12-16T09:00:00Z",
         "launchedAt": "2026-12-16T09:00:05Z", "repoPath": "/tmp/x", "tags": [], "ticket": "ONR-1", "ticketTeam": "ONR",
         "moreTickets": [{"key": "ONR-2"}, {"key": "onr-1"}], "notes": "remember the cookie", "objective": "login works",
         "openingMessage": "go", "agentArgs": ["--model", "opus"], "orchestration": orch()},
        {"id": REV, "name": "Review · Fix login", "agent": "codex", "herdrAgent": "roof-rev", "parentSessionId": LEAD.lower(),
         "createdAt": "2026-12-16T10:00:01Z", "tags": ["review"]},
        {"id": HELP, "name": "delegate-kimi-1", "agent": "kimi", "herdrAgent": "roof-help", "parentSessionId": LEAD,
         "createdAt": "2026-12-16T09:30:00Z", "tags": []},
        {"id": SHELL, "name": "zsh", "agent": "shell", "herdrAgent": "roof-sh", "parentSessionId": LEAD,
         "createdAt": "2026-12-16T09:40:00Z", "tags": []},
        {"id": GONE, "name": "old", "agent": "claude", "archived": True, "parentSessionId": LEAD, "createdAt": "2026-12-16T09:00:00Z"},
    ]


def rows():
    return [{"id": "roof-lead", "uuid": LEAD, "live": True, "exited": False, "group": "active", "agent": "claude"},
            {"id": "roof-rev", "uuid": REV, "live": True, "exited": False, "group": "active"},
            {"id": "roof-help", "uuid": HELP, "live": False, "exited": True, "group": "exited"},
            {"id": "roof-sh", "uuid": SHELL, "live": True, "exited": False, "group": "active", "cwd": "~/x"}]


class AgentsTests(unittest.TestCase):
    def test_tree_from_the_root_with_roles(self):
        rep = sp.agents(saved(), rows(), "roof-rev")
        self.assertEqual(rep["root"], "roof-lead")
        self.assertEqual(rep["focus"], "roof-rev")
        self.assertEqual([(n["id"], n["role"], n["depth"]) for n in rep["nodes"]],
                         [("roof-lead", "primary", 0), ("roof-help", "subagent", 1), ("roof-rev", "reviewer", 1)])
        self.assertTrue(rep["nodes"][1]["delegated"])
        self.assertEqual(rep["nodes"][2]["rounds"], "R1 FINDINGS · R2 PENDING")
        self.assertEqual(rep["stats"]["rounds"], 2)
        self.assertEqual(rep["stats"]["findingsRounds"], 1)
        self.assertFalse(rep["stats"]["passed"])

    def test_events_in_time_order(self):
        kinds = [e["kind"] for e in sp.agents(saved(), rows(), "roof-lead")["events"]]
        self.assertEqual(kinds, ["started", "reviewAsked", "started", "verdict", "findingsSent", "reviewAsked"])

    def test_terminals_only_when_asked_and_unknown_session(self):
        self.assertNotIn("roof-sh", [n["id"] for n in sp.agents(saved(), rows(), "roof-lead")["nodes"]])
        self.assertIn("roof-sh", [n["id"] for n in sp.agents(saved(), rows(), "roof-lead", include_terminals=True)["nodes"]])
        self.assertIsNone(sp.agents(saved(), rows(), "phone-123"))

    def test_cycle_safe(self):
        s = saved()
        s[0]["parentSessionId"] = REV
        rep = sp.agents(s, rows(), "roof-lead")
        self.assertEqual(len({n["id"] for n in rep["nodes"]}), len(rep["nodes"]))


class TabsTests(unittest.TestCase):
    def test_strip_and_shells(self):
        t = sp.tabs(saved(), rows(), "roof-lead", subagent_count=3, changes=2, offers=0)
        self.assertEqual([x["title"] for x in t["tabs"]],
                         ["Terminal", "Shell 1", "Files", "Changes 2", "Crew 3", "Viewer", "Agents"])
        self.assertEqual(t["shells"][0]["id"], "roof-sh")

    def test_exited_shell_is_not_a_tab_and_no_tree(self):
        r = rows()
        r[3].update(live=False, exited=True, group="exited")
        s = [x for x in saved() if x["id"] in (LEAD, SHELL)]
        s[0]["orchestration"] = None
        t = sp.tabs(s, r, "roof-lead")
        self.assertEqual(t["shells"], [])
        self.assertFalse(t["agentTree"])


class CrewTests(unittest.TestCase):
    def test_roles_file_matches_the_mac(self):
        roles = sp.load_roles(os.path.join(REPO, "app/Resources/agent-routing/companions.json"))
        self.assertEqual([r["id"] for r in roles], ["reviewer", "verifier", "test-writer", "security", "plan-reviewer",
                                                     "qa-tester", "docs", "performance", "ux", "wrap-up"])   # ONR-118
        swift = open(os.path.join(REPO, "app/Sources/OneRoofCore/Crew.swift")).read()
        for raw, label in sp.TRIGGER_LABEL.items():
            self.assertRegex(swift, r'case \.%s: return "%s"' % (raw, re.escape(label)))

    def test_reviewer_always_there(self):
        self.assertEqual(sp.load_roles("/nonexistent")[0]["id"], "reviewer")

    def test_old_session_converts_and_line_says_checking(self):
        roles = sp.load_roles(os.path.join(REPO, "app/Resources/agent-routing/companions.json"))
        c = sp.crew(saved()[0], roles, 1)
        self.assertEqual(c["lead"]["agentName"], "Claude")
        self.assertEqual([(x["title"], x["agentName"], x["now"]) for x in c["companions"]],
                         [("Reviewer", "Codex", "checking change 1")])
        self.assertEqual(c["subagents"]["text"], "Subagents: the agent's own, unlimited")
        self.assertEqual(c["rounds"], "Change 1 · round 2 of 3")

    def test_managed_crew_with_plan_role(self):
        d = dict(saved()[0])
        d["orchestration"] = orch(reviewPhase="passed", crew={
            "companions": [{"id": "a", "role": "verifier", "agent": "kimi"}, {"id": "b", "role": "plan-reviewer", "agent": "codex"}],
            "roundsPerChange": 2, "subagents": {"mode": "managed", "cap": 3, "allowed": ["codex"], "auto": False}})
        c = sp.crew(d, sp.load_roles(os.path.join(REPO, "app/Resources/agent-routing/companions.json")), 1)
        self.assertEqual([x["now"] for x in c["companions"]], ["waiting for the next change", "not run yet (on the plan)"])
        self.assertEqual(c["subagents"]["text"], "Subagents 1 of 3 (managed)")
        self.assertEqual(c["subagents"]["left"], 2)
        self.assertTrue(c["subagents"]["builtInOff"])
        self.assertEqual(c["askAfter"], "Ask me after 2 rounds on one change")

    def test_delegated_helpers(self):
        self.assertEqual([h["id"] for h in sp.delegated(saved(), rows(), "roof-lead")], ["roof-help"])


def line(**o):
    return json.dumps(o)


class SubagentTests(unittest.TestCase):
    def test_task_tool_then_result(self):
        main = "\n".join([
            line(timestamp="2026-12-16T10:00:00Z", message={"role": "assistant", "content": [
                {"type": "tool_use", "id": "t1", "name": "Task", "input": {"description": "Find bug", "prompt": "look", "model": "haiku"}}]}),
            line(timestamp="2026-12-16T10:00:10Z", isSidechain=True, parentToolUseID="t1", uuid="u1", message={
                "role": "assistant", "model": "claude-haiku", "usage": {"input_tokens": 10, "output_tokens": 5},
                "content": [{"type": "text", "text": "reading"},
                            {"type": "tool_use", "id": "x", "name": "Edit", "input": {"file_path": "/a.py", "new_string": "1\n2", "old_string": "1"}}]}),
            line(timestamp="2026-12-16T10:01:00Z", message={"role": "user", "content": [{"type": "tool_result", "tool_use_id": "t1", "content": "done"}]}),
        ])
        subs = sp.claude_subagents(main, [], now=sp.when("2026-12-16T11:00:00Z"))
        self.assertEqual(len(subs), 1)
        s = subs[0]
        self.assertEqual((s["name"], s["asked"], s["status"], s["tokens"], s["lastText"]), ("Find bug", "look", "done", 15, "reading"))
        self.assertEqual(s["touched"], [{"path": "/a.py", "added": 2, "removed": 1, "read": False}])

    def test_async_launch_is_not_the_end_but_a_notification_is(self):
        main = "\n".join([
            line(timestamp="2026-12-16T10:00:00Z", message={"role": "assistant", "content": [
                {"type": "tool_use", "id": "t2", "name": "Agent", "input": {"subagent_type": "explore"}}]}),
            line(timestamp="2026-12-16T10:00:01Z", toolUseResult={"status": "async_launched"},
                 message={"role": "user", "content": [{"type": "tool_result", "tool_use_id": "t2", "content": "ok"}]}),
        ])
        now = sp.when("2026-12-16T10:02:00Z")
        self.assertEqual(sp.claude_subagents(main, [], now)[0]["status"], "running")
        done = main + "\n" + line(timestamp="2026-12-16T10:03:00Z", message={"role": "user", "content":
                                  "<task-notification><tool-use-id>t2</tool-use-id><status>completed</status></task-notification>"})
        s = sp.claude_subagents(done, [], now)[0]
        self.assertEqual((s["name"], s["status"]), ("explore", "done"))

    def test_meta_file_seeds_and_quiet_rule(self):
        tail = line(timestamp="2026-12-16T10:00:00Z", message={"role": "user", "content": "do it"}) + "\n" + \
            line(timestamp="2026-12-16T10:05:00Z", message={"role": "assistant", "content": [{"type": "text", "text": "All done"}]})
        f = {"meta": {"toolUseId": "t9", "description": "Write tests", "model": "sonnet"}, "head": tail, "tail": tail,
             "modified": sp.when("2026-12-16T10:05:00Z")}
        s = sp.claude_subagents("", [f], now=sp.when("2026-12-16T10:20:00Z"))[0]
        self.assertEqual((s["id"], s["name"], s["asked"], s["status"], s["ended"]),
                         ("t9", "Write tests", "do it", "done", sp.when("2026-12-16T10:05:00Z")))
        self.assertEqual(sp.claude_subagents("", [f], now=sp.when("2026-12-16T10:06:00Z"))[0]["status"], "running")

    def test_files_on_disk_and_other_agents(self):
        with tempfile.TemporaryDirectory() as d:
            tr = os.path.join(d, "abc.jsonl")
            open(tr, "w").write("")
            os.makedirs(os.path.join(d, "abc", "subagents"))
            open(os.path.join(d, "abc", "subagents", "agent-1.jsonl"), "w").write(
                line(timestamp="2026-12-16T10:00:00Z", message={"role": "user", "content": "hi"}) + "\n")
            open(os.path.join(d, "abc", "subagents", "agent-1.meta.json"), "w").write(json.dumps({"toolUseId": "tA", "agentType": "x"}))
            out = sp.subagents("claude", tr)
            self.assertEqual([s["id"] for s in out["subagents"]], ["tA"])
            self.assertTrue(out["exact"])
        self.assertIn("keeps no subagent record", sp.subagents("codex", None)["note"])


class PlanAndViewTests(unittest.TestCase):
    def test_plan_tabs(self):
        p = sp.plan(saved()[0], rows()[0], None, None)
        self.assertEqual([t["key"] for t in p["ticket"]["tickets"]], ["ONR-1", "ONR-2"])
        self.assertEqual(p["ticket"]["args"], "--model opus")
        self.assertEqual(p["ticket"]["openingLabel"], "Opening message")
        self.assertEqual(p["notes"]["text"], "remember the cookie")
        self.assertEqual(p["usage"]["text"], "Starting: its processes show here in a few seconds.")
        self.assertEqual(sp.plan({}, None, None, None)["usage"]["text"], "This session is not running, so it uses no memory or CPU.")

    def test_usage_tree(self):
        procs = {10: {"pid": 10, "ppid": 1, "rssMB": 5.0, "cpu": 0.1, "etime": "1:00", "name": "roofd"},
                 11: {"pid": 11, "ppid": 10, "rssMB": 300.0, "cpu": 12.0, "etime": "1:00", "name": "claude"},
                 12: {"pid": 12, "ppid": 11, "rssMB": 50.0, "cpu": 1.0, "etime": "0:10", "name": "node"},
                 99: {"pid": 99, "ppid": 1, "rssMB": 1000.0, "cpu": 50.0, "etime": "9:00", "name": "other"}}
        u = sp.usage(procs, 10)
        self.assertEqual((u["rssMB"], u["processes"], [r["role"] for r in u["list"]]), (355.0, 3, ["holder", "agent", "child"]))
        self.assertIsNone(sp.usage(procs, 7))

    def test_view_is_read_only(self):
        v = sp.view(saved()[0], None, {"milestones": []}, {"subagents": []}, {"companions": []}, {"nodes": []})
        self.assertTrue(v["readOnly"])
        self.assertEqual(v["session"]["id"], "roof-lead")
        self.assertEqual(v["session"]["tickets"], ["ONR-1", "ONR-2"])

    def test_dates(self):
        self.assertEqual(sp.when("2026-12-16T10:00:00.500+01:00"), sp.when("2026-12-16T09:00:00Z") + 0.5)
        self.assertEqual(sp.when(0), sp.APPLE_EPOCH)


if __name__ == "__main__":
    unittest.main()
