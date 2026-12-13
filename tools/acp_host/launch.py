"""Clean launch of a hosted ACP agent (ONR-14): an allow-listed environment, a private home per profile.

Nothing from the owner's shell reaches the agent: no API keys, no tokens, no login shell. The only model
credentials it gets are the gateway's loopback URL and throwaway token.
"""
from __future__ import annotations

import json
import os
from pathlib import Path

# Variables copied from the parent, and only these. Everything else (OPENAI_API_KEY, GITHUB_TOKEN, ...) is dropped.
ENV_ALLOW = ("HOME", "USER", "LOGNAME", "LANG", "LC_ALL", "TMPDIR", "SHELL")
SAFE_PATH = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin"

# The Hermes toolsets a One Roof profile may turn on. `terminal`, `code_execution` and `delegation` are never
# offered: Hermes runs its terminal without asking (spike finding 4), so One Roof keeps Shell to itself.
HERMES_TOOLSETS_OK = ("web", "search", "file", "todo", "memory", "vision", "session_search", "clarify")
HERMES_TOOLSETS_DEFAULT = ("web", "file", "todo")
HERMES_TOOLSETS_NEVER = ("terminal", "code_execution", "delegation", "computer_use", "cronjob")


def clean_env(parent: dict[str, str] | None = None, extra: dict[str, str] | None = None) -> dict[str, str]:
    parent = dict(os.environ if parent is None else parent)
    env = {k: parent[k] for k in ENV_ALLOW if parent.get(k)}
    env.setdefault("LANG", "en_US.UTF-8")
    env["PATH"] = SAFE_PATH
    env["TERM"] = "dumb"
    env["NO_COLOR"] = "1"
    env.update(extra or {})
    return env


def hermes_toolsets(requested: list[str] | None) -> list[str]:
    asked = list(requested or HERMES_TOOLSETS_DEFAULT)
    bad = [t for t in asked if t in HERMES_TOOLSETS_NEVER or t not in HERMES_TOOLSETS_OK]
    if bad:
        raise ValueError(f"toolsets not allowed in a One Roof profile: {', '.join(bad)}")
    return asked


def write_hermes_config(home: Path, *, model: str, base_url: str, api_key: str, toolsets: list[str]) -> Path:
    """The locked config.yaml for a profile. Rewritten at every launch so a stale or hand-edited file can't
    re-open the terminal or point the agent past the gateway."""
    home.mkdir(parents=True, exist_ok=True)
    lines = [
        "# Written by One Roof at every launch (ONR-14). Edits here are overwritten.",
        "_config_version: 58",
        "updates:\n  check: false",
        "model_catalog:\n  enabled: false",
        "security:\n  allow_lazy_installs: false",
        "approvals:\n  mode: manual\n  timeout: 1800",  # 30 min to answer a card from the phone; then deny
        "terminal:\n  home_mode: profile",
        "skills:\n  hub_sync: false",
        # No "tool search" bridge (tool_search / tool_describe / tool_call): the model sees exactly the tools above.
        "tools:\n  tool_search: false",
        "plugins:\n  enabled: []",
        "_default_plugins_installed: []",
        "platform_toolsets:\n  acp:\n" + "".join(f"    - {t}\n" for t in toolsets).rstrip("\n"),
        "agent:\n  disabled_toolsets:\n" + "".join(f"    - {t}\n" for t in HERMES_TOOLSETS_NEVER).rstrip("\n"),
        "model:\n"
        f"  default: {_q(model)}\n"
        "  provider: \"custom\"\n"
        f"  base_url: {_q(base_url)}\n"
        f"  api_key: {_q(api_key)}\n"
        "  streaming: false",
    ]
    p = home / "config.yaml"
    p.write_text("\n".join(lines) + "\n")
    p.chmod(0o600)
    return p


def _q(s: str) -> str:
    return json.dumps(s)


def hermes_command(install_dir: Path) -> list[str]:
    """argv for `hermes acp` from a source install (the repo's own env runner), as in the spike."""
    runner = install_dir / "scripts" / "run-in-hermes-env"
    if not runner.exists():
        raise FileNotFoundError(f"Hermes is not installed at {install_dir} (no scripts/run-in-hermes-env)")
    return [str(runner), "python", "-m", "hermes_cli.main", "acp"]


def hermes_env(home: Path, gateway_url: str, gateway_token: str, runtime_dir: Path | None = None,
               parent: dict[str, str] | None = None) -> dict[str, str]:
    """runtime_dir holds Hermes' own Python, Node and browser (~2 GB, 6 min to bootstrap): shared by every
    profile so a new profile doesn't download it again. Config, memory and sessions stay per profile in home."""
    return clean_env(parent, {
        "HERMES_HOME": str(home),
        "HERMES_RUNTIME_DIR": str(runtime_dir or (home / "tools")),
        "OPENAI_BASE_URL": gateway_url,
        "OPENAI_API_KEY": gateway_token,
    })
