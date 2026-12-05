#!/usr/bin/env python3
"""One Roof's functional test suite (LAB-ONEROOF-TESTS): every functional category, one result, one page.

  suite.py --out <dir> [--app <One Roof.app>] [--repo <checkout>] [--swift-log <file>] [--functional <functional.json>]
           [--trials <trials.json>] [--skip c7,c8]

Categories (spec: docs/projects/lab-oneroof-tests/20261204_01_functional-test-suite.md):
  C1 core logic · C2 studio logic · C3 emulator · C4 emulator scenarios and trials · C5 recipes and Factory   (swift test, by class)
  C4 also carries the Acme 2015 trials (`oneroof-trials run --json`, LAB-2553, renamed in Trials T0c): "Acme 2015 trials 13/13"
  C6 journeys (the functional suite's result) · C7 places render (self-test captures) · C8 package (bundle checks)
Writes <out>/suite.json and <out>/suite.html. Exit 0 every category passed · 1 otherwise. A category that cannot run
here is "not run" with the reason, and fails: nothing passes silently.
"""
import argparse, datetime, html, json, os, pathlib, re, subprocess, sys, time

ap = argparse.ArgumentParser()
ap.add_argument('--out', required=True)
ap.add_argument('--app')
ap.add_argument('--repo', default=str(pathlib.Path(__file__).resolve().parents[3]))
ap.add_argument('--swift-log')
ap.add_argument('--functional')
ap.add_argument('--trials', '--scenarios', dest='trials', help="oneroof-trials' --json from an earlier run (default: run it here; --scenarios is the old name)")
ap.add_argument('--skip', default='')
ap.add_argument('--package-app', help='the app C8 checks (default --app): e.g. the released, installed build')
a = ap.parse_args()
out = pathlib.Path(a.out).resolve(); out.mkdir(parents=True, exist_ok=True)
repo = pathlib.Path(a.repo); appdir = repo / 'app'
skip = set(s.strip().upper() for s in a.skip.split(',') if s.strip())
T0 = time.time()

CATS = [
    ('C1', 'Core logic', 'sessions, board, stickers, rail and layout, loops, evals, Linear, captions: the pure logic'),
    ('C2', 'Studio logic', 'capabilities and evidence, the intake contract, exams and intervals, package checks, promotion (D18), training, projects, New system'),
    ('C3', 'Emulator', 'the engine matches the labs (conformance fixtures), serves the endpoint contract, plug-in slots refuse what they must'),
    ('C4', 'Emulator scenarios and trials', 'every Acme 2015 sample request ends with the lab’s decision; crews run; every step says who decided; exams are mock and never open the gate; reset; copies; New system drafts run; the Acme 2015 trials pass all-mock against their baselines'),
    ('C5', 'Recipes and Factory', 'recipe v2 parse, validation, transitions decided by code, gates, v1 equivalence, verdicts, handoffs, fan-out, discard'),
    ('C6', 'Journeys', 'the app driven through its self-test: windows, sessions, Focus, resize, Needs you, catalog'),
    ('C7', 'Places render', 'each of the 15 places opens in the v2 window in daylight and midnight; studio places show their question on the emulator'),
    ('C8', 'Package', 'the bundle carries the reference (valid manifest, public/synthetic only, under 10 MB), the version, and passes release-check'),
]
res = {c: dict(id=c, name=n, what=w, passed=0, failed=0, skipped=0, fails=[], tests=[], note='', seconds=0) for c, n, w in CATS}


def category(cls):
    """A test class's category, by name."""
    if cls.startswith('EmulatorScenario'): return 'C4'
    if cls.startswith('Emulator') or cls.startswith('SystemProjectTests'): return 'C3'
    if re.match(r'(RecipeV2|Recipe|Factory|AgentRecipe|Handoff|FanOut)', cls): return 'C5'
    if re.match(r'(Studio|IntakeContract|Exam|Promotion|SystemProjectChecks|NewSystem|Reference|Blueprint|Capabilit|Train)', cls): return 'C2'
    return 'C1'


# ── C1–C5: swift test, filed by class ──
def unit():
    log = pathlib.Path(a.swift_log) if a.swift_log else out / 'swift-test.log'
    t = time.time()
    if not a.swift_log:
        with open(log, 'w') as f:
            subprocess.run(['swift', 'test'], cwd=appdir, stdout=f, stderr=subprocess.STDOUT)
    secs = time.time() - t
    if not log.exists() or 'Test Case' not in log.read_text(errors='replace'):
        for c in ('C1', 'C2', 'C3', 'C4', 'C5'):
            res[c]['note'] = 'not run: swift test produced no results (see swift-test.log)'; res[c]['failed'] += 1
            res[c]['fails'].append(res[c]['note'])
        return
    msgs = {}
    for line in log.read_text(errors='replace').splitlines():
        m = re.search(r"error: -\[\w+\.(\w+) (\w+)\] : (.*)", line)
        if m: msgs.setdefault((m.group(1), m.group(2)), []).append(m.group(3)[:400])
    seen = set()
    for line in log.read_text(errors='replace').splitlines():
        m = re.match(r"Test Case '-\[\w+\.(\w+) (\w+)\]' (passed|failed|skipped)", line)
        if not m: continue
        cls, test, st = m.groups()
        if (cls, test) in seen: continue
        seen.add((cls, test))
        c = res[category(cls)]
        c['tests'].append(dict(cls=cls, test=test, status=st))
        if st == 'passed': c['passed'] += 1
        elif st == 'skipped': c['skipped'] += 1
        else:
            c['failed'] += 1
            c['fails'].append(f"{cls}.{test}: " + ' / '.join(msgs.get((cls, test), ['failed'])))
    for k in ('C1', 'C2', 'C3', 'C4', 'C5'): res[k]['seconds'] = round(secs / 5)


# ── C4 (continued): the Acme 2015 trials, from oneroof-trials' JSON (LAB-2553; Trials T0c) ──
def trials():
    c = res['C4']
    p = pathlib.Path(a.trials) if a.trials else out / 'trials.json'
    if not a.trials:
        with open(out / 'trials.log', 'w') as f:
            subprocess.run(['swift', 'run', 'oneroof-trials', 'run', '--project', str(repo / 'references' / 'acme-2015'), '--mode', 'mock',
                            '--json', str(p), '--junit', str(out / 'trials-junit.xml')], cwd=appdir, stdout=f, stderr=subprocess.STDOUT)
    j = None
    try:
        j = json.loads(p.read_text())
    except Exception:
        pass
    if not j or 'scenarios' not in j:
        n = f'trials not run: oneroof-trials wrote no JSON ({p.name}; see trials.log)'
        c['note'] = (c['note'] + ' · ' if c['note'] else '') + n; c['failed'] += 1; c['fails'].append(n); return
    for s in j['scenarios']:
        st = {'pass': 'passed', 'skipped': 'skipped'}.get(s['result'], 'failed')
        c['tests'].append(dict(cls='trials', test=s['id'], status=st))
        if st == 'passed': c['passed'] += 1
        elif st == 'skipped': c['skipped'] += 1
        else: c['failed'] += 1; c['fails'].append(s['line'])
    for f, why in sorted(j.get('problems', {}).items()):
        c['failed'] += 1; c['fails'].append(f'{f}: {why}')
    extra = [f"{j.get('changed', 0)} changed"] if j.get('changed') else []
    if j.get('exit_code') == 3: extra.append('over budget')
    c['note'] = (c['note'] + ' · ' if c['note'] else '') + j['summary'] + (' (' + ', '.join(extra) + ')' if extra else '')


# ── C6: the journeys' result from the same oneroof-test run ──
def journeys():
    c = res['C6']
    p = pathlib.Path(a.functional) if a.functional else out.parent / 'functional.json'
    if not p.exists():
        c['note'] = 'not run here: the journeys run with oneroof-test --suite functional (this run had no functional.json)'
        c['failed'] += 1; c['fails'].append(c['note']); return
    j = json.loads(p.read_text())
    c['passed'], c['failed'] = j.get('passed', 0), j.get('failed', 0)
    c['fails'] = list(j.get('fails', []))
    c['note'] = f"{len(j.get('journeys', []))} journeys, {j.get('checks', 0)} checks, {j.get('seconds', '?')} s"
    if not j.get('ok') and not c['failed']: c['failed'] = 1


PLACES = ['home', 'needsYou', 'sessions', 'work', 'intake', 'factory', 'agents', 'evals', 'train', 'loops', 'trace', 'machine', 'ship', 'emulator', 'learn']
STUDIO = {'intake': 'What is this system for', 'factory': 'Which crew does each job', 'agents': 'What does the work',
          'train': 'How does the weak part get better', 'ship': 'How does the proven version reach the customer',
          'emulator': 'How does a whole agent system work'}


def one_colour(png):
    """True when the capture is a single colour (a blank window)."""
    try:
        r = subprocess.run(['sips', '-g', 'pixelWidth', str(png)], capture_output=True, text=True)
        if 'pixelWidth' not in r.stdout: return True
        small = out / 'c7' / ('tiny-' + png.name.replace('.png', '.bmp'))
        subprocess.run(['sips', '-s', 'format', 'bmp', '-z', '24', '32', str(png), '--out', str(small)], capture_output=True)
        b = small.read_bytes()[54:]
        return len(set(b[i:i + 3] for i in range(0, len(b) - 3, 3))) < 4
    except Exception:
        return True


# ── C7: every place renders in both looks ──
def places():
    c = res['C7']
    app = (pathlib.Path(a.app) if a.app else appdir / 'build' / 'One Roof.app').resolve()
    exe = app / 'Contents' / 'MacOS' / 'OneRoof'
    if not exe.exists():
        c['note'] = f'not run: no app at {app}'; c['failed'] += 1; c['fails'].append(c['note']); return
    t = time.time(); d = out / 'c7'; d.mkdir(exist_ok=True)
    shot = appdir / 'scripts' / 'selftest-shot.sh'
    for look in ('daylight', 'midnight'):
        for p in PLACES:
            name = f'{p}-{look}'
            env = dict(os.environ, OUT_DIR=str(d), SHOT_TIMEOUT='120', ONEROOF_SHOT_APP=str(app))
            subprocess.run(['bash', str(shot), name, 'ONEROOF_SELFTEST_UI2=1', f'ONEROOF_SELFTEST_PLACE={p}', f'ONEROOF_SELFTEST_LOOK={look}'],
                           cwd=appdir, env=env, capture_output=True)
            png = d / f'{name}.png'
            problems = []
            if not png.exists(): problems.append('no capture')
            elif one_colour(png): problems.append('blank capture')
            txt = d / f'{name}.page.txt'
            if p in STUDIO and look == 'daylight':
                body = txt.read_text(errors='replace') if txt.exists() else ''
                if STUDIO[p] not in body: problems.append('stage question not on the page' + ('' if txt.exists() else ' (no page text)'))
            c['tests'].append(dict(cls='places', test=name, status='failed' if problems else 'passed', shot=f'c7/{name}.png'))
            if problems: c['failed'] += 1; c['fails'].append(f'{name}: ' + ', '.join(problems))
            else: c['passed'] += 1
            for junk in d.glob(f'store-{name}'):
                subprocess.run(['rm', '-rf', str(junk)])
    c['seconds'] = round(time.time() - t)


# ── C8: the package ──
def package():
    c = res['C8']
    app = (pathlib.Path(a.package_app or a.app) if (a.package_app or a.app) else appdir / 'build' / 'One Roof.app').resolve()
    c['note'] = f'checked {app}' 
    t = time.time()

    def check(name, ok, detail=''):
        c['tests'].append(dict(cls='package', test=name, status='passed' if ok else 'failed', detail=detail))
        if ok: c['passed'] += 1
        else: c['failed'] += 1; c['fails'].append(f'{name}: {detail}')

    if not app.exists():
        check('bundle exists', False, f'no app at {app}'); return
    ref = app / 'Contents' / 'Resources' / 'references' / 'acme-2015'
    check('reference bundled', ref.exists(), str(ref))
    man = ref / 'data' / 'MANIFEST.yaml'
    if man.exists():
        m = json.loads(man.read_text())
        classes = {f.get('class') for f in m.get('files', [])}
        check('reference data is public or synthetic only', classes <= {'public', 'synthetic'}, ', '.join(sorted(map(str, classes))))
        size = sum(p.stat().st_size for p in ref.rglob('*') if p.is_file())
        check('reference under 10 MB', size < 10 * 1024 * 1024, f'{size / 1e6:.1f} MB')
        import hashlib
        bad = [f['path'] for f in m.get('files', []) if (ref / f['path']).exists() and hashlib.sha256((ref / f['path']).read_bytes()).hexdigest() != f.get('sha256')]
        check('every manifest hash matches', not bad, ', '.join(bad[:5]))
    else:
        check('reference manifest', False, 'no data/MANIFEST.yaml')
    plist = app / 'Contents' / 'Info.plist'
    v = subprocess.run(['plutil', '-extract', 'CFBundleShortVersionString', 'raw', str(plist)], capture_output=True, text=True).stdout.strip()
    src = subprocess.run(['plutil', '-extract', 'CFBundleShortVersionString', 'raw', str(appdir / 'Resources' / 'Info.plist')], capture_output=True, text=True).stdout.strip()
    check('bundle version matches the source', v == src and v != '', f'bundle {v}, source {src}')
    rc = subprocess.run(['bash', str(repo / 'tools' / 'release-check.sh'), '--app', str(app)], cwd=repo, capture_output=True, text=True)
    (out / 'release-check-app.txt').write_text(rc.stdout + rc.stderr)
    lines = [l for l in (rc.stdout + rc.stderr).splitlines() if l.strip() and not l.startswith('ok')]
    check('the app: no build-machine paths or workspace names in the executables', rc.returncode == 0, ' | '.join(lines)[:500] or 'see release-check-app.txt')
    rc = subprocess.run(['bash', str(repo / 'tools' / 'release-check.sh')], cwd=repo, capture_output=True, text=True)
    (out / 'release-check-tree.txt').write_text(rc.stdout + rc.stderr)
    lines = [l for l in rc.stdout.splitlines() if l.startswith('FAIL') or ':' in l and not l.startswith(('ok', 'skip', 'release-check'))]
    check('the tracked tree: nothing private, no tracker data, no secrets (release-check)', rc.returncode == 0, ' | '.join(lines)[:500] or 'see release-check-tree.txt')
    c['seconds'] = round(time.time() - t)


for code, fn in (('C1', unit), ('C6', journeys), ('C7', places), ('C8', package)):
    if code in skip or (code == 'C1' and {'C1', 'C2', 'C3', 'C4', 'C5'} <= skip):
        for k in (['C1', 'C2', 'C3', 'C4', 'C5'] if code == 'C1' else [code]):
            res[k]['note'] = 'skipped on request (--skip)'
        continue
    fn()
if 'C4' not in skip:
    trials()
cats = [res[c] for c, _, _ in CATS]
for c in cats:
    c['ok'] = c['failed'] == 0 and (c['passed'] > 0 or 'skipped on request' in c['note'])
ok = all(c['ok'] for c in cats)
version = subprocess.run(['plutil', '-extract', 'CFBundleShortVersionString', 'raw', str(appdir / 'Resources' / 'Info.plist')],
                         capture_output=True, text=True).stdout.strip()
commit = subprocess.run(['git', '-C', str(repo), 'rev-parse', '--short', 'HEAD'], capture_output=True, text=True).stdout.strip()
summary = dict(suite='suite', ok=ok, version=version, commit=commit, started=datetime.datetime.fromtimestamp(T0).isoformat(timespec='seconds'),
               seconds=round(time.time() - T0), passed=sum(c['passed'] for c in cats), failed=sum(c['failed'] for c in cats),
               skipped=sum(c['skipped'] for c in cats), categories=cats,
               fails=[f"{c['id']} {c['name']}: {f}" for c in cats for f in c['fails']])
(out / 'suite.json').write_text(json.dumps(summary, indent=1))

# ── the page ──
E = html.escape
rows = ''.join(
    f"<tr><td><b>{E(c['id'])}</b></td><td>{E(c['name'])}<div class=m>{E(c['what'])}</div></td>"
    f"<td class={'ok' if c['ok'] else 'bad'}>{'PASS' if c['ok'] else 'FAIL'}</td><td class=n>{c['passed']}</td><td class=n>{c['failed']}</td>"
    f"<td class=n>{c['skipped']}</td><td class=m>{E(c['note'])}</td></tr>" for c in cats)
fails = ''.join(f"<li><b>{E(c['id'])}</b> {E(f)}</li>" for c in cats for f in c['fails'][:40]) or '<li>None.</li>'
shots = ''.join(f"<figure><img loading=lazy src='{E(t['shot'])}'><figcaption class={'ok' if t['status'] == 'passed' else 'bad'}>{E(t['test'])}</figcaption></figure>"
                for t in res['C7']['tests'] if t.get('shot'))
detail = ''.join(
    f"<details><summary>{E(c['id'])} · {E(c['name'])} · {c['passed']} passed, {c['failed']} failed</summary><table>"
    + ''.join(f"<tr><td>{E(t['cls'])}</td><td>{E(t['test'])}</td><td class={'ok' if t['status'] == 'passed' else ('bad' if t['status'] == 'failed' else 'm')}>{E(t['status'])}</td></tr>" for t in c['tests'])
    + '</table></details>' for c in cats if c['tests'])
page = f"""<title>One Roof Test Suite</title><style>
:root{{--bg:#fff;--fg:#1b1c20;--m:#6b6e76;--line:#e4e5e8;--ok:#1f7a4d;--okf:#e3f4ea;--bad:#b42318;--badf:#fde8e6;--card:#f6f7f9}}
@media (prefers-color-scheme:dark){{:root:not([data-theme=light]){{--bg:#16171a;--fg:#eceef2;--m:#9a9ea8;--line:#2c2e33;--ok:#5fd394;--okf:#173326;--bad:#ff8a80;--badf:#3a1b19;--card:#1f2125}}}}
:root[data-theme=dark]{{--bg:#16171a;--fg:#eceef2;--m:#9a9ea8;--line:#2c2e33;--ok:#5fd394;--okf:#173326;--bad:#ff8a80;--badf:#3a1b19;--card:#1f2125}}
body{{background:var(--bg);color:var(--fg);font:14px/1.45 -apple-system,system-ui,sans-serif;margin:0;padding-block:24px;padding-inline:16px}}
main *{{min-width:0}} code{{overflow-wrap:anywhere}}
main{{max-width:1100px;margin:auto}} h1{{font-size:28px;margin:.2em 0}} .m{{color:var(--m);font-size:12.5px}}
.v{{display:inline-block;padding:4px 12px;border-radius:999px;font-weight:700}} .v.ok{{background:var(--okf);color:var(--ok)}} .v.bad{{background:var(--badf);color:var(--bad)}}
table{{border-collapse:collapse;width:100%;margin:12px 0}} td,th{{border-bottom:1px solid var(--line);padding:8px 6px;text-align:left;vertical-align:top}}
td.ok{{color:var(--ok);font-weight:700}} td.bad{{color:var(--bad);font-weight:700}} td.n{{text-align:right;font-variant-numeric:tabular-nums}}
.wrap{{overflow-x:auto}} .card{{background:var(--card);border-radius:12px;padding:12px 16px;margin:14px 0}}
.grid{{display:grid;grid-template-columns:repeat(auto-fill,minmax(220px,1fr));gap:10px}} figure{{margin:0}} img{{width:100%;border-radius:8px;border:1px solid var(--line)}}
figcaption{{font-size:12px}} figcaption.ok{{color:var(--ok)}} figcaption.bad{{color:var(--bad)}} details{{margin:8px 0}} summary{{cursor:pointer;font-weight:600}}
</style><main>
<div class=m>One Roof {E(version)} · commit {E(commit)} · {E(summary['started'])} · {summary['seconds']} s</div>
<h1>One Roof test suite</h1>
<p><span class="v {'ok' if ok else 'bad'}">{'PASS' if ok else 'FAIL'}</span> &nbsp; {summary['passed']} passed · {summary['failed']} failed · {summary['skipped']} skipped, across eight functional categories (performance is measured separately, in the release gate).</p>
<div class=wrap><table><tr><th></th><th>Category</th><th>Result</th><th>Passed</th><th>Failed</th><th>Skipped</th><th>Note</th></tr>{rows}</table></div>
<div class=card><b>Failures</b><ul>{fails}</ul></div>
<h2>Places, as captured</h2><div class=grid>{shots or '<p class=m>Not captured in this run.</p>'}</div>
<h2>Every test</h2>{detail}
<p class=m>Run it again: <code>app/scripts/test/suite.py --out &lt;dir&gt; --app &lt;One Roof.app&gt;</code>, or <code>app/scripts/oneroof-test --suite functional,suite</code>. Spec: docs/projects/lab-oneroof-tests/20261204_01_functional-test-suite.md</p>
</main>"""
(out / 'suite.html').write_text(page)
print(f"suite: {'PASS' if ok else 'FAIL'} · {summary['passed']} passed, {summary['failed']} failed · " +
      ' · '.join(f"{c['id']} {'ok' if c['ok'] else 'FAIL'}" for c in cats) + f" → {out / 'suite.html'}")
sys.exit(0 if ok else 1)
