"""One Roof's LangGraph graphs, laid out as a Veylan ``agents`` workspace library.

* ``review_decision`` — the live review loop's decisions (the graph the One Roof app asks, one event at a time)
* ``review_loop``     — a whole review loop: coder turn, parallel reviewers (``Send``), decide, owner gate
* ``objective_plan``  — an objective's steps as a dependency graph
* ``factory_recipe``  — the five recipe patterns (pipeline, maker/checker, loop-until-check, two answers + judge,
  fan-out/merge)
* ``use_case_run``    — one case through a use case's recipe, with a sign-off that pauses for a person (VLN-270)
* ``checkpoint``      — checkpointers by URL (memory, SQLite, Postgres)

Each graph module has a ``build_<name>_graph(..., checkpointer=None, store=None)`` factory that returns a compiled
graph with typed input, output and context schemas. Work done outside the graph (agent sessions) comes in through
the run's context as a ``SessionExecutor``.
"""
