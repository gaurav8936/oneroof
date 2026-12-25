"""0.21.0 · ONR-95. Read-only sections for the iPad Run places."""
from bisect import bisect_left
from collections import defaultdict
from datetime import datetime, timedelta
import json
import math
import os
from pathlib import Path
import re
import sqlite3
import subprocess
import time

import runplace


def obj(value):
    return value if isinstance(value, dict) else {}


def records(value):
    return [x for x in value if isinstance(x, dict)] if isinstance(value, list) else []


def read(path):
    return obj(runplace._read_json(path)) if not path.is_symlink() else {}


def row(title, subtitle="", detail="", **extra):
    return dict(title=str(title), subtitle=str(subtitle), detail=str(detail), **extra)


def section(title, rows, empty):
    return dict(title=title, rows=rows, empty=empty)


def number(v):
    return isinstance(v, (float, int)) and not isinstance(v, bool) and abs(v) < 1e18 and math.isfinite(v)


def lines(path):
    if path.is_symlink() or not path.is_file():
        return
    try:
        with path.open(errors="replace") as f:
            for line in f:
                try:
                    yield obj(json.loads(line))
                except ValueError:
                    continue
    except OSError:
        pass


def telemetry(support):
    return Path(os.getenv("ONEROOF_TELEMETRY_DIR") or Path(support) / "telemetry")


def settings(support):
    s = read(telemetry(support) / "settings.json")

    def fields(key, **defaults):
        source = obj(s.get(key)) if key else s
        for k, default in defaults.items():
            v = source.get(k)
            if type(v) is not type(default) and not (type(default) is float and number(v)):
                v = default
            yield row(re.sub("([a-z])([A-Z])", r"\1 \2", k).capitalize(),
                      ("On" if v else "Off") if type(v) is bool else str(v))

    custom = obj(s.get("redaction")).get("custom")
    return {"sections": [
        section("Retention and sampling", list(fields(None, retentionDays=14, transcriptDays=7, sampleRate=1.0)), ""),
        section("Redaction", list(fields("redaction", keys=True, emails=True, urlPasswords=True,
                privateKeys=True, maxPayload=2000)) + [row("Custom rules", len(custom) if isinstance(custom, list) else 0)], ""),
        section("Alerts", list(fields("alerts", enabled=True, dailyCostUSD=50.0, errorsPerHour=20,
                slowToolSeconds=120.0, quotaPercent=90.0)), ""),
        section("Langfuse · Change settings on the Mac", list(fields("export", enabled=False, sendPayloads=False)), "")]}


def source_records(support, prefix, since):
    # AgentTraceCollector caches already-redacted spans separately. Never open raw transcripts.
    if prefix == "spans":
        cache = read(telemetry(support)/"agent-traces.json")
        for batch in obj(cache.get("spans")).values():
            yield from records(batch)
    first = datetime.fromtimestamp(since).date().isoformat()
    for p in telemetry(support).glob(prefix + "-*.jsonl"):
        if p.name[len(prefix)+1:][:10] < first:
            continue
        yield from lines(p)


def samples(support, prefix, since):
    for s in source_records(support, prefix, since):
        stamp = s.get("start" if prefix == "spans" else "at")
        if number(stamp) and since * 1000 <= stamp < 253402300799000:
            s["attributes"] = obj(s.get("attributes"))
            yield s


def spans(support, trace="", now=None, search=""):
    groups = defaultdict(dict)
    for s in samples(support, "spans", (now or time.time()) - 7*86400):
        tid, sid = s.get("traceId"), s.get("spanId")
        if not (isinstance(tid, str) and tid and isinstance(sid, str) and sid and number(s.get("end"))):
            continue
        if not trace or tid == trace:
            groups[tid][sid] = s
    rows = []
    for tid, by_id in groups.items():
        children = defaultdict(list)
        for s in sorted(by_id.values(), key=lambda x: x["start"]):
            parent = s.get("parentSpanId")
            children[parent if isinstance(parent, str) and parent in by_id else None].append(s)
        if not children[None]:
            continue
        root = children[None][0]
        start = min(s["start"] for s in by_id.values())
        end = max(s["end"] for s in by_id.values())
        duration = max(1, end-start)
        if not trace:
            account = root["attributes"].get("oneroof.account", "")
            if search.casefold() not in join(root.get("name"), account, root.get("source")).casefold():
                continue
            errors = sum(obj(s.get("status")).get("code") == "error" for s in by_id.values())
            tools = sum("gen_ai.tool.name" in s["attributes"] for s in by_id.values())
            costs = [s["attributes"].get("oneroof.cost_usd") for s in by_id.values()]
            cost = root["attributes"].get("oneroof.cost_usd")
            prices = [cost] if number(cost) else [c for c in costs if number(c)]
            info = "%s · %s · %d spans · %d tools · %d errors · %.2fs" % (
                datetime.fromtimestamp(start/1000).strftime("%b %d %H:%M"), root.get("source", ""),
                len(by_id), tools, errors, duration/1000)
            rows.append(row(root.get("name", tid), join(account, info) + (" · $%.4f" % sum(prices) if prices else ""),
                            trace=tid, sort=end))
            continue
        stack = [(r, 0) for r in reversed(children[None])]
        while stack:
            s, depth = stack.pop()
            elapsed = max(0, s["end"]-s["start"])
            status = obj(s.get("status"))
            detail = ["Trace " + tid, "Span " + s["spanId"], str(status.get("message") or "")]
            detail += [f"{k}  {v}" for k, v in sorted(s["attributes"].items())]
            rows.append(row(s.get("name", "?"), "%s · %s · %s · +%.0f ms · %.0f ms" % (
                s.get("source", ""), s.get("kind", ""), status.get("code", ""), s["start"]-start, elapsed),
                "\n".join(detail), depth=depth, offset=(s["start"]-start)/duration, width=elapsed/duration))
            stack.extend((c, depth+1) for c in reversed(children[s["spanId"]]))
    if not trace:
        rows = sorted(rows, key=lambda x: -x["sort"])[:300]
    return {"sections": [section("Span waterfall" if trace else "Recent traces · Last 7 days", rows,
                                 "No matching spans in the Mac’s telemetry folder.")]}


def analytics(support, now=None):
    now = now or time.time()
    today = datetime.fromtimestamp(now).date().isoformat()
    costs = defaultdict(lambda: [0, 0, 0, False])
    tools, errors, seats = defaultdict(list), defaultdict(list), defaultdict(list)
    for s in samples(support, "spans", now - 7*86400):
        if not number(s.get("end")) or not s.get("spanId") or not s.get("traceId"):
            continue
        a, status = s["attributes"], obj(s.get("status"))
        if s.get("source") == "agent" and a.get("gen_ai.operation.name") == "chat":
            i, o = (a.get("gen_ai.usage."+k+"_tokens", 0) for k in ("input", "output"))
            if number(i) and number(o) and i+o > 0:
                day = datetime.fromtimestamp(s["start"]/1000).date().isoformat()
                r = costs[day, str(a.get("oneroof.account", "?")), str(a.get("gen_ai.request.model", "?"))]
                usd = a.get("oneroof.cost_usd")
                r[0] += usd if number(usd) else 0
                r[1] += i
                r[2] += o
                r[3] |= not number(usd) and o > 0
        tool, system = a.get("gen_ai.tool.name"), a.get("oneroof.tool.system")
        if status.get("code") == "error":
            errors["%s · %s" % (system or a.get("oneroof.agent") or s.get("source"),
                                tool or str(s.get("name")).split(" · ")[0])].append((s["end"], str(status.get("message") or "")))
        if tool and "oneroof.tool.unfinished" not in a:
            tools[f"{system or '?'} · {tool}"].append(max(0, s["end"]-s["start"])/1000)
    for p in samples(support, "metrics", now - 21600):
        if p.get("name") == "seat.quota_percent" and number(p.get("value")):
            seats[str(p["attributes"].get("seat", "?"))].append((p["at"]/1000, p["value"]))
    quota = []
    for seat, pts in sorted(seats.items()):
        pts.sort()
        recent = [p for p in pts if p[0] >= now-3600]
        burn = "insufficient readings"
        if recent and recent[-1][0]-recent[0][0] >= 300:
            burn = "+%.1f%% / h" % (max(0, recent[-1][1]-recent[0][1])*3600/(recent[-1][0]-recent[0][0]))
        quota.append(row(seat, "%.1f%% used · %s" % (pts[-1][1], burn)))
    slow = []
    for name, values in tools.items():
        n = len(values)
        if n >= 3:
            values.sort()
            median, high = (values[int((n-1)*p+.5)] for p in (.5, .95))
            slow.append(row(name, "%d calls · p50 %.2fs · p95 %.2fs · max %.2fs" % (n, median, high, values[-1]), sort=high))
    totals = [row("Today" if day else "Last 7 days", "$%.4f" % sum(v[0] for k, v in costs.items() if not day or k[0] == day))
              for day in (today, None)] if costs else []
    return [section("Agent cost · list price estimates", totals, "No agent chat tokens recorded on the Mac."),
            section("By account and model", [row(" · ".join(k), "%s · %d in · %d out" % (
                "no price" if v[3] else "$%.4f" % v[0], v[1], v[2])) for k, v in sorted(costs.items(), reverse=True)], "No usage."),
            section("Errors · 7 days", [row(k, f"{len(v)} errors", max(v)[1]) for k, v in sorted(errors.items(), key=lambda x: -len(x[1]))], "No errors recorded."),
            section("Slow tools · 7 days", sorted(slow, key=lambda x: -x["sort"])[:8], "No tool with three finished calls."),
            section("Quota burn", quota, "No seat readings from One Roof in the last six hours.")]


def join(*args):
    return " · ".join(str(x) for x in args if x is not None and x != "")


def targets(home=None):
    config = Path(os.getenv("XDG_CONFIG_HOME") or Path.home()/".config")
    base = Path(home or os.getenv("ONEROOF_SHIP_HOME") or config/"oneroof/ship")
    sections = []
    for key, value in sorted(obj(read(base/"targets.json").get("targets")).items()):
        if "/" in key or "\x00" in key:
            continue
        e = obj(value)
        st = read(base/"state"/(key+".json"))
        h = obj(st.get("health"))
        health = "healthy" if h.get("healthy") is True else "not healthy" if h.get("healthy") is False else "not read"
        pkg = obj(h.get("package"))
        rows = [row(join(key, e.get("kind"), pkg.get("version"), health),
                    join(h.get("detail"), h.get("read_at"), h.get("revision"), pkg.get("hash")),
                    join(e.get("workspace"), e.get("space"), st.get("workspaces_error")))]
        if isinstance(e.get("serves"), list):
            rows.append(row("Serves", ", ".join(map(str, e["serves"]))))
        for r in reversed(records(st.get("rollouts"))):
            rows.append(row(join(r.get("kind", "deploy"), obj(r.get("package")).get("version"), r.get("status")),
                            join(r.get("at"), r.get("revision"), "PR #"+str(r["pr"]) if r.get("pr") else "")))
        atlas = obj(st.get("atlas"))
        if atlas:
            rows.append(row("Atlas · Admin" if atlas.get("admin") else "Atlas", join(atlas.get("read_at"), atlas.get("error"))))
        for w in records(st.get("workspaces")) + records(atlas.get("workspaces")):
            for t in records(w.get("targets")) or [w]:
                cur = obj(t.get("current"))
                rows.append(row(join(w.get("title") or w.get("name"), (t.get("title") or t.get("name")) if t is not w else ""),
                                join(obj(t.get("template")).get("title"), obj(cur.get("package")).get("version"),
                                     cur.get("revision")) or "Nothing deployed"))
        for t in records(atlas.get("templates")):
            rows.append(row(join("Template", t.get("title") or t.get("id")), t.get("version") or ""))
        sections.append(section(e.get("title") or key, rows, ""))
    return {"sections": sections or [section("Targets", [], "No targets in the Mac’s ship/targets.json.")]}


SECRET = re.compile(r"sk-[A-Za-z0-9]{16,}|AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY|xox[bp]-[A-Za-z0-9-]{10,}|ghp_[A-Za-z0-9]{20,}", re.I)


def package_checks(m):
    images = obj(m.get("images"))
    floating = [k for k, v in images.items() if "@sha256:" not in str(v) and
                str(v).split("/")[-1].partition(":")[2] in ("", "latest")]
    why = []
    if not images:
        why.append("No images listed")
    if floating:
        why.append("Floating images: " + ", ".join(floating))
    if SECRET.search(json.dumps(m)):
        why.append("Secret-looking values in the manifest")
    if m.get("env") is None:
        why.append("No env section")
    if not m.get("evals"):
        why.append("No exams named")
    if m.get("install") is None:
        why.append("No install section")
    return why


def exam_checks(system):
    why, count = [], 0
    if system.get("id") == "emulator" or system.get("kind") == "emulator":
        why.append("Mocked emulator exams cannot open the gate")
    for exam in records(obj(system.get("evals")).get("sets")):
        metrics = obj(obj(exam.get("last_run")).get("metrics"))
        for name, bar in obj(exam.get("must_pass")).items():
            count += 1
            ceiling = name.endswith("_max")
            m = obj(metrics.get(name, metrics.get(name[:-4]) if ceiling else None))
            k, n = m.get("k"), m.get("n")
            label = join(exam.get("id"), name)
            if not (number(k) and number(n) and 0 <= k <= n and n > 0 and number(bar)):
                why.append(label + " · no valid measurement")
            elif (k/n > bar if ceiling else k/n < bar):
                why.append(f"{label} · {k}/{n} {'>' if ceiling else '<'} {bar}")
    return why if count else why + ["No exam with a must-pass bar has run"]


def ship(support):
    page = runplace.ship(support)
    bundles = []
    for path in Path(support).glob("studio-bundles/*/*.tar.gz"):
        try:
            stat = path.stat()
            bundles.append(row(join(path.parent.name, path.name[:-7]), join(f"{stat.st_size:,} bytes",
                               datetime.fromtimestamp(stat.st_mtime).strftime("%Y-%m-%d %H:%M")), sort=stat.st_mtime))
        except OSError:
            continue
    gates = []
    for system in page["systems"]:
        if system["up"]:
            why = exam_checks(system) + package_checks(obj(obj(system.get("package")).get("manifest")))
            gates.append(row(system.get("name") or system.get("id"), "Held" if why else "Exam and package checks passed",
                             "\n".join(why)))
    page["sections"] = [section("Promote · Check project trials and Path on the Mac before promoting", gates,
                                "No connected system has returned its checks."),
                        section("Bundles", sorted(bundles, key=lambda b: -b["sort"]), "No archives in studio-bundles on the Mac.")]
    return page


def package(projects, project):
    import buildplus
    path = buildplus.project_path(projects, project)
    if not path:
        return {"sections": [section("Package", [], "Open a project in Studio on the Mac.")]}
    root = Path(path)
    m = read(root/"package/manifest.yaml")
    parts = []
    if m:
        parts.append(row(join(m.get("name") or root.name, m.get("version")), "\n".join(package_checks(m)) or "Package checks passed"))
        contract = ("contract.json", "intents.json", "use_cases.json", "restrictions.yaml",
                    "input_gate.yaml", "controls.defaults.yaml")
        missing = [f for f in contract if not (root/"intake"/f).is_file()]
        parts.append(row("Contract", "Missing " + ", ".join(missing) if missing else "All six files present"))
        if isinstance(m.get("env"), dict):
            parts.append(row("Environment settings", ", ".join(sorted(m["env"]))))
        if m.get("install") is not None:
            parts.append(row("Install", "Steps listed in package/manifest.yaml"))
        for group in ("images", "models", "evals"):
            for k, v in obj(m.get(group)).items():
                parts.append(row(join(group, k), SECRET.sub("[redacted]", str(v))))
        for group in ("agents", "recipes"):
            for f in sorted((root/group).glob("*.yaml")):
                parts.append(row(join(group, f.stem), read(f).get("version") or "Unversioned"))
    env = read(root/"ship/environments.yaml")
    route = [row(join(e.get("title") or e.get("id"), e.get("kind")),
                 join(" → ".join(map(str, e["promotes_to"])) if isinstance(e.get("promotes_to"), list) else "",
                      e.get("rollback")))
             for e in records(env.get("environments"))]
    if not route:
        if (root/"ship/environments.yaml").exists():
            route.append(row("Cannot read environments", "Check ship/environments.yaml on the Mac."))
        else:
            route.append(row("Default path", "Local → staging → customer VM",
                             "24 h soak on staging · 10% canary · at most 2% errors"))
    for w in records(env.get("promotions")):
        route.append(row(f"{w.get('from')} → {w.get('to')}", join(w.get("conditions"), w.get("canary"))))
    for p in reversed(records(read(root/"package/promotions.json").get("promotions"))):
        route.append(row(join(p.get("version"), p.get("to")), p.get("at") or ""))
    # Only read the existing gate. Never invoke 'run', a shell or a project executable.
    trials = []
    try:
        proc = subprocess.run(["/Applications/One Roof.app/Contents/MacOS/oneroof-trials",
                               "ship-gate", "--project", str(root)], capture_output=True, timeout=5)
        if proc.returncode in (0, 1) and b"ship-gate" in proc.stdout:
            trials = [row("Held" if proc.returncode else "Open", proc.stdout.decode("utf8", "replace").strip())]
    except (OSError, ValueError, subprocess.SubprocessError):
        pass
    selected = next(p["id"] for p in projects if p["path"] == path)
    return dict(projects=projects, selected=selected, sections=[
        section("Package · "+root.name, parts, "No readable package/manifest.yaml in this project."),
        section("Ship-gate trials", trials, "Gate unavailable. Check Trials on the Mac."),
        section("Path · Promote on the Mac", route, "")])


def query(db, sql, args=()):
    if db is None:
        return []
    try:
        return [dict(r) for r in db.execute(sql, args)]
    except sqlite3.Error:
        return []
    finally:
        db.close()


def timestamp(value):
    try:
        return datetime.fromisoformat(str(value).replace("Z", "+00:00")).timestamp()
    except (ValueError, OverflowError, OSError):
        return 0


def clock(at):
    return datetime.fromtimestamp(at).strftime("%a %b %d %H:%M")


def run_data(ledger, key=None):
    root = Path(ledger).parent
    sql = "SELECT * FROM runs "
    rows = query(runplace._ledger(ledger), sql + ("WHERE id=?" if key else "ORDER BY started DESC LIMIT 10000"),
                 (key,) if key else ())
    data = {str(r["id"]): r for r in rows if r.get("id") and r.get("loop")}
    for f in root.glob("*/state.json"):
        if f.parent.is_symlink():
            continue
        current = obj(read(f).get("run"))
        name = f.parent.name
        if current.get("id") and current.get("started"):
            rid = f"roofd-{name}-{current['id']}"
            if rid not in data and (not key or rid == key):
                if any(line.get("runId") == current["id"] and line.get("kind") == "stop"
                       for line in lines(f.parent/"rounds.jsonl")):
                    continue
                data[rid] = dict(loop=name, engine="roofd", result="running", started=current.get("started"))
    return data


def journal_roots(shared):
    configs = [shared.parent/"ae.config.yaml", shared/"ae.config.yaml", Path.home()/".config/ae/config.yaml"]
    if os.getenv("AE_CONFIG"):
        configs.insert(0, Path(os.environ["AE_CONFIG"]).expanduser())
    for config in configs:
        try:
            text = config.read_text(errors="replace")
        except OSError:
            continue
        match = re.search(r"(?m)^journal:[ \t]*\n(?:[ \t]+.*\n)*?[ \t]+root:[ \t]*([^#\n]+)", text)
        if match:
            path = Path(match[1].strip().strip("\"'")).expanduser()
            if path.is_absolute():
                yield path
        break
    yield shared/"journal"
    yield Path.home()/".ae/journal"


def report(ledger, key, journals=None):
    r = run_data(ledger, key).get(key)
    if not r:
        return None
    root = Path(ledger).parent
    name = str(r["loop"])
    rows = [row(join(name, r.get("result")), join(r.get("started"), r.get("ended"), r.get("mode"),
                r.get("engine"), r.get("cost_usd")), r.get("summary") or "")]
    ref = str(r.get("journal_ref") or "")
    if ref.startswith("journal:"):
        ref = ref[8:]
    if key.startswith(f"roofd-{name}-") and re.fullmatch(r"[\w.-]+", name) and name not in (".", ".."):
        if not (root/name).is_symlink():
            for line in lines(root/name/"rounds.jsonl"):
                if f"roofd-{name}-{line.get('runId')}" == key:
                    rows.append(row(join(line.get("kind"), line.get("n"), line.get("agent")),
                                    join(line.get("started"), line.get("note"), line.get("exitCode")),
                                    line.get("checkOutput") or ""))
    elif ref.startswith("runs/") and ref.endswith(".md") and "\x00" not in ref:
        for journal in journals or journal_roots(root.parent):
            try:
                p = Path(journal)/ref
                p.resolve().relative_to((Path(journal)/"runs").resolve())
                if p.is_file() and not (Path(journal)/"runs").is_symlink():
                    with p.open(errors="replace") as f:
                        rows.append(row("Journal report", f.read(128000)))
                    break
            except (OSError, RuntimeError, ValueError):
                continue
    if len(rows) == 1:
        rows.append(row("No matching journal report or rounds on the Mac."))
    return {"sections": [section("Run report", rows, "")]}


def cron_field(field, lo, hi):
    values = set()
    for part in field.split(","):
        base, _, step = part.partition("/")
        left, _, right = base.partition("-")
        a = lo if base == "*" else int(left)
        b = int(right) if right else hi if step or base == "*" else a
        if not lo <= a <= b <= hi or int(step or 1) < 1:
            raise ValueError()
        values.update(range(a, b+1, int(step or 1)))
    return sorted(values)


def slots(spec, start, end):
    try:
        text = str(spec).strip()
        if text.lower().startswith("cron "):   # review R1 #6: kit loops write "cron <5 fields>" (LoopFiles)
            text = text[5:]
        m, h, d, mo, w = text.split()
        minutes, hours = cron_field(m, 0, 59), cron_field(h, 0, 23)
        days, months, weekdays = cron_field(d, 1, 31), cron_field(mo, 1, 12), cron_field(w, 0, 7)
    except ValueError:
        return []
    day = datetime.fromtimestamp(start).replace(hour=0, minute=0, second=0, microsecond=0)
    result = []
    while day.timestamp() < end:
        dom = day.day in days
        dow = day.isoweekday() % 7 in weekdays or day.isoweekday() in weekdays
        if day.month in months and ((dom or dow) if d != "*" and w != "*" else (dom and dow)):
            for hour in hours:
                for minute in minutes:
                    at = day.replace(hour=hour, minute=minute).timestamp()
                    if start <= at < end:
                        result.append(at)
        day += timedelta(days=1)
    return result


def schedules(store, now, start, end, since, issues):
    upcoming = []
    names = {r["session_id"]: r["name"] for r in query(runplace._store(store), "SELECT session_id, name FROM history_sessions")}
    for s in query(runplace._store(store), "SELECT * FROM schedules WHERE kind IN ('tonight','nightly')"):
        name = names.get(s.get("session_id")) or s.get("session_id")
        last, result = s.get("last_run"), str(s.get("last_result") or "")
        if number(last) and since <= last <= now and result.lower().startswith(("fail", "miss", "error")):
            issues.append(row(name, join(clock(last), result), sort=last))
        if s["kind"] == "tonight" and s.get("last_run") is not None:
            continue
        base = s.get("armed_at") if s["kind"] == "tonight" else now
        if not number(base) or not 0 < base <= now:
            base = now
        spec = f"{s.get('minute')} {s.get('hour')} * * *"
        due = slots(spec, base+1, base+90001)
        if due and start <= due[0] < end:
            upcoming.append(row(name, join(clock(due[0]), s["kind"], "session"), sort=due[0]))
    return upcoming


def runs(ledger, store, window="today", now=None, loops=None):
    now = now or time.time()
    day = datetime.fromtimestamp(now).replace(hour=0, minute=0, second=0, microsecond=0)
    eight = day.replace(hour=8)
    start, end = (now, eight.timestamp()) if now < eight.timestamp() else (
        max(now, day.replace(hour=18).timestamp()), (eight+timedelta(days=1)).timestamp())
    since = {"24h": now-86400, "week": now-7*86400}.get(window, day.timestamp())
    root = Path(ledger).parent
    feed, issues, times = [], [], defaultdict(list)
    for key, r in run_data(ledger).items():
        at = timestamp(r.get("started"))
        name = str(r["loop"])
        if not now-7*86400 <= at <= now:
            continue
        times[name].append(at)
        if at >= since:
            status = str(r.get("result") or "running")
            if r.get("mode") in ("shadow", "dry") or status == "dry":
                status = "Trial"
            ended = timestamp(r.get("ended"))
            duration = f"{ended-at:.0f}s" if ended >= at else ""
            item = row(join(name, status), join(clock(at), duration, r.get("mode"), r.get("engine"),
                                               r.get("summary")), run=key, sort=at)
            feed.append(item)
            if status.lower() in ("fail", "failed", "error", "missed"):
                issues.append(item)
    if loops is None:
        try:
            loops = runplace.loops(str(root), ledger)["loops"]
        except (sqlite3.Error, AttributeError, TypeError, ValueError, KeyError):
            loops = []
    tonight = schedules(store, now, start, end, since, issues)
    later = []
    for loop in loops:
        name = str(loop.get("name"))
        if not loop.get("on") or not re.fullmatch(r"[\w.-]+", name) or name in (".", ".."):
            continue
        spec = loop.get("schedule")
        if loop.get("engine") == "roofd" and not (root/name).is_symlink():
            config = read(root/name/"loop.json")
            trigger = obj(obj(config.get("trigger")).get("at"))
            spec = config.get("externalSchedule") or (f"{trigger.get('minute')} {trigger.get('hour')} * * *" if trigger else spec)
        upcoming = slots(spec, start, end)
        if upcoming:
            tonight.append(row(name, join(clock(upcoming[0]), spec, f"{len(upcoming)} scheduled"), sort=upcoming[0]))
        future = slots(spec, now, (day+timedelta(days=1)).timestamp())
        if future:
            later.append(row(name, join(clock(future[0]), spec), sort=future[0]))
        actual = sorted(times[name])
        if not actual:
            continue
        expected = slots(spec, max(since, actual[0]+60), now-600)
        for i, t in enumerate(expected):
            gap = expected[i+1]-t if i+1 < len(expected) else 3600
            j = bisect_left(actual, t-300)
            if j == len(actual) or actual[j] >= t+min(5400, max(300, gap*.95)):
                missed = row(join(name, "Missed"), join(clock(t), "No run recorded"), sort=t)
                issues.append(missed)
                feed.append(missed)
    if window == "tonight":
        return {"sections": [section("Tonight · Loops and sessions", sorted(tonight, key=lambda r: r["sort"]),
                                     "Nothing scheduled on the Mac before 8 am.")]}
    sections = [section("Failed and missed", sorted(issues, key=lambda r: -r["sort"])[:300], "No failures or missed slots recorded."),
                section(f"Runs · {len(feed)} · newest first", sorted(feed, key=lambda r: -r["sort"])[:500],
                        "No runs in the Mac’s loop ledger for this window.")]
    if window == "today":
        sections.insert(1, section("Up next", sorted(later, key=lambda r: r["sort"]), "Nothing else scheduled today."))
    return {"sections": sections}


def browser_tabs():
    import tabs
    sections = []
    for app, entries, empty in tabs.browser_tabs():
        windows = defaultdict(list)
        for wid, index, active, url, title in entries:
            windows[wid].append(row(join(index, title or url, "Active" if active == "true" else ""), url))
        for n, items in enumerate(windows.values(), 1):
            sections.append(section(join(app, f"Window {n}"), items, empty))
        if not windows:
            sections.append(section(app, [], empty))
    return {"sections": sections or [section("Browser tabs", [], "No supported Chromium browser or Safari running on the Mac.")]}


def cost(ledger, support):
    try:
        page = runplace.cost(ledger)
    except (sqlite3.Error, TypeError, ValueError):
        page = runplace.cost(None)
    return dict(page, sections=analytics(support))
