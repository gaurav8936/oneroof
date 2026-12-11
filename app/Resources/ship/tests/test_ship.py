"""roof ship, offline (LAB-3019): a gitops-argo target against a local bare repo, a fake `gh` and fake ship/rollback/health
commands. Covers package build (hash, gates, version auto), automatic target selection, deploy (PR, ship, health),
the ship lock, rollback, roll forward with --to, and a redeploy of an unchanged package.

    python3 app/Resources/ship/tests/test_ship.py
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import textwrap
import unittest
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


if __name__ == "__main__":
    unittest.main(verbosity=2)
