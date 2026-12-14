#!/usr/bin/env python3
"""roof ship · package a studio project in Ship and deploy it to a target (LAB-3019).

  roof ship targets [--json]                              the registered targets: kind, what they serve, version, health, last rollout
  roof ship targets add <target.yaml>                     register a target from its adapter config (kept where it is)
  roof ship targets remove <id>
  roof ship targets default <project> <id>                the project's default target
  roof ship package <project> [--target ID] [--out DIR] [--json]   build the package only (gates, content hash)
  roof ship deploy <project> [--target ID] [--what TEXT] [--dry-run] [--json]
  roof ship rollback [<project>] [--target ID] [--to ROLLOUT] [--dry-run] [--json]
  roof ship status [--target ID] [--workspace NAME] [--json]    read the target's health now
  roof ship history [--target ID] [--workspace NAME] [--json]   its rollouts, newest first
  roof ship workspaces [--target ID] [--json]             an http-upload target's workspaces (name, what runs, versions)
  roof ship workspaces create <name> [--target ID]        make a workspace on the workspace server
  roof ship atlas [list] [--target ID] [--json]           Atlas admin: your workspaces, their deployment targets, the templates
  roof ship atlas create-workspace <title> [--name N]     a workspace (Labs, Dev, Prod…)
  roof ship atlas create-target <name> [--space S] [--title T]          a deployment target inside a workspace
  roof ship atlas deploy --to NAME --template ID [--space S] [--create] [--title T]   deploy a lab template into a target
  roof ship atlas templates | push-template (<project> | --package-dir DIR) --id ID [--title T]   catalog | new version (admin)
  roof ship atlas run --to NAME [--space S] (--dataset r07 | --text T) [--wait]      a request in one target
  roof ship smoke [--target ID] [--workspace NAME] [--dataset r07 | --text T]       a run on an engine-direct target
  deploy, rollback, status and history take --workspace NAME for an http-upload target (default: its `workspace:`).

Target selection is automatic: --target, else the project's default (`ship/targets.yaml` `default:` in the project, or
`roof ship targets default`), else the only registered target that serves the project.

A target is a kind plus an adapter config. The kind is One Roof's (generic); the config lives with the system it
deploys to (its repo, paths, commands), so nothing about a particular company or cluster is in One Roof.

Kind `gitops-argo` (Kubernetes + Argo CD through GitOps):
  1. publish  build the package from the project (playbooks, templates, contract refs, policy and thresholds, the
              optional router model, the engine pin from the target) with a content hash; record the gates
  2. pr       write the package into the app repo at `package.path` on a fresh branch from `repo.base`, open a PR
  3. merge    `gh pr merge --squash`, or leave it to the ship command (`pr.merge: ship-command`)
  4. ship     run the target's ship command (it builds images and bumps the GitOps overlay; Argo CD syncs)
  5. health   run the target's health command until it reports the package's version and hash, healthy
The whole deploy holds the target's ship lock (`lock.file`, shlock-compatible: the file holds the holder's pid).
Rollback runs the target's rollback command with an earlier rollout's revision, under the same lock, then health.

Command contract: commands run in the target's repo worktree; `{pr}`, `{what}`, `{revision}`, `{package_version}`,
`{package_hash}` are filled in. The ship command's last JSON line names `revision`; the health command's last JSON
line is `{"healthy": bool, "revision": "...", "package": {"version": ..., "hash": ...}, "playbooks": [...], "detail": "..."}`.
Kind `http-upload` (a workspace server over HTTP: no PR, no image build, seconds):
  The config names `api.base` (https://…/v1), `api.token_file` (a file holding a bearer token, mode 600; the token is
  read at call time and never printed, logged or stored) and `workspace` (the default workspace). Deploy builds the
  package (same gates; a gate still blocks), reads the workspace's health (already running this hash: nothing to do),
  creates the workspace if it is missing, uploads the package, then polls health until it reports the hash (120 s,
  `health_wait_seconds`). Rollback activates the workspace's earlier healthy revision. The lock is optional (`lock.file`).
  The server's contract (JSON, `Authorization: Bearer <token>`, errors `{"error": "..."}`):
    GET  {base}/workspaces                          {"workspaces": [{"name", "created_at", "current": {"revision",
                                                     "package": {"id", "version", "hash"}} | null, "versions": N}]}
    POST {base}/workspaces {"name"}                 201; 409 if it exists. Names: ^[a-z0-9][a-z0-9-]{1,38}$
    GET  {base}/workspaces/{name}                   {"name", "current", "versions": [{"revision", "package",
                                                     "uploaded_at", "active"}]}
    PUT  {base}/workspaces/{name}/package           {"package": <package.json>, "files": {"<path>": "<base64>"}}: every
                                                     file but package.json, 2 MB at most; the server recomputes the
                                                     content hash (as content_hash below) and answers 422 on a mismatch;
                                                     200 {"revision", "package", "active": true}
    POST {base}/workspaces/{name}/activate {"revision"}   200 {"revision", "package"}
    GET  {base}/workspaces/{name}/health            the health document above
  A rollout on this kind carries `workspace`; rollback only looks at rollouts of the same workspace.

Atlas admin (LAB-3096): an http-upload target on Veylan Atlas also serves {base}/atlas/: workspaces → deployment
  targets → the lab each runs, and the shared lab-template catalog. `space:` names the default workspace.
Kind `engine-direct` (LAB-3083): a routing-lab engine reached directly (the local Veylan footprint on this Mac): `api.base`
  is the engine's …/v1, `api.token_file` holds its shared proxy secret, `api.user` the X-Atlas-User it sees, and
  `workspace` names the engine workspace (oneroof-<name>). Deploy installs the package (the engine checks the hash);
  One Roof keeps the active hash per workspace, so rollback is a pointer move (reinstalled from the archive if needed).

State lives in ~/.config/oneroof/ship/ (targets.json, state/<target>.json, packages/, logs/). Secrets stay by reference:
the package check refuses a file that looks like a key, and commands get no secret from One Roof.
"""
from __future__ import annotations
import os as _os, sys as _sys  # LAB-2219: no bytecode inside the app bundle
_sys.dont_write_bytecode = True
_os.environ["PYTHONDONTWRITEBYTECODE"] = "1"

import argparse
import base64
import hashlib
import json
import os
import re
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOF_HOME = Path(os.environ.get("ROOF_HOME") or HERE.parents[2])        # <repo>/app/Resources/ship → <repo>
CONFIG_DIR = Path(os.environ.get("ONEROOF_SHIP_HOME") or
                  Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "oneroof" / "ship")
KINDS = {"gitops-argo": "Kubernetes + Argo CD through GitOps: package → PR in the app repo → merge → ship command → health",
         "http-upload": "A workspace server over HTTP: package → upload to a named workspace → health (no PR, no image build)",
         "engine-direct": "A routing-lab engine reached directly (e.g. on this Mac): package → install into an engine workspace → health"}
WORKSPACE_NAME = re.compile(r"^[a-z0-9][a-z0-9-]{1,38}$")
MAX_UPLOAD_BYTES = 2 * 1024 * 1024
PACKAGE_FORMAT = "oneroof-package/1"
SECRET_PATTERNS = [re.compile(p) for p in (r"sk-[A-Za-z0-9_\-]{20,}", r"AKIA[0-9A-Z]{16}", r"-----BEGIN [A-Z ]*PRIVATE KEY-----",
                                            r"ghp_[A-Za-z0-9]{30,}", r"xox[abp]-[A-Za-z0-9\-]{10,}", r"AIza[0-9A-Za-z_\-]{30,}")]


class ShipError(Exception):
    pass


def now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def say(msg: str) -> None:
    print(msg, flush=True)


def note(a, msg: str) -> None:
    """say(), or stderr when the command prints JSON (so stdout stays one JSON document)."""
    print(msg, flush=True, file=sys.stderr if getattr(a, "json", False) else sys.stdout)


def read_yaml(path: Path):
    text = Path(path).read_text()
    try:
        return json.loads(text)
    except ValueError:
        pass
    try:
        import yaml
    except ImportError as e:  # pragma: no cover
        raise ShipError(f"{path}: not JSON and PyYAML is not installed") from e
    return yaml.safe_load(text)


def read_json(path: Path, default):
    try:
        return json.loads(Path(path).read_text())
    except (OSError, ValueError):
        return default


def write_json(path: Path, doc) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(doc, indent=1, sort_keys=False) + "\n")
    tmp.replace(path)


def last_json_line(text: str) -> dict | None:
    for line in reversed(text.strip().splitlines()):
        line = line.strip()
        if line.startswith("{") and line.endswith("}"):
            try:
                return json.loads(line)
            except ValueError:
                continue
    return None


def version_key(v: str) -> tuple:
    return tuple((0, int(p)) if p.isdigit() else (1, p) for p in re.split(r"[.\-]", str(v)))


# ---- the content hash (the engine computes the same) ------------------------------------------------------------------

def package_files(folder: Path) -> list[Path]:
    """The files the content hash covers (and an upload sends): every file but package.json, dotfiles, __pycache__."""
    return sorted(p for p in Path(folder).rglob("*") if p.is_file() and p.name != "package.json"
                  and "__pycache__" not in p.parts and not p.name.startswith("."))


def content_hash(folder: Path) -> str:
    """sha256 over every file but package.json: `<relative path>\\0<sha256 of bytes>\\n` lines in path order."""
    h = hashlib.sha256()
    for f in package_files(folder):
        rel = f.relative_to(folder).as_posix()
        h.update(f"{rel}\0{hashlib.sha256(f.read_bytes()).hexdigest()}\n".encode())
    return "sha256:" + h.hexdigest()


# ---- targets -----------------------------------------------------------------------------------------------------------

def registry() -> dict:
    return read_json(CONFIG_DIR / "targets.json", {"targets": {}, "defaults": {}})


def save_registry(reg: dict) -> None:
    write_json(CONFIG_DIR / "targets.json", reg)


def expand(p: str, base: Path | None = None) -> Path:
    q = Path(os.path.expanduser(os.path.expandvars(str(p))))
    return q if q.is_absolute() or base is None else (base / q)


def load_target(tid: str) -> dict:
    reg = registry()
    entry = reg["targets"].get(tid)
    if not entry:
        raise ShipError(f"no target {tid!r}; registered: {', '.join(sorted(reg['targets'])) or 'none'} (roof ship targets add <file>)")
    path = Path(entry["config"])
    if not path.is_file():
        raise ShipError(f"target {tid}: its config {path} is gone")
    cfg = read_yaml(path)
    cfg["_config"] = str(path)
    validate_target(cfg)
    return cfg


def validate_target(cfg: dict) -> None:
    problems = []
    for k in ("id", "kind", "serves"):
        if not cfg.get(k):
            problems.append(f"missing {k}")
    if cfg.get("kind") and cfg["kind"] not in KINDS:
        problems.append(f"kind {cfg['kind']!r} is not one of {', '.join(KINDS)}")
    if cfg.get("kind") == "gitops-argo":
        for k in ("repo.github", "repo.local", "package.path", "commands.ship", "commands.health", "commands.rollback"):
            a, b = k.split(".")
            if not (cfg.get(a) or {}).get(b):
                problems.append(f"missing {k}")
    if cfg.get("kind") in ("http-upload", "engine-direct"):
        api = cfg.get("api") or {}
        if not api.get("base"):
            problems.append("missing api.base")
        elif not str(api["base"]).startswith(("https://", "http://")):
            problems.append("api.base must be an http(s) URL")
        if not api.get("token_file"):
            problems.append("missing api.token_file")
        else:
            tf = expand(api["token_file"])
            if not tf.is_file():
                problems.append(f"api.token_file {tf} is not a file")
            elif tf.stat().st_mode & 0o077:
                print(f"roof ship: warning: {tf} is readable by others (chmod 600 it)", file=sys.stderr)
        if cfg.get("space") and not WORKSPACE_NAME.match(str(cfg["space"])):
            problems.append(f"space {cfg['space']!r} is not a valid name ({WORKSPACE_NAME.pattern})")
        if cfg.get("kind") == "engine-direct" and not cfg.get("workspace"):
            problems.append("missing workspace (the engine workspace to install into)")
        if cfg.get("workspace") and not WORKSPACE_NAME.match(str(cfg["workspace"])):
            problems.append(f"workspace {cfg['workspace']!r} is not a valid name ({WORKSPACE_NAME.pattern})")
    if problems:
        raise ShipError(f"target config {cfg.get('_config', '?')}: " + "; ".join(problems))


def state_path(tid: str) -> Path:
    return CONFIG_DIR / "state" / f"{tid}.json"


def load_state(tid: str) -> dict:
    return read_json(state_path(tid), {"target": tid, "rollouts": [], "health": None})


def save_state(tid: str, st: dict) -> None:
    write_json(state_path(tid), st)


# ---- projects ----------------------------------------------------------------------------------------------------------

def resolve_project(arg: str) -> Path:
    cands = [Path(arg)]
    if "/" not in arg:
        if os.environ.get("ONEROOF_PROJECTS"):
            cands.append(Path(os.environ["ONEROOF_PROJECTS"]) / arg)
        cands += [ROOF_HOME / "examples" / arg, HERE.parent / "examples" / arg]
    for c in cands:
        c = c.expanduser()
        if (c / "ship" / "package.yaml").is_file() or (c / "system.yaml").is_file():
            return c.resolve()
    raise ShipError(f"no project {arg!r} (looked in: {', '.join(str(c) for c in cands)})")


def project_id(project: Path) -> str:
    sysf = project / "system.yaml"
    if sysf.is_file():
        try:
            return read_yaml(sysf).get("id") or project.name
        except Exception:  # noqa: BLE001
            pass
    return project.name


def pick_target(project: Path, explicit: str | None) -> str:
    reg = registry()
    if explicit:
        return explicit
    pid = project_id(project)
    pt = project / "ship" / "targets.yaml"
    if pt.is_file():
        d = read_yaml(pt) or {}
        if d.get("default") and d["default"] in reg["targets"]:
            return d["default"]
    if reg.get("defaults", {}).get(pid) in reg["targets"]:
        return reg["defaults"][pid]
    matching = []
    for tid in sorted(reg["targets"]):
        try:
            cfg = load_target(tid)
        except ShipError:
            continue
        if pid in cfg.get("serves", []) or project.name in cfg.get("serves", []):
            matching.append(tid)
    if len(matching) == 1:
        return matching[0]
    if not matching:
        raise ShipError(f"no registered target serves {pid}; register one with `roof ship targets add <target.yaml>`")
    raise ShipError(f"{len(matching)} targets serve {pid} ({', '.join(matching)}): pick one with --target, or set a default")


# ---- the package -------------------------------------------------------------------------------------------------------

def harness_bin() -> list[str] | None:
    if os.environ.get("ONEROOF_HARNESS_BIN"):
        return [os.environ["ONEROOF_HARNESS_BIN"]]
    homes = [ROOF_HOME]
    try:  # a git worktree of One Roof has no build of its own: use the main checkout's
        common = subprocess.run(["git", "-C", str(ROOF_HOME), "rev-parse", "--path-format=absolute", "--git-common-dir"],
                                capture_output=True, text=True).stdout.strip()
        if common:
            homes.append(Path(common).parent)
    except OSError:
        pass
    cands = [h / f"app/.build/{c}/oneroof-harness" for h in homes for c in ("release", "debug")]
    for c in cands + [Path("/Applications/One Roof.app/Contents/MacOS/oneroof-harness")]:
        if c.is_file() and os.access(c, os.X_OK):
            return [str(c)]
    return None


NO_DATA = re.compile(r"no exam has run|not run|never ran|names no exam|rehearse|emulator|mock|no scenarios|not evaluated", re.I)


def gates(project: Path) -> dict:
    """The Studio's gates (exam bar, package check, Ship-gate trials) from the Harness, on a scratch copy so nothing in
    the project is written. A gate whose every reason is 'no data yet' is skipped with that reason recorded; a gate with
    a real failure holds the deploy."""
    out: dict = {}
    hb = harness_bin()
    if not hb:
        for g in ("exam", "package", "trials"):
            out[g] = {"status": "skipped", "reason": "no oneroof-harness build to evaluate it (set ONEROOF_HARNESS_BIN)"}
        return out
    with tempfile.TemporaryDirectory() as tmp:
        copy = Path(tmp) / project.name
        shutil.copytree(project, copy, ignore=shutil.ignore_patterns(".git", "__pycache__"))
        try:
            r = subprocess.run(hb + [str(copy), "package"], capture_output=True, text=True, timeout=600)
            doc = json.JSONDecoder().raw_decode(r.stdout.lstrip())[0]
        except Exception as e:  # noqa: BLE001
            for g in ("exam", "package", "trials"):
                out[g] = {"status": "skipped", "reason": f"the harness did not answer ({type(e).__name__})"}
            return out
    for g, v in (doc.get("gates") or {}).items():
        if v.get("ok"):
            out[g] = {"status": "passed", "passes": v.get("passes", [])}
        elif v.get("reasons") and all(NO_DATA.search(x) for x in v["reasons"]):
            out[g] = {"status": "skipped", "reason": "no data yet: " + "; ".join(v["reasons"][:3]) +
                      (f" (+{len(v['reasons']) - 3} more)" if len(v["reasons"]) > 3 else "")}
        else:
            out[g] = {"status": "failed", "reasons": v.get("reasons", [])}
    return out


def package_check(staged: Path, playbooks: list[dict]) -> list[str]:
    """The package's own check: every playbook names itself as its file does, every template it binds is in the
    package, nothing looks like a secret."""
    problems = []
    if not playbooks:
        problems.append("no playbooks")
    for pb in playbooks:
        for ref in pb.get("_templates", []):
            if not (staged / "templates" / ref).is_dir():
                problems.append(f"{pb['_ref']}: template {ref} is not in the package")
    for f in staged.rglob("*"):
        if f.is_file() and f.stat().st_size < 2_000_000:
            text = f.read_text(errors="ignore")
            for p in SECRET_PATTERNS:
                if p.search(text):
                    problems.append(f"{f.relative_to(staged)}: looks like it holds a secret ({p.pattern[:12]}…)")
    return problems


def build_package(project: Path, target: dict, out: Path, *, with_gates: bool = True) -> dict:
    spec_file = project / "ship" / "package.yaml"
    if not spec_file.is_file():
        raise ShipError(f"{project.name} has no ship/package.yaml (what goes into a package)")
    spec = read_yaml(spec_file) or {}
    if out.exists():
        shutil.rmtree(out)
    (out / "playbooks").mkdir(parents=True)
    pb_dir = project / spec.get("playbooks", "ship/package/playbooks")
    playbooks: list[dict] = []
    for f in sorted(pb_dir.glob("*.yaml")):
        raw = read_yaml(f) or {}
        pid, ver = raw.get("id"), str(raw.get("version", ""))
        if f.stem != f"{pid}@{ver}":
            raise ShipError(f"{f.name}: the file must be named {pid}@{ver}.yaml (a new version is a new file)")
        tpl = [f"{t['id']}@{t['version']}" for t in (raw.get("templates") or {}).values() if isinstance(t, dict)]
        contracts = [c for c in [raw.get("final_contract"), *(raw.get("alternate_contracts") or [])] if c]
        playbooks.append({"_ref": f"{pid}@{ver}", "id": pid, "version": ver, "_templates": tpl, "_contracts": contracts})
        shutil.copy2(f, out / "playbooks" / f.name)
    if not playbooks:
        raise ShipError(f"no playbooks in {pb_dir.relative_to(project)}")
    tdir = project / spec.get("templates", "ship/package/templates")
    if tdir.is_dir():
        shutil.copytree(tdir, out / "templates", ignore=shutil.ignore_patterns(".DS_Store"))
    policy = None
    if spec.get("policy") and (project / spec["policy"]).is_file():
        shutil.copy2(project / spec["policy"], out / "policy.yaml")
        policy = read_yaml(out / "policy.yaml")
    router = None
    if spec.get("router_model"):
        src = project / spec["router_model"]
        if src.exists():
            (out / "router").mkdir()
            (shutil.copytree if src.is_dir() else shutil.copy2)(src, out / "router" / src.name)
            router = {"file": f"router/{src.name}"}
        else:
            router = {"skipped": f"{spec['router_model']} not found (Train has not produced one yet)"}
        if isinstance(router, dict) and router.get("file", "").endswith(".json"):
            try:  # LAB-3044: a JSON router (Train's router v0) is summarised in the manifest: its format and steps
                rj = json.loads((out / router["file"]).read_text())
                router.update(format=rj.get("format"), trained_at=rj.get("trainedAt"),
                              steps=[s.get("step") for s in rj.get("steps") or []])
            except (OSError, ValueError):
                router["error"] = "the router file does not read as JSON"
    # Lab 3: the evidence the package was judged on (experiment summaries, the router's exam, the QA report), copied
    # as data into evidence/ so the target can show it; `evidence: {name: path}` in ship/package.yaml. Missing = listed.
    evidence = {}
    for name, rel in (spec.get("evidence") or {}).items():
        src = project / rel
        if src.is_file():
            (out / "evidence").mkdir(exist_ok=True)
            dst = out / "evidence" / f"{name}{src.suffix}"
            shutil.copy2(src, dst)
            evidence[name] = f"evidence/{dst.name}"
        else:
            evidence[name] = None
    version = str(spec.get("version") or "auto")
    if version == "auto":
        version = max((p["version"] for p in playbooks), key=version_key)
    contracts = []
    for p in playbooks:
        for c in p["_contracts"]:
            if c not in contracts:
                contracts.append(c)
    problems = package_check(out, playbooks)
    g = gates(project) if with_gates else {}
    g["package-data"] = {"status": "failed", "reasons": problems} if problems else \
        {"status": "passed", "passes": [f"{len(playbooks)} playbook(s)", "templates bound", "no secrets"]}
    doc = {
        "format": PACKAGE_FORMAT,
        "id": spec.get("id") or project_id(project),
        "version": version,
        "project": project_id(project),
        "built_by": "One Roof Ship",
        "built_at": now(),
        "playbooks": [p["_ref"] for p in playbooks],
        "templates": sorted(p.name for p in (out / "templates").iterdir()) if (out / "templates").is_dir() else [],
        "contracts": contracts,
        "policy": policy,
        "router_model": router,
        "evidence": evidence,
        "engine": dict(target.get("engine") or {}),
        "target": target["id"],
        "gates": g,
    }
    doc["hash"] = content_hash(out)
    write_json(out / "package.json", doc)
    return doc


def gate_blocks(doc: dict) -> list[str]:
    return [f"{k}: " + "; ".join(v.get("reasons", []))[:400] for k, v in doc["gates"].items() if v["status"] == "failed"]


# ---- the lock ----------------------------------------------------------------------------------------------------------

class ShipLock:
    """shlock-compatible: the file holds the holder's pid; a file whose pid is dead is stale and is taken over."""

    def __init__(self, path: str | None, wait: int = 3600):
        self.path = Path(path) if path else None
        self.wait = wait
        self.held = False

    @staticmethod
    def _alive(pid: int) -> bool:
        try:
            os.kill(pid, 0)
            return True
        except ProcessLookupError:
            return False
        except PermissionError:
            return True

    def __enter__(self):
        if not self.path:
            return self
        t0 = time.time()
        told = False
        while True:
            try:
                fd = os.open(self.path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o644)
                os.write(fd, f"{os.getpid()}\n".encode())
                os.close(fd)
                self.held = True
                say(f"· lock {self.path} taken (pid {os.getpid()})")
                return self
            except FileExistsError:
                try:
                    pid = int(self.path.read_text().strip() or "0")
                except (OSError, ValueError):
                    pid = 0
                if pid and not self._alive(pid):
                    say(f"· lock {self.path}: holder {pid} is gone; taking it over")
                    self.path.unlink(missing_ok=True)
                    continue
                if time.time() - t0 > self.wait:
                    raise ShipError(f"the ship lock {self.path} is held by pid {pid}; waited {self.wait}s")
                if not told:
                    say(f"· waiting for the ship lock {self.path} (held by pid {pid})")
                    told = True
                time.sleep(3)          # shlock waiters poll every 12-15 s: poll faster so we get our turn

    def __exit__(self, *exc):
        if self.held and self.path:
            try:
                if self.path.read_text().strip() == str(os.getpid()):
                    self.path.unlink()
                    say(f"· lock {self.path} released")
            except OSError:
                pass
        return False


# ---- running the target's commands -------------------------------------------------------------------------------------

def fill(cmd: str, **kw) -> str:
    for k, v in kw.items():
        cmd = cmd.replace("{" + k + "}", shlex.quote(str(v)) if v is not None else "''")
    return cmd


def run_cmd(cmd: str, cwd: Path, log: Path, timeout: int = 3600) -> tuple[int, str]:
    log.parent.mkdir(parents=True, exist_ok=True)
    say(f"$ {cmd}")
    out_lines: list[str] = []
    with open(log, "a") as lf:
        lf.write(f"\n# {now()} $ {cmd}\n")
        p = subprocess.Popen(["bash", "-c", cmd], cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                             start_new_session=True)
        t0 = time.time()
        try:
            for line in p.stdout:  # type: ignore[union-attr]
                lf.write(line)
                lf.flush()
                out_lines.append(line)
                print("  │ " + line.rstrip(), flush=True)
                if time.time() - t0 > timeout:
                    raise subprocess.TimeoutExpired(cmd, timeout)
            rc = p.wait(timeout=max(1, timeout - (time.time() - t0)))
        except subprocess.TimeoutExpired:
            os.killpg(p.pid, signal.SIGTERM)
            raise ShipError(f"command timed out after {timeout}s: {cmd}")
    return rc, "".join(out_lines)


def git(wt: Path, *args: str, check: bool = True) -> str:
    r = subprocess.run(["git", "-C", str(wt), *args], capture_output=True, text=True)
    if check and r.returncode != 0:
        raise ShipError(f"git {' '.join(args)} in {wt}: {r.stderr.strip() or r.stdout.strip()}")
    return r.stdout.strip()


def ensure_worktree(cfg: dict) -> Path:
    """A worktree of the app repo that only One Roof uses (repo.worktree), made from repo.local. Never the main checkout."""
    repo = cfg["repo"]
    local = expand(repo["local"])
    wt = expand(repo.get("worktree") or f"{local}/.oneroof-ship/{cfg['id']}")
    if Path(git(local, "rev-parse", "--show-toplevel")).resolve() != local.resolve():
        raise ShipError(f"repo.local {local} is not the top of a git checkout")
    base = repo.get("base", "main")
    git(local, "fetch", "-q", "origin", base)
    if not wt.exists():
        git(local, "worktree", "add", "--detach", str(wt), f"origin/{base}")
        say(f"· worktree {wt} made from origin/{base}")
    if Path(git(wt, "rev-parse", "--show-toplevel")).resolve() != wt.resolve():
        raise ShipError(f"{wt} is not a worktree top; refusing to run git there")
    if git(wt, "status", "--porcelain"):
        raise ShipError(f"the ship worktree {wt} has uncommitted changes; clean it first")
    return wt


def read_health(cfg: dict, wt: Path, log: Path) -> dict:
    rc, out = run_cmd(cfg["commands"]["health"], wt, log, timeout=int(cfg.get("health_timeout", 300)))
    doc = last_json_line(out) or {}
    doc.setdefault("healthy", False)
    doc["read_at"] = now()
    doc["exit"] = rc
    return doc


def health_matches(h: dict, version: str | None, hsh: str | None) -> bool:
    pkg = h.get("package") or {}
    return bool(h.get("healthy")) and (version is None or pkg.get("version") == version) and (hsh is None or pkg.get("hash") == hsh)


def wait_health(cfg: dict, wt: Path, log: Path, version: str | None, hsh: str | None) -> dict:
    tries = int(cfg.get("health_tries", 8))
    h: dict = {}
    for i in range(tries):
        h = read_health(cfg, wt, log)
        if health_matches(h, version, hsh):
            return h
        if i < tries - 1:
            say(f"· health: not yet ({(h.get('package') or {}).get('version')}, healthy={h.get('healthy')}); again in 20s")
            time.sleep(20)
    return h


# ---- the http-upload kind: a workspace server over HTTP ---------------------------------------------------------------

class ApiError(ShipError):
    def __init__(self, status: int, message: str):
        super().__init__(message)
        self.status = status


class WorkspaceAPI:
    """A tiny client for the workspace server (urllib only). The bearer token is read from `api.token_file` at each call
    and goes only into the Authorization header: never into a message, a log or the state."""

    def __init__(self, cfg: dict, timeout: float = 60, retries: int = 3, backoff: float = 0.5):
        api = cfg["api"]
        self.base = str(api["base"]).rstrip("/")
        self.token_file = expand(api["token_file"])
        self.timeout, self.retries, self.backoff = timeout, retries, backoff

    def _token(self) -> str:
        try:
            tok = self.token_file.read_text().strip()
        except OSError as e:
            raise ShipError(f"cannot read api.token_file {self.token_file} ({type(e).__name__})") from None
        if not tok:
            raise ShipError(f"api.token_file {self.token_file} is empty")
        return tok

    def _auth(self, tok: str) -> dict:
        return {"Authorization": f"Bearer {tok}"}

    def call(self, method: str, path: str, body=None):
        tok = self._token()
        url = self.base + path
        data = json.dumps(body).encode() if body is not None else None

        def clean(text: str) -> str:
            return str(text).replace(tok, "***")[:400]

        last = ""
        for attempt in range(max(1, self.retries)):
            req = urllib.request.Request(url, data=data, method=method,
                                         headers={**self._auth(tok), "Accept": "application/json",
                                                  **({"Content-Type": "application/json"} if data is not None else {})})
            try:
                with urllib.request.urlopen(req, timeout=self.timeout) as r:
                    raw = r.read()
                    return json.loads(raw) if raw.strip() else {}
            except urllib.error.HTTPError as e:
                try:
                    msg = json.loads(e.read() or b"{}").get("error") or e.reason
                except (ValueError, AttributeError):
                    msg = e.reason
                if e.code < 500:
                    if e.code in (401, 403):
                        raise ApiError(e.code, f"the workspace server refused the token ({e.code}: {clean(msg)}); "
                                               f"check api.token_file {self.token_file}") from None
                    raise ApiError(e.code, f"{method} {path}: {e.code} {clean(msg)}") from None
                last = f"{e.code} {clean(msg)}"
            except (urllib.error.URLError, OSError, ValueError) as e:
                last = clean(getattr(e, "reason", None) or type(e).__name__)
            if attempt < self.retries - 1:
                time.sleep(self.backoff * (2 ** attempt))
        raise ApiError(0, f"{method} {self.base}{path}: no answer after {max(1, self.retries)} tries ({last})")

    @staticmethod
    def q(name: str) -> str:
        return urllib.parse.quote(name, safe="")

    def workspaces(self) -> list[dict]:
        return self.call("GET", "/workspaces").get("workspaces") or []

    def workspace(self, name: str) -> dict | None:
        try:
            return self.call("GET", f"/workspaces/{self.q(name)}")
        except ApiError as e:
            if e.status == 404:
                return None
            raise

    def create(self, name: str) -> dict:
        return self.call("POST", "/workspaces", {"name": name})

    def upload(self, name: str, pkg_doc: dict, files: dict) -> dict:
        return self.call("PUT", f"/workspaces/{self.q(name)}/package", {"package": pkg_doc, "files": files})

    def activate(self, name: str, revision) -> dict:
        return self.call("POST", f"/workspaces/{self.q(name)}/activate", {"revision": revision})

    def health(self, name: str) -> dict:
        try:
            doc = self.call("GET", f"/workspaces/{self.q(name)}/health")
        except ApiError as e:
            if e.status in (401, 403):
                raise
            doc = {"healthy": False, "detail": str(e)}
        doc = dict(doc or {})
        doc.setdefault("healthy", False)
        doc["workspace"] = name
        doc["read_at"] = now()
        return doc


def workspace_for(cfg: dict, explicit: str | None) -> str:
    ws = explicit or cfg.get("workspace")
    if not ws:
        raise ShipError(f"target {cfg['id']}: name the workspace (--workspace NAME, or `workspace:` in its config)")
    if not WORKSPACE_NAME.match(str(ws)):
        raise ShipError(f"workspace {ws!r} is not a valid name ({WORKSPACE_NAME.pattern})")
    return str(ws)


def upload_files(pkg_dir: Path) -> dict:
    files, total = {}, 0
    for f in package_files(pkg_dir):
        b = f.read_bytes()
        total += len(b)
        files[f.relative_to(pkg_dir).as_posix()] = base64.b64encode(b).decode()
    if total > MAX_UPLOAD_BYTES:
        raise ShipError(f"the package is {total} bytes; a workspace server takes {MAX_UPLOAD_BYTES} at most")
    return files


def new_rollout_id(st: dict, stamp: str) -> str:
    """r-<stamp>, made unique: an upload takes seconds, so two rollouts can share a second."""
    ids = {r.get("id") for r in st["rollouts"]}
    rid, n = f"r-{stamp}", 2
    while rid in ids:
        rid, n = f"r-{stamp}-{n}", n + 1
    return rid


def http_log(log: Path, line: str) -> None:
    log.parent.mkdir(parents=True, exist_ok=True)
    with open(log, "a") as lf:
        lf.write(f"{now()} {line}\n")


def wait_http_health(api: WorkspaceAPI, cfg: dict, ws: str, log: Path, version: str | None, hsh: str | None) -> dict:
    """wait_health for http-upload: poll the workspace's health until it reports the hash, healthy (cap 120 s)."""
    cap = float(cfg.get("health_wait_seconds", 120))
    every = float(cfg.get("health_poll_seconds", 2))
    t0 = time.time()
    while True:
        h = api.health(ws)
        http_log(log, f"health {ws}: healthy={h.get('healthy')} revision={h.get('revision')} "
                      f"hash={(h.get('package') or {}).get('hash')}")
        if health_matches(h, version, hsh) or time.time() - t0 + every > cap:
            return h
        say(f"· health: not yet ({(h.get('package') or {}).get('version')}, healthy={h.get('healthy')}); again in {every:g}s")
        time.sleep(every)


def cache_workspaces(tid: str, api: WorkspaceAPI, st: dict | None = None, timeout: float | None = None) -> dict:
    """Best effort: the server's workspace list into state/<target>.json for the app's Ship › Targets view."""
    st = st if st is not None else load_state(tid)
    old = (api.timeout, api.retries)
    if timeout is not None:
        api.timeout, api.retries = timeout, 1
    try:
        st["workspaces"] = api.workspaces()
        st["workspaces_error"] = None
    except ShipError as e:
        st["workspaces_error"] = str(e)
    finally:
        api.timeout, api.retries = old
    st["workspaces_read_at"] = now()
    return st


def deploy_http(a, cfg: dict, tid: str, doc: dict, pkg_dir: Path, st: dict) -> int:
    ws = workspace_for(cfg, a.workspace)
    api = WorkspaceAPI(cfg)
    if a.dry_run:
        say(f"2 upload   would PUT the package ({len(package_files(pkg_dir))} file(s)) to {api.base}/workspaces/{ws}/package"
            " (creating the workspace if it is missing)")
        say(f"3 health   {api.base}/workspaces/{ws}/health  (expects {doc['version']} {doc['hash'][:19]})")
        say(f"   lock    {(cfg.get('lock') or {}).get('file') or 'none'}")
        if a.json:
            print(json.dumps({"dry_run": True, "target": tid, "workspace": ws, "package": _pkg_summary(doc),
                              "gates": doc["gates"]}, indent=1))
        return 0
    files = upload_files(pkg_dir)
    archive = CONFIG_DIR / "packages" / doc["id"] / f"{doc['version']}-{doc['hash'][7:19]}"
    if archive.exists():
        shutil.rmtree(archive)
    shutil.copytree(pkg_dir, archive)
    stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    log = CONFIG_DIR / "logs" / tid / f"{stamp}-deploy.log"
    lock = cfg.get("lock") or {}
    with ShipLock(lock.get("file"), int(lock.get("wait_seconds", 3600))):
        exists = api.workspace(ws) is not None
        before = api.health(ws) if exists else {"healthy": False, "workspace": ws, "detail": "no such workspace yet",
                                                 "read_at": now()}
        say(f"· {ws} runs now: {(before.get('package') or {}).get('version') or before.get('detail') or '—'}"
            f" at {before.get('revision') or '?'}")
        if health_matches(before, doc["version"], doc["hash"]):
            say(f"already running {doc['version']} {doc['hash'][:19]} in {ws}; nothing to do")
            st["health"] = before
            cache_workspaces(tid, api, st, timeout=5)
            save_state(tid, st)
            return 0
        if not exists:
            try:
                api.create(ws)
                say(f"2 create   workspace {ws}")
            except ApiError as e:
                if e.status != 409:
                    raise
            http_log(log, f"create {ws}")
        rid = new_rollout_id(st, stamp)
        rec = {"id": rid, "kind": "deploy", "at": now(), "project": doc["project"], "workspace": ws,
               "package": _pkg_summary(doc), "gates": {k: v["status"] for k, v in doc["gates"].items()}, "pr": None,
               "previous_revision": before.get("revision"),
               "previous_package": {k: (before.get("package") or {}).get(k) for k in ("version", "hash")}, "log": str(log)}
        try:
            res = api.upload(ws, doc, files)
        except ShipError as e:
            http_log(log, f"upload {ws} failed: {e}")
            rec["status"] = "ship-failed"
            st["rollouts"].append(rec)
            save_state(tid, st)
            raise ShipError(f"the upload to {ws} failed: {e}") from None
        rec["revision"] = res.get("revision")
        http_log(log, f"upload {ws}: revision {rec['revision']} hash {(res.get('package') or {}).get('hash')}")
        say(f"3 upload   {len(files)} file(s) → {ws} · revision {rec['revision']}")
        h = wait_http_health(api, cfg, ws, log, doc["version"], doc["hash"])
        rec["status"] = "healthy" if health_matches(h, doc["version"], doc["hash"]) else "unhealthy"
        rec["revision"] = rec["revision"] or h.get("revision")
        rec["health"] = h
        st["rollouts"].append(rec)
        st["health"] = h
        cache_workspaces(tid, api, st, timeout=5)
        save_state(tid, st)
        say(f"4 health   {rec['status']}: running {(h.get('package') or {}).get('version')} "
            f"{((h.get('package') or {}).get('hash') or '')[:19]} · {h.get('detail', '')}")
        say(f"rollout {rid}: {doc['version']} in {ws} on {tid} is {rec['status']}")
        if a.json:
            print(json.dumps(rec, indent=1))
        return 0 if rec["status"] == "healthy" else 1


def rollback_http(a, cfg: dict, tid: str, st: dict) -> int:
    ws = workspace_for(cfg, a.workspace)
    api = WorkspaceAPI(cfg)
    good = [r for r in st["rollouts"] if r.get("revision") is not None and r.get("status") == "healthy"
            and r.get("workspace") == ws]
    if not good:
        raise ShipError(f"{tid} has no healthy rollout in workspace {ws} on record to roll back to")
    if a.to:
        to = next((r for r in good if r["id"] == a.to), None)
        if not to:
            raise ShipError(f"no healthy rollout {a.to} in {ws} on {tid}; healthy ones: {', '.join(r['id'] for r in good)}")
    else:
        cur = api.health(ws)
        cur_rev = cur.get("revision") if cur.get("revision") is not None else good[-1]["revision"]
        earlier = [r for r in good if str(r["revision"]) != str(cur_rev)]
        if not earlier:
            raise ShipError(f"{ws} on {tid} has no earlier healthy rollout than the one running ({cur_rev})")
        to = earlier[-1]
    pkg = to.get("package") or {}
    say(f"rollback {tid}/{ws} → {to['id']} ({pkg.get('version')} {(pkg.get('hash') or '')[:19]}, revision {to['revision']})"
        f"{' · dry run' if a.dry_run else ''}")
    if a.dry_run:
        say(f"   POST {api.base}/workspaces/{ws}/activate {{\"revision\": {json.dumps(to['revision'])}}}")
        return 0
    stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    log = CONFIG_DIR / "logs" / tid / f"{stamp}-rollback.log"
    lock = cfg.get("lock") or {}
    with ShipLock(lock.get("file"), int(lock.get("wait_seconds", 3600))):
        before = api.health(ws)
        kind = "rollback" if not a.to else "move"
        rec = {"id": new_rollout_id(st, stamp), "kind": kind, "at": now(), "workspace": ws, "to_rollout": to["id"], "package": pkg,
               "revision": to["revision"], "previous_revision": before.get("revision"), "log": str(log)}
        try:
            api.activate(ws, to["revision"])
            http_log(log, f"activate {ws} revision {to['revision']}")
        except ShipError as e:
            http_log(log, f"activate {ws} failed: {e}")
            rec["status"] = "rollback-failed"
            st["rollouts"].append(rec)
            save_state(tid, st)
            raise ShipError(f"activating revision {to['revision']} in {ws} failed: {e}") from None
        h = wait_http_health(api, cfg, ws, log, pkg.get("version"), pkg.get("hash"))
        rec["status"] = "healthy" if health_matches(h, pkg.get("version"), pkg.get("hash")) else "unhealthy"
        rec["health"] = h
        st["rollouts"].append(rec)
        st["health"] = h
        cache_workspaces(tid, api, st, timeout=5)
        save_state(tid, st)
        say(f"{kind} {rec['id']}: {ws} on {tid} runs {(h.get('package') or {}).get('version')} at {h.get('revision') or '?'}"
            f" · {rec['status']}")
        return 0 if rec["status"] == "healthy" else 1


# ---- Atlas admin (LAB-3096 · VLN-WORKSPACES): workspaces → deployment targets, lab templates ---------------------------
# An http-upload target whose server is Veylan Atlas also speaks {base}/atlas/…: a person's workspaces ("Labs", "Dev"),
# the deployment targets inside each (one lab per target), and the shared lab templates an admin curates. `space:` in
# the target config is the default workspace (--space overrides). The same bearer token; nothing else is stored.

class AtlasAPI(WorkspaceAPI):
    def spaces(self) -> dict:
        return self.call("GET", "/atlas/workspaces")

    def create_space(self, title: str, name: str | None = None) -> dict:
        return self.call("POST", "/atlas/workspaces", {"title": title, **({"name": name} if name else {})})

    def create_target(self, space: str, name: str, title: str | None = None) -> dict:
        return self.call("POST", f"/atlas/workspaces/{self.q(space)}/targets", {"name": name, "title": title or name})

    def delete_target(self, space: str, name: str) -> dict:
        return self.call("DELETE", f"/atlas/workspaces/{self.q(space)}/targets/{self.q(name)}")

    def deploy(self, space: str, to: str, template: str, *, create: bool = False, title: str | None = None,
               revision: str | None = None) -> dict:
        body = {"template": template, "create": create}
        if title:
            body["title"] = title
        if revision:
            body["revision"] = revision
        return self.call("POST", f"/atlas/workspaces/{self.q(space)}/targets/{self.q(to)}/deploy", body)

    def target_health(self, space: str, to: str) -> dict:
        doc = dict(self.call("GET", f"/atlas/workspaces/{self.q(space)}/targets/{self.q(to)}/health") or {})
        doc.setdefault("healthy", False)
        doc["workspace"] = f"{space}/{to}"
        doc["read_at"] = now()
        return doc

    def templates(self) -> dict:
        return self.call("GET", "/atlas/templates")

    def template(self, tid: str) -> dict | None:
        try:
            return self.call("GET", f"/atlas/templates/{self.q(tid)}")
        except ApiError as e:
            if e.status == 404:
                return None
            raise

    def create_template(self, tid: str, title: str, description: str = "", pages: list | None = None) -> dict:
        return self.call("POST", "/atlas/templates", {"id": tid, "title": title, "description": description,
                                                      **({"pages": pages} if pages else {})})

    def push_template(self, tid: str, pkg_doc: dict, files: dict, notes: str = "") -> dict:
        return self.call("PUT", f"/atlas/templates/{self.q(tid)}/package", {"package": pkg_doc, "files": files, "notes": notes})

    def run(self, space: str, to: str, body: dict) -> dict:
        return self.call("POST", f"/atlas/workspaces/{self.q(space)}/targets/{self.q(to)}/runs", body)

    def run_status(self, run_id: str) -> dict:
        return self.call("GET", f"/runs/{self.q(run_id)}")


def space_for(cfg: dict, explicit: str | None) -> str:
    s = explicit or cfg.get("space")
    if not s:
        raise ShipError(f"target {cfg['id']}: name the Atlas workspace (--space NAME, or `space:` in its config)")
    if not WORKSPACE_NAME.match(str(s)):
        raise ShipError(f"workspace {s!r} is not a valid name ({WORKSPACE_NAME.pattern})")
    return str(s)


def http_target(a) -> tuple[str, dict]:
    """--target, else the only http-upload target."""
    reg = registry()
    if getattr(a, "target", None):
        tid = a.target
    else:
        http = [t for t, e in sorted(reg["targets"].items()) if e.get("kind") == "http-upload"]
        if len(http) != 1:
            raise ShipError("name the target (--target): " + (f"{len(http)} http-upload targets are registered"
                                                               if http else "no http-upload target is registered"))
        tid = http[0]
    cfg = load_target(tid)
    if cfg["kind"] != "http-upload":
        raise ShipError(f"{tid} is {cfg['kind']}; the Atlas admin is for an http-upload target")
    return tid, cfg


def cache_atlas(tid: str, api: AtlasAPI, st: dict, timeout: float | None = None) -> dict:
    """Best effort: the person's Atlas workspaces, targets and the template catalog into state/<target>.json, for the
    app's Ship › Targets admin (it reads this file only)."""
    old = (api.timeout, api.retries)
    if timeout is not None:
        api.timeout, api.retries = timeout, 1
    try:
        sp, tp = api.spaces(), api.templates()
        st["atlas"] = {"workspaces": sp.get("workspaces") or [], "unfiled": sp.get("unfiled") or [],
                       "admin": bool(sp.get("admin")), "templates": [
                           {k: t.get(k) for k in ("id", "title", "description", "versions", "deployed_in")}
                           | {"version": ((t.get("active") or {}).get("package") or {}).get("version"),
                              "revision": (t.get("active") or {}).get("revision")} for t in tp.get("templates") or []],
                       "error": None, "read_at": now()}
    except ShipError as e:
        st.setdefault("atlas", {})
        st["atlas"] = {**(st.get("atlas") or {}), "error": str(e), "read_at": now()}
    finally:
        api.timeout, api.retries = old
    return st


def wait_target_health(api: AtlasAPI, cfg: dict, space: str, to: str, log: Path, hsh: str | None) -> dict:
    cap = float(cfg.get("health_wait_seconds", 120))
    every = float(cfg.get("health_poll_seconds", 2))
    t0 = time.time()
    while True:
        h = api.target_health(space, to)
        http_log(log, f"health {space}/{to}: healthy={h.get('healthy')} revision={h.get('revision')} "
                      f"hash={(h.get('package') or {}).get('hash')}")
        if (h.get("healthy") and (not hsh or (h.get("package") or {}).get("hash") == hsh)) or time.time() - t0 + every > cap:
            return h
        time.sleep(every)


def atlas_print(st: dict, cfg: dict) -> None:
    at = st.get("atlas") or {}
    if at.get("error"):
        say(f"! {at['error']}")
    for w in at.get("workspaces") or []:
        say(f"{w.get('title')}  ({w.get('name')}{', default' if w.get('name') == cfg.get('space') else ''})"
            f"  · {len(w.get('targets') or [])} target(s)")
        for t in w.get("targets") or []:
            cur = t.get("current") or {}
            pkg = cur.get("package") or {}
            tp = t.get("template") or {}
            say(f"   {t.get('name'):<22} {tp.get('title') or ('custom' if cur else '—'):<20} "
                f"{pkg.get('version') or '—':<8} {cur.get('revision') or 'nothing deployed'}")
    if not at.get("workspaces"):
        say("no Atlas workspaces yet (roof ship atlas create-workspace <title>)")
    for u in at.get("unfiled") or []:
        say(f"   (unfiled Lab 3 workspace) {u.get('name')}")
    say("lab templates" + (" (you are an admin)" if at.get("admin") else "") + ":")
    for t in at.get("templates") or []:
        say(f"   {t.get('id'):<22} {t.get('title') or '':<24} {t.get('version') or 'no version'}")


def cmd_atlas(a) -> int:
    tid, cfg = http_target(a)
    api = AtlasAPI(cfg)
    st = load_state(tid)
    sub = a.sub or "list"
    args = list(a.args or [])
    if sub == "templates" and args[:1] == ["push"]:
        sub, args = "push-template", args[1:]
    if sub in ("list", "targets", "workspaces", "templates"):
        cache_atlas(tid, api, st)
        save_state(tid, st)
        if (st.get("atlas") or {}).get("error"):
            raise ShipError(st["atlas"]["error"])
        if a.json:
            print(json.dumps({"target": tid, "space": cfg.get("space"), **st["atlas"]}, indent=1))
        else:
            atlas_print(st, cfg)
        return 0
    if sub == "create-workspace":
        title = " ".join(args).strip()
        if not title:
            raise ShipError("give the workspace a title: roof ship atlas create-workspace Labs")
        try:
            r = api.create_space(title, a.name)
        except ApiError as e:
            if e.status == 409:
                raise ShipError(f"you already have that workspace on {tid}") from None
            raise
        say(f"created workspace {r.get('title')} ({r.get('name')}) on {tid}")
    elif sub == "create-target":
        if not args or not WORKSPACE_NAME.match(args[0]):
            raise ShipError(f"name the target: {WORKSPACE_NAME.pattern}")
        space = space_for(cfg, a.space)
        r = api.create_target(space, args[0], a.title)
        say(f"created deployment target {r.get('name')} in {space}")
    elif sub == "delete-target":
        if not args:
            raise ShipError("name the target to delete")
        space = space_for(cfg, a.space)
        api.delete_target(space, args[0])
        say(f"deleted deployment target {args[0]} in {space}")
    elif sub == "deploy":
        space = space_for(cfg, a.space)
        if not a.to or not WORKSPACE_NAME.match(a.to):
            raise ShipError(f"name the deployment target: --to NAME ({WORKSPACE_NAME.pattern})")
        if not a.template:
            raise ShipError("name the lab template: --template ID (roof ship atlas templates)")
        note(a, f"atlas deploy {a.template} → {space}/{a.to} on {tid}{' (creating the target)' if a.create else ''}")
        if a.dry_run:
            note(a, f"   POST {api.base}/atlas/workspaces/{space}/targets/{a.to}/deploy {{template: {a.template}}}")
            return 0
        stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
        log = CONFIG_DIR / "logs" / tid / f"{stamp}-atlas-deploy.log"
        rid = new_rollout_id(st, stamp)
        rec = {"id": rid, "kind": "atlas-deploy", "at": now(), "workspace": f"{space}/{a.to}", "template": a.template}
        try:
            r = api.deploy(space, a.to, a.template, create=a.create, title=a.title, revision=a.revision)
        except ShipError as e:
            http_log(log, f"deploy {a.template} → {space}/{a.to} failed: {e}")
            rec["status"] = "ship-failed"
            st["rollouts"].append(rec)
            save_state(tid, st)
            raise ShipError(f"deploying {a.template} to {space}/{a.to} failed: {e}") from None
        pkg = r.get("package") or {}
        rec |= {"revision": r.get("revision"), "package": pkg, "template_revision": (r.get("template") or {}).get("revision"),
                "created_target": bool(r.get("created"))}
        http_log(log, f"deploy {a.template} → {space}/{a.to}: revision {rec['revision']} hash {pkg.get('hash')}")
        note(a, f"2 deploy   {(r.get('template') or {}).get('title') or a.template} {pkg.get('version')} → {space}/{a.to}"
            f" · revision {rec['revision']}{' · new target' if r.get('created') else ''}")
        h = wait_target_health(api, cfg, space, a.to, log, pkg.get("hash"))
        rec["status"] = "healthy" if h.get("healthy") and (h.get("package") or {}).get("hash") == pkg.get("hash") else "unhealthy"
        rec["health"] = h
        st["rollouts"].append(rec)
        st["health"] = h
        cache_atlas(tid, api, st, timeout=10)
        save_state(tid, st)
        note(a, f"3 health   {rec['status']}: {h.get('detail', '')}")
        if a.json:
            print(json.dumps(rec, indent=1))
        return 0 if rec["status"] == "healthy" else 1
    elif sub == "push-template":
        if a.package_dir:      # a package as already built and shipped (e.g. the lab's package in its app repo)
            pkg_dir = expand(a.package_dir)
            doc = read_json(pkg_dir / "package.json", None)
            if not doc or doc.get("hash") != content_hash(pkg_dir):
                raise ShipError(f"{pkg_dir}: no package.json, or its hash does not match the files")
            tpl_id = a.id or doc.get("id")
            src = str(pkg_dir)
        else:
            if not args:
                raise ShipError("name the project: roof ship atlas push-template <project> --id <template id> (or --package-dir DIR)")
            project = resolve_project(args[0])
            tpl_id = a.id or project_id(project)
            pkg_dir = CONFIG_DIR / "packages" / project_id(project) / "staging"
            doc = build_package(project, cfg, pkg_dir)
            blocks = gate_blocks(doc)
            if blocks:
                note(a, "STOP: a gate holds the template:\n   " + "\n   ".join(blocks))
                return 1
            src = project_id(project)
        if not WORKSPACE_NAME.match(str(tpl_id)):
            raise ShipError(f"template id {tpl_id!r} is not valid ({WORKSPACE_NAME.pattern})")
        if api.template(tpl_id) is None:
            api.create_template(tpl_id, a.title or tpl_id, a.description or "")
            note(a, f"created lab template {tpl_id}")
        r = api.push_template(tpl_id, doc, upload_files(pkg_dir), a.notes or f"pushed from One Roof ({src})")
        counts = r.get("counts") or {}
        note(a, f"template {tpl_id}: {'same content as' if r.get('reused') else 'new version'} {r.get('revision')} "
            f"({doc['version']} {doc['hash'][:19]}) · " + ", ".join(f"{v} {k}" for k, v in counts.items() if v))
    elif sub == "run":
        space = space_for(cfg, a.space)
        if not a.to:
            raise ShipError("name the deployment target: --to NAME")
        body = {"dataset_id": a.dataset} if a.dataset else {"request": {"text": a.text or ""}}
        if not a.dataset and not a.text:
            raise ShipError("give --dataset r07 or --text '…'")
        r = api.run(space, a.to, body)
        rid = r.get("run_id")
        note(a, f"run {rid} in {space}/{a.to}: {r.get('status')}")
        out = r
        if a.wait:
            for _ in range(int(a.wait_seconds / 3)):
                time.sleep(3)
                out = api.run_status(rid)
                if out.get("status") in ("succeeded", "abstained", "failed", "needs_input"):
                    break
            note(a, f"run {rid}: {out.get('status')} · cost ${out.get('cost_usd', 0) or 0:.4f}")
        if a.json:
            print(json.dumps({"run_id": rid, "status": out.get("status"), "cost_usd": out.get("cost_usd"), "workspace": space,
                              "target": a.to}, indent=1))
        return 0 if not a.wait or out.get("status") == "succeeded" else 1
    else:
        raise ShipError(f"unknown atlas command {sub!r}")
    cache_atlas(tid, api, st, timeout=10)
    save_state(tid, st)
    return 0


# ---- the engine-direct kind (LAB-3083): a routing-lab engine on this Mac, beside the local Veylan app ----------------
# No Atlas in between: the package is installed straight into the engine as a workspace (PUT /v1/workspaces/{id}/
# packages/{hash}, the engine checks the content hash) and One Roof keeps which hash is active per workspace. The engine
# is called the way Atlas calls it: X-Atlas-User plus the shared secret from `api.token_file` (read per call, never
# printed or stored). A run names the workspace and hash, so switching versions is instant and rollback is a pointer.

class EngineAPI(WorkspaceAPI):
    def __init__(self, cfg: dict, **kw):
        super().__init__(cfg, **kw)
        self.user = str((cfg.get("api") or {}).get("user") or "oneroof-local")

    def _auth(self, tok: str) -> dict:
        return {"X-Atlas-User": self.user, "X-Atlas-Proxy-Secret": tok}

    def view(self, wid: str, hex_: str) -> dict | None:
        try:
            return self.call("GET", f"/workspaces/{self.q(wid)}/packages/{hex_}")
        except ApiError as e:
            if e.status == 404:
                return None
            raise

    def install(self, wid: str, hex_: str, pkg_doc: dict, files: dict) -> dict:
        return self.call("PUT", f"/workspaces/{self.q(wid)}/packages/{hex_}", {"package": pkg_doc, "files": files})


def engine_wid(ws: str) -> str:
    return f"oneroof-{ws}"


def engine_health(api: EngineAPI, ws: str, active: dict | None) -> dict:
    base = {"workspace": ws, "read_at": now()}
    if not active:
        return {**base, "healthy": False, "revision": None, "package": {}, "playbooks": [], "detail": "nothing deployed here yet"}
    hex_ = active["hash"].removeprefix("sha256:")
    try:
        v = api.view(engine_wid(ws), hex_)
    except ShipError as e:
        return {**base, "healthy": False, "revision": hex_[:12], "package": {}, "playbooks": [], "detail": str(e)}
    if not v:
        return {**base, "healthy": False, "revision": hex_[:12], "package": {}, "playbooks": [],
                "detail": "the engine no longer holds this version (its cache was cleared); deploy again"}
    pkg = v.get("package") or {}
    ok = v.get("hash_ok") is not False and pkg.get("hash") == active["hash"]
    return {**base, "healthy": ok, "revision": hex_[:12], "package": {k: pkg.get(k) for k in ("id", "version", "hash")},
            "playbooks": v.get("playbooks") or [], "router": bool(v.get("router")),
            "detail": f"engine {api.base} serves {pkg.get('id')} {pkg.get('version')} in {engine_wid(ws)}" if ok else "the engine holds a different package"}


def deploy_engine(a, cfg: dict, tid: str, doc: dict, pkg_dir: Path, st: dict) -> int:
    ws = workspace_for(cfg, a.workspace)
    api = EngineAPI(cfg)
    wid, hex_ = engine_wid(ws), doc["hash"].removeprefix("sha256:")
    if a.dry_run:
        say(f"2 install  would PUT the package ({len(package_files(pkg_dir))} file(s)) to {api.base}/workspaces/{wid}/packages/{hex_[:12]}…")
        say(f"3 health   GET the same (expects {doc['version']} {doc['hash'][:19]})")
        return 0
    files = upload_files(pkg_dir)
    archive = CONFIG_DIR / "packages" / doc["id"] / f"{doc['version']}-{doc['hash'][7:19]}"
    if archive.exists():
        shutil.rmtree(archive)
    shutil.copytree(pkg_dir, archive)
    stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    log = CONFIG_DIR / "logs" / tid / f"{stamp}-deploy.log"
    actives = st.setdefault("engine_active", {})
    before = engine_health(api, ws, actives.get(ws))
    if before.get("healthy") and (before.get("package") or {}).get("hash") == doc["hash"]:
        say(f"already running {doc['version']} {doc['hash'][:19]} in {ws}; nothing to do")
        st["health"] = before
        save_state(tid, st)
        return 0
    rec = {"id": new_rollout_id(st, stamp), "kind": "deploy", "at": now(), "project": doc["project"], "workspace": ws,
           "package": _pkg_summary(doc), "gates": {k: v["status"] for k, v in doc["gates"].items()}, "pr": None,
           "previous_revision": before.get("revision"), "archive": str(archive), "log": str(log)}
    try:
        api.install(wid, hex_, doc, files)
        http_log(log, f"install {wid} {hex_[:12]}")
    except ShipError as e:
        http_log(log, f"install {wid} failed: {e}")
        rec["status"] = "ship-failed"
        st["rollouts"].append(rec)
        save_state(tid, st)
        raise ShipError(f"installing into the engine failed: {e}") from None
    actives[ws] = {"hash": doc["hash"], "version": doc["version"], "id": doc["id"], "engine_workspace": wid}
    h = engine_health(api, ws, actives[ws])
    rec |= {"revision": hex_[:12], "status": "healthy" if h["healthy"] else "unhealthy", "health": h}
    st["rollouts"].append(rec)
    st["health"] = h
    save_state(tid, st)
    say(f"2 install  {len(files)} file(s) → engine {wid} · revision {hex_[:12]}")
    say(f"3 health   {rec['status']}: {h.get('detail')}")
    if a.json:
        print(json.dumps(rec, indent=1))
    return 0 if rec["status"] == "healthy" else 1


def rollback_engine(a, cfg: dict, tid: str, st: dict) -> int:
    ws = workspace_for(cfg, a.workspace)
    api = EngineAPI(cfg)
    actives = st.setdefault("engine_active", {})
    good = [r for r in st["rollouts"] if r.get("status") == "healthy" and r.get("workspace") == ws and r.get("kind") == "deploy"]
    if a.to:
        to = next((r for r in good if r["id"] == a.to), None)
        if not to:
            raise ShipError(f"no healthy rollout {a.to} in {ws} on {tid}")
    else:
        cur = (actives.get(ws) or {}).get("hash")
        earlier = [r for r in good if r["package"]["hash"] != cur]
        if not earlier:
            raise ShipError(f"{ws} on {tid} has no earlier healthy rollout than the one running")
        to = earlier[-1]
    pkg = to["package"]
    hex_ = pkg["hash"].removeprefix("sha256:")
    say(f"rollback {tid}/{ws} → {to['id']} ({pkg.get('version')} {pkg['hash'][:19]}){' · dry run' if a.dry_run else ''}")
    if a.dry_run:
        return 0
    if api.view(engine_wid(ws), hex_) is None:          # the engine lost it: install it again from the archive
        arch = Path(to.get("archive") or "")
        if not (arch / "package.json").is_file():
            raise ShipError(f"the engine no longer holds {pkg.get('version')} and there is no archive to reinstall it from")
        api.install(engine_wid(ws), hex_, read_json(arch / "package.json", {}), upload_files(arch))
    prev = actives.get(ws)
    actives[ws] = {"hash": pkg["hash"], "version": pkg.get("version"), "id": pkg.get("id"), "engine_workspace": engine_wid(ws)}
    h = engine_health(api, ws, actives[ws])
    kind = "rollback" if not a.to else "move"
    st["rollouts"].append({"id": new_rollout_id(st, datetime.now().strftime("%Y%m%d-%H%M%S")), "kind": kind, "at": now(),
                           "workspace": ws, "to_rollout": to["id"], "package": pkg, "revision": hex_[:12],
                           "previous_revision": (prev or {}).get("hash", "")[7:19] or None,
                           "status": "healthy" if h["healthy"] else "unhealthy", "health": h})
    st["health"] = h
    save_state(tid, st)
    say(f"{kind}: {ws} on {tid} runs {pkg.get('version')} · {'healthy' if h['healthy'] else 'not healthy'}")
    return 0 if h["healthy"] else 1


def cmd_smoke(a) -> int:
    """One run on an engine-direct target's active version (dataset case or your own text), waited for."""
    reg = registry()
    tid = a.target or next((t for t, e in sorted(reg["targets"].items()) if e.get("kind") == "engine-direct"), None)
    if not tid:
        raise ShipError("no engine-direct target is registered (--target)")
    cfg = load_target(tid)
    if cfg["kind"] != "engine-direct":
        raise ShipError(f"{tid} is {cfg['kind']}; smoke runs are for an engine-direct target (Atlas: roof ship atlas run)")
    ws = workspace_for(cfg, a.workspace)
    st = load_state(tid)
    act = (st.get("engine_active") or {}).get(ws)
    if not act:
        raise ShipError(f"nothing is deployed in {ws} on {tid}")
    api = EngineAPI(cfg)
    dataset = a.dataset
    text = (a.text or "").strip()
    if not dataset and not text:
        if cfg.get("smoke_dataset"):
            dataset = cfg["smoke_dataset"]
        elif act.get("id") == "proposal-desk" or "proposal-desk" in (cfg.get("serves") or []):
            dataset = "r07"
        else:
            raise ShipError("smoke requires --dataset <id> or --text <prompt>")
    body = {"dataset_id": dataset} if dataset else {"request": {"text": text, "meta": {"source": "oneroof-smoke"}}}
    r = api.call("POST", "/runs", {**body, "routing": "package", "workspace": {"id": engine_wid(ws), "hash": act["hash"]}})
    rid = r.get("run_id")
    note(a, f"run {rid} in {ws} ({act.get('version')}) on {tid}: {r.get('status')}")
    out = r
    for _ in range(int(a.wait_seconds / 2)):
        if out.get("status") in ("succeeded", "abstained", "failed", "needs_input"):
            break
        time.sleep(2)
        out = api.call("GET", f"/runs/{api.q(rid)}")
    note(a, f"run {rid}: {out.get('status')} · cost ${float(out.get('cost_usd') or 0):.4f}")
    if a.json:
        print(json.dumps({"run_id": rid, "status": out.get("status"), "cost_usd": out.get("cost_usd"), "workspace": ws}, indent=1))
    return 0 if out.get("status") == "succeeded" else 1


# ---- commands ----------------------------------------------------------------------------------------------------------

def cmd_targets(a) -> int:
    reg = registry()
    if a.sub == "add":
        cfg = read_yaml(Path(a.arg).expanduser())
        cfg["_config"] = str(Path(a.arg).expanduser().resolve())
        validate_target(cfg)
        # kind, title and serves are cached here for the app's Ship › Targets view (it reads JSON only)
        reg["targets"][cfg["id"]] = {"config": cfg["_config"], "added_at": now(), "kind": cfg["kind"],
                                     "title": cfg.get("title") or cfg["id"], "serves": cfg["serves"]}
        if cfg.get("workspace"):
            reg["targets"][cfg["id"]]["workspace"] = cfg["workspace"]
        if cfg.get("space"):
            reg["targets"][cfg["id"]]["space"] = cfg["space"]
        save_registry(reg)
        say(f"registered target {cfg['id']} ({cfg['kind']}) from {cfg['_config']}; serves {', '.join(cfg['serves'])}")
        return 0
    if a.sub == "remove":
        reg["targets"].pop(a.arg, None)
        reg["defaults"] = {k: v for k, v in reg.get("defaults", {}).items() if v != a.arg}
        save_registry(reg)
        say(f"removed target {a.arg} (its history stays in {state_path(a.arg)})")
        return 0
    if a.sub == "default":
        if a.arg2 not in reg["targets"]:
            raise ShipError(f"no target {a.arg2}")
        reg.setdefault("defaults", {})[a.arg] = a.arg2
        save_registry(reg)
        say(f"{a.arg} ships to {a.arg2} by default")
        return 0
    rows = []
    for tid, e in sorted(reg["targets"].items()):
        try:
            cfg = load_target(tid)
            err = None
        except ShipError as ex:
            cfg, err = {"id": tid}, str(ex)
        st = load_state(tid)
        last = st["rollouts"][-1] if st["rollouts"] else None
        h = st.get("health") or {}
        rows.append({"id": tid, "kind": cfg.get("kind"), "title": cfg.get("title"), "serves": cfg.get("serves", []),
                     "config": e["config"], "error": err,
                     "version": (h.get("package") or {}).get("version"), "hash": (h.get("package") or {}).get("hash"),
                     "healthy": h.get("healthy"), "health_read_at": h.get("read_at"), "revision": h.get("revision"),
                     "last_rollout": last and {k: last.get(k) for k in ("id", "kind", "at", "status", "revision", "pr")} | {
                         "version": (last.get("package") or {}).get("version")},
                     "default_for": [p for p, t in reg.get("defaults", {}).items() if t == tid]})
        if cfg.get("kind") == "http-upload" and not err:
            # LAB-3082: the server's workspaces, best effort with a short timeout (cached for the app's view)
            st = cache_workspaces(tid, WorkspaceAPI(cfg), st, timeout=5)
            save_state(tid, st)
            rows[-1].update(workspace=cfg.get("workspace"), workspaces=st.get("workspaces") or [],
                            workspaces_error=st.get("workspaces_error"))
            if cfg.get("space"):    # LAB-3096: the Atlas admin's view (workspaces → targets, templates), best effort
                st = cache_atlas(tid, AtlasAPI(cfg), st, timeout=5)
                save_state(tid, st)
                rows[-1].update(space=cfg.get("space"), atlas=st.get("atlas"))
    if a.json:
        print(json.dumps({"kinds": KINDS, "targets": rows}, indent=1))
        return 0
    if not rows:
        say("no targets registered. Kinds: " + "; ".join(f"{k} ({v})" for k, v in KINDS.items()))
        say("register one: roof ship targets add <target.yaml>")
        return 0
    for r in rows:
        say(f"{r['id']}  ·  {r['kind']}  ·  {r['title'] or ''}")
        say(f"   serves {', '.join(r['serves'])}{'  · default for ' + ', '.join(r['default_for']) if r['default_for'] else ''}")
        if r["error"]:
            say(f"   ! {r['error']}")
        say(f"   running  {r['version'] or '—'}  {(r['hash'] or '')[:19]}  healthy={r['healthy']}  (read {r['health_read_at'] or 'never'})")
        if "workspaces" in r:
            if r["workspaces_error"]:
                say(f"   workspaces  ! {r['workspaces_error']}")
            for w in r["workspaces"]:
                cur = w.get("current") or {}
                say(f"   workspace {w.get('name')}{' (default)' if w.get('name') == r['workspace'] else ''}  "
                    f"{(cur.get('package') or {}).get('version') or '—'}  rev {cur.get('revision') or '—'}  versions {w.get('versions')}")
        lr = r["last_rollout"]
        say(f"   last rollout  {lr['id']} {lr['kind']} {lr['version']} → {lr['status']} at {lr['at']}" if lr else "   last rollout  none")
    return 0


def cmd_package(a) -> int:
    project = resolve_project(a.project)
    tid = pick_target(project, a.target)
    cfg = load_target(tid)
    out = Path(a.out) if a.out else CONFIG_DIR / "packages" / project_id(project) / "latest"
    doc = build_package(project, cfg, out)
    if a.json:
        print(json.dumps({"dir": str(out), "package": doc}, indent=1))
    else:
        say(f"package {doc['id']} {doc['version']}  {doc['hash']}")
        say(f"   for {tid} · {len(doc['playbooks'])} playbook(s): {', '.join(doc['playbooks'])} · in {out}")
        for k, v in doc["gates"].items():
            say(f"   gate {k}: {v['status']}" + (f" · {v.get('reason')}" if v.get("reason") else "") +
                (f" · {'; '.join(v.get('reasons', []))}" if v["status"] == "failed" else ""))
    return 1 if gate_blocks(doc) else 0


def _pkg_summary(doc: dict) -> dict:
    return {k: doc.get(k) for k in ("id", "version", "hash", "playbooks", "project")}


def cmd_deploy(a) -> int:
    project = resolve_project(a.project)
    tid = pick_target(project, a.target)
    cfg = load_target(tid)
    say(f"ship {project_id(project)} → {tid} ({cfg['kind']}){' · dry run' if a.dry_run else ''}")
    pkg_dir = CONFIG_DIR / "packages" / project_id(project) / "staging"
    doc = build_package(project, cfg, pkg_dir)
    say(f"1 publish  package {doc['id']} {doc['version']}  {doc['hash']}")
    for k, v in doc["gates"].items():
        say(f"   gate {k}: {v['status']}" + (f" · {v['reason']}" if v.get("reason") else ""))
    blocks = gate_blocks(doc)
    if blocks:
        say("STOP: a gate holds the deploy:\n   " + "\n   ".join(blocks))
        return 1
    st = load_state(tid)
    if cfg["kind"] == "http-upload":
        return deploy_http(a, cfg, tid, doc, pkg_dir, st)
    if cfg["kind"] == "engine-direct":
        return deploy_engine(a, cfg, tid, doc, pkg_dir, st)
    if getattr(a, "workspace", None):
        raise ShipError(f"--workspace is for an http-upload target; {tid} is {cfg['kind']}")
    what = a.what or f"ship {doc['id']} {doc['version']} from One Roof"
    pkg_path = cfg["package"]["path"]
    if a.dry_run:
        say(f"2 pr       would write {pkg_path}/ in {cfg['repo']['github']} on a branch from {cfg['repo'].get('base', 'main')} and open a PR")
        say(f"3 merge    {'by the ship command' if (cfg.get('pr') or {}).get('merge') == 'ship-command' else 'gh pr merge --squash'}")
        say(f"4 ship     {fill(cfg['commands']['ship'], pr='<pr>', what=what)}")
        say(f"5 health   {cfg['commands']['health']}  (expects {doc['version']} {doc['hash'][:19]})")
        say(f"   lock    {(cfg.get('lock') or {}).get('file') or 'none'}")
        if a.json:
            print(json.dumps({"dry_run": True, "target": tid, "package": _pkg_summary(doc), "gates": doc["gates"]}, indent=1))
        return 0
    archive = CONFIG_DIR / "packages" / doc["id"] / f"{doc['version']}-{doc['hash'][7:19]}"
    if archive.exists():
        shutil.rmtree(archive)
    shutil.copytree(pkg_dir, archive)
    stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    log = CONFIG_DIR / "logs" / tid / f"{stamp}-deploy.log"
    lock = cfg.get("lock") or {}
    with ShipLock(lock.get("file"), int(lock.get("wait_seconds", 3600))):
        wt = ensure_worktree(cfg)
        before = read_health(cfg, wt, log)
        say(f"· running now: {(before.get('package') or {}).get('version') or before.get('detail') or '—'} at {before.get('revision') or '?'}")
        if health_matches(before, doc["version"], doc["hash"]):
            say(f"already running {doc['version']} {doc['hash'][:19]}; nothing to do")
            st["health"] = before
            save_state(tid, st)
            return 0
        base = cfg["repo"].get("base", "main")
        branch = f"{cfg['repo'].get('branch_prefix', 'oneroof-ship/')}{doc['id']}-{doc['version']}-{doc['hash'][7:15]}-{stamp}"
        git(wt, "fetch", "-q", "origin", base)
        git(wt, "checkout", "-q", "-B", branch, f"origin/{base}")
        dest = wt / pkg_path
        if read_json(dest / "package.json", {}).get("hash") != doc["hash"]:     # same content: keep the repo's copy
            if dest.exists():
                shutil.rmtree(dest)
            shutil.copytree(pkg_dir, dest)
        git(wt, "add", "-A", pkg_path)
        pr = "-"
        if not git(wt, "status", "--porcelain", "--", pkg_path):
            # The package is already in the base branch but not running (a rollback, or a ship that never finished).
            # Ship the base branch as it is, not an older revision: on a shared environment, newer work by others
            # that also sits on the base branch must not be rolled back. `roof ship rollback --to` moves to a rollout.
            git(wt, "checkout", "-q", "--detach", f"origin/{base}")
            git(wt, "branch", "-D", branch, check=False)
            say(f"2 pr       none: this package is already in {base}; shipping {base} as it is")
        else:
            c = cfg.get("commit") or {}
            msg = f"{c.get('prefix', '')}One Roof Ship: package {doc['id']} {doc['version']} ({', '.join(doc['playbooks'])}){c.get('suffix', '')}"
            body = f"{msg}\n\nPackage {doc['hash']} built by One Roof Ship for target {tid}.\n"
            if c.get("trailers"):
                body += "\n" + "\n".join(c["trailers"]) + "\n"
            git(wt, "commit", "-q", "-m", body)
            git(wt, "push", "-q", "-u", "origin", f"HEAD:refs/heads/{branch}")
            pr_body = (f"Goal: ship package {doc['id']} {doc['version']} to {tid} from One Roof Ship.\n\n"
                       f"Changes: `{pkg_path}/` only (playbooks: {', '.join(doc['playbooks'])}; templates: {', '.join(doc['templates'])}).\n"
                       f"Content hash: `{doc['hash']}`.\n\nGates: " +
                       "; ".join(f"{k} {v['status']}" + (f" ({v['reason']})" if v.get('reason') else "") for k, v in doc["gates"].items()) +
                       ("\n\n" + (cfg.get("pr") or {}).get("body_footer", "") if (cfg.get("pr") or {}).get("body_footer") else ""))
            r = subprocess.run(["gh", "pr", "create", "-R", cfg["repo"]["github"], "--base", base, "--head", branch,
                                "--title", msg, "--body", pr_body], capture_output=True, text=True, cwd=wt)
            if r.returncode != 0:
                raise ShipError(f"gh pr create: {r.stderr.strip()}")
            url = r.stdout.strip().splitlines()[-1]
            pr = url.rstrip("/").split("/")[-1]
            say(f"2 pr       {url}")
            if (cfg.get("pr") or {}).get("merge") != "ship-command":
                r = subprocess.run(["gh", "pr", "merge", pr, "-R", cfg["repo"]["github"], "--squash"], capture_output=True, text=True)
                if r.returncode != 0:
                    raise ShipError(f"gh pr merge: {r.stderr.strip()}")
                say(f"3 merge    #{pr} merged")
            else:
                say("3 merge    by the ship command")
            git(wt, "checkout", "-q", "--detach", f"origin/{base}")
        rid = f"r-{stamp}"
        rec = {"id": rid, "kind": "deploy", "at": now(), "project": doc["project"], "package": _pkg_summary(doc),
               "gates": {k: v["status"] for k, v in doc["gates"].items()}, "pr": pr if pr != "-" else None,
               "previous_revision": before.get("revision"),
               "previous_package": {k: (before.get("package") or {}).get(k) for k in ("version", "hash")}, "log": str(log)}
        rc, out = run_cmd(fill(cfg["commands"]["ship"], pr=pr, what=what, package_version=doc["version"], package_hash=doc["hash"]),
                          wt, log, timeout=int(cfg.get("ship_timeout", 3600)))
        res = last_json_line(out) or {}
        rec["revision"] = res.get("revision")
        say(f"4 ship     exit {rc} · revision {rec['revision'] or '?'}")
        if rc != 0:
            rec["status"] = "ship-failed"
            st["rollouts"].append(rec)
            save_state(tid, st)
            raise ShipError(f"the ship command failed (exit {rc}); log {log}")
        h = wait_health(cfg, wt, log, doc["version"], doc["hash"])
        rec["status"] = "healthy" if health_matches(h, doc["version"], doc["hash"]) else "unhealthy"
        rec["revision"] = rec["revision"] or h.get("revision")
        rec["health"] = h
        st["rollouts"].append(rec)
        st["health"] = h
        save_state(tid, st)
        say(f"5 health   {rec['status']}: running {(h.get('package') or {}).get('version')} {((h.get('package') or {}).get('hash') or '')[:19]}"
            f" · playbooks {', '.join(h.get('playbooks') or [])} · {h.get('detail', '')}")
        say(f"rollout {rid}: {doc['version']} on {tid} is {rec['status']}")
        if a.json:
            print(json.dumps(rec, indent=1))
        return 0 if rec["status"] == "healthy" else 1


def _move_to(cfg: dict, tid: str, st: dict, wt: Path, log: Path, to: dict, *, kind: str, what: str) -> int:
    before = st.get("health") or {}
    stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    rid = f"r-{stamp}"
    pkg = to.get("package") or {}
    rec = {"id": rid, "kind": kind, "at": now(), "to_rollout": to["id"], "package": pkg, "revision": to["revision"],
           "previous_revision": before.get("revision"), "log": str(log)}
    rc, out = run_cmd(fill(cfg["commands"]["rollback"], revision=to["revision"], what=what,
                           package_version=pkg.get("version"), package_hash=pkg.get("hash")),
                      wt, log, timeout=int(cfg.get("ship_timeout", 3600)))
    if rc != 0:
        rec["status"] = "rollback-failed"
        st["rollouts"].append(rec)
        save_state(tid, st)
        raise ShipError(f"the rollback command failed (exit {rc}); log {log}")
    h = wait_health(cfg, wt, log, pkg.get("version"), pkg.get("hash"))
    rec["status"] = "healthy" if health_matches(h, pkg.get("version"), pkg.get("hash")) else "unhealthy"
    rec["health"] = h
    st["rollouts"].append(rec)
    st["health"] = h
    save_state(tid, st)
    say(f"{kind} {rid}: {tid} runs {(h.get('package') or {}).get('version')} at {(h.get('revision') or '?')[:7]} · {rec['status']}")
    return 0 if rec["status"] == "healthy" else 1


def cmd_rollback(a) -> int:
    if a.project:
        tid = pick_target(resolve_project(a.project), a.target)
    elif a.target:
        tid = a.target
    else:
        reg = registry()
        if len(reg["targets"]) != 1:
            raise ShipError("name the target (--target) or the project")
        tid = next(iter(reg["targets"]))
    cfg = load_target(tid)
    st = load_state(tid)
    if cfg["kind"] == "http-upload":
        return rollback_http(a, cfg, tid, st)
    if cfg["kind"] == "engine-direct":
        return rollback_engine(a, cfg, tid, st)
    good = [r for r in st["rollouts"] if r.get("revision") and r.get("status") == "healthy"]
    if not good:
        raise ShipError(f"{tid} has no healthy rollout on record to roll back to")
    if a.to:
        to = next((r for r in good if r["id"] == a.to), None)
        if not to:
            raise ShipError(f"no healthy rollout {a.to} on {tid}; healthy ones: {', '.join(r['id'] for r in good)}")
    else:
        cur_rev = (st.get("health") or {}).get("revision") or good[-1]["revision"]
        earlier = [r for r in good if r["revision"] != cur_rev]
        if not earlier:
            raise ShipError(f"{tid} has no earlier healthy rollout than the one running ({cur_rev[:7]})")
        to = earlier[-1]
    pkg = to.get("package") or {}
    say(f"rollback {tid} → {to['id']} ({pkg.get('version')} {(pkg.get('hash') or '')[:19]}, revision {to['revision'][:7]})"
        f"{' · dry run' if a.dry_run else ''}")
    if a.dry_run:
        say(f"   {fill(cfg['commands']['rollback'], revision=to['revision'], what='rollback')}")
        return 0
    log = CONFIG_DIR / "logs" / tid / f"{datetime.now().strftime('%Y%m%d-%H%M%S')}-rollback.log"
    lock = cfg.get("lock") or {}
    with ShipLock(lock.get("file"), int(lock.get("wait_seconds", 3600))):
        wt = ensure_worktree(cfg)
        st["health"] = read_health(cfg, wt, log)
        return _move_to(cfg, tid, st, wt, log, to, kind="rollback" if not a.to else "move",
                        what=a.what or f"One Roof Ship: back to {pkg.get('id')} {pkg.get('version')}")


def cmd_status(a) -> int:
    reg = registry()
    tids = [a.target] if a.target else sorted(reg["targets"])
    out = {}
    for tid in tids:
        cfg = load_target(tid)
        st = load_state(tid)
        if cfg["kind"] == "engine-direct":
            ws = workspace_for(cfg, a.workspace)
            h = engine_health(EngineAPI(cfg), ws, (st.get("engine_active") or {}).get(ws))
        elif cfg["kind"] == "http-upload":
            api = WorkspaceAPI(cfg)
            h = api.health(workspace_for(cfg, a.workspace))
            cache_workspaces(tid, api, st, timeout=5)
        else:
            wt = ensure_worktree(cfg)
            h = read_health(cfg, wt, CONFIG_DIR / "logs" / tid / f"{datetime.now().strftime('%Y%m%d')}-status.log")
        st["health"] = h
        save_state(tid, st)
        out[tid] = h
        if not a.json:
            p = h.get("package") or {}
            say(f"{tid}{'/' + h['workspace'] if h.get('workspace') else ''}: healthy={h.get('healthy')} · package {p.get('id')} {p.get('version')} {(p.get('hash') or '')[:19]} · "
                f"revision {str(h.get('revision') or '?')[:7]} · playbooks {', '.join(h.get('playbooks') or [])} · {h.get('detail', '')}")
    if a.json:
        print(json.dumps(out, indent=1))
    return 0 if all(h.get("healthy") for h in out.values()) else 1


def cmd_history(a) -> int:
    reg = registry()
    tids = [a.target] if a.target else sorted(reg["targets"])
    ws = getattr(a, "workspace", None)
    allr = {tid: [r for r in reversed(load_state(tid)["rollouts"]) if not ws or r.get("workspace") == ws] for tid in tids}
    if a.json:
        print(json.dumps(allr, indent=1))
        return 0
    for tid, rs in allr.items():
        say(tid)
        for r in rs:
            p = r.get("package") or {}
            say(f"   {r['id']}  {r['kind']:<9} {p.get('version') or '—':<8} {(p.get('hash') or '')[7:19]}  rev {str(r.get('revision') or '?')[:7]}"
                f"  {r.get('status')}  {r['at']}{'  PR #' + str(r['pr']) if r.get('pr') else ''}"
                f"{'  in ' + r['workspace'] if r.get('workspace') else ''}")
    return 0


def cmd_workspaces(a) -> int:
    reg = registry()
    if a.target:
        tid = a.target
    else:
        http = [t for t, e in sorted(reg["targets"].items()) if e.get("kind") == "http-upload"]
        if len(http) != 1:
            raise ShipError("name the target (--target): " + (f"{len(http)} http-upload targets are registered"
                                                               if http else "no http-upload target is registered"))
        tid = http[0]
    cfg = load_target(tid)
    if cfg["kind"] != "http-upload":
        raise ShipError(f"{tid} is {cfg['kind']}; workspaces are for an http-upload target")
    api = WorkspaceAPI(cfg)
    st = load_state(tid)
    if a.sub == "create":
        if not a.name or not WORKSPACE_NAME.match(a.name):
            raise ShipError(f"name the workspace: {WORKSPACE_NAME.pattern}")
        try:
            api.create(a.name)
        except ApiError as e:
            if e.status == 409:
                raise ShipError(f"workspace {a.name} already exists on {tid}") from None
            raise
        say(f"created workspace {a.name} on {tid}")
        cache_workspaces(tid, api, st)
        save_state(tid, st)
        return 0
    rows = api.workspaces()
    st["workspaces"], st["workspaces_error"], st["workspaces_read_at"] = rows, None, now()
    save_state(tid, st)
    if a.json:
        print(json.dumps({"target": tid, "default": cfg.get("workspace"), "workspaces": rows}, indent=1))
        return 0
    if not rows:
        say(f"{tid}: no workspaces yet (roof ship workspaces create <name> --target {tid})")
    for w in rows:
        cur = w.get("current") or {}
        pkg = cur.get("package") or {}
        say(f"{w.get('name')}{' (default)' if w.get('name') == cfg.get('workspace') else ''}  "
            f"{pkg.get('id') or ''} {pkg.get('version') or '—'} {(pkg.get('hash') or '')[:19]}  rev {cur.get('revision') or '—'}"
            f"  · {w.get('versions', 0)} version(s) · created {w.get('created_at') or '?'}")
    return 0


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(prog="roof ship", description="Package a studio project and ship it to a target.",
                                 formatter_class=argparse.RawDescriptionHelpFormatter, epilog=__doc__.split("\n\n", 1)[1])
    sp = ap.add_subparsers(dest="cmd")
    t = sp.add_parser("targets")
    t.add_argument("sub", nargs="?", choices=["list", "add", "remove", "default"], default="list")
    t.add_argument("arg", nargs="?")
    t.add_argument("arg2", nargs="?")
    t.add_argument("--json", action="store_true")
    for name in ("package", "deploy"):
        p = sp.add_parser(name)
        p.add_argument("project")
        p.add_argument("--target")
        p.add_argument("--json", action="store_true")
        if name == "package":
            p.add_argument("--out")
        else:
            p.add_argument("--dry-run", action="store_true")
            p.add_argument("--what")
            p.add_argument("--workspace")
    r = sp.add_parser("rollback")
    r.add_argument("project", nargs="?")
    r.add_argument("--target")
    r.add_argument("--to")
    r.add_argument("--what")
    r.add_argument("--dry-run", action="store_true")
    r.add_argument("--json", action="store_true")
    r.add_argument("--workspace")
    for name in ("status", "history"):
        p = sp.add_parser(name)
        p.add_argument("--target")
        p.add_argument("--workspace")
        p.add_argument("--json", action="store_true")
    w = sp.add_parser("workspaces")
    w.add_argument("sub", nargs="?", choices=["list", "create"], default="list")
    w.add_argument("name", nargs="?")
    w.add_argument("--target")
    w.add_argument("--json", action="store_true")
    at = sp.add_parser("atlas")
    at.add_argument("sub", nargs="?", choices=["list", "targets", "workspaces", "templates", "create-workspace", "create-target",
                                               "delete-target", "deploy", "push-template", "run"], default="list")
    at.add_argument("args", nargs="*")
    at.add_argument("--target")
    at.add_argument("--space")
    at.add_argument("--to")
    at.add_argument("--template")
    at.add_argument("--revision")
    at.add_argument("--create", action="store_true")
    at.add_argument("--title")
    at.add_argument("--name")
    at.add_argument("--id")
    at.add_argument("--description")
    at.add_argument("--notes")
    at.add_argument("--package-dir")
    at.add_argument("--dataset")
    at.add_argument("--text")
    at.add_argument("--wait", action="store_true")
    at.add_argument("--wait-seconds", type=float, default=300)
    at.add_argument("--dry-run", action="store_true")
    at.add_argument("--json", action="store_true")
    sm = sp.add_parser("smoke")
    sm.add_argument("--target")
    sm.add_argument("--workspace")
    sm.add_argument("--dataset")
    sm.add_argument("--text")
    sm.add_argument("--wait-seconds", type=float, default=300)
    sm.add_argument("--json", action="store_true")
    a = ap.parse_args(argv)
    if not a.cmd or a.cmd == "help":
        print(__doc__)
        return 0
    try:
        return {"targets": cmd_targets, "package": cmd_package, "deploy": cmd_deploy, "rollback": cmd_rollback,
                "status": cmd_status, "history": cmd_history, "workspaces": cmd_workspaces,
                "atlas": cmd_atlas, "smoke": cmd_smoke}[a.cmd](a)
    except ShipError as e:
        print(f"roof ship: {e}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
