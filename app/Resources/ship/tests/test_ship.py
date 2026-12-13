"""roof ship, offline (LAB-3019): a gitops-argo target against a local bare repo, a fake `gh` and fake ship/rollback/health
commands. Covers package build (hash, gates, version auto), automatic target selection, deploy (PR, ship, health),
the ship lock, rollback, roll forward with --to, and a redeploy of an unchanged package. LAB-3082: an http-upload target
against an in-memory workspace server (http.server in a thread) that verifies the content hash as the real one does.

    python3 app/Resources/ship/tests/test_ship.py
"""
import base64
import importlib.util
import json
import os
import re
import threading
import shutil
import subprocess
import sys
import tempfile
import textwrap
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HERE = Path(__file__).resolve().parent
SHIP = HERE.parent / "ship.py"
REPO = HERE.parents[3]
EXAMPLE = REPO / "examples" / "proposal-desk"

FAKE_GH = textwrap.dedent("""\
    #!/usr/bin/env bash
    # fake gh: pr create prints a URL; pr merge does nothing (the fake ship command reads the branch)
    case "$1 $2" in
      "pr create") n=$(( $(cat "$SHIP_TEST_STATE/prs" 2>/dev/null || echo 0) + 1 )); echo $n > "$SHIP_TEST_STATE/prs"; echo "https://example.invalid/app/pull/$n" ;;
      "pr merge") exit 0 ;;
      *) echo "fake gh: $*" >&2; exit 1 ;;
    esac
    """)

SHIP_SH = textwrap.dedent("""\
    #!/usr/bin/env bash
    set -euo pipefail
    git fetch -q origin
    br=$(git for-each-ref --sort=-committerdate --format='%(refname)' refs/remotes/origin/oneroof-ship | head -1)
    rev=$(git rev-parse "$br")
    git push -q origin "$br:refs/heads/main"          # the merge (pr.merge: ship-command)
    git show "$br:pkg/package.json" > "$SHIP_TEST_STATE/rev-$rev.json"
    cp "$SHIP_TEST_STATE/rev-$rev.json" "$SHIP_TEST_STATE/deployed.json"
    echo "$rev" > "$SHIP_TEST_STATE/deployed.rev"
    echo "lock holder: $(cat "$SHIP_TEST_LOCK")"
    echo "{\\"revision\\": \\"$rev\\"}"
    """)

ROLLBACK_SH = textwrap.dedent("""\
    #!/usr/bin/env bash
    set -euo pipefail
    cp "$SHIP_TEST_STATE/rev-$1.json" "$SHIP_TEST_STATE/deployed.json"; echo "$1" > "$SHIP_TEST_STATE/deployed.rev"
    echo "{\\"revision\\": \\"$1\\"}"
    """)

HEALTH_SH = textwrap.dedent("""\
    #!/usr/bin/env bash
    python3 - <<'EOF'
    import json, os
    s = os.environ["SHIP_TEST_STATE"]
    try:
        d = json.load(open(f"{s}/deployed.json")); rev = open(f"{s}/deployed.rev").read().strip()
    except OSError:
        print(json.dumps({"healthy": True, "revision": None, "package": {}, "detail": "nothing deployed"})); raise SystemExit
    print(json.dumps({"healthy": True, "revision": rev, "package": {"version": d["version"], "hash": d["hash"]},
                      "playbooks": d["playbooks"], "detail": "fake"}))
    EOF
    """)


class ShipTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="roof-ship-test-"))
        self.state = self.tmp / "state"; self.state.mkdir()
        self.lock = self.tmp / "ship.lock"
        bin_ = self.tmp / "bin"; bin_.mkdir()
        (bin_ / "gh").write_text(FAKE_GH); (bin_ / "gh").chmod(0o755)
        # the app repo: a bare origin and a local clone holding the target's scripts
        origin = self.tmp / "origin.git"
        subprocess.run(["git", "init", "-q", "--bare", "-b", "main", str(origin)], check=True)
        self.local = self.tmp / "app"
        subprocess.run(["git", "clone", "-q", str(origin), str(self.local)], check=True, capture_output=True)
        (self.local / "deploy").mkdir()
        for n, body in (("ship.sh", SHIP_SH), ("rollback.sh", ROLLBACK_SH), ("health.sh", HEALTH_SH)):
            (self.local / "deploy" / n).write_text(body)
        g = ["git", "-C", str(self.local), "-c", "user.name=t", "-c", "user.email=t@example.invalid"]
        subprocess.run(g + ["add", "-A"], check=True)
        subprocess.run(g + ["commit", "-q", "-m", "scripts"], check=True)
        subprocess.run(g + ["push", "-q", "origin", "HEAD:main"], check=True, capture_output=True)
        self.project = self.tmp / "proposal-desk"
        shutil.copytree(EXAMPLE, self.project)
        for f in (self.project / "ship/package/playbooks").glob("*.yaml"):    # start from 1.0.0 only
            if not f.name.endswith("@1.0.0.yaml"):
                f.unlink()
        spec = self.project / "ship/package.yaml"                         # the tests exercise version: auto
        spec.write_text(json.dumps({**json.loads(spec.read_text()), "version": "auto"}))
        self.target = self.tmp / "target.yaml"
        self.target.write_text(json.dumps({
            "id": "test-dev", "kind": "gitops-argo", "title": "Test (dev)", "serves": ["proposal-desk"],
            "engine": {"name": "engine", "pin": ">=1.0.0"}, "package": {"path": "pkg"},
            "repo": {"github": "example/app", "base": "main", "local": str(self.local), "worktree": str(self.tmp / "wt")},
            "pr": {"merge": "ship-command"}, "lock": {"file": str(self.lock), "wait_seconds": 5},
            "commands": {"ship": "bash deploy/ship.sh {pr} {what}", "rollback": "bash deploy/rollback.sh {revision} {what}",
                         "health": "bash deploy/health.sh"},
            "health_tries": 1}))
        self.env = dict(os.environ, ONEROOF_SHIP_HOME=str(self.tmp / "home"), SHIP_TEST_STATE=str(self.state),
                        SHIP_TEST_LOCK=str(self.lock), PATH=f"{bin_}:{os.environ['PATH']}",
                        ONEROOF_HARNESS_BIN="/nonexistent", GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@example.invalid",
                        GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@example.invalid")

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def roof(self, *args, ok=True):
        r = subprocess.run([sys.executable, str(SHIP), *args], capture_output=True, text=True, env=self.env)
        if ok:
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        return r

    def bump(self, version="1.1.0"):
        src = self.project / "ship/package/playbooks/services-sales-proposal@1.0.0.yaml"
        text = src.read_text().replace("version: 1.0.0", f"version: {version}", 1)
        (src.parent / f"services-sales-proposal@{version}.yaml").write_text(text + "# changed\n")

    def health(self):
        return json.loads((self.state / "deployed.json").read_text())

    def test_package_hash_gates_and_selection(self):
        self.roof("targets", "add", str(self.target))
        out = self.tmp / "pkg"
        r = self.roof("package", "proposal-desk" if False else str(self.project), "--out", str(out), "--json")
        doc = json.loads(r.stdout)["package"]
        self.assertEqual(doc["version"], "1.0.0")
        self.assertEqual(doc["target"], "test-dev")                      # picked by itself: the only one serving it
        self.assertEqual(doc["engine"]["pin"], ">=1.0.0")
        self.assertEqual(doc["gates"]["exam"]["status"], "skipped")      # no harness build: skipped, reason recorded
        self.assertIn("reason", doc["gates"]["exam"])
        self.assertEqual(doc["gates"]["package-data"]["status"], "passed")
        self.assertTrue(doc["hash"].startswith("sha256:"))
        self.assertEqual(doc["contracts"], [{"id": "commercial-proposal", "version": "1.0.0"}])
        self.assertTrue((out / "templates" / "brightline-brand@1.0.0" / "template.html").is_file())
        self.bump()
        doc2 = json.loads(self.roof("package", str(self.project), "--out", str(out), "--json").stdout)["package"]
        self.assertEqual(doc2["version"], "1.1.0")                       # version auto = the highest playbook
        self.assertNotEqual(doc2["hash"], doc["hash"])
        listing = json.loads(self.roof("targets", "--json").stdout)
        self.assertEqual(listing["targets"][0]["id"], "test-dev")

    def test_router_json_and_evidence(self):
        # LAB-3044: the router is Train's router.json (summarised in the manifest); evidence files go to evidence/
        self.roof("targets", "add", str(self.target))
        reg = self.project / "train" / "registry"
        reg.mkdir(parents=True, exist_ok=True)
        (reg / "router.json").write_text(json.dumps({"format": "oneroof-router/0", "trainedAt": "2026-12-11T00:00:00Z",
                                                    "steps": [{"step": "plan", "candidates": []}]}))
        (reg / "router-exam.json").write_text("[]")
        (self.project / "ship" / "evidence").mkdir(parents=True, exist_ok=True)
        (self.project / "ship" / "evidence" / "experiment.json").write_text('{"total_cells": 1}')
        (self.project / "ship" / "evidence" / "qa.json").unlink(missing_ok=True)
        out = self.tmp / "pkg-r"
        doc = json.loads(self.roof("package", str(self.project), "--out", str(out), "--json").stdout)["package"]
        self.assertEqual(doc["router_model"]["file"], "router/router.json")
        self.assertEqual(doc["router_model"]["format"], "oneroof-router/0")
        self.assertEqual(doc["router_model"]["steps"], ["plan"])
        self.assertEqual(doc["evidence"]["experiment"], "evidence/experiment.json")
        self.assertEqual(doc["evidence"]["router-exam"], "evidence/router-exam.json")
        self.assertIsNone(doc["evidence"]["qa"])                          # missing: listed, not invented
        self.assertTrue((out / "evidence" / "experiment.json").is_file())

    def test_secret_refused(self):
        self.roof("targets", "add", str(self.target))
        (self.project / "ship/package/templates/brightline-brand@1.0.0/leak.txt").write_text("key sk-" + "a" * 40)
        r = self.roof("deploy", str(self.project), ok=False)
        self.assertEqual(r.returncode, 1)
        self.assertIn("looks like it holds a secret", r.stdout)

    def test_deploy_rollback_forward(self):
        self.roof("targets", "add", str(self.target))
        self.roof("deploy", str(self.project), "--dry-run")
        self.assertFalse((self.state / "deployed.json").exists())        # dry run touches nothing
        r = self.roof("deploy", str(self.project))
        self.assertIn("2 pr       https://example.invalid/app/pull/1", r.stdout)
        self.assertIn(f"lock holder: ", r.stdout)
        self.assertFalse(self.lock.exists())                             # released
        self.assertEqual(self.health()["version"], "1.0.0")
        self.bump()
        self.roof("deploy", str(self.project))
        self.assertEqual(self.health()["version"], "1.1.0")
        hist = json.loads(self.roof("history", "--json").stdout)["test-dev"]
        self.assertEqual([h["package"]["version"] for h in hist], ["1.1.0", "1.0.0"])
        self.assertTrue(all(h["status"] == "healthy" for h in hist))
        self.roof("rollback")
        self.assertEqual(self.health()["version"], "1.0.0")
        self.roof("rollback", "--to", hist[0]["id"])                     # forward again
        self.assertEqual(self.health()["version"], "1.1.0")
        r = self.roof("deploy", str(self.project))                       # unchanged and running: nothing to do
        self.assertIn("already running 1.1.0", r.stdout)
        self.roof("rollback")
        r = self.roof("deploy", str(self.project))                       # unchanged, in main, not running: ship main
        self.assertIn("already in main; shipping main as it is", r.stdout)
        self.assertEqual(self.health()["version"], "1.1.0")

    def test_lock_waits_for_a_live_holder_and_takes_a_stale_one(self):
        self.roof("targets", "add", str(self.target))
        self.lock.write_text(f"{os.getpid()}\n")                         # a live holder: we time out
        r = self.roof("deploy", str(self.project), ok=False)
        self.assertEqual(r.returncode, 2)
        self.assertIn("is held by pid", r.stderr)
        self.lock.write_text("999999\n")                                 # a dead holder: taken over
        self.roof("deploy", str(self.project))
        self.assertEqual(self.health()["version"], "1.0.0")


_spec = importlib.util.spec_from_file_location("ship_under_test", SHIP)
ship = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(ship)

TOKEN = "tok-" + "Zq9" * 12     # what the fake server accepts


class FakeWorkspaceServer:
    """The workspace server's HTTP contract, in memory. Every package upload is a new revision and becomes active."""

    def __init__(self):
        self.workspaces: dict[str, dict] = {}
        self.calls: list[tuple[str, str]] = []
        self.fail_next: list[int] = []          # statuses to answer before handling the next requests
        srv = self

        class H(BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def send(self, code, doc):
                b = json.dumps(doc).encode()
                self.send_response(code)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(b)))
                self.end_headers()
                self.wfile.write(b)

            def handle_any(self, method):
                n = int(self.headers.get("Content-Length") or 0)
                body = json.loads(self.rfile.read(n)) if n else None
                path = self.path.split("/api/v1", 1)[1]
                srv.calls.append((method, path))
                if self.headers.get("Authorization") != f"Bearer {TOKEN}":
                    return self.send(401, {"error": "bad token"})
                if srv.fail_next:
                    return self.send(srv.fail_next.pop(0), {"error": "try again"})
                return self.send(*srv.route(method, path, body))

            def do_GET(self):
                self.handle_any("GET")

            def do_POST(self):
                self.handle_any("POST")

            def do_PUT(self):
                self.handle_any("PUT")

        self.httpd = ThreadingHTTPServer(("127.0.0.1", 0), H)
        self.base = f"http://127.0.0.1:{self.httpd.server_address[1]}/api/v1"
        threading.Thread(target=self.httpd.serve_forever, daemon=True).start()

    def stop(self):
        self.httpd.shutdown()
        self.httpd.server_close()

    @staticmethod
    def current(w):
        act = next((v for v in w["versions"] if v["active"]), None)
        return act and {"revision": act["revision"], "package": act["package"]}

    def route(self, method, path, body):
        if path == "/workspaces" and method == "GET":
            return 200, {"workspaces": [{"name": n, "created_at": w["created_at"], "current": self.current(w),
                                         "versions": len(w["versions"])} for n, w in sorted(self.workspaces.items())]}
        if path == "/workspaces" and method == "POST":
            name = body.get("name", "")
            if not re.match(r"^[a-z0-9][a-z0-9-]{1,38}$", name):
                return 400, {"error": "bad name"}
            if name in self.workspaces:
                return 409, {"error": "exists"}
            self.workspaces[name] = {"created_at": "2026-12-11T00:00:00Z", "versions": [], "docs": {}}
            return 201, {"name": name}
        m = re.match(r"^/workspaces/([^/]+)(/package|/activate|/health)?$", path)
        if not m or m.group(1) not in self.workspaces:
            return 404, {"error": "no such workspace"}
        name, sub = m.group(1), m.group(2)
        w = self.workspaces[name]
        if sub is None and method == "GET":
            return 200, {"name": name, "current": self.current(w), "versions": [
                {k: v[k] for k in ("revision", "package", "uploaded_at", "active")} for v in w["versions"]]}
        if sub == "/package" and method == "PUT":
            with tempfile.TemporaryDirectory() as tmp:
                for rel, b64 in body["files"].items():
                    f = Path(tmp) / rel
                    f.parent.mkdir(parents=True, exist_ok=True)
                    f.write_bytes(base64.b64decode(b64))
                h = ship.content_hash(Path(tmp))
            if h != body["package"].get("hash"):
                return 422, {"error": f"hash mismatch: {h}"}
            rev = f"rev{len(w['versions']) + 1}"
            for v in w["versions"]:
                v["active"] = False
            pkg = {k: body["package"].get(k) for k in ("id", "version", "hash")}
            w["versions"].append({"revision": rev, "package": pkg, "uploaded_at": "now", "active": True,
                                  "playbooks": body["package"].get("playbooks", [])})
            return 200, {"revision": rev, "package": pkg, "active": True}
        if sub == "/activate" and method == "POST":
            v = next((v for v in w["versions"] if v["revision"] == body.get("revision")), None)
            if not v:
                return 404, {"error": "no such revision"}
            for x in w["versions"]:
                x["active"] = x is v
            return 200, {"revision": v["revision"], "package": v["package"]}
        if sub == "/health" and method == "GET":
            act = next((v for v in w["versions"] if v["active"]), None)
            if not act:
                return 200, {"healthy": False, "revision": None, "package": {}, "playbooks": [], "detail": "empty"}
            return 200, {"healthy": True, "revision": act["revision"], "package": act["package"],
                         "playbooks": act["playbooks"], "detail": "fake workspace server"}
        return 405, {"error": "no"}


class HttpUploadTest(ShipTest):
    """LAB-3082 · kind http-upload."""

    def setUp(self):
        super().setUp()
        self.server = FakeWorkspaceServer()
        self.token_file = self.tmp / "lab.token"
        self.token_file.write_text(TOKEN + "\n")
        self.token_file.chmod(0o600)
        self.target = self.tmp / "http-target.yaml"
        self.target.write_text(json.dumps({
            "id": "my-workspace-server", "kind": "http-upload", "title": "Workspace server · my workspace",
            "serves": ["proposal-desk"], "engine": {"name": "engine", "pin": ">=0.8.0"},
            "api": {"base": self.server.base, "token_file": str(self.token_file)},
            "workspace": "my-redo", "health_poll_seconds": 0.2, "health_wait_seconds": 2}))

    def tearDown(self):
        self.server.stop()
        super().tearDown()

    def running(self, ws="my-redo"):
        return self.server.current(self.server.workspaces[ws])

    # the gitops-argo tests are not re-run here
    test_package_hash_gates_and_selection = test_router_json_and_evidence = None
    test_deploy_rollback_forward = test_lock_waits_for_a_live_holder_and_takes_a_stale_one = None

    def test_http_deploy_redeploy_rollback_and_workspaces(self):
        self.roof("targets", "add", str(self.target))
        self.roof("deploy", str(self.project), "--dry-run")
        self.assertEqual(self.server.workspaces, {})                       # dry run touches nothing
        r = self.roof("deploy", str(self.project))
        self.assertIn("2 create   workspace my-redo", r.stdout)
        self.assertEqual(self.running()["package"]["version"], "1.0.0")
        self.bump()
        self.roof("deploy", str(self.project))
        self.assertEqual(self.running()["package"]["version"], "1.1.0")
        puts = sum(1 for c in self.server.calls if c[0] == "PUT")
        r = self.roof("deploy", str(self.project))                         # same hash running: nothing to do
        self.assertIn("already running 1.1.0", r.stdout)
        self.assertEqual(sum(1 for c in self.server.calls if c[0] == "PUT"), puts)
        hist = json.loads(self.roof("history", "--json").stdout)["my-workspace-server"]
        self.assertEqual([(h["package"]["version"], h["workspace"], h["status"]) for h in hist],
                         [("1.1.0", "my-redo", "healthy"), ("1.0.0", "my-redo", "healthy")])
        self.assertEqual(hist[0]["revision"], "rev2")
        self.roof("rollback")
        self.assertEqual(self.running()["revision"], "rev1")                # activated the earlier revision
        self.assertEqual(self.running()["package"]["version"], "1.0.0")
        self.roof("rollback", "--to", hist[0]["id"])                         # forward again
        self.assertEqual(self.running()["revision"], "rev2")
        # another workspace: its own history; rollback there has nothing earlier
        self.roof("deploy", str(self.project), "--workspace", "other-ws")
        self.assertEqual(self.running("other-ws")["revision"], "rev1")
        r = self.roof("rollback", "--workspace", "other-ws", ok=False)
        self.assertEqual(r.returncode, 2)
        self.assertIn("no earlier healthy rollout", r.stderr)
        st = json.loads(self.roof("status", "--json").stdout)["my-workspace-server"]
        self.assertTrue(st["healthy"])
        self.assertEqual(st["workspace"], "my-redo")
        ws = json.loads(self.roof("workspaces", "--json").stdout)
        self.assertEqual([w["name"] for w in ws["workspaces"]], ["my-redo", "other-ws"])
        self.roof("workspaces", "create", "third-ws")
        self.assertIn("third-ws", self.server.workspaces)
        r = self.roof("workspaces", "create", "third-ws", ok=False)
        self.assertIn("already exists", r.stderr)
        listing = json.loads(self.roof("targets", "--json").stdout)["targets"][0]
        self.assertEqual(listing["kind"], "http-upload")
        self.assertEqual(sorted(w["name"] for w in listing["workspaces"]), ["my-redo", "other-ws", "third-ws"])
        self.assertIsNone(listing["workspaces_error"])
        # the token is nowhere in One Roof's files
        for f in (self.tmp / "home").rglob("*"):
            if f.is_file():
                self.assertNotIn(TOKEN, f.read_text(errors="ignore"), f)

    def test_http_gate_failure_blocks(self):
        self.roof("targets", "add", str(self.target))
        (self.project / "ship/package/templates/brightline-brand@1.0.0/leak.txt").write_text("key sk-" + "a" * 40)
        r = self.roof("deploy", str(self.project), ok=False)
        self.assertEqual(r.returncode, 1)
        self.assertIn("a gate holds the deploy", r.stdout)
        self.assertEqual(self.server.calls, [])

    def test_http_wrong_token_is_a_clear_error_without_the_token(self):
        self.roof("targets", "add", str(self.target))
        bad = "wrong-" + "Kp7" * 10
        self.token_file.write_text(bad)
        r = self.roof("deploy", str(self.project), ok=False)
        self.assertEqual(r.returncode, 2)
        self.assertIn("refused the token (401", r.stderr)
        for out in (r.stdout, r.stderr):
            self.assertNotIn(bad, out)
            self.assertNotIn(TOKEN, out)
        listing = json.loads(self.roof("targets", "--json").stdout)["targets"][0]
        self.assertIn("refused the token", listing["workspaces_error"])
        for f in (self.tmp / "home").rglob("*"):
            if f.is_file():
                self.assertNotIn(bad, f.read_text(errors="ignore"), f)

    def test_http_retries_a_5xx(self):
        self.roof("targets", "add", str(self.target))
        self.server.fail_next = [503, 502]
        self.roof("deploy", str(self.project))
        self.assertEqual(self.running()["package"]["version"], "1.0.0")

    def test_http_target_config_checks(self):
        cfg = json.loads(self.target.read_text())
        bad = self.tmp / "bad.yaml"
        bad.write_text(json.dumps({**cfg, "api": {"token_file": str(self.tmp / "missing.token")}}))
        r = self.roof("targets", "add", str(bad), ok=False)
        self.assertIn("missing api.base", r.stderr)
        self.assertIn("is not a file", r.stderr)
        self.token_file.chmod(0o644)
        r = self.roof("targets", "add", str(self.target))
        self.assertIn("readable by others", r.stderr)
        no_ws = self.tmp / "no-ws.yaml"
        no_ws.write_text(json.dumps({**cfg, "id": "no-ws", "workspace": None}))
        self.roof("targets", "add", str(no_ws))
        r = self.roof("deploy", str(self.project), "--target", "no-ws", ok=False)
        self.assertIn("name the workspace", r.stderr)


class FakeAtlas(FakeWorkspaceServer):
    """LAB-3096 · Atlas's /atlas routes on top of the workspace server: workspaces → targets, templates, deploy, runs.
    Keyed by the token's owner like the real one; a second token (TOKEN2) is another person."""

    def __init__(self):
        super().__init__()
        self.spaces: dict[str, dict[str, dict]] = {"me": {}, "other": {}}     # owner → name → {title, targets{}}
        self.templates: dict[str, dict] = {}
        self.runs: dict[str, dict] = {}

    def route(self, method, path, body, owner="me"):
        if not path.startswith(("/atlas", "/runs")):
            return super().route(method, path, body)
        mine = self.spaces[owner]
        if path == "/atlas/workspaces" and method == "GET":
            return 200, {"admin": owner == "me", "unfiled": [], "workspaces": [
                {"name": n, "title": w["title"], "targets": [dict(t, name=tn) for tn, t in sorted(w["targets"].items())]}
                for n, w in sorted(mine.items())]}
        if path == "/atlas/workspaces" and method == "POST":
            name = body.get("name") or re.sub(r"[^a-z0-9]+", "-", body["title"].lower()).strip("-")
            if name in mine:
                return 409, {"error": "exists"}
            mine[name] = {"title": body["title"], "targets": {}}
            return 201, {"name": name, "title": body["title"], "targets": []}
        if path == "/atlas/templates" and method == "GET":
            return 200, {"admin": owner == "me", "templates": [
                {"id": i, "title": t["title"], "versions": len(t["versions"]), "deployed_in": [],
                 "active": t["versions"] and {"revision": t["versions"][-1]["revision"], "package": t["versions"][-1]["package"]}}
                for i, t in sorted(self.templates.items())]}
        if path == "/atlas/templates" and method == "POST":
            if owner != "me":
                return 403, {"error": "admins only"}
            self.templates[body["id"]] = {"title": body["title"], "versions": []}
            return 201, {"id": body["id"]}
        m = re.match(r"^/atlas/templates/([^/]+)(/package)?$", path)
        if m:
            t = self.templates.get(m.group(1))
            if not t:
                return 404, {"error": "no such lab template"}
            if not m.group(2):
                return 200, {"id": m.group(1), "title": t["title"]}
            if owner != "me":
                return 403, {"error": "admins only"}
            pkg = {k: body["package"].get(k) for k in ("id", "version", "hash")}
            old = next((v for v in t["versions"] if v["package"]["hash"] == pkg["hash"]), None)
            if old:
                return 200, {"revision": old["revision"], "package": pkg, "reused": True, "counts": {"playbooks": 1}}
            v = {"revision": f"t-{len(t['versions']) + 1:012d}", "package": pkg, "files": body["files"], "doc": body["package"]}
            t["versions"].append(v)
            return 200, {"revision": v["revision"], "package": pkg, "reused": False, "counts": {"playbooks": 1}}
        m = re.match(r"^/atlas/workspaces/([^/]+)/targets(?:/([^/]+))?(/deploy|/health|/runs)?$", path)
        if m:
            sp = mine.get(m.group(1))
            if sp is None:
                return 404, {"error": "no such workspace (yours)"}
            tn, sub = m.group(2), m.group(3)
            if tn is None and method == "POST":
                sp["targets"][body["name"]] = {"title": body.get("title"), "current": None, "template": None}
                return 201, {"name": body["name"]}
            if sub == "/deploy":
                if tn not in sp["targets"]:
                    if not body.get("create"):
                        return 404, {"error": "no such target (yours)"}
                    sp["targets"][tn] = {"title": body.get("title") or tn, "current": None, "template": None}
                    created = True
                else:
                    created = False
                t = self.templates.get(body["template"])
                if not t or not t["versions"]:
                    return 404, {"error": "no such lab template"}
                v = t["versions"][-1]
                tg = sp["targets"][tn]
                tg["current"] = {"revision": f"v-{len(self.calls):012x}", "package": v["package"]}
                tg["template"] = {"id": body["template"], "title": t["title"], "revision": v["revision"]}
                return 200, {"revision": tg["current"]["revision"], "package": v["package"], "created": created,
                             "template": {"id": body["template"], "title": t["title"], "revision": v["revision"]}}
            tg = sp["targets"].get(tn)
            if tg is None:
                return 404, {"error": "no such target (yours)"}
            if method == "DELETE":
                del sp["targets"][tn]
                return 200, {"ok": True}
            if sub == "/health":
                cur = tg["current"]
                return 200, {"healthy": bool(cur), "revision": cur and cur["revision"], "package": cur and cur["package"],
                             "detail": "fake atlas", "target": tn}
            if sub == "/runs":
                rid = f"run-{len(self.runs) + 1}"
                self.runs[rid] = {"run_id": rid, "status": "succeeded", "cost_usd": 0.0123, "workspace": tn, "body": body}
                return 202, {"run_id": rid, "status": "queued", "workspace": tn}
        m = re.match(r"^/runs/([^/]+)$", path)
        if m and m.group(1) in self.runs:
            return 200, self.runs[m.group(1)]
        return 404, {"error": "not found"}


TOKEN2 = "tok-" + "Wm4" * 12        # the second person's token on the fake Atlas


class AtlasAdminTest(ShipTest):
    """LAB-3096 · roof ship atlas: workspaces → targets → deploy a lab template; isolation between two tokens."""

    def setUp(self):
        super().setUp()
        self.server = FakeAtlas()
        srv = self.server
        orig = srv.httpd.RequestHandlerClass.handle_any

        def handle_any(h, method):           # two tokens: TOKEN is "me", TOKEN2 is "other"
            n = int(h.headers.get("Content-Length") or 0)
            body = json.loads(h.rfile.read(n)) if n else None
            path = h.path.split("/api/v1", 1)[1]
            srv.calls.append((method, path))
            who = {f"Bearer {TOKEN}": "me", f"Bearer {TOKEN2}": "other"}.get(h.headers.get("Authorization"))
            if not who:
                return h.send(401, {"error": "bad token"})
            return h.send(*(srv.route(method, path, body, who) if path.startswith(("/atlas", "/runs")) else srv.route(method, path, body)))
        srv.httpd.RequestHandlerClass.handle_any = handle_any
        srv.httpd.RequestHandlerClass.do_DELETE = lambda h: h.handle_any("DELETE")
        self.token_file = self.tmp / "lab.token"
        self.token_file.write_text(TOKEN + "\n")
        self.token_file.chmod(0o600)
        self.target = self.tmp / "atlas-target.yaml"
        self.target.write_text(json.dumps({
            "id": "atlas-labs", "kind": "http-upload", "title": "Atlas · Labs", "serves": ["proposal-desk"],
            "engine": {"name": "engine", "pin": ">=0.8.0"},
            "api": {"base": self.server.base, "token_file": str(self.token_file)},
            "space": "labs", "health_poll_seconds": 0.2, "health_wait_seconds": 2}))

    def tearDown(self):
        self.server.stop()
        super().tearDown()

    test_package_hash_gates_and_selection = test_router_json_and_evidence = None
    test_deploy_rollback_forward = test_lock_waits_for_a_live_holder_and_takes_a_stale_one = None

    def test_atlas_workspace_targets_template_deploy_run_and_isolation(self):
        self.roof("targets", "add", str(self.target))
        r = self.roof("atlas")
        self.assertIn("no Atlas workspaces yet", r.stdout)
        self.roof("atlas", "create-workspace", "Labs")
        self.assertIn("labs", self.server.spaces["me"])
        r = self.roof("atlas", "create-workspace", "Labs", ok=False)
        self.assertIn("already have that workspace", r.stderr)
        # admin: the project's package becomes the Sales proposals template
        r = self.roof("atlas", "push-template", str(self.project), "--id", "sales-proposals", "--title", "Sales proposals")
        self.assertIn("created lab template sales-proposals", r.stdout)
        self.assertIn("new version t-000000000001", r.stdout)
        r = self.roof("atlas", "templates", "push", str(self.project), "--id", "sales-proposals")
        self.assertIn("same content as t-000000000001", r.stdout)
        built = next((self.tmp / "home/packages").glob("proposal-desk/staging"))
        r = self.roof("atlas", "push-template", "--package-dir", str(built), "--id", "sales-proposals")
        self.assertIn("same content as t-000000000001", r.stdout)      # a built package folder, byte for byte
        # two targets: one created first, one created by the deploy
        self.roof("atlas", "create-target", "sales-east", "--title", "Sales East")
        r = self.roof("atlas", "deploy", "--to", "sales-east", "--template", "sales-proposals")
        self.assertIn("healthy", r.stdout)
        r = self.roof("atlas", "deploy", "--to", "sales-west", "--template", "sales-proposals", "--create", "--title", "Sales West")
        self.assertIn("new target", r.stdout)
        r = self.roof("atlas", "deploy", "--to", "nope", "--template", "sales-proposals", ok=False)
        self.assertIn("no such target", r.stderr)
        listing = json.loads(self.roof("atlas", "--json").stdout)
        labs = listing["workspaces"][0]
        self.assertEqual([t["name"] for t in labs["targets"]], ["sales-east", "sales-west"])
        self.assertTrue(all(t["template"]["id"] == "sales-proposals" and t["current"] for t in labs["targets"]))
        self.assertTrue(listing["admin"])
        self.assertEqual(listing["templates"][0]["version"], "1.0.0")
        # the app's view reads it from the state, and the rollouts say what went where
        st = json.loads((self.tmp / "home/state/atlas-labs.json").read_text())
        self.assertEqual(len(st["atlas"]["workspaces"][0]["targets"]), 2)
        self.assertEqual([(x["kind"], x["workspace"], x["status"]) for x in st["rollouts"]],
                         [("atlas-deploy", "labs/sales-east", "healthy"), ("atlas-deploy", "labs/sales-west", "healthy"),
                          ("atlas-deploy", "labs/nope", "ship-failed")])
        # a run in each target
        for t in ("sales-east", "sales-west"):
            out = json.loads(self.roof("atlas", "run", "--to", t, "--dataset", "r07", "--wait", "--json").stdout)
            self.assertEqual((out["status"], out["workspace"], out["target"]), ("succeeded", "labs", t))
        # isolation: the second person's token sees nothing and cannot deploy into my labs
        self.token_file.write_text(TOKEN2)
        other = json.loads(self.roof("atlas", "--json").stdout)
        self.assertEqual(other["workspaces"], [])
        self.assertFalse(other["admin"])
        r = self.roof("atlas", "deploy", "--to", "sales-east", "--template", "sales-proposals", ok=False)
        self.assertIn("no such workspace (yours)", r.stderr)
        r = self.roof("atlas", "push-template", str(self.project), "--id", "sales-proposals", ok=False)
        self.assertIn("403", r.stderr)
        # the token is nowhere in One Roof's files
        for f in (self.tmp / "home").rglob("*"):
            if f.is_file():
                txt = f.read_text(errors="ignore")
                self.assertNotIn(TOKEN, txt, f)
                self.assertNotIn(TOKEN2, txt, f)


SECRET = "engine-secret-" + "Qx3" * 8


class FakeEngine:
    """LAB-3083 · the routing-lab engine's workspace + run routes (shared-secret auth), as the local footprint runs it."""

    def __init__(self):
        self.installed: dict[tuple[str, str], dict] = {}
        self.runs: dict[str, dict] = {}
        eng = self

        class H(BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def send(self, code, doc):
                b = json.dumps(doc).encode()
                self.send_response(code)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(b)))
                self.end_headers()
                self.wfile.write(b)

            def any(self, method):
                n = int(self.headers.get("Content-Length") or 0)
                body = json.loads(self.rfile.read(n)) if n else None
                if self.headers.get("X-Atlas-Proxy-Secret") != SECRET or not self.headers.get("X-Atlas-User"):
                    return self.send(403, {"detail": "forbidden"})
                p = self.path.split("/v1", 1)[1]
                m = re.match(r"^/workspaces/([^/]+)/packages/([0-9a-f]{64})$", p)
                if m and method == "PUT":
                    with tempfile.TemporaryDirectory() as tmp:
                        for rel, b64 in body["files"].items():
                            f = Path(tmp) / rel
                            f.parent.mkdir(parents=True, exist_ok=True)
                            f.write_bytes(base64.b64decode(b64))
                        h = ship.content_hash(Path(tmp))
                    if h != f"sha256:{m.group(2)}":
                        return self.send(422, {"detail": "hash mismatch"})
                    eng.installed[(m.group(1), m.group(2))] = body["package"]
                    return self.send(200, {"installed": True})
                if m:
                    pk = eng.installed.get((m.group(1), m.group(2)))
                    return self.send(200, {"installed": True, "hash_ok": True, "package": pk, "playbooks": pk.get("playbooks", []),
                                           "router": None}) if pk else self.send(404, {"detail": "not installed"})
                if p == "/runs" and method == "POST":
                    ws = body.get("workspace") or {}
                    if (ws.get("id"), ws.get("hash", "").removeprefix("sha256:")) not in eng.installed:
                        return self.send(409, {"detail": "package_missing"})
                    rid = f"run-{len(eng.runs) + 1}"
                    eng.runs[rid] = {"run_id": rid, "status": "succeeded", "cost_usd": 0, "body": body}
                    return self.send(202, {"run_id": rid, "status": "queued"})
                m = re.match(r"^/runs/([^/]+)$", p)
                if m and m.group(1) in eng.runs:
                    return self.send(200, eng.runs[m.group(1)])
                return self.send(404, {"detail": "no"})

            def do_GET(self):
                self.any("GET")

            def do_POST(self):
                self.any("POST")

            def do_PUT(self):
                self.any("PUT")

        self.httpd = ThreadingHTTPServer(("127.0.0.1", 0), H)
        self.base = f"http://127.0.0.1:{self.httpd.server_address[1]}/v1"
        threading.Thread(target=self.httpd.serve_forever, daemon=True).start()

    def stop(self):
        self.httpd.shutdown()
        self.httpd.server_close()


class EngineDirectTest(ShipTest):
    """LAB-3083 · kind engine-direct: install into a local engine, health, a smoke run, rollback by pointer."""

    def setUp(self):
        super().setUp()
        self.engine = FakeEngine()
        self.secret_file = self.tmp / "engine.secret"
        self.secret_file.write_text(SECRET + "\n")
        self.secret_file.chmod(0o600)
        self.target = self.tmp / "local-target.yaml"
        self.target.write_text(json.dumps({
            "id": "veylan-local", "kind": "engine-direct", "title": "Veylan on this Mac", "serves": ["proposal-desk"],
            "engine": {"name": "routing-lab", "pin": ">=0.8.0"},
            "api": {"base": self.engine.base, "token_file": str(self.secret_file), "user": "oneroof-local"},
            "workspace": "local-desk"}))

    def tearDown(self):
        self.engine.stop()
        super().tearDown()

    test_package_hash_gates_and_selection = test_router_json_and_evidence = None
    test_deploy_rollback_forward = test_lock_waits_for_a_live_holder_and_takes_a_stale_one = None

    def test_engine_direct_deploy_smoke_rollback(self):
        self.roof("targets", "add", str(self.target))
        r = self.roof("deploy", str(self.project))
        self.assertIn("health   healthy", r.stdout)
        self.assertEqual(len(self.engine.installed), 1)
        self.assertEqual(next(iter(self.engine.installed))[0], "oneroof-local-desk")
        r = self.roof("deploy", str(self.project))
        self.assertIn("already running 1.0.0", r.stdout)
        self.bump()
        self.roof("deploy", str(self.project))
        st = json.loads(self.roof("status", "--json").stdout)["veylan-local"]
        self.assertTrue(st["healthy"])
        self.assertEqual(st["package"]["version"], "1.1.0")
        out = json.loads(self.roof("smoke", "--dataset", "r07", "--json").stdout)
        self.assertEqual(out["status"], "succeeded")
        # bare smoke without --dataset/--text defaults cleanly to r07 for proposal-desk instead of posting empty text
        bare = json.loads(self.roof("smoke", "--json").stdout)
        self.assertEqual(bare["status"], "succeeded")
        self.assertEqual(self.engine.runs[bare["run_id"]]["body"].get("dataset_id"), "r07")
        run = self.engine.runs[out["run_id"]]["body"]
        self.assertEqual((run["routing"], run["workspace"]["id"]), ("package", "oneroof-local-desk"))
        self.assertEqual(run["workspace"]["hash"], st["package"]["hash"])
        self.roof("rollback")
        st = json.loads(self.roof("status", "--json").stdout)["veylan-local"]
        self.assertEqual(st["package"]["version"], "1.0.0")
        # the engine lost its cache: rollback forward reinstalls from the archive
        self.engine.installed.clear()
        hist = json.loads(self.roof("history", "--json").stdout)["veylan-local"]
        fwd = next(h for h in hist if h["kind"] == "deploy" and h["package"]["version"] == "1.1.0")
        self.roof("rollback", "--to", fwd["id"])
        st = json.loads(self.roof("status", "--json").stdout)["veylan-local"]
        self.assertEqual((st["package"]["version"], st["healthy"]), ("1.1.0", True))
        # a wrong secret is a clear error that does not print it
        bad = "wrong-" + "Lm2" * 9
        self.secret_file.write_text(bad)
        r = self.roof("status", "--json", ok=False)
        self.assertNotIn(bad, r.stdout + r.stderr)
        for f in (self.tmp / "home").rglob("*"):
            if f.is_file():
                self.assertNotIn(SECRET, f.read_text(errors="ignore"), f)


if __name__ == "__main__":
    unittest.main(verbosity=2)
