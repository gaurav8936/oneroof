"""Every graph is built the way Veylan's agents repo builds its graphs."""

import importlib
import json
from collections.abc import Callable
from pathlib import Path
from typing import Any

import pytest
from langgraph.graph.state import CompiledStateGraph
from oneroof_graphs.contract import ObjectivePlanSpec, PlanStepSpec, RecipePattern
from oneroof_graphs.factory_recipe import graph as factory_recipe
from oneroof_graphs.objective_plan import graph as objective_plan
from oneroof_graphs.review_decision import graph as review_decision
from oneroof_graphs.review_loop import graph as review_loop
from oneroof_graphs.use_case_run import graph as use_case_run

LIB = Path(__file__).resolve().parents[1]

PLAN = ObjectivePlanSpec(
    title="t", done_when="d", steps=[PlanStepSpec(id="a", title="a", agent="claude", prompt="p")]
)

BUILDERS: dict[str, Callable[[], CompiledStateGraph[Any, Any, Any, Any]]] = {
    "review_decision": review_decision.build_review_decision_graph,
    "review_loop": review_loop.build_review_loop_graph,
    "objective_plan": lambda: objective_plan.build_objective_plan_graph(PLAN),
    "factory_recipe": lambda: factory_recipe.build_factory_recipe_graph(RecipePattern.PIPELINE),
    "use_case_run": lambda: use_case_run.build_use_case_run_graph(
        ["read", "decide"], sign_off=True
    ),
}


@pytest.mark.parametrize("name", sorted(BUILDERS))
def test_factory_returns_a_named_compiled_graph_with_all_three_schemas(name: str) -> None:
    g = BUILDERS[name]()
    assert isinstance(g, CompiledStateGraph)
    assert g.name == name
    assert g.builder.input_schema is not g.builder.state_schema
    assert g.builder.output_schema is not g.builder.state_schema
    assert g.builder.context_schema is not None


@pytest.mark.parametrize("pattern", list(RecipePattern), ids=lambda p: p.value)
def test_every_recipe_pattern_builds(pattern: RecipePattern) -> None:
    assert factory_recipe.build_factory_recipe_graph(pattern).name == "factory_recipe"


def test_langgraph_json_registers_every_spec_independent_graph() -> None:
    spec = json.loads((LIB / "langgraph.json").read_text())
    assert set(spec["graphs"]) == {"review_decision", "review_loop"}
    for name, target in spec["graphs"].items():
        module, attr = target.split(":")
        graph = getattr(importlib.import_module(module), attr)
        assert isinstance(graph, CompiledStateGraph)
        assert graph.name == name


def test_review_decision_input_and_output_are_narrow() -> None:
    g = review_decision.build_review_decision_graph()
    assert set(g.get_input_jsonschema()["properties"]) == {"event"}
    assert set(g.get_output_jsonschema()["properties"]) == {
        "decision",
        "next_phase",
        "send_fix_to_lead",
        "reason",
        "decisions",
    }


def test_objective_plan_rejects_an_unknown_dependency() -> None:
    bad = ObjectivePlanSpec(
        title="t",
        done_when="d",
        steps=[PlanStepSpec(id="b", title="b", agent="claude", prompt="p", depends=["nope"])],
    )
    with pytest.raises(ValueError, match="unknown step nope"):
        objective_plan.build_objective_plan_graph(bad)
