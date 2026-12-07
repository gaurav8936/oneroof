#!/usr/bin/env python3
"""A/B confirmation for the perf gate (LAB-1903, LAB-1562): a busy Mac must not fail a release on its own.

The perf suite first compares the candidate with the previous release's stored baseline. When that finds a regression,
oneroof-test re-measures only the affected scenarios / gestures with the previous release app and the candidate
interleaved on the same Mac (B A B A), and the verdict comes from that same-time comparison: both sides see the same
load. Each measure's noise band is the spread of its repeat runs (previous release and candidate), so a difference
smaller than the Mac's own run-to-run noise never fails.

  ab.py plan  <out dir>                       → prints "SCEN=<a,b> GEST=<0|1> RESCUE=<0|1> TEXT=<n>" for the shell
  ab.py merge <out dir> <previous version>    → <out>/perf-ab/merged/perf/… + <out>/perf-ab/baseline.json
  ab.py verdict <perf.json>                   → one line: the measures' verdict and, separately, the text checks
  ab.py --self-test                           → checks plan/merge/noise on synthetic runs (no app, no Mac load)

Layout written by oneroof-test: <out>/perf-ab/{prev,cand}-<r>/scenarios/result.json (perf-check) and
<out>/perf-ab/{prev,cand}-g<r>/st-log.txt (gesture journey), r = 1, 2."""
import json, os, pathlib, re, shutil, statistics, sys

# LAB-2251: nothing the harness starts may touch the login Keychain. The A/B app runs themselves go through run-app.sh and
# perf-check.sh (both set ONEROOF_NO_KEYCHAIN=1 and ONEROOF_FRESH_PROFILE=1: a previous release ignores the first, and the
# second points it at a Hugging Face item that does not exist); this keeps the flag in anything ab.py starts too.
os.environ.setdefault("ONEROOF_NO_KEYCHAIN", "1")

SCEN_KEYS = ['app_cpu', 'roofd_cpu', 'main_busy', 'stalls_50_per_min', 'stall_ms_per_s', 'longest_stall_ms', 'model_changes_per_s',
             'children_per_min', 'footprint_mb', 'mb_per_terminal']
SCENARIOS = ('idle', 'home', 'places', 'places-sessions', 'places-others', 'spinners6', 'memory', 'learn', 'busy')
# Fails A/B can settle: a measure vs the previous release, or perf-check's comparison with its 1.9.3 study numbers.
# Anything else (a run that did not finish, a budget, no measurement) fails as before and stops the A/B.
REGRESSION = re.compile(r'^(scenario|gesture) (\S+) (\w+) [\d.]+ vs [\d.]+ ')
STUDY = re.compile(r'^perf-check: (\S+) (\w+) [\d.]+ > baseline ')
# LAB-2834: a failed text check is about what the terminal shows, not about speed. It still fails the run, but it no
# longer stops the A/B: the measures are settled against the previous release and the text checks are reported apart.
TEXT = re.compile(r'^gesture text check: ')


def plan(out):
    perf = json.loads((pathlib.Path(out) / 'perf.json').read_text())
    scen, gest, other, text = set(), False, [], []
    for f in perf.get('fails', []):
        if TEXT.match(f):
            text.append(f); continue
        m = REGRESSION.match(f) or STUDY.match(f)
        if m and REGRESSION.match(f):
            if m.group(1) == 'scenario': scen.add(m.group(2))
            else: gest = True
        elif m:
            scen.add(m.group(1))
        else:
            other.append(f)
    scen = sorted(s for s in scen if s in SCENARIOS)
    rescue = bool(scen or gest) and not other
    return dict(scen=scen, gest=gest, rescue=rescue, other=other, text=text)


def verdict(perf_json):
    """LAB-2834 · The A/B's line: the measures (everything but text checks) and the text checks, each on its own."""
    j = json.loads(pathlib.Path(perf_json).read_text())
    fails = j.get('fails', [])
    text = [f for f in fails if TEXT.match(f)]
    rest = [f for f in fails if not TEXT.match(f)]
    m = ('measures PASS (the first comparison was the Mac, not the build)' if not rest
         else f'measures FAIL ({len(rest)}: confirmed against the previous release on this Mac)')
    t = 'text checks pass' if not text else f'text checks FAIL ({len(text)}, reported apart: not a speed question)'
    return f'{m} · {t}'


def scen_runs(dirs):
    runs = {}
    for d in dirs:
        p = pathlib.Path(d) / 'scenarios' / 'result.json'
        if not p.exists(): p = pathlib.Path(d) / 'result.json'
        if not p.exists(): continue
        for s, r in json.loads(p.read_text()).get('scenarios', {}).items():
            for k, v in r.items():
                if k in SCEN_KEYS and v is not None: runs.setdefault(s, {}).setdefault(k, []).append(float(v))
    return runs


def gest_runs(logs):
    runs = {}
    for gl in logs:
        gl = pathlib.Path(gl)
        if not gl.exists(): continue
        for line in gl.read_text().splitlines():
            m = re.match(r'^[\d.]+\s+PROBE (\S+) (.*)$', line)
            if m:
                for k, v in re.findall(r'(\w+)=([\d.]+)', m.group(2)): runs.setdefault(m.group(1), {}).setdefault(k, []).append(float(v))
    return runs


def median(d):
    return {n: {k: round(statistics.median(v), 3) for k, v in ks.items()} for n, ks in d.items()}


def spread(*ds):
    """Noise band per measure: the widest max−min over the repeat runs of either app."""
    out = {}
    for d in ds:
        for n, ks in d.items():
            for k, v in ks.items():
                if len(v) > 1: out.setdefault(n, {})[k] = round(max(out.get(n, {}).get(k, 0), max(v) - min(v)), 3)
    return out


def merge(out, prev_version):
    out = pathlib.Path(out); ab = out / 'perf-ab'; mg = ab / 'merged'
    if mg.exists(): shutil.rmtree(mg)
    first = json.loads((out / 'perf.json').read_text())
    rounds = sorted({int(p.name.split('-')[1]) for p in ab.glob('prev-[0-9]*')})
    groups = sorted({int(p.name.split('-g')[1]) for p in ab.glob('prev-g[0-9]*')})
    # Candidate: the first measurement plus every A/B round (median); previous release: its A/B rounds only.
    c_scen = scen_runs([out / 'perf'] + [ab / f'cand-{r}' for r in rounds])
    p_scen = scen_runs([ab / f'prev-{r}' for r in rounds])
    c_logs = [ab / f'cand-g{r}' / 'st-log.txt' for r in groups]
    first_g = [out / 'perf' / d / 'st-log.txt' for d in ('gestures', 'gestures-2', 'gestures-3')]
    c_gest_runs = gest_runs(c_logs + first_g[:1]) if groups else {}
    p_gest = gest_runs([ab / f'prev-g{r}' / 'st-log.txt' for r in groups])
    re_scen = set(p_scen)
    # perf.py input: scenarios result.json (the study-number comparison is left out: the A/B governs) …
    cand_scen = {s: v for s, v in first.get('scenarios', {}).items()}
    cand_scen.update({s: v for s, v in median(c_scen).items() if s in re_scen})
    (mg / 'perf' / 'scenarios').mkdir(parents=True)
    (mg / 'perf' / 'scenarios' / 'result.json').write_text(json.dumps(dict(
        version=first.get('version'), baseline=f'{prev_version} (A/B)', scenarios=cand_scen, fails=[]), indent=1))
    # … and up to three gesture logs (A/B candidate runs + the first run, or the first runs unchanged).
    logs = (c_logs + first_g[:1]) if groups else first_g
    for i, src in enumerate([p for p in logs if p.exists()][:3]):
        dst = mg / 'perf' / ('gestures' if i == 0 else f'gestures-{i + 1}'); dst.mkdir(parents=True)
        shutil.copy(src, dst / 'st-log.txt')
    # Baseline: the stored one, with every re-measured scenario / gesture replaced by the previous release's A/B median.
    bp = (first.get('baseline') or {}).get('path')
    base = json.loads(pathlib.Path(bp).read_text()) if bp and pathlib.Path(bp).exists() else {}
    scen = dict(base.get('scenarios', {})); scen.update(median(p_scen))
    # LAB-2115: only gestures the stored baseline already had are re-judged against the previous release. A gesture new
    # in this release (a step the previous app may not even run: 2.0.0 has no scrollgesture, so its "fling" scrolls
    # nothing and reads 0) has no fair A/B; it is held to its absolute budget only, as the first comparison did.
    known = set(base.get('gestures', {}))
    gest = dict(base.get('gestures', {})); gest.update({g: v for g, v in median(p_gest).items() if g in known})
    noise = dict(scenarios=spread(p_scen, {s: v for s, v in c_scen.items() if s in re_scen}),
                 gestures=spread(p_gest, c_gest_runs))
    ab_base = dict(version=f'{prev_version} (A/B, same run)', date=first.get('date'), quick=first.get('quick'),
                   screen_locked=first.get('screen_locked'), scenarios=scen, gestures=gest, noise=noise,
                   ab=dict(rounds=len(rounds), gesture_rounds=len(groups), rescanned=sorted(re_scen), gestures=bool(groups),
                           first_fails=first.get('fails', [])))
    (ab / 'baseline.json').write_text(json.dumps(ab_base, indent=1))
    return ab / 'baseline.json'


def self_test():
    import tempfile
    t = pathlib.Path(tempfile.mkdtemp())
    def scen(d, idle_cpu):
        (d / 'scenarios').mkdir(parents=True, exist_ok=True)
        (d / 'scenarios' / 'result.json').write_text(json.dumps({'scenarios': {'idle': {'app_cpu': idle_cpu, 'footprint_mb': 80}}}))
    def gest(d, hitch):
        d.mkdir(parents=True, exist_ok=True); (d / 'st-log.txt').write_text(f'1.0 PROBE resize-grow hitch_ms_per_s={hitch} longest_ms=40\n2.0 quit\n')
    stored = t / 'baseline-1.0.json'
    stored.write_text(json.dumps({'version': '1.0', 'scenarios': {'idle': {'app_cpu': 1.0, 'footprint_mb': 80}, 'places': {'app_cpu': 3}},
                                  'gestures': {'resize-grow': {'hitch_ms_per_s': 20, 'longest_ms': 40}}}))
    # A busy Mac: the first candidate run looks 3x worse than the stored baseline.
    scen(t / 'perf', 3.0); gest(t / 'perf' / 'gestures', 60)
    (t / 'perf.json').write_text(json.dumps({'version': '1.1', 'quick': False, 'screen_locked': False, 'scenarios': {'idle': {'app_cpu': 3.0, 'footprint_mb': 80}},
        'baseline': {'version': '1.0', 'path': str(stored)},
        'fails': ['scenario idle app_cpu 3.0 vs 1.0 (+25 % and +1.0)', 'gesture resize-grow hitch_ms_per_s 60 vs 20 (+25 % and +10)',
                  'perf-check: places app_cpu 9 > baseline 3 +15 %']}))
    p = plan(t)
    assert p == dict(scen=['idle', 'places'], gest=True, rescue=True, other=[], text=[]), p
    # Interleaved: the previous release is just as slow on this Mac right now.
    for r, (pc, cc, pg, cg) in enumerate([(2.9, 3.1, 58, 61), (3.2, 3.0, 64, 59)], 1):
        scen(t / 'perf-ab' / f'prev-{r}', pc); scen(t / 'perf-ab' / f'cand-{r}', cc)
        gest(t / 'perf-ab' / f'prev-g{r}', pg); gest(t / 'perf-ab' / f'cand-g{r}', cg)
    b = json.loads(merge(t, '1.0').read_text())
    assert b['scenarios']['idle']['app_cpu'] == 3.05, b['scenarios']['idle']
    assert b['scenarios']['places'] == {'app_cpu': 3}, 'a scenario with no A/B run keeps its stored numbers'
    assert b['gestures']['resize-grow']['hitch_ms_per_s'] == 61.0
    assert b['noise']['scenarios']['idle']['app_cpu'] == 0.3 and b['noise']['gestures']['resize-grow']['hitch_ms_per_s'] == 6.0
    r = json.loads((t / 'perf-ab' / 'merged' / 'perf' / 'scenarios' / 'result.json').read_text())
    assert r['scenarios']['idle']['app_cpu'] == 3.0 and r['fails'] == []
    assert sorted(p.name for p in (t / 'perf-ab' / 'merged' / 'perf').iterdir()) == ['gestures', 'gestures-2', 'gestures-3', 'scenarios']
    # The real perf.py judges the merged run: same-time numbers pass …
    import subprocess
    here = pathlib.Path(__file__).resolve().parent
    def judge():
        return subprocess.run([sys.executable, str(here / 'perf.py'), str(t / 'perf-ab' / 'merged'), '1.1', str(here / 'limits.json'),
                               str(t / 'perf-ab' / 'baseline.json'), str(t / 'bl'), '0', '0'], capture_output=True, text=True)
    j = judge()
    assert j.returncode == 0 and 'not failing' not in (t / 'perf-ab' / 'merged' / 'perf.json').read_text(), j.stdout + j.stderr
    # … while a real regression (the previous release stays fast in the same rounds) still fails.
    for r in (1, 2):
        scen(t / 'perf-ab' / f'prev-{r}', 1.0); gest(t / 'perf-ab' / f'prev-g{r}', 20)
    merge(t, '1.0')
    j = judge()
    assert j.returncode == 1 and 'idle app_cpu' in j.stdout and 'resize-grow hitch_ms_per_s' in j.stdout, j.stdout
    # LAB-2834: failed text checks never stop the A/B; they are listed apart and still fail the verdict line.
    (t / 'perf.json').write_text(json.dumps({'fails': ["gesture text check: text 'OR4242MK' count = 1 (got 0, from surface)",
                                                       'scenario idle app_cpu 3 vs 1 (+25 % and +1.0)']}))
    p = plan(t)
    assert p['rescue'] is True and p['scen'] == ['idle'] and len(p['text']) == 1 and p['other'] == [], p
    (t / 'v.json').write_text(json.dumps({'fails': ["gesture text check: text 'OR4242MK' count = 1 (got 0, from roofd)"]}))
    v = verdict(t / 'v.json')
    assert v.startswith('measures PASS') and 'text checks FAIL (1' in v, v
    (t / 'v.json').write_text(json.dumps({'fails': []}))
    assert verdict(t / 'v.json').endswith('text checks pass')
    # Text checks alone (no regression) leave nothing for A/B to re-measure.
    (t / 'perf.json').write_text(json.dumps({'fails': ["gesture text check: text 'OR4242MK' count = 1 (got 0, from surface)"]}))
    assert plan(t)['rescue'] is False
    # A failure A/B cannot settle (a run that did not finish) is never rescued.
    (t / 'perf.json').write_text(json.dumps({'fails': ['gesture run gestures-2 did not finish', 'scenario idle app_cpu 3 vs 1 (+25 % and +1.0)']}))
    assert plan(t)['rescue'] is False
    # LAB-2834 · perf.py's default baseline is the previous version's numbers: its stored baseline, else its newest full
    # gate run in the same screen state; never an older stored baseline when a newer version has a gate run.
    sp = t / 'sp'; bd = sp / 'perf'; bd.mkdir(parents=True)
    (bd / 'baseline-2.0.4.json').write_text(json.dumps({'version': '2.0.4', 'scenarios': {'idle': {'app_cpu': 1.0}}, 'gestures': {}}))
    def gate_run(name, v, lockd, cpu, quick=False):
        d = sp / 'test-runs' / name; d.mkdir(parents=True)
        (d / 'perf.json').write_text(json.dumps({'version': v, 'quick': quick, 'screen_locked': lockd,
                                                 'scenarios': {'idle': {'app_cpu': cpu}}, 'gestures': {'resize-grow': {'hitch_ms_per_s': 20}}}))
    gate_run('2.0.16-gate-20261204-033855', '2.0.16', True, 2.0)
    gate_run('2.1.0-gate-20261206-054149', '2.1.0', True, 2.1)
    gate_run('2.1.0-gate3-20261206-135333', '2.1.0', False, 2.2)
    gate_run('2.1.0-gate4-20261206-235959', '2.1.0', False, 9.9, quick=True)   # a --quick run is never a baseline
    gate_run('2.1.1-gate-20261207-010101', '2.1.1', False, 9.9)                # nor the version under test
    run = t / 'run'; scen(run / 'perf', 2.2); gest(run / 'perf' / 'gestures', 20)
    def base_for(version, lockd):
        subprocess.run([sys.executable, str(here / 'perf.py'), str(run), version, str(here / 'limits.json'), '', str(bd), '0', lockd],
                       capture_output=True, text=True)
        return json.loads((run / 'perf.json').read_text())
    j = base_for('2.1.1', '0')
    assert j['baseline']['path'].endswith('2.1.0-gate3-20261206-135333/perf.json') and j['baseline']['version'] == '2.1.0', j['baseline']
    assert any("2.1.0's gate run" in n for n in j['notes']), j['notes']
    assert base_for('2.1.1', '1')['baseline']['path'].endswith('2.1.0-gate-20261206-054149/perf.json'), 'same screen state preferred'
    assert base_for('2.1.0', '1')['baseline']['path'].endswith('2.0.16-gate-20261204-033855/perf.json')
    (bd / 'baseline-2.1.0.json').write_text(json.dumps({'version': '2.1.0', 'scenarios': {'idle': {'app_cpu': 2.2}}, 'gestures': {}}))
    assert base_for('2.1.1', '0')['baseline']['path'].endswith('baseline-2.1.0.json'), "a stored baseline wins for its version"
    assert base_for('2.0.5', '0')['baseline']['path'].endswith('baseline-2.0.4.json')
    assert j['text_fails'] == []
    shutil.rmtree(t)
    print('ab.py self-test: ok')


if __name__ == '__main__':
    a = sys.argv[1:]
    if a[:1] == ['--self-test']: self_test()
    elif a[:1] == ['plan'] and len(a) == 2:
        p = plan(a[1]); print(f"SCEN={','.join(p['scen'])} GEST={int(p['gest'])} RESCUE={int(p['rescue'])} TEXT={len(p['text'])}")
    elif a[:1] == ['merge'] and len(a) == 3: print(merge(a[1], a[2]))
    elif a[:1] == ['verdict'] and len(a) == 2: print(verdict(a[1]))
    else: sys.exit(__doc__)
