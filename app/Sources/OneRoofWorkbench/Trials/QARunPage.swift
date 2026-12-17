import SwiftUI
import Observation
import OneRoofCore

// ONR-89 · QA › Run. Plans: the QA plans (scenarios tied to a project, an initiative and issues) and "Run in a new
// session". Results: every run, filtered by project, initiative, plan, area and verdict, each scenario's result tied to
// its issue, and the run's session one click away. The app starts the session (it shows in Sessions); this page only
// reads the QA store, so a run's results appear as the tester writes them.

@Observable
public final class QARunModel {
    public let store: QAStore
    public private(set) var plans: [QAPlan] = []
    public private(set) var runs: [QARunView] = []
    public var selectedPlan: String?
    public var selectedRun: String?
    public var filter = QARunFilter()
    private var lastLive: Set<String> = []
    public var message: String?
    /// Starts `plan` as a new One Roof session for `run`; returns the session's id and name (nil: refused, `message` says why).
    public var onStart: ((QAPlan, QARunRecord) -> (id: String, name: String)?)?
    public var onOpenSession: ((String) -> Void)?
    /// Review R1 #3: the run's session as One Roof sees it now ("running", "waiting", "ended", "not started", …).
    public var sessionState: ((String) -> String?)?
    /// Review R2 #2: the run's session is still alive (a re-test can still replace a result).
    public var sessionLive: ((String) -> Bool)?

    public init(store: QAStore = QAStore(), seedFrom: String? = nil) {
        self.store = store
        store.seed(from: seedFrom)
        reload()
    }

    public func reload() {
        plans = store.plans()
        runs = store.runs()
        if selectedPlan == nil { selectedPlan = plans.first?.id }
        if selectedRun == nil { selectedRun = filteredRuns.first?.id }
    }

    public var plan: QAPlan? { plans.first { $0.id == selectedPlan } }
    public var filteredRuns: [QARunView] { filter.runs(runs) }
    /// Review R1 #4: the run shown is one the filters keep (the selected one, else the newest kept).
    public var run: QARunView? { filteredRuns.first { $0.id == selectedRun } ?? filteredRuns.first }

    /// Review R1 #7: re-read only the run shown, and only while it still waits for results.
    public func refreshShown(force: Bool = false) async {
        // Review R2 #2: keep reading while results are missing OR the tester's session is still alive (re-tests).
        guard let r = run else { return }
        let live = r.record.sessionId.map { sessionLive?($0) ?? false } ?? false
        // Review R3 #2: a run just shown is read once whatever its state (a re-test may have landed meanwhile).
        guard force || !r.finished || live || lastLive.contains(r.id) else { return }
        if live { lastLive.insert(r.id) } else { lastLive.remove(r.id) }   // one final read after it ends
        let id = r.id
        let store = self.store
        let fresh = await Task.detached(priority: .utility) { store.run(id) }.value
        guard let fresh, !Task.isCancelled, let i = runs.firstIndex(where: { $0.id == id }) else { return }
        if runs[i] != fresh { runs[i] = fresh }
    }
    public func plan(for run: QARunView) -> QAPlan? { plans.first { $0.id == run.record.planId } }

    public var projects: [String] { Array(Set(plans.map(\.project) + runs.map(\.record.project))).sorted() }
    public var initiatives: [String] { Array(Set(plans.compactMap(\.initiative) + runs.compactMap(\.record.initiative))).sorted() }
    /// Review R2 #3: the areas and plans of past runs too (their own snapshots), so history stays filterable.
    public var areas: [String] { Array(Set(plans.flatMap(\.areas) + runs.flatMap { ($0.record.scenarios ?? []).map(\.area) })).sorted() }
    public var planIds: [String] { Array(Set(plans.map(\.id) + runs.map(\.record.planId))).sorted() }
    public func planTitle(_ id: String) -> String { plans.first { $0.id == id }?.title ?? runs.first { $0.record.planId == id }?.record.planTitle ?? id }

    /// A new run of the selected plan: its folder and record, then the app's new session. Returns the run id.
    @discardableResult
    public func start() -> String? {
        guard let p = plan else { message = "Pick a plan first."; return nil }
        do {
            var rec = try store.newRun(p)
            message = nil
            guard let s = onStart?(p, rec) else {
                store.discard(rec.id)   // review R1 #2: no phantom run
                message = message ?? "The session could not start."
                return nil
            }
            rec.sessionId = s.id; rec.sessionName = s.name
            try store.save(rec)
            // Review R1 #3: launching is asynchronous; the run shows the session's real state below.
            message = "Starting \(s.name). It is in Sessions; results appear here as the tester writes them."
            reload()
            selectedRun = rec.id
            return rec.id
        } catch {
            message = "Could not create the run: \(error)"
            return nil
        }
    }
}

struct QARunPage: View {
    @Bindable var model: QARunModel
    let tab: TrialsTab
    var snapshot = false
    @Environment(\.wbTheme) private var t

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let m = model.message {
                HStack {
                    Text(m).wbFont(12).foregroundStyle(t.text2.color)
                    Spacer()
                    Button("Dismiss") { model.message = nil }.buttonStyle(.plain).wbFont(12, .semibold).foregroundStyle(t.text2.color)
                }
                .padding(.horizontal, 24).padding(.vertical, 8)
                .background(t.surface.color)
            }
            if tab == .plans { plansPage } else { resultsPage }
        }
        .onAppear { model.reload() }
        .task(id: "\(tab.rawValue)|\(model.run?.id ?? "")") {
            // Review R1 #7: only Results polls, only the run shown, only while it waits, off the main thread.
            guard !snapshot, tab == .results else { return }
            await model.refreshShown(force: true)
            while true {
                do { try await Task.sleep(nanoseconds: 4_000_000_000) } catch { return }
                await model.refreshShown()
            }
        }
    }

    // MARK: Plans

    private var plansPage: some View {
        HStack(alignment: .top, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    Text("PLANS").wbFont(10.5, .bold).foregroundStyle(t.text3.color)
                    if model.plans.isEmpty { Text("No QA plans yet.").wbFont(12.5).foregroundStyle(t.text2.color) }
                    ForEach(model.plans) { p in
                        let on = p.id == model.selectedPlan
                        Button { model.selectedPlan = p.id } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(p.title).wbFont(13, .semibold).foregroundStyle(t.text.color).multilineTextAlignment(.leading)
                                Text("\(p.project)\(p.initiative.map { " · \($0)" } ?? "") · \(p.scenarios.count) scenarios")
                                    .wbFont(11.5).foregroundStyle(t.text2.color)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 9).fill((on ? t.selection : t.window.opacity(0)).color))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Plan \(p.title)\(on ? ", selected" : "")")
                    }
                }
                .padding(16)
            }
            .frame(width: 300)
            Rectangle().fill(t.separator.color).frame(width: 1)
            ScrollView {
                if let p = model.plan { planDetail(p) } else { Text("Pick a plan.").wbFont(12.5).foregroundStyle(t.text2.color).padding(24) }
            }
        }
    }

    private func planDetail(_ p: QAPlan) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(p.title).wbFont(18, .semibold).foregroundStyle(t.text.color)
                Spacer()
                if !snapshot {
                    Button { model.start() } label: {
                        Text("Run in a new session").wbFont(12.5, .semibold).foregroundStyle(t.window.color)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 7).fill(t.text.color))
                    }
                    .buttonStyle(.plain)
                    .help("Starts a new \(p.agent ?? "Claude") session with this plan as its brief. It shows in Sessions; results come back to Run › Results.")
                    .accessibilityLabel("Run \(p.title) in a new session")
                }
            }
            Text(p.summary).wbFont(12.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            if !p.drivesUI.isEmpty {
                // Owner 2026-12-16: a run that clicks through the app says so before it starts.
                Text("\(p.drivesUI.count) scenario\(p.drivesUI.count == 1 ? "" : "s") click through the app (\(p.drivesUI.map(\.id).joined(separator: ", "))). The run opens in its own QA window; while it works there, its clicks move whichever One Roof window is in front, so leave it be or switch to another app.")
                    .wbFont(12).foregroundStyle(t.needsText.color).fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Warning: this plan clicks through the app")
            }
            facts([("Project", p.project), ("Initiative", p.initiative ?? "—"), ("Issues", p.issues.joined(separator: ", ")),
                   ("Tester", "\(p.agent ?? "Claude")\(p.skill.map { " · skill \($0)" } ?? "")")])
            Text("SCENARIOS").wbFont(10.5, .bold).foregroundStyle(t.text3.color).padding(.top, 4)
            ForEach(p.scenarios) { s in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(s.id).wbFont(11, .semibold, mono: true).foregroundStyle(t.text3.color)
                        Text(s.title).wbFont(13, .semibold).foregroundStyle(t.text.color)
                        Spacer()
                        chip(s.area)
                        if let i = s.issue { chip(i) }
                    }
                    ForEach(Array(s.steps.enumerated()), id: \.offset) { i, step in
                        Text("\(i + 1). \(step)").wbFont(12).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                    }
                    Text("Expected: \(s.expected)").wbFont(12).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 9).stroke(t.separator.color, lineWidth: 1))
            }
        }
        .padding(24)
    }

    // MARK: Results

    private var resultsPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            filters.padding(.horizontal, 24).padding(.vertical, 10)
            Rectangle().fill(t.separator.color).frame(height: 1)
            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("RUNS").wbFont(10.5, .bold).foregroundStyle(t.text3.color)
                        if model.filteredRuns.isEmpty {
                            Text(model.runs.isEmpty ? "No runs yet. Start one from Plans." : "No run matches these filters.")
                                .wbFont(12.5).foregroundStyle(t.text2.color)
                        }
                        ForEach(model.filteredRuns) { r in runRow(r) }
                    }
                    .padding(16)
                }
                .frame(width: 330)
                Rectangle().fill(t.separator.color).frame(width: 1)
                ScrollView {
                    if let r = model.run { runDetail(r) } else { Text("Pick a run.").wbFont(12.5).foregroundStyle(t.text2.color).padding(24) }
                }
            }
        }
    }

    private var filters: some View {
        HStack(spacing: 10) {
            picker("Project", model.projects, $model.filter.project)
            picker("Initiative", model.initiatives, $model.filter.initiative)
            picker("Plan", model.planIds, $model.filter.plan, label: { model.planTitle($0) })
            picker("Area", model.areas, $model.filter.area)
            Menu {
                Button("Any verdict") { model.filter.verdict = nil }
                ForEach(QAVerdict.allCases, id: \.self) { v in Button(v.label) { model.filter.verdict = v } }
            } label: { Text("Verdict: \(model.filter.verdict?.label ?? "any")").wbFont(12) }
            .menuStyle(.borderlessButton).fixedSize()
            Spacer()
            if !model.filter.isEmpty {
                Button("Clear filters") { model.filter = QARunFilter() }.buttonStyle(.plain).wbFont(12, .semibold).foregroundStyle(t.text2.color)
            }
        }
    }

    private func picker(_ name: String, _ values: [String], _ binding: Binding<String?>, label: @escaping (String) -> String = { $0 }) -> some View {
        Menu {
            Button("Any \(name.lowercased())") { binding.wrappedValue = nil }
            ForEach(values, id: \.self) { v in Button(label(v)) { binding.wrappedValue = v } }
        } label: { Text("\(name): \(binding.wrappedValue.map(label) ?? "any")").wbFont(12) }
        .menuStyle(.borderlessButton).fixedSize()
        .accessibilityLabel("Filter by \(name.lowercased())")
    }

    private func runRow(_ r: QARunView) -> some View {
        let f = DateFormatter(); f.dateFormat = "MMM d, HH:mm"
        let on = r.id == model.run?.id
        return Button { model.selectedRun = r.id } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(r.record.planTitle).wbFont(12.5, .semibold).foregroundStyle(t.text.color).lineLimit(2).multilineTextAlignment(.leading)
                Text("\(f.string(from: r.record.startedAt)) · \(r.record.project)").wbFont(11).foregroundStyle(t.text2.color)
                Text(tally(r)).wbFont(11, .semibold, mono: true).foregroundStyle((r.count(.fail) > 0 ? t.needsText : t.text2).color)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 9).fill((on ? t.selection : t.window.opacity(0)).color))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Run of \(r.record.planTitle), \(tally(r))")
    }

    private func tally(_ r: QARunView) -> String {
        "✓ \(r.count(.pass))  ✕ \(r.count(.fail))  ● \(r.count(.blocked))" + (r.pending > 0 ? "  ⏱ \(r.pending) to go" : "")
    }

    private func runDetail(_ r: QARunView) -> some View {
        let plan = model.plan(for: r)
        let shown = model.filter.results(r, plan: plan)
        // Review R1 #6: the run's own snapshot of its scenarios (old runs: the plan's).
        let scen = Dictionary((r.record.scenarios ?? plan?.scenarios ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(r.record.planTitle).wbFont(18, .semibold).foregroundStyle(t.text.color)
                Spacer()
                if let id = r.record.sessionId, !snapshot {
                    Button("Open its session ↗") { model.onOpenSession?(id) }.buttonStyle(.plain)
                        .wbFont(12.5, .semibold).foregroundStyle(t.text.color)
                        .accessibilityLabel("Open the run's session \(r.record.sessionName ?? "")")
                }
            }
            facts([("Run", r.record.id),
                   ("Session", (r.record.sessionName ?? "—") + (r.record.sessionId.flatMap { model.sessionState?($0) }.map { " · \($0)" } ?? "")),
                   ("Project", r.record.project),
                   ("Initiative", r.record.initiative ?? "—"), ("Results", tally(r))])
            if shown.isEmpty {
                Text(r.results.isEmpty ? "No results yet: the tester writes one per scenario as it goes." : "No result matches these filters.")
                    .wbFont(12.5).foregroundStyle(t.text2.color)
            }
            if !r.unknown.isEmpty {
                Text("Not counted (no such scenario in this run): " + r.unknown.map(\.scenario).joined(separator: ", "))
                    .wbFont(11.5).foregroundStyle(t.needsText.color)
            }
            ForEach(shown, id: \.scenario) { res in
                let s = scen[res.scenario]
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(mark(res.verdict)).wbFont(12, .bold).foregroundStyle(color(res.verdict).color)
                        Text(s?.title ?? res.scenario).wbFont(13, .semibold).foregroundStyle(t.text.color)
                        Spacer()
                        if let a = s?.area { chip(a) }
                        if let i = s?.issue { chip(i) }
                    }
                    Text(res.summary).wbFont(12).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    if let e = res.evidence, !e.isEmpty {
                        Text(e).wbFont(11, mono: true).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 9).stroke(t.separator.color, lineWidth: 1))
                .accessibilityElement(children: .combine)
            }
        }
        .padding(24)
    }

    private func mark(_ v: QAVerdict) -> String {
        switch v { case .pass: return "✓ PASS"; case .fail: return "✕ FAIL"; case .blocked: return "● BLOCKED"; case .skipped: return "▸ SKIPPED" }
    }

    private func color(_ v: QAVerdict) -> RGB {
        switch v { case .pass: return t.diffAddText; case .fail: return t.needsText; default: return t.text2 }
    }

    // MARK: Bits

    private func facts(_ rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(rows, id: \.0) { k, v in
                HStack(alignment: .top, spacing: 8) {
                    Text(k).wbFont(11.5).foregroundStyle(t.text3.color).frame(width: 80, alignment: .leading)
                    Text(v).wbFont(11.5, mono: true).foregroundStyle(t.text.color).textSelection(.enabled)
                }
            }
        }
    }

    private func chip(_ s: String) -> some View {
        Text(s).wbFont(10.5, .semibold, mono: true).foregroundStyle(t.text2.color)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().stroke(t.separatorStrong.color, lineWidth: 1))
    }
}
