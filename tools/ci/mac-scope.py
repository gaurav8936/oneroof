#!/usr/bin/env python3
"""LAB-2832 · Mac CI once per tree: decide whether this test-mac run can skip its suite.

Runs as the first step (`scope`) of .woodpecker/test-mac.yaml. When the suite is not needed it writes `.ci-mac-skip`
(the reason) in the workspace; every later step starts with
    if [ -f .ci-mac-skip ]; then echo "skipped: $(cat .ci-mac-skip)"; exit 0; fi
so the pipeline still REPORTS success (the ruleset requires ci/woodpecker/pr/test-mac on PRs to main/develop; a
workflow filtered out with `when: path` reports no status at all, and a missing required check blocks the merge).

Skip when
  1. every changed file (CI_PIPELINE_FILES) is site/**, docs/** or a top-level *.md: nothing the Mac suite tests; or
  2. this tree already passed test-mac in another pipeline on the same commit (push and pull_request pipelines of a
     lift branch, or develop's push and the develop → main PR), or on a parent with the same tree (a --merge into
     develop whose tree equals the tested lift head). A run of that kind that is RUNNING on the Mac in an EARLIER
     pipeline (lower number, so two runs never wait on each other; a queued one is not waited for, it may need this
     run's agent slot) is waited for, up to MAC_SCOPE_WAIT seconds (default 5400).
Never skips a manual run. Any doubt (no file list, API unreachable, the other run failed) = run the suite as before.
Read-only public Woodpecker API, no token. `--self-test` checks the rules on fake inputs (no network).
"""
import json
import os
import re
import subprocess
import sys
import time
import urllib.request

API = os.environ.get('ONEROOF_WP_API', 'https://ci.zibajoon.com/api/repos/6')
MARK = '.ci-mac-skip'
DONE_BAD = {'failure', 'error', 'killed', 'declined', 'blocked'}


def docs_only(files):
    """True when every changed file is outside what the Mac suite tests."""
    if not files:
        return False
    ok = re.compile(r'^(site/|docs/)|^[^/]+\.md$')
    return all(ok.search(f) for f in files)


def get(path):
    # curl, not urllib: the Mac CI agent's python.org Python has no CA bundle (CERTIFICATE_VERIFY_FAILED, 2.1.1
    # develop push 1568 ran the whole suite again for a tested tree). urllib stays the fallback.
    try:
        out = subprocess.run(['curl', '-fsS', '--max-time', '20', f'{API}/{path}'], capture_output=True, text=True, check=True)
        return json.loads(out.stdout)
    except (OSError, subprocess.CalledProcessError, ValueError):
        with urllib.request.urlopen(f'{API}/{path}', timeout=20) as r:
            return json.load(r)


def mac_state(number):
    """test-mac workflow state of pipeline <number> ('' when it has none)."""
    p = get(f'pipelines/{number}')
    return next((w.get('state', '') for w in p.get('workflows') or [] if w.get('name') == 'test-mac'), '')


def local_tested_tree_pass(tree, tested_dirs=None):
    """LAB-3115 / LAB-3119: check if Lane 2 already recorded a PASS for this exact tree on this Mac."""
    if not tree:
        return ''
    if tested_dirs is None:
        homes = {os.path.expanduser('~')}
        try:
            real_home = subprocess.check_output(
                ['dscl', '.', '-read', f'/Users/{os.environ.get("USER", "")}', 'NFSHomeDirectory'],
                text=True, stderr=subprocess.DEVNULL
            ).split()[-1]
            homes.add(real_home)
        except (OSError, subprocess.CalledProcessError, IndexError):
            pass
        import glob
        tested_dirs = []
        env_dir = os.environ.get('ONEROOF_TESTED_TREES_DIR', '').strip()
        if env_dir:
            tested_dirs.append(env_dir)
        env_data = os.environ.get('ONEROOF_DATA', '').strip()
        if env_data:
            tested_dirs.append(os.path.join(env_data, 'tested-trees'))
        for h in sorted(homes):
            tested_dirs.append(os.path.join(h, 'Projects', 'oneroof', 'oneroof-data', 'tested-trees'))
            tested_dirs.extend(sorted(glob.glob(os.path.join(h, 'Projects', '*', '*-data', 'oneroof', 'tested-trees'))))
    for d in tested_dirs:
        p = os.path.join(d, f'{tree}.json')
        if os.path.isfile(p):
            try:
                j = json.load(open(p))
                if j.get('status') == 'PASS' and j.get('tree') == tree:
                    return f"tree {tree[:12]} already passed Lane 2 ({j.get('version', '?')} on {j.get('finished_at', '?')})"
            except (OSError, ValueError):
                pass
    return ''


def current_tree(sha):
    try:
        return subprocess.check_output(['git', 'rev-parse', f'{sha}^{{tree}}'], text=True, stderr=subprocess.DEVNULL).strip()
    except (subprocess.CalledProcessError, FileNotFoundError):
        return ''


def same_tree_commits(sha):
    """This commit plus any parent or recent local commit with the identical tree (handles shallow/merge clones)."""
    out = [sha]
    try:
        tree = subprocess.check_output(['git', 'rev-parse', f'{sha}^{{tree}}'], text=True, stderr=subprocess.DEVNULL).strip()
        parents = subprocess.check_output(['git', 'rev-list', '--parents', '-n1', sha], text=True,
                                          stderr=subprocess.DEVNULL).split()[1:]
        for p in parents:
            t = subprocess.check_output(['git', 'rev-parse', f'{p}^{{tree}}'], text=True, stderr=subprocess.DEVNULL).strip()
            if t == tree:
                out.append(p)
        # LAB-3115: also inspect recent commits reachable from refs (covers develop/main merge commits).
        for line in subprocess.check_output(['git', 'log', '--all', '-n', '30', '--format=%H %T'],
                                            text=True, stderr=subprocess.DEVNULL).splitlines():
            parts = line.split()
            if len(parts) == 2 and parts[1] == tree and parts[0] not in out:
                out.append(parts[0])
    except (subprocess.CalledProcessError, FileNotFoundError):
        pass
    return out


def decide(env, pipelines=None, state=None, sleep=time.sleep, wait_s=None, tested_dirs=None):
    """Return the skip reason, or '' to run the suite. pipelines/state are injectable for --self-test."""
    event = env.get('CI_PIPELINE_EVENT', '')
    if event not in ('push', 'pull_request'):
        return ''
    try:
        files = json.loads(env.get('CI_PIPELINE_FILES') or '[]')
    except ValueError:
        files = []
    if docs_only(files):
        return f'only site/, docs/ or top-level Markdown changed ({len(files)} files)'
    sha, me = env.get('CI_COMMIT_SHA', ''), int(env.get('CI_PIPELINE_NUMBER') or 0)
    if not sha:
        return ''
    tree = env.get('_TREE', '') or current_tree(sha)
    lane2_skip = local_tested_tree_pass(tree, tested_dirs=tested_dirs)
    if lane2_skip:
        return lane2_skip
    shas = set(env.get('_SAME_TREE', '').split()) or set(same_tree_commits(sha))
    pipelines = pipelines or (lambda: get('pipelines?perPage=50'))
    state = state or mac_state
    wait_s = int(env.get('MAC_SCOPE_WAIT', '5400')) if wait_s is None else wait_s
    t0 = time.time()
    while True:
        try:
            others = [p for p in pipelines() if p.get('commit') in shas and p.get('number') != me
                      and p.get('event') in ('push', 'pull_request')]
            waiting = None
            for p in sorted(others, key=lambda p: p['number']):
                s = state(p['number'])
                if s == 'success':
                    return f"tree already passed test-mac in pipeline #{p['number']} ({p['event']} {p.get('branch', '')} {p['commit'][:10]})"
                if s == 'running' and p['number'] < me and waiting is None:   # queued ('pending') may need OUR agent slot
                    waiting = p
        except Exception as e:  # noqa: BLE001 — any API trouble = run the suite
            print(f'scope: Woodpecker API unreachable ({e}); running the suite')
            return ''
        if not waiting or time.time() - t0 > wait_s:
            return ''
        print(f"scope: pipeline #{waiting['number']} is testing this tree on the Mac; waiting for it (not running a second copy)")
        sleep(30)


def self_test():
    env = dict(CI_PIPELINE_EVENT='pull_request', CI_COMMIT_SHA='abc', CI_PIPELINE_NUMBER='10', _SAME_TREE='abc')
    none = lambda: []  # noqa: E731
    assert decide(dict(env, CI_PIPELINE_FILES='["site/index.html","docs/x/y.md","README.md"]'), none) != ''
    assert decide(dict(env, CI_PIPELINE_FILES='["site/index.html","app/Sources/A.swift"]'), none) == ''
    assert decide(dict(env, CI_PIPELINE_FILES='["references/acme-2015/x.md"]'), none) == ''   # trials input: run
    assert decide(dict(env, CI_PIPELINE_FILES='[]'), none) == ''
    assert decide(dict(env, CI_PIPELINE_EVENT='manual', CI_PIPELINE_FILES='["site/a"]'), none) == ''
    code = dict(env, CI_PIPELINE_FILES='["app/Sources/A.swift"]')
    pl = lambda: [dict(number=9, event='push', branch='lift/x', commit='abc')]  # noqa: E731
    assert 'pipeline #9' in decide(code, pl, lambda n: 'success')
    assert decide(code, pl, lambda n: 'failure') == ''
    assert decide(code, pl, lambda n: 'pending', sleep=lambda s: 1 / 0) == ''                     # queued: never wait
    seq = iter(['running', 'running', 'success'])
    assert 'pipeline #9' in decide(code, pl, lambda n: next(seq), sleep=lambda s: None)
    assert decide(code, pl, lambda n: 'running', sleep=lambda s: None, wait_s=-1) == ''           # waited too long: run
    later = lambda: [dict(number=11, event='push', branch='lift/x', commit='abc')]  # noqa: E731
    assert decide(code, later, lambda n: 'running', sleep=lambda s: 1 / 0) == ''                  # never waits on a later run
    assert 'pipeline #11' in decide(code, later, lambda n: 'success')                             # a later PASS counts
    other = lambda: [dict(number=9, event='push', branch='x', commit='zzz')]  # noqa: E731
    assert decide(code, other, lambda n: 'success') == ''
    merged = dict(code, _SAME_TREE='abc def')
    assert 'pipeline #9' in decide(merged, lambda: [dict(number=9, event='push', branch='lift/x', commit='def')], lambda n: 'success')
    def boom():
        raise OSError('down')
    assert decide(code, boom, tested_dirs=[]) == ''
    # LAB-3115 / LAB-3119: local Lane 2 tested-trees PASS skips CI
    import tempfile
    with tempfile.TemporaryDirectory() as td:
        tsha = '1234567890abcdef1234567890abcdef12345678'
        json.dump(dict(status='PASS', tree=tsha, version='2.2.4-dev.1', finished_at='2026-12-12T10:00:00Z'),
                  open(os.path.join(td, f'{tsha}.json'), 'w'))
        assert 'Lane 2' in decide(dict(code, _TREE=tsha), none, tested_dirs=[td])
        json.dump(dict(status='FAIL', tree=tsha, version='2.2.4-dev.1', finished_at='2026-12-12T10:00:00Z'),
                  open(os.path.join(td, f'{tsha}.json'), 'w'))
        assert decide(dict(code, _TREE=tsha), none, tested_dirs=[td]) == ''
    print('mac-scope self-test: 18 checks passed')


if __name__ == '__main__':
    if sys.argv[1:] == ['--self-test']:
        self_test()
        sys.exit(0)
    try:
        os.remove(MARK)
    except FileNotFoundError:
        pass
    why = decide(dict(os.environ))
    if why:
        open(MARK, 'w').write(why + '\n')
        print(f'scope: SKIP the Mac suite: {why}')
    else:
        print('scope: running the Mac suite')
