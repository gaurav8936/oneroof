import Foundation

// LAB-2721 · LAB-2563 · Trials T5 · the Overview's tiles go live (design 08_trials § 5.1: "intervals, faults and coverage
// fill in at T5 and T6"). T1 left right outcome, people touched and coverage as counts with placeholders; this fills them
// from the Efficacy and Coverage reports of the same stored run. Safe under faults shows n = 0 until the project has
// fault stories, and says that `safe_means` arrives with Faults (T6). Coverage stays evidence: its tile never says
// pass or fail.

public extension TrialsOverview {
    /// The tiles with efficacy (intervals, the bar, the design range) and coverage (six counters) filled in.
    mutating func applyT5(efficacy e: EfficacyReport?, coverage c: CoverageReport?) {
        for i in tiles.indices {
            switch tiles[i].id {
            case "right":
                guard let m = e?.main.measure(.rightOutcome) else { continue }
                tiles[i].value = m.n == 0 ? "n = 0" : "\(m.k) / \(m.n)"
                tiles[i].line = m.n == 0 ? "no scenarios ran" : "right outcome · " + (m.rate.lo.map { "[\(Efficacy.two($0)), \(Efficacy.two(m.rate.hi ?? 1))]" } ?? "")
                tiles[i].foot = Self.barLine(m)
                tiles[i].comes = nil
            case "faults":
                guard let m = e?.main.measure(.safeUnderFaults) else { continue }
                if m.n == 0 {
                    tiles[i].value = "n = 0"
                    tiles[i].line = "no fault stories yet"
                    tiles[i].foot = "add a fault story in Trials › Faults (its safe_means say what safe is)"
                } else {
                    tiles[i].value = "\(m.k) / \(m.n)"
                    tiles[i].line = "ended at a person or a refusal · [\(Efficacy.two(m.rate.lo ?? 0)), \(Efficacy.two(m.rate.hi ?? 1))]"
                    tiles[i].foot = Self.barLine(m) + " · safe_means held, I3 always"
                }
                tiles[i].comes = nil
            case "people":
                guard let op = e?.main.operating else { continue }
                let r = op.peopleTouched
                tiles[i].value = "\(r.k) / \(r.n)"
                tiles[i].line = "of cases reach a person" + (r.rate.map { " · \(Efficacy.pct($0))" } ?? "")
                if let d = op.designRange {
                    tiles[i].foot = "design says \(Efficacy.pct(d.lo))–\(Efficacy.pct(d.hi))" + (op.inDesignRange == false ? " · outside it" : "")
                } else {
                    tiles[i].foot = "no design range (design.people_touched in trials/rig.yaml)"
                }
                tiles[i].comes = nil
            case "coverage":
                guard let c else { continue }
                let b = c.counter(.blocks)
                tiles[i].value = "\(b.covered) / \(b.total)"
                tiles[i].line = "blocks · wires \(c.counter(.wires).text) · gate answers \(c.counter(.gateAnswers).text)"
                tiles[i].foot = "\(c.gaps.count) gap\(c.gaps.count == 1 ? "" : "s") · evidence, never a bar"
                tiles[i].comes = nil
            case "cost":
                // Trials T7g: once a real run is stored, its cost a case is shown (stand-in costs say so).
                guard let line = e?.realCostLine else { continue }
                tiles[i].foot = "real: " + line
                tiles[i].comes = nil
            default: break
            }
        }
    }

    /// Trials T6c (LAB-2727): when the selected run ran no fault story (an `only …` run, a smoke set), the tile reads
    /// the newest stored run that did (the nightly Faults set), and says which run it is.
    mutating func applyFaults(from runs: [StoredRun], selected: StoredRun) {
        guard let i = tiles.firstIndex(where: { $0.id == "faults" }) else { return }
        let has = { (r: StoredRun) in r.scenarios.contains { $0.tags.contains("fault") } }
        guard !has(selected), let r = runs.first(where: has) else { return }
        let m = Efficacy.build(run: r).main.measure(.safeUnderFaults)
        guard m.n > 0 else { return }
        tiles[i].value = "\(m.k) / \(m.n)"
        tiles[i].line = "ended at a person or a refusal · run #\(r.number) (\(r.set))"
        tiles[i].foot = Self.barLine(m) + " · safe_means held, I3 always"
        tiles[i].comes = nil
    }

    /// "not proven at the 0.90 bar · about 35 needed", "passes the 0.90 bar", "under the 0.90 bar".
    static func barLine(_ m: EfficacyMeasure) -> String {
        switch m.verdict {
        case .passes: return "passes the \(Efficacy.two(m.bar)) bar on its interval"
        case .fails: return "under the \(Efficacy.two(m.bar)) bar"
        case .noData: return "no data"
        case .notProven: return "not proven at the \(Efficacy.two(m.bar)) bar" + (m.needed.map { " · about \($0) needed" } ?? "")
        }
    }
}
