import AppKit
import SwiftUI
import OneRoofCore

/// The session tabs above the centre (handover A2.0): Terminal · Files · Changes n · Subagents n · + Terminal, and on
/// the right Split · Raw · Table (buttons; their keys are in the tooltips and the menus, LAB-1271). Each tab is a view of the selected session: the terminal area, today's file tree
/// with the editor and its file tabs (LAB-799 tabs live inside Files now), Review changes for the session's repo, and the
/// subagent cards of the session. Shown whenever the centre is one of those views.
struct V2SessionTabs: View {
    /// LAB-1338: captions, feed, chapters and subagents redraw this view (they left AppModel).
    @ObservedObject var engineState = EngineState.shared
    @ObservedObject private var viewer = WebViewerHub.shared
    @Environment(\.theme) private var t
    @ObservedObject var model: AppModel
    @ObservedObject var win: WindowState
    @ObservedObject var state: EditorState

    init(model: AppModel, win: WindowState) {
        self.model = model; self.win = win; self.state = EditorState.of(win.id)
    }

    enum Tab { case terminal, files, changes, subagents, viewer }
    /// Whether the focused pane of this window shows its Table view (LAB-1286; the terminal area says when it changes).
    @State private var tableOn = false
    /// LAB-3139: popover showing the session's Orchestrator / Adversarial Review Loop state & rounds.
    @State private var showOrchestratorPopover = false
    /// ONR-45: review rounds are folded to one line each; these are open.
    @State private var openRounds: Set<Int> = []
    /// ONR-46: Agent Analysis for the session's tree.
    @State private var showAgentAnalysis = false
    private var current: Tab {
        switch win.centre {
        case .editor: return .files
        case .review: return .changes
        case .subagents: return .subagents
        case .web: return .viewer
        default: return .terminal
        }
    }

    /// Shown wherever the centre is one of the session's views (an Editor or Review reached from another place too);
    /// Find in Workspace is its own page. The centre sizes the strip from this (LAB-1317), so keep the two in step.
    static func shows(centre: CentreView, viewerPath: String?) -> Bool {
        [.workspace, .editor, .review, .subagents, .web].contains(centre) && !(centre == .editor && viewerPath == FileKind.searchPath)
    }
    static let height: CGFloat = 34

    var body: some View {
        if Self.shows(centre: win.centre, viewerPath: win.viewerPath) {
            // LAB-2517: a terminal tab in front still shows its session's strip (Files, Changes … are the session's).
            let sel = win.selectedId.flatMap { model.item($0) }
            let item = sel.flatMap { s in Board.isTerminal(s.session) ? s.session.parentSessionId.flatMap { model.item($0) } : nil } ?? sel
            let terms = item.map { i in model.terminals(in: win).tabs[i.id] ?? [] } ?? []
            let changes = item.flatMap { model.repoStats[model.workRepo($0)]?.files } ?? 0
            let subs = item.map { model.subagentCount($0) } ?? 0
            // A narrow window (LAB-831) shortens + Terminal, then drops the Split · Raw · Table labels to icons, then
            // the buttons (the menus and ⌘D / ⌘R keep them), then tightens the tabs; nothing wraps or overlaps.
            ViewThatFits(in: .horizontal) {
                ForEach(0..<5) { level in strip(item: item, terms: terms, changes: changes, subs: subs, level: level) }
            }
            .padding(.horizontal, 10).frame(height: Self.height)
            .background(model.themes.centre.tokens.window.color)
            .onAppear { model.watchViewer(in: win) }
            .onChange(of: item?.id) { _, _ in model.watchViewer(in: win) }
            .onReceive(NotificationCenter.default.publisher(for: .tableViewChanged)) { n in
                if n.object as? String == win.id { tableOn = n.userInfo?["on"] as? Bool ?? false }
            }
        }
    }

    /// The tab row at a narrowness level: 0 everything, 1 "+" for + Terminal, 2 icon-only buttons, 3 no buttons,
    /// 4 tighter tabs.
    private func strip(item: BoardItem?, terms: [BoardItem], changes: Int, subs: Int, level: Int) -> some View {
        let pad: CGFloat = level >= 4 ? 6 : 10
        let termOn = terms.contains { $0.id == win.selectedId }
        return HStack(spacing: 2) {
            tab("Terminal", .terminal, pad: pad, on: current == .terminal && !termOn) {
                if let item { win.selectedId = item.id }
                model.show(.workspace, in: win)
            }
            // LAB-2517: the terminals opened from this session, one tab each (Shell 1, Shell 2 …), after its own terminal.
            // LAB-2881: an accent pill with a terminal icon and a ↳, set off by a divider, so it reads as "opened from
            // this session" and is easy to hit (the plain ">_ 1" text was too faint and small).
            if !terms.isEmpty {
                Rectangle().fill(t.separator.color).frame(width: 1, height: 16).padding(.horizontal, 3)
                ForEach(Array(terms.enumerated()), id: \.element.id) { n, term in
                    shellTab(n + 1, on: current == .terminal && win.selectedId == term.id, compact: level >= 4,
                             help: "Terminal opened from this session · \(term.session.name) · \(term.repoLabel)") {
                        win.selectedId = term.id
                        model.show(.workspace, in: win)
                    }
                }
                Rectangle().fill(t.separator.color).frame(width: 1, height: 16).padding(.horizontal, 3)
            }
            tab("Files", .files, pad: pad) { openFiles(item) }
            tab(changes > 0 ? "Changes \(changes)" : "Changes", .changes, pad: pad) { openChanges(item) }
            // ONR-87: the Crew tab (the lead, its companions and its helpers; the subagent cards stay inside it).
            tab(subs > 0 ? "Crew \(subs)" : "Crew", .subagents, pad: pad) { openSubagents(item) }
            // LAB-2889: the Viewer, a browser inside the session; n = what the session is serving or printed (LAB-2890).
            let offers = item.map { viewer.offers[$0.id]?.count ?? 0 } ?? 0
            tab(offers > 0 ? "Viewer \(offers)" : "Viewer", .viewer, pad: pad,
                help: offers > 0 ? "Viewer: \(offers) page\(offers == 1 ? "" : "s") this session is serving or printed" : "Viewer: a browser inside this session") {
                model.show(.web, in: win)
            }
            // ONR-46: next to the Viewer, how the primary agent, its helpers and its reviewers connected.
            if let item, model.hasAgentTree(item) {
                tab("Agents", .viewer, pad: pad, on: showAgentAnalysis,
                    help: "Agent Analysis: the primary agent, the sessions it started and its reviewers, and what passed between them") {
                    showAgentAnalysis = true
                }
                .sheet(isPresented: $showAgentAnalysis) {
                    AgentAnalysisView(model: model, win: win, focusId: item.id) { showAgentAnalysis = false }
                }
            }
            // LAB-2517: + Terminal here opens a terminal that belongs to this session (a new tab); ⌘T opens one on its own.
            Button { model.newTerminal(in: item?.session.repoPath, from: item) } label: {
                Text(level >= 1 ? "+" : "+ Terminal").ui(11.5).foregroundStyle(t.text2.color).lineLimit(1).padding(.horizontal, 8).frame(height: 24)
            }
            .buttonStyle(.plain).help(item == nil ? "New terminal" : "New terminal for this session, as a tab (⌘T opens one on its own)").accessibilityLabel("New terminal")
            Spacer(minLength: level >= 3 ? 0 : 8)
            if let item, let orch = item.session.orchestration,
               orch.adversarialReviewEnabled || orch.maxSubagents > 0 || orch.autoRouted {
                orchestratorPill(item: item, orch: orch, compact: level >= 2)
            }
            if level < 3 {
                HStack(spacing: 6) {
                    // LAB-1271: buttons, not loose shortcut text; the keys are in the tooltips and the View menu.
                    button("Split", "rectangle.split.2x1", icon: level >= 2, #selector(AppDelegate.splitRight(_:)),
                           "Split this pane: right ⌘D, down ⇧⌘D")
                    button("Raw", "text.alignleft", icon: level >= 2, #selector(AppDelegate.toggleRawStream(_:)),
                           "Raw stream: the session's plain output, steps folded open (⌘R)")
                    button(tableOn ? "Table ✓" : "Table", "tablecells", icon: level >= 2, #selector(AppDelegate.toggleTableView(_:)),
                           tableOn ? "Back to the live terminal (Esc while the formatted view has the keyboard)" : FormattedPaneView.tooltip,
                           on: tableOn)
                }
                .opacity(current == .terminal ? 1 : 0.4)
                .disabled(current != .terminal)
            }
        }
    }


    // MARK: Orchestrator & Adversarial Review Loop pill + popover (LAB-3139)

    private func orchestratorPill(item: BoardItem, orch: SessionOrchestration, compact: Bool) -> some View {
        let tint: Color = {
            switch orch.reviewPhase {
            case .passed: return t.statusDone.color
            case .needsDecision: return t.needsText.color
            case .reviewing, .fixing: return t.accentText.color
            default: return t.text2.color
            }
        }()
        let shortText: String = {
            if !orch.adversarialReviewEnabled { return "Pool ≤\(orch.maxSubagents)" }
            switch orch.reviewPhase {
            case .passed: return "Verified ✓"
            case .reviewing: return "Review \(orch.roundsThisChange)/\(orch.roundLimit)"
            case .fixing: return "Fixing \(orch.roundsThisChange)/\(orch.roundLimit)"
            case .needsDecision: return "Review findings"
            case .paused: return "Review paused"
            default: return "QA \(orch.reviewerAgent?.badge ?? "RV")"
            }
        }()
        return Button { showOrchestratorPopover.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: orch.reviewPhase == .passed ? "checkmark.shield.fill" : "shield.lefthalf.filled")
                    .font(.system(size: 11, weight: .semibold))
                if !compact {
                    Text(shortText).ui(11, .semibold).lineLimit(1)
                    // ONR-149: the engine this session's review loop decides on.
                    if orch.adversarialReviewEnabled {
                        Text("· \(orch.pinnedEngine.shortName)").ui(11).lineLimit(1)
                    }
                }
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 8).frame(height: 22)
            .background(Capsule().fill(tint.opacity(0.12)))
            .overlay(Capsule().strokeBorder(tint.opacity(0.45), lineWidth: 1))
            .fixedSize()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Review \(shortText), engine \(orch.pinnedEngine.shortName)")
        .help(orch.statusLine.isEmpty ? "Session orchestration & adversarial review loop" : orch.statusLine)
        .popover(isPresented: $showOrchestratorPopover, arrowEdge: .bottom) {
            orchestratorPopover(item: item, orch: orch)
        }
    }

    private func orchestratorPopover(item: BoardItem, orch: SessionOrchestration) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Session Orchestrator").ui(14, .semibold).foregroundStyle(t.text.color)
                Spacer()
                Text(orch.reviewPhase.label)
                    .ui(11, .semibold)
                    .foregroundStyle(orch.reviewPhase == .passed ? t.statusDone.color : orch.reviewPhase == .needsDecision ? t.needsText.color : t.accentText.color)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(t.card.color))
            }
            if orch.adversarialReviewEnabled {
                // ONR-149: which engine decides this session's review loop, and its latest decisions.
                VStack(alignment: .leading, spacing: 4) {
                    Text("ENGINE · \(orch.pinnedEngine.displayName.uppercased())").ui(10, .semibold).foregroundStyle(t.text3.color)
                    if let n = orch.engineNotice { Text(n).ui(11).foregroundStyle(t.needsText.color) }
                    ForEach(Array((orch.engineDecisions ?? []).suffix(4).enumerated()), id: \.offset) { _, d in
                        Text("\(d.event) → \(d.decision): \(d.reason)").ui(11).foregroundStyle(t.text2.color).lineLimit(2)
                    }
                }
            }
            if let why = orch.routingReason, !why.isEmpty {
                Text("Auto-routed: \(why)").ui(11.5).foregroundStyle(t.text2.color)
            }
            if orch.maxSubagents > 0 {
                VStack(alignment: .leading, spacing: 4) {
                    // ONR-19: the roster is a suggestion written into the lead's opening message; One Roof does not
                    // enforce the cap, so say so and show the helper sessions that were really launched.
                    Text("SUGGESTED HELPERS (UP TO \(orch.maxSubagents) · \(orch.allowMeteredSubagents ? "SUBS + METERED API" : "SUBSCRIPTIONS ONLY"))")
                        .ui(10, .semibold).foregroundStyle(t.text3.color)
                    let launched = model.sessionItems.filter { $0.session.parentSessionId == item.id && $0.session.agent.isAgent && !$0.session.tags.contains("review") }
                    Text(launched.isEmpty ? "Launched by the lead: none yet · the cap is advice in the prompt, not enforced"
                         : "Launched by the lead: \(launched.count) · \(launched.map { $0.session.agent.displayName }.joined(separator: ", "))")
                        .ui(11).foregroundStyle(launched.count > orch.maxSubagents ? t.needsText.color : t.text2.color)
                    ForEach(orch.delegationRoster) { slot in
                        HStack(spacing: 6) {
                            AgentBadge(SeatMark(agent: slot.agent, number: 1), size: 14)
                            Text(slot.label).ui(11.5, .medium).foregroundStyle(t.text.color)
                            Spacer()
                            Text(slot.meteredAPI ? "API cap" : "$0 API").ui(10.5).foregroundStyle(t.text3.color)
                        }
                    }
                }
            }
            if orch.adversarialReviewEnabled {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("ADVERSARIAL REVIEW LOOP (\((orch.changeCount ?? 1) > 1 ? "CHANGE \(orch.changeCount ?? 1) · " : "")\(orch.roundsThisChange)/\(orch.roundLimit) PER CHANGE)")
                            .ui(10, .semibold).foregroundStyle(t.text3.color)
                        Spacer()
                        if let rev = orch.reviewerAgent {
                            Text("Reviewer: \(rev.displayName)").ui(11, .medium).foregroundStyle(t.text2.color)
                        }
                    }
                    if orch.rounds.isEmpty {
                        Text("Armed: as soon as \(item.session.agent.displayName) finishes a turn with a diff, One Roof automatically launches \(orch.reviewerAgent?.displayName ?? "a cross-family reviewer") and loops until PASS or round \(orch.roundLimit); every later change is reviewed the same way.")
                            .ui(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                    } else {
                        HStack {
                            Text("\(orch.rounds.count) round\(orch.rounds.count == 1 ? "" : "s")").ui(10.5).foregroundStyle(t.text3.color)
                            Spacer()
                            Button(openRounds.isEmpty ? "Unfold all" : "Fold all") {
                                openRounds = openRounds.isEmpty ? Set(orch.rounds.map(\.round)) : []
                            }
                            .buttonStyle(.plain).ui(11, .semibold).foregroundStyle(t.accentText.color)
                        }
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(orch.rounds) { r in roundRow(r) }
                            }
                        }
                        .frame(maxHeight: 300)
                    }
                    Toggle(isOn: Binding(get: { orch.freshReviewerNext == true }, set: { model.requestFreshReviewer(item, $0) })) {
                        Text("Fresh reviewer next round").ui(11.5).foregroundStyle(t.text2.color)
                    }
                    .toggleStyle(.checkbox)
                    .help("By default the same reviewer continues round after round; tick to open new reviewer sessions for the next round (ONR-44)")
                    HStack(spacing: 8) {
                        Button("Run review now") {
                            model.triggerAdversarialReviewNow(item)
                        }
                        .disabled(orch.reviewPhase == .reviewing)
                        if orch.reviewPhase == .needsDecision {
                            Button("Send findings to coder") {
                                model.sendLatestReviewFindingsToCoder(item)
                            }
                        }
                        if !orch.reviewPhase.isTerminal {
                            Button(orch.reviewPhase == .paused ? "Resume" : "Pause") {
                                model.togglePauseAdversarialReview(item)
                            }
                        }
                        Spacer()
                        Button("Stop") {
                            model.stopAdversarialReview(item)
                            showOrchestratorPopover = false
                        }
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(14)
        .frame(width: 390)
    }

    /// ONR-45 · one review round folded to a line (▸ round · reviewers · verdict); open, its summary and each reviewer.
    private func roundRow(_ r: ReviewRoundRecord) -> some View {
        let open = openRounds.contains(r.round)
        let parts = r.reviewers ?? [ReviewerVerdict(agent: r.reviewerAgent, sessionId: r.reviewerSessionId, verdictPath: "",
                                                    verdict: r.verdict, summary: r.summary)]
        let tint = { (k: ReviewVerdictKind) in k == .pass ? t.statusDone.color : k == .findings ? t.needsText.color : t.text3.color }
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                if open { openRounds.remove(r.round) } else { openRounds.insert(r.round) }
            } label: {
                HStack(spacing: 6) {
                    Text(open ? "▾" : "▸").ui(11).foregroundStyle(t.text3.color)
                    Text((r.change ?? 1) > 1 ? "Change \(r.change ?? 1) · round \(r.changeRound)" : "Round \(r.changeRound)").ui(11.5, .semibold).foregroundStyle(t.text.color)
                    Text(parts.map { $0.agent.displayName }.joined(separator: " + ")).ui(11).foregroundStyle(t.text2.color).lineLimit(1)
                    Spacer()
                    Text(r.verdict.rawValue.uppercased()).ui(10, .bold).foregroundStyle(tint(r.verdict))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Change \(r.change ?? 1), round \(r.changeRound), \(r.verdict.rawValue), " + (open ? "open" : "folded"))
            if open {
                Text(r.summary).ui(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                ForEach(parts) { v in
                    HStack(spacing: 6) {
                        AgentBadge(SeatMark(agent: v.agent, number: 1), size: 13)
                        Text(v.agent.displayName).ui(11, .medium).foregroundStyle(t.text.color)
                        Text(v.verdict.rawValue.uppercased()).ui(10, .bold).foregroundStyle(tint(v.verdict))
                        if let note = v.sessionNote { Text(note).ui(10.5).foregroundStyle(t.text3.color).lineLimit(1) }
                        Spacer()
                        if let rid = v.sessionId, let revItem = model.item(rid) {
                            Button("Open") {
                                showOrchestratorPopover = false
                                win.selectedId = revItem.id
                                model.show(.workspace, in: win)
                            }
                            .buttonStyle(.plain).ui(11, .semibold).foregroundStyle(t.accentText.color)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7).fill(t.card.color))
    }

    private func button(_ title: String, _ symbol: String, icon: Bool, _ sel: Selector, _ help: String, on: Bool = false) -> some View {
        Button { NSApp.sendAction(sel, to: nil, from: nil) } label: {
            Group {
                if icon { Image(systemName: symbol).font(.system(size: 11, weight: .medium)) }
                else { Text(title).ui(11, .medium) }
            }
            .foregroundStyle(on ? t.text.color : t.text2.color).lineLimit(1)
            .padding(.horizontal, 8).frame(height: 22)
            .background(RoundedRectangle(cornerRadius: Radius.button, style: .continuous).fill(on ? t.surface.color : .clear))
            .overlay(RoundedRectangle(cornerRadius: Radius.button, style: .continuous).strokeBorder(t.separator.color))
            .contentShape(Rectangle())
            .fixedSize()
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(title.replacingOccurrences(of: " ✓", with: ", on"))
    }

    /// LAB-2881: a terminal opened from this session: accent pill, ↳ + terminal icon, bold "Shell n" (icon + n when narrow).
    private func shellTab(_ n: Int, on: Bool, compact: Bool, help: String, action: @escaping () -> Void) -> some View {
        let a = t.accent.color
        return Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "arrow.turn.down.right").font(.system(size: 9, weight: .bold)).opacity(0.75)
                Image(systemName: "apple.terminal.fill").font(.system(size: 13, weight: .semibold))
                Text(compact ? "\(n)" : "Shell \(n)").ui(12, .bold)
            }
            .foregroundStyle(on ? t.text.color : t.accentText.color).lineLimit(1)
            .padding(.horizontal, 9).frame(height: 26)
            .background(Capsule().fill(a.opacity(on ? 0.30 : 0.14)))
            .overlay(Capsule().strokeBorder(a.opacity(on ? 0.95 : 0.6), lineWidth: on ? 1.5 : 1))
            .contentShape(Capsule())
            .fixedSize()
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel("Shell \(n), terminal opened from this session" + (on ? ", selected" : ""))
    }

    private func tab(_ title: String, _ k: Tab, pad: CGFloat = 10, on given: Bool? = nil, help: String? = nil, action: @escaping () -> Void) -> some View {
        let on = given ?? (current == k)
        return Button(action: action) {
            Text(title).ui(11.5, on ? .semibold : .regular).foregroundStyle(on ? t.text.color : t.text2.color).lineLimit(1)
                .padding(.horizontal, pad).frame(height: 24)
                .background(Capsule().fill(on ? t.surface.color : .clear))
        }
        .buttonStyle(.plain)
        .help(help ?? "")
        .accessibilityLabel(title + (on ? ", selected" : ""))
    }

    private func openFiles(_ item: BoardItem?) {
        // Back to the file you were on, else the last tab; with none open, the tree and "Pick a file".
        if let p = win.viewerPath, state.tabs.contains(p) { win.show(path: p) }
        else if let last = state.tabs.last { win.show(path: last) }
        else { win.viewerPath = nil; model.show(.editor, in: win) }
        _ = item
    }

    private func openChanges(_ item: BoardItem?) {
        if let item { win.reviewRepo = model.workRepo(item) }
        model.show(.review, in: win)
    }

    private func openSubagents(_ item: BoardItem?) {
        win.traceFocus = item?.id
        win.v2Trace = false   // the tab always opens on the cards
        model.show(.subagents, in: win)
    }
}
