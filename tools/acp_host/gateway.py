"""One Roof capped model gateway for hosted do-things agents (ONR-15).

A loopback, OpenAI-compatible proxy. The agent gets a throwaway bearer token and a 127.0.0.1 URL; the real
key stays here, read from a file the owner points the profile at (never logged, never passed to the agent).

- Daily cap per profile (default $2/day): a call is refused with HTTP 402 and a plain message once the day's
  spend reaches the cap. The message is what the agent shows the owner.
- Model allow-list: anything else gets HTTP 403.
- Ledger: one JSONL row per call under <home>/ledger/YYYY-MM-DD.jsonl (time, ms, model, tokens, cost).
- Pricing: the upstream's own cost when it reports one (OpenRouter usage.cost), else the profile's price list.
- Balance: `balance()` asks the upstream for the account balance where it has an API (OpenRouter /credits);
  None when it can't tell, so the host can say "unknown" instead of guessing.

Standard library only. Grew out of the LAB-AGENT-FRAMEWORKS spike's capped proxy.
"""
from __future__ import annotations

import datetime as _dt
import http.server
import json
import os
import secrets
import threading
import time
import urllib.error
import urllib.request
from dataclasses import dataclass, field
from pathlib import Path


@dataclass
class GatewayConfig:
    upstream: str  # OpenAI-compatible base URL, e.g. https://api.fireworks.ai/inference/v1
    key_file: str  # path to a file holding the key; the key is the first word with key_prefix
    key_prefix: str = ""
    cap_usd_day: float = 2.0
    allow_models: list[str] = field(default_factory=list)
    price_in: float = 0.0  # USD per 1M prompt tokens when the upstream reports no cost
    price_out: float = 0.0  # USD per 1M completion tokens


def read_key(path: str, prefix: str) -> str:
    words = Path(os.path.expanduser(path)).read_text().split()
    for w in words:
        if not prefix or w.startswith(prefix):
            return w
    raise ValueError(f"no key with prefix {prefix!r} in {path}")


class Ledger:
    def __init__(self, folder: Path):
        self.folder = folder
        self.folder.mkdir(parents=True, exist_ok=True)
        self.lock = threading.Lock()

    def path(self, day: _dt.date | None = None) -> Path:
        return self.folder / f"{(day or _dt.date.today()).isoformat()}.jsonl"

    def rows(self, day: _dt.date | None = None) -> list[dict]:
        try:
            return [json.loads(l) for l in self.path(day).read_text().splitlines() if l.strip()]
        except FileNotFoundError:
            return []

    def spent_today(self) -> float:
        return round(sum(float(r.get("cost") or 0) for r in self.rows()), 6)

    def add(self, row: dict) -> None:
        with self.lock, self.path().open("a") as f:
            f.write(json.dumps(row) + "\n")


class Gateway:
    """Start with `start()`; the agent uses `base_url` and `token`."""

    def __init__(self, cfg: GatewayConfig, ledger: Ledger, on_call=None, key: str | None = None):
        self.cfg = cfg
        self.ledger = ledger
        self.on_call = on_call  # callback(row) after every call (receipts, cost line)
        self.token = "oneroof-" + secrets.token_urlsafe(24)
        self._key = key if key is not None else read_key(cfg.key_file, cfg.key_prefix)
        self._lock = threading.Lock()
        self._server: http.server.ThreadingHTTPServer | None = None

    @property
    def upstream(self) -> str:
        return self.cfg.upstream.rstrip("/")

    @property
    def base_url(self) -> str:
        assert self._server, "gateway not started"
        return f"http://127.0.0.1:{self._server.server_address[1]}/v1"

    def balance(self) -> float | None:
        """Remaining upstream account balance in USD, or None if this upstream has no balance API."""
        if "openrouter.ai" not in self.upstream:
            return None
        try:
            req = urllib.request.Request(self.upstream + "/credits", headers={"Authorization": f"Bearer {self._key}"})
            with urllib.request.urlopen(req, timeout=10) as r:
                d = json.loads(r.read()).get("data") or {}
            return round(float(d.get("total_credits", 0)) - float(d.get("total_usage", 0)), 4)
        except Exception:
            return None

    # --- HTTP --------------------------------------------------------------------------------------------
    def start(self, port: int = 0) -> "Gateway":
        gw = self

        class H(http.server.BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def reply(self, code, obj):
                b = json.dumps(obj).encode()
                self.send_response(code)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(b)))
                self.end_headers()
                self.wfile.write(b)

            def authed(self):
                return secrets.compare_digest(self.headers.get("Authorization", ""), f"Bearer {gw.token}")

            def do_GET(self):
                if not self.authed():
                    return self.reply(401, {"error": {"message": "One Roof gateway: bad token"}})
                if self.path == "/oneroof/spend":
                    return self.reply(200, {"spent_usd_today": gw.ledger.spent_today(), "cap_usd_day": gw.cfg.cap_usd_day})
                if self.path.rstrip("/") == "/v1/models":
                    models = gw.cfg.allow_models or []
                    return self.reply(200, {"object": "list", "data": [{"id": m, "object": "model"} for m in models]})
                return self.reply(404, {"error": {"message": "not served by the One Roof gateway"}})

            def do_POST(self):
                if not self.authed():
                    return self.reply(401, {"error": {"message": "One Roof gateway: bad token"}})
                try:
                    body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
                except ValueError:
                    return self.reply(400, {"error": {"message": "One Roof gateway: body is not JSON"}})
                code, raw = gw.handle(self.path, body)
                self.send_response(code)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(raw)))
                self.end_headers()
                self.wfile.write(raw)

        self._server = http.server.ThreadingHTTPServer(("127.0.0.1", port), H)
        threading.Thread(target=self._server.serve_forever, daemon=True, name="oneroof-gateway").start()
        return self

    def stop(self) -> None:
        if self._server:
            self._server.shutdown()
            self._server.server_close()
            self._server = None

    # --- one call ----------------------------------------------------------------------------------------
    MODEL_PATHS = ("/v1/chat/completions", "/v1/completions", "/v1/responses", "/v1/embeddings")

    def handle(self, path: str, body: dict) -> tuple[int, bytes]:
        if path.split("?")[0].rstrip("/") not in self.MODEL_PATHS:
            # Probes such as Ollama's /api/show are not model calls: not served, not counted, not a refusal.
            return 404, json.dumps({"error": {"message": f"One Roof gateway: {path[:60]} is not served"}}).encode()
        model = str(body.get("model", ""))
        if self.cfg.allow_models and model not in self.cfg.allow_models:
            row = self._row(time.time(), 0, 403, model, {}, refused="model not allowed")
            row["path"] = path[:80]
            self.ledger.add(row)
            self._notify(row)
            return 403, json.dumps({"error": {"message": f"One Roof: model {model} is not allowed for this agent. "
                                                          f"Allowed: {', '.join(self.cfg.allow_models)}."}}).encode()
        with self._lock:
            spent = self.ledger.spent_today()
            if spent >= self.cfg.cap_usd_day:
                row = self._row(time.time(), 0, 402, model, {}, refused="daily cap reached")
                self.ledger.add(row)
                self._notify(row)
                return 402, json.dumps({"error": {"message": (
                    f"One Roof spending cap reached: ${spent:.2f} of ${self.cfg.cap_usd_day:.2f} today. "
                    "Stop and tell the owner; they can raise the cap in One Roof.")}}).encode()
        body = dict(body)
        body["stream"] = False  # every response must carry usage so the cost is counted
        body.pop("stream_options", None)
        if "openrouter.ai" in self.upstream:
            body["usage"] = {"include": True}
        sub = path[len("/v1"):] if path.startswith("/v1") else path
        t = time.time()
        req = urllib.request.Request(self.upstream + sub, data=json.dumps(body).encode(), method="POST", headers={
            "Authorization": f"Bearer {self._key}", "Content-Type": "application/json",
            "HTTP-Referer": "https://github.com/gaurav8936/oneroof", "X-Title": "One Roof"})
        try:
            with urllib.request.urlopen(req, timeout=300) as r:
                code, raw = r.status, r.read()
        except urllib.error.HTTPError as e:
            code, raw = e.code, e.read()
        except (urllib.error.URLError, TimeoutError, OSError) as e:
            code, raw = 502, json.dumps({"error": {"message": f"One Roof gateway: upstream unreachable ({e})"}}).encode()
        try:
            resp = json.loads(raw)
        except ValueError:
            resp = {}
        row = self._row(t, int((time.time() - t) * 1000), code, str(resp.get("model") or model), resp.get("usage") or {})
        self.ledger.add(row)
        self._notify(row)
        return code, raw

    def _row(self, t: float, ms: int, status: int, model: str, usage: dict, refused: str | None = None) -> dict:
        row = {"ts": round(t, 3), "ms": ms, "status": status, "model": model,
               "prompt_tokens": usage.get("prompt_tokens"), "completion_tokens": usage.get("completion_tokens"),
               "cost": float(usage.get("cost") or 0)}
        if not row["cost"] and (self.cfg.price_in or self.cfg.price_out) and status < 400:
            row["cost"] = round(((usage.get("prompt_tokens") or 0) * self.cfg.price_in
                                 + (usage.get("completion_tokens") or 0) * self.cfg.price_out) / 1e6, 6)
            row["cost_from"] = "price list"
        if refused:
            row["refused"] = refused
        return row

    def _notify(self, row: dict) -> None:
        if self.on_call:
            try:
                self.on_call(row)
            except Exception:
                pass
