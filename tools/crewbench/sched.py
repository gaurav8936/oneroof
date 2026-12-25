#!/usr/bin/env python3
"""crewbench · run a matrix of runs in parallel lanes (ONR-99). Each run is a plain child process: launching runs
through `roof session run` restarted roofd twice on 2026-12-16, so the bench does not touch the daemon.

  sched.py matrix.json [--lanes 4]

matrix.json: a list of {"exp","task","lead","setup","trial", optional "companions","tag","sub_cap","sub_allowed"}.
Runs already finished (result.json present) are skipped, so the scheduler can be restarted at any time.
Per-agent limits keep each subscription from being hammered by too many concurrent leads.
"""
from __future__ import annotations

import json
import subprocess
import sys
import threading
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from agents import DATA, split_agent  # noqa: E402

ROOF = Path.home() / "Projects/labs/oneroof/bin/roof"
PY = DATA / "venv/bin/python"
FW_CAP = 22.0   # Fireworks dollars this study may spend (owner cap $300 on the key, $214 already used; study budget $25)


def fireworks_spent() -> float:
    total = 0.0
    for f in (DATA / "runs").glob("*/*/result.json"):
        r = json.loads(f.read_text())
        parts = r["turns"] + [v for v in r["reviews"] if v] + r.get("delegations", [])
        total += sum((x.get("cost_usd") or 0) for x in parts if x.get("agent") == "oc")
    return total


def uses_fireworks(r: dict) -> bool:
    return r["lead"].startswith("oc:") or "oc:" in (r.get("companions") or "")


LIMIT = {"claude": 2, "codex": 2, "kimi": 2, "agy": 2, "oc": 2}


def run_id(r: dict) -> str:
    tag = r.get("tag", "")
    return f"{r['task']}__{r['lead'].replace(':', '-')}__{r['setup']}{('-' + tag) if tag else ''}__t{r.get('trial', 1)}"


def argv(r: dict) -> list[str]:
    a = [str(PY), str(HERE / "run.py"), "--exp", r["exp"], "--task", r["task"], "--lead", r["lead"],
         "--setup", r["setup"], "--trial", str(r.get("trial", 1))]
    for k in ("companions", "tag", "sub_cap", "sub_allowed", "max_rounds"):
        if r.get(k) not in (None, ""):
            a += ["--" + k.replace("_", "-"), str(r[k])]
    return a


def main() -> int:
    matrix = json.loads(Path(sys.argv[1]).read_text())
    lanes = int(sys.argv[sys.argv.index("--lanes") + 1]) if "--lanes" in sys.argv else 4
    todo = [r for r in matrix if not (DATA / "runs" / r["exp"] / run_id(r) / "result.json").exists()]
    log = (DATA / "runs" / (matrix[0]["exp"] if matrix else "x") / "sched.log")
    log.parent.mkdir(parents=True, exist_ok=True)
    lock = threading.Lock()
    busy: dict[str, int] = {}
    active: list[threading.Thread] = []

    def say(msg: str) -> None:
        line = time.strftime("%H:%M:%S ") + msg
        print(line, flush=True)
        with log.open("a") as f:
            f.write(line + "\n")

    def go(r: dict) -> None:
        rid = run_id(r)
        label = ("cb-" + rid.replace("__", "-"))[:60]
        try:
            out = DATA / "runs" / r["exp"] / f"{rid}.stdout"
            with out.open("w") as f:
                p = subprocess.run(argv(r), cwd=str(HERE), stdout=f, stderr=subprocess.STDOUT, timeout=4 * 3600)
            tail = out.read_text().strip().splitlines()
            say(f"END {rid} (exit {p.returncode}): {tail[-1] if tail else '(no output)'}")
        except Exception as e:  # noqa: BLE001
            say(f"FAIL {rid}: {e}")
        finally:
            with lock:
                busy[split_agent(r["lead"])[0]] -= 1

    say(f"START matrix {sys.argv[1]}: {len(todo)} to run of {len(matrix)}, lanes {lanes}")
    while todo or any(t.is_alive() for t in active):
        active = [t for t in active if t.is_alive()]
        started = False
        if len(active) < lanes:
            with lock:
                for r in todo:
                    ag = split_agent(r["lead"])[0]
                    if uses_fireworks(r) and fireworks_spent() >= FW_CAP:
                        todo.remove(r)
                        say(f"SKIP {run_id(r)}: Fireworks study cap ${FW_CAP} reached")
                        break
                    if busy.get(ag, 0) < LIMIT.get(ag, 2):
                        busy[ag] = busy.get(ag, 0) + 1
                        todo.remove(r)
                        t = threading.Thread(target=go, args=(r,), daemon=False)
                        t.start()
                        active.append(t)
                        say(f"RUN {run_id(r)} ({len(todo)} queued)")
                        started = True
                        break
        if not started:
            time.sleep(5)
    say("ALL DONE")
    return 0


if __name__ == "__main__":
    sys.exit(main())
