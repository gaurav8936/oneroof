#!/usr/bin/env python3
"""Proposal desk · the contract checks on a composed proposal (code, no model). Brightline Studio is fictitious.

The same checks the compose step's experiment scores with (experiments/steps/step_checks.py), as one tool the desk's
check gate calls: the proposal is one JSON object of the contract's shape (validity), every playbook section in order,
prices from the list (amount = qty x unit price), totals add up with at most one allowed discount, every currency
figure in the prose grounded, the intake facts copied, limited Markdown only, the playbook's length, no placeholders.

One JSON request on stdin: {"proposal": {...}, "input": {"intake": {"facts": {...}}}} (the compose step's input, for
the facts and the budget). One answer on stdout: {"result": "ok" | "escalate", "outputs": {"checks": [...],
"failures": [...]}, "summary"}. Exit 0 always (a failed check is an answer, not an error).
"""
import importlib.util
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
STEPS = ROOT / "experiments" / "steps"
spec = importlib.util.spec_from_file_location("step_checks", STEPS / "step_checks.py")
sc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sc)
ORDER = ["json_object", "compose_sections", "compose_prices", "compose_totals", "compose_prose_money",
         "compose_facts", "compose_plain", "compose_length", "no_placeholders"]


def main() -> int:
    req = json.loads(sys.stdin.read() or "{}")
    ctx = {"brief": (STEPS / "brief.json").read_text(), "input": json.dumps(req.get("input") or {})}
    out = json.dumps(req.get("proposal"))
    checks = []
    for name in ORDER:
        ok, detail = getattr(sc, name)(out, {"step": "compose"}, ctx)
        checks.append({"id": name, "passed": bool(ok), "detail": detail})
        if name == "json_object" and not ok:
            break
    failures = [c["id"] for c in checks if not c["passed"]]
    print(json.dumps({"result": "escalate" if failures else "ok", "outputs": {"checks": checks, "failures": failures},
                      "summary": f"{len(checks) - len(failures)} of {len(checks)} checks passed"
                                 + (f"; failed {', '.join(failures)}" if failures else "")}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
