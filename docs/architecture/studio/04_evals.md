# Evals: proving a system with exams, every number with its interval

**Status:** AS BUILT (2.0.13) · **Date:** 2026-12-03 · **Linear:** LAB-2480 (stage 4, 13 capabilities) · **Overview:**
`00_studio-overview.md`

> **One line:** Evals answers "is this system good enough to ship?" with exams. A system's **golden sets** run from
> One Roof. Every rate is shown with its **95% Wilson interval and n**, recomputed by One Roof from the raw counts.
> A set passes only when **every must-pass bar is met, and a bar with no data fails**. The promotion rule in Ship
> reads these results.

Screenshots: `design/screens/20261203_studio-current-state/08_evals-*.png`.

## 1. Two kinds of evals in One Roof

| | Model evals (existing Evals place, 2.0.5+) | **System exams (this doc, 2.0.13)** |
|---|---|---|
| What is tested | a model on a benchmark | the whole system (intake, recipes, agents) on its own golden sets |
| Where it runs | One Roof's eval engine and its providers | the connected system (`POST /evals/<set>`) |
| Who owns the bars | the benchmark | the system's manifest (`must_pass`) |
| Where it shows | the Evals page | **System exams** button (top right of Evals) → a sheet |

The model evals page is unchanged; system exams were added to it without moving anything (redesign rule: never lose a
feature).

## 2. The sheet

**`StudioEvalsSheet`** (`V2Studio.swift`) lists every set the system reports at `GET /evals`:

- **Title line:** set name · item count · the gate line ("passes 3 bars", or "fails: recall 0.81 < 0.90", or "not run
  yet").
- **Golden set source** and when it last ran.
- **Each metric:** rate, interval, n, and its bar with ✓ or ✕.
- **Run:** `POST /evals/<set>` runs a sample (60 intents, or 10 dockets or documents, on Acme Lab), then refreshes.
- **Open run:** `GET /evals/runs/<id>` → **`ExamDetailCard`**, the run scored by One Roof (§ 4).

The sheet's footer states the rule: every rate carries its interval and n, recomputed here from the counts; a gate
passes only when every bar is met, and a bar with no data fails.

## 3. Rate: no number without its uncertainty

**`Rate`** (`StudioChecks.swift`) is `k` of `n` with its 95% **Wilson score interval**:

```
p = k/n,  z = 1.96
centre = (p + z²/2n) / (1 + z²/n)
half   = z · √(p(1−p)/n + z²/4n²) / (1 + z²/n)
[lo, hi] = [max(0, centre − half), min(1, centre + half)]
```

Rendered as `92% (85–96%, n=152)`, or `— (n=0)`. Wilson, not the normal approximation, because exam sets are small
and rates sit near 0 or 1, where the normal interval goes outside [0, 1] or collapses to zero width.

## 4. The metrics library

`StudioMetrics` and `ExamDetail` score a run's items in One Roof, never just reading the system's summary:

| Metric | How |
|---|---|
| Precision, recall, F1 | micro-averaged over multi-label sets (intents per item): `confusion(expected:predicted:)` |
| ECE (calibration) | stated confidence vs how often it was right, 10 equal-width bins; shown only when items carry a confidence |
| Silent errors | wrong answers at confidence ≥ 0.85 **with no escalation**: the worst kind, shown as a Rate |
| By source | synthetic and real items are **never pooled**; each source gets its own rate |

A run is labelled by its **mode** (stub or real: how the system ran) and its golden file, so a stub-mode number can't be
mistaken for a real one.

## 5. The gate

**`ExamRun.from(set:)`** reads one set: `{id, must_pass: {metric: bar}, last_run: {metrics: {name: {k, n}}, passed}}`.

**`gatePasses`**, judged again by One Roof:

1. The set has at least one must-pass bar.
2. Every bar's metric has data, and its rate ≥ the bar.
3. **A bar whose metric was never measured stays in the list with no data, and fails.** A system that silently drops a
   metric can't pass by omission.

The system's own `passed` is shown but doesn't decide. One Roof recomputes the rates from the counts.

## 6. How Evals feeds the rest

- **Ship › Promote** (`PromotionGate`, see `06_ship.md`) allows a version only when every exam with a bar passes.
- **Intake › Design a contract** examples are the first golden items for the intake set (`01_intake.md`).
- **Train** registers exam numbers with each model version (`05_train.md`).
- **Factory** recipes are proven on our own work by Agents (`03_agents.md`); exams prove the customer system.

## 7. Capabilities (stage 4, 13)

On Acme Lab: **12 of 13 provided, 6 live, 6 One Roof**.

| Capability | Status | Evidence |
|---|---|---|
| Exam runner | live | `GET /evals` answers |
| Golden sets | live | the sets' items in `/evals` |
| Results with intervals, Regression gates | live | `/evals` carries counts and must-pass bars (One Roof recomputes both) |
| Built by construction, Adversarial items | live | the golden sets say how they were built and hold adversarial items |
| Metrics library, Calibration, Synthetic ≠ real | One Roof | `StudioMetrics`, `ExamDetail` |
| Model as judge, Public benchmarks, Shadow and A/B | One Roof | the existing Evals place (model evals, side-by-side) |
| Drift monitoring | **missing** | LAB-2470 (engine) |

## 8. Decisions

| Decision | Why |
|---|---|
| Recompute every rate from k and n | the studio proves the system; it doesn't take its word |
| Wilson intervals everywhere | small n and rates near the edges |
| A bar with no data fails | omission can't pass a gate |
| Synthetic and real never pooled | synthetic sets flatter a system |
| Silent errors as a first-class metric | a confident wrong answer with no escalation is what hurts customers |
| Runs are samples from the studio | a full run is the system's own nightly job; the studio needs fast evidence |

## 9. Open items

- **Drift monitoring** (LAB-2470) needs the engine to keep production distributions.
- The gate compares the point rate to the bar. A stricter rule (the interval's lower bound ≥ the bar) is a one-line
  change once sets are large enough; with today's sample sizes it would fail almost everything.
- Exam history over versions (a trend chart) isn't built yet; the registry keeps the numbers per model version.

## 10. Code

`OneRoofCore/StudioChecks.swift` (`Rate`, `StudioMetrics`, `ExamRun`, `ExamDetail`), `OneRoof/UI/V2/V2Studio.swift`
(`StudioEvalsSheet`, `ExamDetailCard`), `OneRoof/UI/Evals/EvalsV2.swift` (the System exams button). Tests: `StudioTests`.
