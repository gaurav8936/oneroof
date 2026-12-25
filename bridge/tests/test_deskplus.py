"""ONR-94 · fixtures never consult a real Mac's desk or kit."""
import os as _os
import sys as _sys
_sys.path.insert(0, _os.path.join(_os.path.dirname(__file__), ".."))
_sys.path.insert(0, _os.path.dirname(__file__))
from _cases import cases, raises  # noqa: E402,F401  (stdlib unittest; review R1 #4)
import json
from pathlib import Path
import sqlite3
import time
from unittest.mock import patch

import deskplus as dp


def write(p, data):
    p.parent.mkdir(exist_ok=True, parents=True)
    p.write_text(json.dumps(data))


def check_inbox(tmp_path):
    path = tmp_path / "store"
    with sqlite3.connect(path) as c:
        c.execute("create table decisions(id, session_id, asked_at, answered_at, pattern, choices_json, why)")
        c.executemany("insert into decisions values(?,?,?,null,?,?,?)", [
            (1, "a", 2, "asked:1", None, "later"), (2, "a", 1, "ask:", "[1]", "menu"),
            (3, "b", 1, "finished:", None, "blocked"), (4, "c", 1, "asked:", None, "?"),
            (5, "d", 1, "", None, "permission"), (6, "e", 1, "finished:", None, "done")])
        c.execute("create table objectives(id,json,updated)")
        c.execute("insert into objectives values('o',?,1)", (json.dumps(dict(status="review", plan={"steps": []})),))
    cards = dp.inbox(path, [dict(id=k, needsYou=True) for k in "abcdef"])["cards"]
    assert {r["id"]: (r["kind"], r["tier"]) for r in cards} == {
        "a": ("menu", 0), "b": ("finished", 0), "c": ("question", 1), "d": ("permission", 0),
        "e": ("finished", 2), "f": ("waiting", 2), "plan:o": ("plan", 0)}


def check_decided(tmp_path):
    path = tmp_path / "db"
    with sqlite3.connect(path) as c:
        c.execute("create table decisions(id, answered_at, session_name, chosen, answer)")
        c.execute("insert into decisions values(1,?,'work','yes','allow')", (time.time(),))
        c.execute("insert into decisions values(2,1,'old',null,'deny')")
    result = dp.decided(path, tmp_path / "absent", 7)
    assert [s["answer"] for s in result["sessions"]] == ["yes"]
    assert not result["ledger"]


def check_loops(tmp_path):
    for name, data in [("bad", dict(state="failed")), ("seen", dict(state="failed", failureSeenAt=1)),
                       ("ask", dict(state="needsYou", run=dict(active=dict(runtimeId="s", sessionId="saved"))))]:
        write(tmp_path / name / "loop.json", dict(id=name))
        write(tmp_path / name / "state.json", data)
    path = tmp_path / "ledger"
    with sqlite3.connect(path) as c:
        c.execute("create table runs(loop,started,result)")
        c.execute("insert into runs values('late',?,'ok')", (dp.desk._iso_ago(7200) + "Z",))
        c.execute("create table outcomes(id,run_id,loop,kind,link,title,created,detail,status)")
        c.execute("insert into outcomes values(1,2,'test','report',null,'done','now',null,'staged')")
    out = dp.loop_items(path, [dict(name="late", on=True, schedule="*/15 * * * *")])
    assert [a["kind"] for a in out["alerts"]] == ["asks", "failed", "missed"]
    assert out["alerts"][0]["session"] == "s"
    assert out["items"][0]["id"] == 1
    assert not dp.missed("manual", [1], time.time())


def check_digest(tmp_path):
    root = tmp_path / "flashback/digest"
    write(root / "2026-12-15.json", dict(items=[dict(text="Released", section="shipped", sources=[dict(ref="s")])]))
    write(root / "2026-12-14.json", ["bad"])
    assert dp.flashback(tmp_path)["items"][0]["sources"][0]["ref"] == "s"
    assert not dp.flashback(tmp_path, "2026-12-14")["items"]
    assert not dp.flashback(tmp_path, "../secret")["items"]


def check_seats_and_stories(tmp_path):
    now = time.time()
    write(tmp_path / "usage/Claude1.json", dict(updated=now, rate_limits=dict(
        five_hour=dict(used_percentage=0, resets_at=now + 3600),
        seven_day=dict(used_percentage=95, resets_at=now + 86400))))
    write(tmp_path / "usage/Claude2.json", dict(updated=now - 500, rate_limits=dict(
        five_hour=dict(used_percentage=88, resets_at=now - 60),
        seven_day=dict(used_percentage=12, resets_at=now + 86400))))
    log = tmp_path / ".codex-2/sessions/log.jsonl"
    log.parent.mkdir(parents=True, exist_ok=True)
    log.write_text(
        json.dumps(dict(payload=dict(rate_limits=dict(limit_id="codex", primary=dict(used_percent=23, resets_at=now + 3600))))) + "\n" +
        json.dumps(dict(payload=dict(rate_limits=dict(limit_id="premium", primary=None, secondary=None)))) + "\n"
    )
    with patch.object(dp.desk, "mac_vitals", return_value={}):
        page = dp.home([], tmp_path / "none", tmp_path, tmp_path, [dict(key="A-1", status="In Review", title="Ship")])
    assert page["lead"]["kind"] == "seat"
    assert page["stories"][0]["kind"] == "issue"
    assert [(s["name"], s["five"], s["week"]) for s in page["seats"]] == [
        ("Claude1", 0, 95), ("Codex2", 23, None), ("Claude2", None, 12)
    ]
    # Live snapshot overrides older passive log without duplicating Codex2 and adds Antigravity.
    write(tmp_path / "usage-live.json", dict(updated=now + 10, seats=[
        dict(seat="Codex2", five_hour=5, five_hour_resets=now + 3600, seven_day=40, seven_day_resets=now + 86400, updated=now + 10),
        dict(seat="Antigravity", five_hour=3, five_hour_resets=now + 3600, seven_day=25, seven_day_resets=now + 86400, updated=now + 10),
    ]))
    merged = dp.usage(tmp_path, tmp_path)["seats"]
    by_name = {s["name"]: s for s in merged}
    assert len(merged) == 4
    assert by_name["Codex2"]["five"] == 5 and by_name["Codex2"]["week"] == 40
    assert by_name["Antigravity"]["week"] == 25


def check_bad_files(tmp_path):
    db = tmp_path / "bad"
    db.write_text("bad sqlite")
    write(tmp_path / "usage/bad.json", dict(rate_limits=42))
    assert not dp.usage(tmp_path, tmp_path)["seats"]
    assert not dp.inbox(db, [])["cards"]
    assert not dp.loop_items(db, [])["items"]
    assert not dp.flashback(tmp_path)["days"]


def check_saved_ids_and_headlines(tmp_path):
    store = tmp_path / "sessions.sqlite"
    with sqlite3.connect(store) as c:
        c.execute("create table sessions(json)")
        c.execute("insert into sessions values(?)", (json.dumps(dict(herdrAgent="runtime", conversationId="chat")),))
        c.execute("create table decisions(id, session_id, asked_at, answered_at, pattern)")
        c.execute("insert into decisions values(1, 'UUID', 100, null, 'asked:')")
    data = dp.inbox(store, [dict(id="runtime", uuid="uuid")])
    assert data["cards"][0]["id"] == "runtime"
    source = dict(kind="session", ref="claude:chat")
    write(tmp_path / "flashback/digest/2026-12-15.json",
          dict(headlines=["1"], items=[dict(id="1", section="did", text="Finished", sources=[source])]))
    digest = dp.flashback(tmp_path)
    assert digest["highlights"] == ["Finished"]
    assert digest["items"][0]["sources"][0]["ref"] == "runtime"


def check_routes(tmp_path):
    import roof_bridge as rb
    from types import SimpleNamespace
    req = SimpleNamespace(authorized=lambda: True)
    with patch.multiple(rb, SUPPORT=str(tmp_path), STORE=str(tmp_path / "db"), HOME=str(tmp_path),
                        LINEAR_KEY=str(tmp_path / "no-key"), board=lambda: []), \
            patch.object(dp.desk, "ledger_path", return_value=str(tmp_path / "ledger")), \
            patch.object(dp.runplace, "kit", return_value="{}"), patch.object(dp.desk, "mac_vitals", return_value={}):
        for path, key in [("inbox", "cards"), ("inbox/loops", "alerts"), ("usage", "seats"),
                          ("home", "flash"), ("decided", "sessions"), ("flashback?date=2026-12-15", "days")]:
            req.path = "/api/" + path
            code, data = rb.Handler.route(req, "GET")
            assert code == 200 and key in data


TestDeskPlus = cases(globals())
