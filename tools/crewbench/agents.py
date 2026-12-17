"""crewbench · agent adapters (ONR-99).

One function, run_turn(), drives any coding agent headless for one turn (a new conversation or a resumed one) and
returns what it said plus the usage it reported. Agents: claude, codex, kimi, agy (Antigravity), oc:<model>
(an open-weight model on Fireworks through OpenCode).

Claude runs on the second Claude slot (~/.claude-2) so the benchmark does not share the orchestrating session's seat.
Personal API keys are removed from the environment: closed models run on the owner's subscriptions only.
"""
from __future__ import annotations

import json
import os
import subprocess
import time
from dataclasses import dataclass, field, asdict
from pathlib import Path

HOME = Path.home()
# ONR-120: where crewbench keeps its data and tools on this Mac comes from the environment (never a path in the repo).
#   CREWBENCH_DATA      task bank, runs, venv (default ~/crewbench-data; never committed)
#   CREWBENCH_OPENCODE  the opencode binary for open-weight runs (default: opencode on PATH)
#   CREWBENCH_SECRET    a command that prints a secret: `<cmd> get <item>` (default: none; open-weight runs need it)
#   CREWBENCH_FIREWORKS_ITEM  the secret's item name for the Fireworks key (default: fireworks)
DATA = Path(os.environ.get("CREWBENCH_DATA") or (HOME / "crewbench-data")).expanduser()
OPENCODE = Path(os.environ.get("CREWBENCH_OPENCODE") or "opencode").expanduser()
SECRET = Path(os.environ.get("CREWBENCH_SECRET") or "secret").expanduser()
FIREWORKS_ITEM = os.environ.get("CREWBENCH_FIREWORKS_ITEM") or "fireworks"

STRIP_ENV = ("ANTHROPIC_API_KEY", "OPENAI_API_KEY", "GEMINI_API_KEY", "GOOGLE_API_KEY", "FIREWORKS_API_KEY",
             "CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SSE_PORT")

# Fireworks list prices per million tokens (One Roof HostedConnections.swift, verified 2026-12-16).
FW_PRICES = {
    "glm-5p3-flash": (0.15, 0.5), "glm-5p3": (1.4, 4.4), "kimi-k3": (3.0, 15.0),
    "deepseek-v4p1-flash": (0.3, 1.2), "minimax-m3": (0.3, 1.2), "minimax-m3p1-flash": (0.15, 0.6),
}


@dataclass
class Turn:
    agent: str
    model: str | None
    session_id: str | None = None
    text: str = ""
    seconds: float = 0.0
    exit_code: int = 0
    timed_out: bool = False
    input_tokens: int = 0
    cached_input_tokens: int = 0
    output_tokens: int = 0
    cost_usd: float | None = None      # list-price cost when the agent reports one (Claude: API-equivalent; OC: billed)
    subagents_spawned: int = 0          # built-in subagents the agent started itself (Claude reports this)
    error: str = ""
    log: str = ""

    def to_dict(self) -> dict:
        return asdict(self)


def split_agent(spec: str) -> tuple[str, str | None]:
    """'codex' -> ('codex', None); 'claude:claude-sonnet-5-5' -> ('claude', 'claude-sonnet-5-5');
    'oc:glm-5p3-flash' -> ('oc', 'glm-5p3-flash')."""
    if ":" in spec:
        a, m = spec.split(":", 1)
        return a, m
    return spec, None


def family(spec: str) -> str:
    a, m = split_agent(spec)
    if a == "oc":
        return "open-weight"
    return {"claude": "anthropic", "codex": "openai", "kimi": "moonshot", "agy": "google"}.get(a, a)


def _env(extra: dict | None = None) -> dict:
    env = {k: v for k, v in os.environ.items() if k not in STRIP_ENV}
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    env["ATLAS_DM_BRIDGE"] = "1"   # the workspace hooks' own "headless run, stay out of the way" switch
    venv_bin = str(DATA / "venv/bin")
    env["PATH"] = venv_bin + os.pathsep + str(Path(__file__).parent / "bin") + os.pathsep + env.get("PATH", "")
    env["VIRTUAL_ENV"] = str(DATA / "venv")
    if extra:
        env.update(extra)
    return env


_fw_key: str | None = None


def _fireworks_key() -> str:
    global _fw_key
    if _fw_key is None:
        _fw_key = subprocess.run([str(SECRET), "get", FIREWORKS_ITEM], capture_output=True, text=True,
                                 timeout=60).stdout.strip()
    return _fw_key


def _cmd(agent: str, model: str | None, cwd: Path, prompt: str, resume: str | None, no_subagents: bool,
         home: Path) -> tuple[list[str], dict]:
    extra: dict = {}
    if agent == "claude":
        extra["CLAUDE_CONFIG_DIR"] = str(HOME / ".claude-2")
        # No user settings: the owner's Stop/SessionEnd hooks (workspace scans, recaps, speech) would hold `claude -p`
        # open for minutes and write into the workspace. Project/local settings of the run repo still apply (none).
        c = ["claude", "-p", prompt, "--output-format", "json", "--permission-mode", "bypassPermissions",
             "--setting-sources", "project,local"]
        if model:
            c += ["--model", model]
        if resume:
            c += ["--resume", resume]
        if no_subagents:
            c += ["--disallowedTools", "Task", "Agent"]
        return c, extra
    if agent == "codex":
        base = ["codex", "exec"]
        if resume:
            base += ["resume", resume]
        c = base + ["--json", "--dangerously-bypass-approvals-and-sandbox", "--skip-git-repo-check"]
        if not resume:
            c += ["-C", str(cwd)]
        if model:
            c += ["-m", model]
        return c + [prompt], extra
    if agent == "kimi":
        c = ["kimi", "-p", prompt, "--output-format", "stream-json"]
        if model:
            c += ["-m", model]
        if resume:
            c += ["-S", resume]
        return c, extra
    if agent == "agy":
        c = ["agy", "-p", prompt, "--output-format", "json", "--dangerously-skip-permissions"]
        if model:
            c += ["--model", model]
        if resume:
            c += ["--conversation", resume]
        return c, extra
    if agent == "oc":
        home.mkdir(parents=True, exist_ok=True)
        cfg = home / "cfg" / "opencode"
        cfg.mkdir(parents=True, exist_ok=True)
        (cfg / "opencode.json").write_text(json.dumps({
            "$schema": "https://opencode.ai/config.json",
            "permission": {"edit": "allow", "bash": "allow", "webfetch": "deny", "external_directory": "allow"}}))
        extra.update({"FIREWORKS_API_KEY": _fireworks_key(), "XDG_CONFIG_HOME": str(home / "cfg"),
                      "XDG_DATA_HOME": str(home / "data"), "XDG_STATE_HOME": str(home / "state"),
                      "XDG_CACHE_HOME": str(home / "cache")})
        c = [str(OPENCODE), "run", "--format", "json", "--dir", str(cwd), "-m",
             f"fireworks-ai/accounts/fireworks/models/{model}"]
        if resume:
            c += ["-s", resume]
        return c + [prompt], extra
    raise ValueError(f"unknown agent {agent}")


def _parse(agent: str, model: str | None, out: str, t: Turn) -> None:
    if agent == "claude":
        try:
            d = json.loads(out.strip().splitlines()[-1] if out.strip() else "{}")
        except json.JSONDecodeError:
            t.error = "unparseable claude output"
            return
        t.session_id = d.get("session_id")
        t.text = d.get("result") or ""
        u = d.get("usage") or {}
        t.input_tokens = (u.get("input_tokens") or 0) + (u.get("cache_creation_input_tokens") or 0)
        t.cached_input_tokens = u.get("cache_read_input_tokens") or 0
        t.output_tokens = u.get("output_tokens") or 0
        t.cost_usd = d.get("total_cost_usd")
        t.subagents_spawned = ((d.get("subagent_stats") or {}).get("spawned")) or 0
        if d.get("is_error"):
            t.error = str(d.get("subtype") or "error")
        mu = d.get("modelUsage") or {}
        if mu and not t.model:
            t.model = max(mu, key=lambda k: mu[k].get("outputTokens", 0))
    elif agent == "codex":
        texts = []
        for line in out.splitlines():
            try:
                d = json.loads(line)
            except json.JSONDecodeError:
                continue
            ty = d.get("type")
            if ty == "thread.started":
                t.session_id = d.get("thread_id")
            elif ty == "item.completed" and (d.get("item") or {}).get("type") == "agent_message":
                texts.append(d["item"].get("text", ""))
            elif ty == "turn.completed":
                u = d.get("usage") or {}
                cached = u.get("cached_input_tokens") or 0
                t.input_tokens += (u.get("input_tokens") or 0) - cached
                t.cached_input_tokens += cached
                t.output_tokens += (u.get("output_tokens") or 0)
            elif ty in ("error", "turn.failed"):
                t.error = json.dumps(d)[:300]
        t.text = texts[-1] if texts else ""
    elif agent == "kimi":
        texts = []
        for line in out.splitlines():
            try:
                d = json.loads(line)
            except json.JSONDecodeError:
                continue
            if d.get("role") == "assistant" and isinstance(d.get("content"), str) and d["content"].strip():
                if not d["content"].startswith("UserPromptSubmit hook"):
                    texts.append(d["content"])
            if d.get("type") == "session.resume_hint":
                t.session_id = d.get("session_id")
            u = d.get("usage")
            if isinstance(u, dict):
                t.input_tokens += u.get("input_tokens") or u.get("prompt_tokens") or 0
                t.output_tokens += u.get("output_tokens") or u.get("completion_tokens") or 0
        t.text = texts[-1] if texts else ""
    elif agent == "agy":
        try:
            d = json.loads(out.strip()[out.strip().find("{"):] if "{" in out else "{}")
        except json.JSONDecodeError:
            t.error = "unparseable agy output"
            return
        t.session_id = d.get("conversation_id")
        t.text = d.get("response") or ""
        u = d.get("usage") or {}
        t.input_tokens = u.get("input_tokens") or 0
        t.cached_input_tokens = u.get("cache_read_tokens") or 0
        t.output_tokens = (u.get("output_tokens") or 0) + (u.get("thinking_tokens") or 0)
        if d.get("status") and d["status"] != "SUCCESS":
            t.error = str(d.get("status"))
    elif agent == "oc":
        texts, cost = [], 0.0
        for line in out.splitlines():
            try:
                d = json.loads(line)
            except json.JSONDecodeError:
                continue
            t.session_id = t.session_id or d.get("sessionID")
            p = d.get("part") or {}
            if d.get("type") == "text" and p.get("text"):
                texts.append(p["text"])
            if d.get("type") == "step_finish":
                tk = p.get("tokens") or {}
                t.input_tokens += tk.get("input") or 0
                t.cached_input_tokens += (tk.get("cache") or {}).get("read") or 0
                t.output_tokens += (tk.get("output") or 0) + (tk.get("reasoning") or 0)
                cost += p.get("cost") or 0.0
            if d.get("type") == "error":
                t.error = json.dumps(d)[:300]
        t.text = texts[-1] if texts else ""
        t.cost_usd = round(cost, 6)
        if not cost and model in FW_PRICES:
            pi, po = FW_PRICES[model]
            t.cost_usd = round((t.input_tokens * pi + t.output_tokens * po) / 1e6, 6)


def run_turn(spec: str, cwd: Path, prompt: str, *, resume: str | None = None, no_subagents: bool = False,
             timeout_s: int = 2700, log_path: Path | None = None, env_extra: dict | None = None,
             oc_home: Path | None = None) -> Turn:
    agent, model = split_agent(spec)
    t = Turn(agent=agent, model=model)
    cmd, extra = _cmd(agent, model, cwd, prompt, resume, no_subagents, oc_home or (cwd.parent / ".oc-home"))
    env = _env({**extra, **(env_extra or {})})
    start = time.time()
    try:
        p = subprocess.run(cmd, cwd=str(cwd), env=env, capture_output=True, text=True, timeout=timeout_s,
                           stdin=subprocess.DEVNULL)
        out, err, t.exit_code = p.stdout, p.stderr, p.returncode
    except subprocess.TimeoutExpired as e:
        out = (e.stdout or b"").decode() if isinstance(e.stdout, bytes) else (e.stdout or "")
        err = (e.stderr or b"").decode() if isinstance(e.stderr, bytes) else (e.stderr or "")
        t.timed_out, t.exit_code = True, 124
    t.seconds = round(time.time() - start, 1)
    _parse(agent, model, out, t)
    if t.exit_code and not t.error:
        t.error = (err.strip().splitlines() or ["exit %d" % t.exit_code])[-1][:300]
    if log_path:
        log_path.parent.mkdir(parents=True, exist_ok=True)
        log_path.write_text(out + "\n\n=== STDERR ===\n" + err[-20000:])
        t.log = str(log_path)
    return t
