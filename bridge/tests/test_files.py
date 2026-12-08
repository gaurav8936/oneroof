"""roof-bridge 0.10.0 · Files on the phone (LAB-2825..2827): finding a session's files, serving them in chunks, the
roof-share outbox and its alert. No network, no roofd: python3 -m unittest discover -s bridge/tests"""
import base64
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import artifacts as af  # noqa: E402
import roof_bridge as rb  # noqa: E402


def touch(path, data=b"%PDF-1.4 fake", age=0):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(data)
    if age:
        t = time.time() - age
        os.utime(path, (t, t))
    return os.path.realpath(path)


class Paths(unittest.TestCase):
    def test_paths_in_text(self):
        t = ('Wrote /tmp/x/report.pdf and ~/Downloads/Q3.xlsx, "out/chart.png"\\n then ./deck.pptx. '
             'Also notes.md, a.py and https://example.com/file.pdf?x=1')
        got = af.paths_in_text(t, "/work")
        self.assertIn("/tmp/x/report.pdf", got)
        self.assertIn(os.path.join(af.HOME, "Downloads/Q3.xlsx"), got)
        self.assertIn("/work/out/chart.png", got)
        self.assertIn("/work/deck.pptx", got)
        self.assertIn("/work/notes.md", got)          # found; `check` drops text kinds unless shared
        self.assertNotIn("/work/a.py", got)
        self.assertFalse(any(p.endswith("a.py") for p in got))

    def test_path_at_the_start_of_a_jsonl_line(self):   # review: tool output lines arrive as "\\n/path"
        self.assertEqual(af.paths_in_text('"done\\n/Users/x/report.pdf\\twrote ./out/a.xlsx"', "/w"),
                         ["/Users/x/report.pdf", "/w/out/a.xlsx"])

    def test_json_escaped_newline_and_no_cwd(self):
        self.assertEqual(af.paths_in_text('"saved to /a/b.pdf\\nDone"'), ["/a/b.pdf"])
        self.assertEqual(af.paths_in_text("rel/only.pdf"), [])   # relative without a folder: skipped

    def test_kinds(self):
        self.assertEqual(af.kind_of("a.PDF"), "pdf")
        self.assertEqual(af.kind_of("a.xlsx"), "sheet")
        self.assertEqual(af.kind_of("a.key"), "slides")
        self.assertEqual(af.kind_of("a.md"), "text")
        self.assertEqual(af.kind_of("a.bin"), "other")


class Check(unittest.TestCase):
    def setUp(self):
        self.d = os.path.realpath(tempfile.mkdtemp())

    def tearDown(self):
        shutil.rmtree(self.d)

    def test_blocked_and_kinds(self):
        ok = touch(os.path.join(self.d, "out/report.pdf"))
        self.assertEqual(af.check(ok)[0], ok)
        for p in ("access" + "_admin/x.pdf", ".claude-2/x.pdf", "secrets/a.pdf", "api-token.pdf", "x.p8"):
            self.assertIsNone(af.check(touch(os.path.join(self.d, p))), p)
        self.assertTrue(af.blocked(os.path.join(af.HOME, ".ssh", "a.pdf")))
        md = touch(os.path.join(self.d, "notes.md"), b"# hi")
        self.assertIsNone(af.check(md))
        self.assertEqual(af.check(md, shared=True)[0], md)
        self.assertIsNone(af.check(touch(os.path.join(self.d, "empty.pdf"), b"")))
        self.assertIsNone(af.check("relative.pdf"))

    def test_blocked_any_case_and_secret_names(self):   # review: APFS ignores case; common key file names
        for p in (".Config/gh/hosts.yml", ".SSH/id", ".DOCKER/config.json", "library/keychains/x.pdf"):
            self.assertTrue(af.blocked(os.path.join(af.HOME, p)), p)
        for n in ("api_key.txt", "openai_api_key.json", "server.key", "keys.json", "service-account.json",
                  "gcp-key.json", "prod.env", "my.kdbx", "session_cookies.json"):
            self.assertTrue(af.blocked(os.path.join(self.d, n)), n)
        for n in ("key-findings.pdf", "Keynote export.pdf", "auth-flow.png", "tokenizer-report.pdf", "Q3 summary.xlsx"):
            self.assertFalse(af.blocked(os.path.join(self.d, n)), n)

    def test_since(self):
        old = touch(os.path.join(self.d, "old.pdf"), age=7200)
        new = touch(os.path.join(self.d, "new.pdf"))
        since = time.time() - 600
        if getattr(os.stat(old), "st_birthtime", 0) >= since - 60:   # birth time is now on this filesystem: mtime only
            self.skipTest("birth time can't be set back here")
        self.assertIsNone(af.check(old, since))
        self.assertIsNotNone(af.check(new, since))

    def test_symlink_out_is_resolved(self):
        secret = touch(os.path.join(self.d, "access" + "_admin", "k.pdf"))
        link = os.path.join(self.d, "out", "looks-fine.pdf")
        os.makedirs(os.path.dirname(link))
        os.symlink(secret, link)
        self.assertIsNone(af.check(link))


class Scans(unittest.TestCase):
    def setUp(self):
        self.d = os.path.realpath(tempfile.mkdtemp())

    def tearDown(self):
        shutil.rmtree(self.d)

    def test_transcript_incremental(self):
        tr = os.path.join(self.d, "t.jsonl")
        with open(tr, "w") as f:
            f.write(json.dumps({"tool": "Write", "file_path": "/x/a.pdf"}) + "\n")
        s = af.TranscriptScan()
        self.assertEqual(s.feed(tr, self.d), ["/x/a.pdf"])
        with open(tr, "a") as f:
            f.write(json.dumps({"text": "made b.xlsx"}) + "\n" + '{"half": "/x/c.pdf')   # the last line is not done yet
        self.assertEqual(s.feed(tr, self.d), ["/x/a.pdf", os.path.join(self.d, "b.xlsx")])
        with open(tr, "a") as f:
            f.write('"}\n')
        self.assertIn("/x/c.pdf", s.feed(tr, self.d))

    def test_folder_scan(self):
        touch(os.path.join(self.d, "reports/q3.pdf"))
        touch(os.path.join(self.d, "node_modules/pkg/doc.pdf"))
        touch(os.path.join(self.d, ".hidden/a.pdf"))
        touch(os.path.join(self.d, "src/main.py"), b"print(1)")
        got = [os.path.basename(p) for p, _ in af.folder_scan(self.d, time.time() - 600)]
        self.assertEqual(got, ["q3.pdf"])
        self.assertEqual(af.folder_scan(af.HOME, 0), [])   # a session in ~ never scans the whole home folder


class IndexAndChunks(unittest.TestCase):
    def setUp(self):
        self.d = os.path.realpath(tempfile.mkdtemp())
        self.outbox = os.path.join(self.d, "shared.jsonl")
        self.idx = af.Index(self.outbox, ttl=0)

    def tearDown(self):
        shutil.rmtree(self.d)

    def spec(self, **kw):
        s = {"sid": "s1", "name": "Tax summary", "transcript": None, "launched": time.time() - 600,
             "root": self.d, "cwd": self.d}
        s.update(kw)
        return s

    def test_sources_ranked_and_resolve(self):
        pdf = touch(os.path.join(self.d, "out/summary.pdf"))
        tr = os.path.join(self.d, "t.jsonl")
        with open(tr, "w") as f:
            f.write(json.dumps({"text": "saved %s" % pdf}) + "\n")
        rows = self.idx.for_session(self.spec(transcript=tr))
        self.assertEqual([(r["name"], r["source"]) for r in rows], [("summary.pdf", "agent")])   # agent beats folder
        share = af.write_share(self.outbox, pdf, sid="s1", note="Q3 numbers")
        rows = self.idx.for_session(self.spec(transcript=tr), [share])
        self.assertEqual((rows[0]["source"], rows[0]["note"]), ("shared", "Q3 numbers"))
        real, st, sid = self.idx.resolve(rows[0]["id"])
        self.assertEqual((real, sid), (pdf, "s1"))
        self.assertIsNone(self.idx.resolve("0" * 20))   # never listed: never served
        self.assertIsNone(self.idx.resolve(rows[0]["id"], now=time.time() + af.KNOWN_TTL + 1))   # listed too long ago
        os.remove(pdf)
        self.assertIsNone(self.idx.resolve(rows[0]["id"]))   # gone since

    def test_chunks_round_trip(self):
        data = os.urandom(1000)
        p = touch(os.path.join(self.d, "chart.png"), data)
        st = os.stat(p)
        got, off = b"", 0
        while True:
            c = af.read_chunk(p, st, off, 300)
            got += base64.b64decode(c["data"])
            off += c["length"]
            if c["done"]:
                break
        self.assertEqual(got, data)
        self.assertEqual(c["size"], 1000)
        with self.assertRaises(ValueError):
            af.read_chunk(p, st, 2000, 10)

    def test_committed_pictures_and_pasted_images_are_not_artifacts(self):
        icon = touch(os.path.join(self.d, "Assets/icon.png"), b"png")
        shot = touch(os.path.join(self.d, "out/run.png"), b"png")
        pdf = touch(os.path.join(self.d, "docs/committed.pdf"))
        pasted = os.path.join(af.INPUT_DIRS[0], "pastes", "x.png")
        tr = os.path.join(self.d, "t.jsonl")
        with open(tr, "w") as f:
            f.write(json.dumps({"text": "edited %s and %s and %s, looked at %s" % (icon, shot, pdf, pasted)}) + "\n")
        idx = af.Index(self.outbox, ttl=0, tracked=lambda ps: {p for p in ps if "/Assets/" in p or "/docs/" in p})
        names = {r["name"]: r["source"] for r in idx.for_session(self.spec(transcript=tr))}
        self.assertNotIn("icon.png", names)          # a committed picture: an app asset
        self.assertEqual(names.get("run.png"), "agent")
        self.assertEqual(names.get("committed.pdf"), "agent")   # committed documents stay
        self.assertNotIn("x.png", names)

    def test_folder_scan_drops_tracked_and_stays_shallow_outside_git(self):
        touch(os.path.join(self.d, "a/b/c/deep.pdf"))
        touch(os.path.join(self.d, "top.pdf"))
        touch(os.path.join(self.d, "tracked.pdf"))
        idx = af.Index(self.outbox, ttl=0, tracked=lambda ps: {p for p in ps if p.endswith("tracked.pdf")})
        self.assertEqual(sorted(r["name"] for r in idx.for_session(self.spec())), ["top.pdf"])   # not a repo: 2 levels
        self.assertEqual(sorted(r["name"] for r in idx.for_session(self.spec(git=True))), ["deep.pdf", "top.pdf"])

    def test_merge_dedupes_across_sessions(self):
        a = {"id": "x", "source": "folder", "modified": 1, "sid": "s1"}
        b = {"id": "x", "source": "agent", "modified": 1, "sid": "s2"}
        c = {"id": "y", "source": "folder", "modified": 5, "sid": "s1"}
        self.assertEqual([(e["id"], e["sid"]) for e in af.merge([[a, c], [b]])], [("y", "s1"), ("x", "s2")])


class Outbox(unittest.TestCase):
    def setUp(self):
        self.d = os.path.realpath(tempfile.mkdtemp())
        self.outbox = os.path.join(self.d, "shared.jsonl")

    def tearDown(self):
        shutil.rmtree(self.d)

    def test_write_and_owner(self):
        p = touch(os.path.join(self.d, "app/out/deck.pptx"))
        e = af.write_share(self.outbox, p, cwd=os.path.join(self.d, "app"), note="for Monday")
        self.assertEqual(af.read_outbox(self.outbox)[0]["note"], "for Monday")
        specs = [{"sid": "a", "root": os.path.join(self.d, "app"), "launched": 1},
                 {"sid": "b", "root": os.path.join(self.d, "app"), "launched": 2},
                 {"sid": "c", "root": os.path.join(self.d, "other"), "launched": 3}]
        self.assertEqual(af.share_owner(e, specs), "b")   # the newest session in that folder
        self.assertEqual(af.share_owner(dict(e, sid="a"), specs), "a")   # ROOF_SESSION wins
        self.assertIsNone(af.share_owner(dict(e, cwd="/elsewhere", path="/elsewhere/x.pdf"), specs))

    def test_refusals(self):
        with self.assertRaises(ValueError):
            af.write_share(self.outbox, os.path.join(self.d, "missing.pdf"))
        with self.assertRaises(ValueError):
            af.write_share(self.outbox, touch(os.path.join(self.d, "access" + "_admin/k.pdf")))
        with self.assertRaises(ValueError):
            af.write_share(self.outbox, touch(os.path.join(self.d, "a.py"), b"x"))
        self.assertFalse(os.path.exists(self.outbox))

    def test_cli(self):
        p = touch(os.path.join(self.d, "r.pdf"))
        env = dict(os.environ, ROOF_OUTBOX=self.outbox, ROOF_SESSION="s9")
        out = subprocess.run([sys.executable, os.path.join(os.path.dirname(HERE), "roof-share"), p, "--note", "hi"],
                             capture_output=True, text=True, env=env)
        self.assertEqual(out.returncode, 0, out.stderr)
        e = af.read_outbox(self.outbox)[0]
        self.assertEqual((e["sid"], e["note"], e["path"]), ("s9", "hi", p))


class BridgeFiles(unittest.TestCase):
    """The helper's glue: routes' functions, the relay cap and the alert for a shared file."""

    def setUp(self):
        self.d = os.path.realpath(tempfile.mkdtemp())
        self.saved = {k: getattr(rb, k) for k in ("OUTBOX", "FILES", "board", "find_transcript", "_live_info",
                                                  "_saved_for", "session_repo", "DEVICES", "apns_config", "_spec_cache",
                                                  "relay_push_up", "keys")}
        rb.OUTBOX = os.path.join(self.d, "shared.jsonl")
        rb.FILES = af.Index(rb.OUTBOX, ttl=0)
        rb._spec_cache = {}
        rb._all_files.update(at=0.0, out=None, busy=False)
        rb.DEVICES = os.path.join(self.d, "devices.json")
        self.repo = os.path.join(self.d, "repo")
        os.makedirs(self.repo)
        now = time.time()
        rb.board = lambda: [{"id": "s1", "name": "Tax summary", "live": True, "lastActive": now, "cwd": self.repo},
                            {"id": "s2", "name": "Old one", "live": False, "lastActive": now - 10 * 86400}]
        rb.find_transcript = lambda sid: ("claude", None, now - 600)
        rb._live_info = lambda sid: {"id": sid, "cwd": self.repo}
        rb._saved_for = lambda sid, saved=None: None
        rb.session_repo = lambda sid: self.repo

    def tearDown(self):
        for k, v in self.saved.items():
            setattr(rb, k, v)
        shutil.rmtree(self.d)

    def test_lists_and_chunks(self):
        pdf = touch(os.path.join(self.repo, "out/summary.pdf"), b"x" * 5000)
        loose = touch(os.path.join(self.d, "elsewhere/note.md"), b"# from a shell")
        af.write_share(rb.OUTBOX, loose, cwd=os.path.dirname(loose))
        got = rb.all_files()
        self.assertEqual(got["sessions"], 1)   # s2 is 10 days old: not looked at
        names = {f["name"]: f for f in got["files"]}
        self.assertEqual(names["summary.pdf"]["sessionName"], "Tax summary")
        self.assertIsNone(names["note.md"]["sid"])
        self.assertEqual(rb.session_files("s1")["files"][0]["path"], pdf.replace(af.HOME, "~", 1))
        fid = names["summary.pdf"]["id"]
        c = rb.file_chunk(fid, 0, 4096)
        self.assertEqual((c["length"], c["done"]), (4096, False))
        with self.assertRaises(KeyError):
            rb.file_chunk("f" * 20, 0, 10)
        big = af.RELAY_FILE_MAX
        af.RELAY_FILE_MAX = 100
        try:
            with self.assertRaises(rb.artifacts_too_big):
                rb.file_chunk(fid, 0, 10, relayed=True)
            self.assertEqual(rb.file_chunk(fid, 0, 10, relayed=False)["length"], 10)   # direct: no cap
        finally:
            af.RELAY_FILE_MAX = big

    def test_share_alert(self):
        rb.apns_config = lambda: ({"APNS_KEY_ID": "K", "APNS_TEAM_ID": "T", "APNS_KEY_PATH": "/x",
                                   "APNS_TOPIC": "io.example.app"}, None)
        on, off = "ab" * 32, "cd" * 32
        rb.add_device({"token": on, "env": "sandbox"})
        rb.add_device({"token": off, "env": "sandbox", "kinds": {"file": False}})
        st = {}
        rb.watch_once(st, now=100)   # seeds (no alerts for old shares)
        pdf = touch(os.path.join(self.repo, "deck.pdf"))
        af.write_share(rb.OUTBOX, pdf, cwd=self.repo, note="for Monday")
        _, jobs = rb.watch_once(st, now=102)
        files = [j for j in jobs if j[7] == "file"]
        self.assertEqual([j[0] for j in files], [on])
        payload = files[0][3]
        self.assertEqual((payload["sid"], payload["file"], payload["aps"]["category"]),
                         ("s1", af.file_id(pdf), "FILE"))
        self.assertEqual(payload["aps"]["alert"]["body"], "for Monday")
        self.assertEqual(rb.watch_once(st, now=104)[1], [])   # once only

    def test_share_alert_through_relay(self):
        class K:
            def seal_push(self, dev, pt):
                K.pt = pt
                return "SEALED"
        rb.apns_config = lambda: (None, "no key")
        rb.relay_push_up = lambda: True
        rb.keys = lambda: K()
        rb.add_device({"token": "ab" * 32, "env": "production"}, paired="dev1")
        st = {}
        rb.watch_once(st, now=100)
        pdf = touch(os.path.join(self.repo, "deck.pdf"))
        af.write_share(rb.OUTBOX, pdf, sid="s1")
        _, jobs = rb.watch_once(st, now=102)
        self.assertEqual([(j[2], j[3], j[4]) for j in jobs], [("file", "FILE", "SEALED")])
        self.assertEqual((K.pt["kind"], K.pt["file"], K.pt["sid"], K.pt["title"]), ("file", af.file_id(pdf), "s1", "\U0001F4C4 deck.pdf"))

    def test_share_while_helper_down_and_failed_board_read(self):
        rb.apns_config = lambda: ({"APNS_KEY_ID": "K", "APNS_TEAM_ID": "T", "APNS_KEY_PATH": "/x",
                                   "APNS_TOPIC": "io.example.app"}, None)
        rb.add_device({"token": "ab" * 32, "env": "sandbox"})
        st = {}
        rb.watch_once(st)                    # seeds, writes the count to disk
        af.write_share(rb.OUTBOX, touch(os.path.join(self.repo, "a.pdf")), sid="s1")
        st2 = {}                             # a restarted helper: the count on disk says one share is new
        self.assertEqual([j[7] for j in rb.watch_once(st2)[1]], ["file"])
        af.write_share(rb.OUTBOX, touch(os.path.join(self.repo, "b.pdf")), sid="s1")
        boom = {"n": 0}

        def bad():
            boom["n"] += 1
            raise rb.RoofdError("roofd down")
        with self.assertRaises(rb.RoofdError):
            rb.share_events(st2, specs_fn=bad)
        self.assertEqual(len(rb.share_events(st2)), 1)   # not lost: alerted on the next beat

    def test_a_new_share_shows_before_the_rescan(self):
        rb.all_files()                       # the scan the next calls are served from
        pdf = touch(os.path.join(self.repo, "fresh.pdf"))
        rb._all_files["at"] = time.time() - 1   # still fresh: no rescan
        af.write_share(rb.OUTBOX, pdf, sid="s1", note="now")
        got = {f["name"]: f for f in rb.all_files()["files"]}
        self.assertEqual((got["fresh.pdf"]["source"], got["fresh.pdf"]["sid"], got["fresh.pdf"]["sessionName"]),
                         ("shared", "s1", "Tax summary"))
        self.assertIsNotNone(rb.file_chunk(got["fresh.pdf"]["id"], 0, 10))   # and it can be fetched

    def test_one_first_scan_for_many_callers(self):
        import threading
        calls = []
        saved = rb._scan_all_files

        def slow():
            calls.append(1)
            time.sleep(0.3)
            return {"files": [], "sessions": 0}
        rb._scan_all_files = slow
        try:
            ts = [threading.Thread(target=rb.all_files) for _ in range(4)] + [threading.Thread(target=rb._start_files_scan)]
            for t in ts:
                t.start()
            for t in ts:
                t.join()
        finally:
            rb._scan_all_files = saved
        self.assertEqual(len(calls), 1)

    def test_relay_without_file_kind_falls_back(self):
        sent = []

        class R:
            def push(self, tok, env, kind, sealed, category):
                sent.append(kind)
                return (0, "bad_kind") if kind == "file" else (200, "")
        saved = rb.RELAY
        rb.RELAY = R()
        try:
            rb._deliver_relay([("ab" * 32, "sandbox", "file", "FILE", "SEALED", "s1")])
        finally:
            rb.RELAY = saved
        self.assertEqual(sent, ["file", "finished"])


if __name__ == "__main__":
    unittest.main()
