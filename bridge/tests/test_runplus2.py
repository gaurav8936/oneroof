"""ONR-95 · Mac-shaped fixtures only. No app, live store, browser or kit."""
import os as _os
import sys as _sys
_sys.path.insert(0, _os.path.join(_os.path.dirname(__file__), ".."))
_sys.path.insert(0, _os.path.dirname(__file__))
from _cases import cases, raises  # noqa: E402,F401  (stdlib unittest; review R1 #4)
from datetime import datetime
import json
from pathlib import Path
import sqlite3
import subprocess
import sys
from unittest.mock import patch


sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import runplus2 as plus
import tabs

NOW = datetime(2026, 12, 15, 12).timestamp()


def fixture_isolate(monkeypatch, tmp_path):
    monkeypatch.delenv("ONEROOF_TELEMETRY_DIR", raising=False)
    monkeypatch.delenv("AE_CONFIG", raising=False)
    monkeypatch.setenv("HOME", str(tmp_path))


def put(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data))


def rows(page, index=0):
    return page["sections"][index]["rows"]


def check_empty_and_broken(tmp_path):
    put(tmp_path/"telemetry/settings.json", [])
    put(tmp_path/"targets.json", {"targets": "oops"})
    put(tmp_path/"telemetry/agent-traces.json", {"spans": {"x": [None, {}]}})
    assert not rows(plus.spans(tmp_path))
    assert not rows(plus.targets(tmp_path))
    assert not rows(plus.runs(tmp_path/"missing", None, loops=[]))
    assert not plus.cost(None, tmp_path)["ledger"]
    assert rows(plus.settings(tmp_path))[0]["subtitle"] == "14"


def check_settings_allowlist(tmp_path):
    put(tmp_path/"telemetry/settings.json", dict(export=dict(enabled=True, publicKey="hidden", baseURL="hidden"),
        alerts=dict(errorsPerHour=3), redaction=dict(custom=["hidden"]), sampleRate=.25))
    page = plus.settings(tmp_path)
    assert "hidden" not in str(page)
    assert rows(page, 3)[0]["subtitle"] == "On"
    assert rows(page, 2)[2]["subtitle"] == "3"
    assert rows(page)[2]["subtitle"] == "0.25"


def span(sid, start, duration, parent=None, **attrs):
    return dict(traceId="a+b", spanId=sid, parentSpanId=parent, start=(NOW+start)*1000,
                end=(NOW+start+duration)*1000, source="agent", name=sid, attributes=attrs)


def check_agent_cache_and_waterfall(tmp_path):
    root = span("root", -20, 20, **{"oneroof.cost_usd": 2, "oneroof.account": "seat"})
    child = span("chat", -10, 5, "root", **{"gen_ai.operation.name": "chat", "oneroof.cost_usd": 2,
                                         "gen_ai.usage.output_tokens": 22})
    put(tmp_path/"telemetry/agent-traces.json", {"spans": {"secret/path": [child, root]}})
    traces = plus.spans(tmp_path, now=NOW, search="SEAT")
    assert "secret/path" not in str(traces)
    assert rows(traces)[0]["subtitle"].endswith("$2.0000")
    assert not rows(plus.spans(tmp_path, now=NOW, search="other"))
    waterfall = rows(plus.spans(tmp_path, "a+b", NOW))
    assert waterfall[1]["depth"] == 1 and waterfall[1]["offset"] == .5 and waterfall[1]["width"] == .25
    assert "output_tokens" in waterfall[1]["detail"]
    assert plus.analytics(tmp_path, NOW)[0]["rows"][0]["subtitle"] == "$2.0000"


def check_tools_and_quota(tmp_path):
    d = tmp_path/"telemetry"
    d.mkdir()
    calls = [span(str(n), -100, n, **{"gen_ai.tool.name": "test"}) for n in (2, 3, 9)]
    calls[0]["status"] = dict(code="error", message="failed")
    (d/"spans-2026-12-15-app.jsonl").write_text("bad\n"+"\n".join(map(json.dumps, calls)))
    points = [dict(name="seat.quota_percent", attributes=dict(seat="A"), at=(NOW-t)*1000,
                   value=v) for t, v in [(0, 36), (1800, 30)]]
    (d/"metrics-2026-12-15-app.jsonl").write_text("\n".join(map(json.dumps, points)))
    parts = plus.analytics(tmp_path, NOW)
    assert parts[2]["rows"][0]["detail"] == "failed"
    assert "p95 9.00s" in str(parts[3])
    assert "+12.0% / h" in str(parts[4])


def check_targets(tmp_path):
    put(tmp_path/"targets.json", {"targets": {"z": {"kind": "engine-direct", "token": "secret"}, "../bad": {}}})
    put(tmp_path/"state/z.json", dict(health=dict(healthy=False, package=dict(version="v2")),
        rollouts=[dict(kind="deploy", status="old"), dict(kind="rollback", status="new")],
        atlas=dict(admin=True, workspaces=[dict(name="lab", targets=[dict(name="runner", current=dict(revision="abc"))])])))
    result = plus.targets(tmp_path)
    assert "secret" not in str(result) and "bad" not in str(result)
    assert "not healthy" in rows(result)[0]["title"]
    assert "new" in rows(result)[1]["title"] and "abc" in str(result)


def check_promote_checks_and_bundles(tmp_path):
    system = dict(id="test", up=True, package={"manifest": {"images": {"worker": "a:latest"}}},
                  evals={"sets": [dict(id="math", must_pass={"failure_max": 0, "score": 1},
                                       last_run={"metrics": {"failure": {"k": 1, "n": 10}}})]})
    put(tmp_path/"studio-bundles/test/v2.tar.gz", {})
    with patch.object(plus.runplace, "ship", return_value={"systems": [system]}):
        data = plus.ship(tmp_path)
    assert "Floating images" in str(data) and "failure_max" in str(data) and "no valid measurement" in str(data)
    assert "v2" in rows(data, 1)[0]["title"]
    system["id"] = "emulator"
    assert "Mocked" in str(plus.exam_checks(system))


def check_project_trials(tmp_path):
    put(tmp_path/"package/manifest.yaml", dict(version="v3", env={"key": "hidden"}, models={"chat": "m"}))
    put(tmp_path/"ship/environments.yaml", dict(environments=[dict(id="prod", kind="cluster")]))
    with patch.object(subprocess, "run", return_value=subprocess.CompletedProcess([], 1, b"ship-gate: stale")) as run:
        page = plus.package([dict(id="x", path=str(tmp_path))], "x")
    assert run.call_args.args[0][1:] == ["ship-gate", "--project", str(tmp_path)]
    assert "hidden" not in str(page) and "stale" in str(page) and "cluster" in str(page)


def fixture_ledger(tmp_path):
    path = tmp_path/"loops/ledger.sqlite"
    path.parent.mkdir()
    with sqlite3.connect(path) as db:
        db.execute("create table runs(id text, loop text, started text, result text, journal_ref text)")
        db.execute("insert into runs values('kit1','task','2026-12-15T09:00:00','failed','journal:runs/a.md')")
        db.execute("insert into runs values('kit2','other','2026-12-14T15:00:00','ok','runs/../secret.md')")
    return str(path)


def check_today_and_missed(ledger):
    loops = [dict(name="task", on=True, schedule="0 * * * *")]
    today = plus.runs(ledger, None, "today", NOW, loops)
    assert len(rows(today)) == 3
    assert "Missed" in str(today) and "kit2" not in str(today)
    assert "kit2" in str(plus.runs(ledger, None, "24h", NOW, loops))
    assert not plus.slots("*/0 * * * *", NOW, NOW+3600)
    # review R1 #6: kit loops write "cron <5 fields>"; the same slots, and the loop counts as missed/tonight the same way
    assert plus.slots("cron 0 * * * *", NOW, NOW+7200) == plus.slots("0 * * * *", NOW, NOW+7200)
    assert plus.slots("cron 0 * * * *", NOW, NOW+7200)
    cron = [dict(name="task", on=True, schedule="cron 0 * * * *")]
    with_cron = plus.runs(ledger, None, "today", NOW, cron)
    assert len(rows(with_cron)) == len(rows(today)) and "Missed" in str(with_cron)


def check_tonight(tmp_path, ledger):
    dbpath = tmp_path/"sessions.sqlite"
    with sqlite3.connect(dbpath) as db:
        db.execute("create table schedules(session_id,kind,hour,minute,last_run)")
        db.execute("insert into schedules values('late','nightly',1,15,null)")
        db.execute("insert into schedules values('done','tonight',23,15,1)")
    page = plus.runs(ledger, dbpath, "tonight", NOW, [dict(name="task", on=True, schedule="0 20 * * *")])
    assert [r["title"] for r in rows(page)] == ["task", "late"]


def check_reports_and_running(tmp_path, ledger):
    journal = tmp_path/"journal"
    put(journal/"runs/a.md", "findings")
    put(journal/"secret.md", "private")
    assert "findings" in str(plus.report(ledger, "kit1", [journal]))
    assert "private" not in str(plus.report(ledger, "kit2", [journal]))
    assert plus.report(ledger, "unknown") is None
    folder = tmp_path/"loops/live"
    put(folder/"state.json", dict(run=dict(id="a", started="2026-12-15T11:55:00")))
    put(folder/"rounds.jsonl", dict(runId="a", checkOutput="checked"))
    assert "checked" in str(plus.report(ledger, "roofd-live-a"))


def check_browsers():
    def fake(args, timeout=None):
        if "pgrep" in args[0]:
            return (0 if args[-1] in ("Safari", "Google Chrome") else 1), "", ""
        if "Safari" in args[2]:
            return 1, "", "-1743"
        return 0, tabs.US.join(["10", "1", "true", "https://example.test", "Remote"]) + tabs.RS, ""
    results = list(tabs.browser_tabs(fake))
    assert results[0][1][0][3] == "https://example.test"
    assert "Automation" in results[1][2]
    with patch.object(tabs, "browser_tabs", return_value=results):
        assert "Remote" in str(plus.browser_tabs())


def check_paired_routes(tmp_path, ledger, monkeypatch):
    import roof_bridge as rb
    monkeypatch.setattr(rb, "SUPPORT", str(tmp_path))
    monkeypatch.setattr(rb, "STORE", str(tmp_path/"sessions.sqlite"))
    monkeypatch.setattr(rb.desk, "ledger_path", lambda: ledger)
    monkeypatch.setattr(plus.runplace, "loops", lambda *_: {"loops": []})
    monkeypatch.setattr(plus.runplace, "ship", lambda *_: {"systems": []})
    monkeypatch.setattr(rb.sandbox, "project_roots", lambda: {})
    monkeypatch.setattr(rb.parity, "read_defaults", lambda: {})
    monkeypatch.setattr(rb.buildplus, "projects", lambda *_: [])
    monkeypatch.setattr(tabs, "browser_tabs", lambda: [])
    monkeypatch.setenv("ONEROOF_SHIP_HOME", str(tmp_path))
    h = rb.Handler.__new__(rb.Handler)
    h.path = "/api/trace/spans"
    h.authorized = lambda: False
    assert h.route("GET")[0] == 401
    h.authorized = lambda: True
    for path in ("trace/spans?trace=a%2Bb", "trace/settings", "trace/cost", "ship/targets",
                 "ship/package", "ship", "loops/runs", "loops/runs/kit1", "resources/tabs"):
        h.path = "/api/" + path
        status, page = h.route("GET")
        assert status == 200 and "sections" in page, path
        json.dumps(page, allow_nan=False)
    h.path = "/api/loops/runs/not-found"
    assert h.route("GET")[0] == 404


TestRunPlus2 = cases(globals(), autouse=('isolate',))
