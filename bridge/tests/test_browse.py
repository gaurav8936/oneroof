"""roof-bridge 0.17.0 · the Viewer through this Mac (LAB-2891, LAB-2892): printed addresses, offers, proxy requests,
and the proxy itself end to end on loopback (a real origin server, absolute-form http and a CONNECT tunnel).
python3 -m unittest discover -s bridge/tests"""
import http.client
import http.server
import os
import socket
import sys
import threading
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import browse  # noqa: E402


class Printed(unittest.TestCase):
    def test_dev_server_lines_newest_first(self):
        text = ("  VITE v5  ready\n  ➜  Local:   http://localhost:5173/\n"
                "Uvicorn running on http://0.0.0.0:8000 (Press CTRL+C to quit)\n")
        self.assertEqual(browse.extract(text), ["http://localhost:8000/", "http://localhost:5173/"])

    def test_ansi_osc8_punctuation_and_brackets(self):
        text = ("\x1b[32mOpen \x1b]8;;http://localhost:3000/x\x07http://localhost:3000/x\x1b]8;;\x07\x1b[0m. "
                "See (https://example.com/a_(b)) and https://grafana.corp/d/1, done.")
        self.assertEqual(browse.extract(text), ["https://grafana.corp/d/1", "https://example.com/a_(b)",
                                                "http://localhost:3000/x"])

    def test_same_as_the_mac(self):   # twin of WebViewerTests.testExtractDedupesAndKeepsLatest
        self.assertEqual(browse.extract("http://localhost:3000 then https://a.dev then http://127.0.0.1:3000/"),
                         ["http://localhost:3000/", "https://a.dev/"])
        self.assertEqual(browse.extract("no links, http:// alone"), [])


class Offers(unittest.TestCase):
    def test_servers_first_printed_path_kept_dead_localhost_dropped(self):
        ports = [{"port": 5173, "command": "node", "pid": 1}]
        printed = ["https://grafana.corp/d/1", "http://localhost:5173/admin", "http://localhost:4000/"]
        self.assertEqual(browse.offers(ports, printed), [
            {"url": "http://localhost:5173/admin", "source": "server", "command": "node"},
            {"url": "https://grafana.corp/d/1", "source": "printed", "command": ""}])
        self.assertEqual(browse.offers([{"port": 3000, "command": "ruby"}], [])[0]["url"], "http://localhost:3000/")


class Requests(unittest.TestCase):
    def test_connect(self):
        r = browse.parse_request(b"CONNECT grafana.corp:443 HTTP/1.1\r\nHost: grafana.corp:443")
        self.assertTrue(r["tunnel"])
        self.assertEqual((r["host"], r["port"]), ("grafana.corp", 443))
        r = browse.parse_request(b"CONNECT [::1]:5173 HTTP/1.1")
        self.assertEqual((r["host"], r["port"]), ("::1", 5173))
        with self.assertRaises(browse.BadRequest):
            browse.parse_request(b"CONNECT nohost HTTP/1.1")

    def test_absolute_form_and_refusals(self):
        r = browse.parse_request(b"GET http://localhost:8000/api/x?y=1 HTTP/1.1\r\nHost: localhost:8000")
        self.assertFalse(r["tunnel"])
        self.assertEqual((r["host"], r["port"], r["target"]), ("localhost", 8000, "/api/x?y=1"))
        with self.assertRaises(browse.BadRequest):
            browse.parse_request(b"GET /index.html HTTP/1.1")   # not a proxy request
        with self.assertRaises(browse.BadRequest):
            browse.parse_request(b"GET https://a.dev/ HTTP/1.1")   # https only through CONNECT

    def test_auth(self):
        key = "s3cret"
        self.assertTrue(browse.auth_ok([("Proxy-Authorization", browse.basic("roof", key))], "roof", key))
        self.assertFalse(browse.auth_ok([("Proxy-Authorization", browse.basic("roof", "nope"))], "roof", key))
        self.assertFalse(browse.auth_ok([], "roof", key))

    def test_forward_head_drops_proxy_headers_and_closes(self):
        r = browse.parse_request(b"GET http://localhost:8000/a HTTP/1.1\r\nHost: localhost:8000\r\n"
                                 b"Proxy-Authorization: Basic x\r\nProxy-Connection: keep-alive\r\nConnection: keep-alive\r\nAccept: */*")
        head = browse.forward_head(r).decode()
        self.assertTrue(head.startswith("GET /a HTTP/1.1\r\n"))
        self.assertNotIn("Proxy-", head)
        self.assertNotIn("keep-alive", head)
        self.assertIn("Connection: close", head)
        self.assertIn("Accept: */*", head)
        up = browse.parse_request(b"GET http://localhost:5173/hmr HTTP/1.1\r\nHost: localhost:5173\r\n"
                                  b"Connection: Upgrade\r\nUpgrade: websocket")
        self.assertIn("Connection: Upgrade", browse.forward_head(up).decode())
        self.assertNotIn("Connection: close", browse.forward_head(up).decode())


class _Origin(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = ("origin saw %s host=%s" % (self.path, self.headers.get("Host"))).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


class Proxy(unittest.TestCase):
    """The real proxy on loopback: start it through browse_start, talk to an origin server through it."""

    @classmethod
    def setUpClass(cls):
        import roof_bridge
        cls.rb = roof_bridge
        roof_bridge.HOST = "127.0.0.1"
        cls.origin = http.server.ThreadingHTTPServer(("127.0.0.1", 0), _Origin)
        threading.Thread(target=cls.origin.serve_forever, daemon=True).start()
        cls.oport = cls.origin.server_address[1]
        cls.creds = roof_bridge.browse_start("127.0.0.1:3972")

    @classmethod
    def tearDownClass(cls):
        cls.origin.shutdown()
        try:
            cls.rb._browse["sock"].close()
        except (KeyError, OSError):
            pass

    def auth(self, key=None):
        return {"Proxy-Authorization": browse.basic(self.creds["user"], key or self.creds["password"])}

    def test_credentials(self):
        self.assertEqual(self.creds["host"], "127.0.0.1")
        self.assertIn(self.creds["port"], self.rb.BROWSE_PORTS)
        self.assertEqual(self.rb.browse_start("x")["password"], self.creds["password"])   # reused while it runs

    def test_absolute_form_http(self):
        c = http.client.HTTPConnection("127.0.0.1", self.creds["port"], timeout=5)
        c.request("GET", "http://localhost:%d/page?q=1" % self.oport, headers=self.auth())
        r = c.getresponse()
        self.assertEqual(r.status, 200)
        self.assertEqual(r.read().decode(), "origin saw /page?q=1 host=localhost:%d" % self.oport)

    def test_connect_tunnel(self):
        c = http.client.HTTPConnection("127.0.0.1", self.creds["port"], timeout=5)
        c.set_tunnel("localhost", self.oport, headers=self.auth())
        c.request("GET", "/through-tunnel")
        r = c.getresponse()
        self.assertEqual(r.status, 200)
        self.assertIn("origin saw /through-tunnel", r.read().decode())

    def test_wrong_password_is_407(self):
        c = http.client.HTTPConnection("127.0.0.1", self.creds["port"], timeout=5)
        c.request("GET", "http://localhost:%d/" % self.oport, headers=self.auth("wrong"))
        self.assertEqual(c.getresponse().status, 407)

    def test_unreachable_is_502_page(self):
        s = socket.socket(); s.bind(("127.0.0.1", 0)); dead = s.getsockname()[1]; s.close()
        c = http.client.HTTPConnection("127.0.0.1", self.creds["port"], timeout=5)
        c.request("GET", "http://localhost:%d/" % dead, headers=self.auth())
        r = c.getresponse()
        self.assertEqual(r.status, 502)
        self.assertIn(b"could not reach", r.read())

    def test_mac_localhost_alias_reaches_the_macs_localhost(self):
        self.assertEqual(browse.dial_host("mac.localhost"), "localhost")
        self.assertEqual(browse.dial_host("App.Mac.Localhost."), "localhost")
        self.assertEqual(browse.dial_host("grafana.corp"), "grafana.corp")
        c = http.client.HTTPConnection("127.0.0.1", self.creds["port"], timeout=5)
        c.set_tunnel("mac.localhost", self.oport, headers=self.auth())
        c.request("GET", "/aliased")
        r = c.getresponse()
        self.assertEqual(r.status, 200)
        self.assertIn("origin saw /aliased host=mac.localhost", r.read().decode())

    def test_helper_api_not_through_proxy(self):
        c = http.client.HTTPConnection("127.0.0.1", self.creds["port"], timeout=5)
        c.request("GET", "http://localhost:%d/api/hello" % self.rb.PORT, headers=self.auth())
        self.assertEqual(c.getresponse().status, 403)


if __name__ == "__main__":
    unittest.main()
