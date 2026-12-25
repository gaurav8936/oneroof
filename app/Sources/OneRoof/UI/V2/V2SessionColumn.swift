import AppKit
import SwiftUI
import OneRoofCore

/// The session column (handover A1.1, A1.8): window switcher · search · filter chips + Group ▾ · rows · dock line.
/// 280 pt at step 1, 250 pt at steps 0 and 2, avatars only (52 pt) at step 3. Rows are today's `SessionRow` with its
/// right-click menu, ••• popover, inline rename, ✕, drag and every row mark, so nothing a 0.5.2.9 row does is lost.
struct V2SessionColumn: View {
    @ObservedObject var model: AppModel
    @ObservedObject var win: WindowState
    let controller: MainWindowController
    /// The column slid over the terminal from the left edge at step 3 (C7.2): always the full list.
    var overlay = false

    var body: some View {
        // LAB-1736: the list is built once and kept. At the Focus lane it waits, hidden, at its last width under the
        // avatars, so a step into or out of Focus neither tears the list down nor builds it again (search, chips,
        // menus, rows: half of a step's main-thread stall), and its text is not measured again at a passing width.
        // LAB-1366 / LAB-1382: a lane dragged wide shows the list (cut off, more of it as it widens).
        StepReader(step: win.step) { step in GeometryReader { g in
            let lane = step.focusStep == .focus && !overlay
            let avatars = lane && (step.focusLaneSettling || !V2Layout.focusLaneShowsList(width: g.size.width))   // LAB-1601
            ZStack(alignment: .topLeading) {
                V2SessionList(model: model, win: win, controller: controller, overlay: overlay)
                    .keptLaidOut(hidden: avatars, minWidth: 200, room: g.size.width)
                if avatars {
                    V2AvatarColumn(model: model, win: win, controller: controller)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
        } }
        .themed(model.themes.sidebar, scale: win.textScale)
    }
}

/// The dock's one-line summary under the list at step 1, while the dock is folded. LAB-1736: it alone follows the step
/// (and the dock), so a step does not redraw the list.
private struct V2DockLineSlot: View {
    @ObservedObject var model: AppModel
    @ObservedObject var step: WindowStep
    @ObservedObject var controller: MainWindowController
    var body: some View {
        if step.focusStep == .sessions && controller.v2DockFolded {
            Hairline()
            V2DockLine(model: model, controller: controller)
        }
    }
}

/// LAB-1736 · a heavy panel kept alive while a step hides it: laid out at the last width it was shown at and clipped,
/// so hiding and showing it neither rebuilds it nor measures its text again. Below `minWidth` (a split item passing
/// through a narrow width, an edge tab) it keeps that width too. Never shown yet and hidden: not built at all.
struct KeptLaidOut: ViewModifier {
    let hidden: Bool
    let minWidth: CGFloat
    let room: CGFloat
    @State private var shownWidth: CGFloat = 0

    func body(content: Content) -> some View {
        let showable = !hidden && room >= minWidth
        let width: CGFloat? = showable ? nil : (shownWidth > 0 ? shownWidth : nil)
        if showable || shownWidth > 0 {
            content
                .frame(width: width)
                // The container's width, never the kept one: a wider child would widen the stack it sits in, and the
                // edge tab or avatars beside it with it.
                .frame(width: max(0, room), alignment: .topLeading)
                .frame(maxHeight: .infinity, alignment: .top)
                .clipped()
                .opacity(hidden ? 0 : 1)
                .allowsHitTesting(!hidden)
                .accessibilityHidden(hidden)
                .onAppear { if showable { shownWidth = room } }
                .onChange(of: room) { _, w in if !hidden && w >= minWidth { shownWidth = w } }
                .onChange(of: hidden) { _, h in if !h && room >= minWidth { shownWidth = room } }
        }
    }
}

extension View {
    func keptLaidOut(hidden: Bool, minWidth: CGFloat, room: CGFloat) -> some View {
        modifier(KeptLaidOut(hidden: hidden, minWidth: minWidth, room: room))
    }
}

private struct V2SessionList: View {
    /// LAB-1338: captions, feed, chapters and subagents redraw this view (they left AppModel).
    @ObservedObject var engineState = EngineState.shared
    @Environment(\.theme) private var t
    @ObservedObject var model: AppModel
    @ObservedObject var win: WindowState
    let controller: MainWindowController
    let overlay: Bool
    @State private var popoverFor: String?
    @State private var showAllExited = false
    /// ONR-66 (owner 12-15, option D): a parent's reviewers show under it on a tree. ONR-109 (owner 12-17): they are
    /// the card's Companions group, closed by default; opening that group shows the tree (remembered per session).
    @AppStorage("v2SessionAgentGroupsOpen") private var groupsOpenRaw = ""
    private func companionsOpen(_ parents: Set<String>) -> Set<String> {
        let open = SessionAgentGroups.decodeOpen(groupsOpenRaw)
        return parents.filter { open.contains(SessionAgentGroupsView.key("card", $0, .companions)) }
    }
    /// Parents in `rows` with reviewers listed under them.
    private func reviewParents(_ rows: [BoardItem], listed: Set<String>) -> Set<String> {
        Set(rows.filter { ReviewFold.isReview($0.session) }.compactMap(\.session.parentSessionId)).intersection(listed)
    }
    @FocusState private var searchFocused: Bool

    /// Exited rows shown before "+ n more ›" (A1.1 shows four).
    private let exitedShown = 4

    var body: some View {
        let now = Date()
        let groups = model.groups(in: win)
        let terms = model.terminals(in: win)
        let kids = model.sessionKids()   // ONR-109: every session by parent, once per draw
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                switcher
                scope
                search
                chips
                HStack {
                    groupMenu
                    Spacer()
                }
            }
            .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 6)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1, pinnedViews: [.sectionHeaders]) {
                    if win.statusFilter == .exited, !groups.isEmpty {
                        Button("Remove all exited (they stay in All sessions)") { model.removeExited() }
                            .buttonStyle(.link).ui(12).padding(.horizontal, 8).padding(.vertical, 6)
                    }
                    ForEach(groups) { g in
                        let exited = g.title == SessionStatus.exited.label
                        // The selected session always shows, even past the cap (1.8.1: it vanished behind "+ n more").
                        let rows = exited && !showAllExited
                            ? V2Layout.cappedRows(g.items, cap: exitedShown, id: \.id, keep: Set([win.selectedId].compactMap { $0 }))
                            : g.items
                        // LAB-2490: inside Active, a small heading where Parked and Shipped begin (only when there are
                        // two tiers or more); parked rows are dimmed a little.
                        let tiers = g.title == "Active" ? Board.activeTiers(rows) : [:]
                        let tiered = Set(tiers.values).count > 1
                        Section {
                            // ONR-45: each parent's review sessions fold to one line under it.
                            let index = Dictionary(rows.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
                            let listed = Set(rows.map(\.id))   // ONR-55 review R1 #4
                            let parents = reviewParents(rows, listed: listed)
                            ForEach(ReviewFold.entries(rows, expanded: companionsOpen(parents))) { entry in
                                switch entry {
                                case .row(let item) where ReviewFold.isReview(item.session) && parents.contains(item.session.parentSessionId ?? ""):
                                    EmptyView()   // ONR-66: drawn by its parent's tree
                                case .row(let item):
                                    let n = index[item.id] ?? 0
                                    let tier = tiers[item.id] ?? .now
                                    if tiered, n == 0 || tiers[rows[n - 1].id] != tier { tierHeader(tier, count: tiers.values.filter { $0 == tier }.count) }
                                    row(item, now: now, tabs: terms.tabs[item.id]?.count ?? 0, listed: listed, kids: kids,
                                        reviewers: ReviewFold.sectionReviewers(of: item.id, in: rows)).opacity(item.status == .exited ? 0.6 : tier == .parked ? 0.72 : 1)
                                case .reviews:
                                    EmptyView()   // ONR-109 tree (owner 12-17): reviewers live in the card's Companions group
                                }
                            }
                            if exited && !showAllExited && g.items.count > rows.count {
                                Button { showAllExited = true } label: {
                                    Text("+ \(g.items.count - rows.count) more ›").ui(11.5).foregroundStyle(t.text2.color)
                                }
                                .buttonStyle(.plain).padding(.horizontal, 8).padding(.vertical, 6)
                            }
                        } header: { groupHeader(g) }
                    }
                    if groups.isEmpty { empty }
                    olderLink
                    if !terms.tray.isEmpty { terminalTray(terms.tray, now: now) }
                }
                .padding(.horizontal, 6).padding(.bottom, 8)
            }
            if !overlay { V2DockLineSlot(model: model, step: win.step, controller: controller) }
        }
        .background(t.sidebar.color)
    }

    // MARK: Top

    /// LAB-1530 · "This window · All sessions": the catalog is this list without the "this window, live or recent" limit,
    /// so it opens from here (owner, 10-28). All sessions shows the catalog in the centre; ⌃⌘O does the same.
    private var scope: some View {
        Picker("Sessions", selection: Binding(get: { win.centre == .catalog ? 1 : 0 },
                                               set: { model.show($0 == 1 ? .catalog : .workspace, in: win) })) {
            Text("This window").tag(0)
            Text("All sessions").tag(1)
        }
        .pickerStyle(.segmented).labelsHidden()
        .accessibilityLabel("Show this window's sessions or all sessions")
        .help("All sessions: every session from every window, by repo, with Resume (⌃⌘O)")
    }

    /// LAB-1530 · where the history went: sessions that ended over a day ago left this list (LAB-1514).
    @ViewBuilder private var olderLink: some View {
        let older = model.items(in: win).filter { model.isOldHistory($0) }.count
        if older > 0 {
            Button { model.show(.catalog, in: win) } label: {
                Text("\(older) older session\(older == 1 ? "" : "s") → All sessions").ui(11.5).foregroundStyle(t.accentText.color)
            }
            .buttonStyle(.plain).padding(.horizontal, 8).padding(.vertical, 8)
            .accessibilityLabel("\(older) older sessions, open All sessions")
        }
    }

    /// "● Blogs & Public Presence   1 of 3 ▾": the window switcher (A10.4 right menu).
    private var switcher: some View {
        let accent = WindowAccent(named: win.colour, on: t)
        let (n, all) = controller.position
        return Button { controller.v2ShowWindowMenu() } label: {
            HStack(spacing: 6) {
                Circle().fill((accent?.ink ?? t.text3).color).frame(width: 8, height: 8)
                Text(win.name).ui(12.5, .semibold).foregroundStyle(t.text.color).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                Text("\(n) of \(all) ▾").ui(11).foregroundStyle(t.text3.color).fixedSize()
            }
            .padding(.horizontal, 10).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(t.surface.color))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(t.separator.color, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("This window is \u{201C}\(win.name)\u{201D}: switch windows, rename it, give it a colour")
        .accessibilityLabel("Window \(win.name), \(n) of \(all)")
    }

    /// "Search, or ask how do I… ⌘K". Typing filters the list (today's filter field); Return or ⌘K opens Search.
    private var search: some View {
        HStack(spacing: 6) {
            TextField("Search, or ask how do I…", text: $win.filter)
                .textFieldStyle(.plain).ui(12).foregroundStyle(t.text.color)
                .focused($searchFocused)
                .onSubmit { controller.v2OpenSearch(query: win.filter) }
            if !win.filter.isEmpty {
                Button { win.filter = "" } label: { Text("✕").ui(10).foregroundStyle(t.text3.color) }
                    .buttonStyle(.plain).accessibilityLabel("Clear filter")
            }
            Button { controller.v2OpenSearch(query: win.filter) } label: { Text("⌘K").ui(10.5).foregroundStyle(t.text3.color) }
                .buttonStyle(.plain).help("Search sessions, files, docs, tickets and Learn (⌘K)")
        }
        .padding(.horizontal, 9).frame(height: 28)
        .background(RoundedRectangle(cornerRadius: Radius.field, style: .continuous).fill(t.control.color))
    }

    /// All 16 · Need you 0 · Active 7 · Exited 9 (selected chip filled).
    private var chips: some View {
        let list = model.terminals(in: win).sessions   // LAB-2517: terminals are not counted
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) { chipButtons(list) }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) { chipButtons(list, Array(StatusChip.allCases.prefix(3))) }
                HStack(spacing: 4) { chipButtons(list, [.exited]) }
            }
        }
    }

    @ViewBuilder private func chipButtons(_ list: [BoardItem], _ chips: [StatusChip] = StatusChip.allCases) -> some View {
        ForEach(chips, id: \.self) { c in
            let n = list.filter { c.matches($0) }.count
            let on = (win.statusFilter ?? .all) == c
            Button { win.statusFilter = (on || c == .all) ? nil : c } label: {
                Text(Self.chipLabel(c, n)).ui(11, .semibold)
                    .foregroundStyle(on ? t.onAccent.color : (c == .needs && n > 0 ? t.needsText.color : t.text2.color))
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 8).frame(height: 22)
                    .background(Capsule().fill(on ? t.accent.color : t.surface.color))   // LAB-2139: t.text is light in dark looks
            }
            .buttonStyle(.plain)
            .help(c.meaning)
            .accessibilityLabel(Self.chipLabel(c, n) + (on ? ", showing" : ""))
        }
    }

    static func chipLabel(_ c: StatusChip, _ n: Int) -> String {
        switch c { case .all: return "All \(n)"; case .needs: return "Need you \(n)"; case .active: return "Active \(n)"; case .exited: return "Exited \(n)" }
    }

    /// "Status ▾": Group sessions by Status, Repo, Project, Agent, Account, Folder (⌘1–⌘6, unchanged).
    private var groupMenu: some View {
        Menu {
            ForEach(Array(Grouping.allCases.enumerated()), id: \.element) { i, g in
                Button("\(g.label)  ⌘\(i + 1)") { model.grouping = g }
            }
        } label: {
            Text("\(model.grouping.label) ▾").ui(11).foregroundStyle(t.text2.color)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("Group sessions by (⌘1–⌘6)")
    }

    // MARK: Rows

    private func closeAction(_ item: BoardItem) -> (() -> Void)? {
        if item.liveAgent != nil { return { model.confirmClose(item) } }
        return item.adopted ? nil : { model.delete(item) }
    }

    /// LAB-2517 · the Terminals tray under the list: plain shells opened on their own, one compact line each, collapsed
    /// by default (they are throwaway; an exited one disappears). Terminals opened from a session are its tabs instead.
    @AppStorage("v2TerminalTrayOpen") private var trayOpen = false

    private func terminalTray(_ list: [BoardItem], now: Date) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Button { trayOpen.toggle() } label: {
                HStack(spacing: 4) {
                    Image(systemName: trayOpen ? "chevron.down" : "chevron.right").font(.system(size: 8, weight: .bold))
                    Text("TERMINALS · \(list.count)").ui(10, .bold).tracking(0.6)
                    Spacer()
                }
                .foregroundStyle(t.text3.color).padding(.horizontal, 8).padding(.vertical, 6).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Terminals opened on their own (⌘T). A terminal opened from a session is a tab of that session.")
            if trayOpen {
                ForEach(list) { item in
                    let on = win.selectedId == item.id
                    HStack(spacing: 6) {
                        Text(">_").ui(10.5, .bold).foregroundStyle(t.text3.color)
                        Text(item.session.name).ui(11.5, on ? .semibold : .regular).foregroundStyle(t.text.color).lineLimit(1)
                        Text(item.repoLabel).ui(10.5).foregroundStyle(t.text3.color).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        if let close = closeAction(item) {
                            Button(action: close) { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(t.text3.color) }
                                .buttonStyle(.plain).help("Close this terminal")
                        }
                    }
                    .padding(.horizontal, 8).frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? t.surface.color : .clear))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        win.selectedId = item.id
                        controller.v2Open(.sessions)
                        if overlay { controller.v2HideEdgeReveal() }
                    }
                    .contextMenu { SessionContextMenu(model: model, item: item, win: win, editStickers: { popoverFor = item.id }) }
                    .id(item.id)
                }
            }
        }
        .padding(.top, 6)
    }

    /// ONR-66 (option D) · the parent's reviewers on a tree line under it: each a normal row with a REVIEWER tag and
    /// its own state (working · PASS · FINDINGS n · no answer), no round counter.
    private func reviewTree(parent: String, items: [BoardItem], now: Date) -> some View {
        let orch = model.item(parent)?.session.orchestration
        return VStack(alignment: .leading, spacing: 4) {
            ForEach(items) { rev in
                HStack(spacing: 0) {
                    Rectangle().fill(t.text3.color.opacity(0.55)).frame(width: 10, height: 2)
                    VStack(alignment: .leading, spacing: 3) {
                        row(rev, now: now)
                        // ONR-66: the REVIEWER tag and the reviewer's state on their own line under the row. Never wrapped:
                        // when the column is narrow they shorten to R · F17 / ✓ / 4m (owner 12-15).
                        let st = ReviewHold.state(of: rev.id, in: orch, now: now)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 6) { reviewerTag("REVIEWER"); reviewerBadge(st, compact: false) }
                            HStack(spacing: 4) { reviewerTag("R"); reviewerBadge(st, compact: true) }
                        }
                        .padding(.leading, 50).padding(.bottom, 4)
                    }
                }
            }
        }
        .padding(.leading, 2)
        .overlay(alignment: .leading) { Rectangle().fill(t.text3.color.opacity(0.55)).frame(width: 2).padding(.vertical, 2) }
        .padding(.leading, 26)
        .padding(.bottom, 4)
    }

    /// ONR-109 · the card's agent groups (Companions · Subagents · Helpers · Background), closed by default. The
    /// Companions group replaces ONR-66's "▾ N reviewers" pill: open, the same reviewer tree shows under the card.
    private func agentGroups(_ item: BoardItem, reviewers: [BoardItem], kids: [String: [BoardItem]], now: Date) -> AnyView? {
        guard !Board.isTerminal(item.session) else { return nil }
        let orch = item.session.orchestration
        let companions = reviewers.map { r in
            // "Reviewer · Codex: <lead's name>" → "Reviewer · Codex"; the second line says what it is doing now.
            SessionAgentGroups.CompanionInput(id: r.id, title: String(r.session.name.split(separator: ":", maxSplits: 1).first ?? Substring(r.session.name)),
                                              agent: r.session.agent,
                                              status: CompanionStatus.from(ReviewHold.state(of: r.id, in: orch, now: now)),
                                              detail: model.caption(for: r).text, sessionId: r.id,
                                              startedAt: r.session.launchedAt)   // ONR-114: the row's age
        }
        let groups = model.agentGroups(for: item, companions: companions, kids: kids)
        guard !groups.isEmpty else { return nil }
        return AnyView(SessionAgentGroupsView(groups: groups, place: "card", sessionId: item.id,
                                              compact: true, tree: true,
                                              info: { m, g in model.traceInfo(lead: item, member: m, group: g) }) { target in
            model.openAgentGroupTarget(target, in: win)
            controller.v2Open(.sessions)
            if overlay { controller.v2HideEdgeReveal() }
        })
    }

    private func reviewerTag(_ text: String) -> some View {
        Text(text).ui(9.5, .bold).tracking(0.5).lineLimit(1).fixedSize()
            .foregroundStyle(t.card.color)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(t.accentText.color))
            .accessibilityLabel("Reviewer")
            .help("Reviewer: an adversarial review session of the session above")
    }

    /// ONR-66 · a reviewer's state: full ("FINDINGS · 17") or, in a narrow column, compact ("F17"); one line always.
    @ViewBuilder private func reviewerBadge(_ st: ReviewHold.ReviewerState, compact: Bool) -> some View {
        let (full, short, colour): (String, String, Color) = {
            switch st {
            case .working(let s): return ("reviewing \(ReviewHold.elapsedLabel(s))", ReviewHold.elapsedLabel(s), t.accentText.color)
            case .pass: return ("PASS", "✓", t.statusDone.color)
            case .findings(let n): return ("FINDINGS · \(n)", "F\(n)", t.needsText.color)
            case .notAnswered: return ("no answer", "–", t.text2.color)
            case .idle: return ("", "", t.text3.color)
            }
        }()
        if !full.isEmpty {
            Text(compact ? short : full).ui(10.5, .bold).lineLimit(1).fixedSize()
                .foregroundStyle(colour)
                .padding(.horizontal, compact ? 5 : 7).padding(.vertical, 2)
                .background(Capsule().fill(colour.opacity(0.14)))
                .overlay(Capsule().strokeBorder(colour.opacity(0.5), lineWidth: 1))
                .help(full)
                .accessibilityLabel("Review state: \(full)")
        }
    }

    private func row(_ item: BoardItem, now: Date, tabs: Int = 0, listed: Set<String> = [], kids: [String: [BoardItem]]? = nil,
                     reviewers: [BoardItem] = []) -> some View {
        // LAB-2517: the row stays selected while one of its terminal tabs is in front.
        let sel = win.selectedId == item.id || (win.selectedId.flatMap { model.item($0) }?.session.parentSessionId == item.id)
        return SessionRow(row: model.rowData(item, now: now), density: .full, selected: sel, ring: t.sidebar,
                   onRename: { model.rename(item, $0) }, onClose: closeAction(item),
                   closeHelp: item.liveAgent != nil ? "Close session (asks first)" : "Remove from this list: it stays in All sessions (⇧⌘T brings it back)",
                   footer: kids.flatMap { agentGroups(item, reviewers: reviewers, kids: $0, now: now) },
                   info: { model.traceInfo(lead: item) })
            .modifier(RunTerminalIndent(isRun: ReviewFold.isIndented(parentId: item.session.parentSessionId, listed: listed), colour: t.text2.color))
            .overlay(alignment: .bottomTrailing) {
                if tabs > 0 {   // LAB-2517: this session's terminals (its tabs)
                    // LAB-2881: the same accent pill as the session's Shell tabs, big enough to see at a glance.
                    HStack(spacing: 3) {
                        Image(systemName: "apple.terminal.fill").font(.system(size: 10.5, weight: .semibold))
                        Text("\(tabs)").ui(11, .bold)
                    }
                    .foregroundStyle(t.accentText.color)
                    .padding(.horizontal, 6).frame(height: 19)
                    .background(Capsule().fill(t.accent.color.opacity(0.14)))
                    .overlay(Capsule().strokeBorder(t.accent.color.opacity(0.6), lineWidth: 1)).padding(6)
                        .help("\(tabs) terminal\(tabs == 1 ? "" : "s") opened from this session: tabs above its terminal")
                }
            }
            .onTapGesture {
                win.selectedId = item.id
                controller.v2Open(.sessions)
                if overlay { controller.v2HideEdgeReveal() }
            }
            .contextMenu { SessionContextMenu(model: model, item: item, win: win, editStickers: { popoverFor = item.id }) }
            .popover(isPresented: Binding(get: { popoverFor == item.id }, set: { if !$0 { popoverFor = nil } }), arrowEdge: .trailing) {
                SessionPopover(item: item, model: model, close: { popoverFor = nil }, rename: {
                    popoverFor = nil
                    win.selectedId = item.id
                    DispatchQueue.main.async { NSApp.sendAction(#selector(AppDelegate.renameSelected(_:)), to: nil, from: nil) }
                }, attachIssue: {
                    popoverFor = nil
                    win.selectedId = item.id
                    DispatchQueue.main.async { NSApp.sendAction(#selector(AppDelegate.attachIssueToSelected(_:)), to: nil, from: nil) }
                })
                .themed(model.themes.sidebar)
            }
            .onDrag { NSItemProvider(object: ("oneroof-session:" + item.id) as NSString) }
            .id(item.id)
    }

    private func tierHeader(_ tier: ActiveTier, count: Int) -> some View {
        Text(tier.title + " · \(count)").ui(10.5, .semibold).foregroundStyle(t.text3.color)
            .padding(.horizontal, 10).padding(.top, tier == .now ? 2 : 10).padding(.bottom, 2)
            .help(tier == .parked ? "Alive, not now: sessions with the Parked sticker. Remove the sticker to bring one back up."
                  : tier == .shipped ? "Done: sessions with the Shipped sticker, kept open for follow-ups." : "The work in hand.")
    }

    private func groupHeader(_ g: BoardGroup) -> some View {
        HStack(spacing: 4) {
            Text(g.title.uppercased() + " · \(g.items.count)").ui(10.5, .bold).tracking(0.4).foregroundStyle(t.text3.color).lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 8).padding(.top, 12).padding(.bottom, 4)
        .background(t.sidebar.color)
        .help(g.title == "Active" ? SessionStatus.activeMeaning : SessionStatus.allCases.first { $0.label == g.title }?.meaning ?? "")
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6) {
            if win.statusFilter != nil || !win.filter.isEmpty {
                Text("Nothing matches the filter").ui(13, .semibold).foregroundStyle(t.text.color)
                Button("Show all \(model.items(in: win).count) sessions") { win.statusFilter = nil; win.filter = "" }
                    .buttonStyle(.link).ui(12)
            } else {
                Text("No sessions in \(win.name)").ui(13, .semibold).foregroundStyle(t.text.color)
                Text("Press ⌘N for a new session. Agents you start in a One Roof terminal show up here too.")
                    .ui(12).foregroundStyle(t.text2.color)
            }
        }
        .padding(12)
    }
}

/// Step 3 (A1.4): 52 pt of avatars; the waiting one carries the Needs you badge; the selected one a blue ring, the
/// session that claimed the open file an outer ring in its colour (today's narrow rail).
/// LAB-1302: only sessions that are running show here (exited, parked and not-yet-started ones looked exactly like
/// running agents, so 22 avatars stood for 7 live sessions); the selected one stays, dimmed if it has ended. The rest
/// are one "+N" button at the foot that opens the full list.
struct V2AvatarColumn: View {
    /// LAB-1338: captions, feed, chapters and subagents redraw this view (they left AppModel).
    @ObservedObject var engineState = EngineState.shared
    @Environment(\.theme) private var t
    @ObservedObject var model: AppModel
    @ObservedObject var win: WindowState
    let controller: MainWindowController

    var body: some View {
        let claimer = win.viewerPath.flatMap { model.fileClaims.claim(for: $0)?.sessionId }
        let all = model.items(in: win)
        let shown = all.filter { $0.status.isLive || $0.id == win.selectedId }
        let rest = all.count - shown.count
        ScrollView {
            VStack(spacing: 8) {
                ForEach(shown) { i in
                    let mark = SeatMark(agent: i.session.agent, account: i.account ?? i.session.account)
                    Button { win.selectedId = i.id; controller.v2Open(.sessions) } label: {
                        AgentBadge(mark, size: 30, status: i.status, ring: t.sidebar)
                            .padding(3)
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(i.id == claimer ? mark.fill.color : (i.id == win.selectedId ? t.accent.color : .clear), lineWidth: 2))
                            .overlay(alignment: .topTrailing) {
                                if i.status == .needsYou { Circle().fill(t.statusColor(.needsYou).color).frame(width: 9, height: 9).offset(x: 1, y: -1) }
                            }
                    }
                    .buttonStyle(.plain)
                    .help(i.session.name + " · " + model.caption(for: i).text)
                    .accessibilityLabel(i.session.name + (i.status == .needsYou ? ", needs you" : ""))
                    .contextMenu { SessionContextMenu(model: model, item: i, win: win, editStickers: nil) }
                    .opacity(i.status.isLive ? 1 : 0.45)
                }
                if rest > 0 {
                    // LAB-1366: widens the lane to the full list (v2Open(.sessions) did nothing at Focus in Sessions).
                    Button { controller.v2SetFocusLane(250) } label: {
                        Text("+\(rest)").ui(11, .semibold).foregroundStyle(t.text2.color)
                            .frame(width: 36, height: 24)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(t.surface.color))
                    }
                    .buttonStyle(.plain)
                    .help("\(rest) more not running (exited, parked or not started): open the session list")
                    .accessibilityLabel("\(rest) more sessions not running, open the session list")
                }
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
        }
        .background(t.sidebar.color)
    }

}
