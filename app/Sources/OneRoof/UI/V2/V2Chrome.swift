import AppKit
import SwiftUI
import OneRoofCore

// One Roof 1.x window chrome (handover A1, shared/NAVIGATION.md, FOCUS_LADDER.md): the places rail and icon row, the
// status dock in its three forms, and the small pieces they share. Colours come only from the panel's theme tokens.

// MARK: Places

extension Place {
    /// The 0.5 centre view a place opens until its own v2 screen lands (M4 redraws Home, Needs you, Work, Machine,
    /// Loops; Learn stays today's Learn in the v2 frame). Nothing that works today is lost in the meantime.
    var centre: CentreView {
        switch self {
        case .home: return .overview
        case .needsYou: return .decisions
        case .sessions: return .workspace
        case .work: return .work
        case .intake: return .intake   // LAB-2452: planned
        case .tools: return .tools     // 2.2.0 (LAB-2982)
        case .agents: return .agents   // LAB-2332: planned
        case .factory: return .factory
        case .loops: return .loops
        case .trace: return .history   // LAB-2332: Trace holds History (the centre keeps its stored name)
        case .machine: return .resources
        case .evals: return .evals
        case .train: return .train
        case .ship: return .ship
        case .emulator: return .emulator
        case .trials: return .trials   // Trials T1a (QA since LAB-3007)
        case .experiments: return .experiments   // LAB-3007
        case .learn: return .learn
        }
    }
}

extension CentreView {
    /// The place a centre view belongs to (menus such as ⇧⌘L Overview or ⌘B Board still open their view; the rail
    /// follows). Views of a session (editor, review, subagents, objective) stay in the place you were in.
    var place: Place? {
        switch self {
        case .workspace, .catalog: return .sessions   // LAB-1509: the catalog belongs to Sessions
        case .overview: return .home
        case .decisions: return .needsYou
        case .work, .board: return .work
        case .resources: return .machine
        case .loops: return .loops
        case .learn: return .learn
        case .evals: return .evals
        case .history: return .trace   // LAB-2044; LAB-2332: inside Trace
        case .intake: return .intake
        case .tools: return .tools
        case .agents: return .agents
        case .factory: return .factory
        case .train: return .train
        case .ship: return .ship
        case .emulator: return .emulator
        case .trials: return .trials
        case .experiments: return .experiments
        case .subagents, .objective, .editor, .review, .web: return nil
        }
    }
}

/// Live counts the chrome shows (needs you, tonight), shared by the rail, the icon row, the avatars and the dock.
enum V2Counts {
    @MainActor static func needsYou(_ model: AppModel) -> Int {
        model.needsYouBadge   // LAB-1933
    }
    /// LAB-2112: something critical waits (an agent blocked until you act): the badge turns red.
    @MainActor static func critical(_ model: AppModel) -> Bool {
        model.openDecisions.contains { InboxUrgency.of($0) == .critical } || model.loopInbox.contains { InboxTier.of($0) == .p0 }   // LAB-2338: staged loop output is never red
    }
    /// LAB-2286 · the Loops place's badge: what loops need from you, one per decision (the same number as the
    /// landing's "need you" chip and the Inbox's loop items).
    @MainActor static func loops(_ model: AppModel) -> Int { LoopInboxState.shared.needsCount }
    @MainActor static func tonight(_ model: AppModel) -> Int {
        model.scheduleRecords.values.filter { if case .tonight = $0.schedule { return true }; if case .nightly = $0.schedule { return true }; return false }.count
    }
}

/// The 66 pt place rail (steps 0 and 2): icon + label per place, the Inbox badged. LAB-2452 (owner 2026-12-03): the
/// places sit in labelled groups, WORK · BUILD · RUN · SANDBOX, each on its own shaded tray (LAB-2838) with a wider gap
/// between groups; Learn and Settings share the foot. At step 2 the agent consumption card sits above the foot instead
/// of a dock. LAB-2331/2332: the places spread out to fill the rail (`V2Layout.Rail.fit`); a short window tightens them
/// and, last, scrolls them, so the foot always shows. LAB-3017: the card is pinned above Settings and never squeezed;
/// the places scroll behind its top edge, a soft fade showing that more is hidden.
struct V2Rail: View {
    @Environment(\.theme) private var t
    @ObservedObject var model: AppModel
    @ObservedObject var win: WindowState
    let controller: MainWindowController

    var body: some View {
        GeometryReader { rail in
            VStack(spacing: 0) {
                GeometryReader { geo in
                    let fit = V2Layout.Rail.fit(available: geo.size.height)
                    if fit.scrolls {
                        V2RailScroller(viewport: geo.size.height) { places(fit) }
                    } else {
                        places(fit).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    }
                }
                .padding(.top, V2Layout.Rail.top)
                .overlay { closeCatcher }
                Spacer(minLength: 8).frame(maxHeight: 8)
                StepReader(step: win.step) { s in   // LAB-1736: only this part follows the step
                    if s.focusStep == .wide {
                        // LAB-3017: the card, pinned; a click opens every seat above it (the panel draws over the places).
                        V2RailConsumptionCard(model: model, win: win, limit: RailConsumption.compactLimit(railHeight: rail.size.height),
                                              cap: max(160, rail.size.height * 0.78)) { controller.v2OpenSettings(tab: 2) }
                            .padding(.horizontal, V2Layout.Rail.trayInset).padding(.bottom, 6)
                            .zIndex(1)
                    }
                }
                .zIndex(1)
                foot.overlay { closeCatcher }
            }
            .padding(.bottom, V2Layout.Rail.bottom)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(t.control.color)
    }

    /// LAB-3017 + LAB-3134: while the usage card is expanded, dull the rest of the rail without compressing any rail
    /// icons; clicking anywhere on the dimmed rail closes the card.
    @ViewBuilder private var closeCatcher: some View {
        if win.railCardOpen && win.focusStep == .wide {
            (t.isDark ? Color.black.opacity(0.48) : Color.black.opacity(0.24))
                .contentShape(Rectangle())
                .onTapGesture {
                    if Motion.reduce { win.railCardOpen = false } else { withAnimation(.easeOut(duration: 0.12)) { win.railCardOpen = false } }
                }
                .accessibilityHidden(true)
        }
    }

    /// LAB-2452: the foot: Learn (a place) over Settings, under a hairline, so the course and the app's settings sit
    /// together, apart from the work.
    private var foot: some View {
        VStack(spacing: V2Layout.Rail.footGap) {
            ForEach(PlaceGroup.foot.places) { p in
                V2PlaceButton(place: p, selected: win.place == p && !controller.v2OnPage, badge: V2Counts.badge(p, model), labelled: true,
                              height: V2Layout.Rail.foot) { controller.v2Open(p) }
            }
            Button { controller.v2OpenSettings(tab: 0) } label: {   // LAB-2040: Settings, not only the look
                VStack(spacing: 2) {
                    Image(systemName: "gearshape").font(.system(size: min(V2Layout.Rail.icon, V2Layout.Rail.iconFrame(button: V2Layout.Rail.foot) - 3), weight: .medium))
                        .foregroundStyle(t.accentText.color).frame(height: V2Layout.Rail.iconFrame(button: V2Layout.Rail.foot))   // LAB-2002: as the places above
                    Text("Settings").ui(10.5).lineLimit(1).minimumScaleFactor(0.8)
                }
                .foregroundStyle(t.text2.color)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: V2Layout.Rail.foot, maxHeight: V2Layout.Rail.foot)
                .padding(.horizontal, 3).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(V2RailTray(depth: 0))   // LAB-2837: Settings on its own small tray, not under a stray hairline
            .padding(.horizontal, V2Layout.Rail.trayInset)
            .help("Settings: agents, seats, appearance and looks, notifications, shortcuts (⌘,)")
            .accessibilityLabel("Settings")
        }
    }

    private func places(_ fit: V2Layout.Rail.Fit) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(PlaceGroup.labelled.enumerated()), id: \.element) { i, g in
                VStack(spacing: 0) {
                    V2RailGroupLabel(group: g).padding(.bottom, V2Layout.Rail.labelGap)
                    VStack(spacing: fit.gap) {
                        ForEach(g.places) { p in
                            V2PlaceButton(place: p, selected: win.place == p && !controller.v2OnPage, badge: V2Counts.badge(p, model), critical: p == .needsYou && V2Counts.critical(model),
                                          labelled: true, height: fit.button) { controller.v2Open(p) }
                        }
                    }
                }
                // LAB-2838 (owner pick A, 2026-12-07): each group on its own shaded tray, a deeper tint per group
                // (Work → Build → Run → Sandbox); the Sandbox tray replaces D10's line below Ship.
                .padding(.top, V2Layout.Rail.trayTop).padding(.bottom, V2Layout.Rail.trayBottom)
                .background(V2RailTray(depth: i))
                .padding(.horizontal, V2Layout.Rail.trayInset)
                .padding(.top, i > 0 ? fit.groupGap : 0)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("\(g.label?.capitalized ?? ""): \(g.purpose)")
            }
        }
    }
}

/// LAB-3017 · the places when the rail is too short for them: a vertical scroll that runs behind the consumption
/// card's top edge, a soft fade at the top and the bottom while more places are hidden there. The fades follow two
/// booleans (`onGeometryChange` reports only their changes), so a scroll redraws nothing else.
struct V2RailScroller<Content: View>: View {
    @Environment(\.theme) private var t
    let viewport: CGFloat
    @ViewBuilder let content: () -> Content
    @State private var hidden = Hidden()
    struct Hidden: Equatable { var above = false; var below = false }
    static var fade: CGFloat { 16 }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            content()
                .onGeometryChange(for: Hidden.self) { g in
                    let f = g.frame(in: .named("v2RailScroll"))
                    return Hidden(above: f.minY < -1, below: f.maxY > viewport + 1)
                } action: { hidden = $0 }
        }
        .coordinateSpace(name: "v2RailScroll")
        .overlay(alignment: .top) {
            LinearGradient(colors: [t.control.color, t.control.color.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: Self.fade).opacity(hidden.above ? 1 : 0).allowsHitTesting(false)
        }
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [t.control.color.opacity(0), t.control.color], startPoint: .top, endPoint: .bottom)
                .frame(height: Self.fade).opacity(hidden.below ? 1 : 0).allowsHitTesting(false)
        }
    }
}

/// LAB-2838 · a rail group's label: small caps in the tray's top-left corner (was "— BUILD —" between hairlines,
/// which SANDBOX was too wide for). Hover says what the group is for.
struct V2RailGroupLabel: View {
    @Environment(\.theme) private var t
    let group: PlaceGroup

    var body: some View {
        Text(group.label ?? "").ui(10, .bold).tracking(0.5).foregroundStyle(t.text2.color).lineLimit(1).fixedSize()
            .frame(maxWidth: .infinity, alignment: .center)   // owner 7 Dec: centred like the places under it
            .frame(height: V2Layout.Rail.label)
            .help("\(group.label?.capitalized ?? "") · \(group.purpose.lowercased())")
            .accessibilityAddTraits(.isHeader)
    }
}

/// LAB-2838 · the shaded tray behind a rail group (and Settings): the theme's surface laid over the rail, tinted a
/// little more with the accent at each depth, with a soft shadow, so the groups read apart in every look.
struct V2RailTray: View {
    @Environment(\.theme) private var t
    let depth: Int

    var body: some View {
        let r = RoundedRectangle(cornerRadius: V2Layout.Rail.trayRadius, style: .continuous)
        // No blurred .shadow: five trays redraw on every resize and place switch, and the blur made
        // 2.1.1 resize/open hitches 20–70 % worse than 2.1.0 (LAB-2843). A solid shape offset 1 pt
        // plus a hairline edge reads the same and costs a plain fill.
        ZStack {
            r.fill(Color.black.opacity(t.isDark ? 0.18 : 0.08)).offset(y: 1)
            r.fill(t.surface.color.opacity(t.isDark ? 0.10 : 0.55))
            r.fill(t.accent.color.opacity(V2Layout.Rail.trayTint(depth: depth, dark: t.isDark)))
            r.strokeBorder(Color.black.opacity(t.isDark ? 0.25 : 0.06), lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }
}

extension V2Counts {
    /// The number on a place's icon: the Inbox's waiting count, the Loops' needs-you count.
    @MainActor static func badge(_ p: Place, _ model: AppModel) -> Int {
        p == .needsYou ? needsYou(model) : 0   // LAB-2343 (IBO-5): Loops no longer repeats the Inbox's loop items
    }
}

/// The icon row (step 1): every place as a small icon in the toolbar band of the session column, in the rail's
/// groups with a hairline between them (LAB-2332 option C, owner 2026-11-19: all of them, no "more" menu). LAB-2452:
/// the same order and groups as the rail (Work · Build · Run, then Learn), each group's hover naming it.
struct V2PlacesIconRow: View {
    @Environment(\.theme) private var t
    @ObservedObject var model: AppModel
    @ObservedObject var win: WindowState
    let controller: MainWindowController

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(Place.iconRowGroups.enumerated()), id: \.offset) { i, group in
                if i > 0 {
                    Rectangle().fill(t.separator.color).frame(width: 1, height: 14)
                        .padding(.horizontal, (V2Layout.Bar.iconGroupGap - 1) / 2)
                }
                HStack(spacing: V2Layout.Bar.iconGap) {
                    ForEach(group) { p in
                        V2PlaceButton(place: p, selected: win.place == p && !controller.v2OnPage, badge: V2Counts.badge(p, model),
                                      critical: p == .needsYou && V2Counts.critical(model), labelled: false) { controller.v2Open(p) }
                            .zIndex(V2Counts.badge(p, model) > 0 ? 1 : 0)   // a badge draws over its neighbour's chip
                    }
                }
            }
        }
        .padding(.horizontal, 2)
    }
}

struct V2PlaceButton: View {
    @Environment(\.theme) private var t
    let place: Place
    let selected: Bool
    let badge: Int
    var critical = false
    let labelled: Bool
    var height: Double = V2Layout.Rail.button
    let action: () -> Void
    private let bar = V2Layout.Bar.iconButton

    /// LAB-2072 / LAB-2332: a one-line tag above the icon's right shoulder: Evals' DRAFT, a planned place's PLANNED.
    private var tag: String? {
        if place.isPlanned { return PlannedPlaceCopy.tag }
        if place == .evals && EvalsDraft.isDraft { return EvalsDraft.tag }
        return nil
    }
    private var note: String? {
        if place.isPlanned { return PlannedPlaceCopy.tag.lowercased() }
        if place == .evals && EvalsDraft.isDraft { return EvalsDraft.banner }
        return nil
    }

    var body: some View {
        Button(action: action) {
            content
                .foregroundStyle(selected ? t.text.color : t.text2.color)
                // No minimum width when labelled: at the narrowest rail (66 pt) a 56 + 10 pt floor plus the tray inset
                // overflowed the tray, which then showed its right edge cut off (owner 7 Dec). The label scales instead.
                .frame(minWidth: labelled ? 0 : bar, maxWidth: labelled ? .infinity : bar, minHeight: labelled ? height : bar + 2, maxHeight: labelled ? height : bar + 2)
                .padding(.horizontal, labelled ? 3 : 0)   // LAB-1829: a wider rail gives the label room
                .background(RoundedRectangle(cornerRadius: labelled ? 9 : 5, style: .continuous)
                    .fill(selected ? t.surface.color : .clear)
                    .shadow(color: selected ? t.separator.color : .clear, radius: 0.5, y: 0.5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The icon row sits in the toolbar, where only an AppKit tooltip shows (LAB-1236); the rail is in the window.
        .modifier(PlaceHelp(text: helpText, inToolbar: !labelled))
        .accessibilityLabel(axLabel)
    }

    private var helpText: String { place.title + (note.map { " · " + $0 } ?? "") + " (⌃⌘\(place.controlKey))" }
    private var axLabel: String {
        place.title + (note.map { ", " + $0 } ?? "") + (badge > 0 ? ", \(badge) waiting" : "") + (selected ? ", selected" : "")
    }

    private var content: some View {
        VStack(spacing: height < 42 ? 2 : 3) {
            icon
            if labelled { Text(place.title).ui(height < 40 ? 10 : 10.5, selected ? .semibold : .regular).lineLimit(1).minimumScaleFactor(0.8) }
        }
        .overlay(alignment: .top) { tagView }
    }

    // LAB-2002: icons in the accent text colour so they read at a glance. LAB-2331: 21 pt in a 24 pt frame.
    private var icon: some View {
        let frame = V2Layout.Rail.iconFrame(button: height)
        return Image(systemName: place.symbol(count: badge))
            .font(.system(size: labelled ? min(V2Layout.Rail.icon, frame - 3) : 12.5, weight: selected ? .semibold : .medium))
            .foregroundStyle(t.accentText.color)
            // LAB-2332: in the toolbar a planned place is a faded icon (its PLANNED tag would cover its neighbours)
            .opacity(!labelled && place.isPlanned ? 0.45 : 1)
            .frame(height: labelled ? frame : 15)
            .overlay(alignment: .topTrailing) { badgeView }
    }

    @ViewBuilder private var badgeView: some View {
        if badge > 0 {
            let fill: Color = (critical ? t.statusColor(.needsYou) : t.accent).color   // LAB-2112
            Text(labelled || badge < 100 ? "\(badge)" : "99+").ui(labelled ? 9 : 7.5, .bold).foregroundStyle(t.onAccent.color)
                .padding(.horizontal, labelled ? 4 : 2.5).frame(minWidth: labelled ? 14 : 11, minHeight: labelled ? 14 : 11)
                .background(Capsule().fill(fill))
                .offset(x: labelled ? 11 : 8, y: labelled ? -6 : -6)
        }
    }

    @ViewBuilder private var tagView: some View {
        if let tag, labelled {   // the toolbar row has no room for tags: planned fades, the help says DRAFT
            let planned = place.isPlanned
            let size: Double = planned ? 7 : 7.5
            let fill: Color = planned ? t.text3.color : t.accent.color   // LAB-2170: the banner's blue; planned: grey, not yet there
            let dx: Double = planned ? 13 : 16
            Text(tag.uppercased()).ui(size, .bold).foregroundStyle(t.onAccent.color)
                .lineLimit(1).fixedSize()
                .padding(.horizontal, 3).padding(.vertical, 1)
                .background(Capsule().fill(fill))
                .offset(x: dx, y: -5)
                .accessibilityHidden(true)
        }
    }
}

private struct PlaceHelp: ViewModifier {
    let text: String
    let inToolbar: Bool
    func body(content: Content) -> some View {
        if inToolbar { content.barHelp(text) } else { content.help(text) }
    }
}

// MARK: Dock

/// One seat in the dock: badge, then usage ("9% · 5h"), dimmed when quota is unavailable.
struct V2SeatChip: View {
    @Environment(\.theme) private var t
    let mark: SeatMark
    let usage: SeatUsage?
    var compact = false
    var hostedModel: String? = nil

    var body: some View {
        let hasText = usage != nil || hostedModel != nil
        HStack(spacing: 5) {
            AgentBadge(mark, size: compact ? 16 : 20)
            Text(Self.label(usage, mark: mark, hostedModel: hostedModel))
                .ui(compact ? 10.5 : 11)
                .foregroundStyle(hasText ? t.text2.color : t.text3.color)
                .lineLimit(1).fixedSize()
        }
        .opacity(!hasText ? 0.55 : (usage?.stale == true ? 0.65 : 1))
        .help(Self.help(mark, usage, hostedModel: hostedModel))
        .accessibilityLabel(Self.help(mark, usage, hostedModel: hostedModel))
    }

    static func label(_ u: SeatUsage?, mark: SeatMark, hostedModel: String? = nil) -> String {
        if let worst = u?.worst {
            if mark == .antigravity || (u?.worstWindow == "week" && (u?.fiveHour == nil || worst >= SeatLevel.warn)) {
                return "\(Int(worst.rounded()))% · \(u?.worstWindow ?? "5h")"
            }
        }
        if let f = u?.fiveHour { return "\(Int(f.rounded()))% · 5h" }
        if let w = u?.sevenDay { return "\(Int(w.rounded()))% · week" }
        if let hm = hostedModel, !hm.isEmpty { return hm }
        return "–"
    }

    static func help(_ m: SeatMark, _ u: SeatUsage?, hostedModel: String? = nil, now: Date = Date()) -> String {
        let who = m.accountID.map { "\(m.mono) · " + AgentAccounts.label(of: $0, agent: m.agent) } ?? m.mono
        guard let u, u.worst != nil else {
            if let hm = hostedModel, !hm.isEmpty {
                return "\(who): \(hm) (open-weight API connection)"
            }
            return "\(who): quota unavailable in One Roof"
        }
        var parts: [String] = []
        if let f = u.fiveHour { parts.append("5 h \(Int(f.rounded()))%") }
        if let w = u.sevenDay { parts.append("7 d \(Int(w.rounded()))%") }
        if let r = u.fiveHourResets, r > now { parts.append("5 h resets \(r.formatted(date: .omitted, time: .shortened))") }
        if let r = u.sevenDayResets, r > now { parts.append("7 d resets \(r.formatted(date: .abbreviated, time: .shortened))") }
        let age = u.ageLabel(now: now)
        parts.append(u.isStale(now: now) ? "stale · \(age)" : "updated \(age)")
        return "\(u.seat): " + parts.joined(separator: " · ")
    }
}

/// LAB-1998: one list of seats for the dock, its compact line and the rail: the agents set up on this Mac, minus the
/// ones hidden in Settings › Seats & accounts (was a fixed C1 · C2 · CX · KM · GM).
enum V2Seats {
    @MainActor static func marks(_ model: AppModel) -> [SeatMark] { model.dockMarks }
    @MainActor static func usage(_ model: AppModel) -> [SeatMark: SeatUsage] {
        let byName = Dictionary(model.seats.map { ($0.seat, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [SeatMark: SeatUsage] = [:]
        for m in marks(model) { if let n = DockSeats.usageName(m), let u = byName[n] { out[m] = u } }
        return out
    }
    /// LAB-3134: active open-weight model label for a hosted harness (`OC`, `GS`) in the bottom dock and rail USAGE tray.
    @MainActor static func hostedModelLabel(_ model: AppModel, for agent: AgentKind) -> String? {
        guard agent.isHosted else { return nil }
        let cid = model.settings.defaults(for: agent).hostedConnectionID
        let conn = model.settings.hostedConnections.first { $0.id == cid } ?? model.settings.hostedConnections.first
        guard let conn else { return nil }
        return conn.provider.verifiedModel(conn.model)?.displayName ?? conn.model.split(separator: "/").last.map(String.init) ?? conn.model
    }
}

/// The full dock (step 0, 50 pt across the window): seats · roofd · foundations · Mac load · Inbox · Tonight.
/// Every part opens where its details are (LAB-1085).
struct V2Dock: View {
    @Environment(\.theme) private var t
    @ObservedObject var model: AppModel
    @ObservedObject var resources: ResourceMonitor
    let controller: MainWindowController
    /// LAB-2286 (Loops v7): on the Loops place the status bar says "14 loops on · next: …" where the Mac line is.
    var onLoops = false

    var body: some View { watchedBody.modifier(WatchesResources(res: resources)) }   // LAB-1333
    @ViewBuilder private var watchedBody: some View {
        let usage = V2Seats.usage(model)
        // A narrow window (LAB-831): compact seat chips, then no Mac line, then no seats (Settings › Seats and the
        // Machine place have them); the status and the two pills always show, nothing spills past the edges.
        ViewThatFits(in: .horizontal) {
            ForEach(0..<4) { level in row(usage: usage, level: level) }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(t.control.color)
        .overlay(alignment: .top) { Rectangle().fill(t.separator.color).frame(height: 1) }
    }
}

extension V2Dock {
    /// The dock at a narrowness level: 0 everything, 1 compact seats, 2 no Mac line, 3 status and pills only.
    private func row(usage: [SeatMark: SeatUsage], level: Int) -> some View {
        HStack(spacing: level == 0 ? 14 : 10) {
            if level < 3 {
                ForEach(V2Seats.marks(model), id: \.self) { m in
                    Button { controller.v2OpenSettings(tab: 2) } label: {
                        V2SeatChip(mark: m, usage: usage[m], compact: level >= 1, hostedModel: V2Seats.hostedModelLabel(model, for: m.agent))
                    }.buttonStyle(.plain)
                }
            }
            Spacer(minLength: level == 3 ? 0 : 12)
            if onLoops && level < 3 { V2DockLoops { controller.v2Open(.loops) } }   // LAB-2286: "14 loops on · next: …"
            V2DockStatus(model: model, controller: controller)
            if level < (onLoops ? 1 : 2) {
                Button { controller.v2Open(.machine) } label: {
                    Text(V2DockMac.text(resources.snapshot)).ui(11).foregroundStyle(t.text2.color).lineLimit(1).fixedSize()
                }
                .buttonStyle(.plain).help("This Mac: One Roof's memory and CPU (Machine)")
            }
            V2DockPill(title: "Inbox", count: V2Counts.needsYou(model), urgent: true) { controller.v2Open(.needsYou) }
            V2DockPill(title: "Tonight", count: V2Counts.tonight(model), urgent: false) { controller.v2Open(.loops) }
        }
    }
}

/// LAB-2286 (Loops v7): "● 14 loops on · next: Mac resource watch 10:40", from the kit's and One Roof's real on/off.
struct V2DockLoops: View {
    @Environment(\.theme) private var t
    @ObservedObject private var inbox = LoopInboxState.shared
    let open: () -> Void

    var body: some View {
        if let line = inbox.statusLine {
            Button(action: open) {
                HStack(spacing: 5) {
                    Circle().fill(t.text2.color).frame(width: 7, height: 7)
                    Text(inbox.kitKnown ? line : line + " · kit state unknown").ui(11).foregroundStyle(t.text2.color).lineLimit(1).fixedSize()
                }
            }
            .buttonStyle(.plain)
            .help("Loops that are on (the kit's and One Roof's) and the next one to run (Loops)")
            .accessibilityLabel("Loops: " + line)
        }
    }
}

/// "● roofd 0.5.2.9 · 4 agents · 1 foundations issue": the runtime and the startup check.
struct V2DockStatus: View {
    @Environment(\.theme) private var t
    @ObservedObject var model: AppModel
    let controller: MainWindowController

    var body: some View {
        HStack(spacing: 5) {
            Button { controller.v2Open(.machine) } label: {
                HStack(spacing: 5) {
                    Circle().fill(t.statusColor(model.runtimeOK ? .done : .needsYou).color).frame(width: 7, height: 7)
                    Text(model.runtimeState).ui(11).foregroundStyle(t.text2.color).lineLimit(1)
                    if let note = AppVersion.daemonOlderNote(model.daemonVersion, app: AppVersion.current?.short) {
                        Text("· older than app").ui(11).foregroundStyle(t.text3.color).lineLimit(1).fixedSize().help(note)
                    }
                }
            }
            .buttonStyle(.plain).help("roofd, the background service that keeps every session running (Machine)")
            let issues = model.foundations.filter { $0.level != .ok }.count
            if model.checkingFoundations {
                Text("· Checking…").ui(11).foregroundStyle(t.text3.color).fixedSize()
            } else if issues > 0 {
                Button { NotificationCenter.default.post(name: .openFoundations, object: nil) } label: {
                    Text("· \(issues) foundations issue\(issues == 1 ? "" : "s")").ui(11, .medium).foregroundStyle(t.needsText.color).fixedSize()
                }
                .buttonStyle(.plain).help("Startup check found problems (⇧⌘F)")
            }
        }
    }
}

enum V2DockMac {
    static func text(_ s: ResourceSnapshot) -> String {
        guard s.processCount > 0 else { return "Mac · measuring…" }
        return "Mac · \(ResourceFormat.bytes(s.footprint)) · \(ResourceFormat.cpu(s.cpu)) CPU"
    }
}

struct V2DockPill: View {
    @Environment(\.theme) private var t
    let title: String
    let count: Int
    let urgent: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("\(title) · \(count)").ui(11, count > 0 ? .semibold : .regular)
                .foregroundStyle(urgent && count > 0 ? t.pill(.needsYou).text.color : t.text.color)
                .padding(.horizontal, 10).frame(height: 22)
                .background(Capsule().fill(urgent && count > 0 ? (t.pill(.needsYou).fill ?? t.surface).color : t.surface.color))
                .overlay(Capsule().strokeBorder(t.separator.color, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title): \(count)")
    }
}

/// The dock folded into one line at the foot of the session column (step 1): "● roofd · C1 9% C2 5% CX 19%   ⌃⌘J".
struct V2DockLine: View {
    @Environment(\.theme) private var t
    @ObservedObject var model: AppModel
    let controller: MainWindowController
    @State private var flash = false

    var body: some View {
        let usage = V2Seats.usage(model)
        let needs = V2Counts.needsYou(model)
        HStack(spacing: 6) {
            Button { controller.v2Open(.machine) } label: {
                HStack(spacing: 4) {
                    Circle().fill(t.statusColor(model.runtimeOK ? .done : .needsYou).color).frame(width: 7, height: 7)
                    Text("roofd").ui(11).foregroundStyle(t.text2.color)
                }
            }
            .buttonStyle(.plain).help(model.runtimeState)
            let seats = V2Seats.marks(model).filter { usage[$0] != nil }
            if !seats.isEmpty { Text("·").ui(11).foregroundStyle(t.text3.color) }   // no dangling dot without seats
            ForEach(seats, id: \.self) { m in
                Text("\(m.mono) \(usage[m]?.worst.map { "\(Int($0))%" } ?? "–")").ui(11).foregroundStyle(t.text2.color)
                    .lineLimit(1).fixedSize().help(V2SeatChip.help(m, usage[m]))
            }
            if needs > 0 {
                Button { controller.v2Open(.needsYou) } label: {
                    Text("· Inbox \(needs)").ui(11, .semibold).foregroundStyle(t.needsText.color).fixedSize()
                }
                .buttonStyle(.plain)
            }
            // The startup check stays visible at step 1 when it found something (0.5.2.9's footer always showed it).
            let issues = model.foundations.filter { $0.level != .ok }.count
            if issues > 0 {
                Button { NotificationCenter.default.post(name: .openFoundations, object: nil) } label: {
                    Text("· \(issues) issue\(issues == 1 ? "" : "s")").ui(11, .medium).foregroundStyle(t.needsText.color).fixedSize()
                }
                .buttonStyle(.plain).help("Startup check found problems (⇧⌘F)")
            }
            Spacer(minLength: 4)
            Button { controller.v2ToggleDock() } label: { Text("⌃⌘J").ui(10.5).foregroundStyle(t.text3.color) }
                .buttonStyle(.plain).help("Show the full dock (⌃⌘J)")
        }
        .padding(.horizontal, 12).frame(height: 30)
        .background(flash ? t.selection.color : .clear)
        .onChange(of: needs) { old, new in
            // Needs you is never hidden: at step 1 the dock line flashes once when something starts waiting.
            guard new > old, !Motion.reduce else { return }
            withAnimation(.easeInOut(duration: 0.25)) { flash = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { withAnimation(.easeInOut(duration: 0.4)) { flash = false } }
        }
    }
}

/// LAB-3017 · the rail's agent consumption card (step 2, where there is no dock), pinned above Settings and styled
/// like the SANDBOX group's tray. Compact: the most-used seats (highest first) as mini bars, "+N" for the rest and a
/// red dot when any seat is at its warn level. A click (Space or Return) opens every seat above it, with its 5-hour
/// and weekly windows and "seats" (Settings › Seats & accounts, as the old seat bars and the dock's chips open);
/// a click outside or Esc closes it. Open or closed is remembered per window (`WindowState.railCardOpen`).
struct V2RailConsumptionCard: View {
    @Environment(\.theme) private var t
    @ObservedObject var model: AppModel
    @ObservedObject var win: WindowState
    /// Seats the compact card lists (2 in a short rail, 3 otherwise).
    let limit: Int
    /// The tallest the open panel may be (it scrolls past that).
    let cap: CGFloat
    let openSeats: () -> Void
    @State private var hover = false
    @State private var cardHeight: CGFloat = 80
    @FocusState private var focused: Bool

    static let help = "Agent consumption: how much of each seat's window is used. Click for every seat (Space)."

    var body: some View {
        let usage = V2Seats.usage(model)
        let marks = V2Seats.marks(model)
        let seats = marks.map { RailConsumption.Seat($0.mono, usage[$0]?.worst) }
        let c = RailConsumption.compact(marks, limit: limit) { usage[$0]?.worst }
        let warn = RailConsumption.warns(seats)
        // LAB-3134: keep the compact card's exact footprint in the rail VStack at all times so expanding USAGE NEVER
        // compresses or shifts the WORK/BUILD/RUN/SANDBOX icons above it. When expanded, an opaque overlay grows
        // upward over the dimmed rail; when collapsed, the exact rail icons remain untouched.
        let compactCard = Button { toggle() } label: {
            VStack(spacing: 3) {
                ZStack(alignment: .trailing) {
                    Text("USAGE").ui(9.5, .bold).tracking(0.5).foregroundStyle(t.text2.color).lineLimit(1).fixedSize()
                        .frame(maxWidth: .infinity, alignment: .center)
                    if warn { Circle().fill(t.statusColor(.needsYou).color).frame(width: 6, height: 6).padding(.trailing, 2) }
                }
                .frame(height: V2Layout.Rail.label)
                ForEach(c.shown, id: \.self) { m in
                    let hm = V2Seats.hostedModelLabel(model, for: m.agent)
                    HStack(spacing: 3) {
                        AgentBadge(m, size: 14)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(usage[m]?.worst.map { "\(Int($0.rounded()))%" } ?? (hm != nil ? "API" : "–")).ui(9, .semibold)
                                .foregroundStyle(usage[m] == nil && hm == nil ? t.text3.color : t.text.color).lineLimit(1).fixedSize()
                            V2MiniBar(fraction: RailConsumption.fraction(usage[m]?.worst), fill: m.fill.color, track: t.separatorStrong.color.opacity(0.45))
                        }
                    }
                    .frame(height: 20)
                    .opacity((usage[m] == nil && hm == nil) ? 0.7 : (usage[m]?.stale == true ? 0.65 : 1))
                    .help(V2SeatChip.help(m, usage[m], hostedModel: hm))
                }
                footRow(more: c.more)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6).padding(.top, V2Layout.Rail.trayTop).padding(.bottom, V2Layout.Rail.trayBottom + 1)
        .frame(maxWidth: .infinity)
        .background(V2RailTray(depth: PlaceGroup.labelled.count - 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(RailConsumption.spoken(seats))
        .accessibilityValue(win.railCardOpen ? "expanded" : "collapsed")
        .accessibilityHint(win.railCardOpen ? "Closes the list of seats" : "Shows every seat")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("rail.usage.card")

        compactCard
            .opacity(win.railCardOpen ? 0 : 1)
            .allowsHitTesting(!win.railCardOpen)
            .overlay(alignment: .bottom) {
                if win.railCardOpen {
                    VStack(spacing: 3) {
                        ZStack {
                            Button { toggle() } label: {
                                Text("USAGE").ui(9.5, .bold).tracking(0.5).foregroundStyle(t.text2.color).lineLimit(1).fixedSize()
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Close agent consumption")
                            HStack(spacing: 0) {
                                Button { model.refreshSeats(forceLive: true) } label: {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 8.5, weight: .semibold))
                                        .foregroundStyle(model.refreshingUsage ? t.accentText.color : t.text3.color)
                                        .frame(width: 14, height: 14)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(model.refreshingUsage)
                                .help(model.refreshingUsage ? "Refreshing agent usage…" : "Refresh agent usage now")
                                .accessibilityLabel("Refresh agent usage")
                                Spacer(minLength: 0)
                                if warn { Circle().fill(t.statusColor(.needsYou).color).frame(width: 6, height: 6).padding(.trailing, 2) }
                            }
                        }
                        .frame(height: V2Layout.Rail.label)

                        V2RailConsumptionPanel(
                            marks: RailConsumption.ranked(marks) { usage[$0]?.worst },
                            usage: usage,
                            cap: max(80, cap - 40),
                            openSeats: openSeats,
                            embedded: true,
                            hostedLabels: Dictionary(uniqueKeysWithValues: marks.compactMap { m in
                                V2Seats.hostedModelLabel(model, for: m.agent).map { (m, $0) }
                            }),
                            refreshing: model.refreshingUsage,
                            lastRefresh: model.lastUsageRefresh
                        )
                        Button { toggle() } label: { footRow(more: 0).contentShape(Rectangle()) }
                            .buttonStyle(.plain).accessibilityLabel("Show fewer seats")
                    }
                    .padding(.horizontal, 6).padding(.top, V2Layout.Rail.trayTop).padding(.bottom, V2Layout.Rail.trayBottom + 1)
                    .frame(maxWidth: .infinity)
                    .background {
                        let r = RoundedRectangle(cornerRadius: V2Layout.Rail.trayRadius, style: .continuous)
                        ZStack {
                            r.fill(t.control.color)
                            V2RailTray(depth: PlaceGroup.labelled.count - 1)
                            r.strokeBorder(t.separatorStrong.color, lineWidth: 1)
                        }
                        .shadow(color: .black.opacity(t.isDark ? 0.45 : 0.18), radius: 10, y: -2)
                    }
                    .transition(.opacity)
                }
            }
            .focusable()
            .focused($focused)
            .overlay(RoundedRectangle(cornerRadius: V2Layout.Rail.trayRadius, style: .continuous).strokeBorder(t.accent.color, lineWidth: 2).padding(-2).opacity(focused ? 1 : 0))
            .onHover { hover = $0 }
            .onKeyPress(.space) { toggle(); return .handled }
            .onKeyPress(.return) { toggle(); return .handled }
            .help(Self.help)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardHeight = $0 }
    }

    /// "+N" (closed, when seats are left out) and the chevron: up while closed (the card opens upward), down while open.
    private func footRow(more: Int) -> some View {
        HStack(spacing: 2) {
            if more > 0 {
                Text("+\(more)").ui(9.5, .bold).foregroundStyle(t.text2.color).lineLimit(1).fixedSize()
                    .padding(.horizontal, 4).frame(height: 13)
                    .background(Capsule().fill(t.surface.color.opacity(t.isDark ? 0.25 : 0.8)))
            }
            Spacer(minLength: 0)
            Image(systemName: win.railCardOpen ? "chevron.down" : "chevron.up").font(.system(size: 7.5, weight: .bold))
                .foregroundStyle(hover ? t.text.color : t.text3.color)
        }
        .frame(height: 13)
    }

    private func toggle() {
        let opening = !win.railCardOpen
        if Motion.reduce { win.railCardOpen.toggle() } else { withAnimation(.easeOut(duration: 0.12)) { win.railCardOpen.toggle() } }
        if opening { model.refreshSeats(liveIfOlderThan: AppModel.wakeQuotaThrottle) }
    }
}

/// LAB-3017 · a seat's thin bar, drawn as a scaled capsule (no GeometryReader per seat, so a step to Wide stays smooth).
struct V2MiniBar: View {
    let fraction: Double
    let fill: Color
    let track: Color
    var height: CGFloat = 4
    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(track)
            Capsule().fill(fill).scaleEffect(x: max(0.001, fraction), y: 1, anchor: .leading)
        }
        .frame(maxWidth: .infinity).frame(height: height)
        .accessibilityHidden(true)
    }
}

/// LAB-3017 · the card opened: every seat (most used first) with its %, its bar and its 5-hour and weekly windows, then
/// "seats". A click on a seat or on "seats" opens Settings › Seats & accounts.
struct V2RailConsumptionPanel: View {
    @Environment(\.theme) private var t
    let marks: [SeatMark]
    let usage: [SeatMark: SeatUsage]
    let cap: CGFloat
    let openSeats: () -> Void
    /// LAB-3051: drawn inside the rail's usage card (no title, tray or shadow of its own).
    var embedded = false
    /// LAB-3134: active open-weight model names for hosted harnesses (`OC`, `GS`).
    var hostedLabels: [SeatMark: String] = [:]
    /// ONR-189: live refresh status shown in the expanded panel footer.
    var refreshing: Bool = false
    var lastRefresh: Date? = nil

    var body: some View {
        let rows = VStack(spacing: 6) { ForEach(marks, id: \.self) { row($0) } }
        let natural = CGFloat(marks.count) * 42 + 60
        if embedded {
            VStack(spacing: 5) {
                if natural > cap { ScrollView(.vertical, showsIndicators: false) { rows }.frame(height: max(60, cap - 30)) } else { rows }
                if let note = freshnessNote {
                    Text(note).ui(8.5).foregroundStyle(t.text3.color).lineLimit(1).minimumScaleFactor(0.75)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                seatsLink
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Agent consumption, every seat")
        } else { floating(rows, natural: natural) }
    }

    private var freshnessNote: String? {
        if refreshing { return "refreshing…" }
        guard let lastRefresh else { return nil }
        let secs = max(0, Date().timeIntervalSince(lastRefresh))
        if secs < 60 { return "live · now" }
        let mins = Int(secs / 60)
        return mins < 60 ? "live · \(mins)m ago" : "live · \(mins / 60)h ago"
    }

    private var seatsLink: some View {
        Button(action: openSeats) {
            Text("seats").ui(10.5).foregroundStyle(t.accentText.color).frame(maxWidth: .infinity).frame(height: 18).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(V2RailSeatsHelp.text)
        .accessibilityLabel("Seats & accounts")
    }

    private func floating<R: View>(_ rows: R, natural: CGFloat) -> some View {
        VStack(spacing: 5) {
            Text("AGENT USE").ui(9.5, .bold).tracking(0.5).foregroundStyle(t.text2.color).lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity).frame(height: V2Layout.Rail.label)
                .accessibilityAddTraits(.isHeader)
            if natural > cap { ScrollView(.vertical, showsIndicators: false) { rows }.frame(height: cap - 60) } else { rows }
            Button(action: openSeats) {
                Text("seats").ui(10.5).foregroundStyle(t.accentText.color).frame(maxWidth: .infinity).frame(height: 18).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(V2RailSeatsHelp.text)
            .accessibilityLabel("Seats & accounts")
        }
        .padding(.horizontal, 6).padding(.vertical, 6)
        .background {
            let r = RoundedRectangle(cornerRadius: V2Layout.Rail.trayRadius, style: .continuous)
            ZStack {
                r.fill(Color.black.opacity(t.isDark ? 0.35 : 0.14)).offset(y: 2)
                r.fill(t.control.color)
                V2RailTray(depth: PlaceGroup.labelled.count - 1)
                r.strokeBorder(t.separatorStrong.color, lineWidth: 0.5)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Agent consumption, every seat")
    }

    private func row(_ m: SeatMark) -> some View {
        let u = usage[m]
        let hm = hostedLabels[m]
        return Button(action: openSeats) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    AgentBadge(m, size: 16)
                    Text(u?.worst.map { "\(Int($0.rounded()))%" } ?? (hm != nil ? "API" : "–")).ui(10.5, .semibold)
                        .foregroundStyle(u == nil && hm == nil ? t.text3.color : SeatLevel.isWarn(u?.worst) ? t.needsText.color : t.text.color)
                        .lineLimit(1).fixedSize()
                    Spacer(minLength: 0)
                }
                V2MiniBar(fraction: RailConsumption.fraction(u?.worst), fill: m.fill.color, track: t.separatorStrong.color.opacity(0.45))
                Text(hm ?? Self.windows(u)).ui(9.5).foregroundStyle(t.text2.color).lineLimit(1).minimumScaleFactor(0.65)
            }
            .frame(height: 36)
            .opacity((u == nil && hm == nil) ? 0.7 : (u?.stale == true ? 0.65 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(V2SeatChip.help(m, u, hostedModel: hm))
        .accessibilityLabel(V2SeatChip.help(m, u, hostedModel: hm))
    }

    /// "5h 27 · wk 40", what the seat reports; "no reading" without one; flags stale readings.
    static func windows(_ u: SeatUsage?, now: Date = Date()) -> String {
        guard let u else { return "no reading" }
        let parts = [u.fiveHour.map { "5h \(Int($0.rounded()))" }, u.sevenDay.map { "wk \(Int($0.rounded()))" }].compactMap { $0 }
        guard !parts.isEmpty else { return "no reading" }
        return parts.joined(separator: " · ") + (u.isStale(now: now) ? " · stale" : "")
    }
}

enum V2RailSeatsHelp {
    static let text = "Seats: usage this window — open Seats & accounts"
}

// MARK: Shared bits

/// The Plan inspector folded to a 28 pt edge tab (steps 1 and 2): vertical "Plan ⌥⌘P · Ticket · Notes".
struct V2InspectorEdgeTab: View {
    @Environment(\.theme) private var t
    let open: (Int) -> Void

    var body: some View {
        VStack(spacing: 14) {
            ForEach(Array(["Plan ⌥⌘P", "Ticket", "Notes"].enumerated()), id: \.offset) { i, s in
                Button { open(i) } label: {
                    Text(s).ui(10.5, i == 0 ? .semibold : .regular).foregroundStyle(i == 0 ? t.text.color : t.text2.color)
                        .fixedSize().rotationEffect(.degrees(90)).frame(width: 20, height: CGFloat(s.count) * 7 + 8)
                }
                .buttonStyle(.plain)
                .help(i == 0 ? "Slide the Plan over the terminal (⌥⌘P)" : "Open the Plan on its \(s) tab")
            }
            Spacer()
        }
        .padding(.top, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(t.surface.color)
        .overlay(alignment: .leading) { Rectangle().fill(t.separator.color).frame(width: 1) }
    }
}

/// "Focus · ⌥⌘F leaves · ⇧⌥⌘F steps back · hover the left edge for sessions" (step 3).
struct V2FocusHint: View {
    @Environment(\.theme) private var t
    var body: some View {
        Text("Focus · ⌥⌘F leaves · ⇧⌥⌘F steps back · hover the left edge for sessions")
            .ui(11).foregroundStyle(t.text2.color)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(Capsule().fill(t.surface.color.opacity(0.92)))
            .overlay(Capsule().strokeBorder(t.separator.color, lineWidth: 1))
            .allowsHitTesting(false)
    }
}

/// Shows the Focus hint at step 3, for a few seconds after Focus starts, then fades it (LAB-1298: it sat between the
/// agent's prompt and the composer for as long as Focus lasted).
struct V2FocusHintSlot: View {
    @ObservedObject var win: WindowState
    @ObservedObject private var step: WindowStep   // LAB-1736
    @State private var shown = false
    init(win: WindowState) { self.win = win; _step = ObservedObject(wrappedValue: win.step) }
    var body: some View {
        Group {
            if win.focusStep == .focus && shown { V2FocusHint().transition(.opacity) } else { Color.clear.frame(width: 1, height: 1) }
        }
        .task(id: win.focusStep == .focus) {
            guard win.focusStep == .focus else { shown = false; return }
            shown = true
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            withAnimation(.easeOut(duration: 0.6)) { shown = false }
        }
    }
}

/// A hosting view that never takes the mouse (the hint over the terminal must not steal clicks or selection).
final class PassThroughHostingView: NSHostingView<AnyView> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The Always-allow Undo toast on the terminal card (CAP-26): "Always allow <pattern> in <repo> · Undo".
struct V2UndoToastSlot: View {
    @Environment(\.theme) private var t
    @ObservedObject var model: AppModel
    let windowId: String
    var body: some View {
        if let u = model.v2UndoRule, u.window == windowId {
            let d = u.decision
            HStack(spacing: 12) {
                Text("Always allow \(d.pattern) in \(d.repo)").ui(12.5).foregroundStyle(t.text.color).lineLimit(1)
                Button { model.removeRule(pattern: d.pattern, repo: d.repo); model.v2UndoRule = nil } label: {
                    Text("Undo").ui(12.5, .semibold).foregroundStyle(t.accentText.color)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(Capsule().fill(t.surface.color))
            .overlay(Capsule().strokeBorder(t.separator.color, lineWidth: 1))
        } else {
            Color.clear.frame(width: 1, height: 1)
        }
    }
}
