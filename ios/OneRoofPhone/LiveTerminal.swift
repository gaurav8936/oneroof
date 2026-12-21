import Network
import SwiftTerm
import SwiftUI
import UIKit

// LAB-2405 · the session as a real terminal: SwiftTerm fed by the bridge's WebSocket, which attaches to the session as
// roofd's viewer (a second screen next to the Mac's).
// LAB-2841 (owner's option A): the size follows whoever types. With helper 0.10.1+ the phone is told the session's
// size and shows it at that size, fitted to its width (smaller text down to 6 pt, then it pans sideways): opening,
// reading, scrolling and the keyboard never resize the Mac. The phone's typing takes the size (the helper applies the
// phone's own size just before the keys); the Mac's next keypress, or the phone leaving, gives it back. An older
// helper sends no size: then the phone's size wins while it watches, as before.
// LAB-2776: a keys-mode pairing opens /api/s/terminal instead; every message both ways is sealed with keys made for
// that socket (TerminalLink's channels), and the session is named in the first sealed message, not in the URL.

enum LiveState: Equatable {
    case connecting
    case live
    case reconnecting          // LAB-2662: the link dropped; the last screen stays up while it comes back
    case unsupported(String)   // a holder from before the viewer role: the text view takes over
    case ended
    case failed(String)
}

@MainActor
final class LiveTerminalModel: NSObject, ObservableObject, TerminalViewDelegate, UIGestureRecognizerDelegate,
                               UIEditMenuInteractionDelegate {
    @Published var state: LiveState = .connecting
    /// ONR-71 (owner 12-15: "simple scrolling, and back to bottom"): how far the phone has scrolled the agent's own
    /// view back (wheel steps up minus down), so Back to bottom can bring it home exactly.
    @Published private(set) var scrolledBack = 0
    /// ONR-212 · the agent's own "Jump to bottom (click) ↓" line, when its screen shows one (read after output arrives).
    @Published private(set) var jumpMarker: BackToBottom.Marker?
    private var markerCheckScheduled = false
    let view: TerminalView
    var onOpenViewer: ((URL) -> Void)?
    var onSelectText: (() -> Void)?
    /// ONR-31: a command picked off the screen (long-press "Run in terminal…").
    var onRunCommand: ((String) -> Void)?
    /// ONR-33: the key bar's Run (commands found on the screen), Quit and Snippets.
    var onRunPicker: (() -> Void)?
    var onQuit: (() -> Void)?
    var onSnippets: (() -> Void)?
    /// ONR-32: a drag toward earlier output on a full-screen agent opens the conversation on the phone (native,
    /// no round trips). Returns false when there is nothing to read yet: the drag then scrolls the Mac as before.
    var onReadEarlier: (() -> Bool)?
    /// ONR-28 / ONR-29: what the watchdog and the size take did this open (for the owner's QA and tests).
    private(set) var blankReattaches = 0
    /// ONR-216: per-connection size ownership + scroll recovery state (tested in PolishLogic / polish_tests).
    private var sizeTake = TerminalSizeTake()
    var tookSizeOnOpen: Bool { sizeTake.everTook }
    /// LAB-2841: holds the terminal; pans sideways when the session is wider than the phone at the smallest text.
    let container = LiveTerminalContainer()
    /// The session's size from the helper (0.10.1+); nil = an older helper (the view fills the screen as before).
    private(set) var sessionSize: (cols: Int, rows: Int)?
    /// The phone holds the session's size (it typed last or took it on open/reconnect).
    var holdsSize: Bool { sizeTake.holdsSize }
    /// The owner's text size; the fit only ever goes smaller.
    private var userFontSize: CGFloat
    /// The font size currently fitted to `sessionSize` (equals `userFontSize` when not shrunk).
    private var fittedFontSize: CGFloat
    private let client: BridgeClient
    private let sessionId: String
    private var task: TermSocket?   // LAB-2807: a WebSocket to the Mac or a stream through the relay
    private var size: (Int, Int) = (0, 0)
    private var started = false

    init(client: BridgeClient, sessionId: String, fontSize: CGFloat) {
        self.client = client
        self.sessionId = sessionId
        userFontSize = fontSize
        fittedFontSize = fontSize
        view = TerminalView(frame: CGRect(x: 0, y: 0, width: 390, height: 600),
                            font: UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular))
        super.init()
        container.model = self
        container.zoomContent.addSubview(view)
        container.backgroundColor = Self.background
        view.terminalDelegate = self
        // LAB-2675: SwiftTerm paints the default background with its layer, set once at setup from its own default;
        // our colour must go there too, or a taller view (keyboard down) shows the old colour (white).
        view.nativeBackgroundColor = Self.background
        view.layer.backgroundColor = Self.background.cgColor
        view.backgroundColor = Self.background
        view.keyboardAppearance = Look.current.terminalIsDark ? .dark : .light
        view.nativeForegroundColor = Look.current.terminalForeground   // LAB-2686
        view.optionAsMetaKey = true
        // A tap puts the keyboard up; it is never a mouse click sent to the agent (LAB-2512).
        view.allowMouseReporting = false
        // ONR-34: replies to agents get the normal keyboard (autocorrect, spell-check); SessionView turns it off for
        // plain shell sessions and when the owner switches it off. Smart quotes/dashes stay off so commands survive.
        setAutocorrect(true)
        // ONR-33: a short key bar (Esc, Tab, Select, Run, Quit, More, hide) instead of SwiftTerm's 15 keys.
        view.inputAccessoryView = TerminalKeyBar(model: self)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(scrollPan(_:)))
        pan.delegate = self
        view.addGestureRecognizer(pan)
        // ONR-216: observe normal-screen scrolls too so scrolling a shrunk view restores phone width.
        view.panGestureRecognizer.addTarget(self, action: #selector(normalScrollPan(_:)))
        setUpTouchText(scrollPan: pan)
        // LAB-2662: come back at once when the network changes or the app returns to the front.
        path.pathUpdateHandler = { [weak self] p in
            guard p.status == .satisfied else { return }
            Task { @MainActor in self?.reconnectNowIfDown() }
        }
        path.start(queue: .main)
        foreground = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                                            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reconnectNowIfDown() }
        }
    }

    /// The look's terminal colour (LAB-2686): Graphite, Midnight or Daylight.
    static var background: UIColor { Look.current.terminalBackground }
    private let path = NWPathMonitor()
    private var foreground: NSObjectProtocol?

    // MARK: scrolling (LAB-2512, smooth: LAB-2676)
    // Codex and Claude (no-flicker) draw on the alternate screen, which has no scrollback on the phone, so a drag
    // there is turned into what the Mac's scroll wheel sends: wheel events when the agent asked for the mouse, else
    // arrow keys (as Terminal.app does). On the normal screen SwiftTerm scrolls its own history.
    // Smoothness: the finger only adds to `pending` (in wheel ticks); a display link sends at most a few ticks per
    // frame, and after the finger lifts the release velocity keeps feeding ticks and decays, like iOS scrolling.

    private var pending: CGFloat = 0          // wheel ticks owed (+ = earlier output)
    // ONR-32 (measured 14 Dec: ~21 redraws/s from Claude for ~115 ticks/s, plus 40–170 ms Wi-Fi per step): on Claude
    // and Codex a drag no longer scrolls the Mac; pulling down 24 pt opens the conversation on the phone instead.
    private enum ReadPhase { case off, watching, opened }
    private var readPhase: ReadPhase = .off
    private var readPull: CGFloat = 0
    private var momentum: CGFloat = 0         // points per second after the finger lifts
    private var lastPoint: CGPoint = .zero
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    /// One wheel tick per this much finger travel: the agents scroll a few lines per tick, so a tick per line of
    /// travel ran ahead of the finger.
    private var tickDistance: CGFloat { max(view.font.lineHeight * 2, 16) }
    private(set) var ticksSent = 0            // measured for LAB-2676
    /// ONR-52 tests: what the screen around the terminal adds to the test line (history open, turns known).
    var testExtra: (() -> String)? { didSet { startTestFile() } }
    /// ONR-52 · the simulator battery (`-OneRoofUITest YES -OneRoofUITestFile <path>` only): the counters go to a file
    /// the UI test reads, 4 times a second. Not the accessibility tree: a readout there was missing at random for
    /// some agents, and a ticking view kept the app from ever going idle (XCUITest waits for idle before gestures).
    private var testFile: Timer?
    private func startTestFile() {
        guard testFile == nil, UserDefaults.standard.bool(forKey: "OneRoofUITest"),
              let path = UserDefaults.standard.string(forKey: "OneRoofUITestFile") else { return }
        testFile = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, !self.stopped else { t.invalidate(); return }
                try? (self.testLine + (self.testExtra?() ?? "")).write(toFile: path, atomically: true, encoding: .utf8)
            }
        }
    }
    /// ONR-52 tests: input messages sent as typing (not scroll), which take the session's size.
    private(set) var typedSent = 0
    /// ONR-70: every message of input the phone sends to the Mac (typing, wheel, arrow-key scrolls), so the battery
    /// sees a scroll that reaches the Mac whatever path it took (ticks counted only the mouse-wheel path).
    private(set) var inputSent = 0
    private(set) var scrollInputSent = 0
    private(set) var lastScrollSent = "-"
    private(set) var lastTyped = "-"
    /// ONR-52 (simulator battery, `-OneRoofUITest YES` only): what the live view did, read by the UI tests.
    var testLine: String {
        let t = view.getTerminal()
        let sz = sessionSize.map { "\($0.cols)x\($0.rows)" } ?? "-"
        return "state=\(state) alt=\(t.isCurrentBufferAlternate) ticks=\(ticksSent) typed=\(typedSent) " +
               "took=\(tookSizeOnOpen) holds=\(holdsSize) size=\(sz) ydisp=\(t.buffer.yDisp) offset=\(Int(view.contentOffset.y)) bottom=\(Int(max(0, view.contentSize.height - view.bounds.height))) " +
               "feeds=\(feeds) blank=\(blankReattaches) lasttyped=\(lastTyped) sent=\(inputSent) scrollsent=\(scrollInputSent) lastscroll=\(lastScrollSent) back=\(scrolledBack) away=\(isAwayFromBottom) marker=\(jumpMarker.map { "\($0.row):\($0.col)" } ?? "-") clicks=\(clicksSent) markerat=\(markerSpot)"
    }

    nonisolated func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    nonisolated func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        MainActor.assumeIsolated {
            if g === linkTap {   // only a tap on a link, or on the agent's jump-to-bottom line (ONR-212), is ours
                let p = g.location(in: view)
                return tapsMarker(p) || link(at: p) != nil
            }
            if g === pressHold { return true }
            if container.zoomScale > 1 || container.pinchGestureRecognizer?.state == .changed { return false }
            guard let pan = g as? UIPanGestureRecognizer, view.getTerminal().isCurrentBufferAlternate else { return false }
            let v = pan.velocity(in: view)
            return abs(v.y) > abs(v.x)
        }
    }

    @objc private func scrollPan(_ g: UIPanGestureRecognizer) {
        lastPoint = g.location(in: view)
        switch g.state {
        case .began:
            momentum = 0
            pending = 0
            readPull = 0
            readPhase = onReadEarlier == nil ? .off : .watching
            if readPhase == .off {
                userDidBeginScrolling()
                startLink()
            }
        case .changed:
            let dy = g.translation(in: view).y
            g.setTranslation(.zero, in: view)
            switch readPhase {
            case .opened:
                return
            case .watching:
                readPull += dy
                guard readPull > 24 else { return }          // a pull up at the live bottom has nothing later to show
                if onReadEarlier?() == true {
                    readPhase = .opened
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    return
                }
                readPhase = .opened                          // ONR-57: nothing to read yet; never scroll the Mac
                return
            case .off:
                pending += dy / tickDistance
            }
        case .ended:
            let v = g.velocity(in: view).y
            momentum = readPhase == .off && abs(v) > 200 ? max(-4000, min(4000, v)) : 0
        default:
            momentum = 0
        }
    }

    @objc private func normalScrollPan(_ g: UIPanGestureRecognizer) {
        if g.state == .began { userDidBeginScrolling() }
    }

    /// ONR-216: if the user is actively scrolling a terminal that has shrunk to the Mac's wider width,
    /// take the size back once so the text returns to readable phone width.
    func userDidBeginScrolling() {
        if sizeTake.shouldTakeOnScroll(started: started, hasSocket: task != nil,
                                       fittedFont: Double(fittedFontSize), userFont: Double(userFontSize)) {
            sendControl("{\"type\":\"take\"}")
        }
    }

    private func startLink() {
        guard link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        l.add(to: .main, forMode: .common)
        link = l
        lastTick = 0
    }

    @objc private func tick(_ l: CADisplayLink) {
        let dt = lastTick == 0 ? 1.0 / 60 : min(0.05, l.timestamp - lastTick)
        lastTick = l.timestamp
        if momentum != 0 {
            pending += momentum * CGFloat(dt) / tickDistance
            momentum *= pow(0.92, CGFloat(dt * 60))        // about iOS's normal deceleration
            if abs(momentum) < 60 { momentum = 0 }
        }
        var n = 0
        while abs(pending) >= 1 && n < 3 {                     // at most 3 ticks a frame: no flood, no stall
            let up = pending > 0                               // the finger moves down: earlier output comes into view
            pending += up ? -1 : 1
            wheel(up: up, at: lastPoint)
            n += 1
        }
        if momentum == 0 && abs(pending) < 1, let g = view.gestureRecognizers?.first(where: { $0.delegate === self }),
           g.state != .changed && g.state != .began {
            l.invalidate()
            link = nil
        }
    }

    private func wheel(up: Bool, at p: CGPoint) {
        scrolledBack = max(0, scrolledBack + (up ? 1 : -1))   // ONR-71
        let t = view.getTerminal()
        if t.mouseMode != .off {
            let col = min(max(0, Int(p.x / max(1, view.bounds.width / CGFloat(t.cols)))), t.cols - 1)
            let row = min(max(0, Int(p.y / max(1, view.bounds.height / CGFloat(t.rows)))), t.rows - 1)
            scrolling = true   // LAB-2841: the wheel bytes come back through send(source:): not typing
            t.sendEvent(buttonFlags: up ? 64 : 65, x: col, y: row)
            scrolling = false
            ticksSent += 1
        } else {
            let k: UInt8 = up ? 0x41 : 0x42
            sendBytes(t.applicationCursor ? [0x1B, 0x4F, k] : [0x1B, 0x5B, k], scroll: true)
        }
    }

    // MARK: links and copy (LAB-2836, owner 7 Dec: "links should be clickable"; "click and hold should show options
    // to copy"). SwiftTerm 1.18 opens a plain-text link only after a pointer hover (never on a phone), and its long
    // press shows UIMenuController, which current iOS no longer draws. Use the system edit menu on release so
    // the user can drag from the held word to extend the selection before copying.
    private var linkTap: UITapGestureRecognizer?
    private var pressHold: UILongPressGestureRecognizer?
    private var editMenu: UIEditMenuInteraction?
    /// The buffer row and column the edit menu was opened on.
    private var held: Position?

    private func setUpTouchText(scrollPan: UIPanGestureRecognizer) {
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapLink(_:)))
        tap.delegate = self
        view.addGestureRecognizer(tap)
        linkTap = tap
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(pressAndHold(_:)))
        hold.minimumPressDuration = 0.4
        hold.delegate = self
        view.addGestureRecognizer(hold)
        pressHold = hold
        for pan in [scrollPan, view.panGestureRecognizer, container.panGestureRecognizer] {
            pan.require(toFail: hold)
        }
        for g in view.gestureRecognizers ?? [] where g.delegate !== self {
            if g is UILongPressGestureRecognizer { g.isEnabled = false }   // its menu never shows; ours replaces it
            if let t = g as? UITapGestureRecognizer, t.numberOfTapsRequired == 1 { t.require(toFail: tap) }
        }
        let menu = UIEditMenuInteraction(delegate: self)
        view.addInteraction(menu)
        editMenu = menu
    }

    /// The size of one cell, as SwiftTerm measures it ("W" wide; ascent + descent + leading tall, on the pixel grid).
    private var cell: CGSize { cell(for: view.font) }

    private func cell(for f: UIFont) -> CGSize {
        let scale = max(view.traitCollection.displayScale, 1)
        let w = ("W" as NSString).size(withAttributes: [.font: f]).width
        let h = ceil(f.ascender - f.descender + f.leading)
        return CGSize(width: max(1, (w * scale).rounded() / scale), height: max(1, ceil(h * scale) / scale))
    }

    /// The screen cell under a point in the view (the view scrolls, so the visible top is its content offset).
    private func screenCell(_ p: CGPoint) -> Position {
        let t = view.getTerminal(), c = cell
        let col = min(max(Int(p.x / c.width), 0), t.cols - 1)
        let row = min(max(Int((p.y - view.contentOffset.y) / c.height), 0), t.rows - 1)
        return Position(col: col, row: row)
    }

    private static let bareLocalhost = try! NSRegularExpression(
        pattern: #"(?i)(?<![\w./])localhost:[0-9]+(?:[/\?#][^\s<>"']*)?(?![\w:])"#
    )

    /// A hyperlink or an address under the finger, including terminal output such as localhost:5173.
    private func link(at point: CGPoint) -> URL? {
        let terminal = view.getTerminal()
        let cell = screenCell(point)
        if let text = terminal.link(at: .screen(cell), mode: .explicitAndImplicit) { return Self.url(text) }

        let row = cell.row + terminal.buffer.yDisp
        let start = Position(col: 0, row: row)
        let line = terminal.getText(start: start, end: Position(col: terminal.cols, row: row)) as NSString
        let column = (terminal.getText(start: start, end: Position(col: cell.col, row: row)) as NSString).length
        let matches = Self.bareLocalhost.matches(in: line as String, range: NSRange(location: 0, length: line.length))
        guard let match = matches.first(where: { NSLocationInRange(column, $0.range) }) else { return nil }
        return Self.url(line.substring(with: match.range))
    }

    /// A selection that is one short line of text with no sentence in it: offered as a command as it stands.
    nonisolated static func plainCommand(_ text: String) -> String? {
        let c = CleanCommand.joinWrapped(CleanCommand.clean(text))
        guard !c.isEmpty, c.count < 400, !c.contains("\n"), c.contains(" ") || c.contains("/") else { return nil }
        guard let first = c.split(separator: " ").first, first.allSatisfy({ $0.isLetter || $0.isNumber || "./_-~".contains($0) }) else { return nil }
        return c
    }

    nonisolated static func webSelection(_ text: String) -> URL? {
        let address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = address.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://")
            || lower.hasPrefix("localhost:") || lower.hasPrefix("www.") else { return nil }
        return url(address)
    }

    nonisolated static func url(_ text: String) -> URL? {
        let address = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".,;(){}<>'\""))
        guard address.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        let lower = address.lowercased()
        let full = lower.hasPrefix("mailto:") || address.contains("://") ? address
            : (lower.hasPrefix("localhost:") ? "http://" : "https://") + address
        guard let url = URL(string: full), let scheme = url.scheme?.lowercased(),
              ["http", "https", "mailto"].contains(scheme), scheme == "mailto" || url.host?.isEmpty == false else { return nil }
        return url
    }

    @objc private func tapLink(_ g: UITapGestureRecognizer) {
        guard g.state == .ended else { return }
        if tapsMarker(g.location(in: view)) { backToBottom(); return }   // ONR-212
        guard let u = link(at: g.location(in: view)) else { return }
        if u.scheme != "mailto", let onOpenViewer { onOpenViewer(u) }
        else { UIApplication.shared.open(u) }
    }

    @objc private func pressAndHold(_ g: UILongPressGestureRecognizer) {
        let point = g.location(in: view)
        let t = view.getTerminal(), cell = screenCell(point)
        let at = Position(col: cell.col, row: cell.row + t.buffer.yDisp)
        switch g.state {
        case .began:
            // ONR-30: a press selects the whole line (its soft-wrapped rows too), not one word: the line is what the
            // owner wants to copy or run. Dragging to another row extends the selection.
            held = at
            let (a, b) = wrappedRows(screenRow: cell.row)
            view.selection.setSelection(start: Position(col: 0, row: a + t.buffer.yDisp),
                                        end: Position(col: t.cols - 1, row: b + t.buffer.yDisp))
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .changed:
            guard let held, held.row != at.row else { return }
            view.selection.dragExtend(bufferPosition: at)
        case .ended:
            editMenu?.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
        case .cancelled, .failed:
            held = nil
            view.selection.selectNone()
        default:
            break
        }
    }

    /// ONR-30: the screen rows of the line under `screenRow`: up while a row continues the one above, down while the
    /// next row continues it (SwiftTerm's soft wrap).
    private func wrappedRows(screenRow: Int) -> (Int, Int) {
        let t = view.getTerminal()
        var a = screenRow, b = screenRow
        while a > 0, t.getLine(row: a)?.isWrapped == true { a -= 1 }
        while b + 1 < t.rows, t.getLine(row: b + 1)?.isWrapped == true { b += 1 }
        return (a, b)
    }

    /// Text of buffer rows a...b (inclusive), each row trimmed on the right.
    private func rows(_ a: Int, _ b: Int) -> String {
        let t = view.getTerminal()
        return (a...b).map { r in
            t.getText(start: Position(col: 0, row: r), end: Position(col: t.cols, row: r))
                .replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\u{0}", with: " ")
                .replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        }.joined(separator: "\n").trimmingCharacters(in: .newlines)
    }

    private func copy(_ s: String) {
        UIPasteboard.general.string = s
        view.selection.selectNone()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    nonisolated func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                                         suggestedActions: [UIMenuElement]) -> UIMenu? {
        MainActor.assumeIsolated { heldMenu(at: configuration.sourcePoint) }
    }

    nonisolated func editMenuInteraction(_ interaction: UIEditMenuInteraction, willDismissMenuFor configuration: UIEditMenuConfiguration,
                                         animator: UIEditMenuInteractionAnimating) {
        MainActor.assumeIsolated {
            animator.addCompletion { [weak self] in self?.held = nil }
        }
    }

    private func heldMenu(at p: CGPoint) -> UIMenu? {
        guard let at = held else { return nil }
        let t = view.getTerminal(), top = t.buffer.yDisp
        var items: [UIMenuElement] = []
        let selection = view.selection.active ? view.selection.getSelectedText() : ""
        if let u = Self.webSelection(selection) ?? link(at: p) {
            if u.scheme != "mailto", let onOpenViewer {
                items.append(UIAction(title: "Open in Viewer", image: UIImage(systemName: "globe")) { _ in onOpenViewer(u) })
            }
            items.append(UIAction(title: "Open Link", image: UIImage(systemName: "safari")) { _ in UIApplication.shared.open(u) })
            items.append(UIAction(title: "Copy Link", image: UIImage(systemName: "link")) { [weak self] _ in self?.copy(u.absoluteString) })
        }
        if !selection.isEmpty {
            // ONR-31: a command on the line (prompt, Claude's "! cmd", backticks, a path broken after "/") runs in a
            // new terminal next to the session after one look at it (RunSheet).
            if let onRunCommand, let cmd = CleanCommand.detect(in: selection).last ?? Self.plainCommand(selection) {
                items.insert(UIAction(title: "Run in terminal…", image: UIImage(systemName: "play.fill")) { [weak self] _ in
                    self?.view.selection.selectNone()
                    onRunCommand(cmd)
                }, at: 0)
            }
            items.append(UIAction(title: "Copy", image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
                self?.copy(CleanCommand.clean(selection))   // LAB-2680: what pastes into a terminal and runs
            })
        }
        if let onSelectText {
            items.append(UIAction(title: "Select Text…", image: UIImage(systemName: "selection.pin.in.out")) { [weak self] _ in
                self?.view.selection.selectNone()
                onSelectText()
            })
        }
        items.append(UIAction(title: "Copy Line", image: UIImage(systemName: "text.alignleft")) { [weak self] _ in
            guard let self else { return }
            copy(rows(at.row, at.row))
        })
        items.append(UIAction(title: "Copy Screen", image: UIImage(systemName: "rectangle.on.rectangle")) { [weak self] _ in
            guard let self else { return }
            copy(rows(top, top + t.rows - 1))
        })
        items.append(UIAction(title: "Copy All", image: UIImage(systemName: "doc.plaintext")) { [weak self] _ in
            guard let self else { return }
            copy(String(decoding: t.getBufferAsData(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        })
        if UIPasteboard.general.hasStrings {
            items.append(UIAction(title: "Paste", image: UIImage(systemName: "doc.on.clipboard")) { [weak self] _ in
                guard let self else { return }
                view.selection.selectNone()
                view.paste(nil)
            })
        }
        return UIMenu(children: items)
    }

    /// Puts the keyboard away (LAB-2513): SwiftTerm's own key-bar button only swaps keyboards.
    func hideKeyboard() {
        _ = view.resignFirstResponder()
        view.endEditing(true)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    func showKeyboard() { _ = view.becomeFirstResponder() }

    /// ONR-34: SwiftTerm's text input replaces a corrected word with backspaces + the new word, so autocorrect works
    /// on the live terminal. Capitalisation, smart quotes and dashes stay off: a command must reach the Mac as typed.
    func setAutocorrect(_ on: Bool) {
        view.autocorrectionType = on ? .yes : .no
        view.spellCheckingType = on ? .yes : .no
        view.autocapitalizationType = .none
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        if view.isFirstResponder { view.reloadInputViews() }
    }

    /// ONR-33: a key from the key bar (typed, so it takes the session's size like any keypress).
    func key(_ bytes: [UInt8]) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        sendBytes(bytes)
    }

    func pasteClipboard() {
        guard let s = UIPasteboard.general.string, !s.isEmpty else { return }
        sendBytes(Array(s.utf8))
    }

    /// Connect once the view has its real size (cols × rows come from the layout).
    func startIfReady() {
        let t = view.getTerminal()
        guard !started, t.cols > 10, t.rows > 4 else { return }
        started = true
        size = (t.cols, t.rows)
        connect()
    }

    private var requests: [TerminalLink] = []
    private var channel: TerminalLink?   // the socket in use now (its seal channels in keys mode)
    private var attemptIndex = 0
    private var everLive = false

    private func connect() {
        if client.pairing.isDemo {   // LAB-2745: the demo Mac's screen, drawn locally; typing echoes
            state = .live
            everLive = true
            enqueue(Data(DemoMac.terminalText(sessionId).utf8))
            return
        }
        state = .connecting
        attemptIndex = 0
        Task { @MainActor in
            do { requests = try await client.terminalLinks(sessionId, cols: size.0, rows: size.1) } catch {
                state = .failed(error.localizedDescription)
                return
            }
            guard let first = requests.first else {
                state = .failed("No address for the Mac")
                return
            }
            open(first)
        }
    }

    private func open(_ link: TerminalLink) {
        sizeTake.connectionOpened()
        let task = link.socket()
        self.task = task
        channel = link
        task.resume()
        if let out = link.out, let open = link.open, let sealed = try? out.seal(1, open) {   // keys mode: name the session
            task.send(.data(sealed)) { _ in }
        }
        receive()
    }

    /// A control message (JSON text): sealed as kind 1 in keys mode, a text frame otherwise.
    private func sendControl(_ s: String) {
        guard let task else { return }
        if let out = channel?.out {
            guard let sealed = try? out.seal(1, Data(s.utf8)) else { return }
            task.send(.data(sealed)) { _ in }
        } else {
            task.send(.string(s)) { _ in }
        }
    }

    /// Before the first byte arrives a failure tries the Mac's next address (home network, then Tailscale: LAB-2503).
    private func failed(_ e: Error) {
        if !everLive, attemptIndex + 1 < requests.count {
            attemptIndex += 1
            open(requests[attemptIndex])
            return
        }
        // LAB-2662: once it has been live, a drop keeps the last screen up and retries (0.5 s, 1 s, 2 s … 8 s).
        if everLive, !stopped, state == .live || state == .reconnecting {
            sizeTake.disconnected()
            state = .reconnecting
            task = nil
            let delay = min(8, 0.5 * pow(2, Double(retries)))
            retries += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.reconnectNowIfDown() }
            return
        }
        if state == .connecting || state == .live { state = .failed(e.localizedDescription) }
    }

    // MARK: ONR-28 · a blank screen after attaching: what the owner did by hand (back out, open again), done for them.
    private var blankCheckPending = false

    private func scheduleBlankCheck() {
        guard !blankCheckPending, blankReattaches < 2, !client.pairing.isDemo else { return }
        blankCheckPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self else { return }
            blankCheckPending = false
            guard !stopped, state == .live, screenIsBlank() else { return }
            blankReattaches += 1
            view.setNeedsDisplay()
            state = .reconnecting          // reattach: the holder sends a full redraw
            reconnectNowIfDown()
        }
    }

    private func screenIsBlank() -> Bool {
        let t = view.getTerminal()
        for r in 0..<t.rows {
            if let l = t.getLine(row: r), !l.translateToString(trimRight: true).trimmingCharacters(in: .whitespaces).isEmpty { return false }
        }
        return true
    }

    private var retries = 0
    private var stopped = false
    private var resetOnNextData = false
    private var reconnectToken = 0
    private var reconnectInFlight = false

    /// Reattach straight away (network back, app in front, or the retry timer). The holder sends a full redraw on
    /// attach; a terminal reset goes in front of it in the same feed, so the screen swaps in one frame, never blank.
    func reconnectNowIfDown() {
        guard everLive, !stopped, state == .reconnecting, !reconnectInFlight else { return }
        reconnectInFlight = true
        reconnectToken += 1
        let token = reconnectToken
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        sizeTake.disconnected()
        resetOnNextData = true
        attemptIndex = 0
        // ONR-216: use the container's current natural phone size (not a stale keyboard-up size from before drop).
        let b = container.bounds.size
        if b.width > 0, b.height > 0 {
            let own = cell(for: Self.mono(userFontSize))
            let nat = TerminalFit.natural(width: b.width, height: b.height, cellW: own.width, cellH: own.height)
            if nat.cols > 10, nat.rows > 4 { size = (nat.cols, nat.rows) }
        }
        let openSize = size
        Task { @MainActor in   // fresh channel keys per socket (keys mode); a refused session is made again
            defer { if self.reconnectToken == token { self.reconnectInFlight = false } }
            guard let links = try? await client.terminalLinks(sessionId, cols: openSize.0, rows: openSize.1), let r = links.first else {
                guard !stopped, state == .reconnecting, reconnectToken == token else { return }
                failed(BridgeError(message: "Can't reach the Mac"))
                return
            }
            guard !stopped, state == .reconnecting, reconnectToken == token else { return }
            requests = links
            open(r)
        }
    }

    /// The text size changes in place: SwiftTerm re-measures, and the new cols × rows go to the session (LAB-2841:
    /// with the session's size known, the fit is redone and only the phone's own size is updated).
    func setFontSize(_ size: CGFloat) {
        userFontSize = size
        laidOut = nil
        if sessionSize == nil { view.font = Self.mono(size) }
        container.setNeedsLayout()
    }

    static func mono(_ size: CGFloat) -> UIFont { UIFont.monospacedSystemFont(ofSize: size, weight: .regular) }

    // MARK: LAB-2841 · the session's size, fitted to the phone

    private struct Layout: Equatable { var bounds: CGSize; var cols: Int; var rows: Int; var font: CGFloat }
    private var laidOut: Layout?

    /// Lays the terminal out in the container (on every container layout; cheap when nothing changed). With the
    /// session's size known: exactly that many cells, at the owner's text size or smaller to fit the width (6 pt at
    /// least, then the container pans sideways), and the phone's own size at the owner's text size goes to the helper,
    /// which applies it only when the phone types. Without it: the view fills the container, as before.
    func layoutTerminal() {
        let b = container.bounds.size
        guard b.width > 0, b.height > 0 else { return }
        let key = Layout(bounds: b, cols: sessionSize?.cols ?? 0, rows: sessionSize?.rows ?? 0, font: userFontSize)
        guard key != laidOut else { return }
        laidOut = key
        guard let s = sessionSize else {
            fittedFontSize = userFontSize
            view.frame = CGRect(origin: .zero, size: b)
            container.setTerminalSize(b)
            return
        }
        let own = cell(for: Self.mono(userFontSize))
        let natural = TerminalFit.natural(width: b.width, height: b.height, cellW: own.width, cellH: own.height)
        if started { scheduleResize(natural.cols, natural.rows) }
        let f = CGFloat(TerminalFit.font(cols: s.cols, width: b.width, maxFont: userFontSize,
                                         cellWidth: { Double(self.cell(for: Self.mono(CGFloat($0))).width) }))
        fittedFontSize = f
        let c = cell(for: Self.mono(f))
        let fr = TerminalFit.frame(cols: s.cols, rows: s.rows, cellW: c.width, cellH: c.height)
        // The frame first, then the font: SwiftTerm re-measures against the new frame, so no in-between size.
        view.frame = CGRect(x: 0, y: 0, width: fr.width, height: fr.height)
        if abs(view.font.pointSize - f) > 0.01 { view.font = Self.mono(f) }
        view.layoutIfNeeded()
        view.setNeedsDisplay()   // ONR-28: repaint at the new size, never a stale (blank) frame
        container.setTerminalSize(view.frame.size)
        // ONR-29 / ONR-216: a session much wider than the phone would show in tiny text: the phone takes the
        // session's size once per connection/reconnect once live (helper 0.17.1+). The Mac's next keypress gives
        // the size back; sessions that fit (or nearly) are left alone (LAB-2841).
        if sizeTake.shouldTakeOnLayout(started: started, hasSocket: task != nil,
                                       fittedFont: Double(f), userFont: Double(userFontSize)) {
            sendControl("{\"type\":\"take\"}")
        }
    }

    func stop() {
        stopped = true
        reconnectToken += 1
        reconnectInFlight = false
        sizeTake.disconnected()
        testFile?.invalidate()
        link?.invalidate()
        link = nil
        path.cancel()
        if let foreground { NotificationCenter.default.removeObserver(foreground) }
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
    }

    // MARK: output, batched per run-loop turn (LAB-2676): a burst of messages becomes one feed and one redraw.
    private var outBuffer: [UInt8] = []
    private var feedScheduled = false
    private(set) var feeds = 0

    private func enqueue(_ d: Data) {
        if resetOnNextData {
            resetOnNextData = false
            outBuffer.append(contentsOf: [0x1B, 0x63])     // RIS, then the holder's redraw
        }
        outBuffer.append(contentsOf: d)
        guard !feedScheduled else { return }
        feedScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.feedScheduled = false
            let bytes = self.outBuffer
            self.outBuffer.removeAll(keepingCapacity: true)
            self.feeds += 1
            self.view.feed(byteArray: bytes[...])
            self.scheduleMarkerCheck()
        }
    }

    /// ONR-212 · look at the foot of the agent's screen for its jump-to-bottom line (at most five times a second).
    private func scheduleMarkerCheck() {
        guard !markerCheckScheduled else { return }
        markerCheckScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self else { return }
            self.markerCheckScheduled = false
            self.checkMarker()
        }
    }

    private func checkMarker() {
        let t = view.getTerminal()
        let found: BackToBottom.Marker?
        if t.isCurrentBufferAlternate {
            // Review R1 #3: cell by cell (getText drops a wide character's second cell and shifts the columns)
            let lines = (0..<t.rows).map { r in BackToBottom.row(cells: (0..<t.cols).map { t.getCharacter(col: $0, row: r) }) }
            found = BackToBottom.marker(in: lines)
        } else {
            found = nil
        }
        let was = jumpMarker != nil, now = found != nil
        let back = BackToBottom.stepsAfter(markerWas: was, markerIs: now, scrolledBack: scrolledBack)
        if back != scrolledBack { scrolledBack = back }
        pending = CGFloat(BackToBottom.pendingAfter(markerWas: was, markerIs: now, pending: Double(pending)))   // Review R1 #1
        if was && !now && momentum < 0 { momentum = 0 }
        if found != jumpMarker { jumpMarker = found }
    }

    /// ONR-212 · press and release the left button on the agent's jump-to-bottom line (what a click on the Mac does).
    private func clickMarker(_ m: BackToBottom.Marker) -> Bool {
        let t = view.getTerminal()
        guard t.mouseMode != .off else { return false }
        let col = min(max(0, m.center), t.cols - 1), row = min(max(0, m.row), t.rows - 1)
        scrolling = true   // a click the phone makes for the person never takes the session's size
        t.sendEvent(buttonFlags: t.encodeButton(button: 0, release: false, shift: false, meta: false, control: false), x: col, y: row)
        t.sendEvent(buttonFlags: t.encodeButton(button: 0, release: true, shift: false, meta: false, control: false), x: col, y: row)
        scrolling = false
        clicksSent += 1
        return true
    }
    private(set) var clicksSent = 0
    /// ONR-212 (battery): the middle of the agent's jump-to-bottom line as a fraction of the window, or "-".
    private var markerSpot: String {
        guard let m = jumpMarker, let w = view.window, w.bounds.width > 0, w.bounds.height > 0 else { return "-" }
        let c = cell
        let p = view.convert(CGPoint(x: (CGFloat(m.center) + 0.5) * c.width, y: view.contentOffset.y + (CGFloat(m.row) + 0.5) * c.height), to: w)
        return String(format: "%.4f,%.4f", p.x / w.bounds.width, p.y / w.bounds.height)
    }

    /// ONR-212 · a tap on the agent's jump-to-bottom line.
    private func tapsMarker(_ p: CGPoint) -> Bool {
        guard let m = jumpMarker else { return false }
        let c = screenCell(p)
        return BackToBottom.hit(m, row: c.row, col: c.col)
    }

    private func receive() {
        let current = task
        current?.receive { [weak self] result in
            Task { @MainActor in
                guard let self, self.task === current else { return }   // a stale answer from an address we left
                switch result {
                case .failure(let e):
                    self.failed(e)
                    return
                case .success(.data(let sealed)) where self.channel?.inn != nil:   // keys mode
                    guard let (kind, payload) = try? self.channel?.inn?.open(sealed) else {
                        self.failed(BridgeError(message: "The live view's frames did not verify"))
                        return
                    }
                    if kind == 1 {
                        self.control(String(decoding: payload, as: UTF8.self))
                    } else {
                        self.everLive = true
                        self.retries = 0
                        if self.state != .live { self.state = .live }
                        self.enqueue(payload)
                    }
                case .success(.data(let d)):
                    self.everLive = true
                    self.retries = 0
                    if self.state != .live { self.state = .live }
                    self.enqueue(d)
                case .success(.string(let s)):
                    self.control(s)
                @unknown default:
                    break
                }
                if self.task != nil { self.receive() }
            }
        }
    }

    private func control(_ s: String) {
        guard let j = (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] else { return }
        switch j["type"] as? String {
        case "welcome", "redrawn":
            everLive = true
            retries = 0
            state = .live
            sizeTake.markReady()
            if sessionSize != nil, !holdsSize, !sizeTake.tookOnConnection {
                laidOut = nil
                container.setNeedsLayout()
                container.layoutIfNeeded()
            }
            scheduleBlankCheck()
        case "size":   // LAB-2841: helper 0.10.1+: the session's size (and whether it is the phone's)
            guard let sz = TerminalFit.size(j) else { return }
            sizeTake.sizeUpdated(yours: sz.yours)
            if sessionSize?.cols != sz.cols || sessionSize?.rows != sz.rows || (!sz.yours && !sizeTake.tookOnConnection) {
                sessionSize = (sz.cols, sz.rows)
                laidOut = nil
                container.setNeedsLayout()
                container.layoutIfNeeded()   // before the redraw that follows is fed
            }
        case "exit":
            state = .ended
        case "error":
            let code = j["code"] as? String ?? ""
            let msg = j["message"] as? String ?? "error"
            state = code == "not_primary"
                ? .unsupported("This session started before the One Roof update, so it shows as text. Sessions started after the update show live.")
                : code == "no_stream"   // LAB-2773: a Terminal or iTerm tab: read and typed, not streamed
                ? .unsupported("This is a Terminal tab on the Mac: it shows as text, refreshed every second. You can still type into it.")
                : .failed(msg)
            stop()
        default:
            break
        }
    }

    /// `scroll`: bytes a drag made (wheel or arrows), which never take the session's size (LAB-2841).
    /// ONR-71 · the session is not at its newest line: the agent's view was scrolled back, or (a shell, normal screen)
    /// the phone's own scrollback is.
    var isAwayFromBottom: Bool {
        let alt = view.getTerminal().isCurrentBufferAlternate
        return BackToBottom.away(alternate: alt, scrolledBack: scrolledBack, marker: alt ? jumpMarker : nil,
                                 phoneAway: !alt && view.contentOffset.y < max(0, view.contentSize.height - view.bounds.height) - 4)
    }

    /// ONR-71 · Back to bottom: scroll the agent's view down exactly as far as the phone took it back, or jump the
    /// phone's own scrollback to its end.
    func backToBottom() {
        userDidBeginScrolling()
        if view.getTerminal().isCurrentBufferAlternate {
            momentum = 0
            // ONR-212: the agent's own line is the sure way home (its click goes straight to the newest line); the
            // phone's step count is only a fallback for agents that draw no such line, and it can drift.
            if let m = jumpMarker, clickMarker(m) {
                pending = 0
                scrolledBack = 0
                scheduleMarkerCheck()
                return
            }
            pending = -CGFloat(jumpMarker != nil ? max(scrolledBack, 400) : scrolledBack)
            if lastPoint == .zero { lastPoint = CGPoint(x: view.bounds.midX, y: view.bounds.midY) }
            startLink()
        } else {
            view.setContentOffset(CGPoint(x: view.contentOffset.x, y: max(0, view.contentSize.height - view.bounds.height)), animated: true)
        }
    }

    func sendBytes(_ bytes: [UInt8], scroll: Bool = false) {
        if client.pairing.isDemo, !bytes.isEmpty {
            enqueue(Data(bytes.flatMap { $0 == 0x0D ? [0x0D, 0x0A] : [$0] }))
            return
        }
        guard !bytes.isEmpty, task != nil else { return }
        inputSent += 1
        if scroll { scrollInputSent += 1; lastScrollSent = bytes.prefix(12).map { String(format: "%02x", $0) }.joined() }
        var msg: [String: Any] = ["type": "input", "data": Data(bytes).base64EncodedString()]
        if scroll { msg["scroll"] = true }
        if !scroll { typedSent += 1; lastTyped = bytes.prefix(24).map { String(format: "%02x", $0) }.joined() }
        guard let data = try? JSONSerialization.data(withJSONObject: msg), let s = String(data: data, encoding: .utf8) else { return }
        sendControl(s)
    }

    func sendText(_ text: String, submit: Bool) {
        sendBytes(Array(text.utf8))
        if submit {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in self?.sendBytes([0x0D]) }
        }
    }

    /// Replies a terminal sends by itself (device attributes, cursor position, colour queries): the Mac's terminal or
    /// the holder answers those already, so the phone's copies are dropped.
    static func isQueryReply(_ b: [UInt8]) -> Bool {
        guard b.count >= 3, b[0] == 0x1B else { return false }
        let s = String(decoding: b, as: UTF8.self)
        if s.hasPrefix("\u{1b}P") || s.hasPrefix("\u{1b}]") { return true }                        // DCS / OSC replies
        guard s.hasPrefix("\u{1b}[") else { return false }
        let body = s.dropFirst(2)
        if body.hasPrefix("?") && body.hasSuffix("c") { return true }                                // DA1
        if body.hasPrefix(">") && body.hasSuffix("c") { return true }                                // DA2
        if body.hasSuffix("R"), body.dropLast().allSatisfy({ $0.isNumber || $0 == ";" }), body.contains(";") { return true } // CPR
        if body.hasSuffix("n") && body.dropLast().allSatisfy(\.isNumber) { return true }             // DSR
        if body.hasSuffix("$y") || body.hasSuffix("t") && body.contains(";") { return true }         // DECRPM, window ops
        // ONR-52: the kitty keyboard reply to `ESC [ ? u` (Antigravity asks after every resize). Sent as typing, it
        // took the session's size from the Mac each time and the two screens fought over it (the flashing).
        if body.hasPrefix("?") && body.hasSuffix("u") && body.count >= 3,
           body.dropFirst().dropLast().allSatisfy(\.isNumber) { return true }
        return false
    }

    // MARK: TerminalViewDelegate

    nonisolated func send(source: TerminalView, data: ArraySlice<UInt8>) {
        let bytes = Array(data)
        // SwiftTerm calls this on the main thread, synchronously from wheel(): read the flag now, not in the Task.
        let scroll = Thread.isMainThread && MainActor.assumeIsolated { self.scrolling }
        Task { @MainActor in
            if LiveTerminalModel.isQueryReply(bytes) { return }
            // ONR-52: a focus report (ESC [ I / ESC [ O, for programs that ask: Gemini CLI) is the phone's terminal
            // talking, not the person: the agent still gets it, but it never takes the session's size (the battery
            // saw Gemini's size move to the phone the moment it was opened).
            let focus = bytes == [0x1B, 0x5B, 0x49] || bytes == [0x1B, 0x5B, 0x4F]
            self.sendBytes(bytes, scroll: scroll || focus)
        }
    }

    /// True while wheel() sends a mouse wheel event (LAB-2841).
    private var scrolling = false

    nonisolated func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        Task { @MainActor in
            guard newCols > 10, newRows > 4 else { return }
            if !self.started { self.startIfReady(); return }
            // LAB-2841: at the session's size the view's cells are the session's, not the phone's: layoutTerminal
            // sends the phone's own size instead.
            if self.sessionSize == nil { self.scheduleResize(newCols, newRows) }
        }
    }

    // LAB-2676: the keyboard animation resizes the view several times; only the size it settles on goes to the Mac,
    // so the agent redraws once.
    private var resizeWork: DispatchWorkItem?
    private(set) var resizesSent = 0

    private func scheduleResize(_ cols: Int, _ rows: Int) {
        resizeWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, (cols, rows) != self.size, self.task != nil else { return }
            self.size = (cols, rows)
            self.resizesSent += 1
            self.sendControl("{\"type\":\"resize\",\"cols\":\(cols),\"rows\":\(rows)}")
        }
        resizeWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: w)
    }

    nonisolated func setTerminalTitle(source: TerminalView, title: String) {}
    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    nonisolated func scrolled(source: TerminalView, position: Double) {}
    nonisolated func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        if let url = URL(string: link) { Task { @MainActor in UIApplication.shared.open(url) } }
    }
    nonisolated func bell(source: TerminalView) {}
    nonisolated func clipboardCopy(source: TerminalView, content: Data) {
        if let s = String(data: content, encoding: .utf8) { Task { @MainActor in UIPasteboard.general.string = s } }
    }
    nonisolated func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
    nonisolated func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

/// LAB-2841: the terminal's container: lays the terminal out at the session's size, and pans sideways (or, with the
/// keyboard up before typing, up and down) when that is bigger than the screen.
final class LiveTerminalContainer: UIScrollView, UIScrollViewDelegate {
    let zoomContent = UIView()
    weak var model: LiveTerminalModel?

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(zoomContent)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 3
        isDirectionalLockEnabled = true
        contentInsetAdjustmentBehavior = .never
        showsVerticalScrollIndicator = false
        alwaysBounceHorizontal = false
        alwaysBounceVertical = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { zoomContent }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        model?.view.panGestureRecognizer.isEnabled = zoomScale <= minimumZoomScale
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        model?.userDidBeginScrolling()
    }

    func changeZoom(by factor: CGFloat) {
        let scale = min(maximumZoomScale, max(minimumZoomScale, zoomScale * factor))
        let center = convert(CGPoint(x: bounds.midX, y: bounds.midY), to: zoomContent)
        let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
        zoom(to: CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                        width: size.width, height: size.height), animated: true)
    }

    func setTerminalSize(_ size: CGSize) {
        let offset = contentOffset
        let scale = zoomScale
        let scaled = CGSize(width: size.width * scale, height: size.height * scale)
        zoomContent.bounds = CGRect(origin: .zero, size: size)
        zoomContent.center = CGPoint(x: scaled.width / 2, y: scaled.height / 2)
        contentSize = scaled
        let maxX = max(0, scaled.width - bounds.width)
        let maxY = max(0, scaled.height - bounds.height)
        contentOffset = CGPoint(x: min(maxX, max(0, offset.x)),
                                y: scale == 1 ? maxY : min(maxY, max(0, offset.y)))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        model?.layoutTerminal()
    }
}

/// The SwiftTerm view inside SwiftUI.
struct LiveTerminalView: UIViewRepresentable {
    @ObservedObject var model: LiveTerminalModel

    func makeUIView(context: Context) -> LiveTerminalContainer {
        let v = model.container
        DispatchQueue.main.async { model.startIfReady() }
        return v
    }

    func updateUIView(_ uiView: LiveTerminalContainer, context: Context) {
        DispatchQueue.main.async { model.startIfReady() }
    }
}

/// ONR-33 · the key bar above the keyboard: only what quick replies need. Esc, Tab, Select (the line picker),
/// Run (commands on the screen), Quit, More (⇧Tab, ^C, arrows, Return, Paste, Snippets) and hide keyboard.
final class TerminalKeyBar: UIInputView {
    private weak var model: LiveTerminalModel?

    init(model: LiveTerminalModel) {
        self.model = model
        super.init(frame: CGRect(x: 0, y: 0, width: 390, height: 46), inputViewStyle: .keyboard)
        allowsSelfSizing = true
        let row = UIStackView(arrangedSubviews: [
            button("esc", nil, "Escape") { $0?.key([0x1B]) },
            button("tab", "arrow.right.to.line", "Tab") { $0?.key([0x09]) },
            button("Select", "selection.pin.in.out", "Select text") { m in m?.hideKeyboard(); m?.onSelectText?() },
            button("Run", "play.fill", "Run a command from the screen") { $0?.onRunPicker?() },
            button(nil, "power", "Quit session", tint: .systemRed) { m in m?.hideKeyboard(); m?.onQuit?() },
            moreButton(),
            button(nil, "keyboard.chevron.compact.down", "Hide the keyboard") { $0?.hideKeyboard() },
        ])
        row.axis = .horizontal
        row.spacing = 6
        row.distribution = .fillProportionally
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
            heightAnchor.constraint(equalToConstant: 46),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func style(_ title: String?, _ icon: String?, tint: UIColor? = nil) -> UIButton.Configuration {
        var c = UIButton.Configuration.gray()
        c.title = title
        if let icon { c.image = UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)) }
        c.imagePadding = 4
        c.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8)
        c.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { a in
            var a = a; a.font = UIFont.systemFont(ofSize: 14, weight: .medium); return a
        }
        if let tint { c.baseForegroundColor = tint }
        return c
    }

    private func button(_ title: String?, _ icon: String?, _ label: String, tint: UIColor? = nil,
                        _ act: @escaping (LiveTerminalModel?) -> Void) -> UIButton {
        let b = UIButton(configuration: style(title, icon, tint: tint),
                         primaryAction: UIAction { [weak self] _ in act(self?.model) })
        b.accessibilityLabel = label
        return b
    }

    private func moreButton() -> UIButton {
        let m: (String, String, [UInt8]) -> UIAction = { [weak self] t, i, bytes in
            UIAction(title: t, image: UIImage(systemName: i)) { _ in self?.model?.key(bytes) }
        }
        let menu = UIMenu(children: [
            m("Return", "return", [0x0D]),
            m("Shift-Tab", "arrow.left.to.line", [0x1B, 0x5B, 0x5A]),
            m("Ctrl-C (interrupt)", "stop.circle", [0x03]),
            UIMenu(title: "Arrows", image: UIImage(systemName: "arrow.up.arrow.down"), children: [
                m("Up", "arrow.up", [0x1B, 0x5B, 0x41]), m("Down", "arrow.down", [0x1B, 0x5B, 0x42]),
                m("Left", "arrow.left", [0x1B, 0x5B, 0x44]), m("Right", "arrow.right", [0x1B, 0x5B, 0x43]),
            ]),
            UIAction(title: "Paste", image: UIImage(systemName: "doc.on.clipboard")) { [weak self] _ in self?.model?.pasteClipboard() },
            UIAction(title: "Snippets…", image: UIImage(systemName: "text.badge.plus")) { [weak self] _ in
                self?.model?.hideKeyboard(); self?.model?.onSnippets?()
            },
        ])
        let b = UIButton(configuration: style(nil, "ellipsis", tint: nil))
        b.menu = menu
        b.showsMenuAsPrimaryAction = true
        b.accessibilityLabel = "More keys"
        return b
    }
}
