#!/usr/bin/env python3
"""Model-routing experiments (LAB-3006, initiative LAB-3003): one step of a system, every request × every model.

  roof experiment validate <experiment.yaml> [--json]
  roof experiment plan <experiment.yaml> [--models a,b] [--repeats N] [--limit-requests N] [--max-usd X] [--json]
  roof experiment run <experiment.yaml> [--out DIR] [--max-usd X] [--repeats N] [--models a,b]
                      [--limit-requests N] [--parallel N] [--dry-run] [--json]
  roof experiment score <run dir> [--max-usd X] [--no-rubric] [--judge MODEL] [--json]
  roof experiment summary <run dir> [--json]
  roof experiment export <run dir> --for-train [--format csv|jsonl|both] [--json]

What it is. An experiment file names four things: the step under test (its system, step and studio task type), the
request set (a JSONL file), the model set and the scoring. `run` sends every request to every model, `repeats` times,
and writes one row per combination (a "cell") to runs.jsonl: the output, input and output tokens, the cost, the
latency, any error and the retries. Every model gets the same prompt: the earlier steps' outputs are frozen in the
file's context (or in each request's own `context`), so any difference comes from the model.

Cost. Prices come live from OpenRouter's public model list before a plan or a run (the cached list is used, and named
as such, only when offline). One test call per model goes first, to confirm access and price. Each cell's cost is the
provider's own figure when it reports one (OpenRouter does), else live price × tokens; both are kept, so the two can
be compared. The budget cap is hard: before each cell the runner reserves that cell's worst case (its prompt plus the
full max_tokens answer) and stops, cleanly, when the next cell could cross the cap. It then reports what finished.

Resume. runs.jsonl is written after every cell. Running the same experiment into the same folder again skips every
cell that already finished with the same prompt; failed cells and cells whose prompt changed are run again.

Scoring. Code checks first, each pass/fail: html_valid, required_sections, prices_from_list, no_placeholders,
length_bounds, or your own (`python: my_checks.py:function`, a path next to the experiment file). Then, if the file
has a rubric, a model judge in judge.py's style (the rubric, the answer, a reasoned reply ending SCORE: n and
VERDICT: PASS|FAIL). The judge is not trusted until its agreement with your own labels is measured (`roof eval judge`).
A cell passes when every check passes and, with a rubric, its score reaches the pass mark. Scores go to scores.jsonl.

Summary and export. `summary` gives each model's pass rate, mean rubric score, total and mean cost, p50/p95 latency,
the quality-versus-cost Pareto front, and the best model for each request; it writes summary.json. `export
--for-train` writes one row per request × model (request id, kind, segment, task type, length; quality, cost, pass)
as train.csv and train.jsonl for Train's router pipeline.

Models. A bare id (`mistralai/mistral-small-3.2-24b-instruct`) or `openrouter/<id>` goes through OpenRouter. A hosted
model goes to its own provider: `hosted/anthropic/<model>`, `hosted/openai/<model>`, `hosted/google/<model>` (priced
from the same OpenRouter list). `mock/<behaviour>` is a free, offline stand-in for trying a file (good, bad, echo).
Keys are the eval engine's: providers.json names a key file per provider (`roof eval providers set openrouter
--key-file PATH`), or the provider's environment variable. A key is read at call time and never printed or stored.

Files. A run folder holds experiment.json (the resolved file), requests.jsonl, preflight.jsonl, runs.jsonl,
scores.jsonl, summary.json and train.csv/train.jsonl. The default folder is <evals data>/experiments/<id>/ (outside
any repo: run files are heavy data). The file is YAML (needs PyYAML, which the eval engine's python has; this command
re-runs itself under it when the system python lacks it) or JSON. The schema is experiments/experiment.schema.json.
Exit codes: 0 done · 2 usage or invalid file · 3 stopped at the budget cap · 6 no key · 7 prices unreachable.
"""
from __future__ import annotations
import os as _os, sys as _sys  # LAB-2219: no bytecode inside the app bundle, here or in any child
_sys.dont_write_bytecode = True
_os.environ["PYTHONDONTWRITEBYTECODE"] = "1"

import csv
import hashlib
import html.parser
import importlib.util
import json
import math
import os
import re
import sys
import threading
import time
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor, FIRST_COMPLETED, wait
from datetime import datetime, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import roof_eval as engine  # noqa: E402  (stdlib only: keys, live prices, redaction)

SCHEMA_PATH = HERE / "experiments" / "experiment.schema.json"
EXPERIMENTS = Path(os.environ.get("ONEROOF_EXPERIMENTS_DIR") or engine.EVALS / "experiments")
TASK_TYPES = ["classify", "extract", "answer-from-source", "plan", "write-section", "generate-html", "critique",
              "summarise"]
OPENROUTER_URL = "https://openrouter.ai/api/v1/chat/completions"
HOSTED = {  # provider → (OpenAI-style chat endpoint or "anthropic", key provider in providers.json)
    "openai": ("https://api.openai.com/v1/chat/completions", "openai"),
    "google": ("https://generativelanguage.googleapis.com/v1beta/openai/chat/completions", "google"),
    "anthropic": ("anthropic", "anthropic"),
}
CHARS_PER_TOKEN = 4          # prompt-size guess for estimates only; real cells record the provider's token counts
JUDGE_OUTPUT_TOKENS = 400
TEST_PROMPT = "Reply with the single word OK."
TEST_MAX_TOKENS = 32
EXIT_BUDGET, EXIT_USAGE = 3, 2


# ── small helpers ──────────────────────────────────────────────────────────────────────────────────────────────────
def now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


class Usage(Exception):
    """A user-facing error: bad flags, an invalid file, a missing key. Carries its exit code."""
    def __init__(self, msg: str, code: int = EXIT_USAGE):
        super().__init__(msg)
        self.code = code


def sha(*parts) -> str:
    h = hashlib.sha256()
    for p in parts:
        h.update(json.dumps(p, sort_keys=True, ensure_ascii=False).encode())
        h.update(b"\x00")
    return h.hexdigest()[:16]


def read_jsonl(p: Path) -> list[dict]:
    rows = []
    if p.exists():
        for line in p.read_text().splitlines():
            line = line.strip()
            if line:
                try:
                    rows.append(json.loads(line))
                except ValueError:
                    pass  # a line cut short by a crash mid-write: the cell is simply run again
    return rows


def append_jsonl(p: Path, row: dict, lock: threading.Lock | None = None) -> None:
    line = json.dumps(row, ensure_ascii=False) + "\n"
    if lock:
        with lock:
            with open(p, "a") as f:
                f.write(line)
                f.flush()
                os.fsync(f.fileno())
    else:
        with open(p, "a") as f:
            f.write(line)
            f.flush()
            os.fsync(f.fileno())


def write_json(p: Path, obj) -> None:
    p.parent.mkdir(parents=True, exist_ok=True)
    tmp = p.with_suffix(p.suffix + ".tmp")
    tmp.write_text(json.dumps(obj, indent=2, sort_keys=True, ensure_ascii=False))
    tmp.replace(p)


def percentile(xs: list[float], q: float) -> float | None:
    """Linear interpolation between closest ranks (numpy's default)."""
    if not xs:
        return None
    s = sorted(xs)
    k = (len(s) - 1) * q
    lo, hi = math.floor(k), math.ceil(k)
    return s[lo] if lo == hi else s[lo] + (s[hi] - s[lo]) * (k - lo)


def mean(xs):
    xs = [x for x in xs if x is not None]
    return sum(xs) / len(xs) if xs else None


def usd(x) -> str:
    return "—" if x is None else (f"${x:.4f}" if x < 1 else f"${x:,.2f}")


# ── loading and the schema ─────────────────────────────────────────────────────────────────────────────────────────
def load_file(path: Path):
    text = path.read_text()
    if path.suffix == ".json":
        return json.loads(text)
    try:
        import yaml
    except ImportError:
        vpy = engine.VPY
        if vpy.exists() and os.environ.get("ONEROOF_EXPERIMENT_REEXEC") != "1":
            os.environ["ONEROOF_EXPERIMENT_REEXEC"] = "1"
            os.execv(str(vpy), [str(vpy), str(Path(__file__).resolve()), *sys.argv[1:]])
        raise Usage("reading YAML needs PyYAML: install the eval engine (roof eval setup) or write the file as .json")
    try:
        return yaml.safe_load(text)
    except yaml.YAMLError as e:
        raise Usage(f"{path}: not valid YAML: {e}")


def schema_errors(value, schema: dict, where: str = "") -> list[str]:
    """The JSON Schema subset the experiment schema uses: type, required, properties, additionalProperties, enum,
    minimum, maximum, minItems, items, pattern, oneOf, minLength. Messages name the field path."""
    errs: list[str] = []
    at = where or "(top)"
    if "oneOf" in schema:
        fits = [s for s in schema["oneOf"] if not schema_errors(value, s, where)]
        if len(fits) != 1:
            kinds = " or ".join(s.get("description") or s.get("type", "?") for s in schema["oneOf"])
            errs.append(f"{at}: must be {kinds}")
        return errs
    t = schema.get("type")
    types = {"object": dict, "array": list, "string": str, "boolean": bool, "null": type(None)}
    if t == "integer":
        ok = isinstance(value, int) and not isinstance(value, bool)
    elif t == "number":
        ok = isinstance(value, (int, float)) and not isinstance(value, bool)
    elif t:
        ok = isinstance(value, types[t])
    else:
        ok = True
    if not ok:
        return [f"{at}: must be {'an' if t in ('object', 'array', 'integer') else 'a'} {t}, got {type(value).__name__}"]
    if "enum" in schema and value not in schema["enum"]:
        errs.append(f"{at}: {value!r} is not one of {', '.join(map(str, schema['enum']))}")
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        if "minimum" in schema and value < schema["minimum"]:
            errs.append(f"{at}: must be at least {schema['minimum']}")
        if "maximum" in schema and value > schema["maximum"]:
            errs.append(f"{at}: must be at most {schema['maximum']}")
    if isinstance(value, str):
        if "minLength" in schema and len(value) < schema["minLength"]:
            errs.append(f"{at}: must not be empty")
        if "pattern" in schema and not re.search(schema["pattern"], value):
            errs.append(f"{at}: {value!r} does not match {schema['pattern']}")
    if isinstance(value, list):
        if "minItems" in schema and len(value) < schema["minItems"]:
            errs.append(f"{at}: needs at least {schema['minItems']} item(s)")
        if "items" in schema:
            for i, v in enumerate(value):
                errs += schema_errors(v, schema["items"], f"{where}[{i}]")
    if isinstance(value, dict):
        for k in schema.get("required", []):
            if k not in value:
                errs.append(f"{at}: missing required field '{k}'")
        props = schema.get("properties", {})
        extra = schema.get("additionalProperties", True)
        for k, v in value.items():
            sub = f"{where}.{k}" if where else k
            if k in props:
                errs += schema_errors(v, props[k], sub)
            elif extra is False:
                errs.append(f"{sub}: unknown field (allowed: {', '.join(props)})")
            elif isinstance(extra, dict):
                errs += schema_errors(v, extra, sub)
    return errs


PLACEHOLDER = re.compile(r"\{\{\s*([a-z_]+)\.([A-Za-z0-9_\-]+)\s*\}\}")


def model_spec(m) -> dict:
    """A model entry (string or {id, label}) → {id, route, provider, price_id}."""
    mid = m["id"] if isinstance(m, dict) else m
    label = m.get("label") if isinstance(m, dict) else None
    if mid.startswith("mock/"):
        return {"id": mid, "route": "mock", "price_id": None, "label": label or mid}
    if mid.startswith("hosted/"):
        prov, _, name = mid.removeprefix("hosted/").partition("/")
        return {"id": mid, "route": "hosted", "provider": prov, "name": name, "price_id": f"{prov}/{name}",
                "label": label or mid}
    name = mid.removeprefix("openrouter/")
    return {"id": mid, "route": "openrouter", "name": name, "price_id": name, "label": label or mid}


def load_experiment(path: str | Path) -> dict:
    """Read, schema-check and resolve an experiment file. Returns the resolved experiment (context files read,
    requests loaded); raises Usage with every problem listed."""
    p = Path(path).expanduser().resolve()
    if not p.is_file():
        raise Usage(f"no experiment file at {p}")
    raw = load_file(p)
    schema = json.loads(SCHEMA_PATH.read_text())
    errs = schema_errors(raw, schema)
    if errs:
        raise Usage(f"{p.name} is not a valid experiment:\n  - " + "\n  - ".join(errs))
    base = p.parent
    exp = json.loads(json.dumps(raw))  # deep copy, JSON types only
    exp["_file"] = str(p)
    problems: list[str] = []

    # frozen context: name → text (from text: or file:)
    ctx = {}
    for name, c in (exp["prompt"].get("context") or {}).items():
        if "text" in c:
            ctx[name] = c["text"]
        else:
            f = (base / c["file"]).resolve()
            if not f.is_file():
                problems.append(f"prompt.context.{name}: no file at {f}")
            else:
                ctx[name] = f.read_text()
    exp["_context"] = ctx

    # requests
    reqs = []
    rspec = exp["requests"]
    if "items" in rspec:   # inline requests (small examples; real sets stay in a JSONL file outside the app bundle)
        rp = Path("requests.items")
        lines = [(n, json.dumps(r)) for n, r in enumerate(rspec["items"], 1)]
    else:
        rp = (base / rspec["path"]).resolve()
        lines = list(enumerate(rp.read_text().splitlines(), 1)) if rp.is_file() else None
    if lines is None:
        problems.append(f"requests.path: no file at {rp}")
    else:
        seen = set()
        for n, line in lines:
            if not line.strip():
                continue
            try:
                r = json.loads(line)
            except ValueError as e:
                problems.append(f"{rp.name} line {n}: not JSON ({e})")
                continue
            for k in ("id", "kind", "text"):
                if not isinstance(r.get(k), str) or not r.get(k):
                    problems.append(f"{rp.name} line {n}: needs a non-empty string '{k}'")
            if "context" in r and not isinstance(r["context"], dict):
                problems.append(f"{rp.name} line {n}: 'context' must be an object of name → text")
            if r.get("id") in seen:
                problems.append(f"{rp.name} line {n}: duplicate id {r.get('id')!r}")
            seen.add(r.get("id"))
            reqs.append(r)
        if not reqs and not problems:
            problems.append(f"{rp.name}: no requests")
    exp["_requests"] = reqs

    # placeholders must resolve for every request
    texts = [exp["prompt"]["template"], exp["prompt"].get("system", "")]
    for t in texts:
        for scope, key in PLACEHOLDER.findall(t):
            if scope == "context":
                missing = [r.get("id") for r in reqs if key not in ctx and key not in (r.get("context") or {})]
                if missing and reqs:
                    problems.append(f"prompt: {{{{context.{key}}}}} has no value for request(s) {', '.join(missing[:5])}"
                                    f" (add prompt.context.{key} or a request context field)")
            elif scope == "request":
                missing = [r.get("id") for r in reqs if key not in r]
                if missing:
                    problems.append(f"prompt: {{{{request.{key}}}}} is missing from request(s) {', '.join(missing[:5])}")
            else:
                problems.append(f"prompt: unknown placeholder {{{{{scope}.{key}}}}} (use request.* or context.*)")

    # models
    ids = [model_spec(m)["id"] for m in exp["models"]]
    if len(set(ids)) != len(ids):
        problems.append("models: a model is listed twice")
    for s in map(model_spec, exp["models"]):
        if s["route"] == "hosted" and s.get("provider") not in HOSTED:
            problems.append(f"models: {s['id']}: hosted provider must be one of {', '.join(HOSTED)}")

    # checks
    for i, c in enumerate(exp.get("scoring", {}).get("checks", [])):
        if c["name"] == "custom":
            if not c.get("python") or ":" not in c["python"]:
                problems.append(f"scoring.checks[{i}]: a custom check needs python: <file.py>:<function>")
            elif not (base / c["python"].split(":")[0]).is_file():
                problems.append(f"scoring.checks[{i}]: no file {c['python'].split(':')[0]} next to the experiment")
        elif c["name"] not in CHECKS:
            problems.append(f"scoring.checks[{i}]: unknown check {c['name']!r} (built in: {', '.join(CHECKS)}, or custom)")
        if c["name"] == "prices_from_list":
            src = c.get("price_list", "context.price_list")
            if not src.startswith("context.") or src.split(".", 1)[1] not in ctx:
                problems.append(f"scoring.checks[{i}]: price_list {src!r} must name a frozen context entry")
            else:
                try:
                    if not parse_price_list(ctx[src.split('.', 1)[1]]):
                        problems.append(f"scoring.checks[{i}]: the price list {src} has no prices")
                except ValueError as e:
                    problems.append(f"scoring.checks[{i}]: {e}")
    rub = exp.get("scoring", {}).get("rubric")
    if rub and not (rub.get("text") or rub.get("file")):
        problems.append("scoring.rubric: needs text or file")
    if rub and rub.get("file"):
        f = (base / rub["file"]).resolve()
        if f.is_file():
            rub["text"] = f.read_text()
        else:
            problems.append(f"scoring.rubric.file: no file at {f}")
    if problems:
        raise Usage(f"{p.name} is not a valid experiment:\n  - " + "\n  - ".join(problems))
    return exp


def render(template: str, req: dict, ctx: dict) -> str:
    def sub(m):
        scope, key = m.group(1), m.group(2)
        if scope == "request":
            return str(req.get(key, ""))
        return str((req.get("context") or {}).get(key, ctx.get(key, "")))
    return PLACEHOLDER.sub(sub, template)


def messages_for(exp: dict, req: dict) -> list[dict]:
    msgs = []
    if exp["prompt"].get("system"):
        msgs.append({"role": "system", "content": render(exp["prompt"]["system"], req, exp["_context"])})
    msgs.append({"role": "user", "content": render(exp["prompt"]["template"], req, exp["_context"])})
    return msgs


def gen_of(exp: dict) -> dict:
    g = exp.get("generation") or {}
    return {"max_tokens": int(g.get("max_tokens", 2000)), "temperature": float(g.get("temperature", 0.0)),
            "retries": int(g.get("retries", 2)), "timeout": int(g.get("timeout", 180))}


# ── prices ─────────────────────────────────────────────────────────────────────────────────────────────────────────
def live_prices(offline_ok: bool = True) -> dict:
    """OpenRouter's public price list, fetched now. Offline: the last saved list, marked stale."""
    try:
        doc = engine.refresh_prices()
        doc["live"] = True
        return doc
    except (OSError, ValueError, KeyError) as e:
        doc = engine.read_json(engine.PRICES, {})
        if not doc or not offline_ok:
            raise Usage(f"could not reach {engine.PRICE_SOURCE} ({e}) and no saved price list", 7)
        doc["live"] = False
        return doc


def prices_for(exp: dict) -> dict:
    """Live prices, unless every model (and the judge) is a free mock/ stand-in: then no network at all."""
    rub = (exp.get("scoring") or {}).get("rubric")
    ids = [model_spec(m)["id"] for m in exp["models"]] + ([rub["judge_model"]] if rub else [])
    if all(i.startswith("mock/") for i in ids):
        return {"source": "none needed (mock models only)", "checked": now(), "live": True, "models": {}}
    return live_prices()


def price_of(spec: dict, prices: dict) -> dict | None:
    if spec["route"] == "mock":
        return {"input": 0.0, "output": 0.0, "matched": "mock (free)"}
    p = engine.price_for(spec["price_id"], prices)
    return p


def cost_of(price: dict | None, tin: int, tout: int) -> float | None:
    if price is None:
        return None
    return tin * price["input"] / 1e6 + tout * price["output"] / 1e6


# ── model clients ──────────────────────────────────────────────────────────────────────────────────────────────────
class ModelError(Exception):
    def __init__(self, msg: str, retryable: bool = False):
        super().__init__(msg)
        self.retryable = retryable


def provider_key(provider: str) -> str:
    k = engine.read_key(provider) or os.environ.get(engine.PROVIDER_ENV.get(provider, ""), "")
    if not k:
        raise Usage(f"no key for {provider}: roof eval providers set {provider} --key-file PATH", 6)
    return k


def _post(url: str, body: dict, headers: dict, timeout: int) -> dict:
    req = urllib.request.Request(url, data=json.dumps(body).encode(), headers={"Content-Type": "application/json",
                                                                              **headers}, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        detail = e.read().decode(errors="replace")[:400]
        raise ModelError(engine.redact(f"HTTP {e.code}: {detail}"), retryable=e.code in (408, 409, 425, 429) or e.code >= 500)
    except (urllib.error.URLError, TimeoutError, OSError) as e:
        raise ModelError(engine.redact(f"network: {e}"), retryable=True)
    except ValueError as e:
        raise ModelError(f"bad JSON from provider: {e}", retryable=True)


class HTTPClient:
    """OpenRouter (OpenAI-style, with its own usage cost), OpenAI and Google (OpenAI-style), Anthropic (messages)."""

    def complete(self, spec: dict, messages: list[dict], max_tokens: int, temperature: float, timeout: int) -> dict:
        if spec["route"] == "mock":
            return MockClient().complete(spec, messages, max_tokens, temperature, timeout)
        if spec["route"] == "openrouter" or HOSTED[spec["provider"]][0] != "anthropic":
            if spec["route"] == "openrouter":
                url, key = OPENROUTER_URL, provider_key("openrouter")
                body = {"model": spec["name"], "messages": messages, "max_tokens": max_tokens,
                        "temperature": temperature, "usage": {"include": True}}
                headers = {"Authorization": f"Bearer {key}", "X-Title": "One Roof experiments",
                           "HTTP-Referer": "https://github.com/gaurav8936/oneroof"}
            else:
                url, prov = HOSTED[spec["provider"]]
                key = provider_key(prov)
                cap_field = "max_completion_tokens" if spec["provider"] == "openai" else "max_tokens"
                body = {"model": spec["name"], "messages": messages, cap_field: max_tokens}
                if temperature is not None:
                    body["temperature"] = temperature
                headers = {"Authorization": f"Bearer {key}"}
            d = _post(url, body, headers, timeout)
            if d.get("error"):
                raise ModelError(engine.redact(str(d["error"])[:400]), retryable=True)
            ch = (d.get("choices") or [{}])[0]
            u = d.get("usage") or {}
            text = (ch.get("message") or {}).get("content") or ""
            tin, tout = int(u.get("prompt_tokens") or 0), int(u.get("completion_tokens") or 0)
            reasoning = int(((u.get("completion_tokens_details") or {}).get("reasoning_tokens")) or 0)
            hidden = int(u.get("total_tokens") or 0) - tin - tout
            if hidden > 0:   # Google's OpenAI-style usage leaves thinking out of completion_tokens but bills it as output
                tout, reasoning = tout + hidden, reasoning + hidden
            return {"text": text, "input_tokens": tin, "output_tokens": tout, "reasoning_tokens": reasoning,
                    "provider_cost": u.get("cost"), "finish_reason": ch.get("finish_reason"),
                    "served_by": d.get("provider") or d.get("model")}
        key = provider_key("anthropic")
        system = "\n\n".join(m["content"] for m in messages if m["role"] == "system")
        body = {"model": spec["name"], "max_tokens": max_tokens, "temperature": temperature,
                "messages": [m for m in messages if m["role"] != "system"]}
        if system:
            body["system"] = system
        d = _post("https://api.anthropic.com/v1/messages", body,
                  {"x-api-key": key, "anthropic-version": "2023-06-01"}, timeout)
        u = d.get("usage") or {}
        text = "".join(b.get("text", "") for b in d.get("content") or [] if b.get("type") == "text")
        return {"text": text, "input_tokens": int(u.get("input_tokens") or 0),
                "output_tokens": int(u.get("output_tokens") or 0), "reasoning_tokens": 0, "provider_cost": None,
                "finish_reason": d.get("stop_reason"), "served_by": "anthropic"}


class MockClient:
    """Free and offline. mock/good writes a tidy page from the request; mock/bad leaves placeholders and broken
    tags; mock/echo returns the prompt; mock/judge answers like a judge. Token counts are chars/4."""

    def complete(self, spec, messages, max_tokens, temperature, timeout):
        prompt = messages[-1]["content"]
        kind = spec["id"].split("/", 1)[1]
        if kind == "echo":
            text = prompt
        elif kind == "judge":
            text = "The answer covers the brief.\nSCORE: 80\nVERDICT: PASS"
        elif kind == "bad":
            text = "<html><body><h1>Proposal for [Client Name]</h1><p>TODO: pricing $99,999<div></body></html>"
        else:
            secs = re.findall(r"^- (.+)$", prompt, re.M)[:8] or ["Summary"]
            body = "".join(f"<h2>{s.strip()}</h2><p>Section text for {s.strip().lower()}.</p>" for s in secs)
            text = f"<!doctype html><html><head><title>Proposal</title></head><body><h1>Proposal</h1>{body}</body></html>"
        tin = max(1, sum(len(m["content"]) for m in messages) // CHARS_PER_TOKEN)
        tout = min(max_tokens, max(1, len(text) // CHARS_PER_TOKEN))
        return {"text": text, "input_tokens": tin, "output_tokens": tout, "reasoning_tokens": 0,
                "provider_cost": None, "finish_reason": "stop", "served_by": "mock"}


def call_with_retries(client, spec, messages, gen) -> tuple[dict | None, str | None, int, float]:
    """→ (result, error, retries, latency seconds of the last attempt)."""
    retries, err, t0 = 0, None, time.monotonic()
    for attempt in range(gen["retries"] + 1):
        t0 = time.monotonic()
        try:
            res = client.complete(spec, messages, gen["max_tokens"], gen["temperature"], gen["timeout"])
            return res, None, retries, time.monotonic() - t0
        except ModelError as e:
            err = str(e)
            if not e.retryable or attempt == gen["retries"]:
                break
            retries += 1
            time.sleep(min(20, 2 ** attempt * float(os.environ.get("ONEROOF_EXPERIMENT_BACKOFF", "2"))))
    return None, err, retries, time.monotonic() - t0


# ── plan ───────────────────────────────────────────────────────────────────────────────────────────────────────────
def apply_overrides(exp: dict, o: dict) -> dict:
    if o.get("models"):
        wanted = [m.strip() for m in o["models"].split(",") if m.strip()]
        known = {model_spec(m)["id"]: m for m in exp["models"]}
        exp["models"] = [known.get(w, w) for w in wanted]
    if o.get("repeats"):
        exp["repeats"] = int(o["repeats"])
    if o.get("limit_requests"):
        exp["_requests"] = exp["_requests"][: int(o["limit_requests"])]
    if o.get("max_usd"):
        exp.setdefault("budget", {})["max_usd"] = float(o["max_usd"])
    return exp


def plan(exp: dict, prices: dict) -> dict:
    """The grid and its cost range, from live prices. No model calls."""
    gen = gen_of(exp)
    reqs, repeats = exp["_requests"], int(exp.get("repeats", 1))
    est = (exp.get("budget") or {}).get("expected_output_tokens") or [max(1, gen["max_tokens"] // 4), gen["max_tokens"]]
    tin = [max(1, sum(len(m["content"]) for m in messages_for(exp, r)) // CHARS_PER_TOKEN) for r in reqs]
    rub = (exp.get("scoring") or {}).get("rubric")
    judge = model_spec(rub["judge_model"]) if rub else None
    rows, lo_total, hi_total, unknown = [], 0.0, 0.0, []
    for s in map(model_spec, exp["models"]):
        p = price_of(s, prices)
        if p is None:
            unknown.append(s["id"])
            rows.append({"model": s["id"], "price": None, "cells": len(reqs) * repeats, "low": None, "high": None})
            continue
        lo = sum(cost_of(p, t, est[0]) for t in tin) * repeats + cost_of(p, len(TEST_PROMPT) // 4 + 10, TEST_MAX_TOKENS)
        hi = sum(cost_of(p, t, gen["max_tokens"]) for t in tin) * repeats + cost_of(p, 20, TEST_MAX_TOKENS)
        lo_total, hi_total = lo_total + lo, hi_total + hi
        rows.append({"model": s["id"], "price": {"input_per_m": p["input"], "output_per_m": p["output"],
                                                 "matched": p.get("matched")},
                     "cells": len(reqs) * repeats, "low": round(lo, 6), "high": round(hi, 6)})
    judge_row = None
    if judge:
        jp = price_of(judge, prices)
        n = len(reqs) * repeats * len(exp["models"])
        rub_tok = len(rub.get("text", "")) // CHARS_PER_TOKEN + 200
        if jp is None:
            unknown.append(judge["id"])
        else:
            jlo = n * cost_of(jp, rub_tok + mean(tin) + est[0], JUDGE_OUTPUT_TOKENS // 2)
            jhi = n * cost_of(jp, rub_tok + max(tin) + gen["max_tokens"], JUDGE_OUTPUT_TOKENS)
            lo_total, hi_total = lo_total + jlo, hi_total + jhi
            judge_row = {"model": judge["id"], "calls": n, "low": round(jlo, 6), "high": round(jhi, 6),
                         "price": {"input_per_m": jp["input"], "output_per_m": jp["output"]}}
    cap = (exp.get("budget") or {}).get("max_usd")
    fits = None if unknown or cap is None else ("fits" if hi_total <= cap else ("may exceed" if lo_total <= cap
                                                                                 else "exceeds"))
    return {"experiment": exp.get("id"), "file": exp.get("_file"), "task_type": exp["system"]["task_type"],
            "requests": len(reqs), "models": len(exp["models"]), "repeats": repeats,
            "cells": len(reqs) * len(exp["models"]) * repeats, "input_tokens_per_request": tin,
            "output_tokens_assumed": {"low": est[0], "high": gen["max_tokens"]}, "per_model": rows,
            "judge": judge_row, "estimate_usd": {"low": round(lo_total, 6), "high": round(hi_total, 6)},
            "max_usd": cap, "budget": fits, "unpriced": unknown,
            "prices": {"source": prices.get("source"), "checked": prices.get("checked"), "live": prices.get("live")}}


def plan_text(pl: dict) -> str:
    lines = [f"experiment {pl['experiment']} · step type {pl['task_type']}",
             f"grid: {pl['requests']} requests × {pl['models']} models × {pl['repeats']} repeats = {pl['cells']} cells",
             f"prices: {pl['prices']['source']} · checked {pl['prices']['checked']}"
             + ("" if pl["prices"]["live"] else "  (OFFLINE: last saved list)"),
             f"answer length assumed: {pl['output_tokens_assumed']['low']}–{pl['output_tokens_assumed']['high']} tokens"
             f" · prompt ≈ {min(pl['input_tokens_per_request'] or [0])}–{max(pl['input_tokens_per_request'] or [0])} tokens",
             "", f"{'model':<52} {'in $/M':>8} {'out $/M':>8} {'cells':>6} {'low':>10} {'high':>10}"]
    for r in pl["per_model"]:
        p = r["price"]
        lines.append(f"{r['model']:<52} {p['input_per_m'] if p else '?':>8} {p['output_per_m'] if p else '?':>8} "
                     f"{r['cells']:>6} {usd(r['low']):>10} {usd(r['high']):>10}")
    if pl["judge"]:
        j = pl["judge"]
        lines.append(f"{'judge: ' + j['model']:<52} {j['price']['input_per_m']:>8} {j['price']['output_per_m']:>8} "
                     f"{j['calls']:>6} {usd(j['low']):>10} {usd(j['high']):>10}")
    e = pl["estimate_usd"]
    lines += ["", f"estimate (incl. one test call per model): {usd(e['low'])} – {usd(e['high'])}"]
    if pl["unpriced"]:
        lines.append(f"NO PRICE for {', '.join(pl['unpriced'])}: not on OpenRouter's list; the run refuses unpriced models")
    if pl["max_usd"] is not None:
        lines.append(f"budget cap {usd(pl['max_usd'])}: {pl['budget'] or 'unknown (unpriced models)'}"
                     + ("  (the run stops cleanly at the cap)" if pl["budget"] != "fits" else ""))
    return "\n".join(lines)


# ── run ────────────────────────────────────────────────────────────────────────────────────────────────────────────
def default_out(exp: dict) -> Path:
    return EXPERIMENTS / re.sub(r"[^A-Za-z0-9_.-]", "-", exp["id"])


def cell_id(rid: str, model: str, rep: int) -> str:
    return f"{rid}|{model}|r{rep}"


def done_cells(rows: list[dict]) -> dict[str, dict]:
    """Latest finished (no error) row per cell; a later row for the same cell replaces an earlier one."""
    d = {}
    for r in rows:
        if r.get("kind") == "cell" and not r.get("error"):
            d[r["cell"]] = r
    return d


def spent_of(run_dir: Path) -> float:
    total = 0.0
    for name in ("preflight.jsonl", "runs.jsonl"):
        total += sum(r.get("cost_usd") or 0.0 for r in read_jsonl(run_dir / name))
    return total


def save_run_inputs(exp: dict, out: Path) -> None:
    out.mkdir(parents=True, exist_ok=True)
    keep = {k: v for k, v in exp.items() if not k.startswith("_")}
    keep.update({"_file": exp["_file"], "_context": exp["_context"], "_saved": now()})
    write_json(out / "experiment.json", keep)
    with open(out / "requests.jsonl", "w") as f:
        for r in exp["_requests"]:
            f.write(json.dumps(r, ensure_ascii=False) + "\n")


def run(exp: dict, out: Path, client, prices: dict, parallel: int = 1, dry_run: bool = False,
        log=lambda s: None) -> dict:
    """Run the grid into out/. Returns a report. Never exceeds budget.max_usd: each cell reserves its worst case."""
    gen = gen_of(exp)
    reqs, repeats = exp["_requests"], int(exp.get("repeats", 1))
    specs = [model_spec(m) for m in exp["models"]]
    cap = float((exp.get("budget") or {}).get("max_usd", float("inf")))
    priced = {s["id"]: price_of(s, prices) for s in specs}
    unpriced = [m for m, p in priced.items() if p is None]
    if unpriced:
        raise Usage(f"no live price for {', '.join(unpriced)}: not on OpenRouter's list (check the id at "
                    f"{engine.PRICE_SOURCE}); the runner never runs a model it cannot price")

    out.mkdir(parents=True, exist_ok=True)
    runs_p, pre_p = out / "runs.jsonl", out / "preflight.jsonl"
    finished = done_cells(read_jsonl(runs_p))
    todo = []
    for s in specs:
        for r in reqs:
            msgs = messages_for(exp, r)
            psha = sha(msgs, gen["max_tokens"], gen["temperature"])
            for rep in range(1, repeats + 1):
                c = cell_id(r["id"], s["id"], rep)
                if c in finished and finished[c].get("prompt_sha") == psha:
                    continue
                todo.append((s, r, rep, msgs, psha))
    total = len(reqs) * len(specs) * repeats
    spent0 = spent_of(out)
    report = {"experiment": exp["id"], "out": str(out), "cells_total": total, "cells_already_done": total - len(todo),
              "cells_to_run": len(todo), "max_usd": None if cap == float("inf") else cap, "spent_before": round(spent0, 6),
              "prices": {"source": prices.get("source"), "checked": prices.get("checked"), "live": prices.get("live")}}
    if dry_run:
        worst = sum(cost_of(priced[s["id"]], max(1, sum(len(m["content"]) for m in msgs) // CHARS_PER_TOKEN),
                            gen["max_tokens"]) for s, r, rep, msgs, _ in todo)
        report.update({"dry_run": True, "worst_case_usd": round(worst, 6),
                       "first_prompt": todo[0][3] if todo else None,
                       "would_run": [cell_id(r["id"], s["id"], rep) for s, r, rep, _, _ in todo]})
        return report
    save_run_inputs(exp, out)

    lock = threading.Lock()
    state = {"spent": spent0, "reserved": 0.0, "done": 0, "errors": 0, "stopped": None}

    # one test call per model that still has cells to run, before the batch (access + price check)
    tested, skip_models = {r["model"] for r in read_jsonl(pre_p) if r.get("ok")}, set()
    for s in specs:
        if s["id"] in tested or not any(t[0]["id"] == s["id"] for t in todo):
            continue
        p = priced[s["id"]]
        worst = cost_of(p, 40, TEST_MAX_TOKENS)
        if state["spent"] + worst > cap:
            state["stopped"] = "budget"
            break
        res, err, retries, lat = call_with_retries(client, s, [{"role": "user", "content": TEST_PROMPT}],
                                                   dict(gen, max_tokens=TEST_MAX_TOKENS, retries=1))
        row = {"kind": "preflight", "model": s["id"], "ok": err is None, "error": err, "latency_s": round(lat, 3),
               "ts": now()}
        if res:
            comp = cost_of(p, res["input_tokens"], res["output_tokens"])
            row.update({"input_tokens": res["input_tokens"], "output_tokens": res["output_tokens"],
                        "provider_cost_usd": res["provider_cost"], "computed_cost_usd": comp,
                        "cost_usd": res["provider_cost"] if res["provider_cost"] is not None else comp,
                        "reply": (res["text"] or "")[:80]})
            state["spent"] += row["cost_usd"]
        append_jsonl(pre_p, row)
        log(f"test call {s['id']}: {'ok' if err is None else 'FAILED: ' + err} {usd(row.get('cost_usd'))}")
        if err is not None:
            skip_models.add(s["id"])
    todo = [t for t in todo if t[0]["id"] not in skip_models]
    report["models_failed_test_call"] = sorted(skip_models)

    def worst_case(t):
        s, r, rep, msgs, _ = t
        tin = max(1, sum(len(m["content"]) for m in msgs) // CHARS_PER_TOKEN)
        # the provider may count more tokens than chars/4 guesses: pad the prompt by half for the reservation
        return cost_of(priced[s["id"]], int(tin * 1.5) + 50, gen["max_tokens"])

    def do_cell(t, reserve):
        s, r, rep, msgs, psha = t
        started = now()
        res, err, retries, lat = call_with_retries(client, s, msgs, gen)
        row = {"kind": "cell", "cell": cell_id(r["id"], s["id"], rep), "request_id": r["id"], "request_kind": r.get("kind"),
               "segment": r.get("segment"), "model": s["id"], "repeat": rep, "task_type": exp["system"]["task_type"],
               "prompt_sha": psha, "started": started, "ts": now(), "latency_s": round(lat, 3), "retries": retries,
               "error": err, "output": None, "input_tokens": 0, "output_tokens": 0, "cost_usd": 0.0}
        if res:
            comp = cost_of(priced[s["id"]], res["input_tokens"], res["output_tokens"])
            row.update({"output": res["text"], "input_tokens": res["input_tokens"], "output_tokens": res["output_tokens"],
                        "reasoning_tokens": res.get("reasoning_tokens", 0), "finish_reason": res.get("finish_reason"),
                        "served_by": res.get("served_by"), "provider_cost_usd": res["provider_cost"],
                        "computed_cost_usd": round(comp, 8),
                        "cost_usd": res["provider_cost"] if res["provider_cost"] is not None else round(comp, 8),
                        "cost_source": "provider" if res["provider_cost"] is not None else "price × tokens"})
            if not (res["text"] or "").strip():
                row["error"] = f"empty answer (finish_reason {res.get('finish_reason')})"
        append_jsonl(runs_p, row, lock)
        with lock:
            state["reserved"] -= reserve
            state["spent"] += row["cost_usd"] or 0.0
            state["done"] += 1
            state["errors"] += 1 if row["error"] else 0
        log(f"{row['cell']}: {'ERROR ' + row['error'] if row['error'] else 'ok'} · {row['input_tokens']}→"
            f"{row['output_tokens']} tok · {usd(row['cost_usd'])} · {row['latency_s']}s")
        return row

    if state["stopped"] is None:
        with ThreadPoolExecutor(max_workers=max(1, parallel)) as pool:
            pending, queue = set(), list(todo)
            while queue or pending:
                while queue and len(pending) < max(1, parallel):
                    w = worst_case(queue[0])
                    with lock:
                        if state["spent"] + state["reserved"] + w > cap:
                            state["stopped"] = "budget"
                            break
                        state["reserved"] += w
                    pending.add(pool.submit(do_cell, queue.pop(0), w))
                if state["stopped"]:
                    queue = []
                if pending:
                    finished_now, pending = wait(pending, return_when=FIRST_COMPLETED)
                    for f in finished_now:
                        f.result()
    report.update({"cells_run": state["done"], "cells_with_errors": state["errors"],
                   "cells_not_run": len(todo) - state["done"], "spent_this_run": round(state["spent"] - spent0, 6),
                   "spent_total": round(state["spent"], 6), "stopped": state["stopped"],
                   "cells_done_total": len(done_cells(read_jsonl(runs_p)))})
    return report


def run_text(r: dict) -> str:
    if r.get("dry_run"):
        lines = [f"DRY RUN · {r['experiment']} → {r['out']}",
                 f"cells: {r['cells_total']} total · {r['cells_already_done']} already done · {r['cells_to_run']} to run",
                 f"worst case for the cells to run: {usd(r['worst_case_usd'])} (every answer at max_tokens)"
                 + (f" · cap {usd(r['max_usd'])}" if r["max_usd"] is not None else "")]
        lines += [f"  {c}" for c in r["would_run"][:20]] + ([f"  … and {len(r['would_run']) - 20} more"]
                                                          if len(r["would_run"]) > 20 else [])
        if r.get("first_prompt"):
            lines += ["", "first prompt (as sent):"] + [f"  [{m['role']}] {m['content'][:600]}" for m in r["first_prompt"]]
        return "\n".join(lines)
    lines = [f"{r['experiment']} → {r['out']}",
             f"cells: {r['cells_done_total']}/{r['cells_total']} done · this run {r['cells_run']} "
             f"({r['cells_with_errors']} with errors) · not run {r['cells_not_run']}",
             f"cost: this run {usd(r['spent_this_run'])} · total {usd(r['spent_total'])}"
             + (f" of cap {usd(r['max_usd'])}" if r["max_usd"] is not None else "")]
    if r.get("models_failed_test_call"):
        lines.append(f"skipped (test call failed): {', '.join(r['models_failed_test_call'])}")
    if r["stopped"] == "budget":
        lines.append("STOPPED at the budget cap: the next cell could have crossed it. Raise --max-usd and run again "
                     "to finish (finished cells are kept).")
    return "\n".join(lines)


# ── code checks ────────────────────────────────────────────────────────────────────────────────────────────────────
FENCE = re.compile(r"```(?:html|HTML)?\s*\n(.*?)```", re.S)
VOID = {"area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr", "param"}
OPTIONAL_END = {"p", "li", "dt", "dd", "tr", "td", "th", "thead", "tbody", "tfoot", "option", "colgroup", "caption",
                "head", "body", "html", "rt", "rp", "optgroup"}


def answer_html(text: str) -> str:
    """The HTML in an answer: the first ```html fence if the model wrapped it, else the whole answer."""
    m = FENCE.search(text or "")
    return m.group(1) if m else (text or "")


def visible_text(h: str) -> str:
    h = re.sub(r"(?is)<(script|style)\b.*?</\1>", " ", h)
    return re.sub(r"\s+", " ", re.sub(r"<[^>]+>", " ", h)).strip()


class _Tags(html.parser.HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.stack, self.problems, self.tags, self.headings, self.ids = [], [], [], [], []
        self._h = None

    def handle_starttag(self, tag, attrs):
        self.tags.append(tag)
        a = dict(attrs)
        for k in ("id", "data-section"):
            if a.get(k):
                self.ids.append(a[k])
        if re.fullmatch(r"h[1-6]", tag):
            self._h = [tag, ""]
        if tag not in VOID:
            self.stack.append(tag)

    def handle_startendtag(self, tag, attrs):
        self.tags.append(tag)

    def handle_endtag(self, tag):
        if tag in VOID:
            return
        if self._h and tag == self._h[0]:
            self.headings.append(self._h[1].strip())
            self._h = None
        if tag not in self.stack:
            self.problems.append(f"</{tag}> closes nothing")
            return
        while self.stack and self.stack[-1] != tag:
            t = self.stack.pop()
            if t not in OPTIONAL_END:
                self.problems.append(f"<{t}> not closed before </{tag}>")
        self.stack.pop()

    def handle_data(self, data):
        if self._h is not None:
            self._h[1] += data


def parse_html(h: str) -> _Tags:
    p = _Tags()
    p.feed(h)
    p.close()
    return p


def check_html_valid(output: str, cfg: dict, ctx: dict) -> tuple[bool, str]:
    h = answer_html(output)
    p = parse_html(h)
    left = [t for t in p.stack if t not in OPTIONAL_END]
    problems = p.problems + [f"<{t}> never closed" for t in left]
    if not p.tags:
        problems.append("no HTML tags at all")
    if cfg.get("require_document", True):
        for t in ("html", "body"):
            if t not in p.tags:
                problems.append(f"no <{t}> element")
    return (not problems, "parses" if not problems else "; ".join(problems[:5]))


def _norm(s: str) -> str:
    return re.sub(r"[^a-z0-9]+", " ", s.lower()).strip()


def check_required_sections(output: str, cfg: dict, ctx: dict) -> tuple[bool, str]:
    """Each section must be a heading (h1–h6 or a Markdown #) whose text contains the name, or an element id /
    data-section equal to it (case and punctuation ignored)."""
    h = answer_html(output)
    p = parse_html(h)
    heads = [_norm(x) for x in p.headings] + [_norm(x) for x in re.findall(r"(?m)^#{1,6}\s+(.+)$", h)]
    ids = {_norm(x) for x in p.ids}
    missing = []
    for sec in cfg.get("sections", []):
        n = _norm(sec)
        if n not in ids and not any(n in hd for hd in heads):
            missing.append(sec)
    return (not missing, "all present" if not missing else "missing: " + ", ".join(missing))


MONEY = re.compile(r"(?:US\$|\$|USD\s?|€|£)\s?(\d{1,3}(?:,\d{3})+(?:\.\d{1,2})?|\d+(?:\.\d{1,2})?)(\s?[kKmM]\b)?")


def parse_price_list(text: str) -> dict[str, float]:
    """A price list as JSON ({item: price} or [{item, price}]) or CSV/lines 'item,price' (header optional)."""
    t = text.strip()
    if t.startswith("{") or t.startswith("["):
        d = json.loads(t)
        if isinstance(d, dict):
            return {k: float(v) for k, v in d.items()}
        return {str(r.get("item") or r.get("name")): float(r["price"]) for r in d}
    out = {}
    for row in csv.reader(t.splitlines()):
        if len(row) < 2:
            continue
        try:
            out[row[0].strip()] = float(re.sub(r"[^\d.\-]", "", row[-1]))
        except ValueError:
            continue  # the header row
    if not out:
        raise ValueError("price list: no 'item,price' rows found")
    return out


def amounts_in(text: str) -> list[float]:
    vals = []
    for num, suffix in MONEY.findall(text):
        v = float(num.replace(",", ""))
        if suffix.strip().lower() == "k":
            v *= 1000
        elif suffix.strip().lower() == "m":
            v *= 1_000_000
        vals.append(v)
    return vals


def check_prices_from_list(output: str, cfg: dict, ctx: dict) -> tuple[bool, str]:
    """Every money amount in the answer must be a list price; with allow_quantities, a whole multiple (≤ max_quantity)
    of one; with allow_totals, the sum of some of the amounts quoted (discounts subtracted); with allow_request_amounts
    (default on), an amount the request itself names (the customer's budget). min_prices: at least that many amounts."""
    name = cfg.get("price_list", "context.price_list").split(".", 1)[1]
    plist = parse_price_list(ctx[name])
    negative = {round(-p, 2) for p in plist.values() if p < 0}          # discounts, quoted as $500 or -$500
    prices = sorted({abs(p) for p in plist.values()})
    h = answer_html(output)
    found = amounts_in(visible_text(h))
    # a pricing table often drops the symbol ("Price (USD)" | 1,900): a cell that is only a number is an amount too
    for cell in re.findall(r"(?is)<t[dh]\b[^>]*>(.*?)</t[dh]>", h):
        c = visible_text(cell).strip()
        if re.fullmatch(r"-?\s?\d{1,3}(?:,\d{3})+(?:\.\d{1,2})?|-?\s?\d{3,}(?:\.\d{1,2})?", c):
            found.append(abs(float(re.sub(r"[^\d.]", "", c))))
    q = int(cfg.get("max_quantity", 100)) if cfg.get("allow_quantities", True) else 1
    ok_vals = {round(p * k, 2) for p in prices for k in range(1, q + 1)}
    base = sorted({round(a, 2) for a in found if round(a, 2) in ok_vals})
    if cfg.get("allow_totals", True) and 1 < len(base) <= 14:
        # a total (or subtotal) is the sum of some of the quoted amounts, discounts subtracted
        signed = [-a if a in negative else a for a in base]
        for mask in range(1, 1 << len(signed)):
            ok_vals.add(round(sum(v for i, v in enumerate(signed) if mask >> i & 1), 2))
    if cfg.get("allow_request_amounts", True):   # the customer's own budget, quoted back, is not a price
        ok_vals |= {round(a, 2) for a in amounts_in(ctx.get("_request_text", ""))}
    bad = sorted({a for a in found if round(a, 2) not in ok_vals})
    need = int(cfg.get("min_prices", 1))
    if len(found) < need:
        return False, f"{len(found)} price(s) quoted; at least {need} expected"
    return (not bad, f"{len(found)} amounts, all from the list" if not bad
            else "not on the price list: " + ", ".join(f"${b:,.2f}" for b in bad[:6]))


PLACEHOLDERS = [r"\bTODO\b", r"\bTBD\b", r"\bTBA\b", r"\bFIXME\b", r"\bXXX+\b", r"lorem ipsum", r"\[(?:insert|your|client|"
                r"company|customer|name|date|amount|price)[^\]]{0,40}\]", r"\{\{[^}]{0,40}\}\}", r"<(?:insert|placeholder)[^>]*>",
                r"\byour company name\b", r"\bplaceholder\b"]


def check_no_placeholders(output: str, cfg: dict, ctx: dict) -> tuple[bool, str]:
    pats = PLACEHOLDERS + list(cfg.get("extra_patterns", []))
    hits = []
    for pat in pats:
        m = re.search(pat, output or "", re.I)
        if m:
            hits.append(m.group(0)[:40])
    return (not hits, "none" if not hits else "found: " + ", ".join(repr(h) for h in hits[:5]))


def check_length_bounds(output: str, cfg: dict, ctx: dict) -> tuple[bool, str]:
    """Bounds on the visible text (tags stripped) by default; unit chars or words."""
    t = visible_text(answer_html(output)) if cfg.get("text_only", True) else (output or "")
    unit = cfg.get("unit", "words")
    n = len(t.split()) if unit == "words" else len(t)
    lo, hi = cfg.get("min", 0), cfg.get("max", float("inf"))
    return (lo <= n <= hi, f"{n} {unit} (bounds {lo}–{hi if hi != float('inf') else '∞'})")


def label_of(output: str, cfg: dict) -> str:
    """A short answer as a label: trimmed, outer quotes, backticks and a final full stop removed; lower case unless
    case_sensitive."""
    t = (output or "").strip().strip("`").strip().strip("\"'").strip().rstrip(".").strip()
    return t if cfg.get("case_sensitive") else t.lower()


def check_one_of(output: str, cfg: dict, ctx: dict) -> tuple[bool, str]:
    """LAB-3008 · the answer is exactly one of `labels` (a validity check by default: anything else is not a usable
    answer, so it counts as invalid, not as a wrong label)."""
    labels = [x if cfg.get("case_sensitive") else x.lower() for x in cfg.get("labels", [])]
    got = label_of(output, cfg)
    return (got in labels, f"{got[:40]!r} is one of the labels" if got in labels else f"{got[:40]!r} is not one of {labels}")


def check_equals_field(output: str, cfg: dict, ctx: dict) -> tuple[bool, str]:
    """LAB-3008 · the answer equals the request's own field (`field`, e.g. the expected kind)."""
    want = str((ctx.get("_request") or {}).get(cfg.get("field", "expected"), ""))
    want = want if cfg.get("case_sensitive") else want.lower()
    got = label_of(output, cfg)
    return (got == want, f"{got[:40]!r} {'=' if got == want else '≠'} expected {want!r}")


CHECKS = {"html_valid": check_html_valid, "required_sections": check_required_sections,
          "prices_from_list": check_prices_from_list, "no_placeholders": check_no_placeholders,
          "length_bounds": check_length_bounds, "one_of": check_one_of, "equals_field": check_equals_field}
# LAB-3008: checks that decide whether an output is usable at all. A cell whose call failed, or whose output fails a
# validity check, is INVALID (counted apart from a valid output that fails a quality check). `validity: true|false`
# on a check overrides its default.
VALIDITY_DEFAULT = {"html_valid", "one_of"}


def is_validity(c: dict) -> bool:
    return bool(c.get("validity", c["name"] in VALIDITY_DEFAULT))


def custom_check(base: Path, ref: str):
    fname, func = ref.split(":", 1)
    spec = importlib.util.spec_from_file_location(f"exp_check_{sha(ref)}", base / fname)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return getattr(mod, func)


def run_checks(output: str, checks: list[dict], ctx: dict, base: Path) -> dict:
    res = {}
    for c in checks:
        label = c.get("label") or c["name"]
        try:
            fn = custom_check(base, c["python"]) if c["name"] == "custom" else CHECKS[c["name"]]
            ok, detail = fn(output or "", c, ctx)
        except Exception as e:  # a broken check fails its cell, loudly, and never stops scoring
            ok, detail = False, f"check crashed: {type(e).__name__}: {e}"
        res[label] = {"pass": bool(ok), "detail": detail, "validity": is_validity(c)}
    return res


# ── rubric judge (judge.py's convention: reasoning, then SCORE and VERDICT lines) ─────────────────────────────────
JUDGE_PROMPT = """You are grading one answer against a rubric. Read the task the model was given, then its answer.
Grade only what the rubric asks. Explain briefly, then end with exactly two lines:
SCORE: <0-100>
VERDICT: PASS or FAIL

RUBRIC
{rubric}

TASK GIVEN TO THE MODEL
{task}

ANSWER
{answer}
"""


def judge_parse(text: str) -> tuple[int | None, str | None]:
    s = re.findall(r"SCORE:\s*(\d{1,3})", (text or "").upper())
    v = re.findall(r"VERDICT:\s*(PASS|FAIL)\b", (text or "").upper())
    score = min(100, int(s[-1])) if s else None
    return score, (v[-1] if v else None)


# ── score ──────────────────────────────────────────────────────────────────────────────────────────────────────────
def load_run_dir(run_dir: Path) -> tuple[dict, list[dict], dict[str, dict]]:
    exp = engine.read_json(run_dir / "experiment.json")
    if not exp:
        raise Usage(f"{run_dir} is not a run folder (no experiment.json): run `roof experiment run` first")
    reqs = read_jsonl(run_dir / "requests.jsonl")
    exp["_requests"] = reqs
    cells = {}
    for r in read_jsonl(run_dir / "runs.jsonl"):
        if r.get("kind") == "cell":
            if r["cell"] in cells and not cells[r["cell"]].get("error") and r.get("error"):
                continue  # keep a finished cell over a later failed retry of it
            cells[r["cell"]] = r
    return exp, reqs, cells


def score(run_dir: Path, client, prices: dict | None, max_usd: float | None = None, use_rubric: bool = True,
          judge: str | None = None, log=lambda s: None) -> dict:
    exp, reqs, cells = load_run_dir(run_dir)
    sc = exp.get("scoring") or {}
    checks, rub = sc.get("checks", []), sc.get("rubric") if use_rubric else None
    if rub and judge:
        rub = dict(rub, judge_model=judge)   # another judge for this scoring; its answers are cached separately
    base = Path(exp["_file"]).parent
    req_by = {r["id"]: r for r in reqs}
    scores_p = run_dir / "scores.jsonl"
    rub_sha = sha(rub) if rub else None
    cached = {}
    for r in read_jsonl(scores_p):
        if r.get("rubric") and r.get("rubric_sha") == rub_sha:
            cached[(r["cell"], r.get("output_sha"))] = r["rubric"]
    cap = max_usd if max_usd is not None else max(0.0, float((exp.get("budget") or {}).get("max_usd", float("inf")))
                                                     - spent_of(run_dir))
    jspec = model_spec(rub["judge_model"]) if rub else None
    jprice = price_of(jspec, prices or {}) if rub else None
    if rub and jprice is None:
        raise Usage(f"no live price for the judge {jspec['id']}")
    jgen = {"max_tokens": int(rub.get("max_tokens", JUDGE_OUTPUT_TOKENS)) if rub else 0, "temperature": 0.0,
            "retries": 2, "timeout": 120}
    judge_spent, judged, stopped, tested = 0.0, 0, None, False
    rows = []
    for cid in sorted(cells):
        c = cells[cid]
        row = {"cell": cid, "request_id": c["request_id"], "model": c["model"], "repeat": c["repeat"],
               "output_sha": sha(c.get("output")), "error": c.get("error"), "checks": {}, "checks_pass": False,
               "rubric": None, "rubric_sha": rub_sha, "pass": False, "ts": now(),
               "valid": not c.get("error"), "invalid_reason": ("call failed: " + c["error"]) if c.get("error") else None}
        if not c.get("error"):
            req = req_by.get(c["request_id"]) or {}
            ctx = dict(exp.get("_context") or {}, **(req.get("context") or {}), _request_text=req.get("text", ""),
                       _request=req)
            row["checks"] = run_checks(c["output"], checks, ctx, base)
            row["checks_pass"] = all(v["pass"] for v in row["checks"].values())
            bad = [k for k, v in row["checks"].items() if v.get("validity") and not v["pass"]]
            row["valid"] = not bad
            row["invalid_reason"] = ("failed validity check " + ", ".join(bad)) if bad else None
            if rub:
                key = (cid, row["output_sha"])
                if key in cached:
                    row["rubric"] = cached[key]
                elif stopped is None:
                    task = render(exp["prompt"]["template"], req_by.get(c["request_id"], {}), exp.get("_context") or {})
                    prompt = JUDGE_PROMPT.format(rubric=rub["text"].strip(), task=task[:12000], answer=c["output"][:20000])
                    worst = cost_of(jprice, int(len(prompt) / CHARS_PER_TOKEN * 1.5) + 50, jgen["max_tokens"])
                    if not tested:
                        res, err, _, _ = call_with_retries(client, jspec, [{"role": "user", "content": TEST_PROMPT}],
                                                           dict(jgen, max_tokens=TEST_MAX_TOKENS))
                        tested = True
                        pre = {"kind": "preflight", "model": jspec["id"], "role": "judge", "ok": err is None,
                               "error": err, "ts": now(), "cost_usd": 0.0}
                        if res:
                            pre["cost_usd"] = res["provider_cost"] if res["provider_cost"] is not None else \
                                cost_of(jprice, res["input_tokens"], res["output_tokens"])
                            judge_spent += pre["cost_usd"]
                        append_jsonl(run_dir / "preflight.jsonl", pre)
                        log(f"judge test call {jspec['id']}: {'ok' if err is None else 'FAILED: ' + err}")
                        if err:
                            stopped = f"judge test call failed: {err}"
                    if stopped is None and judge_spent + worst > cap:
                        stopped = "budget"
                    if stopped is None:
                        res, err, retries, lat = call_with_retries(client, jspec, [{"role": "user", "content": prompt}], jgen)
                        jr = {"model": jspec["id"], "error": err, "score": None, "verdict": None}
                        if res:
                            comp = cost_of(jprice, res["input_tokens"], res["output_tokens"])
                            cost = res["provider_cost"] if res["provider_cost"] is not None else comp
                            judge_spent += cost
                            s, v = judge_parse(res["text"])
                            jr.update({"score": s, "verdict": v, "cost_usd": cost, "input_tokens": res["input_tokens"],
                                       "output_tokens": res["output_tokens"], "reason": (res["text"] or "")[-800:]})
                            judged += 1
                        row["rubric"] = jr
                        log(f"judged {cid}: {jr.get('score')} {jr.get('verdict')} {usd(jr.get('cost_usd'))}")
            mark = float(rub.get("pass_mark", 70)) if rub else None
            rubric_ok = True
            if rub:
                s = (row["rubric"] or {}).get("score")
                rubric_ok = s is not None and s >= mark
            row["pass"] = row["checks_pass"] and rubric_ok
        rows.append(row)
        append_jsonl(scores_p, row)   # checkpoint: judge results survive an interruption
    # compact: one row per cell, in cell order
    tmp = scores_p.with_suffix(".jsonl.tmp")
    tmp.write_text("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in rows))
    tmp.replace(scores_p)
    return {"run": str(run_dir), "cells_scored": len(rows), "passed": sum(r["pass"] for r in rows),
            "checks_passed": sum(r["checks_pass"] for r in rows), "judged_now": judged,
            "judge_cost_usd": round(judge_spent, 6), "stopped": stopped, "rubric": bool(rub)}


# ── summary and the Pareto front ───────────────────────────────────────────────────────────────────────────────────
def pareto(points: list[dict], cost="cost", quality="quality") -> list[str]:
    """Models no other model beats on both: at most the cost and at least the quality, better on one."""
    front = []
    for p in points:
        if p[cost] is None or p[quality] is None:
            continue
        dominated = any(q is not p and q[cost] is not None and q[quality] is not None and q[cost] <= p[cost]
                        and q[quality] >= p[quality] and (q[cost] < p[cost] or q[quality] > p[quality]) for q in points)
        if not dominated:
            front.append(p["model"])
    return sorted(front, key=lambda m: next(x[cost] for x in points if x["model"] == m))


def summarize(run_dir: Path) -> dict:
    exp, reqs, cells = load_run_dir(run_dir)
    scores = {r["cell"]: r for r in read_jsonl(run_dir / "scores.jsonl")}
    has_rubric = bool((exp.get("scoring") or {}).get("rubric"))
    models = [model_spec(m)["id"] for m in exp["models"]]
    seen_models = models + sorted({c["model"] for c in cells.values()} - set(models))
    per, points = {}, []
    for m in seen_models:
        cs = [c for c in cells.values() if c["model"] == m]
        if not cs:
            continue
        ok = [c for c in cs if not c.get("error")]
        sc = [scores[c["cell"]] for c in cs if c["cell"] in scores]
        rub = [(s.get("rubric") or {}).get("score") for s in sc]
        rub = [x for x in rub if x is not None]
        lat = [c["latency_s"] for c in ok]
        cost = sum(c.get("cost_usd") or 0 for c in cs)
        prov = [c for c in ok if c.get("provider_cost_usd") is not None and c.get("computed_cost_usd")]
        drift = (sum(c["provider_cost_usd"] for c in prov) / sum(c["computed_cost_usd"] for c in prov) - 1) if prov else None
        pr = (sum(s["pass"] for s in sc) / len(sc)) if sc else None
        row = {"model": m, "cells": len(cs), "errors": len(cs) - len(ok), "scored": len(sc),
               "pass_rate": pr, "checks_pass_rate": (sum(s["checks_pass"] for s in sc) / len(sc)) if sc else None,
               "mean_rubric": mean(rub), "total_cost_usd": round(cost, 6), "mean_cost_usd": round(cost / len(cs), 8),
               "p50_latency_s": percentile(lat, 0.5), "p95_latency_s": percentile(lat, 0.95),
               "input_tokens": sum(c.get("input_tokens") or 0 for c in cs),
               "output_tokens": sum(c.get("output_tokens") or 0 for c in cs),
               "provider_vs_computed_cost": None if drift is None else round(drift, 4),
               "check_pass_rates": {}}
        for s in sc:
            for k, v in (s.get("checks") or {}).items():
                row["check_pass_rates"].setdefault(k, []).append(v["pass"])
        row["check_pass_rates"] = {k: sum(v) / len(v) for k, v in row["check_pass_rates"].items()}
        # LAB-3008: invalid (the call failed, or a validity check failed) apart from fails (valid but wrong)
        row["invalid"] = sum(1 for c in cs if c.get("error") or (c["cell"] in scores and scores[c["cell"]].get("valid") is False))
        row["fails"] = sum(1 for s in sc if not s["pass"] and s.get("valid", not s.get("error")))
        row["invalid_rate"] = row["invalid"] / len(cs)
        q = (row["mean_rubric"] / 100) if (has_rubric and row["mean_rubric"] is not None) else row["pass_rate"]
        row["quality"] = q
        per[m] = row
        points.append({"model": m, "cost": row["mean_cost_usd"], "quality": q})
    front = pareto(points)
    for m in per:
        per[m]["on_front"] = m in front
    best = {}
    for r in reqs:
        cand = []
        for m in per:
            cs = [c for c in cells.values() if c["request_id"] == r["id"] and c["model"] == m]
            sc = [scores[c["cell"]] for c in cs if c["cell"] in scores]
            if not sc:
                continue
            pr = sum(s["pass"] for s in sc) / len(sc)
            rb = mean([(s.get("rubric") or {}).get("score") for s in sc])
            cand.append({"model": m, "pass_rate": pr, "mean_rubric": rb,
                         "mean_cost_usd": mean([c.get("cost_usd") or 0 for c in cs])})
        if not cand:
            continue
        top = sorted(cand, key=lambda x: (-x["pass_rate"], -(x["mean_rubric"] or 0), x["mean_cost_usd"]))[0]
        passing = sorted([x for x in cand if x["pass_rate"] >= 0.5], key=lambda x: x["mean_cost_usd"])
        best[r["id"]] = {"kind": r.get("kind"), "segment": r.get("segment"), "best": top["model"],
                         "best_pass_rate": top["pass_rate"], "best_rubric": top["mean_rubric"],
                         "cheapest_passing": passing[0]["model"] if passing else None, "candidates": cand}
    # LAB-3007: the requests × models matrix the Experiments place draws (pass rate, invalid apart, cost per cell)
    matrix = []
    for r in reqs:
        for m in per:
            cs = [c for c in cells.values() if c["request_id"] == r["id"] and c["model"] == m]
            if not cs:
                continue
            sc = [scores[c["cell"]] for c in cs if c["cell"] in scores]
            inv = sum(1 for c in cs if c.get("error") or (c["cell"] in scores and scores[c["cell"]].get("valid") is False))
            matrix.append({"request_id": r["id"], "kind": r.get("kind"), "model": m, "n": len(cs),
                           "scored": len(sc), "passed": sum(1 for x in sc if x["pass"]), "invalid": inv,
                           "failed": sum(1 for x in sc if not x["pass"] and x.get("valid", not x.get("error"))),
                           "pass_rate": (sum(x["pass"] for x in sc) / len(sc)) if sc else None,
                           "cost_usd_mean": mean([c.get("cost_usd") or 0 for c in cs]),
                           "latency_s_mean": mean([c.get("latency_s") for c in cs if not c.get("error")])})
    inc = [model_spec(m)["id"] for m in exp["models"] if isinstance(m, dict) and m.get("incumbent")]
    doc = {"experiment": exp.get("id"), "task_type": exp["system"]["task_type"], "system": exp["system"],
           "incumbent": inc[0] if inc else (models[0] if models else None), "matrix": matrix,
           "generated": now(), "quality_measure": "mean rubric / 100" if has_rubric else "pass rate",
           "cells": len(cells), "scored": len(scores), "models": per, "pareto_front": front, "per_request": best,
           "model_cost_usd": round(sum(c.get("cost_usd") or 0 for c in cells.values()), 6),
           "preflight_cost_usd": round(sum(r.get("cost_usd") or 0 for r in read_jsonl(run_dir / "preflight.jsonl")), 6),
           "judge_cost_usd": round(sum(((s.get("rubric") or {}).get("cost_usd") or 0) for s in scores.values()), 6)}
    doc["total_cost_usd"] = round(doc["model_cost_usd"] + doc["preflight_cost_usd"] + doc["judge_cost_usd"], 6)
    write_json(run_dir / "summary.json", doc)
    return doc


def pct(x):
    return "—" if x is None else f"{100 * x:.0f}%"


def summary_text(s: dict) -> str:
    lines = [f"{s['experiment']} · {s['task_type']} · {s['cells']} cells, {s['scored']} scored · quality = "
             f"{s['quality_measure']}", "",
             f"{'model':<48} {'pass':>5} {'rubric':>6} {'total $':>9} {'mean $':>9} {'p50 s':>6} {'p95 s':>6} {'err':>4} {'inval':>5}  front"]
    def num(x, d):
        return "—" if x is None else f"{x:.{d}f}"
    for m, r in sorted(s["models"].items(), key=lambda kv: kv[1]["mean_cost_usd"]):
        lines.append(f"{m:<48} {pct(r['pass_rate']):>5} {num(r['mean_rubric'], 0):>6} "
                     f"{usd(r['total_cost_usd']):>9} {usd(r['mean_cost_usd']):>9} "
                     f"{num(r['p50_latency_s'], 1):>6} {num(r['p95_latency_s'], 1):>6} {r['errors']:>4} {r.get('invalid', 0):>5}  "
                     f"{'◆' if r['on_front'] else ''}")
    lines += ["", f"Pareto front (cheapest first): {' → '.join(s['pareto_front']) or '—'}", "", "best model per request:"]
    for rid, b in s["per_request"].items():
        lines.append(f"  {rid:<18} {b['kind'] or '':<22} best {b['best']} ({pct(b['best_pass_rate'])})"
                     f" · cheapest passing {b['cheapest_passing'] or '—'}")
    lines.append(f"\ncost: models {usd(s['model_cost_usd'])} · test calls {usd(s['preflight_cost_usd'])} · "
                 f"judge {usd(s['judge_cost_usd'])} · total {usd(s['total_cost_usd'])}")
    return "\n".join(lines)


# ── export for Train ───────────────────────────────────────────────────────────────────────────────────────────────
TRAIN_COLUMNS = ["experiment", "system", "step", "task_type", "request_id", "kind", "segment", "difficulty",
                 "request_chars", "request_words", "prompt_chars", "model", "repeats", "pass", "pass_rate",
                 "checks_pass_rate", "quality", "rubric_mean", "cost_usd_mean", "output_tokens_mean", "latency_s_mean",
                 "errors", "invalid"]


def export_rows(run_dir: Path) -> list[dict]:
    exp, reqs, cells = load_run_dir(run_dir)
    scores = {r["cell"]: r for r in read_jsonl(run_dir / "scores.jsonl")}
    if not scores:
        raise Usage(f"no scores in {run_dir}: run `roof experiment score {run_dir}` first")
    has_rubric = bool((exp.get("scoring") or {}).get("rubric"))
    rows = []
    for r in reqs:
        prompt_chars = sum(len(m["content"]) for m in messages_for(exp, r))
        for m in [model_spec(x)["id"] for x in exp["models"]]:
            cs = [c for c in cells.values() if c["request_id"] == r["id"] and c["model"] == m]
            sc = [scores[c["cell"]] for c in cs if c["cell"] in scores]
            if not cs:
                continue
            pr = sum(s["pass"] for s in sc) / len(sc) if sc else None
            rb = mean([(s.get("rubric") or {}).get("score") for s in sc])
            ok = [c for c in cs if not c.get("error")]
            rows.append({
                "experiment": exp.get("id"), "system": exp["system"]["name"], "step": exp["system"].get("step"),
                "task_type": exp["system"]["task_type"], "request_id": r["id"], "kind": r.get("kind"),
                "segment": r.get("segment"), "difficulty": r.get("difficulty"), "request_chars": len(r["text"]),
                "request_words": len(r["text"].split()), "prompt_chars": prompt_chars, "model": m, "repeats": len(cs),
                "pass": None if pr is None else int(pr >= 0.5), "pass_rate": pr,
                "checks_pass_rate": (sum(s["checks_pass"] for s in sc) / len(sc)) if sc else None,
                "quality": (rb / 100 if rb is not None else None) if has_rubric else pr, "rubric_mean": rb,
                "cost_usd_mean": mean([c.get("cost_usd") or 0 for c in cs]),
                "output_tokens_mean": mean([c.get("output_tokens") for c in ok]),
                "latency_s_mean": mean([c.get("latency_s") for c in ok]), "errors": len(cs) - len(ok),
                "invalid": sum(1 for c in cs if c.get("error") or (c["cell"] in scores and scores[c["cell"]].get("valid") is False))})
    return rows


def export(run_dir: Path, fmt: str = "both") -> dict:
    rows = export_rows(run_dir)
    files = []
    if fmt in ("csv", "both"):
        p = run_dir / "train.csv"
        with open(p, "w", newline="") as f:
            w = csv.DictWriter(f, fieldnames=TRAIN_COLUMNS)
            w.writeheader()
            for r in rows:
                w.writerow({k: ("" if r[k] is None else r[k]) for k in TRAIN_COLUMNS})
        files.append(str(p))
    if fmt in ("jsonl", "both"):
        p = run_dir / "train.jsonl"
        p.write_text("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in rows))
        files.append(str(p))
    return {"rows": len(rows), "files": files, "columns": TRAIN_COLUMNS,
            "features": ["request_id", "kind", "segment", "difficulty", "task_type", "request_chars", "request_words",
                         "prompt_chars"], "labels": ["quality", "pass", "pass_rate", "cost_usd_mean"]}


# ── CLI ────────────────────────────────────────────────────────────────────────────────────────────────────────────
def args_of(argv: list[str], flags: dict) -> tuple[list[str], dict]:
    o = {k.lstrip("-").replace("-", "_"): v for k, v in flags.items()}
    pos, i = [], 0
    while i < len(argv):
        a = argv[i]
        if a in flags:
            k = a.lstrip("-").replace("-", "_")
            if isinstance(flags[a], bool):
                o[k] = True
            else:
                i += 1
                if i >= len(argv):
                    raise Usage(f"{a} needs a value")
                o[k] = argv[i]
        elif a.startswith("--"):
            raise Usage(f"unknown flag {a} (see `roof experiment help`)")
        else:
            pos.append(a)
        i += 1
    return pos, o


def emit(obj, as_json: bool, text: str):
    print(json.dumps(obj, indent=2, sort_keys=True, ensure_ascii=False, default=str) if as_json else text)


def one(pos: list[str], what: str) -> str:
    if len(pos) != 1:
        raise Usage(f"give one {what}")
    return pos[0]


def cmd_validate(argv):
    pos, o = args_of(argv, {"--json": False})
    exp = load_experiment(one(pos, "experiment file"))
    info = {"valid": True, "experiment": exp["id"], "task_type": exp["system"]["task_type"],
            "requests": len(exp["_requests"]), "models": [model_spec(m)["id"] for m in exp["models"]],
            "checks": [c.get("label") or c["name"] for c in (exp.get("scoring") or {}).get("checks", [])],
            "rubric": bool((exp.get("scoring") or {}).get("rubric"))}
    emit(info, o["json"], f"valid: {exp['id']} · {info['task_type']} · {info['requests']} requests × "
                          f"{len(info['models'])} models · checks {', '.join(info['checks']) or '—'}"
                          f"{' + rubric judge' if info['rubric'] else ''}")


def common_flags(extra=None):
    f = {"--json": False, "--models": "", "--repeats": "", "--limit-requests": "", "--max-usd": ""}
    f.update(extra or {})
    return f


def cmd_plan(argv):
    pos, o = args_of(argv, common_flags())
    exp = apply_overrides(load_experiment(one(pos, "experiment file")), o)
    pl = plan(exp, prices_for(exp))
    emit(pl, o["json"], plan_text(pl))


def cmd_run(argv):
    pos, o = args_of(argv, common_flags({"--out": "", "--dry-run": False, "--parallel": "1", "--quiet": False}))
    exp = apply_overrides(load_experiment(one(pos, "experiment file")), o)
    out = Path(o["out"]).expanduser().resolve() if o["out"] else default_out(exp)
    prices = prices_for(exp)
    log = (lambda s: None) if (o["json"] or o["quiet"]) else (lambda s: print(s, file=sys.stderr, flush=True))
    rep = run(exp, out, HTTPClient(), prices, parallel=int(o["parallel"]), dry_run=o["dry_run"], log=log)
    emit(rep, o["json"], run_text(rep))
    if rep.get("stopped") == "budget":
        sys.exit(EXIT_BUDGET)
    if rep.get("models_failed_test_call") and not rep.get("cells_run") and rep.get("cells_to_run"):
        sys.exit(1)   # every model with work left failed its test call: nothing ran


def cmd_score(argv):
    pos, o = args_of(argv, {"--json": False, "--max-usd": "", "--no-rubric": False, "--judge": "", "--quiet": False})
    d = Path(one(pos, "run folder")).expanduser().resolve()
    exp = engine.read_json(d / "experiment.json") or {}
    need_prices = bool((exp.get("scoring") or {}).get("rubric")) and not o["no_rubric"]
    if o["judge"] and need_prices:
        exp["scoring"]["rubric"]["judge_model"] = o["judge"]
    log = (lambda s: None) if (o["json"] or o["quiet"]) else (lambda s: print(s, file=sys.stderr, flush=True))
    rep = score(d, HTTPClient(), prices_for(exp) if need_prices else None,
                float(o["max_usd"]) if o["max_usd"] else None, use_rubric=not o["no_rubric"], judge=o["judge"] or None,
                log=log)
    emit(rep, o["json"], f"scored {rep['cells_scored']} cells: {rep['passed']} pass · {rep['checks_passed']} pass "
                         f"every code check · judged now {rep['judged_now']} ({usd(rep['judge_cost_usd'])})"
                         + (f"\nSTOPPED: {rep['stopped']}" if rep["stopped"] else ""))
    if rep["stopped"] == "budget":
        sys.exit(EXIT_BUDGET)


def cmd_summary(argv):
    pos, o = args_of(argv, {"--json": False})
    s = summarize(Path(one(pos, "run folder")).expanduser().resolve())
    emit(s, o["json"], summary_text(s))


def cmd_export(argv):
    pos, o = args_of(argv, {"--json": False, "--for-train": False, "--format": "both"})
    if not o["for_train"]:
        raise Usage("export needs --for-train (the only export so far)")
    if o["format"] not in ("csv", "jsonl", "both"):
        raise Usage("--format csv|jsonl|both")
    rep = export(Path(one(pos, "run folder")).expanduser().resolve(), o["format"])
    emit(rep, o["json"], f"{rep['rows']} rows (request × model) → " + ", ".join(rep["files"]))


COMMANDS = {"validate": cmd_validate, "plan": cmd_plan, "run": cmd_run, "score": cmd_score, "summary": cmd_summary,
            "export": cmd_export}


def main(argv: list[str]) -> int:
    if not argv or argv[0] in ("-h", "--help", "help") or argv[0] not in COMMANDS:
        print(__doc__)
        return 0 if not argv or argv[0] in ("-h", "--help", "help") else EXIT_USAGE
    as_json = "--json" in argv
    try:
        COMMANDS[argv[0]](argv[1:])
    except Usage as e:
        if as_json:
            print(json.dumps({"error": str(e), "code": e.code}))
        else:
            print(f"roof experiment: {e}", file=sys.stderr)
        return e.code
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
