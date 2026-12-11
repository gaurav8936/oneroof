import AppKit
import SwiftUI
import OneRoofCore

// LAB-2978 · + New › Work…: say what you want done, no agent pick. The work planner shows the plan at once: steps,
// who got each (agent, account, model) and why, with an override per step. Start runs it as a dry run by default.
// Two more tabs: Quota (LAB-2975, the registry and every window's forecast) and Lifecycle (LAB-2977, watch and close
// early). A window of its own (like New system), so plans and the lifecycle stay open next to the sessions.

enum WorkPlanWindow {
    private static var window: NSWindow?
    static var tab: WorkPlanView.Tab = .plan

    static func show(model: AppModel, tab: WorkPlanView.Tab = .plan) {
        self.tab = tab
        WorkCenter.shared.tick(model)
        if let w = window {
            NotificationCenter.default.post(name: WorkPlanView.selectTab, object: tab)
            w.makeKeyAndOrderFront(nil); return
        }
        let host = NSHostingController(rootView: WorkPlanView(model: model, center: WorkCenter.shared).themed(model.themes.centre))
        host.sizingOptions = []
        let w = NSWindow(contentViewController: host)
        w.title = "Work planner"
        w.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        w.setContentSize(NSSize(width: 1060, height: 760))
        w.contentMinSize = NSSize(width: 820, height: 560)
        w.appearance = model.themes.centre.appearance
        w.isReleasedWhenClosed = false
        w.center()
        window = w
        w.makeKeyAndOrderFront(nil)
    }
}

struct WorkPlanView: View {
    enum Tab: String, CaseIterable { case plan = "Plan", quota = "Quota", lifecycle = "Lifecycle" }
    static let selectTab = Notification.Name("oneroof.work.tab")

    @Environment(\.theme) private var t
    @ObservedObject var model: AppModel
    @ObservedObject var center: WorkCenter
    @State private var tab: Tab = WorkPlanWindow.tab
    @State private var objective = ProcessInfo.processInfo.environment["ONEROOF_SELFTEST_WORKOBJECTIVE"] ?? ""
    @State private var doneWhen = ""
    @State private var repo = Workspace.projectsRoot
    @State private var budget = "normal"
    private let repos = [Workspace.projectsRoot] + Workspace.listRepos()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Rectangle().fill(t.separator.color).frame(height: 1)
            Group {
                switch tab {
                case .plan: planTab
                case .quota: quotaTab
                case .lifecycle: lifecycleTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(t.window.color)
        .onReceive(NotificationCenter.default.publisher(for: Self.selectTab)) { n in if let x = n.object as? Tab { tab = x } }
        .onAppear { if !objective.isEmpty && center.plan == nil { plan() } }
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Work planner").ui(TypeScale.title, .semibold).foregroundStyle(t.text.color)
                Text("Say what you want done. The work planner picks the agent, account and model for each step and says why.")
                    .ui(TypeScale.caption).foregroundStyle(t.text3.color)
            }
            Spacer()
            Picker("", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().frame(width: 280)
                .accessibilityLabel("Work view")
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }

    // MARK: Plan

    private var planTab: some View {
        HStack(alignment: .top, spacing: 0) {
            form.frame(width: 330)
            Rectangle().fill(t.separator.color).frame(width: 1)
            ScrollView { planList.padding(18) }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 10) {
            MicroLabel("The work")
            TextField("e.g. Fix the login crash, then add a test, then update the docs", text: $objective, axis: .vertical)
                .lineLimit(3...6).textFieldStyle(.roundedBorder).accessibilityLabel("Objective")
            MicroLabel("Done when")
            TextField("optional, e.g. tests pass and the docs say how", text: $doneWhen, axis: .vertical)
                .lineLimit(1...3).textFieldStyle(.roundedBorder).accessibilityLabel("Done when")
            MicroLabel("Where")
            Picker("", selection: $repo) { ForEach(repos, id: \.self) { Text(Workspace.repoLabel(for: $0)).tag($0) } }
                .labelsHidden().accessibilityLabel("Repo")
            MicroLabel("Budget")
            Picker("", selection: $budget) { Text("Light").tag("light"); Text("Normal").tag("normal"); Text("Whatever it takes").tag("max") }
                .pickerStyle(.segmented).labelsHidden().accessibilityLabel("Budget")
            HStack {
                RoofButton(center.plan == nil ? "Plan it" : "Plan again", .primary) { plan() }
                    .fixedSize().keyboardShortcut(.defaultAction)
                    .disabled(objective.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if center.refining { Text("on-device model checking kinds…").ui(TypeScale.micro).foregroundStyle(t.text3.color) }
            }
            Text("No agent to pick. Steps come from your words (split on lines and \"then\"); a review by another vendor follows code changes. The agent rules are agent-routing/routing.json; seats near their limit are skipped.")
                .ui(TypeScale.micro).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(18)
    }

    @ViewBuilder private var planList: some View {
        if let p = center.plan {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("\(p.steps.count) step\(p.steps.count == 1 ? "" : "s")").ui(TypeScale.section, .semibold).foregroundStyle(t.text.color)
                    Text("planned by \(p.source) · at most \(AppModel.stepCap) run at once").ui(TypeScale.caption).foregroundStyle(t.text3.color)
                    Spacer()
                }
                ForEach(p.steps) { s in stepCard(s, p.allocation(s.id)) }
                startBar(p)
                if !center.dryRun.isEmpty { dryRunList }
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("No plan yet").ui(TypeScale.section, .semibold).foregroundStyle(t.text.color)
                Text("Type the work on the left and press Plan it. The plan shows here at once, with who got what and why.")
                    .ui(TypeScale.small).foregroundStyle(t.text3.color)
            }
        }
    }

    private func seatText(_ seat: WorkSeat?) -> String {
        guard let seat else { return "unassigned" }
        let label = AgentAccounts.label(of: seat.account, agent: seat.agent)
        let model = seat.model.map { " · " + $0 } ?? ""
        return seat.agent.displayName + " · " + label + model
    }

    private func forecastText(_ f: QuotaForecast) -> String {
        let tonight = f.endOfDay.map { " · ~\(Int($0.rounded()))% by tonight" } ?? ""
        return f.summary() + tonight
    }

    private func seatChip(_ seat: WorkSeat?) -> some View {
        let mark = seat.map { SeatMark(agent: $0.agent, account: $0.account) }
        return HStack(spacing: 6) {
            if let m = mark {
                Text(m.mono).ui(TypeScale.micro, .bold, mono: true)
                    .foregroundStyle(m.ink(dark: t.isDark).color)
                    .frame(width: 24, height: 20)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(m.fill(dark: t.isDark).color))
            }
            Text(seatText(seat))
                .ui(TypeScale.small, .semibold).foregroundStyle(seat == nil ? t.needsText.color : t.text.color)
        }
    }

    private func stepCard(_ s: WorkStep, _ a: Allocation?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(s.id).ui(TypeScale.micro, .semibold, mono: true).foregroundStyle(t.text3.color)
                Text(s.title).ui(TypeScale.row, .semibold).foregroundStyle(t.text.color).lineLimit(2)
                Text(s.kind).ui(TypeScale.micro, .semibold).foregroundStyle(t.accentText.color)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(t.accent.color.opacity(0.14)))
                if !s.depends.isEmpty {
                    Text("after " + s.depends.joined(separator: ", ")).ui(TypeScale.micro).foregroundStyle(t.text3.color)
                }
                Spacer()
                seatChip(a?.seat)
                Menu {
                    if a?.pinned == true { Button("Back to the planner's pick") { center.override(model, step: s.id, seat: nil) } ; Divider() }
                    ForEach(a?.alternatives ?? [], id: \.self) { alt in
                        Button(alt.agent.displayName + " · " + alt.label) { center.override(model, step: s.id, seat: alt) }
                    }
                } label: { Text(a?.pinned == true ? "Pinned ▾" : "Change ▾").ui(TypeScale.caption, .semibold) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Change who does step \(s.id)")
            }
            Text("Why: " + (a?.reason ?? "not allocated")).ui(TypeScale.caption).foregroundStyle(t.text2.color)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Text("Done when: " + s.doneWhen).ui(TypeScale.micro).foregroundStyle(t.text3.color).lineLimit(2)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(t.surface.color))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).stroke(t.separator.color, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    private func startBar(_ p: WorkPlan) -> some View {
        let ready = p.allocations.allSatisfy { $0.seat != nil }
        return HStack(spacing: 12) {
            Toggle("Dry run (start nothing, spend no quota)", isOn: $center.dryRunDefault).toggleStyle(.checkbox)
                .ui(TypeScale.small)
            Spacer()
            if !ready && !center.dryRunDefault {
                Text("Give every step an agent first").ui(TypeScale.caption).foregroundStyle(t.needsText.color)
            }
            RoofButton(center.dryRunDefault ? "Dry run" : "Start \(p.steps.count) step\(p.steps.count == 1 ? "" : "s")", .primary) {
                center.start(model, dryRun: center.dryRunDefault)
                if !center.dryRunDefault { tab = .lifecycle }
            }
            .fixedSize().disabled(!center.dryRunDefault && !ready)
        }
        .padding(.top, 4)
    }

    private var dryRunList: some View {
        VStack(alignment: .leading, spacing: 6) {
            MicroLabel("Dry run · nothing was started")
            ForEach(center.dryRun) { d in dryRunRow(d) }
            Text("Untick Dry run to start for real: the steps open as sessions in your permission mode for each agent (Settings › Permissions). One Roof never answers their permission prompts.")
                .ui(TypeScale.micro).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(t.surface2.color))
    }

    private func dryRunText(_ d: WorkDryRun) -> String {
        let who = d.seat?.label ?? "unassigned"
        let after = d.after.isEmpty ? "" : " after " + d.after.joined(separator: ", ")
        return "would start \(who) in \(d.mode) mode\(after)"
    }

    private func dryRunRow(_ d: WorkDryRun) -> some View {
        HStack(spacing: 8) {
            Text(d.stepId).ui(TypeScale.micro, .semibold, mono: true).foregroundStyle(t.text3.color)
            Text(d.title).ui(TypeScale.small).foregroundStyle(t.text.color).lineLimit(1)
            Spacer()
            Text(dryRunText(d)).ui(TypeScale.caption).foregroundStyle(t.text2.color)
        }
    }

    private func plan() {
        let o = objective.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !o.isEmpty else { return }
        center.makePlan(model, objective: o, doneWhen: doneWhen.trimmingCharacters(in: .whitespacesAndNewlines), repo: repo, budget: budget)
    }

    // MARK: Quota

    private var quotaTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Accounts on this Mac").ui(TypeScale.section, .semibold).foregroundStyle(t.text.color)
                    Spacer()
                    if let b = QuotaTracker.backtest(center.history) {
                        Text("forecast error so far: ±\(String(format: "%.1f", b.meanError)) pts over \(b.checks) checks")
                            .ui(TypeScale.caption).foregroundStyle(t.text3.color)
                    } else {
                        Text("forecast error: not enough history yet (\(center.history.count) readings)").ui(TypeScale.caption).foregroundStyle(t.text3.color)
                    }
                }
                Text("Usage is read every 30 s from each account's own files; the forecast is the pace in the current window. Subscriptions are flat, so the cost of work is the share of a window it uses.")
                    .ui(TypeScale.caption).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true)
                ForEach(center.registry) { e in registryRow(e) }
            }
            .padding(18)
        }
    }

    private func registryRow(_ e: RegistryEntry) -> some View {
        let mark = e.account.seat
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(mark.mono).ui(TypeScale.micro, .bold, mono: true).foregroundStyle(mark.ink(dark: t.isDark).color)
                    .frame(width: 26, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(mark.fill(dark: t.isDark).color))
                Text(e.label).ui(TypeScale.row, .semibold).foregroundStyle(t.text.color)
                if !e.account.hasDefaultLabel { Text(e.id).ui(TypeScale.micro, mono: true).foregroundStyle(t.text3.color) }
                Text(AccountsPane.status(e.signedIn, agent: e.agent)).ui(TypeScale.micro).foregroundStyle(e.signedIn == false ? t.needsText.color : t.text3.color)
                Spacer()
                Text(e.unavailableReason.map { "no work: \($0)" } ?? "gets work").ui(TypeScale.micro, .semibold)
                    .foregroundStyle(e.allocatable ? t.accentText.color : t.text3.color)
            }
            if e.windows.isEmpty || e.usage == nil {
                Text(e.windows.isEmpty ? "No usage windows reported for \(e.agent.displayName)." : "No usage reading yet.")
                    .ui(TypeScale.caption).foregroundStyle(t.text3.color)
            }
            ForEach(e.windows, id: \.self) { w in
                if let n = e.usageName, let f = center.forecasts.first(where: { $0.seat == n && $0.window == w }) { windowBar(f) }
            }
            Text(detailLine(e)).ui(TypeScale.micro).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(t.surface.color))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).stroke(t.separator.color, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    private func detailLine(_ e: RegistryEntry) -> String {
        var parts: [String] = []
        let ranks = e.ruleRank.sorted { $0.value != $1.value ? $0.value < $1.value : $0.key < $1.key }.map { "\($0.key) #\($0.value)" }
        if !ranks.isEmpty { parts.append("Rules: " + ranks.joined(separator: ", ")) }
        if !e.models.isEmpty { parts.append("Models: " + e.models.prefix(4).joined(separator: ", ")) }
        let s = e.strengths.prefix(3).map { "\($0.kind) \($0.finished)/\($0.records)" }
        if !s.isEmpty { parts.append("Record (finished/sessions): " + s.joined(separator: ", ")) }
        parts.append("Cost: " + e.cost)
        return parts.joined(separator: " · ")
    }

    private func windowBar(_ f: QuotaForecast) -> some View {
        let level = f.used >= SeatLevel.bad ? t.needsText.color : f.used >= SeatLevel.warn ? t.now.color : t.accent.color
        return HStack(spacing: 10) {
            Text(f.window.title).ui(TypeScale.caption, .semibold, mono: true).foregroundStyle(t.text2.color).frame(width: 40, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(t.control.color)
                    Capsule().fill(level).frame(width: max(4, g.size.width * RailConsumption.fraction(f.used)))
                    if let e = f.endOfDay, e > f.used {
                        Capsule().fill(level.opacity(0.3)).frame(width: g.size.width * RailConsumption.fraction(e))
                    }
                }
            }
            .frame(width: 180, height: 8)
            Text("\(Int(f.used.rounded()))%").ui(TypeScale.caption, .semibold, mono: true).foregroundStyle(t.text.color).frame(width: 38, alignment: .trailing)
            Text(forecastText(f)).ui(TypeScale.caption).foregroundStyle(t.text2.color)
            Text("(\(f.basis))").ui(TypeScale.micro).foregroundStyle(t.text3.color).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(f.window.title) window \(Int(f.used.rounded())) percent used, \(f.summary())")
    }

    // MARK: Lifecycle

    private var lifecycleTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Running work").ui(TypeScale.section, .semibold).foregroundStyle(t.text.color)
                    if center.fixture { Text("self-test fixture: fixed states, no sessions").ui(TypeScale.caption).foregroundStyle(t.text3.color) }
                    Spacer()
                    Toggle("Close early without asking", isOn: $center.closeWithoutAsking).toggleStyle(.checkbox).ui(TypeScale.small)
                }
                Text("One Roof watches each step: it closes a session early when the step's done-when is reached or it has been quiet for \(Int(WorkLifecycle.stallMinutes)) minutes, and hands a step to another account when its window is nearly spent. It never answers an agent's permission prompt.")
                    .ui(TypeScale.caption).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true)
                if center.rows.isEmpty {
                    Text(center.dryRun.isEmpty ? "Nothing running. Start a plan from the Plan tab." : "Nothing running: the last start was a dry run (\(center.dryRun.count) steps listed on the Plan tab).")
                        .ui(TypeScale.small).foregroundStyle(t.text2.color)
                }
                ForEach(center.rows) { r in lifeRow(r) }
                if !center.log.isEmpty {
                    MicroLabel("Log").padding(.top, 6)
                    ForEach(center.log.prefix(40)) { l in
                        HStack(alignment: .top, spacing: 8) {
                            Text(l.at.formatted(date: .omitted, time: .shortened)).ui(TypeScale.micro, mono: true).foregroundStyle(t.text3.color)
                            Text("\(l.step) · \(l.what)").ui(TypeScale.micro, .semibold).foregroundStyle(t.text2.color)
                            Text(l.reason).ui(TypeScale.micro).foregroundStyle(t.text3.color).lineLimit(2)
                        }
                    }
                }
            }
            .padding(18)
        }
    }

    private func lifeRow(_ r: WorkLifeRow) -> some View {
        let tone: Color = {
            switch r.verdict {
            case .needsYou, .failed: return t.needsText.color
            case .closeDone, .closeStalled, .handOff: return t.now.color
            case .finished: return t.accentText.color
            default: return t.text2.color
            }
        }()
        return HStack(alignment: .top, spacing: 10) {
            Text("●").ui(TypeScale.small).foregroundStyle(tone)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(r.stepId).ui(TypeScale.micro, .semibold, mono: true).foregroundStyle(t.text3.color)
                    Text(r.title).ui(TypeScale.row, .semibold).foregroundStyle(t.text.color).lineLimit(1)
                    Text(r.seat).ui(TypeScale.caption, mono: true).foregroundStyle(t.text2.color)
                    Text(r.verdict.title).ui(TypeScale.micro, .semibold).foregroundStyle(tone)
                }
                Text(r.verdict.detail).ui(TypeScale.caption).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if r.verdict.closesEarly {
                RoofButton("Close early") { center.closeEarly(model, row: r) }
                    .fixedSize().disabled(center.fixture || r.sessionId == nil)
                    .accessibilityLabel("Close step \(r.stepId) early")
            }
            if let sid = r.sessionId, model.item(sid) != nil {
                RoofButton("Watch") { model.selectedId = sid; model.show(.workspace) }.fixedSize()
                    .accessibilityLabel("Show step \(r.stepId)'s session")
            } else {
                RoofButton("Watch") {}.fixedSize().disabled(true)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(t.surface.color))
        .overlay(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).stroke(t.separator.color, lineWidth: 1))
    }
}
