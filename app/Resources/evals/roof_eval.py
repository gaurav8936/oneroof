#!/usr/bin/env python3
"""One Roof eval engine (LAB-EVALS). `roof eval <command>`; the Evals place calls the same commands with --json.

The engine is Inspect AI + inspect_evals, installed with uv into One Roof's own folder and never linked into the app
(ADR docs/decisions/20261031_02_eval-engine-inspect.md). This file runs on the system python3 with the standard library
only; the few steps that need Inspect re-run this file under the engine's own python (`_catalog`, `_index`).

  setup [--repair]                 install or repair the engine (uv venv + pinned requirements.txt)
  doctor [--json]                  engine, versions, Docker, which providers have a key (names only)
  catalog [--refresh] [--json]     every installed benchmark, the starter shelf first
  providers [--json]               provider → key source;  providers set <provider> --key-file PATH
  prices [--refresh]               live per-million prices (OpenRouter's public list), dated
  estimate <task> --model M [--limit N] [--epochs E] [--json]
  run <task> --model M [--limit 50] [--epochs 1] [--seed 42] [--temperature T] [--max-cost 2] [--background] [--json]
  status [--json]   cancel <run>   resume <run>   results [<run>] [--json]   index

Data: ~/Library/Application Support/One Roof/evals (ONEROOF_EVALS_DIR overrides; tests use it).
Keys: never stored here. providers.json holds the path of a key file you chose; the key is read at run time and given
to the run's process environment only. Logs never contain it.
"""
from __future__ import annotations

import json
import math
import os
import random
import re
import shutil
import signal
import sqlite3
import string
import subprocess
import sys
import time
import urllib.request
import zipfile
from datetime import datetime, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
EVALS = Path(os.environ.get("ONEROOF_EVALS_DIR") or Path.home() / "Library/Application Support/One Roof/evals")
VENV = EVALS / "venv"
VPY = VENV / "bin/python"
INSPECT = VENV / "bin/inspect"
RUNS = EVALS / "runs"
DB = EVALS / "evals.db"
PRICES = EVALS / "prices.json"
PROVIDERS = EVALS / "providers.json"
CATALOG = EVALS / "catalog.json"
PRICE_SOURCE = "https://openrouter.ai/api/v1/models"
PRICE_MAX_AGE_DAYS = 7

# Inspect provider prefix → the environment variable its client reads. Empty: needs no key.
PROVIDER_ENV = {
    "anthropic": "ANTHROPIC_API_KEY", "openai": "OPENAI_API_KEY", "google": "GOOGLE_API_KEY",
    "openrouter": "OPENROUTER_API_KEY", "fireworks": "FIREWORKS_API_KEY", "together": "TOGETHER_API_KEY",
    "mistral": "MISTRAL_API_KEY", "grok": "XAI_API_KEY", "groq": "GROQ_API_KEY", "deepseek": "DEEPSEEK_API_KEY",
}
FREE_PREFIXES = ("mockllm/", "ollama/", "openai-api/local/", "hf/", "llama-cpp-python/", "vllm/", "sglang/")
# Used only until this Mac has measured a task: typical prompt and answer sizes, labelled as a guess.
DEFAULT_TOKENS = {"input": 1000, "output": 500}


# ── small helpers ──────────────────────────────────────────────────────────────────────────────────────────────────
def now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def out(obj, as_json: bool, text: str | None = None) -> None:
    print(json.dumps(obj, indent=2, sort_keys=True) if as_json else (text if text is not None else obj))


def die(msg: str, code: int = 1, as_json: bool = False):
    if as_json:
        print(json.dumps({"error": msg, "code": code}))
    else:
        print(f"roof eval: {msg}", file=sys.stderr)
    sys.exit(code)


KEYLIKE = re.compile(r"(sk-[A-Za-z0-9_*\-]{4,}|AIza[0-9A-Za-z_\-]{10,}|fw_[A-Za-z0-9]{10,}|"
                     r"(?i:api[_ ]?key(?: provided)?[:= ]+)\S+)")


def redact(text: str | None) -> str | None:
    """Errors from providers can echo a masked key; nothing key-like is stored or shown by One Roof."""
    return KEYLIKE.sub("[redacted]", text) if text else text


def read_json(p: Path, default=None):
    try:
        return json.loads(p.read_text())
    except (OSError, ValueError):
        return default


def write_json(p: Path, obj) -> None:
    p.parent.mkdir(parents=True, exist_ok=True)
    tmp = p.with_suffix(p.suffix + ".tmp")
    tmp.write_text(json.dumps(obj, indent=2, sort_keys=True))
    tmp.replace(p)


def args_of(argv: list[str], flags: dict[str, object]) -> tuple[list[str], dict]:
    """Tiny flag parser: flags maps '--name' → default (bool default ⇒ switch)."""
    opts = {k.lstrip("-").replace("-", "_"): v for k, v in flags.items()}
    pos, i = [], 0
    while i < len(argv):
        a = argv[i]
        if a in flags:
            key = a.lstrip("-").replace("-", "_")
            if isinstance(flags[a], bool):
                opts[key] = True
            else:
                if i + 1 >= len(argv):
                    die(f"{a} needs a value", 2)
                i += 1
                opts[key] = argv[i]
        elif a.startswith("--"):
            die(f"unknown option {a}", 2)
        else:
            pos.append(a)
        i += 1
    return pos, opts


def find_uv() -> str | None:
    for c in (shutil.which("uv"), "/opt/homebrew/bin/uv", "/usr/local/bin/uv", str(Path.home() / ".local/bin/uv")):
        if c and os.access(c, os.X_OK):
            return c
    return None


def engine_ready() -> bool:
    return VPY.exists() and INSPECT.exists()


def need_engine(as_json=False):
    if not engine_ready():
        die("the eval engine is not installed: run `roof eval setup`", 4, as_json)


def task_ref(task: str) -> str:
    """'gsm8k' → 'inspect_evals/gsm8k'; full refs and file paths pass through."""
    return task if ("/" in task or task.endswith(".py")) else f"inspect_evals/{task}"


def task_name(task: str) -> str:
    return task.rsplit("/", 1)[-1].removesuffix(".py")


# ── setup / doctor ─────────────────────────────────────────────────────────────────────────────────────────────────
def cmd_setup(argv):
    _, o = args_of(argv, {"--repair": False, "--json": False})
    uv = find_uv()
    if not uv:
        die("uv is not installed. Install it once with `brew install uv`, then run `roof eval setup` again.", 5, o["json"])
    EVALS.mkdir(parents=True, exist_ok=True)
    if o["repair"] and VENV.exists():
        shutil.rmtree(VENV)
    if not VPY.exists():
        subprocess.run([uv, "venv", "--quiet", "--python", "3.12", str(VENV)], check=True)
    env = dict(os.environ, VIRTUAL_ENV=str(VENV))
    subprocess.run([uv, "pip", "install", "--quiet", "-r", str(HERE / "requirements.txt")], check=True, env=env)
    info = engine_info()
    write_json(EVALS / "engine.json", dict(info, installed=now()))
    out(info, o["json"], f"eval engine ready: inspect-ai {info.get('inspect_ai')} · inspect-evals {info.get('inspect_evals')} · {EVALS}")


def engine_info() -> dict:
    if not engine_ready():
        return {"ready": False, "dir": str(EVALS)}
    code = ("import json,importlib.metadata as m;print(json.dumps({p.replace('-','_'):m.version(p) "
            "for p in ('inspect-ai','inspect-evals')}))")
    r = subprocess.run([str(VPY), "-c", code], capture_output=True, text=True)
    v = json.loads(r.stdout) if r.returncode == 0 else {}
    return dict(v, ready=r.returncode == 0, dir=str(EVALS))


def docker_state() -> str:
    d = shutil.which("docker") or ("/usr/local/bin/docker" if os.path.exists("/usr/local/bin/docker") else None)
    if not d:
        return "not installed"
    r = subprocess.run([d, "info", "--format", "{{.ServerVersion}}"], capture_output=True, text=True, timeout=20)
    return f"running {r.stdout.strip()}" if r.returncode == 0 else "installed, not running"


def cmd_doctor(argv):
    _, o = args_of(argv, {"--json": False})
    info = engine_info()
    try:
        dk = docker_state()
    except subprocess.TimeoutExpired:
        dk = "not answering"
    prov = provider_table()
    pr = read_json(PRICES, {})
    rep = {"engine": info, "uv": find_uv(), "docker": dk, "providers": prov,
           "prices_checked": pr.get("checked"), "runs": len(list(RUNS.glob("*/run.json"))) if RUNS.exists() else 0}
    lines = [f"engine    {'ready' if info.get('ready') else 'NOT INSTALLED (roof eval setup)'}"
             + (f" · inspect-ai {info.get('inspect_ai')} · inspect-evals {info.get('inspect_evals')}" if info.get("ready") else ""),
             f"folder    {EVALS}", f"uv        {rep['uv'] or 'missing (brew install uv)'}", f"docker    {dk}",
             f"prices    {'checked ' + pr['checked'] if pr.get('checked') else 'none yet (roof eval prices --refresh)'}",
             "providers " + ", ".join(f"{p}:{'key' if v['ready'] else '-'}" for p, v in prov.items())]
    out(rep, o["json"], "\n".join(lines))


# ── providers and keys ─────────────────────────────────────────────────────────────────────────────────────────────
def provider_table() -> dict:
    conf = read_json(PROVIDERS, {})
    t = {}
    for p, env in PROVIDER_ENV.items():
        kf = (conf.get(p) or {}).get("key_file")
        kfp = Path(os.path.expanduser(kf)) if kf else None
        src = "key file" if kfp and kfp.is_file() else ("environment" if os.environ.get(env) else None)
        t[p] = {"env": env, "key_file": kf, "source": src, "ready": src is not None}
    return t


def cmd_providers(argv):
    if argv[:1] == ["set"]:
        pos, o = args_of(argv[1:], {"--key-file": "", "--json": False})
        if len(pos) != 1 or pos[0] not in PROVIDER_ENV:
            die(f"providers set <{'|'.join(PROVIDER_ENV)}> --key-file PATH", 2, o["json"])
        kf = os.path.expanduser(o["key_file"])
        if not kf or not os.path.isfile(kf):
            die("choose an existing key file (never paste a key value)", 2, o["json"])
        conf = read_json(PROVIDERS, {})
        conf[pos[0]] = {"key_file": o["key_file"]}
        write_json(PROVIDERS, conf)
        os.chmod(PROVIDERS, 0o600)
        out({"provider": pos[0], "key_file": o["key_file"]}, o["json"], f"{pos[0]}: key file set")
        return
    _, o = args_of(argv, {"--json": False})
    t = provider_table()
    out(t, o["json"], "\n".join(f"{p:<11} {v['source'] or 'no key':<12} {v['env']}" for p, v in t.items()))


def provider_of(model: str) -> str:
    return model.split("/", 1)[0]


def run_env(model: str) -> dict:
    """The run's environment: the provider key (from its key file) and nothing written anywhere."""
    env = dict(os.environ)
    p = provider_of(model)
    if p in PROVIDER_ENV:
        kf = (read_json(PROVIDERS, {}).get(p) or {}).get("key_file")
        if kf and os.path.isfile(os.path.expanduser(kf)):
            env[PROVIDER_ENV[p]] = Path(os.path.expanduser(kf)).read_text().strip()
        if not env.get(PROVIDER_ENV[p]):
            die(f"no key for {p}: roof eval providers set {p} --key-file PATH", 6)
    env.setdefault("INSPECT_LOG_LEVEL", "warning")
    return env


# ── prices and estimates ───────────────────────────────────────────────────────────────────────────────────────────
def refresh_prices() -> dict:
    with urllib.request.urlopen(PRICE_SOURCE, timeout=30) as r:
        data = json.load(r)["data"]
    models = {}
    for m in data:
        pr = m.get("pricing") or {}
        try:
            i, o = float(pr.get("prompt") or 0) * 1e6, float(pr.get("completion") or 0) * 1e6
        except ValueError:
            continue
        if i < 0 or o < 0:
            continue
        models[m["id"]] = {"input": round(i, 6), "output": round(o, 6)}
    doc = {"source": PRICE_SOURCE, "checked": now(), "unit": "USD per million tokens", "models": models}
    write_json(PRICES, doc)
    return doc


def prices(refresh=False) -> dict:
    doc = read_json(PRICES, {})
    stale = True
    if doc.get("checked"):
        age = time.time() - datetime.strptime(doc["checked"], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc).timestamp()
        stale = age > PRICE_MAX_AGE_DAYS * 86400
    if refresh or stale:
        try:
            doc = refresh_prices()
        except OSError:
            pass  # offline: keep the last list; the estimate says how old it is
    return doc


def price_for(model: str, doc: dict) -> dict | None:
    """Inspect model name → price. Tries the OpenRouter id, then the provider/model with -N-N versions as N.N."""
    if model.startswith(FREE_PREFIXES):
        return {"input": 0.0, "output": 0.0, "free": True}
    table = doc.get("models") or {}
    name = model.removeprefix("openrouter/")
    cands = [name]
    p, _, rest = name.partition("/")
    if p == "google" and not rest.startswith("gemini"):
        cands.append(f"google/{rest}")
    dotted = re.sub(r"-(\d+)-(\d+)(?=$|-)", r"-\1.\2", rest)
    undated = re.sub(r"-\d{8}$", "", dotted)
    cands += [f"{p}/{dotted}", f"{p}/{undated}"]
    for c in cands:
        if c in table:
            return dict(table[c], matched=c)
    return None


def tokens_per_sample(task: str) -> tuple[dict, str]:
    """Measured averages on this Mac (last 10 runs of this task). Prompt size comes from any run (the prompt is the
    same for every model); answer size only from paid models, since the stand-in model's answers are not real."""
    tps, basis = dict(DEFAULT_TOKENS), []
    if DB.exists():
        free = " OR ".join("model LIKE ?" for _ in FREE_PREFIXES)
        q = ("SELECT SUM(input_tokens), SUM(output_tokens), SUM(samples_done) FROM (SELECT * FROM runs WHERE task=? "
             "AND samples_done>0 AND input_tokens>0 {} ORDER BY started DESC LIMIT 10)")
        pats = [p + "%" for p in FREE_PREFIXES]
        with sqlite3.connect(DB) as db:
            a = db.execute(q.format(""), (task_name(task),)).fetchone()
            b = db.execute(q.format(f"AND NOT ({free})"), (task_name(task), *pats)).fetchone()
        if a and a[2]:
            tps["input"] = a[0] / a[2]
            basis.append("prompt measured")
        if b and b[2]:
            tps["output"] = max(b[1] / b[2], 1)
            basis.append("answer measured")
    if len(basis) < 2:
        basis.append("answer is a guess" if basis else "default guess (no run of this task yet)")
    return tps, ", ".join(basis)


def estimate(task: str, model: str, limit: int, epochs: int) -> dict:
    doc = prices()
    pr = price_for(model, doc)
    tps, basis = tokens_per_sample(task)
    n = limit * epochs
    est = {"task": task_name(task), "model": model, "samples": limit, "epochs": epochs, "calls": n,
           "tokens_per_sample": {k: round(v) for k, v in tps.items()}, "token_basis": basis,
           "prices_checked": doc.get("checked"), "price": pr}
    if pr is None:
        est.update(usd=None, note="no price known for this model: pass --max-cost and --allow-unknown-cost to run anyway")
    else:
        est["usd"] = round(n * (tps["input"] * pr["input"] + tps["output"] * pr["output"]) / 1e6, 4)
    return est


def cmd_prices(argv):
    _, o = args_of(argv, {"--refresh": False, "--json": False})
    try:
        doc = refresh_prices() if o["refresh"] else prices()
    except OSError as e:
        die(f"could not reach {PRICE_SOURCE}: {e}", 7, o["json"])
    out({k: doc.get(k) for k in ("source", "checked", "unit")} | {"models": len(doc.get("models", {}))}, o["json"],
        f"{len(doc.get('models', {}))} model prices from {doc.get('source')} · checked {doc.get('checked')}")


def cmd_estimate(argv):
    pos, o = args_of(argv, {"--model": "", "--limit": "50", "--epochs": "1", "--json": False})
    if len(pos) != 1 or not o["model"]:
        die("estimate <task> --model M [--limit N] [--epochs E]", 2, o["json"])
    e = estimate(pos[0], o["model"], int(o["limit"]), int(o["epochs"]))
    usd = "unknown" if e["usd"] is None else f"${e['usd']:.4f}"
    out(e, o["json"], f"{e['task']} × {e['model']}: {e['calls']} calls · ~{e['tokens_per_sample']['input']} in / "
                      f"{e['tokens_per_sample']['output']} out per sample ({e['token_basis']}) · estimate {usd}")


# ── runs ───────────────────────────────────────────────────────────────────────────────────────────────────────────
def new_run_id(task: str) -> str:
    stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    return f"{stamp}-{task_name(task)}-{''.join(random.choices(string.ascii_lowercase + string.digits, k=4))}"


def run_dir(rid: str) -> Path:
    d = RUNS / rid
    if not (d / "run.json").exists():
        die(f"no run {rid}", 3)
    return d


def inspect_cmd(r: dict) -> list[str]:
    ref = task_ref(r["task_ref"])
    if ref.endswith(".py"):
        ref = Path(ref).name  # Inspect takes task files relative to the working folder (see task_cwd)
    c = [str(INSPECT), "eval", ref, "--model", r["model"], "--limit", str(r["limit"]),
         "--epochs", str(r["epochs"]), "--log-dir", r["dir"], "--display", "plain", "--no-log-images"]
    if r.get("seed") is not None:
        c += ["--seed", str(r["seed"]), "--sample-shuffle", str(r["seed"])]
    if r.get("temperature") is not None:
        c += ["--temperature", str(r["temperature"])]
    if r.get("per_sample_cap") is not None:
        c += ["--cost-limit", f"{r['per_sample_cap']:.6f}", "--model-cost-config", str(Path(r["dir"]) / "prices.json")]
    return c


def task_cwd(r: dict) -> str | None:
    ref = r.get("task_ref", "")
    return str(Path(os.path.expanduser(ref)).resolve().parent) if ref.endswith(".py") else None


def pid_alive(pid: int | None) -> bool:
    if not pid:
        return False
    try:
        os.kill(pid, 0)
        return True
    except (ProcessLookupError, PermissionError):
        return False


def cmd_run(argv):
    pos, o = args_of(argv, {"--model": "", "--limit": "50", "--epochs": "1", "--seed": "42", "--temperature": "",
                            "--max-cost": "2", "--allow-unknown-cost": False, "--background": False, "--json": False})
    if len(pos) != 1 or not o["model"]:
        die("run <task> --model M [--limit 50] [--epochs 1] [--seed 42] [--temperature T] [--max-cost 2] [--background]",
            2, o["json"])
    need_engine(o["json"])
    task, model = pos[0], o["model"]
    if task.endswith(".py"):
        task = str(Path(os.path.expanduser(task)).resolve())
        if not os.path.isfile(task):
            die(f"no task file {task}", 2, o["json"])
    limit, epochs, cap = int(o["limit"]), int(o["epochs"]), float(o["max_cost"])
    if limit < 1 or epochs < 1 or cap < 0:
        die("limit and epochs must be ≥ 1 and the cap ≥ 0", 2, o["json"])
    env = run_env(model)  # refuses early when the key is missing
    est = estimate(task, model, limit, epochs)
    if est["usd"] is None and not o["allow_unknown_cost"]:
        die(est["note"], 3, o["json"])
    if est["usd"] is not None and est["usd"] > cap:
        die(f"estimate ${est['usd']:.4f} is over the cap ${cap:.2f}: lower --limit or raise --max-cost", 3, o["json"])
    rid = new_run_id(task)
    d = RUNS / rid
    d.mkdir(parents=True)
    r = {"id": rid, "task": task_name(task), "task_ref": task, "model": model, "limit": limit, "epochs": epochs,
         "seed": int(o["seed"]) if o["seed"] != "" else None,
         "temperature": float(o["temperature"]) if o["temperature"] != "" else None,
         "max_cost": cap, "estimate": est, "status": "queued", "created": now(), "dir": str(d)}
    pr = est.get("price")
    if pr and not pr.get("free"):
        # Hard cap: no sample may spend more than its share, so the run can never pass the cap.
        r["per_sample_cap"] = cap / (limit * epochs)
        write_json(d / "prices.json", {model: {"input": pr["input"], "output": pr["output"],
                                               "input_cache_write": pr["input"], "input_cache_read": pr["input"]}})
    write_json(d / "run.json", r)
    if o["background"]:
        log = open(d / "console.log", "ab")
        p = subprocess.Popen([sys.executable, str(Path(__file__).resolve()), "_worker", rid], stdout=log, stderr=log,
                             stdin=subprocess.DEVNULL, start_new_session=True, env=env)
        out({"id": rid, "pid": p.pid, "estimate": est}, o["json"], f"started {rid} in the background (pid {p.pid})")
        return
    rc = work(rid, env)
    rr = read_json(d / "run.json")
    out(dict(rr, results=results_for(rid)), o["json"], render_result(rid))
    sys.exit(0 if rr["status"] == "done" else 1)


def set_status(d: Path, **kw):
    r = read_json(d / "run.json", {})
    r.update(kw)
    write_json(d / "run.json", r)
    return r


def work(rid: str, env: dict | None = None, retry_log: str | None = None) -> int:
    d = RUNS / rid
    r = set_status(d, status="running", started=now(), pid=os.getpid())
    cmd = [str(INSPECT), "eval-retry", retry_log, "--log-dir", str(d)] if retry_log else inspect_cmd(r)
    with open(d / "console.log", "ab") as log:
        p = subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT, env=env or run_env(r["model"]), cwd=task_cwd(r))
        set_status(d, child=p.pid)
        rc = p.wait()
    index()
    # The log decides: Inspect can exit 0 with every call failed (e.g. a rejected key) and status 'error'.
    with sqlite3.connect(DB) as db:
        row = db.execute("SELECT log_status, error FROM runs WHERE id=?", (rid,)).fetchone()
    log_status, err = row if row else (None, None)
    if (d / "CANCEL").exists():
        status = "cancelled"
    elif rc == 0 and log_status == "success":
        status = "done"
    else:
        status = "failed"
    error = None if status == "done" else redact(err or f"inspect exited {rc}; see console.log")[:2000]
    set_status(d, status=status, finished=now(), returncode=rc, log_status=log_status, error=error)
    index()
    return 0 if status == "done" else 1


def cmd_worker(argv):
    rc = work(argv[0])
    sys.exit(0 if rc == 0 else 1)


def cmd_cancel(argv):
    _, o = args_of(argv[1:], {"--json": False})
    if not argv:
        die("cancel <run>", 2)
    d = run_dir(argv[0])
    r = read_json(d / "run.json")
    if r.get("status") in ("done", "failed", "cancelled"):
        out({"id": argv[0], "cancelled": False, "status": r["status"]}, o["json"], f"{argv[0]} already {r['status']}")
        return
    (d / "CANCEL").write_text(now())
    # Interrupt Inspect only: it writes a partial 'cancelled' log, and the worker (left alive) records the outcome.
    if pid_alive(r.get("child")):
        try:
            os.kill(r["child"], signal.SIGINT)
        except OSError:
            pass
    if r.get("status") in ("queued", "running", "interrupted") and not pid_alive(r.get("pid")):
        set_status(d, status="cancelled", finished=now())
    out({"id": argv[0], "cancelled": True}, o["json"], f"cancel sent to {argv[0]}")


def latest_log(d: Path) -> Path | None:
    logs = sorted(d.glob("*.eval"), key=lambda p: p.stat().st_mtime)
    return logs[-1] if logs else None


def cmd_resume(argv):
    _, o = args_of(argv[1:], {"--json": False})
    if not argv:
        die("resume <run>", 2)
    d = run_dir(argv[0])
    log = latest_log(d)
    if not log:
        die("nothing to resume: the run never wrote a log; start it again", 3)
    (d / "CANCEL").unlink(missing_ok=True)
    r = read_json(d / "run.json")
    env = run_env(r["model"])
    logf = open(d / "console.log", "ab")
    p = subprocess.Popen([sys.executable, str(Path(__file__).resolve()), "_retry", argv[0], str(log)], stdout=logf,
                         stderr=logf, stdin=subprocess.DEVNULL, start_new_session=True, env=env)
    out({"id": argv[0], "pid": p.pid}, o["json"], f"resuming {argv[0]} (pid {p.pid}); samples already done are kept")


def cmd_status(argv):
    _, o = args_of(argv, {"--json": False})
    rows = []
    for f in sorted(RUNS.glob("*/run.json")) if RUNS.exists() else []:
        r = read_json(f, {})
        if r.get("status") == "running" and not pid_alive(r.get("pid")):
            r = set_status(f.parent, status="cancelled" if (f.parent / "CANCEL").exists() else "interrupted")
        rows.append({k: r.get(k) for k in ("id", "task", "model", "limit", "epochs", "status", "created", "finished")}
                    | {"progress": progress(f.parent)})
    out(rows, o["json"], "\n".join(f"{r['id']:<44} {r['model']:<36} {r['status']:<11} {r['progress']}" for r in rows)
        or "no runs yet")


def progress(d: Path) -> str:
    """Samples finished: the .eval log is a zip that gains one samples/<id>_epoch_<n>.json per scored sample (flushed in
    small batches while running); Inspect's plain display ('Samples: 12/50') is the fallback."""
    r = read_json(d / "run.json", {})
    total = (r.get("limit") or 0) * (r.get("epochs") or 1)
    log = latest_log(d)
    if log:
        try:
            with zipfile.ZipFile(log) as z:
                done = sum(1 for n in z.namelist() if n.startswith("samples/") and n.endswith(".json"))
            if done:
                return f"{done}/{total}" if total else str(done)
        except (zipfile.BadZipFile, OSError):
            pass  # being written right now
    try:
        tail = (d / "console.log").read_bytes()[-4000:].decode(errors="ignore")
    except OSError:
        return ""
    m = re.findall(r"Samples:\s*(\d+)/\s*(\d+)", tail)
    return f"{m[-1][0]}/{m[-1][1]}" if m else (f"0/{total}" if total else "")


# ── index and results ──────────────────────────────────────────────────────────────────────────────────────────────
SCHEMA = """
CREATE TABLE IF NOT EXISTS runs (id TEXT PRIMARY KEY, task TEXT, task_version TEXT, model TEXT, status TEXT,
  started TEXT, finished TEXT, limit_n INTEGER, epochs INTEGER, seed INTEGER, temperature REAL, max_cost REAL,
  est_cost REAL, cost REAL, input_tokens INTEGER, output_tokens INTEGER, samples_total INTEGER, samples_done INTEGER,
  dataset TEXT, dataset_size INTEGER, inspect_ai TEXT, inspect_evals TEXT, log_path TEXT, framework TEXT,
  log_status TEXT, error TEXT);
CREATE TABLE IF NOT EXISTS scores (run_id TEXT, scorer TEXT, metric TEXT, value REAL,
  PRIMARY KEY (run_id, scorer, metric));
"""

_INDEX_CODE = r"""
import json, sys
from inspect_ai.log import read_eval_log
out = {}
for p in sys.argv[1:]:
    try:
        l = read_eval_log(p, header_only=True)
    except Exception as e:
        out[p] = {"error": str(e)}; continue
    u = l.stats.model_usage or {}
    cost = [x.total_cost for x in u.values() if x.total_cost is not None]
    err = (l.error.message if l.error else None)
    out[p] = {"status": l.status, "error": (err or "")[:2000] or None, "task_version": str(l.eval.task_version), "model": l.eval.model,
      "dataset": l.eval.dataset.name, "dataset_size": l.eval.dataset.samples, "packages": l.eval.packages,
      "started": l.stats.started_at, "finished": l.stats.completed_at,
      "samples_total": l.results.total_samples if l.results else None,
      "samples_done": l.results.completed_samples if l.results else 0,
      "input_tokens": sum(x.input_tokens for x in u.values()), "output_tokens": sum(x.output_tokens for x in u.values()),
      "cost": sum(cost) if cost else None,
      "scores": [{"scorer": s.name, "metrics": {k: m.value for k, m in s.metrics.items()}} for s in (l.results.scores if l.results else [])]}
print(json.dumps(out))
"""


def index() -> int:
    """Rebuild evals.db from the run folders and their Inspect logs (the logs are the truth)."""
    EVALS.mkdir(parents=True, exist_ok=True)
    dirs = sorted(p.parent for p in RUNS.glob("*/run.json")) if RUNS.exists() else []
    logs = {d: latest_log(d) for d in dirs}
    heads = {}
    paths = [str(p) for p in logs.values() if p]
    if paths and engine_ready():
        r = subprocess.run([str(VPY), "-c", _INDEX_CODE, *paths], capture_output=True, text=True)
        heads = json.loads(r.stdout) if r.returncode == 0 and r.stdout.strip() else {}
    tmp = DB.with_suffix(".tmp")
    tmp.unlink(missing_ok=True)
    with sqlite3.connect(tmp) as db:
        db.executescript(SCHEMA)
        for d in dirs:
            r = read_json(d / "run.json", {})
            h = heads.get(str(logs[d]), {}) if logs[d] else {}
            pk = h.get("packages") or {}
            db.execute("INSERT INTO runs VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", (
                r.get("id"), r.get("task"), h.get("task_version"), r.get("model"), r.get("status"),
                h.get("started") or r.get("started"), h.get("finished") or r.get("finished"), r.get("limit"),
                r.get("epochs"), r.get("seed"), r.get("temperature"), r.get("max_cost"),
                (r.get("estimate") or {}).get("usd"), h.get("cost"), h.get("input_tokens"), h.get("output_tokens"),
                h.get("samples_total"), h.get("samples_done"), h.get("dataset"), h.get("dataset_size"),
                pk.get("inspect_ai"), pk.get("inspect_evals"), str(logs[d]) if logs[d] else None, "inspect",
                h.get("status"), redact(h.get("error") or r.get("error"))))
            for s in h.get("scores", []):
                for m, v in s["metrics"].items():
                    if isinstance(v, (int, float)):
                        db.execute("INSERT OR REPLACE INTO scores VALUES (?,?,?,?)", (r.get("id"), s["scorer"], m, v))
    tmp.replace(DB)
    return len(dirs)


def interval(value: float, n: int | None, stderr: float | None, bounded: bool) -> tuple[float, float, str]:
    """95 % interval. Proportions use Wilson (honest at 0 % and 100 % and small n); other metrics value ± 1.96·stderr."""
    if bounded and n:
        z = 1.96
        den = 1 + z * z / n
        mid = (value + z * z / (2 * n)) / den
        half = z * math.sqrt(value * (1 - value) / n + z * z / (4 * n * n)) / den
        return max(0.0, mid - half), min(1.0, mid + half), "wilson"
    if stderr is not None:
        return value - 1.96 * stderr, value + 1.96 * stderr, "normal"
    return value, value, "none"


PROPORTION_METRICS = {"accuracy", "mean", "pass_at_1", "resolved", "pass@1"}


def results_for(rid: str | None = None) -> list[dict]:
    if not DB.exists():
        index()
    q = "SELECT * FROM runs" + (" WHERE id=?" if rid else "") + " ORDER BY started DESC"
    with sqlite3.connect(DB) as db:
        db.row_factory = sqlite3.Row
        runs = [dict(x) for x in db.execute(q, (rid,) if rid else ())]
        for r in runs:
            sc = [dict(x) for x in db.execute("SELECT scorer, metric, value FROM scores WHERE run_id=?", (r["id"],))]
            r["metrics"] = []
            for s in sc:
                if s["metric"] == "stderr":
                    continue
                se = next((x["value"] for x in sc if x["scorer"] == s["scorer"] and x["metric"] == "stderr"), None)
                bounded = s["metric"] in PROPORTION_METRICS and 0 <= s["value"] <= 1
                n = (r["samples_done"] or 0) or None
                lo, hi, how = interval(s["value"], n, se, bounded)
                r["metrics"].append({"scorer": s["scorer"], "metric": s["metric"], "value": s["value"], "stderr": se,
                                     "n": n, "ci95": [round(lo, 4), round(hi, 4)], "ci_method": how})
    return runs


def render_result(rid: str) -> str:
    rs = results_for(rid)
    if not rs:
        return f"{rid}: no results"
    r = rs[0]
    cost = "free" if r["model"].startswith(FREE_PREFIXES) else (f"${r['cost']:.4f}" if r["cost"] is not None else "cost unknown")
    head = (f"{r['task']} · {r['model']} · {r['status']} · {r['samples_done']}/{r['samples_total']} samples · "
            f"{r['input_tokens'] or 0:,} in / {r['output_tokens'] or 0:,} out tokens · {cost}").replace("/None samples", f"/{r['limit_n'] * (r['epochs'] or 1)} samples")
    if r.get("error"):
        head += "\n  error: " + r["error"].strip().splitlines()[-1][:300]
    lines = [head] + [f"  {m['scorer']}/{m['metric']}: {m['value']:.3f}  95% [{m['ci95'][0]:.3f}, {m['ci95'][1]:.3f}] "
                      f"({m['ci_method']}, n={m['n']})" for m in r["metrics"]]
    return "\n".join(lines)


def cmd_results(argv):
    pos, o = args_of(argv, {"--json": False})
    index()
    if pos:
        run_dir(pos[0])
        out(results_for(pos[0]), o["json"], render_result(pos[0]))
    else:
        rs = results_for()
        out(rs, o["json"], "\n".join(render_result(r["id"]) for r in rs) or "no runs yet")


def cmd_index(argv):
    _, o = args_of(argv, {"--json": False})
    n = index()
    out({"runs": n, "db": str(DB)}, o["json"], f"indexed {n} runs into {DB}")


# ── catalog ────────────────────────────────────────────────────────────────────────────────────────────────────────
_CATALOG_CODE = r"""
import json, os, sys, yaml, inspect_evals
base = os.path.dirname(inspect_evals.__file__)
out = []
for folder in sorted(os.listdir(base)):
    p = os.path.join(base, folder, "eval.yaml")
    if not os.path.isfile(p):
        continue
    try:
        y = yaml.safe_load(open(p)) or {}
    except Exception:
        continue
    md = y.get("metadata") or {}
    out.append({"folder": folder, "title": y.get("title"), "group": y.get("group"),
      "description": (y.get("description") or "").strip(), "arxiv": y.get("arxiv"), "version": str(y.get("version")),
      "tags": y.get("tags") or [], "extra": y.get("dependency"),
      "sandbox": bool(md.get("sandbox")), "internet": bool((md.get("requires") or {}).get("internet")),
      "supports_k8s": bool(md.get("supports_k8s")),
      "assets": sorted({a.get("type") for a in (y.get("external_assets") or []) if isinstance(a, dict) and a.get("type")}),
      "tasks": [{"name": t.get("name"), "samples": t.get("dataset_samples"), "human_baseline": t.get("human_baseline")}
                for t in (y.get("tasks") or []) if isinstance(t, dict)]})
print(json.dumps(out))
"""


def cmd_catalog(argv):
    _, o = args_of(argv, {"--refresh": False, "--json": False})
    need_engine(o["json"])
    info = engine_info()
    cat = read_json(CATALOG, {})
    if o["refresh"] or cat.get("inspect_evals") != info.get("inspect_evals"):
        r = subprocess.run([str(VPY), "-c", _CATALOG_CODE], capture_output=True, text=True)
        if r.returncode != 0:
            die(f"catalog scan failed: {r.stderr.strip()[-400:]}", 8, o["json"])
        starter = read_json(HERE / "starter.json", {"shelf": []})
        shelf = {s["task"]: dict(s, rank=i) for i, s in enumerate(starter["shelf"])}
        benches = json.loads(r.stdout)
        for b in benches:
            picks = [shelf[t["name"]] for t in b["tasks"] if t["name"] in shelf]
            b["starter"] = [{k: p[k] for k in ("task", "teaches", "rank")} | ({"milestone": p["milestone"]} if "milestone" in p else {})
                            for p in picks]
            b["category"] = picks[0]["category"] if picks else (b["group"] or "Other")
        benches.sort(key=lambda b: (min((s["rank"] for s in b["starter"]), default=999), b["category"], b["folder"]))
        cat = {"inspect_ai": info.get("inspect_ai"), "inspect_evals": info.get("inspect_evals"), "scanned": now(),
               "categories": starter.get("categories", []), "benchmarks": benches,
               "count": len(benches), "tasks": sum(len(b["tasks"]) for b in benches)}
        write_json(CATALOG, cat)
    if o["json"]:
        out(cat, True)
        return
    lines = [f"{cat['count']} benchmarks · {cat['tasks']} tasks · inspect-evals {cat['inspect_evals']}"]
    for b in cat["benchmarks"]:
        mark = "★" if b["starter"] else " "
        need = ",".join(x for x, f in (("sandbox", b["sandbox"]), ("internet", b["internet"])) if f)
        lines.append(f"{mark} {b['category']:<22} {b['folder']:<24} {(b['title'] or '')[:60]:<60} {need}")
    print("\n".join(lines))


# ── main ───────────────────────────────────────────────────────────────────────────────────────────────────────────
COMMANDS = {"setup": cmd_setup, "doctor": cmd_doctor, "catalog": cmd_catalog, "providers": cmd_providers,
            "prices": cmd_prices, "estimate": cmd_estimate, "run": cmd_run, "status": cmd_status, "cancel": cmd_cancel,
            "resume": cmd_resume, "results": cmd_results, "index": cmd_index, "_worker": cmd_worker}


def main(argv: list[str]) -> None:
    if argv[:1] == ["_retry"]:
        rc = work(argv[1], retry_log=argv[2])
        sys.exit(0 if rc == 0 else 1)
    if not argv or argv[0] in ("-h", "--help", "help") or argv[0] not in COMMANDS:
        print(__doc__)
        sys.exit(0 if not argv or argv[0] in ("-h", "--help", "help") else 2)
    COMMANDS[argv[0]](argv[1:])


if __name__ == "__main__":
    main(sys.argv[1:])
