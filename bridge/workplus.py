"""ONR-97 · Mac workspace, use case and New Session metadata. Never run an agent."""
import re
import time
from concurrent.futures import ThreadPoolExecutor
from functools import partial
from pathlib import Path

from buildplus import _listdir, _read_json


def obj(v):
    return v if isinstance(v, dict) else {}


def rows(v):
    return [r for r in v if isinstance(r, dict)] if isinstance(v, list) else []


def string(v):
    return v.strip() if isinstance(v, str) else ""


def external(home, path):
    path = string(path)
    if path.startswith("~/"):
        return Path(home) / path[2:]
    if path.startswith("/") and "\0" not in path:
        return Path(path)
    return None


def available(path):
    try:
        if not path or not Path(path).is_file():
            return False
        with Path(path).open("rb") as stream:
            return bool(stream.read(4096).strip())
    except (ValueError, OSError):
        return False


def linear_key(path):
    """LinearWorkspaceStore.readKey also accepts an existing env file."""
    if not available(path):
        return ""
    try:
        lines = [s.strip() for s in Path(path).read_text().splitlines()
                 if s.strip() and not s.lstrip().startswith("#")]
    except (OSError, ValueError):
        return ""
    for line in lines:
        for token in line.replace("=", " ").split():
            token = token.strip(chr(34) + "'`;,")
            if token.startswith("lin_api_"):
                return token
    return lines[0] if lines else ""


def mapping(home):
    data = obj(_read_json(Path(home) / ".config/oneroof/linear-mapping.json"))
    result = {k: {key: v for key, v in obj(data.get(k)).items() if isinstance(v, str)}
              for k in ("states", "typeLabels")}
    hidden = data.get("hiddenTeams")
    result["hiddenTeams"] = [v for v in hidden if isinstance(v, str)] if isinstance(hidden, list) else []
    return result


def roadmap(home, spaces, wid, linear, fetch, failure):
    page = collect(spaces, wid, linear, fetch, "teams", failure)
    hidden = set(mapping(home)["hiddenTeams"])
    page["teams"] = [t for t in page["teams"] if t["key"] not in hidden
                     and t["workspace"] + "::" + t["key"] not in hidden]
    return page


def workspaces(home, primary):
    config = _read_json(Path(home) / ".config/oneroof/linear-workspaces.json")
    result = {"primary": ("Primary", Path(primary))}
    for r in rows(config):
        wid = string(r.get("id"))
        if wid not in result and re.fullmatch(r"[\w.-]+", wid) and r.get("enabled") is True:
            result[wid] = (string(r.get("name")) or wid, external(home, r.get("keyPath")))
    return result


def scoped(spaces, wid, linear):
    if not isinstance(wid, str) or wid not in spaces or not linear_key(spaces[wid][1]):
        raise ValueError("Linear workspace unavailable. Check its key on the Mac.")
    return linear if wid == "primary" else partial(linear, key_path=str(spaces[wid][1]))


def collect(spaces, wid, linear, fetch, field, failure):
    """Parallel reads only. A stale selection must never fall through to another workspace."""
    def one(key):
        name = spaces[key][0]
        try:
            found = fetch(scoped(spaces, key, linear))[field]
            return [dict(r, workspace=key, workspaceName=name) for r in found if r], None
        except (failure, ValueError):
            return [], name

    if wid and wid not in spaces:
        raise ValueError("Unknown Linear workspace")
    with ThreadPoolExecutor(max_workers=4) as pool:
        results = list(pool.map(one, [wid] if wid else spaces))
    failed = [name for _, name in results if name]
    return {field: [r for batch, _ in results for r in batch], "linear": len(failed) < len(results),
            "message": "Check Linear access on the Mac · " + ", ".join(failed) if failed else None}


def usecases(projects):
    out = []
    for p in projects:
        path = Path(p["path"])
        data = obj(_read_json(path / "system.yaml"))
        counts = [sum(f.endswith(".yaml") for f in _listdir(path / d))
                  for d in ("recipes", "agents", "evals/sets")]
        out.append(dict(id=p["id"], name=string(p["name"]) or p["id"], readOnly=p["readOnly"],
                        purpose=string(data.get("purpose")) or string(data.get("description")),
                        customer=string(data.get("customer")), recipes=counts[0], agents=counts[1], evals=counts[2],
                        archetypes=[a for a in data["archetypes"] if isinstance(a, str)]
                        if isinstance(data.get("archetypes"), list) else []))
    return {"cases": out}


def signed_in(home, agent, number):
    home = Path(home)
    base = {"claude": ".claude", "codex": ".codex", "gemini": ".gemini-home", "kimi": ".kimi-code"}
    if agent not in base:
        return None
    folder = home / (base[agent] + ("-%d" % number if number > 1 else ""))
    if agent == "gemini":
        root = (folder if number > 1 else home) / ".gemini"
        active = obj(_read_json(root / "google_accounts.json")).get("active")
        return True if (string(active) or (isinstance(active, (list, dict)) and active) or
                        obj(_read_json(root / "oauth_creds.json"))) else None
    if agent == "kimi":
        if not folder.exists():
            return False
        try:
            files = [f for f in (folder / "credentials").iterdir() if f.suffix == ".json"]
        except OSError:
            return None
        creds = [_read_json(f) for f in files]
        if any(string(obj(c).get(k)) for c in creds for k in ("access_token", "refresh_token")):
            return True
        return False if all(isinstance(c, dict) for c in creds) else None
    file = ((home if number == 1 else folder) / ".claude.json" if agent == "claude" else folder / "auth.json")
    if not file.exists():
        return False
    auth = _read_json(file)
    if not isinstance(auth, dict):
        return None
    if agent == "claude":
        return bool(obj(auth.get("oauthAccount")))
    return bool(string(auth.get("OPENAI_API_KEY")) or
                any(string(obj(auth.get("tokens")).get(k)) for k in ("access_token", "refresh_token", "id_token")))


# HostedModel.verified (including ONR-79). Only labels and presence leave the Mac.
CATALOG = {
    "together": {
        "zai-org/GLM-5.3-Flash": "GLM-5.3-Flash",
        "deepseek-ai/DeepSeek-V4.1-Flash": "DeepSeek V4.1 Flash",
        "openai/gpt-oss-120b": "gpt-oss-120b",
        "MiniMaxAI/MiniMax-M3": "MiniMax M3",
    },
    "fireworks": {
        "accounts/fireworks/models/glm-5p3-flash": "GLM-5.3-Flash",
        "accounts/fireworks/models/glm-5p3": "GLM-5.3",
        "accounts/fireworks/models/kimi-k3": "Kimi K3",
        "accounts/fireworks/models/deepseek-v4p1-flash": "DeepSeek V4.1 Flash",
        "accounts/fireworks/models/minimax-m3": "MiniMax M3",
        "accounts/fireworks/models/minimax-m3p1-flash": "MiniMax M3.1 Flash",
        "accounts/fireworks/models/inkling-2-small": "Inkling 2 Small",
        "accounts/fireworks/models/nemotron-lightning-3p5-30b-a3b": "Nemotron Lightning 3.5",
        "accounts/fireworks/models/hy4-flash": "HY4 Flash",
        "accounts/fireworks/models/muse-spark-open": "Muse Spark Open",
        "accounts/fireworks/models/gpt-oss-120b": "gpt-oss-120b",
    },
    "openrouter": {
        "z-ai/glm-5.3-flash": "GLM-5.3-Flash",
        "qwen/qwen3-coder-next": "Qwen3-Coder-Next",
        "moonshotai/kimi-k2.7-code": "Kimi K2.7 Code",
        "deepseek/deepseek-v4.1-flash": "DeepSeek V4.1 Flash",
        "openai/gpt-oss-120b": "gpt-oss-120b",
        "minimax/minimax-m3": "MiniMax M3",
    },
}


def hosted(home, support, settings):
    providers = obj(_read_json(Path(support) / "evals/providers.json"))
    saved = rows(settings.get("hostedConnections"))
    result = []
    for provider, catalog in CATALOG.items():
        connections = [c for c in saved if c.get("provider") == provider]
        key = obj(providers.get(provider)).get("key_file")
        if not connections and external(home, key):
            connections = [{"keyFile": key}]
        for c in connections or [{}]:
            own = string(c.get("model"))
            models = dict(catalog)
            if own and own not in ("accounts/fireworks/models/inkling-2-mini", "accounts/fireworks/models/qwen4-max",
                                   "Qwen/Qwen3-Coder-Next-FP8", "moonshotai/Kimi-K2.7-Code", "mistralai/devstral-2512"):
                models = {own: catalog.get(own, own), **models}
            result.append(dict(name=string(c.get("name")) or provider, provider=provider,
                               hasKey=available(external(home, c.get("keyFile"))), models=list(models.values())))
    return result


def options(home, support, settings, seats):
    history = rows(_read_json(Path(support) / "usage-history.json"))
    latest = {}
    now = time.time()
    for r in history:
        at, pct, reset = (r.get(k) for k in ("at", "percent", "resets"))
        if not all(isinstance(v, (int, float)) for v in (at, pct)) or not 0 <= pct <= 100:
            continue
        if now - at > 21600 or (isinstance(reset, (float, int)) and reset <= now):
            continue
        key = (string(r.get("seat")), string(r.get("window")))
        if key not in latest or at > latest[key][0]:
            latest[key] = (at, int(pct))
    for s in seats:
        s["signedIn"] = signed_in(home, s["agent"], s["number"])
        for window in ("fiveHour", "sevenDay"):
            sample = latest.get((s["id"], window)) or (s["number"] == 1 and latest.get((s["name"], window)))
            if sample:
                s["usage"] = sample[1]
                break
    return {"seats": seats, "hosted": hosted(home, support, settings)}


def launch_model(body, agent, default):
    if body.get("connection") or body.get("connectionId") or body.get("hostedConnectionID"):
        raise ValueError("Start hosted connections on the Mac")
    model = body.get("model")
    if model is None:
        return default
    if agent not in ("codex", "claude", "gemini", "kimi") or not isinstance(model, str) or not re.fullmatch(
            r"[a-zA-Z0-9][a-zA-Z0-9._:/+-]{0,149}", model):
        raise ValueError("Unsupported CLI model")
    return model
