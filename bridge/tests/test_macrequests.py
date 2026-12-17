"""0.23.0 · ONR-98 · the helper's side of the app's request folder."""
import json
import os
import sys
import threading
import time

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import macrequests as mr  # noqa: E402


def _app(support, actions=None, at=None, pid=None):
    d = mr.folder(support)
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, "app.json"), "w") as f:
        json.dump({"version": "2.2.6", "actions": actions if actions is not None else list(mr.SESSION_ACTIONS + mr.OTHER_ACTIONS),
                   "at": time.time() if at is None else at, "pid": pid if pid is not None else os.getpid()}, f)


def _answer_once(support, reply, delay=0.2):
    """A stand-in for the app: takes the first request and writes its result."""
    def run():
        d = mr.folder(support)
        end = time.time() + 5
        while time.time() < end:
            for n in os.listdir(d):
                if n.endswith(".json") and not n.endswith(".result.json") and n != "app.json":
                    with open(os.path.join(d, n)) as f:
                        req = json.load(f)
                    time.sleep(delay)
                    out = dict(reply(req), id=req["id"], done=time.time())
                    with open(os.path.join(d, req["id"] + ".result.json"), "w") as f:
                        json.dump(out, f)
                    os.remove(os.path.join(d, n))
                    return
            time.sleep(0.05)
    t = threading.Thread(target=run, daemon=True)
    t.start()
    return t


def test_status_without_app_says_open_or_update(tmp_path):
    st = mr.app_status(str(tmp_path))
    assert st["reading"] is False and st["actions"] == [] and "One Roof" in st["note"]


def test_status_stale_heartbeat_is_not_reading(tmp_path):
    _app(str(tmp_path), at=time.time() - 60)
    st = mr.app_status(str(tmp_path))
    assert st["reading"] is False and st["actions"] == []


def test_status_dead_pid_is_not_reading(tmp_path):
    _app(str(tmp_path), pid=999999)
    assert mr.app_status(str(tmp_path))["reading"] is False


def test_ask_writes_nothing_when_app_not_reading(tmp_path):
    code, out = mr.ask(str(tmp_path), "review.stop", "s1", {}, wait=0.2)
    assert code == 409 and not out["ok"]
    assert not os.path.isdir(mr.folder(str(tmp_path))) or os.listdir(mr.folder(str(tmp_path))) == []


def test_ask_refuses_an_action_the_app_does_not_list(tmp_path):
    _app(str(tmp_path), actions=["review.stop"])
    code, out = mr.ask(str(tmp_path), "session.rename", "s1", {"name": "x"}, wait=0.2)
    assert code == 409 and "update" in out["error"]


def test_ask_validates(tmp_path):
    _app(str(tmp_path))
    assert mr.ask(str(tmp_path), "rm.rf", "s1", {})[0] == 400
    assert mr.ask(str(tmp_path), "review.stop", None, {})[0] == 400
    assert mr.ask(str(tmp_path), "session.rename", "s1", {"name": "x" * 9000})[0] == 400


def test_ask_round_trip_with_only_the_actions_keys(tmp_path):
    _app(str(tmp_path))
    seen = {}

    def reply(req):
        seen.update(req)
        return {"ok": True, "message": "Renamed to %s." % req["args"]["name"]}
    _answer_once(str(tmp_path), reply)
    code, out = mr.ask(str(tmp_path), "session.rename", "abc", {"name": "New name", "evil": "x"}, wait=4)
    assert code == 200 and out["ok"] and out["message"] == "Renamed to New name."
    assert seen["args"] == {"name": "New name"} and seen["session"] == "abc"
    assert os.listdir(mr.folder(str(tmp_path))) == ["app.json"]   # request and result both gone


def test_ask_passes_steps_and_session_back(tmp_path):
    _app(str(tmp_path))
    _answer_once(str(tmp_path), lambda req: {"ok": True, "message": "2 steps", "steps": [{"id": "s1"}, {"id": "s2"}], "session": None})
    code, out = mr.ask(str(tmp_path), "work.plan", None, {"objective": "x", "budget": 5}, wait=4)
    assert code == 200 and len(out["steps"]) == 2 and "session" not in out


def test_ask_booleans_become_on_off(tmp_path):
    _app(str(tmp_path))
    got = {}
    _answer_once(str(tmp_path), lambda req: got.update(req) or {"ok": True, "message": "", "session": "S"})
    code, out = mr.ask(str(tmp_path), "session.new", None, {"agent": "claude", "review": True, "two": False, "rounds": 3}, wait=4)
    assert code == 200 and out["session"] == "S"
    assert got["args"] == {"agent": "claude", "review": "on", "two": "off", "rounds": "3"}


def test_ask_no_answer_is_202_queued(tmp_path):
    _app(str(tmp_path))
    code, out = mr.ask(str(tmp_path), "review.goOn", "s1", {}, wait=0.3)
    assert code == 202 and out["queued"]
    left = [n for n in os.listdir(mr.folder(str(tmp_path))) if n != "app.json"]
    assert left == [out["request"] + ".json"]


def test_mac_row_prefers_the_saved_id():
    assert mr.mac_row("rt1", lambda sid: {"id": "UUID-1"}) == "UUID-1"
    assert mr.mac_row("rt2", lambda sid: None) == "rt2"
