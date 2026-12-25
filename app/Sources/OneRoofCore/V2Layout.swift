import Foundation

/// 1.8.1 real-profile audit: the pure rules behind the v2 window's launch state and column widths (FOCUS_LADDER.md),
/// kept here so they are tested.
public enum V2Layout {
    /// The step a window opens at. A saved step wins. A window that already existed in 0.5.2.9 (it has a saved pane
    /// layout from the classic window) opens once at Full: rail, session column, the Plan inspector and the full dock,
    /// the closest match to the four panels it had, so nothing it showed is hidden on the first launch after the
    /// upgrade. A new window opens at Sessions (step 1), as the handover says.
    public static func initialStep(saved: Int?, existedBefore: Bool) -> FocusStep {
        if let saved, let s = FocusStep(rawValue: saved) { return s }
        return existedBefore ? .full : .sessions
    }

    /// The step a place opens at: Sessions returns to the step it was last at (step 1 the first time), the other
    /// places open at their default (FOCUS_LADDER.md).
    public static func openingStep(_ place: Place, sessionsStep: FocusStep?) -> FocusStep {
        place == .sessions ? (sessionsStep ?? .sessions) : place.defaultStep
    }

    /// The rows of a capped group ("+ n more ›"): the first `cap`, plus any of `keep` (the selected row) further down,
    /// in list order, so the session you are on never disappears behind the cap.
    public static func cappedRows<T>(_ rows: [T], cap: Int, id: (T) -> String, keep: Set<String>) -> [T] {
        guard rows.count > cap else { return rows }
        return rows.enumerated().filter { $0.offset < cap || keep.contains(id($0.element)) }.map(\.element)
    }

    /// Session column width at a step: the width you dragged it to (kept per window), else the handover's (280 pt at
    /// Sessions, 250 pt at Full and Wide), within the column's limits; Focus is the avatar lane (`focusLane`) unless
    /// the lane was dragged wide (`focusWide`, LAB-1366). LAB-1783: at Sessions the column also holds the places icon
    /// row in the toolbar above it (`sessionsColumnMin`), so the icons never run over the column's edge.
    /// `placesRow`: the toolbar's places icon row is over the column (step 1, or any step with the rail folded, LAB-1829).
    public static func columnWidth(step: FocusStep, saved: Double?, focusWide: Double? = nil, windowWidth: Double? = nil,
                                   placesRow: Bool? = nil) -> Double {
        if step == .focus { return focusWide.map { min(440, max(focusLaneSnapPoint, $0)) } ?? focusLane }
        let w: Double
        if let saved, saved > 0 { w = min(columnMax, max(columnMin, saved)) } else { w = step == .sessions ? 280 : 250 }
        return placesRow ?? (step == .sessions) ? max(w, sessionsColumnMin(windowWidth: windowWidth)) : w
    }

    /// LAB-1829 · the rail shows at Full and Wide, and in every place but Sessions (audit D2), unless you folded it.
    public static func showsRail(step: FocusStep, inSessions: Bool, folded: Bool) -> Bool {
        !folded && (step == .full || step == .wide || !inSessions)
    }

    /// LAB-1829 · the rail's edge takes no drag only while the Sessions column is folded beside it in the Sessions
    /// place: there the rail's edge and the column's sit on one spot, and the grab must take the column's (LAB-1612).
    /// Everywhere else the rail drags closed, and back open from the window's left edge.
    public static func railEdgeLocked(inSessions: Bool, columnFolded: Bool, railShown: Bool) -> Bool {
        inSessions && columnFolded && railShown
    }

    /// LAB-1783 · the avatar lane at Focus is as wide as the rail, so the window's buttons sit inside the same left
    /// strip at every step and in every place (at 52 pt the zoom button hung over the lane's edge).
    public static let focusLane: Double = railWidth

    /// LAB-1783 · the narrowest Sessions column at step 1: up to where the toolbar's places icon row ends, plus the
    /// gap the toolbar keeps before its next section; never so wide that the centre loses its minimum (a narrow
    /// window keeps `columnMin`, LAB-596: the window is never grown to fit).
    public static func sessionsColumnMin(windowWidth: Double? = nil) -> Double {
        let want = Bar.lights + Bar.placesRow + 12
        guard let windowWidth else { return want }
        return max(columnMin, min(want, windowWidth - planEdge - centreMin - 4))
    }

    /// LAB-2440 · the widest the Sessions column can be dragged (Sessions, Full and Wide; Focus keeps 440). It was 440,
    /// but since the icon row grew to 13 places (LAB-2332) the column's minimum at step 1 is ~409, which left a 31 pt
    /// range: the edge showed its cursor and would hardly move. Keep it well above `sessionsColumnMin`.
    /// Trials T1a: 620 (was 600) once the row grew to 16 places (minimum 466), keeping LAB-2440's 150 pt of drag.
    /// LAB-3007: 660 once the row grew to 18 places (Tools, Experiments: minimum 508).
    public static let columnMax: Double = 660

    /// LAB-1366 / LAB-1382: the Focus lane's width after a drag: back to the avatars (nil) below the snap point, else
    /// where you let go (up to the column's maximum).
    public static let focusLaneSnapPoint: Double = 110
    public static func focusLaneSnap(dragged: Double) -> Double? {
        dragged < focusLaneSnapPoint ? nil : min(440, dragged)
    }

    /// LAB-1383: what a step request (button click, menu, ⌥⌘F) does. At Focus with the lane widened it snaps the lane
    /// back to the avatars and stays at Focus; entering Focus from another step starts with the thin lane.
    public enum StepRequest: Equatable { case step(FocusStep), snapLane, enterFocusThin }
    public static func stepRequest(current: FocusStep, requested: FocusStep, laneWide: Bool) -> StepRequest {
        if current == .focus && laneWide { return .snapLane }
        if requested == .focus && current != .focus { return .enterFocusThin }
        return .step(requested)
    }

    /// LAB-1382: the Focus lane shows the session list (names cut off, never wrapped) as soon as it is wider than the
    /// avatars need, so text appears progressively while you drag; narrower, the avatars.
    public static func focusLaneShowsList(width: Double) -> Bool { width >= focusLaneSnapPoint }

    /// LAB-1620 · where the window's first button goes so all three sit inside the rail (or the Focus lane, as wide)
    /// instead of straddling its edge.
    public static func trafficLightsStart(rail: Double, gap: Double, button: Double) -> Double {
        // LAB-1783: centred in the strip (6 pt each side at macOS's spacing), the same spot at every step and place.
        max(6, ((rail - button - 2 * gap) / 2).rounded())
    }

    /// LAB-1363: whether the terminal shows "Current ↓": scrolled up from the live bottom (libghostty has reported
    /// a position and it is not the bottom), and the pane shows the live terminal (not the Table view or raw stream).
    public static func showsCurrentPill(atBottom: Bool?, raw: Bool, table: Bool) -> Bool {
        atBottom == false && !raw && !table
    }

    /// LAB-1363: terminal keys added to libghostty's defaults: ⌘↓ / ⌘↑ jump to the live bottom / the top, as in
    /// standalone terminals. Bound in the terminal (not a menu) so the editor and composer keep ⌘↓ for themselves.
    /// LAB-2927: ⇧⌘↑ / ⇧⌘↓ jump to the previous / next shell prompt (OSC 133 marks, which the session's zsh
    /// integration sends), as Rex and Ghostty do; ⌘↑/⌘↓ keep LAB-1363's top/bottom and ⌥⌘ arrows stay pane focus.
    public static let terminalKeybinds = """
    keybind = super+arrow_down=scroll_to_bottom
    keybind = super+arrow_up=scroll_to_top
    keybind = super+shift+arrow_up=jump_to_prompt:-1
    keybind = super+shift+arrow_down=jump_to_prompt:1
    """

    /// LAB-1367 / LAB-1368: seconds the pointer rests at a window edge at Focus before the session column (left) or
    /// the Plan (right) slides in. Opening on contact made them flash while the pointer just passed the edge.
    public static let edgeRevealDwell: TimeInterval = 1.0

    /// Plan inspector width at Full: the dragged width (kept per window), else 270 pt, within 240–520.
    public static func planWidth(saved: Double?) -> Double {
        if let saved, saved > 0 { return min(520, max(240, saved)) }
        return 270
    }

    // MARK: Narrow windows (1.8.2, LAB-831 / LAB-1237)

    /// The v2 window's smallest width: about a third of a laptop screen. The classic window keeps
    /// `PanelMinimums.windowWidth` (its four panels need it).
    public static let minWindowWidth: Double = 600
    public static let railWidth: Double = 66
    /// LAB-1829 · the rail stretches to the right up to this (owner: a right drag must always respond; longer labels).
    public static let railMax: Double = 132
    /// The rail's width: the one you dragged it to (kept per window), within 66…132.
    public static func railWidth(saved: Double?) -> Double { min(railMax, max(railWidth, saved ?? railWidth)) }
    public static let columnMin: Double = 200
    public static let centreMin: Double = 300
    public static let planMin: Double = 240
    public static let planEdge: Double = 28

    /// At Full the Plan inspector shows in its column only while rail + column + a usable centre + the inspector fit;
    /// narrower, it folds to its 28 pt edge tab (the Plan then slides over the terminal, as at steps 1-2). Judged on
    /// the window width and the column's chosen width, never on live frames, so it cannot flap while you resize.
    public static func planFits(windowWidth: Double, rail: Bool, column: Double, railSize: Double = railWidth) -> Bool {
        windowWidth >= (rail ? railSize : 0) + max(columnMin, column) + centreMin + planMin + 4
    }

    /// The narrowest window each step needs with the Plan folded: rail, the column at its minimum, the edge tab and
    /// the centre's minimum. Every value fits `minWindowWidth`, so AppKit never grows the window (LAB-596).
    public static func narrowestFit(step: FocusStep) -> Double {
        switch step {
        case .full, .wide: return railWidth + columnMin + planEdge + centreMin + 4
        case .sessions: return columnMin + planEdge + centreMin + 4
        case .focus: return focusLane + centreMin + 4
        }
    }

    /// What the toolbar shows right of the session column (LAB-1237): the right group (Single · Grid · Wall, the
    /// Focus step button, + New) never clips. As the room shrinks the title truncates first, then the subtitle and
    /// the step button's shortcut go, then Single · Grid · Wall (View menu, ⌃⌥⌘1-3), and the title last. + New and
    /// the step button always show.
    public struct ToolbarFit: Equatable, Sendable {
        public var titleWidth: Double
        public var subtitle: Bool
        public var shortcuts: Bool
        public var layoutControl: Bool
        public init(titleWidth: Double, subtitle: Bool, shortcuts: Bool, layoutControl: Bool) {
            self.titleWidth = titleWidth; self.subtitle = subtitle; self.shortcuts = shortcuts; self.layoutControl = layoutControl
        }
    }

    /// Measured widths of the toolbar pieces (points, 1.8.2 captures), with the toolbar's 10 pt item gap.
    public enum Bar {
        public static let layout: Double = 192, stepFull: Double = 136, stepShort: Double = 102, new: Double = 86
        public static let gap: Double = 10, trailing: Double = 14, titleLead: Double = 8, slack: Double = 16
        /// The centre's content (tabs, page headings) starts this far in from its left edge.
        public static let contentLead: Double = 20
        /// The title's text starts at least this far after the zoom button.
        public static let lightsGap: Double = 18
        /// After the column's tracking separator the toolbar starts its next item this far in.
        public static let sectionLead: Double = 32
        /// Where macOS starts the first toolbar item, after the traffic lights' reserved room (measured, 1.9.28:
        /// 91 pt whatever the buttons' own position); the icon row (step 1) starts here.
        public static let lights: Double = 91
        /// The places icon row (step 1): every place, 20 pt icons with 1 pt gaps, a hairline between the rail's groups
        /// (`iconGroupGap` wide) and 4 pt of padding. LAB-2332 option C (owner 2026-11-19): all 13 with no "more" menu;
        /// the icons are smaller than the 26 pt of 1.9.28 so the Sessions column grows by about 110 pt, not 200.
        /// LAB-2452: 14 places in the rail's four groups (Work · Build · Run · Learn); the group gap widened from 7 to
        /// 9 pt so the groups read apart.
        public static let iconButton: Double = 20
        public static let iconGap: Double = 1
        public static let iconGroupGap: Double = 9
        public static var placesRow: Double {
            let groups = Place.iconRowGroups
            let n = Double(groups.reduce(0) { $0 + $1.count })
            let gaps = Double(groups.reduce(0) { $0 + $1.count - 1 })
            return 4 + n * iconButton + gaps * iconGap + Double(groups.count - 1) * iconGroupGap
        }
    }

    /// LAB-2331 / LAB-2332 · the place rail's sizes. The places spread out (more space between them, a gap and a
    /// hairline between groups, a slightly larger icon); a short window takes the room back in order: the space
    /// between places first (to 4 pt), then the group gaps (to 8 pt), then the buttons (to 30 pt, the icon shrinking with them); below that the
    /// place list scrolls and the foot (Learn, Settings) stays pinned.
    /// LAB-2452: three labelled groups (WORK · BUILD · RUN); each group's micro-label row (`label` + `labelGap`) is part
    /// of the list's height and never shrinks, so the groups stay clearly apart at every window height. Learn moved to the
    /// foot next to Settings; both foot buttons are `foot` tall.
    public enum Rail {
        public static let button: Double = 48, buttonMin: Double = 28   // LAB-3007: 28 (was 30) so 18 places still show at 850 pt
        public static let icon: Double = 21, iconFrame: Double = 24
        public static let gapMin: Double = 4, gapMax: Double = 12
        public static let groupGap: Double = 10, groupGapMin: Double = 6   // LAB-2838: the trays separate the groups (was 18 · 8)
        /// LAB-2452: the group's micro-label row ("— BUILD —") and the space under it.
        public static let label: Double = 11, labelGap: Double = 3
        /// LAB-2838: each group sits on a shaded tray: inset from the rail's edges, padded above its label and under its
        /// last place, rounded. The Sandbox tray replaced D10's line below Ship.
        public static let trayInset: Double = 3, trayTop: Double = 4, trayBottom: Double = 3, trayRadius: Double = 10
        /// The tray's accent tint at a group's depth (0 = Work, lightest … 3 = Sandbox, deepest).
        public static func trayTint(depth: Int, dark: Bool) -> Double { (dark ? 0.06 : 0.035) + Double(max(0, depth)) * (dark ? 0.05 : 0.035) }
        /// The rows the group headings take: every group's label row and its tray padding.
        public static func headings(groups: Int) -> Double {
            Double(groups) * (label + labelGap + trayTop + trayBottom)
        }
        /// LAB-2452: the foot's two buttons (Learn, Settings) and the space between them.
        public static let foot: Double = 38, footGap: Double = 2
        public static let top: Double = 8, bottom: Double = 10

        public struct Fit: Equatable, Sendable {
            public var button: Double
            public var gap: Double
            public var groupGap: Double
            public var scrolls: Bool
            public init(button: Double, gap: Double, groupGap: Double, scrolls: Bool) {
                self.button = button; self.gap = gap; self.groupGap = groupGap; self.scrolls = scrolls
            }
            /// The height the place list takes at this fit (each group under its label row).
            public func height(places: Int, groups: Int) -> Double {
                Double(places) * button + Double(places - groups) * gap + Double(max(0, groups - 1)) * groupGap
                    + Rail.headings(groups: groups)
            }
        }

        /// How the places fit in `available` points (the room between the rail's top and its foot).
        public static func fit(available: Double, places: Int = Place.railList.count, groups: Int = PlaceGroup.labelled.count) -> Fit {
            let p = Double(places), inGroup = Double(max(0, places - groups)), between = Double(max(0, groups - 1))
            let room = available - headings(groups: groups)   // the label rows never shrink
            // 1. Full buttons and group gaps; the space between places takes what is left (4…12).
            let gap = inGroup > 0 ? (room - p * button - between * groupGap) / inGroup : gapMax
            if gap >= gapMin { return Fit(button: button, gap: min(gapMax, gap.rounded(.down)), groupGap: groupGap, scrolls: false) }
            // 2. Places 4 pt apart; the group gaps shrink (18 → 8).
            let gg = between > 0 ? (room - p * button - inGroup * gapMin) / between : groupGap
            if gg >= groupGapMin { return Fit(button: button, gap: gapMin, groupGap: min(groupGap, gg.rounded(.down)), scrolls: false) }
            // 3. The buttons shrink (48 → 28; `iconFrame(button:)` shrinks the icon so the label still fits).
            let b = (room - inGroup * gapMin - between * groupGapMin) / p
            if b >= buttonMin { return Fit(button: min(button, b.rounded(.down)), gap: gapMin, groupGap: groupGapMin, scrolls: false) }
            // 4. The list scrolls; the foot stays.
            return Fit(button: buttonMin, gap: gapMin, groupGap: groupGapMin, scrolls: true)
        }

        /// The icon's frame at a button height: 24 pt, less on a short button (the label keeps 14 pt under it).
        public static func iconFrame(button b: Double) -> Double { min(iconFrame, max(16, b - 14)) }

        /// The rail's foot: Settings, with the seat bars above it at step 2 (Learn moved into the list under Ship,
        /// owner 2026-12-03; any place still in the foot counts too).
        public static func footer(seats: Double = 0) -> Double {
            let n = Double(PlaceGroup.foot.places.count + 1)
            return n * foot + (n - 1) * footGap + seats + 8
        }

        /// The room the place list gets in a window `height` points tall: the toolbar band and, at step 0, the dock
        /// (about 50 pt, measured in the 2.0.8 captures) take theirs.
        public static func available(windowHeight: Double, toolbar: Double = 52, dock: Double = 50, seats: Double = 0) -> Double {
            windowHeight - toolbar - dock - top - bottom - footer(seats: seats)
        }
    }

    /// Where the toolbar's centre section starts: after the column's divider, or after the traffic lights and the
    /// icon row when they reach further.
    public static func toolbarStart(divider: Double, placesRow: Bool) -> Double {
        max(divider, Bar.lights + (placesRow ? Bar.placesRow : 0)) + Bar.sectionLead
    }

    /// LAB-1783 · the title item's text sits `Bar.titleLead` in from the item, and should start `Bar.contentLead` in
    /// from the centre's left edge, as the centre's tabs and page headings do: the title is drawn there, left over the
    /// room macOS keeps after the window buttons, or right past the session column. Never over the window's buttons:
    /// with nothing left of the centre (it starts at the window's edge) the text stops `Bar.lightsGap` after the zoom
    /// button (`lightsEnd`).
    public static func titleShift(itemX: Double, centreX: Double, lightsEnd: Double = 0) -> Double {
        max(centreX + Bar.contentLead, lightsEnd + Bar.lightsGap) - (itemX + Bar.titleLead)
    }

    /// LAB-1932 · one toolbar piece as the window lays it out: its left and right edge in window points.
    public struct BarSpan: Equatable, Sendable {
        public var name: String
        public var minX: Double
        public var maxX: Double
        public init(_ name: String, _ minX: Double, _ maxX: Double) { self.name = name; self.minX = minX; self.maxX = maxX }
        public func intersects(_ o: BarSpan, tolerance: Double = 0.5) -> Bool {
            minX < o.maxX - tolerance && o.minX < maxX - tolerance
        }
    }

    /// LAB-1932 · the title's reserved slot: how far its text is moved from the item (`shift`) and the widest it may
    /// draw (`maxWidth`, 0 = no room: the title hides, it never draws over anything).
    public struct TitleSlot: Equatable, Sendable {
        public var shift: Double
        public var maxWidth: Double
        public init(shift: Double, maxWidth: Double) { self.shift = shift; self.maxWidth = maxWidth }
    }

    /// The narrowest title worth drawing; below it the title hides rather than squeeze or overlap.
    public static let titleMinWidth: Double = 40
    /// Clear room kept between the title and its neighbours.
    public static let titleClearance: Double = 8

    /// LAB-1932 · where the title may draw, from the toolbar as it is laid out now. The title wants to start on the
    /// centre's content edge (LAB-1783, `titleShift`), but it is fenced in: never left of the window buttons
    /// (`lightsEnd`) or of anything the toolbar shows left of it (`left`: the places icon row), never right of the
    /// first item right of it (`right`: the player, Single · Grid · Wall, the Focus button, + New) or the window's
    /// edge. The space between the fences is the title's; what doesn't fit truncates, and with less than
    /// `titleMinWidth` the title hides. Before 1.9.34 only the window buttons fenced it, so with the icon row shown
    /// (rail folded, or step 1) the title was moved back over the row's icons (owner screenshots, LAB-1932).
    public static func titleSlot(itemX: Double, centreX: Double, lightsEnd: Double, left: [BarSpan], right: [BarSpan],
                                 windowWidth: Double) -> TitleSlot {
        let leftFence = max(lightsEnd + Bar.lightsGap, (left.map(\.maxX).max() ?? 0) + titleClearance)
        let start = max(centreX + Bar.contentLead, leftFence)
        let rightFence = min(right.map(\.minX).min() ?? .infinity, windowWidth - Bar.trailing) - titleClearance
        let room = rightFence - start
        return TitleSlot(shift: start - (itemX + Bar.titleLead), maxWidth: room < titleMinWidth ? 0 : room)
    }

    /// LAB-1932 · the guard: the names of the pieces (window buttons, toolbar items) the title's drawn span crosses.
    /// Empty = nothing overlaps. Self-test step `barcheck` and the unit tests fail on any name.
    public static func barOverlaps(title: BarSpan?, others: [BarSpan]) -> [String] {
        guard let title, title.maxX - title.minX > 0.5 else { return [] }
        return others.filter { $0.maxX - $0.minX > 2 && title.intersects($0) }.map(\.name)
    }

    /// LAB-1938 · clear band kept around the right-hand group, so its edge never sits on a colour line.
    public static let bandGroupPad: Double = 8
    /// LAB-1938 · a column's band left narrower than this past the group is the group's colour too (no thin sliver).
    public static let bandSliverMin: Double = 24

    /// ONR-54 review R1 #2 · the band's columns from the panes as they are, each pane carrying its own colour (never a
    /// colour picked by position: removing the v2 Files item shifted every colour after it by one). Hidden or
    /// zero-width panes are skipped; left to right.
    public static func bandColumns<C>(_ panes: [(maxX: Double, width: Double, hidden: Bool, colour: C)]) -> [(Double, C)] {
        panes.filter { !$0.hidden && $0.width > 0.5 }.sorted { $0.maxX < $1.maxX }.map { ($0.maxX, $0.colour) }
    }

    /// LAB-1938 · the toolbar band's segments (right edge, colour), left to right, from the columns under it, with the
    /// right-hand group (player, Single · Grid · Wall · Scroll, the Focus step button, + New: `group`, its left and
    /// right edge) kept on ONE colour: the centre's (`groupColour`), the theme the group is drawn in. Each column's
    /// colour still runs under its part of the band, except where the group is: there the centre's colour runs on to
    /// the group's far edge (+ `bandGroupPad`; to the window's edge when less than `bandSliverMin` would be left), and a column that ends under it starts after it.
    /// Before 1.9.35 the Plan's darker colour started under the middle of the group in the Full step (owner, 1400 pt:
    /// the layout control at 994–1179, the Plan band from 1131).
    public static func bandSegments<C: Equatable>(columns: [(Double, C)], group: BarSpan?, groupColour: C,
                                                  windowWidth: Double) -> [(Double, C)] {
        guard let group, group.maxX - group.minX > 2, !columns.isEmpty else { return columns }
        let lo = max(0, group.minX - bandGroupPad)
        var hi = min(windowWidth, group.maxX + bandGroupPad)
        if windowWidth - hi < bandSliverMin { hi = windowWidth }   // + New ends 14 pt from the edge: no 6 pt sliver after it
        var out: [(Double, C)] = []
        func push(_ end: Double, _ c: C) {
            guard end > (out.last?.0 ?? 0) + 0.01 else { return }
            if let last = out.last, last.1 == c { out[out.count - 1].0 = end } else { out.append((end, c)) }
        }
        var start = 0.0
        for (end, c) in columns {
            defer { start = max(start, end) }
            guard end > start else { continue }
            if end <= lo || start >= hi { push(end, c); continue }   // wholly left or right of the group
            if start < lo { push(lo, c) }                            // its part before the group
            push(hi, groupColour)                                    // under the group: the centre's colour
            if end > hi { push(end, c) }                             // its part after the group
        }
        return out
    }

    /// 2.0.9.1 · a column edge drawn through the toolbar band (window points).
    public struct Edge: Equatable, Sendable {
        public var x: Double, width: Double
        public init(x: Double, width: Double) { self.x = x; self.width = width }
    }

    /// 2.0.9.1 (owner 2026-11-21): the rail's border runs from the top of the window to the bottom, through the band and
    /// across the window's stripe: the divider right of the rail, at its own place and thickness. None when the rail is
    /// hidden (nil) or the divider has no width.
    /// `nextColumnX`: where the first column that shows starts; the edge spans every divider up to it (folded columns
    /// leave their dividers on the same spot), at least one divider wide.
    public static func bandEdges(railMaxX: Double?, nextColumnX: Double? = nil, divider: Double) -> [Edge] {
        guard let x = railMaxX, x > 0, divider > 0 else { return [] }
        let span = nextColumnX.map { max(divider, $0 - x) } ?? divider
        return [Edge(x: x, width: min(span, divider * 6))]
    }

    /// LAB-1938 · the guard: the colours the band shows under the group (one = pass). `segments` as `bandSegments`.
    public static func bandColours<C: Equatable>(under group: BarSpan, segments: [(Double, C)]) -> [C] {
        var start = 0.0, out: [C] = []
        for (end, c) in segments {
            if end > group.minX + 0.5 && start < group.maxX - 0.5 && !out.contains(c) { out.append(c) }
            start = end
        }
        return out
    }

    /// LAB-1932 · the Needs you list column: dragged between these widths, and always leaving the detail
    /// `centreMin` (a narrow window narrows the list first).
    public static let needsListMin: Double = 240
    public static let needsListMax: Double = 560
    public static let needsListDefault: Double = 340
    public static func needsListWidth(saved: Double?, available: Double) -> Double {
        let w = min(needsListMax, max(needsListMin, saved ?? needsListDefault))
        return max(needsListMin, min(w, available - centreMin))
    }

    /// LAB-1828 · the Focus step button arranges the Sessions place (column, Plan, dock): only there, not on a page
    /// over it (Settings, All windows). Elsewhere every step showed the same layout and only folded the dock.
    public static func showsStepButton(inSessions: Bool, page: String?) -> Bool { inSessions && page == nil }

    /// LAB-1828 · Single · Grid · Wall arrange the Sessions place's terminals; they also stay while the Wall (the All
    /// windows page) is open, so it can be left the way it was opened.
    public static func showsLayoutControl(inSessions: Bool, page: String?) -> Bool {
        inSessions && (page == nil || page.flatMap(layout(forPage:)) != nil)
    }

    /// The layouts that are pages over the Sessions place: Wall is "All windows" (A4.2). Leaving the page goes back to
    /// Single. (LAB-2044: Scroll was one too; it is the History place now.)
    public static func page(for layout: SessionLayout) -> String? {
        switch layout { case .wall: return "All windows"; default: return nil }
    }
    public static func layout(forPage page: String) -> SessionLayout? {
        SessionLayout.allCases.first { self.page(for: $0) == page }
    }

    /// `room`: the width from the centre section's start to the window's right edge; `extras`: the Learn player /
    /// Run · Debug width (0 when they are not shown).
    public static func toolbarFit(room: Double, extras: Double = 0) -> ToolbarFit {
        let fixed = Bar.trailing + Bar.new + Bar.gap + (extras > 0 ? extras + Bar.gap : 0) + Bar.titleLead + Bar.slack
        let avail = room - fixed
        func fit(_ shortcuts: Bool, _ layout: Bool) -> Double {
            avail - (shortcuts ? Bar.stepFull : Bar.stepShort) - Bar.gap - (layout ? Bar.layout + Bar.gap : 0)
        }
        let title: Double, shortcuts: Bool, layout: Bool
        if fit(true, true) >= 200 { (title, shortcuts, layout) = (fit(true, true), true, true) }
        else if fit(false, true) >= 140 { (title, shortcuts, layout) = (fit(false, true), false, true) }
        else { (title, shortcuts, layout) = (fit(false, false), false, false) }
        let w = min(620, max(0, title))
        return ToolbarFit(titleWidth: w < 48 ? 0 : w, subtitle: w >= 300, shortcuts: shortcuts, layoutControl: layout)
    }
}
