"""ONR-38 · Antigravity (SQLite + protobuf steps) and Gemini CLI (chat JSONL) conversations become the same turn/step
timeline as Claude and Codex, so the phone's pull-down reading and the rail work for them.
python3 -m unittest discover -s bridge/tests"""
import json
import os
import shutil
import sqlite3
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import roof_bridge as rb  # noqa: E402


def varint(n):
    out = b""
    while True:
        b = n & 0x7F
        n >>= 7
        out += bytes([b | (0x80 if n else 0)])
        if not n:
            return out


def fld(f, v):
    """A protobuf field: int → varint, str/bytes → length-delimited."""
    if isinstance(v, int):
        return varint(f << 3) + varint(v)
    v = v.encode() if isinstance(v, str) else v
    return varint((f << 3) | 2) + varint(len(v)) + v


def meta(at):
    return fld(1, fld(1, at))


T0 = 1797263239


def agy_db(path, steps):
    db = sqlite3.connect(path)
    db.execute("CREATE TABLE steps (idx integer primary key, step_type integer, status integer, metadata blob, "
               "step_payload blob)")
    for i, (ty, status, at, payload) in enumerate(steps):
        db.execute("insert into steps values (?,?,?,?,?)", (i, ty, status, meta(at), payload))
    db.commit()
    db.close()


def call(cid, name, args):
    return fld(1, cid) + fld(2, name) + fld(3, json.dumps(args))


class Antigravity(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.db = os.path.join(self.tmp, "c.db")

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def test_prompt_reply_tools_and_results(self):
        agy_db(self.db, [
            (101, 3, T0, fld(114, fld(1, "The following system message was injected by a SessionStart hook"))),
            (14, 3, T0 + 1, fld(19, fld(2, "Fix the login bug\nthen run the tests"))),
            (15, 3, T0 + 5, fld(20, fld(1, "Looking at the login code first.") + fld(3, "thinking, not shown")
                                + fld(7, call("c1", "read_file", {"Path": "/r/app/login.py"}))
                                + fld(7, call("c2", "run_command", {"CommandLine": "pytest -q tests"})))),
            (132, 3, T0 + 6, fld(5, fld(4, call("c1", "read_file", {}))) + fld(140, fld(2, fld(1, "def login():\n    pass")))),
            (132, 5, T0 + 9, fld(5, fld(4, call("c2", "run_command", {}))) + fld(140, fld(3, "1 failed, 4 passed"))),
            (15, 3, T0 + 12, fld(20, fld(7, call("c3", "edit_file", {"Path": "/r/app/login.py", "Target": "pass",
                                                                       "Replacement": "return check()"})))),
            (23, 3, T0 + 20, fld(30, fld(5, "<summary>…</summary>"))),
            (14, 3, T0 + 30, fld(19, fld(3, fld(1, "older CLI keeps the prompt here")))),
            (17, 3, T0 + 31, fld(24, fld(3, fld(1, "Individual quota reached.")))),
        ])
        v = rb.timeline_any(self.db, "agy").view()
        self.assertEqual([m["kind"] for m in v["milestones"]], ["prompt", "compact", "prompt"])
        self.assertEqual(v["turns"], 2)
        first = v["milestones"][0]
        self.assertEqual(first["title"], "Fix the login bug")
        self.assertEqual(first["at"], T0 + 1)
        self.assertEqual([(s["kind"], s["title"], s["ok"]) for s in first["steps"]], [
            ("reply", "Looking at the login code first.", True),
            ("read", "login.py", True),
            ("test", "pytest -q tests", False),   # status 5: the command failed
            ("edit", "login.py", None),           # no result yet: still running
        ])
        self.assertEqual(v["milestones"][2]["title"], "older CLI keeps the prompt here")
        self.assertEqual(v["milestones"][2]["steps"][0]["ok"], False)   # the quota error

    def test_conversation_texts_come_from_the_refs(self):
        agy_db(self.db, [
            (14, 3, T0, fld(19, fld(2, "Please run it"))),
            (15, 3, T0 + 2, fld(20, fld(1, "Running.\n\nDone, all green.")
                                + fld(7, call("c1", "run_command", {"CommandLine": "make test"})))),
            (132, 3, T0 + 3, fld(5, fld(4, call("c1", "run_command", {}))) + fld(140, fld(3, "ok 12 tests"))),
        ])
        tl = rb.timeline_any(self.db, "agy")
        m = tl.milestones[0]
        self.assertEqual(rb._ref_text(self.db, tl.refs[m["id"]]), "Please run it")
        reply, cmd = m["steps"]
        self.assertEqual(rb._ref_text(self.db, tl.refs[reply["id"]]), "Running.\n\nDone, all green.")
        text = rb._ref_text(self.db, tl.refs[cmd["id"]])
        self.assertTrue(text.startswith("$ make test"), text)
        self.assertIn("ok 12 tests", text)

    def test_cache_is_reused_until_the_file_changes(self):
        agy_db(self.db, [(14, 3, T0, fld(19, fld(2, "one")))])
        a = rb.timeline_any(self.db, "agy")
        self.assertIs(rb.timeline_any(self.db, "agy"), a)
        time.sleep(0.01)
        db = sqlite3.connect(self.db)
        db.execute("insert into steps values (1, 14, 3, ?, ?)", (meta(T0 + 1), fld(19, fld(2, "two"))))
        db.commit()
        db.close()
        b = rb.timeline_any(self.db, "agy")
        self.assertIsNot(b, a)
        self.assertEqual(b.turns, 2)

    def test_a_finished_wal_conversation_reads_without_its_shm(self):
        """ONR-52: Antigravity's files are in WAL mode and a closed conversation leaves no -wal/-shm. A read-only open
        then has to create the -shm, which macOS's SQLite refuses ("unable to open database file", 55 of 57 real
        conversations on 12-14). A folder that refuses new files does the same under any SQLite."""
        agy_db(self.db, [(14, 3, T0, fld(19, fld(2, "after the session ended")))])
        db = sqlite3.connect(self.db)
        db.execute("pragma journal_mode=wal")
        db.close()   # the last connection: -wal and -shm are removed, the header still says WAL
        self.assertFalse(os.path.exists(self.db + "-shm"))
        os.chmod(self.tmp, 0o555)
        try:
            tl = rb.build_agy_timeline(self.db)
        finally:
            os.chmod(self.tmp, 0o755)
        self.assertEqual([m["title"] for m in tl.milestones], ["after the session ended"])

    def test_a_bad_step_is_skipped(self):
        agy_db(self.db, [(14, 3, T0, b"\xff\xff\xff"), (14, 3, T0 + 1, fld(19, fld(2, "still read")))])
        self.assertEqual([m["title"] for m in rb.timeline_any(self.db, "agy").milestones], ["still read"])

    def test_record_found_by_workspace_and_launch_time(self):
        home = os.path.join(self.tmp, "agy")
        os.makedirs(os.path.join(home, "conversations"))
        os.makedirs(os.path.join(home, "cache"))
        for cid in ("mine", "other"):
            agy_db(os.path.join(home, "conversations", cid + ".db"), [(14, 3, T0, fld(19, fld(2, cid)))])
        with open(os.path.join(home, "cache", "conversation_metadata.json"), "w") as f:
            json.dump({"conversations": {"other": {"summary": {"WorkspaceURIs": ["file:///somewhere/else"]}}}}, f)
        old = rb.AGY_DIR
        rb.AGY_DIR = home
        try:
            got = rb._agy_record(os.path.realpath(self.tmp), time.time() - 5)
        finally:
            rb.AGY_DIR = old
        self.assertEqual(os.path.basename(got or ""), "mine.db")


class GeminiCli(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.path = os.path.join(self.tmp, "session-2026-12-14T10-00-abcd.jsonl")

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def write(self, rows):
        with open(self.path, "w") as f:
            for r in rows:
                f.write(json.dumps(r) + "\n")

    def test_messages_tools_and_rewrites(self):
        ctx = {"id": "u0", "timestamp": "2026-12-14T10:00:00Z", "type": "user",
               "content": [{"text": "<session_context>\nThis is the Gemini CLI."}]}
        ask = {"id": "u1", "timestamp": "2026-12-14T10:00:05Z", "type": "user", "content": [{"text": "List the files"}]}
        reply = {"id": "g1", "timestamp": "2026-12-14T10:00:09Z", "type": "gemini", "content": "Here they are.",
                 "toolCalls": [{"id": "t1", "name": "run_shell_command", "args": {"command": "ls -la"}, "status": "success",
                                "resultDisplay": "a.txt\nb.txt"},
                               {"id": "t2", "name": "replace", "args": {"file_path": "/r/a.txt"}, "status": "error"}]}
        hook = {"id": "u00", "timestamp": "2026-12-14T10:00:01Z", "type": "user",
                "content": [{"text": "<hook_context>Before any other action, read READ-FIRST.md</hook_context>"}]}
        self.write([{"sessionId": "s", "kind": "main"}, ctx, hook, ask, {"$set": {"lastUpdated": "x"}}, reply,
                    {"id": "e1", "timestamp": "2026-12-14T10:01:00Z", "type": "error", "content": "quota"}])
        tl = rb.timeline_any(self.path, "gemini")
        v = tl.view()
        self.assertEqual([m["title"] for m in v["milestones"]], ["List the files"])
        steps = v["milestones"][0]["steps"]
        self.assertEqual([(s["kind"], s["title"], s["ok"]) for s in steps],
                         [("reply", "Here they are.", True), ("command", "ls -la", True), ("edit", "a.txt", False),
                          ("reply", "⚠ quota", False)])
        self.assertIn("b.txt", rb._ref_text(self.path, tl.refs[steps[1]["id"]]))

    def test_set_messages_replaces_the_history(self):
        a = {"id": "u1", "timestamp": "2026-12-14T10:00:05Z", "type": "user", "content": "first"}
        b = {"id": "u2", "timestamp": "2026-12-14T10:02:05Z", "type": "user", "content": "after the rewind"}
        self.write([a, {"$set": {"messages": [b]}}])
        self.assertEqual([m["title"] for m in rb.timeline_any(self.path, "gemini").milestones], ["after the rewind"])


if __name__ == "__main__":
    unittest.main()
