import AppKit
import SwiftUI
import OneRoofCore
import OneRoofWorkbench

/// LAB-3094 · real-gesture steps for the self-test script (`ONEROOF_SELFTEST_SCRIPT`), so a journey performs the gesture a
/// hand makes (press–drag–release, a two-finger scroll, a pinch, a key chord) as AppKit events through `NSApp`, and checks
/// what it did. Nothing here calls a view's handler directly: the events go through the app's event queue, its local
/// monitors, the window's hit testing and SwiftUI's gesture system, the same path a trackpad's events take.
///
/// Points are in the main window, from its top-left corner (title bar included), in points. A point is either `x,y` or a
/// selector on the window's accessibility tree, optionally with an edge and an offset:
///   `ax:<text>`       first element whose label, title, identifier or help contains <text> (case-insensitive)
///   `ax=<text>`       … equals <text>;   `#n` after it: the n-th match (1 = first)
///   `^left|^right|^top|^bottom|^topleft…`  that edge's midpoint instead of the centre;   `@dx,dy` added at the end
/// A token with spaces is written in double quotes: `"ax=Zoom in"`, `"ax:pane.resize.palette@0,40"`.
///
///   axdump <name>                       every accessibility element (role, id, label, frame) + every scroll view and
///                                       split view → <name>.ax.tsv (discovery: what a journey can point at)
///   hit <point>                         log the view and the accessibility element under a point
///   mdrag <from> <to> [steps] [hold]    press at <from>, drag to <to> in <steps> moves (default 16), release; [hold] ms
///                                       pause after the press (a drag that waits, as a hand does before moving)
///   mclick <point> [count]              a click (count 2 = double-click)
///   wheel <point> <dy> [dx] [n]         n (default 6) two-finger scroll events of dy/dx points each, with phases
///   wheelcmd <point> <dy> [n]           the same with ⌘ held (canvas zoom)
///   pinch <point> <total> [n]           a trackpad pinch: n (default 8) magnify events adding up to <total> (0.5 = +50 %)
///   key <chord>                         a key chord through the app (menus and SwiftUI shortcuts see it): cmd+= · cmd+- ·
///                                       cmd+0 · opt+cmd+0 · esc · left …
///   axexpect <selector> <prop> <op> <value>   CHECK on an element: prop x y w h (window points) · num (the first number in
///                                       its label/value) · label · exists (1/0) · count (how many match)
///   axmark <selector> <prop> <key>      remember it; a later `axexpect … @<key>` or `expect` compares with it
///   scrollexpect <point> <prop> <op> <value>   CHECK on the scroll view under the point: prop offset (y) · xoffset ·
///                                       height (visible) · docheight · width · docwidth
///   scrollmark <point> <prop> <key>     remember one of those
///   designer <recipe file>              Factory › Build › Designer on that recipe of the open project (as opening it does)
///   wbexpect <prop> <op> <value>        CHECK on the Designer's canvas: zoom (percent) · panx · pany · blocks · frames ·
///                                       x:<block id> · y:<block id> (graph points) · selected (block ids) · readonly
///   wbmark <prop> <key>                 remember one of those
///   blockcheck <block id>               CHECK the Designer block is drawn whole (its far side's pixels like its near side's)
///   fixture <dir>                       a writable copy of the bundled Acme 2015 reference at <dir>, opened under Designing
///   stickercheck <sticker>              CHECK a session row's sticker pill is compact (LAB-3085)
///   focusapp                            ask to make the test copy active (macOS 14+ refuses; mouse events go to the hit view)
/// Points may also be `blk:<block id>` (a Designer block, its top-left + 24,16) or `canvas` (the canvas's centre).
@MainActor
enum SelfTestGestures {
    static let verbs: Set<String> = ["axdump", "hit", "mdrag", "mclick", "wheel", "wheelcmd", "wheelmouse", "pinch", "key", "axexpect", "axmark",
                                     "scrollexpect", "scrollmark", "designer", "wbexpect", "wbmark", "zoomexpect", "zoommark", "focusapp", "stickercheck", "fixture", "blockcheck"]

    /// Handles a gesture step; false when `cmd` is not one. `done(delay)` continues the script.
    static func step(_ cmd: String, _ arg: String, app: AppDelegate, out: String, done: @escaping (Double) -> Void) -> Bool {
        guard verbs.contains(cmd) else { return false }
        let log = { (s: String) in SelfTestScript.log(out, s) }
        guard let w = window(app) else { log("  no main window"); done(0.2); return true }
        let p = tokens(arg)
        switch cmd {
        case "axdump":
            dump(w, to: out + "-" + (p.first ?? "ax") + ".ax.tsv")
            done(0.2)
        case "hit":
            guard let pt = p.first.flatMap({ point($0, in: w, log: log) }) else { done(0.2); return true }
            let view = w.contentView?.superview?.hitTest(eventPoint(pt, w))
            let el = w.accessibilityHitTest(screenPoint(pt, w))
            log("  HIT \(fmt(pt)) view=\(view.map { String(describing: type(of: $0)) } ?? "-") ax=\(describe(el))")
            done(0.2)
        case "mclick":
            guard let pt = p.first.flatMap({ point($0, in: w, log: log) }) else { done(0.2); return true }
            let n = p.count > 1 ? Int(p[1]) ?? 1 : 1
            var evs: [NSEvent] = []
            for c in 1...max(1, n) {
                if let d = mouse(.leftMouseDown, pt, w, clicks: c) { evs.append(d) }
                if let u = mouse(.leftMouseUp, pt, w, clicks: c) { evs.append(u) }
            }
            if !w.isKeyWindow { log("  note: the window is not key (run focusapp first); a click then only activates it") }
            post(evs, every: 0.03) { log("  clicked \(fmt(pt)) ×\(n)"); done(0.6) }
        case "mdrag":
            guard p.count >= 2, let a = point(p[0], in: w, log: log), let b = point(p[1], in: w, log: log) else {
                log("  bad mdrag '\(arg)'"); done(0.2); return true
            }
            let steps = p.count > 2 ? max(1, Int(p[2]) ?? 16) : 16
            let hold = p.count > 3 ? (Double(p[3]) ?? 0) / 1000 : 0
            var evs: [NSEvent] = []
            if let d = mouse(.leftMouseDown, a, w) { evs.append(d) }
            for i in 1...steps {
                let t = CGFloat(i) / CGFloat(steps)
                if let e = mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t), w) { evs.append(e) }
            }
            if let u = mouse(.leftMouseUp, b, w) { evs.append(u) }
            post(evs, every: 1.0 / 60, holdAfterFirst: hold) { log("  dragged \(fmt(a)) → \(fmt(b)) in \(steps) moves"); done(0.8) }
        case "wheel", "wheelcmd":
            guard p.count >= 2, let at = point(p[0], in: w, log: log), let dy = Double(p[1]) else { log("  bad wheel '\(arg)'"); done(0.2); return true }
            let dx = cmd == "wheel" && p.count > 2 ? Double(p[2]) ?? 0 : 0
            let n = max(1, Int(cmd == "wheel" ? (p.count > 3 ? p[3] : "6") : (p.count > 2 ? p[2] : "6")) ?? 6)
            var evs: [NSEvent] = []
            for i in 0..<n {
                let phase: Int64 = i == 0 ? 1 : 2   // began, changed …
                if let e = scroll(at, w, dy: dy, dx: dx, phase: phase, command: cmd == "wheelcmd") { evs.append(e) }
            }
            if let e = scroll(at, w, dy: 0, dx: 0, phase: 4, command: cmd == "wheelcmd") { evs.append(e) }   // … ended
            if let e = evs.first { log("  wheel event: window \(e.window?.windowNumber ?? -1) (main \(w.windowNumber)) at \(Int(e.locationInWindow.x)),\(Int(e.locationInWindow.y)) dy \(e.scrollingDeltaY) precise \(e.hasPreciseScrollingDeltas) phase \(e.phase.rawValue)") }
            post(evs, every: 1.0 / 60) { log("  scrolled at \(fmt(at)) \(n)×(\(dy),\(dx))\(cmd == "wheelcmd" ? " with ⌘" : "")"); done(0.8) }
        case "wheelmouse":   // LAB-3129: physical mouse-wheel scroll (non-continuous, no gesture phases, no ⌘) -> zooms around pointer
            guard p.count >= 2, let at = point(p[0], in: w, log: log), let dy = Double(p[1]) else { log("  bad wheelmouse '\(arg)'"); done(0.2); return true }
            let n = max(1, Int(p.count > 2 ? p[2] : "4") ?? 4)
            var evs: [NSEvent] = []
            for _ in 0..<n {
                if let e = mouseWheel(at, w, dy: dy) { evs.append(e) }
            }
            if let e = evs.first { log("  wheelmouse event: dy \(e.scrollingDeltaY) precise \(e.hasPreciseScrollingDeltas) phase \(e.phase.rawValue)") }
            post(evs, every: 1.0 / 60) { log("  mouse-wheeled at \(fmt(at)) \(n)×(\(dy))"); done(0.8) }
        case "pinch":
            guard p.count >= 2, let at = point(p[0], in: w, log: log), let total = Double(p[1]) else { log("  bad pinch '\(arg)'"); done(0.2); return true }
            let n = p.count > 2 ? max(1, Int(p[2]) ?? 8) : 8
            var evs: [NSEvent] = []
            if let e = magnify(at, w, 0, phase: 1) { evs.append(e) }
            for _ in 0..<n { if let e = magnify(at, w, total / Double(n), phase: 2) { evs.append(e) } }
            if let e = magnify(at, w, 0, phase: 4) { evs.append(e) }
            if evs.isEmpty { log("  pinch: could not make magnify events") }
            post(evs, every: 1.0 / 60) { log("  pinched at \(fmt(at)) by \(total) in \(n) steps (\(evs.first.map { "type \($0.type.rawValue)" } ?? "-"))"); done(0.8) }
        case "key":
            guard let chord = p.first, let evs = keyEvents(chord, w) else { log("  bad key '\(arg)'"); done(0.2); return true }
            post(evs, every: 0.02) { log("  key \(chord)"); done(0.8) }
        case "axexpect", "axmark":
            guard p.count >= (cmd == "axexpect" ? 4 : 3) else { log("  CHECK FAIL bad \(cmd) line '\(arg)'"); done(0.1); return true }
            let got = property(p[0], p[1], w)
            if cmd == "axmark" { SelfTestHarness.marks[p[2]] = got; log("  mark \(p[2]) = \(got)") } else {
                let raw = p[3...].joined(separator: " ")
                let want = raw.hasPrefix("@") ? (SelfTestHarness.marks[String(raw.dropFirst())] ?? raw) : raw
                let ok = SelfTestHarness.compare(got, p[2], want)
                log("  CHECK \(ok ? "PASS" : "FAIL") \(p[0]) \(p[1]) \(p[2]) \(raw) (got \(got))")
            }
            done(0.1)
        case "scrollexpect", "scrollmark":
            guard p.count >= (cmd == "scrollexpect" ? 4 : 3), let at = point(p[0], in: w, log: log) else {
                log("  CHECK FAIL bad \(cmd) line '\(arg)'"); done(0.1); return true
            }
            let got = scrollProperty(at, p[1], w)
            if cmd == "scrollmark" { SelfTestHarness.marks[p[2]] = got; log("  mark \(p[2]) = \(got)") } else {
                let raw = p[3...].joined(separator: " ")
                let want = raw.hasPrefix("@") ? (SelfTestHarness.marks[String(raw.dropFirst())] ?? raw) : raw
                let ok = SelfTestHarness.compare(got, p[2], want)
                log("  CHECK \(ok ? "PASS" : "FAIL") scroll@\(p[0]) \(p[1]) \(p[2]) \(raw) (got \(got))")
            }
            done(0.1)
        case "fixture":   // `fixture <dir>`: a writable copy of the bundled Acme 2015 reference at <dir>, opened under Designing
            let dst = (arg as NSString).expandingTildeInPath
            if let ref = ProjectCenter.referencePath {
                try? FileManager.default.removeItem(atPath: dst)
                try? FileManager.default.createDirectory(atPath: (dst as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                do {
                    try FileManager.default.copyItem(atPath: ref, toPath: dst)
                    ProjectCenter.shared.adopt(ProjectRef(name: (dst as NSString).lastPathComponent, path: dst, readOnly: false))
                    log("  fixture: \(dst)")
                } catch { log("  fixture: \(error)") }
            } else { log("  fixture: no bundled reference") }
            done(2)
        case "blockcheck":   // LAB-3102: `blockcheck <block id>`: the Designer block is drawn whole (its far side like its near side)
            guard let m = FactoryBuildCenter.shared.designer, let c = canvasFrame(w), let g = m.layout.positions[arg],
                  let placed = m.scene.blocks.first(where: { $0.block.id == arg }),
                  let view = w.contentView?.superview ?? w.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { log("  CHECK FAIL block \(arg) drawn whole (no block)"); done(0.1); return true }
            view.cacheDisplay(in: view.bounds, to: rep)
            let sx = Double(rep.pixelsWide) / Double(view.bounds.width), sy = Double(rep.pixelsHigh) / Double(view.bounds.height)
            let top = Double(w.frame.height - view.bounds.height)   // the title bar is in the window points, not in the view
            let x0 = Double(c.minX) + g.x * m.zoom + m.pan.width, y0 = Double(c.minY) + g.y * m.zoom + m.pan.height
            let bw = placed.rect.width * m.zoom, bh = placed.rect.height * m.zoom
            let yy = y0 + bh * 0.3 - top
            func px(_ x: Double) -> (Double, Double, Double)? {
                guard let col = rep.colorAt(x: Int(x * sx), y: Int(yy * sy))?.usingColorSpace(.sRGB) else { return nil }
                return (Double(col.redComponent), Double(col.greenComponent), Double(col.blueComponent))
            }
            let near = px(x0 + bw * 0.12), far = px(x0 + bw * 0.88)
            let same = near.flatMap { n in far.map { f in abs(n.0 - f.0) < 0.015 && abs(n.1 - f.1) < 0.015 && abs(n.2 - f.2) < 0.015 } } ?? false
            let fmt3 = { (t: (Double, Double, Double)?) in t.map { String(format: "%.2f,%.2f,%.2f", $0.0, $0.1, $0.2) } ?? "-" }
            log("  CHECK \(same ? "PASS" : "FAIL") block \(arg) drawn whole at \(Int((m.zoom * 100).rounded())) % (block \(Int(x0)),\(Int(y0)) \(Int(bw))×\(Int(bh)) · near \(fmt3(near)) far \(fmt3(far)))")
            done(0.1)
        case "stickercheck":   // LAB-3085: a session row's sticker pill, measured as the row draws it
            let st = Sticker.resolve(p.first ?? "shipped")
            let host = NSHostingView(rootView: StickerTag(sticker: st, size: StickerTag.rowSize, bold: true).themed(app.model.themes.sidebar))
            let h = host.fittingSize.height, wd = host.fittingSize.width
            let ok = h <= 19 && StickerTag.rowSize <= 11.5
            log("  CHECK \(ok ? "PASS" : "FAIL") sticker pill compact (got \(Int(wd.rounded()))×\(Int(h.rounded())) pt, \(StickerTag.rowSize) pt text)")
            done(0.1)
        case "focusapp":   // the test copy becomes the active app and its window key, as a hand's first click makes it
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { log("  active \(NSApp.isActive) key \(w.isKeyWindow)"); done(0.1) }
        case "designer":
            let fb = FactoryBuildCenter.shared
            app.main.v2Open(.factory)
            fb.mode = .build
            do {
                let url = URL(fileURLWithPath: ProjectCenter.shared.current.path).appendingPathComponent(arg)
                let m = fb.attach(try WorkbenchModel.designer(recipe: url, readOnly: ProjectCenter.shared.current.readOnly))
                fb.designer = m; fb.tab = .designer
                DispatchQueue.main.async { m.fit() }
                log("  designer \(arg): \(m.graph.blocks.count) blocks")
            } catch { log("  designer: \(error)") }
            done(2.5)
        case "wbexpect", "wbmark":
            guard p.count >= (cmd == "wbexpect" ? 3 : 2) else { log("  CHECK FAIL bad \(cmd) line '\(arg)'"); done(0.1); return true }
            let got = canvasProperty(p[0])
            if cmd == "wbmark" { SelfTestHarness.marks[p[1]] = got; log("  mark \(p[1]) = \(got)") } else {
                let raw = p[2...].joined(separator: " ")
                let want = raw.hasPrefix("@") ? (SelfTestHarness.marks[String(raw.dropFirst())] ?? raw) : raw
                let ok = SelfTestHarness.compare(got, p[1], want)
                log("  CHECK \(ok ? "PASS" : "FAIL") canvas \(p[0]) \(p[1]) \(raw) (got \(got))")
            }
            done(0.1)
        case "zoomexpect", "zoommark":
            guard p.count >= (cmd == "zoomexpect" ? 3 : 2) else { log("  CHECK FAIL bad \(cmd) line '\(arg)'"); done(0.1); return true }
            let got: String
            if p[0].hasPrefix("btn:") {
                let key = "zoom." + String(p[0].dropFirst(4))
                got = ChartZoomRegistry.shared.buttonView(for: key) != nil ? "1" : "0"
            } else {
                got = ChartZoomRegistry.shared.percent(for: p[0]).map(String.init) ?? "none"
            }
            if cmd == "zoommark" { SelfTestHarness.marks[p[1]] = got; log("  mark \(p[1]) = \(got)") } else {
                let raw = p[2...].joined(separator: " ")
                let want = raw.hasPrefix("@") ? (SelfTestHarness.marks[String(raw.dropFirst())] ?? raw) : raw
                let ok = SelfTestHarness.compare(got, p[1], want)
                log("  CHECK \(ok ? "PASS" : "FAIL") zoom \(p[0]) \(p[1]) \(raw) (got \(got))")
            }
            done(0.1)
        default: return false
        }
        return true
    }

    /// The visible canvas's frame in window points (its scroll-and-pinch catcher has the canvas's frame).
    /// When `id` is set, matches the catcher whose `identifier` equals `id` (LAB-3121).
    static func canvasFrame(_ w: NSWindow, id: String? = nil) -> CGRect? {
        var found: NSView?
        func walk(_ v: NSView) {
            if found == nil, String(describing: type(of: v)).contains("CatcherView"), !v.isHiddenOrHasHiddenAncestor {
                if let id {
                    if v.identifier?.rawValue == id && v.bounds.width > 30 { found = v }
                } else if v.bounds.width > 50 {
                    found = v
                }
            }
            v.subviews.forEach(walk)
        }
        if let root = w.contentView { walk(root) }
        guard let v = found else { return nil }
        return windowRect(w.convertToScreen(v.convert(v.bounds, to: nil)), w)
    }

    /// The Designer canvas's state, for `wbexpect` / `wbmark`.
    static func canvasProperty(_ prop: String) -> String {
        guard let m = FactoryBuildCenter.shared.designer else { return "none" }
        let r = { (d: Double) in "\(Int(d.rounded()))" }
        switch prop {
        case "zoom": return r(m.zoom * 100)
        case "panx": return r(m.pan.width)
        case "pany": return r(m.pan.height)
        case "blocks": return "\(m.graph.blocks.count)"
        case "frames": return "\(m.layout.frames.count)"
        case "readonly": return m.readOnly ? "1" : "0"
        case "selected": return m.selection.blockIds.sorted().joined(separator: ",")
        default:
            let parts = prop.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2, let pos = m.layout.positions[parts[1]] else { return "none" }
            return parts[0] == "x" ? r(pos.x) : r(pos.y)
        }
    }

    // MARK: - Window and coordinates

    static func window(_ app: AppDelegate) -> NSWindow? {
        app.model.activeWindowId.flatMap(MainWindowController.forWorkspace)?.window ?? app.main.window
    }
    /// Window top-left points → the event's window coordinates (bottom-left origin).
    static func eventPoint(_ p: CGPoint, _ w: NSWindow) -> NSPoint { NSPoint(x: p.x, y: w.frame.height - p.y) }
    /// Window top-left points → Cocoa screen coordinates (bottom-left origin of the main screen).
    static func screenPoint(_ p: CGPoint, _ w: NSWindow) -> NSPoint { NSPoint(x: w.frame.minX + p.x, y: w.frame.maxY - p.y) }
    /// Window top-left points → Quartz global coordinates (top-left origin of the main screen).
    static func globalPoint(_ p: CGPoint, _ w: NSWindow) -> CGPoint {
        let h = NSScreen.screens.first?.frame.height ?? 0
        let s = screenPoint(p, w)
        return CGPoint(x: s.x, y: h - s.y)
    }
    /// A Cocoa screen rect → window top-left rect.
    static func windowRect(_ r: NSRect, _ w: NSWindow) -> CGRect {
        CGRect(x: r.minX - w.frame.minX, y: w.frame.maxY - r.maxY, width: r.width, height: r.height)
    }
    static func fmt(_ p: CGPoint) -> String { "\(Int(p.x.rounded())),\(Int(p.y.rounded()))" }

    /// Splits on spaces, keeping "double-quoted" tokens whole.
    static func tokens(_ s: String) -> [String] {
        var out: [String] = [], cur = "", quoted = false
        for ch in s {
            if ch == "\"" { quoted.toggle(); continue }
            if ch == " " && !quoted { if !cur.isEmpty { out.append(cur); cur = "" }; continue }
            cur.append(ch)
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    // MARK: - Accessibility

    struct Node { let obj: NSObject; let role: String; let id: String; let label: String; let value: String; let frame: CGRect }

    static func text(_ any: Any?) -> String {
        if let s = any as? String { return s }
        if let s = any as? NSAttributedString { return s.string }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }

    /// Every accessibility element of the window, depth first (capped), with its frame in window points.
    static func nodes(_ w: NSWindow) -> [Node] {
        var out: [Node] = []
        var seen = Set<ObjectIdentifier>()
        func walk(_ o: NSObject, _ depth: Int) {
            guard out.count < 6000, depth < 60, seen.insert(ObjectIdentifier(o)).inserted else { return }
            if let e = o as? NSAccessibilityProtocol {
                let f = e.accessibilityFrame()
                let label = e.accessibilityLabel() ?? ""
                let title = e.accessibilityTitle() ?? ""
                let help = e.accessibilityHelp() ?? ""
                let value = text(e.accessibilityValue())
                let id = e.accessibilityIdentifier() ?? ""
                let role = e.accessibilityRole()?.rawValue ?? ""
                let all = [label, title, help].filter { !$0.isEmpty }.joined(separator: " | ")
                if (f.width > 0 || f.height > 0) && (!(o is NSView) || e.isAccessibilityElement()) {
                    out.append(Node(obj: o, role: role, id: id, label: all, value: value, frame: windowRect(f, w)))
                }
                for c in e.accessibilityChildren() ?? [] { if let c = c as? NSObject { walk(c, depth + 1) } }
            }
            // Ignored container views hide their subviews' elements (SwiftUI's hosting views among them): walk the views too.
            if let v = o as? NSView { for sv in v.subviews where !sv.isHiddenOrHasHiddenAncestor { walk(sv, depth + 1) } }
            if let w = o as? NSWindow, let root = w.contentView?.superview ?? w.contentView { walk(root, depth + 1) }
        }
        walk(w, 0)
        return out
    }

    static func describe(_ any: Any?) -> String {
        guard let o = any as? NSObject, let e = o as? NSAccessibilityProtocol else { return "-" }
        return "\(e.accessibilityRole()?.rawValue ?? "?") '\(e.accessibilityLabel() ?? "")'"
    }

    /// The elements a selector picks (all matches, in tree order).
    static func matches(_ sel: String, _ w: NSWindow) -> [Node] {
        let exact = sel.hasPrefix("ax="), body = String(sel.dropFirst(3))
        guard sel.hasPrefix("ax:") || exact, !body.isEmpty else { return [] }
        return nodes(w).filter { n in
            let fields = [n.id, n.label] + n.label.components(separatedBy: " | ")
            return exact ? fields.contains { $0.caseInsensitiveCompare(body) == .orderedSame }
                         : fields.contains { $0.localizedCaseInsensitiveContains(body) }
        }
    }

    /// Splits `ax:text#2^right@4,0` → (selector, index, edge, offset).
    static func parse(_ token: String) -> (sel: String, index: Int, edge: String, off: CGPoint) {
        var s = token, off = CGPoint.zero, edge = "", index = 1
        if let at = s.range(of: "@", options: .backwards) {
            let v = s[at.upperBound...].split(separator: ",").compactMap { Double($0) }
            if v.count == 2 { off = CGPoint(x: v[0], y: v[1]); s = String(s[..<at.lowerBound]) }
        }
        if let c = s.range(of: "^", options: .backwards) { edge = String(s[c.upperBound...]); s = String(s[..<c.lowerBound]) }
        if let h = s.range(of: "#", options: .backwards), let n = Int(s[h.upperBound...]) { index = n; s = String(s[..<h.lowerBound]) }
        return (s, index, edge, off)
    }

    static func element(_ token: String, _ w: NSWindow) -> Node? {
        let q = parse(token)
        let all = matches(q.sel, w)
        return all.indices.contains(q.index - 1) ? all[q.index - 1] : nil
    }

    static func point(_ token: String, in w: NSWindow, log: (String) -> Void) -> CGPoint? {
        let q = parse(token)
        if q.sel.hasPrefix("zoom:") {
            let key = "zoom." + String(q.sel.dropFirst(5))
            guard let v = ChartZoomRegistry.shared.buttonView(for: key) else { log("  no zoom button for '\(token)'"); return nil }
            w.contentView?.layoutSubtreeIfNeeded()
            let r = windowRect(w.convertToScreen(v.convert(v.bounds, to: nil)), w)
            return CGPoint(x: r.midX + q.off.x, y: r.midY + q.off.y)
        }
        if q.sel == "canvas" || q.sel.hasPrefix("canvas:") {
            let cid = q.sel.hasPrefix("canvas:") ? String(q.sel.dropFirst(7)) : nil
            guard let c = canvasFrame(w, id: cid) else { log("  no canvas for '\(token)'"); return nil }
            return CGPoint(x: c.midX + q.off.x, y: c.midY + q.off.y)
        }
        if q.sel.hasPrefix("blk:") {   // a Designer block (its top-left + 24,16 on screen)
            guard let m = FactoryBuildCenter.shared.designer, let c = canvasFrame(w) else { log("  no canvas for '\(token)'"); return nil }
            guard let g = m.layout.positions[String(q.sel.dropFirst(4))] else { log("  no block '\(token)'"); return nil }
            return CGPoint(x: c.minX + g.x * m.zoom + m.pan.width + 24 + q.off.x, y: c.minY + g.y * m.zoom + m.pan.height + 16 + q.off.y)
        }
        if !q.sel.hasPrefix("ax") {
            let v = q.sel.split(separator: ",").compactMap { Double($0) }
            guard v.count == 2 else { log("  bad point '\(token)'"); return nil }
            return CGPoint(x: v[0] + q.off.x, y: v[1] + q.off.y)
        }
        guard let n = element(token, w) else { log("  no element for '\(token)'"); return nil }
        let r = n.frame
        var p = CGPoint(x: r.midX, y: r.midY)
        switch q.edge {
        case "left": p.x = r.minX
        case "right": p.x = r.maxX
        case "top": p.y = r.minY
        case "bottom": p.y = r.maxY
        case "topleft": p = CGPoint(x: r.minX, y: r.minY)
        case "topright": p = CGPoint(x: r.maxX, y: r.minY)
        case "bottomleft": p = CGPoint(x: r.minX, y: r.maxY)
        case "bottomright": p = CGPoint(x: r.maxX, y: r.maxY)
        default: break
        }
        return CGPoint(x: p.x + q.off.x, y: p.y + q.off.y)
    }

    static func property(_ token: String, _ prop: String, _ w: NSWindow) -> String {
        if prop == "count" { return "\(matches(parse(token).sel, w).count)" }
        guard let n = element(token, w) else { return prop == "exists" ? "0" : "none" }
        switch prop {
        case "exists": return "1"
        case "x": return "\(Int(n.frame.minX.rounded()))"
        case "y": return "\(Int(n.frame.minY.rounded()))"
        case "w": return "\(Int(n.frame.width.rounded()))"
        case "h": return "\(Int(n.frame.height.rounded()))"
        case "label": return n.label
        case "value": return n.value
        case "num":
            let s = n.value.isEmpty ? n.label : n.value
            if let r = s.range(of: #"-?[0-9]+(\.[0-9]+)?"#, options: .regularExpression) { return String(s[r]) }
            return "none"
        default: return "none"
        }
    }

    // MARK: - Scroll views

    static func scrollViews(_ w: NSWindow) -> [NSScrollView] {
        var out: [NSScrollView] = []
        func walk(_ v: NSView) {
            if let sv = v as? NSScrollView, !sv.isHiddenOrHasHiddenAncestor { out.append(sv) }
            v.subviews.forEach(walk)
        }
        if let root = w.contentView?.superview ?? w.contentView { walk(root) }
        return out
    }

    /// The innermost visible scroll view whose frame holds the point.
    static func scrollView(at p: CGPoint, _ w: NSWindow) -> NSScrollView? {
        let e = eventPoint(p, w)
        return scrollViews(w).last { sv in sv.convert(sv.bounds, to: nil).contains(e) }
    }

    static func scrollProperty(_ p: CGPoint, _ prop: String, _ w: NSWindow) -> String {
        // The offsets belong to the innermost view that scrolls that way (a horizontal table scrolled under the point
        // must not hide the page that scrolls vertically around it).
        let e = eventPoint(p, w)
        let under = scrollViews(w).filter { $0.convert($0.bounds, to: nil).contains(e) }
        let vertical = under.last { ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 1 }
        let horizontal = under.last { ($0.documentView?.frame.width ?? 0) > $0.contentView.bounds.width + 1 }
        let pick = prop == "offset" ? (vertical ?? under.last) : prop == "xoffset" ? (horizontal ?? under.last) : under.last
        guard let sv = pick else { return "none" }
        let clip = sv.contentView, doc = sv.documentView?.frame.size ?? .zero
        let flipped = sv.documentView?.isFlipped ?? true
        let y = flipped ? clip.bounds.origin.y : max(0, doc.height - clip.bounds.height - clip.bounds.origin.y)
        switch prop {
        case "offset": return "\(Int(y.rounded()))"
        case "xoffset": return "\(Int(clip.bounds.origin.x.rounded()))"
        case "height": return "\(Int(clip.bounds.height.rounded()))"
        case "width": return "\(Int(clip.bounds.width.rounded()))"
        case "docheight": return "\(Int(doc.height.rounded()))"
        case "docwidth": return "\(Int(doc.width.rounded()))"
        default: return "none"
        }
    }

    static func dump(_ w: NSWindow, to path: String) {
        var lines = ["kind\trole\tid\tlabel\tvalue\tx\ty\tw\th"]
        let r = { (f: CGRect) in "\(Int(f.minX))\t\(Int(f.minY))\t\(Int(f.width))\t\(Int(f.height))" }
        for n in nodes(w) {
            let clean = { (s: String) in s.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ").prefix(120) }
            lines.append("ax\t\(n.role)\t\(clean(n.id))\t\(clean(n.label))\t\(clean(n.value))\t\(r(n.frame))")
        }
        for sv in scrollViews(w) {
            let f = windowRect(sv.window.map { $0.convertToScreen(sv.convert(sv.bounds, to: nil)) } ?? .zero, w)
            let doc = sv.documentView?.frame.size ?? .zero
            lines.append("scroll\t\(sv.hasVerticalScroller ? "v" : "")\(sv.hasHorizontalScroller ? "h" : "")\t\(String(describing: type(of: sv.documentView ?? sv)))\tdoc \(Int(doc.width))×\(Int(doc.height)) at \(Int(sv.contentView.bounds.origin.y))\t\t\(r(f))")
        }
        func splits(_ v: NSView) {
            if let s = v as? NSSplitView {
                let f = windowRect(w.convertToScreen(s.convert(s.bounds, to: nil)), w)
                lines.append("split\t\(s.isVertical ? "vertical" : "horizontal")\t\(String(describing: type(of: s)))\tpanes \(s.arrangedSubviews.map { "\(Int(s.isVertical ? $0.frame.width : $0.frame.height))" }.joined(separator: ","))\t\t\(r(f))")
            }
            v.subviews.forEach(splits)
        }
        if let root = w.contentView { splits(root) }
        try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }

    // MARK: - Events

    static var clock: TimeInterval = 0
    static func now() -> TimeInterval { clock = max(clock + 0.001, ProcessInfo.processInfo.systemUptime); return clock }

    nonisolated(unsafe) static var eventNumber: Int64 = 9000
    /// A mouse event made as the system makes one (a CGEvent underneath, as SwiftUI's gesture system reads it), tied to
    /// the window (see `attach`).
    static func mouse(_ type: NSEvent.EventType, _ p: CGPoint, _ w: NSWindow, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) -> NSEvent? {
        let cgType: CGEventType = type == .leftMouseDown ? .leftMouseDown : type == .leftMouseUp ? .leftMouseUp : .leftMouseDragged
        guard let cg = CGEvent(mouseEventSource: nil, mouseType: cgType, mouseCursorPosition: globalPoint(p, w), mouseButton: .left) else { return nil }
        if type == .leftMouseDown { eventNumber += 1 }
        cg.setIntegerValueField(.mouseEventNumber, value: eventNumber)
        cg.setIntegerValueField(.mouseEventClickState, value: Int64(clicks))
        cg.setDoubleValueField(.mouseEventPressure, value: type == .leftMouseUp ? 0 : 1)
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(w.windowNumber))
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(w.windowNumber))
        cg.timestamp = CGEventTimestamp(now() * 1_000_000_000)
        if flags.contains(.shift) { cg.flags.insert(.maskShift) }
        if flags.contains(.command) { cg.flags.insert(.maskCommand) }
        if flags.contains(.option) { cg.flags.insert(.maskAlternate) }
        return attach(NSEvent(cgEvent: cg), to: w, at: p)
    }

    /// A trackpad-style scroll (pixel deltas, a phase), aimed at the window under the point.
    static func scroll(_ p: CGPoint, _ w: NSWindow, dy: Double, dx: Double, phase: Int64, command: Bool) -> NSEvent? {
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(dy.rounded()), wheel2: Int32(dx.rounded()), wheel3: 0) else { return nil }
        cg.location = globalPoint(p, w)
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: dy)
        cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: dx)
        cg.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: dy)
        cg.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: dx)
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(w.windowNumber))
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(w.windowNumber))
        if command { cg.flags = .maskCommand }
        return attach(NSEvent(cgEvent: cg), to: w, at: p)
    }

    /// A physical mouse-wheel scroll (line units, non-continuous, no trackpad phase, no ⌘; LAB-3129).
    static func mouseWheel(_ p: CGPoint, _ w: NSWindow, dy: Double) -> NSEvent? {
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: Int32(dy.rounded()), wheel2: 0, wheel3: 0) else { return nil }
        cg.location = globalPoint(p, w)
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 0)
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: 0)
        cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(w.windowNumber))
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(w.windowNumber))
        return attach(NSEvent(cgEvent: cg), to: w, at: p)
    }

    /// An event made from a CGEvent has no window and its location is on the screen; the system's own scroll and
    /// magnify events carry the window under the pointer. AppKit has no public way to set it, so (self-test only, as
    /// Chromium's and WebKit's event tests do) the event's class answers `window`, `windowNumber` and `locationInWindow`
    /// from a table for the events this harness made; every other event is untouched.
    static func attach(_ e: NSEvent?, to w: NSWindow, at p: CGPoint) -> NSEvent? {
        guard let e else { return nil }
        SyntheticEventTable.install(on: type(of: e))
        SyntheticEventTable.rows[ObjectIdentifier(e)] = (w, eventPoint(p, w))
        SyntheticEventTable.keep.append(e)
        if SyntheticEventTable.keep.count > 400 {
            for old in SyntheticEventTable.keep.prefix(200) { SyntheticEventTable.rows[ObjectIdentifier(old)] = nil }
            SyntheticEventTable.keep.removeFirst(200)
        }
        return e
    }

    /// A trackpad magnify event (NSEventTypeGesture with the zoom subtype, as the trackpad driver makes it).
    static func magnify(_ p: CGPoint, _ w: NSWindow, _ m: Double, phase: Int64) -> NSEvent? {
        guard let cg = CGEvent(source: nil) else { return nil }
        cg.type = CGEventType(rawValue: 29)!   // NSEventTypeGesture
        cg.location = globalPoint(p, w)
        cg.setIntegerValueField(CGEventField(rawValue: 110)!, value: 8)       // gesture HID type: zoom
        cg.setDoubleValueField(CGEventField(rawValue: 113)!, value: m)        // magnification
        cg.setIntegerValueField(CGEventField(rawValue: 132)!, value: phase)   // 1 began · 2 changed · 4 ended
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(w.windowNumber))
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(w.windowNumber))
        guard let e = attach(NSEvent(cgEvent: cg), to: w, at: p), e.type == .magnify else { return nil }
        return e
    }

    static func keyEvents(_ chord: String, _ w: NSWindow) -> [NSEvent]? {
        var flags: NSEvent.ModifierFlags = []
        let parts = chord.lowercased().split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        // "cmd+=" → ["cmd", "="]; "cmd++" → ["cmd", "", ""] (a plus key)
        var key = parts.last ?? ""
        if key.isEmpty && parts.count >= 2 { key = "+" }
        for m in parts.dropLast() where !m.isEmpty {
            switch m {
            case "cmd": flags.insert(.command)
            case "opt", "alt": flags.insert(.option)
            case "ctrl": flags.insert(.control)
            case "shift": flags.insert(.shift)
            default: return nil
            }
        }
        let named: [String: (String, UInt16)] = ["esc": ("\u{1b}", 53), "left": ("\u{F702}", 123), "right": ("\u{F703}", 124),
                                                 "down": ("\u{F701}", 125), "up": ("\u{F700}", 126), "return": ("\r", 36),
                                                 "delete": ("\u{7f}", 51), "tab": ("\t", 48)]
        let codes: [String: UInt16] = ["=": 24, "-": 27, "0": 29, "1": 18, "2": 19, "3": 20, "+": 24, "a": 0, "k": 40, "z": 6, "r": 15, "s": 1]
        let (chars, code) = named[key] ?? (key, codes[key] ?? 0)
        func ev(_ t: NSEvent.EventType) -> NSEvent? {
            NSEvent.keyEvent(with: t, location: .zero, modifierFlags: flags, timestamp: now(), windowNumber: w.windowNumber, context: nil,
                             characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)
        }
        guard let d = ev(.keyDown), let u = ev(.keyUp) else { return nil }
        return [d, u]
    }

    /// Delivers events one per tick. Scroll and magnify go through `NSApp.sendEvent` (local monitors, then the window).
    /// Mouse events go to the view under the press, as the window would send them to a key window: the test copy runs
    /// behind the owner's apps and macOS no longer lets an app activate itself, so a press through the window would only
    /// try to activate it. A view that tracks the mouse in its own loop (a split view's divider, a control) gets the
    /// press last, with the drags and the release already queued, as `SelfTest.dragDivider` does.
    static func post(_ evs: [NSEvent], every dt: TimeInterval, holdAfterFirst: TimeInterval = 0, then: @escaping () -> Void) {
        var i = 0
        var target: NSView?
        func finish() { SyntheticPointer.down = false; SyntheticPointer.location = nil; then() }
        func next() {
            guard i < evs.count else { finish(); return }
            let e = evs[i]
            if [.leftMouseDown, .leftMouseDragged, .leftMouseUp].contains(e.type), let w = e.window {
                SyntheticPointer.install()
                SyntheticPointer.down = e.type != .leftMouseUp
                SyntheticPointer.location = w.convertPoint(toScreen: e.locationInWindow)
                if e.type == .leftMouseDown {
                    target = (w.contentView?.superview ?? w.contentView)?.hitTest(e.locationInWindow)
                    if let t = target, tracksItself(t) {
                        // The rest of this gesture (to the release) queued first, then the press: its loop reads them.
                        var j = i + 1
                        while j < evs.count { NSApp.postEvent(evs[j], atStart: false); if evs[j].type == .leftMouseUp { break }; j += 1 }
                        t.mouseDown(with: e)
                        i = j + 1
                        DispatchQueue.main.asyncAfter(deadline: .now() + dt) { next() }
                        return
                    }
                }
                switch e.type {
                case .leftMouseDown: target?.mouseDown(with: e)
                case .leftMouseDragged: target?.mouseDragged(with: e)
                default: target?.mouseUp(with: e); target = nil
                }
            } else if [.scrollWheel, .magnify].contains(e.type) {
                NSApp.sendEvent(e)
            } else if e.type == .keyDown, let w = e.window {
                // As AppKit does for the key window: a chord is a key equivalent (the window's views, SwiftUI shortcuts
                // among them, then the menus); a plain key goes to the first responder.
                if !e.modifierFlags.intersection([.command, .control]).isEmpty {
                    if !w.performKeyEquivalent(with: e) { _ = NSApp.mainMenu?.performKeyEquivalent(with: e) }
                } else { w.sendEvent(e) }
            } else if e.type == .keyUp {
                // nothing: the press did the work
            } else {
                NSApp.postEvent(e, atStart: false)
            }
            let wait = i == 0 && holdAfterFirst > 0 ? holdAfterFirst : dt
            i += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { next() }
        }
        next()
    }

    /// Views that run their own mouse-tracking loop on a press (AppKit's split view divider, controls, scrollers).
    static func tracksItself(_ v: NSView) -> Bool {
        var cur: NSView? = v
        while let c = cur {
            if (c === v && c is NSSplitView) || c is NSScroller || c is NSControl { return true }
            if String(describing: type(of: c)).hasPrefix("NSHostingView") || String(describing: type(of: c)).contains("HostingView") { return false }
            cur = c.superview
        }
        return false
    }
}

/// LAB-3094 · the window and location of the scroll and magnify events the harness made (see `SelfTestGestures.attach`).
enum SyntheticEventTable {
    nonisolated(unsafe) static var rows: [ObjectIdentifier: (NSWindow, NSPoint)] = [:]
    nonisolated(unsafe) static var keep: [NSEvent] = []
    nonisolated(unsafe) static var done = Set<ObjectIdentifier>()

    static func install(on cls: AnyClass) {
        guard done.insert(ObjectIdentifier(cls)).inserted else { return }
        swap(cls, #selector(getter: NSEvent.window), #selector(NSEvent.st_window))
        swap(cls, #selector(getter: NSEvent.windowNumber), #selector(NSEvent.st_windowNumber))
        swap(cls, #selector(getter: NSEvent.locationInWindow), #selector(NSEvent.st_locationInWindow))
    }
    private static func swap(_ cls: AnyClass, _ original: Selector, _ replacement: Selector) {
        guard let o = class_getInstanceMethod(cls, original), let r = class_getInstanceMethod(cls, replacement) else { return }
        // Give the class its own copy of both first, so a superclass's methods are never exchanged.
        class_addMethod(cls, original, method_getImplementation(o), method_getTypeEncoding(o))
        class_addMethod(cls, replacement, method_getImplementation(r), method_getTypeEncoding(r))
        if let o2 = class_getInstanceMethod(cls, original), let r2 = class_getInstanceMethod(cls, replacement) { method_exchangeImplementations(o2, r2) }
    }
}

/// LAB-3094 · while the harness presses the mouse, `NSEvent.pressedMouseButtons` and `NSEvent.mouseLocation` answer as
/// the hardware would (button 1 down, the pointer where the drag is): AppKit and SwiftUI read them while tracking a drag.
enum SyntheticPointer {
    nonisolated(unsafe) static var down = false
    nonisolated(unsafe) static var location: NSPoint?   // screen (Cocoa) coordinates
    nonisolated(unsafe) static var installed = false
    static func install() {
        guard !installed else { return }
        installed = true
        guard let meta = object_getClass(NSEvent.self) else { return }
        for (o, r) in [(#selector(getter: NSEvent.pressedMouseButtons), #selector(NSEvent.st_pressedMouseButtons)),
                       (#selector(getter: NSEvent.mouseLocation), #selector(NSEvent.st_mouseLocation))] {
            if let a = class_getClassMethod(NSEvent.self, o), let b = class_getClassMethod(NSEvent.self, r) {
                class_addMethod(meta, o, method_getImplementation(a), method_getTypeEncoding(a))
                if let a2 = class_getClassMethod(NSEvent.self, o) { method_exchangeImplementations(a2, b) }
            }
        }
    }
}

extension NSEvent {
    @objc class func st_pressedMouseButtons() -> Int { SyntheticPointer.down ? 1 : st_pressedMouseButtons() }
    @objc class func st_mouseLocation() -> NSPoint { SyntheticPointer.location ?? st_mouseLocation() }
    // After the exchange these names call the original getters.
    @objc func st_window() -> NSWindow? {
        if let row = SyntheticEventTable.rows[ObjectIdentifier(self)] { return row.0 }
        return st_window()
    }
    @objc func st_windowNumber() -> Int {
        if let row = SyntheticEventTable.rows[ObjectIdentifier(self)] { return row.0.windowNumber }
        return st_windowNumber()
    }
    @objc func st_locationInWindow() -> NSPoint {
        if let row = SyntheticEventTable.rows[ObjectIdentifier(self)] { return row.1 }
        return st_locationInWindow()
    }
}
