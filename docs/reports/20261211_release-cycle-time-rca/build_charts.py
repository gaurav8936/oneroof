"""Charts for the release cycle-time RCA. Run: uv run --with matplotlib python3 build_charts.py"""
import csv, statistics as st
import matplotlib; matplotlib.use('Agg')
import matplotlib.pyplot as plt
R = list(csv.DictReader(open('releases.csv')))
SEG = [('s1_lift_and_relifts', 'Lift + re-lifts', '#2a78d6'),
       ('s2_mac_ci_to_main', 'Mac CI wait → main', '#eb6834'),
       ('s3_gate_tail_waits_build_sign', 'Gate tail, overrides, waits, build+sign', '#1baf7a'),
       ('s4_notarize_publish', 'Notarize + publish', '#eda100'),
       ('s5_install', 'Install', '#e87ba4')]
INK, MUTED, GRID, BG = '#0b0b0b', '#52514e', '#e4e3df', '#fcfcfb'
plt.rcParams.update({'font.size': 10, 'axes.edgecolor': GRID, 'axes.labelcolor': MUTED, 'xtick.color': MUTED,
                     'ytick.color': INK, 'figure.facecolor': BG, 'axes.facecolor': BG})
f = lambda x: float(x) if x not in ('', None) else 0.0
# 1 · stacked horizontal bars (hours)
fig, ax = plt.subplots(figsize=(11, 9))
ys = range(len(R))[::-1]
for y, r in zip(ys, R):
    left = 0
    for k, lab, c in SEG:
        w = f(r[k]) / 60
        if w > 0: ax.barh(y, w, left=left, color=c, edgecolor=BG, linewidth=1.5, height=0.7)
        left += w
    tag = f"{left:.1f} h" + ('  (in progress)' if 'PROGRESS' in r['installed_source'] else '')
    ax.text(left + 0.1, y, tag, va='center', color=MUTED, fontsize=9)
ax.set_yticks(list(ys)); ax.set_yticklabels([r['version'] for r in R])
ax.set_xlabel('hours from first release action to installed on this Mac')
ax.grid(axis='x', color=GRID); ax.set_axisbelow(True)
for s in ('top', 'right'): ax.spines[s].set_visible(False)
ax.legend([plt.Rectangle((0, 0), 1, 1, color=c) for _, _, c in SEG], [l for _, l, _ in SEG], loc='lower right', frameon=False)
ax.set_title('One Roof releases, 19 Nov – 11 Dec 2026: start → installed, by stage', loc='left', color=INK, fontsize=13)
fig.tight_layout(); fig.savefig('chart-1-stages-per-release.png', dpi=140)
# 2 · total per release over time
fig, ax = plt.subplots(figsize=(11, 4.8))
xs = list(range(len(R))); tot = [f(r['total_min']) / 60 for r in R]
ax.plot(xs, tot, color='#2a78d6', linewidth=2, marker='o', markersize=8, markeredgecolor=BG, markeredgewidth=2)
med = st.median(tot[:-1])
ax.axhline(med, color=MUTED, linestyle='--', linewidth=1); ax.text(0, med + 0.25, f'median {med:.1f} h', color=MUTED, fontsize=9)
ax.axvline(9.5, color=GRID, linewidth=1)
ax.text(9.6, 14.2, 'Mac CI grows 5 → 50 min (6 Dec)', color=MUTED, fontsize=9)
for x, y, r in zip(xs, tot, R):
    if y > 7 or r['version'] in ('2.0.13', '2.2.3'): ax.annotate(f"{r['version']}\n{y:.1f} h", (x, y), textcoords='offset points', xytext=(0, 9), ha='center', fontsize=8, color=INK)
ax.set_xticks(xs); ax.set_xticklabels([r['version'] for r in R], rotation=45, ha='right')
ax.set_ylabel('hours'); ax.set_ylim(0, 15.5); ax.grid(axis='y', color=GRID); ax.set_axisbelow(True)
for s in ('top', 'right'): ax.spines[s].set_visible(False)
ax.set_title('Total time to installed, per release (2.2.3 still running: lower bound)', loc='left', color=INK, fontsize=13)
fig.tight_layout(); fig.savefig('chart-2-total-over-time.png', dpi=140)
# stats
done = [r for r in R if 'PROGRESS' not in r['installed_source']]
def q(v, p): v = sorted(v); k = (len(v) - 1) * p; i = int(k); return v[i] + (v[min(i + 1, len(v) - 1)] - v[i]) * (k - i)
T = [f(r['total_min']) for r in done]
print('n', len(done), 'total median', q(T, .5), 'p90', q(T, .9))
for k, lab, _ in SEG:
    v = [f(r[k]) for r in done]; print(f'{lab:45s} median {q(v,.5):6.1f}  p90 {q(v,.9):6.1f}  sum {sum(v)/60:6.1f} h  share {sum(v)/sum(T)*100:4.0f}%')
late = [r for r in done if r['version'] >= '2.1.0' or r['version'].startswith('2.1') or r['version'].startswith('2.2')]
late = [r for r in done if r['version'].split('.')[1] in ('1', '2')]
T2 = [f(r['total_min']) for r in late]; print('since 2.1.0 n', len(late), 'median', q(T2, .5), 'p90', q(T2, .9))
for k, lab, _ in SEG:
    v = [f(r[k]) for r in late]; print(f'  {lab:45s} median {q(v,.5):6.1f}  share {sum(v)/sum(T2)*100:4.0f}%')
