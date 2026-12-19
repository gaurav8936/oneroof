"""ONR-190 · The live review graph is built in the Veylan agents repo's shape, so it can move there unchanged."""

from __future__ import annotations

import json
from pathlib import Path

import pytest
from langgraph.checkpoint.memory import InMemorySaver
from langgraph.checkpoint.sqlite import SqliteSaver

from oneroof_orch.checkpoint import MEMORY_URL, get_checkpointer, sqlite_path
from oneroof_orch.engines import langgraph_review as lg
from oneroof_orch.review_step import ChangeEvent, Engine, StepRequest, VerdictsEvent, thread_id_for

ORCH = Path(__file__).resolve().parents[1]

CHANGE = ChangeEvent(phase="unchanged", fingerprint="fp1", rounds_this_change=0, round_limit=3,
                     next_round_starts_new_change=True)
FINDINGS = VerdictsEvent(round=1, rounds_this_change=1, round_limit=3, merged="FINDINGS", fingerprint="fp1")


def test_graph_declares_input_output_and_context_schemas() -> None:
    g = lg.build_review_graph()
    assert set(g.get_input_jsonschema()["properties"]) == {"event"}
    assert set(g.get_output_jsonschema()["properties"]) == {
        "decision", "next_phase", "send_fix_to_lead", "reason", "decisions"}
    assert g.builder.context_schema is lg.ReviewContext
    assert g.name == "review"


def test_langgraph_json_registers_the_module_level_graph() -> None:
    spec = json.loads((ORCH / "langgraph.json").read_text())
    module, attr = spec["graphs"]["review"].split(":")
    assert module == lg.__name__
    assert getattr(lg, attr) is lg.review


def test_output_schema_hides_the_input_event() -> None:
    out = lg.build_review_graph(checkpointer=InMemorySaver()).invoke(
        lg.ReviewInput(event=CHANGE.model_dump()), config={"configurable": {"thread_id": "t"}},
        context=lg.ReviewContext(session_id="s"))
    assert "event" not in out
    assert out["decision"] == "start_round"


def test_context_is_never_saved_in_the_checkpoint(tmp_path: Path) -> None:
    db = str(tmp_path / "r.sqlite")
    lg.step(StepRequest(session_id="S-ctx", event=CHANGE), db)
    saver = get_checkpointer(db)
    cfg = {"configurable": {"thread_id": thread_id_for(Engine.LANGGRAPH, "S-ctx")}}
    channels = saver.get_tuple(cfg).checkpoint["channel_values"]
    assert "session_id" not in json.dumps(channels, default=str)


def test_history_spans_steps_with_a_fresh_graph_each_time(tmp_path: Path) -> None:
    db = f"sqlite:///{tmp_path / 'r.sqlite'}"
    assert lg.step(StepRequest(session_id="S", event=CHANGE), db).decisions_recorded == 1
    assert lg.step(StepRequest(session_id="S", event=FINDINGS), db).decision == "fix"
    assert [d["decision"] for d in lg.history("S", db)] == ["start_round", "fix"]


def test_checkpointer_is_chosen_by_url(tmp_path: Path) -> None:
    assert isinstance(get_checkpointer(MEMORY_URL), InMemorySaver)
    assert isinstance(get_checkpointer(str(tmp_path / "a.sqlite")), SqliteSaver)
    assert isinstance(get_checkpointer(f"sqlite:///{tmp_path / 'b.sqlite'}"), SqliteSaver)
    assert sqlite_path("sqlite:///x/y.db") == "x/y.db"
    assert sqlite_path("/abs/y.db") == "/abs/y.db"


def test_postgres_url_without_the_extra_says_so() -> None:
    try:
        import langgraph.checkpoint.postgres  # noqa: F401
    except ImportError:
        with pytest.raises(RuntimeError, match="postgres"):
            get_checkpointer("postgresql://localhost/none")
    else:
        pytest.skip("postgres extra installed; a live server test belongs in an integration run")
