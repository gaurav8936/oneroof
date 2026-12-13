"""ONR-14/15/16: ACP host pieces, with a fake agent and a mock upstream. No real keys, no network.

    python3 -m unittest discover -s tests/acp_host -v
"""
import http.server
import json
import os
import sys
import tempfile
import threading
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))

from acp_host import acp, gateway, launch  # noqa: E402

FAKE = [sys.executable, str(Path(__file__).with_name("fake_acp_agent.py"))]


class MockUpstream:
    """An OpenAI-compatible upstream that reports usage but no cost (like Fireworks)."""

    def __init__(self):
        self.calls = []
        outer = self

        class H(http.server.BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def do_POST(self):
                body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                outer.calls.append({"auth": self.headers.get("Authorization"), "body": body})
                b = json.dumps({"model": body["model"], "choices": [{"message": {"content": "ok"}}],
                                "usage": {"prompt_tokens": 1_000_000, "completion_tokens": 100_000}}).encode()
                self.send_response(200)
                self.send_header("Content-Length", str(len(b)))
                self.end_headers()
                self.wfile.write(b)

        self.srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
        threading.Thread(target=self.srv.serve_forever, daemon=True).start()
        self.url = f"http://127.0.0.1:{self.srv.server_address[1]}/v1"

    def stop(self):
        self.srv.shutdown()


def post(url, token, body):
    import urllib.request
    import urllib.error
    req = urllib.request.Request(url + "/chat/completions", data=json.dumps(body).encode(), method="POST",
                                 headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, json.loads(r.read())
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read())


class GatewayTests(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.up = MockUpstream()
        cfg = gateway.GatewayConfig(upstream=self.up.url, key_file="", cap_usd_day=0.5, allow_models=["m1"],
                                    price_in=0.3, price_out=1.0)
        self.rows = []
        self.gw = gateway.Gateway(cfg, gateway.Ledger(self.tmp / "ledger"), on_call=self.rows.append, key="REAL-KEY").start()

    def tearDown(self):
        self.gw.stop()
        self.up.stop()

    def test_real_key_swapped_in_and_priced(self):
        code, _ = post(self.gw.base_url, self.gw.token, {"model": "m1", "stream": True})
        self.assertEqual(code, 200)
        self.assertEqual(self.up.calls[0]["auth"], "Bearer REAL-KEY")
        self.assertFalse(self.up.calls[0]["body"]["stream"], "streaming is forced off so usage is counted")
        self.assertAlmostEqual(self.rows[0]["cost"], 0.4)  # 1M in × 0.3 + 0.1M out × 1.0
        self.assertEqual(self.rows[0]["cost_from"], "price list")

    def test_bad_token_refused(self):
        code, body = post(self.gw.base_url, "REAL-KEY", {"model": "m1"})
        self.assertEqual(code, 401)
        self.assertEqual(self.up.calls, [])

    def test_model_not_allowed(self):
        code, body = post(self.gw.base_url, self.gw.token, {"model": "m2"})
        self.assertEqual(code, 403)
        self.assertIn("not allowed", body["error"]["message"])
        self.assertEqual(self.up.calls, [])

    def test_cap_refuses_with_plain_message(self):
        post(self.gw.base_url, self.gw.token, {"model": "m1"})  # $0.40
        post(self.gw.base_url, self.gw.token, {"model": "m1"})  # $0.80, over the $0.50 cap after it
        code, body = post(self.gw.base_url, self.gw.token, {"model": "m1"})
        self.assertEqual(code, 402)
        self.assertIn("spending cap reached", body["error"]["message"])
        self.assertEqual(len(self.up.calls), 2)
        self.assertEqual(sum(1 for r in self.rows if r.get("refused")), 1)

    def test_ledger_matches_calls(self):
        for _ in range(2):
            post(self.gw.base_url, self.gw.token, {"model": "m1"})
        rows = self.gw.ledger.rows()
        self.assertEqual(len(rows), 2)
        self.assertAlmostEqual(self.gw.ledger.spent_today(), 0.8)

    def test_probe_paths_are_not_model_calls(self):
        import urllib.request, urllib.error
        req = urllib.request.Request(self.gw.base_url.replace("/v1", "") + "/api/show", data=b"{}", method="POST",
                                     headers={"Authorization": f"Bearer {self.gw.token}"})
        with self.assertRaises(urllib.error.HTTPError) as e:
            urllib.request.urlopen(req)
        self.assertEqual(e.exception.code, 404)
        self.assertEqual(self.gw.ledger.rows(), [])

    def test_balance_unknown_without_api(self):
        self.assertIsNone(self.gw.balance())


class LaunchTests(unittest.TestCase):
    def test_clean_env_drops_secrets(self):
        env = launch.clean_env({"HOME": "/h", "USER": "u", "OPENAI_API_KEY": "sk-x", "GITHUB_TOKEN": "g", "SLACK_BOT_TOKEN": "s",
                                "PATH": "/evil"}, {"HERMES_HOME": "/a"})
        for k in ("OPENAI_API_KEY", "GITHUB_TOKEN", "SLACK_BOT_TOKEN"):
            self.assertNotIn(k, env)
        self.assertEqual(env["PATH"], launch.SAFE_PATH)
        self.assertEqual(env["HERMES_HOME"], "/a")

    def test_terminal_never_allowed(self):
        with self.assertRaises(ValueError):
            launch.hermes_toolsets(["web", "terminal"])
        self.assertEqual(launch.hermes_toolsets(None), list(launch.HERMES_TOOLSETS_DEFAULT))

    def test_config_locks_and_points_at_gateway(self):
        home = Path(tempfile.mkdtemp())
        p = launch.write_hermes_config(home, model="m1", base_url="http://127.0.0.1:9/v1", api_key="tok", toolsets=["web", "file"])
        text = p.read_text()
        self.assertIn("mode: manual", text)
        self.assertIn("    - web\n    - file", text)
        self.assertIn("- terminal", text.split("disabled_toolsets:")[1])
        self.assertIn('base_url: "http://127.0.0.1:9/v1"', text)
        self.assertEqual(oct(p.stat().st_mode & 0o777), "0o600")


class AcpTests(unittest.TestCase):
    def run_prompt(self, text, answer="deny", env_extra=None):
        asked = []

        def approver(perm):
            asked.append(perm)
            return answer

        chunks = []
        env = launch.clean_env({"HOME": os.environ["HOME"], "OPENAI_API_KEY": "sk-owner"}, env_extra or {})
        c = acp.AcpClient(FAKE, env, cwd=tempfile.mkdtemp(), approver=approver,
                          on_update=lambda u: chunks.append(u.get("content", {}).get("text", "")) if u.get("sessionUpdate") == "agent_message_chunk" else None)
        c.initialize()
        sid = c.new_session(cwd="/tmp")["sessionId"]
        c.prompt(sid, text)
        c.close()
        return asked, "".join(chunks)

    def test_deny_and_allow_once(self):
        asked, out = self.run_prompt("write", "deny")
        self.assertEqual(asked[0].card, "Files")
        self.assertIn("PERM write deny", out)
        asked, out = self.run_prompt("write", "allow_once")
        self.assertIn("PERM write allow_once", out, "allow once never becomes allow always")

    def test_card_kinds(self):
        asked, _ = self.run_prompt("write shell send pay account mystery", "deny")
        self.assertEqual([p.card for p in asked], ["Files", "Shell", "Send", "Spend", "Account", "Unknown"])

    def test_approver_crash_means_no(self):
        c = acp.AcpClient(FAKE, launch.clean_env(), cwd="/tmp", approver=lambda p: 1 / 0)
        c.initialize()
        sid = c.new_session("/tmp")["sessionId"]
        out = []
        c.on_update = lambda u: out.append(u.get("content", {}).get("text", ""))
        c.prompt(sid, "pay")
        c.close()
        self.assertIn("PERM pay deny", "".join(out))

    def test_client_methods_refused(self):
        _, out = self.run_prompt("fs")
        self.assertIn("FS refused", out)

    def test_agent_never_sees_owner_keys(self):
        _, out = self.run_prompt("env")
        self.assertNotIn("OPENAI_API_KEY", out)


if __name__ == "__main__":
    unittest.main()


class HostEndToEnd(unittest.TestCase):
    """host.py with a fake agent and a mock upstream, outside One Roof (the approval is asked in the terminal)."""

    def test_turn_with_card_cost_and_receipts(self):
        import subprocess
        home = Path(tempfile.mkdtemp())
        up = MockUpstream()
        try:
            key = home / "key.txt"
            key.write_text("fw_testkey\n")
            prof = home / "Library/Application Support/One Roof/agents/hermes/t"
            prof.mkdir(parents=True)
            (prof / "profile.json").write_text(json.dumps({
                "install_dir": str(home), "runtime_dir": str(home / "rt"), "upstream": up.url, "key_file": str(key),
                "key_prefix": "fw_", "model": "m1", "allow_models": ["m1"], "price_in": 0.3, "price_out": 1.0,
                "cap_usd_day": 2.0, "toolsets": ["web", "file"]}))
            env = {"HOME": str(home), "PATH": "/usr/bin:/bin", "OPENAI_API_KEY": "sk-owner-should-not-leak",
                   "ONEROOF_ACP_TEST_AGENT": json.dumps(FAKE)}
            r = subprocess.run([sys.executable, str(ROOT / "tools/acp_host/host.py"), "--profile", "t", "--cwd", str(home)],
                               input="model write env\ny\n/quit\n", capture_output=True, text=True, env=env, timeout=60)
            o = r.stdout
            self.assertEqual(r.returncode, 0, r.stderr + o)
            self.assertIn("[Files card]", o)
            self.assertIn("PERM write allow_once", o)
            self.assertIn("MODEL 200", o)
            self.assertIn("1 model calls", o)
            self.assertEqual(up.calls[0]["auth"], "Bearer fw_testkey", "the gateway swaps the real key in")
            env_line = o.split("ENV ")[1].split("PERM")[0]
            self.assertIn("OPENAI_API_KEY", env_line, "the agent gets the gateway token under this name")
            self.assertIn("KEYVAL oneroof-", o, "and that value is the gateway's throwaway token, not the owner's key")
            cfg = (prof / "home" / "config.yaml").read_text()
            self.assertNotIn("sk-owner-should-not-leak", cfg + o)
            rec = (home / "Library/Application Support/One Roof/receipts").glob("*.jsonl")
            events = [json.loads(l)["event"] for f in rec for l in f.read_text().splitlines()]
            for e in ("tool_call", "permission", "model_call"):
                self.assertIn(e, events)
            self.assertIn("\x1b]7501;state=working", o, "One Roof sees Working")
        finally:
            up.stop()
