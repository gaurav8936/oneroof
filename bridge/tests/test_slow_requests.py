"""LAB-2801 · a slow reply is logged with its path, and a phone that gives up first leaves one line, not a traceback."""
import io
import os
import socket
import sys
import threading
import time
import unittest
from contextlib import redirect_stderr
from http.server import ThreadingHTTPServer

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import roof_bridge as rb  # noqa: E402


class SlowHandler(rb.Handler):
    SLOW_SECONDS = 0.1

    def route(self, method):
        time.sleep(0.4)
        return 200, {"ok": True, "pad": "x" * 200000}


class SlowRequestTests(unittest.TestCase):
    def setUp(self):
        self.srv = ThreadingHTTPServer(("127.0.0.1", 0), SlowHandler)
        self.port = self.srv.server_address[1]
        threading.Thread(target=self.srv.serve_forever, daemon=True).start()

    def tearDown(self):
        self.srv.shutdown()
        self.srv.server_close()

    def request(self, give_up):
        s = socket.create_connection(("127.0.0.1", self.port))
        s.sendall(b"GET /api/sessions HTTP/1.1\r\nHost: x\r\n\r\n")
        if give_up:
            s.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, b"\x01\x00\x00\x00\x00\x00\x00\x00")   # RST on close
            s.close()
            time.sleep(0.8)
            return b""
        data = b""
        s.settimeout(3)
        while b"pad" not in data:
            chunk = s.recv(65536)
            if not chunk:
                break
            data += chunk
        s.close()
        return data

    def test_slow_reply_is_logged_with_path(self):
        err = io.StringIO()
        with redirect_stderr(err):
            data = self.request(give_up=False)
        self.assertIn(b"200", data.split(b"\r\n")[0])
        self.assertRegex(err.getvalue(), r"SLOW 0\.\ds GET /api/sessions -> 200")

    def test_phone_giving_up_is_one_line(self):
        err = io.StringIO()
        with redirect_stderr(err):
            self.request(give_up=True)
        out = err.getvalue()
        self.assertIn("GAVE UP", out)
        self.assertIn("/api/sessions", out)
        self.assertNotIn("Traceback", out)


if __name__ == "__main__":
    unittest.main()
