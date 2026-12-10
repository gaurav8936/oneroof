"""roof-bridge 0.12.0 · the Mac for the iPad (LAB-ONEROOF-IPAD v3): the localhost list, Chrome's localhost tabs,
Resources and the End-process rule. Command output is fed in: no lsof, ps or osascript runs.
python3 -m unittest discover -s bridge/tests"""
import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import machine  # noqa: E402

ME = os.getuid()
PS = """    1     0     0  12000   0.1   10-00:00:00 /sbin/launchd
  100     1  {me}  40000   1.0      01:00:00 /Applications/One Roof.app/Contents/MacOS/OneRoof
  200   100  {me}  20000   0.5      01:00:00 /Applications/One Roof.app/Contents/MacOS/roofd
  300   200  {me}   5000   0.0      00:30:00 /bin/zsh
  310   300  {me}  90000  12.0      00:10:00 /opt/homebrew/bin/node
  400     1  {me} 300000  20.0      02:00:00 /Applications/Google Chrome.app/Contents/MacOS/Google Chrome
  410   400  {me} 200000   5.0      02:00:00 /Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Helper (Renderer)
  500     1  {me}  10000   0.0      00:05:00 /usr/bin/python3
  600     1    0   8000   0.0      05:00:00 /usr/sbin/sshd
""".format(me=ME)
LSOF = "p310\ncnode\nn127.0.0.1:5173\nn[::1]:5173\np500\ncpython3\nn*:8000\np600\ncsshd\nn*:22\np200\ncroofd\nn127.0.0.1:3972\n"


class Localhost(unittest.TestCase):
    def setUp(self):
        self.procs = machine.parse_ps(PS)
        self.roots = {300: ("roof-1", "Checkout page")}

    def test_parse_ps_and_app_grouping(self):
        self.assertEqual(self.procs[410]["app"], "Google Chrome")   # a helper counts as its app
        self.assertEqual(self.procs[310]["rssMB"], round(90000 / 1024, 1))

    def test_servers_with_session_web_and_filters(self):
        def probe(port):
            return {5173: (True, "HTTP/1.1 200 OK", "Vite App"), 8000: (True, "HTTP/1.0 200 OK", "Directory listing")}.get(port, (False, None, None))
        rows = machine.localhost(LSOF, self.procs, self.roots, own_ports={3972}, probe_fn=probe, me_uid=ME)
        self.assertEqual([r["port"] for r in rows], [5173, 8000])   # 22 (root's sshd) and 3972 (the helper) left out
        vite = rows[0]
        self.assertEqual((vite["session"], vite["sessionName"], vite["title"], vite["dev"], vite["host"]),
                         ("roof-1", "Checkout page", "Vite App", True, "loopback"))
        self.assertEqual(rows[1]["host"], "all")
        self.assertIsNone(rows[1]["session"])

    def test_chrome_tabs(self):
        raw = ("http://localhost:5173/cart\tCart · Vite\nhttps://github.com/x\tGitHub\nhttp://127.0.0.1:8000/\tFiles\n"
               "https://localhost/app\tTLS\n")
        tabs = machine.parse_chrome(raw)
        self.assertEqual([(t["port"], t["title"]) for t in tabs], [(5173, "Cart · Vite"), (8000, "Files"), (443, "TLS")])
        self.assertEqual(machine.chrome_localhost(osa="NOT_RUNNING\n"), {"tabs": [], "running": False, "error": None})


class Resources(unittest.TestCase):
    def test_by_app_session_and_one_roof(self):
        procs = machine.parse_ps(PS)
        r = machine.resources(procs, {300: ("roof-1", "Checkout page")}, {"memoryFreePercent": 40}, me_pid=500)
        self.assertEqual(r["apps"][0]["app"], "Google Chrome")
        self.assertEqual(r["apps"][0]["processes"], 2)
        self.assertEqual([s["name"] for s in r["sessions"]], ["Checkout page"])
        self.assertEqual(r["sessions"][0]["processes"], 2)   # zsh + node
        self.assertEqual(r["oneRoof"]["processes"], 3)       # OneRoof, roofd, this helper
        ends = {b["name"]: b["canEnd"] for b in r["biggest"]}
        self.assertTrue(ends["node"])
        self.assertFalse(ends["OneRoof"])

    def test_end_rule(self):
        procs = machine.parse_ps(PS)
        self.assertIsNone(machine.can_end(310, procs[310], me_pid=500, me_uid=ME))
        self.assertIn("One Roof", machine.can_end(200, procs[200], me_pid=500, me_uid=ME))   # roofd
        self.assertEqual(machine.can_end(600, procs[600], me_pid=500, me_uid=ME), "another user's process")
        self.assertEqual(machine.can_end(500, procs[500], me_pid=500, me_uid=ME), "a system process")   # itself
        self.assertEqual(machine.can_end(999, None), "no such process")


if __name__ == "__main__":
    unittest.main()
