"""Builds releases.csv from GitHub PR/release times, Apple notary submit times and the release-fast timing.tsv logs.
Inputs were pulled 2026-12-11 (see README § Sources). Times are local (PST)."""
import json, csv, datetime as d, statistics as st, sys
tz = d.timezone(d.timedelta(hours=-8))
A = json.load(open(sys.argv[1]))
def t(s): return d.datetime.fromisoformat(s).astimezone(tz) if s else None
def L(s): return d.datetime.fromisoformat(s).replace(tzinfo=tz)
# start = first release action: earliest of first lift PR and first `start` in scratchpad/release-<v>/timing.tsv (or chain log)
start_over = {'2.1.7': '2026-12-09T18:12:10', '2.2.0': '2026-12-10T21:06:10', '2.2.1': '2026-12-11T06:21:56'}
# installed = `released` stage in timing.tsv (install runs inside it); Linear where the install failed/was logged
inst = {'2.1.2': ('2026-12-07T19:05:00', 'Linear LAB-ONEROOF-v2.1.2 "installed 19:05"'),
        '2.1.7': ('2026-12-09T22:19:00', 'Linear LAB-ONEROOF-v2.1.7 (auto-install failed 20:58: frozen app)'),
        '2.1.8': ('2026-12-10T07:56:40', 'release-2.1.8/timing.tsv released'),
        '2.1.9': ('2026-12-10T17:01:02', 'release-2.1.9/timing.tsv released'),
        '2.2.0': ('2026-12-11T03:26:12', 'release-2.2.0/timing.tsv released'),
        '2.2.1': ('2026-12-11T07:34:53', 'release-2.2.1/timing.tsv released'),
        '2.2.2': ('2026-12-11T13:25:33', 'release-2.2.2/timing.tsv released')}
meta = {  # runs of the release script (start lines), gate runs, perf gate result, owner step, note
 '2.1.7': (4, 2, 'FAIL→override', 'override script', '2.1.6 folded in; install failed (app frozen)'),
 '2.1.8': (2, 2, 'FAIL x2→minor override', 'parked overnight', 'CI killed rc 143; resumed next morning'),
 '2.1.9': (5, 3, 'FAIL x3→override', 'override', 'CI fail on run b; 5 script runs'),
 '2.2.0': (12, 3, 'FAIL x3→override', 'override + parity override', '5 fix-up lifts, cherry-pick conflicts, TLS timeout'),
 '2.2.1': (4, 1, 'killed→override', 'override + Pages admin merge', 'Mac CI failed on lift'),
 '2.2.2': (2, 0, 'preamble FAIL→override', 'override + Pages admin merge', 'preamble build 30.5 min; notarize 25 min'),
 '2.2.3': (4, 3, 'FAIL x2 + UI fail→override', 'owner admin merge (CI outage LAB-3111)', 'in progress at 22:52; notarization >26 min'),
 '2.0.10': (None, None, '', '', 'develop→main waited overnight'),
 '2.0.11': (None, None, '', '', 'develop→main waited overnight'),
 '2.0.15': (None, None, '', '', '4 h between main and notarize'),
 '2.1.0': (None, None, '', '', 'develop→main waited 8.7 h'),
 '2.1.1': (None, None, '', '', 'develop→main waited 7.3 h'),
}
rows = []
for v, o in A.items():
    s = L(start_over[v]) if v in start_over else t(o['first'])
    ll, mn, nt, pb = t(o['last_lift_created']), t(o['main']), t(o['notary']), t(o['published'])
    if v == '2.2.3':  # in progress: main merged 22:23:27 (PR #477), notary submitted 22:26:08, not yet accepted at 22:52
        mn, nt, pb = L('2026-12-11T22:23:27'), L('2026-12-11T22:26:08'), None
        ins, src = L('2026-12-11T22:52:00'), 'IN PROGRESS (lower bound, now)'
    elif v in inst: ins, src = L(inst[v][0]), inst[v][1]
    else: ins, src = pb + d.timedelta(minutes=0.7), 'GitHub publishedAt + 0.7 min (median install, fast-era logs)'
    m = lambda a, b: round((b - a).total_seconds() / 60, 1) if a and b else ''
    rm = meta.get(v, (None, None, '', '', ''))
    rows.append(dict(version=v, start=s.strftime('%Y-%m-%d %H:%M'), installed=ins.strftime('%Y-%m-%d %H:%M'),
        total_min=m(s, ins),
        s1_lift_and_relifts=m(s, ll), s2_mac_ci_to_main=m(ll, mn), s3_gate_tail_waits_build_sign=m(mn, nt),
        s4_notarize_publish=m(nt, pb) if pb else m(nt, ins), s5_install=m(pb, ins) if pb else 0,
        lift_prs=o['lift_prs'], main_pr=o['main_pr'] or ('#477' if v == '2.2.3' else ''),
        script_runs=rm[0] or '', gate_runs=rm[1] if rm[1] is not None else '', perf_gate=rm[2], owner_step=rm[3], note=rm[4],
        installed_source=src))
with open('releases.csv', 'w', newline='') as f:
    w = csv.DictWriter(f, fieldnames=list(rows[0])); w.writeheader(); w.writerows(rows)
for r in rows: print(r['version'], r['total_min'], r['s1_lift_and_relifts'], r['s2_mac_ci_to_main'], r['s3_gate_tail_waits_build_sign'], r['s4_notarize_publish'], r['s5_install'])
