import AppKit
import SwiftUI
import Combine
import OneRoofCore

/// The v2 window (handover A1, FOCUS_LADDER.md), built into the same split view as 0.5 so every panel action keeps
/// working: rail · session column · (files, collapsed) · centre · Plan, with the dock under it and the toolbar band
/// split by tracking separators. The Focus step and the place decide which pieces show and how wide they are.
extension MainWindowController {

    // MARK: Install

    func v2InstallRailAndToolbar() {
        let rail = NSHostingController(rootView: V2RailHost(model: model, win: win, controller: self))
        rail.sizingOptions = []
        let item = NSSplitViewItem(viewController: rail)
        // LAB-1829: 66 pt (icons and labels) out to 132 pt; a drag past the left edge folds it.
        item.minimumThickness = CGFloat(V2Layout.railWidth); item.maximumThickness = CGFloat(V2Layout.railMax)
        item.canCollapse = true
        item.holdingPriority = .init(270)
        item.collapseBehavior = .preferResizingSiblingsWithFixedSplitView
        splitController.insertSplitViewItem(item, at: 0)
        v2RailItem = item
        filesItemRef.isCollapsed = true
        // ONR-54: the classic Files item has no width in v2 (the file tree is the Files tab), but as a folded item it
        // put two dividers on the Sessions column's edge; macOS 27.2 never lets a divider next to a folded zero-width
        // item move, so the column could not be resized. It leaves the v2 split altogether.
        splitController.removeSplitViewItem(filesItemRef)

        // Dividers (ONR-54, no Files item): 0 rail|column · 1 column|centre · 2 centre|plan.
        // LAB-1829: the rail's edge drags only while the Sessions column is not folded beside it (the grab there is the
        // column's).
        (splitController as? RoofSplitViewController)?.fixedDividers = []
        (splitController as? RoofSplitViewController)?.lockedNow = { [weak self] i in
            guard i == 0, let self, let rail = self.v2RailItem else { return false }
            return V2Layout.railEdgeLocked(inSessions: self.win.place == .sessions && self.v2Page == nil,
                                           columnFolded: self.sideItemRef.isCollapsed, railShown: !rail.isCollapsed)
        }
        let tb = NSToolbar(identifier: "OneRoofToolbarV2." + win.id)
        let d = V2ToolbarDelegate(model: model, win: win, controller: self)
        v2V2Toolbar = d
        tb.delegate = d
        tb.displayMode = .iconOnly
        tb.allowsUserCustomization = false
        tb.showsBaselineSeparator = false
        window?.toolbar = tb
        window?.toolbarStyle = .unified
    }

    func v2InstallDock(in root: NSView, under splitRoot: NSView, top: NSLayoutYAxisAnchor) {
        let dock = NSHostingView(rootView: V2DockHost(model: model, win: win, controller: self))
        dock.sizingOptions = []
        dock.wantsLayer = true
        dock.layer?.masksToBounds = true   // folded to 0 pt at steps 1-3: nothing may draw below the window
        dock.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(dock)
        let h = dock.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            splitRoot.bottomAnchor.constraint(equalTo: dock.topAnchor),
            dock.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            dock.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            dock.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            h,
        ])
        v2Dock = dock
        v2DockHeight = h

        // Step 3: the left edge reveals the session column over the terminal (C7.2).
        let tracker = V2EdgeTracker()
        tracker.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(tracker)
        NSLayoutConstraint.activate([
            tracker.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            tracker.widthAnchor.constraint(equalToConstant: 6),
            tracker.topAnchor.constraint(equalTo: top),
            tracker.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        tracker.onEnter = { [weak self] in self?.v2ShowEdgeReveal() }
        tracker.isHidden = true
        v2EdgeTracker = tracker
        // …and the right edge slides the Plan over it.
        let right = V2EdgeTracker()
        right.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(right)
        NSLayoutConstraint.activate([
            right.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            right.widthAnchor.constraint(equalToConstant: 6),
            right.topAnchor.constraint(equalTo: top),
            right.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        right.onEnter = { [weak self] in self?.v2ShowPlanOverlay(hover: true) }
        right.isHidden = true
        v2RightTracker = right
        // LAB-1829: a folded rail comes back by a drag from the window's left edge. Its edge is hidden while folded
        // (AppKit's own reveal strip only serves sidebar items), so this grip takes the drag.
        let grip = V2RailGrip()
        grip.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(grip)
        NSLayoutConstraint.activate([
            grip.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            grip.widthAnchor.constraint(equalToConstant: 12),
            grip.topAnchor.constraint(equalTo: top),
            grip.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        grip.onPull = { [weak self] in self?.v2ToggleRail() }
        grip.isHidden = true
        v2RailGrip = grip
    }

    func v2Start() {
        if let c = win.centre.place, c != win.place { win.place = c }
        win.step.$focusStep.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.v2DockOverride = nil
            self?.v2ApplyLayout(animated: true)
        }.store(in: &v2Bag)
        win.$place.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.v2ApplyLayout(animated: true)   // reads the current place and step, never the event's value
        }.store(in: &v2Bag)
        // Settings, Help and Release notes are pages over the current place (LAB-1084): no column, no Plan, the rail
        // keeps the place highlighted; Esc, ⌘[ or any place closes them.
        $v2Page.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] p in
            guard let self else { return }
            self.v2PageHost?.isHidden = p == nil
            if p != nil, let host = self.v2PageHost { self.window?.makeFirstResponder(host) }   // keys go to the page, not the hidden terminal
            else if p == nil, self.win.centre == .workspace { self.terminalArea.focusTerminal() }
            self.v2ApplyLayout(animated: true)
        }.store(in: &v2Bag)
        v2InstallPageHost()
        win.$railCardOpen.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] open in
            self?.v2WatchRailCard(open)
        }.store(in: &v2Bag)
        // Anything that changes the centre (a notification, Search, a link) closes the page over it.
        win.$centre.removeDuplicates().dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.v2Page = nil }.store(in: &v2Bag)
        // …and so does picking a session (a notification, a oneroof:// link, the menu-bar popover, the hotkey).
        // (not the Wall: it watches every session, and background launches and exits change the selection)
        win.$selectedId.removeDuplicates().dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            if self?.v2Page != "All windows" { self?.v2Page = nil }
        }.store(in: &v2Bag)
        // Wall (A4.2) is the "All windows" page; leaving it (Esc, ⌘[, a place, a tile) goes back to Single.
        win.$layout.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] l in
            guard let self else { return }
            if let page = V2Layout.page(for: l) { self.v2ShowPage(page) }
            else if let p = self.v2Page, V2Layout.layout(forPage: p) != nil { self.v2Page = nil }
        }.store(in: &v2Bag)
        $v2Page.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] p in
            guard let self, let page = V2Layout.page(for: self.win.layout), p != page else { return }
            self.win.layout = .single
        }.store(in: &v2Bag)
        // Posted on the main thread: handled at once, so the mouse event that caused it is still the current one (a
        // queued handler ran after the drag and often missed it, so a dragged width was not kept, LAB-829).
        NotificationCenter.default.publisher(for: NSSplitView.didResizeSubviewsNotification, object: splitView)
            .sink { [weak self] n in
                self?.v2PaintBand(fit: self?.window?.inLiveResize != true)
                // A divider the owner dragged (setPosition from the layout also names a divider, but not mid-drag):
                // keep that width for this window (1.8.1).
                if let i = n.userInfo?["NSSplitViewDividerIndex"] as? Int,
                   [.leftMouseDragged, .leftMouseUp].contains(NSApp.currentEvent?.type) {
                    self?.v2RememberWidth(divider: i)
                } else {
                    self?.v2PinFocusLane()
                }
            }.store(in: &v2Bag)
        // LAB-1337: during a live resize only the band's colours follow each frame; fitting the toolbar (a SwiftUI
        // fittingSize) and the Plan runs once, when the drag ends.
        NotificationCenter.default.publisher(for: NSWindow.didResizeNotification, object: window)
            .sink { [weak self] _ in
                guard let self else { return }
                if self.window?.inLiveResize == true { self.v2PaintBand(fit: false) } else { self.v2PaintBand(); self.v2FitPlanToWidth() }
            }.store(in: &v2Bag)
        NotificationCenter.default.publisher(for: NSWindow.didEndLiveResizeNotification, object: window)
            .sink { [weak self] _ in self?.v2PaintBand(); self?.v2FitPlanToWidth() }.store(in: &v2Bag)
        v2InstallEscape()
        DispatchQueue.main.async { [weak self] in self?.v2ApplyLayout(animated: false) }
    }

    /// The place follows the centre inside WindowState. Since 1.2.0 the Files session tab holds the file tree, so the
    /// Editor no longer opens the separate Files panel (⌥⌘B still toggles it).
    func v2CentreChanged(_ c: CentreView) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.v2PaintBand() }
    }

    // MARK: Layout

    /// Which pieces show at this step in this place, and how wide (FOCUS_LADDER.md table).
    func v2ApplyLayout(animated: Bool) {
        guard let rail = v2RailItem else { return }
        let step = win.focusStep, sessions = win.place == .sessions && v2Page == nil
        v2HidePlanOverlay(); v2HideEdgeReveal()
        // LAB-1366: a Focus lane dragged wide already shows the list: no left-edge reveal over it.
        v2EdgeTracker?.isHidden = !(step == .focus && sessions && win.focusColumnWidth == nil)
        v2RightTracker?.isHidden = !(step == .focus && sessions)
        // LAB-1829: the grip only where the rail belongs and you folded it.
        v2RailGrip?.isHidden = !(win.railFolded && V2Layout.showsRail(step: step, inSessions: sessions, folded: false))

        // Outside Sessions the rail stays at every step, so Needs you is always visible (audit D2), unless you
        // dragged it closed (LAB-1829: the places then show as the toolbar's icon row).
        let showRail = V2Layout.showsRail(step: step, inSessions: sessions, folded: win.railFolded)
        let placesRow = step == .sessions || win.railFolded
        let side = sideItemRef, plan = planItemRef
        let windowWidth = window.map { Double($0.frame.width) }
        let columnWidth = CGFloat(V2Layout.columnWidth(step: step, saved: win.columnWidth, focusWide: win.focusColumnWidth,
                                                       windowWidth: windowWidth, placesRow: placesRow))
        // At Full the inspector takes its column only while it fits; a narrower window gets the edge tab (LAB-831).
        let fits = v2PlanFits(step: step, column: Double(columnWidth))
        v2PlanFitsLast = fits
        let planMode: (collapsed: Bool, edge: Bool) = !sessions || step == .focus ? (true, false) : (step == .full && fits ? (false, false) : (false, true))
        if v2PlanEdge != planMode.edge { v2PlanEdge = planMode.edge }   // LAB-1736: a same-value set still redraws every observer

        // LAB-1337: places outside Sessions share one layout (rail, no column, no Plan): moving between them changed
        // nothing here but still forced a full layout of every panel, the largest cost of switching places.
        let dockShownNow = v2DockOverride ?? (step == .full)
        // The split's actual state is part of the key: a panel opened or closed by hand since is put back.
        let key = "\(showRail)|\(win.railWidth ?? 0)|\(placesRow)|\(sessions)|\(step)|\(planMode.collapsed)|\(planMode.edge)|\(columnWidth)|\(dockShownNow)|\(win.planWidth ?? 0)"
            + "|\(rail.isCollapsed)|\(sideItemRef.isCollapsed)|\(planItemRef.isCollapsed)|\(filesItemRef.isCollapsed)"
        if key == v2LastLayout, window?.inLiveResize != true { return }
        let apply = {
            rail.isCollapsed = !showRail
            side.isCollapsed = !sessions
            if sessions {
                // LAB-1366: at Focus the lane can be dragged from the avatars out to the full list. LAB-1783: the lane is
                // the rail's width, and at Sessions a drag stops where the toolbar's icon row ends.
                side.minimumThickness = step == .focus ? CGFloat(V2Layout.focusLane)
                    : placesRow ? CGFloat(V2Layout.sessionsColumnMin(windowWidth: windowWidth)) : CGFloat(V2Layout.columnMin)
                side.maximumThickness = step == .focus ? 440 : CGFloat(V2Layout.columnMax)   // LAB-2440
            }
            plan.isCollapsed = planMode.collapsed
            if !planMode.collapsed {
                plan.minimumThickness = planMode.edge ? 28 : 240
                plan.maximumThickness = planMode.edge ? 28 : 520
            }
            self.filesItemRef.isCollapsed = true   // LAB-1306: was a no-op (x = x); the v2 file tree is the Files tab
        }
        apply()
        v2LastLayout = "\(showRail)|\(win.railWidth ?? 0)|\(placesRow)|\(sessions)|\(step)|\(planMode.collapsed)|\(planMode.edge)|\(columnWidth)|\(dockShownNow)|\(win.planWidth ?? 0)"
            + "|\(rail.isCollapsed)|\(sideItemRef.isCollapsed)|\(planItemRef.isCollapsed)|\(filesItemRef.isCollapsed)"
        splitView.layoutSubtreeIfNeeded()
        // Widths after the collapse changes have settled.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let sv = self.splitView
            let railW: CGFloat = showRail ? CGFloat(V2Layout.railWidth(saved: self.win.railWidth)) : 0
            // LAB-1829: the width you gave it, only when it differs: an unconditional setPosition laid every panel out
            // again after each step (1.9.32 gate: step hitches doubled).
            if showRail, let rv = self.v2RailItem?.viewController.view, abs(rv.frame.width - railW) > 0.5 { sv.setPosition(railW, ofDividerAt: 0) }
            if sessions && !side.isCollapsed { sv.setPosition(railW + columnWidth, ofDividerAt: 1) }
            // LAB-1601: the lane has its width now; it follows its live width again (the drag to widen it).
            if self.win.focusLaneSettling { self.win.focusLaneSettling = false }
            if !plan.isCollapsed {
                let w: CGFloat = planMode.edge ? 28 : CGFloat(V2Layout.planWidth(saved: self.win.planWidth))
                sv.setPosition(sv.bounds.width - w, ofDividerAt: 2)   // ONR-54: centre|plan
            }
            self.v2PaintBand()
            self.syncPanels()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.v2PaintBand(); self?.syncPanels() }
        }
        let dockShown = v2DockOverride ?? (step == .full)
        if v2DockFolded != !dockShown { v2DockFolded = !dockShown }
        v2SetDock(shown: dockShown, animated: animated)
        window?.toolbar?.items.forEach { $0.view?.needsLayout = true }
    }

    /// Whether the Plan inspector fits in its column at this step (LAB-831; only Full shows it there).
    func v2PlanFits(step: FocusStep, column: Double) -> Bool {
        guard let w = window?.frame.width else { return true }
        return V2Layout.planFits(windowWidth: Double(w), rail: step == .full || step == .wide, column: column,
                                 railSize: V2Layout.railWidth(saved: win.railWidth))
    }

    /// A window resize that crosses the Plan's fit at Full folds it to the edge tab or brings it back (LAB-831).
    /// Only the columns move: the window keeps the size you gave it (LAB-596).
    func v2FitPlanToWidth() {
        guard win.place == .sessions, v2Page == nil, win.focusStep == .full else { return }
        let fits = v2PlanFits(step: .full, column: V2Layout.columnWidth(step: .full, saved: win.columnWidth))
        guard fits != v2PlanFitsLast else { return }
        v2ApplyLayout(animated: false)
    }

    /// After a drag: the session column (divider 1, or 2 beside the folded Files item) at steps 0-2, the Plan
    /// inspector (divider 3) at Full.
    func v2RememberWidth(divider i: Int) {
        // LAB-1829: the rail's edge, in any place (a fold is v2RailDragged's).
        if i == 0, let rail = v2RailItem, !rail.isCollapsed {
            let w = Double(rail.viewController.view.frame.width)
            if w >= V2Layout.railWidth - 0.5 { win.railWidth = V2Layout.railWidth(saved: w) }
        }
        guard win.place == .sessions, v2Page == nil else { return }
        if i == 1, win.focusStep != .focus, !sideItemRef.isCollapsed { win.columnWidth = Double(sideItemRef.viewController.view.frame.width) }
        // LAB-1366: the Focus lane snaps when the drag ends: back to the avatars, or wide enough for the full list.
        // LAB-1601: only after a real drag of it. A click (the Focus button's mouse-up) is also the last event while the
        // step lays out; read as a drag's end, it snapped the lane to 200, the step put it back to 52, and the two
        // fought for ~1,700 layouts (two seconds of a stuck window on every click into Focus).
        if i == 1, win.focusStep == .focus, NSApp.currentEvent?.type == .leftMouseDragged { v2LaneDragged = true }
        if i == 1, win.focusStep == .focus, !sideItemRef.isCollapsed, v2LaneDragged, NSApp.currentEvent?.type == .leftMouseUp {
            v2LaneDragged = false
            v2SetFocusLane(V2Layout.focusLaneSnap(dragged: Double(sideItemRef.viewController.view.frame.width)))
        }
        if i == 2, win.focusStep == .full, !planItemRef.isCollapsed, !v2PlanEdge { win.planWidth = Double(planItemRef.viewController.view.frame.width) }
    }

    /// LAB-1382: at Focus the lane may be dragged (maximum 440), so the split also hands it width it was not asked
    /// to take (the classic Files item folding gave it its width: an empty box with one avatar). Anything but your
    /// drag puts it back at its own width.
    func v2PinFocusLane() {
        guard win.focusStep == .focus, win.place == .sessions, v2Page == nil, !sideItemRef.isCollapsed,
              window?.inLiveResize != true else { return }
        let want = CGFloat(V2Layout.columnWidth(step: .focus, saved: win.columnWidth, focusWide: win.focusColumnWidth))
        guard abs(sideItemRef.viewController.view.frame.width - want) > 1 else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.win.focusStep == .focus, !self.sideItemRef.isCollapsed else { return }
            let railW: CGFloat = self.v2RailItem?.isCollapsed == false ? CGFloat(V2Layout.railWidth(saved: self.win.railWidth)) : 0
            self.splitView.setPosition(railW + want, ofDividerAt: 1)
        }
    }

    /// LAB-1366: the Focus lane at this width (nil = avatars); re-applied even when the width is unchanged, so a drag
    /// that snaps back lands exactly on the snapped width.
    func v2SetFocusLane(_ width: Double?) {
        win.focusColumnWidth = width
        v2LastLayout = nil
        v2ApplyLayout(animated: false)
    }

    /// The toolbar band takes the colour of the column under each part of it, except under the right-hand group, which
    /// sits on the centre's colour only (LAB-1938, `V2Layout.bandSegments`).
    func v2PaintBand(fit: Bool = true) {
        let segs = v2BandSegments()
        backdropRef.setSegments(segs.map { (CGFloat($0.0), $0.1) })
        // 2.0.9.1: the rail's edge runs through the band, top to bottom, in the divider's own colour.
        // Below the band the edge is every divider between the rail and the first column that shows (folded columns
        // leave theirs on the same spot: 3 pt with Sessions and Files folded), so the band draws that whole span.
        let rail = v2RailItem.flatMap { $0.isCollapsed ? nil : $0.viewController.view }
        let railMaxX = rail.flatMap { $0.isHidden || $0.frame.width < 1 ? nil : Double($0.frame.maxX) }
        // The columns only: the split view also holds 5 pt helper views on its dividers.
        let next = splitView.arrangedSubviews.filter { $0 !== rail && !$0.isHidden && $0.frame.width >= 1 && Double($0.frame.minX) >= (railMaxX ?? .infinity) }
            .map { Double($0.frame.minX) }.min()
        backdropRef.edges = V2Layout.bandEdges(railMaxX: railMaxX, nextColumnX: next, divider: Double(splitView.dividerThickness))
        // The split view draws the band's edge itself (Daylight paints #dddddd while dividerColor says #e6e6e6).
        if backdropRef.dividerSource !== splitView { backdropRef.dividerSource = splitView }
        if fit { v2FitToolbar() } else { v2PlaceTitle() }
        v2NudgeTrafficLights()
    }

    /// LAB-1938 · the band as it would be painted now (window points), for the paint and the `barcheck` guard.
    func v2BandSegments() -> [(Double, RGB)] {
        let t = model.themes
        // ONR-54 review R1 #2: each pane with its own colour (the v2 split has no Files item any more).
        var panes: [(item: NSSplitViewItem?, colour: RGB)] = [(v2RailItem, t.sidebar.tokens.control), (sideItemRef, t.sidebar.tokens.sidebar),
                                                              (centreItemRef, t.centre.tokens.window), (planItemRef, t.plan.tokens.surface)]
        panes.removeAll { $0.item == nil }
        let arranged = splitView.arrangedSubviews
        typealias Pane = (maxX: Double, width: Double, hidden: Bool, colour: RGB)
        let cols: [(Double, RGB)] = V2Layout.bandColumns(panes.compactMap { p -> Pane? in
            // AppKit wraps each item's view; the wrapper's frame is the pane's place in the split.
            let inner = p.item!.viewController.view
            guard let v = arranged.first(where: { inner === $0 || inner.isDescendant(of: $0) }) else { return nil }
            return (maxX: Double(v.frame.maxX), width: Double(v.frame.width), hidden: v.isHidden || p.item!.isCollapsed, colour: p.colour)
        })
        return V2Layout.bandSegments(columns: cols, group: v2RightGroupSpan, groupColour: t.centre.tokens.window,
                                     windowWidth: Double(window?.frame.width ?? 0))
    }

    /// LAB-1938 · the right-hand group (player, Single · Grid · Wall · Scroll, Focus step, + New) as laid out now.
    var v2RightGroupSpan: V2Layout.BarSpan? {
        let ids: Set<String> = ["extras", "layout", "step", "new"]
        let spans = v2BarSpans(excludingTitle: true).filter { ids.contains($0.name) }
        guard let lo = spans.map(\.minX).min(), let hi = spans.map(\.maxX).max() else { return nil }
        return V2Layout.BarSpan("group", lo, hi)
    }

    /// LAB-1620 · the window's close, minimise and zoom buttons sit inside the rail's colour (66 pt): at macOS's own
    /// place the green one straddled the line where the rail's band ends, half in each colour. Same spacing, moved left.
    func v2NudgeTrafficLights() {
        guard let w = window, !w.styleMask.contains(.fullScreen),
              let close = w.standardWindowButton(.closeButton), let mini = w.standardWindowButton(.miniaturizeButton),
              let zoom = w.standardWindowButton(.zoomButton) else { return }
        let gap = mini.frame.minX - close.frame.minX
        guard gap > 0 else { return }
        let first = V2Layout.trafficLightsStart(rail: 66, gap: Double(gap), button: Double(zoom.frame.width))
        for (k, b) in [close, mini, zoom].enumerated() {
            let x = CGFloat(first) + CGFloat(k) * gap
            if abs(b.frame.minX - x) > 0.5 { b.setFrameOrigin(NSPoint(x: x, y: b.frame.minY)) }
        }
    }

    /// The toolbar's room right of the column (LAB-1237): published only when the fit changes.
    func v2FitToolbar() {
        guard let window else { return }
        let centreX = centreItemRef.viewController.view.convert(CGPoint.zero, to: nil).x
        let start = V2Layout.toolbarStart(divider: Double(centreX), placesRow: v2PlacesRowShown)
        let extras = window.toolbar?.items.first { $0.itemIdentifier == V2ToolbarDelegate.extras }?.view?.fittingSize.width ?? 0
        let fit = V2Layout.toolbarFit(room: Double(window.frame.width) - start, extras: Double(extras))
        if fit != v2Bar { v2Bar = fit; DispatchQueue.main.async { [weak self] in self?.v2KickToolbar() } }
        v2PlaceTitle()
    }

    /// LAB-1932 · the title's slot from the toolbar's frames as they are now. Cheap (frames only), so it runs on every
    /// band paint, during a live resize too, and whenever a toolbar item's frame changes (V2ToolbarDelegate).
    func v2PlaceTitle() {
        guard let window else { return }
        let centreX = centreItemRef.viewController.view.convert(CGPoint.zero, to: nil).x
        // LAB-1783: the title's text starts where the centre's content does (its tabs, a page's heading).
        // LAB-1932: inside the slot between its neighbours as they are laid out now, never over them.
        if let title = window.toolbar?.items.first(where: { $0.itemIdentifier == V2ToolbarDelegate.title })?.view, title.window != nil {
            let itemX = Double(title.convert(CGPoint.zero, to: nil).x)
            let others = v2BarSpans(excludingTitle: true)
            let slot = V2Layout.titleSlot(itemX: itemX, centreX: Double(centreX), lightsEnd: v2LightsEnd,
                                          left: others.filter { $0.maxX <= itemX + 1 }, right: others.filter { $0.minX > itemX + 1 },
                                          windowWidth: Double(window.frame.width))
            if Self.titleUnfenced {   // self-test only: 1.9.33's placement, to prove `barcheck` catches it
                let old = V2Layout.titleShift(itemX: itemX, centreX: Double(centreX), lightsEnd: v2LightsEnd)
                if abs(CGFloat(old) - v2TitleShift.x) > 0.5 { v2TitleShift.x = CGFloat(old) }
                if v2TitleShift.maxWidth != nil { v2TitleShift.maxWidth = nil }
                return
            }
            if abs(CGFloat(slot.shift) - v2TitleShift.x) > 0.5 { v2TitleShift.x = CGFloat(slot.shift) }
            if v2TitleShift.maxWidth.map({ abs($0 - CGFloat(slot.maxWidth)) > 0.5 }) ?? true { v2TitleShift.maxWidth = CGFloat(slot.maxWidth) }
        }
    }

    /// ONEROOF_SELFTEST_TITLE_UNFENCED=1 (self-test only): place the title as 1.9.33 did, for before/after captures.
    static let titleUnfenced = ProcessInfo.processInfo.environment["ONEROOF_SELFTEST_TITLE_UNFENCED"] == "1"

    /// Where the zoom button ends (window points), 0 in full screen.
    var v2LightsEnd: Double {
        window?.standardWindowButton(.zoomButton).flatMap { $0.isHidden ? nil : Double($0.convert($0.bounds, to: nil).maxX) } ?? 0
    }

    /// LAB-1932 · every toolbar item the window shows now (not in »), with its frame in window points; the 1 pt
    /// placeholders of hidden slots are left out.
    func v2BarSpans(excludingTitle: Bool) -> [V2Layout.BarSpan] {
        guard let tb = window?.toolbar else { return [] }
        let visible = Set((tb.visibleItems ?? []).map(\.itemIdentifier))
        return tb.items.compactMap { i -> V2Layout.BarSpan? in
            guard visible.contains(i.itemIdentifier), !(excludingTitle && i.itemIdentifier == V2ToolbarDelegate.title),
                  let v = i.view, v.window != nil, !v.isHiddenOrHasHiddenAncestor else { return nil }
            let r = v.convert(v.bounds, to: nil)
            guard r.width > 2 else { return nil }
            return V2Layout.BarSpan(i.itemIdentifier.rawValue.replacingOccurrences(of: "oneroof.v2.", with: ""), Double(r.minX), Double(r.maxX))
        }
    }

    /// LAB-1932 · the title's text as drawn (window points), nil when it is hidden or not in the toolbar.
    var v2TitleDrawnSpan: V2Layout.BarSpan? {
        guard let tb = window?.toolbar, (tb.visibleItems ?? []).contains(where: { $0.itemIdentifier == V2ToolbarDelegate.title }),
              let v = tb.items.first(where: { $0.itemIdentifier == V2ToolbarDelegate.title })?.view, v.window != nil,
              v2TitleShift.maxWidth != 0, v2Bar.titleWidth > 0,   // LAB-2332: no room → the title view is empty; its last width is stale
              v2TitleShift.drawnWidth > 0.5 else { return nil }
        let x = Double(v.convert(CGPoint.zero, to: nil).x) + V2Layout.Bar.titleLead + Double(v2TitleShift.x)
        return V2Layout.BarSpan("title", x, x + Double(v2TitleShift.drawnWidth))
    }

    /// LAB-1932 · what the title crosses now: window buttons or toolbar items (empty = clear). `barcheck` fails on any.
    func v2TitleOverlaps() -> [String] {
        guard let w = window else { return [] }
        let lights = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { w.standardWindowButton($0) }
            .filter { !$0.isHidden }.map { b -> V2Layout.BarSpan in let r = b.convert(b.bounds, to: nil); return .init("lights", Double(r.minX), Double(r.maxX)) }
        return V2Layout.barOverlaps(title: v2TitleDrawnSpan, others: lights + v2BarSpans(excludingTitle: true))
    }

    /// NSToolbar measures an item once it moved into » and never again, so after a window shrink with a long title
    /// the title, Single · Grid · Wall (and in 1.8.1 the right group) stayed hidden or clipped although the title then
    /// got shorter (LAB-1237). Invalidating the items' sizes and re-laying the toolbar view out brings them back.
    func v2KickToolbar() {
        guard let tb = window?.toolbar else { return }
        tb.items.forEach { $0.view?.invalidateIntrinsicContentSize() }
        for item in tb.items {   // the first item view still in the toolbar leads to the toolbar view
            var v = item.view?.superview
            while let s = v, !String(describing: type(of: s)).contains("NSToolbarView") { v = s.superview }
            if let v { v.needsLayout = true; return }
        }
    }

    func v2ApplyThemes(_ t: PanelThemes) {
        v2RailItem?.viewController.view.appearance = t.sidebar.appearance
        v2Dock?.appearance = t.sidebar.appearance
        DispatchQueue.main.async { [weak self] in self?.v2PaintBand() }
    }

    // MARK: Actions

    /// Open a place at its default step (rail, icon row, ⌃⌘1-7, the named view keys).
    func v2Open(_ p: Place) {
        v2Page = nil
        if p == .sessions && win.place == .sessions {
            if win.centre != .workspace { model.show(.workspace, in: win) }
            // LAB-1576: a Sessions column folded away by a drag comes back with one click on Sessions.
            if sideItemRef.isCollapsed && win.focusStep != .focus {
                sideItemRef.animator().isCollapsed = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.v2PaintBand() }
            }
            return
        }
        win.open(p)
    }

    func v2SetStep(_ s: FocusStep) {
        // LAB-1383: Focus is the thin lane: a widened lane snaps back first; entering Focus starts thin.
        switch V2Layout.stepRequest(current: win.focusStep, requested: s, laneWide: win.focusColumnWidth != nil) {
        case .snapLane: v2SetFocusLane(nil); return
        case .enterFocusThin: win.focusColumnWidth = nil
        case .step: break
        }
        if s == .focus && win.focusStep != .focus { v2BeforeFocus = win.focusStep }
        win.focusStep = s
    }
    /// ⌥⌘F steps on; at Focus it leaves Focus again, as the 0.5.2.9 toggle did (Esc can't while the terminal has
    /// the keyboard, so without this a window could stay stuck at step 3, even across launches).
    func v2StepOn() {
        if win.focusStep == .focus && win.focusColumnWidth != nil { v2SetFocusLane(nil); return }   // LAB-1383
        if win.focusStep == .focus { v2LeaveFocus() } else { v2SetStep(win.focusStep.next) }
    }
    /// A click on the toolbar's step button: the next step, and from Focus round to Full (LAB-1235).
    func v2StepClick() { v2SetStep(win.focusStep.clicked) }
    func v2StepBack() { win.focusStep = win.focusStep.previous }
    /// Esc in Focus: back to the step before it.
    func v2LeaveFocus() { if win.focusStep == .focus { win.focusStep = v2BeforeFocus == .focus ? .wide : v2BeforeFocus } }

    /// ⌃⌘J: the dock full ↔ folded, without changing the step.
    func v2ToggleDock() {
        let shown = v2DockOverride ?? (win.focusStep == .full)
        v2DockOverride = !shown
        v2DockFolded = shown
        v2SetDock(shown: !shown, animated: true)
    }

    /// LAB-1736 · the split's bottom is pinned to the dock's top, so animating the dock's height re-laid out every panel
    /// and the terminal on each frame of the animation (Full ↔ Wide, ⌃⌘J). The height changes once; the dock fades in.
    func v2SetDock(shown: Bool, animated: Bool) {
        let h: CGFloat = shown ? 50 : 0
        guard let c = v2DockHeight, c.constant != h else { return }
        c.constant = h
        if animated && !Motion.reduce && shown, let dock = v2Dock {
            dock.alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in ctx.duration = 0.18; dock.animator().alphaValue = 1 }
        } else { v2Dock?.alphaValue = 1 }
    }

    /// ⌥⌘S: the session column on or off, without changing the step.
    func v2ToggleColumn() {
        guard win.place == .sessions else { v2Open(.sessions); return }
        sideItemRef.animator().isCollapsed.toggle()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.v2PaintBand() }
    }

    /// ⌥⌘P: at step 0 the inspector folds or opens; at steps 1-2 it slides over the terminal (no reflow).
    func v2TogglePlan() {
        guard win.place == .sessions else { return }
        switch win.focusStep {
        case .full where v2PlanEdge:   // too narrow for the inspector column (LAB-831): slide it over instead
            if v2PlanOverlay == nil { v2ShowPlanOverlay() } else { v2HidePlanOverlay() }
        case .full:
            planItemRef.animator().isCollapsed.toggle()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.v2PaintBand() }
        case .sessions, .wide, .focus:
            if v2PlanOverlay == nil { v2ShowPlanOverlay() } else { v2HidePlanOverlay() }
        }
    }

    func v2ShowLooks() { v2ShowSettings(pane: 1) }
    func v2OpenSettings(tab: Int) { v2ShowSettings(pane: tab) }

    /// Settings as a page over the current place (B1.x); `pane` from the 0.5 tab numbers or the v2 list.
    func v2ShowSettings(pane: Int) { v2SettingsPane = pane; v2ShowPage("Settings") }
    func v2ShowPage(_ title: String) {
        v2Page = title
        showWindow(nil); window?.makeKeyAndOrderFront(nil)   // ⌘, from another window opens it in front
    }

    /// The page layer: over the centre item (the column and Plan fold while it shows), hidden when no page is open.
    func v2InstallPageHost() {
        let centre = centreItemRef.viewController.view
        let host = V2PageHostingView(rootView: AnyView(V2PageHost(model: model, win: win, controller: self)))
        host.sizingOptions = []
        host.translatesAutoresizingMaskIntoConstraints = false
        host.isHidden = true
        centre.addSubview(host)
        NSLayoutConstraint.activate([host.leadingAnchor.constraint(equalTo: centre.leadingAnchor), host.trailingAnchor.constraint(equalTo: centre.trailingAnchor),
                                     host.topAnchor.constraint(equalTo: centre.topAnchor), host.bottomAnchor.constraint(equalTo: centre.bottomAnchor)])
        v2PageHost = host
    }
    func v2OpenSearch(query: String) {
        if query.isEmpty { NSApp.sendAction(#selector(AppDelegate.showPalette(_:)), to: nil, from: nil) }
        else { (NSApp.delegate as? AppDelegate)?.showPalette(query: query) }
    }

    /// The window switcher's menu (A10.4): every window with its colour and count, then the window actions.
    func v2ShowWindowMenu() {
        let m = NSMenu()
        let header = NSMenuItem(title: "WINDOWS", action: nil, keyEquivalent: ""); header.isEnabled = false
        m.addItem(header)
        for c in MainWindowController.all {
            let n = model.items(in: c.win).count
            let i = MenuAction("\(c.win.name)    \(n)") { c.window?.makeKeyAndOrderFront(nil) }
            i.state = c === self ? .on : .off
            if let accent = WindowAccent(named: c.win.colour, on: model.themes.sidebar.tokens) {
                i.image = NSImage(size: NSSize(width: 9, height: 9), flipped: false) { r in accent.ink.nsColor.setFill(); NSBezierPath(ovalIn: r).fill(); return true }
            }
            m.addItem(i)
        }
        m.addItem(.separator())
        m.addItem(MenuAction("New Window  ⇧⌘N") { [weak self] in self?.newWorkspace() })
        m.addItem(MenuAction("New Window for This Repo  ⌥⌘N") { NSApp.sendAction(#selector(AppDelegate.newRoofWindow(_:)), to: nil, from: nil) })
        m.addItem(MenuAction("Rename Window…") { [weak self] in self?.win.promptRename() })
        let colours = NSMenu()
        let none = MenuAction("None") { [weak self] in self?.win.setColour(nil) }
        none.state = win.colour == nil ? .on : .off
        colours.addItem(none)
        for p in Sticker.rowColors {
            let i = MenuAction(p.name.capitalized) { [weak self] in self?.win.setColour(p.name) }
            i.state = win.colour == p.name ? .on : .off
            colours.addItem(i)
        }
        let colour = NSMenuItem(title: "Window Colour", action: nil, keyEquivalent: ""); colour.submenu = colours
        m.addItem(colour)
        m.addItem(MenuAction("Show All Windows  ⌃↑") { NSApp.sendAction(#selector(AppDelegate.toggleLaunchpad(_:)), to: nil, from: nil) })
        m.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    // MARK: Overlays

    func v2ShowPlanOverlay(hover: Bool = false, tab: Int? = nil) {
        guard isV2, v2PlanOverlay == nil, let root = window?.contentView else { return }
        let host = V2HoverHost(rootView: AnyView(V2PlanOverlay(model: model, win: win, controller: self)))
        if hover { host.onExit = { [weak self] in self?.v2HidePlanOverlay() } }
        host.sizingOptions = []
        host.translatesAutoresizingMaskIntoConstraints = false
        host.wantsLayer = true
        host.shadow = NSShadow()
        host.layer?.shadowOpacity = 0.25; host.layer?.shadowRadius = 12; host.layer?.shadowOffset = CGSize(width: -2, height: 0)
        root.addSubview(host, positioned: .above, relativeTo: nil)
        let top = (window?.contentLayoutGuide as? NSLayoutGuide)?.topAnchor ?? root.topAnchor
        NSLayoutConstraint.activate([
            host.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: win.focusStep == .focus ? 0 : -28),
            host.widthAnchor.constraint(equalToConstant: 300),
            host.topAnchor.constraint(equalTo: top),
            host.bottomAnchor.constraint(equalTo: splitView.bottomAnchor),
        ])
        v2PlanOverlay = host
        if let tab, tab > 0 { DispatchQueue.main.async { [weak self] in if let id = self?.win.id { PlanTabRequest.post(tab, window: id) } } }
    }

    func v2HidePlanOverlay() { v2PlanOverlay?.removeFromSuperview(); v2PlanOverlay = nil }

    func v2ShowEdgeReveal() {
        guard isV2, v2EdgeOverlay == nil, win.focusStep == .focus, let root = window?.contentView else { return }
        let host = V2HoverHost(rootView: AnyView(V2SessionColumn(model: model, win: win, controller: self, overlay: true)))
        host.sizingOptions = []
        host.translatesAutoresizingMaskIntoConstraints = false
        host.wantsLayer = true
        host.layer?.shadowOpacity = 0.25; host.layer?.shadowRadius = 12
        host.onExit = { [weak self] in self?.v2HideEdgeReveal() }
        root.addSubview(host, positioned: .above, relativeTo: nil)
        let top = (window?.contentLayoutGuide as? NSLayoutGuide)?.topAnchor ?? root.topAnchor
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            host.widthAnchor.constraint(equalToConstant: 280),
            host.topAnchor.constraint(equalTo: top),
            host.bottomAnchor.constraint(equalTo: splitView.bottomAnchor),
        ])
        v2EdgeOverlay = host
    }

    func v2HideEdgeReveal() { v2EdgeOverlay?.removeFromSuperview(); v2EdgeOverlay = nil }

    /// Esc leaves Focus, except when the terminal has the keyboard: there Esc belongs to the agent (Claude's
    /// interrupt), so it is never taken from it (0.5.2.9 behaviour wins; noted in the implementation notes).
    func v2InstallEscape() {
        v2EscMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.window === self.window else { return e }
            let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
            // A page (LAB-1084) owns Esc and ⌘[ while it shows: they close it before anything underneath sees them.
            if self.v2Page != nil, !ShortcutsSettings.isRecording {
                if e.keyCode == 53, mods.isEmpty, !(self.window?.firstResponder is NSTextView) { self.v2Page = nil; return nil }
                if e.keyCode == 33, mods == .command { self.v2Page = nil; return nil }   // ⌘[
            }
            // LAB-1286: Esc in a pane's Table view (when it has the keyboard) goes back to the live terminal first.
            if e.keyCode == 53, mods.isEmpty, self.terminalArea.escapeTable() { return nil }
            guard e.keyCode == 53, mods.isEmpty, self.win.place == .sessions else { return e }   // Focus is a Sessions thing
            guard self.win.focusStep == .focus else { return e }
            if self.window?.firstResponder is TerminalSurfaceView { return e }
            self.v2LeaveFocus()
            return nil
        }
    }
}

// MARK: Rail card

extension MainWindowController {
    /// LAB-3017 · the consumption card is open on screen: the rail shows (not folded) at step 2.
    var v2RailCardShown: Bool {
        win.railCardOpen && win.focusStep == .wide && v2RailItem?.isCollapsed == false
    }

    /// LAB-3017: while the card is open, Esc or a click outside the rail closes it (a click on the rail is the rail's:
    /// the card toggles, anywhere else closes). Only watched while open, so a closed card costs nothing.
    func v2WatchRailCard(_ open: Bool) {
        if let m = v2RailCardMonitor { NSEvent.removeMonitor(m); v2RailCardMonitor = nil }
        guard open else { return }
        v2RailCardMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] e in
            guard let self, let w = self.window, e.window === w, self.v2RailCardShown else { return e }
            if e.type == .keyDown {
                guard e.keyCode == 53 else { return e }   // Esc
                self.win.railCardOpen = false
                return nil
            }
            if let rail = self.v2RailItem?.viewController.view {
                let p = rail.convert(e.locationInWindow, from: nil)
                if rail.bounds.contains(p) { return e }
            }
            self.win.railCardOpen = false
            return e   // the click still does what it does there
        }
    }
}

// MARK: Hosts

/// The rail in the sidebar theme, below the toolbar band.
struct V2RailHost: View {
    @ObservedObject var model: AppModel
    @ObservedObject var win: WindowState
    let controller: MainWindowController
    var body: some View { V2Rail(model: model, win: win, controller: controller).themed(model.themes.sidebar, scale: win.textScale) }
}

struct V2DockHost: View {
    @ObservedObject var model: AppModel
    @ObservedObject var win: WindowState
    let controller: MainWindowController
    var body: some View { V2Dock(model: model, resources: model.resources, controller: controller, onLoops: win.place == .loops).themed(model.themes.sidebar, scale: 1) }
}

/// The Plan column: the 270 pt inspector at step 0 (today's Plan panel until M2 redraws it) or the edge tab.
struct V2PlanSlot: View {
    @ObservedObject var model: AppModel
    @ObservedObject var win: WindowState
    @ObservedObject var controller: MainWindowController
    var body: some View {
        // LAB-1736: the Plan is built once and kept under the edge tab (Wide, a narrow window) at its last width, so a
        // step between Full and Wide neither builds it again nor measures its text again (a third of the step's stall).
        GeometryReader { g in
            let edge = controller.v2PlanEdge
            ZStack(alignment: .topLeading) {
                V2PlanPanel(model: model, win: win, controller: controller).equatable()
                    .keptLaidOut(hidden: edge, minWidth: 200, room: g.size.width)
                if edge {
                    V2InspectorEdgeTab { tab in controller.v2ShowPlanOverlay(tab: tab) }
                        .themed(model.themes.plan, scale: win.textScale)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
        }
    }
}

/// LAB-1736 · the docked Plan, redrawn only by its own model and window changes. Built in V2PlanSlot's body, its close
/// action was a new closure each time, which SwiftUI counts as a change: the whole Plan redrew, hidden or not, each time
/// the controller published anything (2–3 times per step).
private struct V2PlanPanel: View, Equatable {
    let model: AppModel
    let win: WindowState
    let controller: MainWindowController
    var body: some View { PlanPanelView(model: model, win: win) { [weak controller] in controller?.togglePlanPanel() } }
    static func == (a: Self, b: Self) -> Bool { a.model === b.model && a.win === b.win && a.controller === b.controller }
}

/// The Plan slid over the terminal (C7.1).
struct V2PlanOverlay: View {
    @ObservedObject var model: AppModel
    @ObservedObject var win: WindowState
    let controller: MainWindowController
    var body: some View {
        // LAB-1274: the close button sits at the end of the panel's own tab row (it floated over the tabs before).
        PlanPanelView(model: model, win: win) { controller.v2HidePlanOverlay() }
    }
}

/// Ask the Plan panel to open a tab (the edge tab's Ticket and Notes).
enum PlanTabRequest {
    static let name = Notification.Name("oneroof.v2.planTab")
    /// Only that window's Plan switches tab (audit D5).
    static func post(_ tab: Int, window: String) { NotificationCenter.default.post(name: name, object: nil, userInfo: ["tab": tab, "window": window]) }
}

/// A thin strip on a window edge that reports the pointer resting there.
/// LAB-1829 · the window's left edge while the rail is folded: a drag of more than 24 pt to the right brings the
/// rail back (the resize cursor says it can be pulled). The outer 3 pt stay the window's own resize edge.
final class V2RailGrip: NSView {
    var onPull: (() -> Void)?
    private var startX: CGFloat?
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let sv = superview else { return nil }
        let p = convert(point, from: sv)
        return bounds.contains(p) && p.x >= 3 ? self : nil
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    /// A drag on a window in the background pulls the rail too (as a divider drag does), not just brings it forward.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { startX = event.locationInWindow.x }
    override func mouseDragged(with event: NSEvent) {
        guard let s = startX, event.locationInWindow.x - s > 24 else { return }
        startX = nil
        onPull?()
    }
    override func mouseUp(with event: NSEvent) { startX = nil }
}

final class V2EdgeTracker: NSView {
    var onEnter: (() -> Void)?
    /// LAB-1367 / LAB-1368: open only after the pointer rests at the edge for `V2Layout.edgeRevealDwell`; opening on
    /// contact made the panels flash whenever the pointer passed the edge.
    var dwell: TimeInterval = V2Layout.edgeRevealDwell
    /// How far from the strip the pointer may drift while resting (a window not flush with the screen edge).
    static let restSlack: CGFloat = 18
    private var pending: DispatchWorkItem?
    /// Never takes clicks: the avatars and the Plan under the strip stay clickable (tracking areas still fire).
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pending = nil
            if self.stillResting { self.onEnter?() }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + dwell, execute: work)
    }
    /// At fire time: still shown, in the key window, no button held (a window-edge resize drag is not a rest), and
    /// the pointer still at the edge (not carried on into the terminal).
    private var stillResting: Bool {
        guard !isHiddenOrHasHiddenAncestor, let w = window, w.isKeyWindow, NSEvent.pressedMouseButtons == 0 else { return false }
        let p = convert(w.mouseLocationOutsideOfEventStream, from: nil)
        return bounds.insetBy(dx: -Self.restSlack, dy: 0).contains(p)
    }
    /// Hiding a view does not always send mouseExited: a pending reveal must not fire for a hidden strip.
    override var isHidden: Bool { didSet { if isHidden { pending?.cancel(); pending = nil } } }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); pending?.cancel(); pending = nil }
}

/// A hosting view that reports the mouse leaving it (the edge-reveal overlay hides then).
final class V2HoverHost: NSHostingView<AnyView> {
    var onExit: (() -> Void)?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self && $0.userInfo?["v2"] != nil }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: ["v2": true]))
    }
    /// Hides a moment after the mouse leaves, and only if it has not come back (a row's menu or popover is open over
    /// the column, or the mouse just crossed its edge) (audit D9).
    override func mouseExited(with event: NSEvent) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self, let w = self.window else { return }
            let p = self.convert(w.mouseLocationOutsideOfEventStream, from: nil)
            if self.bounds.contains(p) || NSApp.windows.contains(where: { $0 !== w && $0.isVisible && $0.level.rawValue > w.level.rawValue && $0.className.contains("Popover") }) { return }
            self.onExit?()
        }
    }
}

