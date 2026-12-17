"""ONR-97 · All data and credentials are fixtures."""
import os as _os
import sys as _sys
_sys.path.insert(0, _os.path.join(_os.path.dirname(__file__), ".."))
_sys.path.insert(0, _os.path.dirname(__file__))
from _cases import cases, raises  # noqa: E402,F401  (stdlib unittest; review R1 #4)
import json
import re
import sys
import time
from pathlib import Path
from unittest.mock import Mock


sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import parity
import roof_bridge as bridge
import workplus as work


def put(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value))
    return path


def fixture_workspace(tmp_path, monkeypatch):
    primary = put(tmp_path / ".config/linear-commit-hook/api-key", "first")
    put(tmp_path / "secret", "second")
    put(tmp_path / ".config/oneroof/linear-workspaces.json", [
        dict(name="Other", id="other", enabled=True, keyPath="~/secret"),
        dict(name="Disabled", id="off", enabled=False, keyPath="~/secret"),
        dict(name="Empty", id="empty", enabled=True, keyPath="~/missing"), None])
    monkeypatch.setattr(bridge, "HOME", str(tmp_path))
    monkeypatch.setattr(bridge, "LINEAR_KEY", str(primary))
    monkeypatch.setattr(bridge, "_linear_cache", {})
    return primary


def request(path, method="GET"):
    handler = Mock(path="/api/" + path)
    handler.body.return_value = {"state": "Done"}
    code, result = bridge.Handler.route(handler, method)
    return code, result, handler


def check_collision_cache_and_search(workspace, monkeypatch):
    def response(req, timeout):
        source = "B" if "second" in req.get_header("Authorization") else "A"
        data = {"i0": {"identifier": "LAB-1", "title": source},
                "teams": {"nodes": [{"key": "LAB", "name": source}]},
                "projects": {"nodes": []}}
        result = Mock()
        result.__enter__ = Mock(return_value=result)
        result.__exit__ = Mock(return_value=False)
        result.read.return_value = json.dumps({"data": data}).encode()
        return result
    monkeypatch.setattr(bridge.urllib.request, "urlopen", response)
    code, out, _ = request("issues?q=LAB-1")
    assert code == 200
    assert [(r["workspace"], r["title"]) for r in out["issues"]] == [("primary", "A"), ("other", "B")]
    assert "Empty" in out["message"] and "secret" not in json.dumps(out)
    assert len(request("issues?q=LAB-1&workspace=other")[1]["issues"]) == 1
    workspace.unlink()
    assert request("issues?q=LAB-1")[1]["issues"][0]["title"] == "B"


def check_workspace_routes_and_audit(workspace, monkeypatch):
    calls = []
    def linear(query, variables=None, ttl=60, key_path=None):
        calls.append(key_path)
        if query.startswith("mutation"):
            return {"issueUpdate": {"success": True}}
        return {"issue": {"id": "abc", "team": {"states": {"nodes": [{"name": "Done", "id": "d"}]}}}}
    monkeypatch.setattr(bridge, "linear", linear)
    monkeypatch.setattr(bridge.desk, "roadmap", lambda call, team: {"teams": [{"key": "LAB"}]})
    assert [r["workspace"] for r in request("roadmap")[1]["teams"]] == ["primary", "other"]
    assert request("issues/LAB-1/states?workspace=other")[1]["states"] == ["Done"]
    code, out, handler = request("issues/LAB-1/state?workspace=other", "POST")
    assert code == 200 and out["status"] == "Done"
    assert calls == [str(bridge.HOME + "/secret")] * 3
    handler.audit.assert_called_once()
    assert request("issues/LAB-1/state?workspace=off", "POST")[0] == 400
    assert len(calls) == 3


def check_settings(workspace, tmp_path):
    put(tmp_path / ".config/oneroof/linear-mapping.json", {"states": {"QA": "Review"}})
    out = parity.settings({"settings": {"shellCards": True, "enableGeminiCLI": True, "hostedRuntime": {"kitDirectory": "/kit"}}},
                          str(workspace), str(tmp_path))
    panes = {p["name"]: str(p["items"]) for p in out["panes"]}
    assert "shellCards" in panes["Permissions"]
    assert "kitDirectory" in panes["Seats & accounts"] and "enableGeminiCLI" in panes["Seats & accounts"]
    assert "Review" in panes["Linear"]
    assert "Other" in panes["Linear"] and "Missing key" in panes["Linear"]
    assert "secret" not in panes["Linear"] and "second" not in panes["Linear"]


def check_sign_in(tmp_path):
    def state(agent, number=1):
        return work.signed_in(tmp_path, agent, number)
    assert state("claude") is False and state("gemini") is None and state("agy") is None
    put(tmp_path / ".claude-2/.claude.json", {"oauthAccount": {"id": "a"}})
    assert state("claude", 2)
    put(tmp_path / ".gemini/google_accounts.json", {"active": "a"})
    assert state("gemini")
    auth = put(tmp_path / ".codex/auth.json", {"tokens": {"access_token": []}})
    assert state("codex") is False
    auth.write_text("{")
    assert state("codex") is None
    put(auth, {"OPENAI_API_KEY": "abc"})
    assert state("codex")
    put(tmp_path / ".kimi-code/credentials/x.json", {"refresh_token": "abc"})
    assert state("kimi")


def check_options(tmp_path):
    put(tmp_path / "evals/providers.json", {"fireworks": {"key_file": "~/key"}})
    put(tmp_path / "key", "never-return")
    put(tmp_path / "usage-history.json", [None, dict(seat="Codex", window="fiveHour", at=time.time()-1, percent=32),
                                         dict(seat="Codex", window="fiveHour", at=time.time(), percent=45)])
    out = work.options(tmp_path, tmp_path, {}, [dict(agent="codex", id="Codex1", name="Codex", number=1)])
    assert out["seats"][0]["usage"] == 45
    fire = next(c for c in out["hosted"] if c["provider"] == "fireworks")
    assert fire["hasKey"] and "Kimi K3" in fire["models"]
    assert "never-return" not in json.dumps(out)
    (tmp_path / "key").write_text(" ")
    saved = {"hostedConnections": [dict(name="Mine", provider="fireworks", keyFile="~/key",
                                         model="accounts/fireworks/models/qwen4-max")]}
    mine = next(c for c in work.hosted(tmp_path, tmp_path, saved) if c["name"] == "Mine")
    assert not mine["hasKey"] and "qwen4-max" not in str(mine)


def check_matches_mac_catalog():
    source = (Path(__file__).resolve().parents[2] / "app/Sources/OneRoofCore/HostedConnections.swift").read_text()
    assert set(re.findall(r'HostedModel\(provider: \.(\w+), id: "([^"]+)", displayName: "([^"]+)"', source)) == {
        (provider, key, value) for provider, models in work.CATALOG.items() for key, value in models.items()}


def check_cases(tmp_path):
    put(tmp_path / "system.yaml", {"customer": "Lab", "purpose": "Assist", "archetypes": ["Desk"]})
    for sub in ("agents", "recipes", "evals/sets"):
        put(tmp_path / sub / "one.yaml", {})
        put(tmp_path / sub / "one.layout.json", {})
    projects = [dict(id="a", name="A", path=tmp_path, readOnly=True)]
    row = work.usecases(projects)["cases"][0]
    assert row["agents"] == row["recipes"] == row["evals"] == 1 and row["customer"] == "Lab"
    (tmp_path / "system.yaml").write_text("{")
    assert work.usecases(projects)["cases"][0]["purpose"] == ""


def check_launch():
    assert work.launch_model({"model": "opus"}, "claude", "sonnet") == "opus"
    for body in ({"model": "--bad"}, {"connection": "paid"}, {"model": "a;touch"}):
        with raises(ValueError):
            work.launch_model(body, "claude", "")


def check_env_key_and_hidden_teams(workspace, tmp_path):
    workspace.write_text("# ignored\nLINEAR_API_KEY='lin_api_example'\n")
    assert work.linear_key(workspace) == "lin_api_example"
    put(tmp_path / ".config/oneroof/linear-mapping.json", {"hiddenTeams": ["other::LAB"]})
    result = work.roadmap(tmp_path, work.workspaces(tmp_path, workspace), "", Mock(),
                          lambda call: {"teams": [{"key": "LAB"}]}, RuntimeError)
    assert [r["workspace"] for r in result["teams"]] == ["primary"]


def check_create_cli_model_and_audit(tmp_path, monkeypatch):
    daemon = Mock(return_value={})
    for name, result in {"settings": {}, "resolve_cwd": str(tmp_path), "session_env": {}, "board": [],
                         "_remember_phone_seat": None, "summary": {"id": "mock"}}.items():
        monkeypatch.setattr(bridge, name, Mock(return_value=result))
    monkeypatch.setattr(bridge, "roofd", daemon)
    handler = Mock(path="/api/sessions")
    handler.body.return_value = {"agent": "claude", "model": "sonnet"}
    assert bridge.Handler.route(handler, "POST")[0] == 200
    assert "claude --model sonnet" in daemon.call_args_list[0].args[1]["argv"][-1]
    handler.audit.assert_called_once()


TestWorkPlus = cases(globals())
