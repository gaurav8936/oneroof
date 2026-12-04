import SwiftTerm
import SwiftUI
import UIKit

// LAB-2405 · the session as a real terminal: SwiftTerm fed by the bridge's WebSocket, which attaches to the session as
// roofd's viewer (a second screen next to the Mac's). The phone's size wins while it watches; the Mac gets its own size
// back when the phone leaves.

enum LiveState: Equatable {
    case connecting
    case live
    case unsupported(String)   // a holder from before the viewer role: the text view takes over
    case ended
    case failed(String)
}

@MainActor
final class LiveTerminalModel: NSObject, ObservableObject, TerminalViewDelegate, UIGestureRecognizerDelegate {
    @Published var state: LiveState = .connecting
    let view: TerminalView
    private let client: BridgeClient
    private let sessionId: String
    private var task: URLSessionWebSocketTask?
    private var size: (Int, Int) = (0, 0)
    private var started = false

    init(client: BridgeClient, sessionId: String, fontSize: CGFloat) {
        self.client = client
        self.sessionId = sessionId
        view = TerminalView(frame: CGRect(x: 0, y: 0, width: 390, height: 600),
                            font: UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular))
        super.init()
        view.terminalDelegate = self
        view.nativeBackgroundColor = UIColor(red: 0x1d / 255, green: 0x1f / 255, blue: 0x21 / 255, alpha: 1)
        view.nativeForegroundColor = UIColor(white: 0.9, alpha: 1)
        view.optionAsMetaKey = true
        // A tap puts the keyboard up; it is never a mouse click sent to the agent (LAB-2512).
        view.allowMouseReporting = false
        let pan = UIPanGestureRecognizer(target: self, action: #selector(scrollPan(_:)))
        pan.delegate = self
        view.addGestureRecognizer(pan)
    }

    // MARK: scrolling (LAB-2512)
    // Codex and Claude (no-flicker) draw on the alternate screen, which has no scrollback on the phone, so a drag
    // there is turned into what the Mac's scroll wheel sends: wheel events when the agent asked for the mouse, else
    // arrow keys (as Terminal.app does). On the normal screen SwiftTerm scrolls its own history.

    private var scrollCarry: CGFloat = 0

    nonisolated func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    nonisolated func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        MainActor.assumeIsolated {
            guard let pan = g as? UIPanGestureRecognizer, view.getTerminal().isCurrentBufferAlternate else { return false }
            let v = pan.velocity(in: view)
            return abs(v.y) > abs(v.x)
        }
    }

    @objc private func scrollPan(_ g: UIPanGestureRecognizer) {
        switch g.state {
        case .began:
            scrollCarry = 0
        case .changed:
            scrollCarry += g.translation(in: view).y
            g.setTranslation(.zero, in: view)
            let step = max(view.font.lineHeight, 8)
            var n = 0
            while abs(scrollCarry) >= step && n < 40 {
                let up = scrollCarry > 0   // the finger moves down: earlier output comes into view
                scrollCarry += up ? -step : step
                wheel(up: up, at: g.location(in: view))
                n += 1
            }
        default:
            break
        }
    }

    private func wheel(up: Bool, at p: CGPoint) {
        let t = view.getTerminal()
        if t.mouseMode != .off {
            let col = min(max(0, Int(p.x / max(1, view.bounds.width / CGFloat(t.cols)))), t.cols - 1)
            let row = min(max(0, Int(p.y / max(1, view.bounds.height / CGFloat(t.rows)))), t.rows - 1)
            t.sendEvent(buttonFlags: up ? 64 : 65, x: col, y: row)
        } else {
            let k: UInt8 = up ? 0x41 : 0x42
            sendBytes(t.applicationCursor ? [0x1B, 0x4F, k] : [0x1B, 0x5B, k])
        }
    }

    /// Puts the keyboard away (LAB-2513): SwiftTerm's own key-bar button only swaps keyboards.
    func hideKeyboard() {
        _ = view.resignFirstResponder()
        view.endEditing(true)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    func showKeyboard() { _ = view.becomeFirstResponder() }

    /// Connect once the view has its real size (cols × rows come from the layout).
    func startIfReady() {
        let t = view.getTerminal()
        guard !started, t.cols > 10, t.rows > 4 else { return }
        started = true
        size = (t.cols, t.rows)
        connect()
    }

    private var requests: [URLRequest] = []
    private var attemptIndex = 0
    private var everLive = false

    private func connect() {
        state = .connecting
        requests = client.terminalRequests(sessionId, cols: size.0, rows: size.1)
        attemptIndex = 0
        guard !requests.isEmpty else {
            state = .failed("No address for the Mac")
            return
        }
        open(requests[0])
    }

    private func open(_ req: URLRequest) {
        let task = URLSession.shared.webSocketTask(with: req)
        self.task = task
        task.resume()
        receive()
    }

    /// Before the first byte arrives a failure tries the Mac's next address (home network, then Tailscale: LAB-2503).
    private func failed(_ e: Error) {
        if !everLive, attemptIndex + 1 < requests.count {
            attemptIndex += 1
            open(requests[attemptIndex])
            return
        }
        if state == .connecting || state == .live { state = .failed(e.localizedDescription) }
    }

    /// The text size changes in place: SwiftTerm re-measures, and the new cols × rows go to the session.
    func setFontSize(_ size: CGFloat) {
        view.font = UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    func stop() {
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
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
                case .success(.data(let d)):
                    self.everLive = true
                    if self.state != .live { self.state = .live }
                    self.view.feed(byteArray: ArraySlice([UInt8](d)))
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
            state = .live
        case "exit":
            state = .ended
        case "error":
            let code = j["code"] as? String ?? ""
            let msg = j["message"] as? String ?? "error"
            state = code == "not_primary"
                ? .unsupported("This session started before the One Roof update, so it shows as text. Sessions started after the update show live.")
                : .failed(msg)
            stop()
        default:
            break
        }
    }

    func sendBytes(_ bytes: [UInt8]) {
        guard !bytes.isEmpty, let task else { return }
        let msg = ["type": "input", "data": Data(bytes).base64EncodedString()]
        guard let data = try? JSONSerialization.data(withJSONObject: msg), let s = String(data: data, encoding: .utf8) else { return }
        task.send(.string(s)) { _ in }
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
        return false
    }

    // MARK: TerminalViewDelegate

    nonisolated func send(source: TerminalView, data: ArraySlice<UInt8>) {
        let bytes = Array(data)
        Task { @MainActor in
            if LiveTerminalModel.isQueryReply(bytes) { return }
            self.sendBytes(bytes)
        }
    }

    nonisolated func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        Task { @MainActor in
            guard newCols > 10, newRows > 4 else { return }
            if !self.started { self.startIfReady(); return }
            guard (newCols, newRows) != self.size, let task = self.task else { return }
            self.size = (newCols, newRows)
            let msg = "{\"type\":\"resize\",\"cols\":\(newCols),\"rows\":\(newRows)}"
            task.send(.string(msg)) { _ in }
        }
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

/// The SwiftTerm view inside SwiftUI.
struct LiveTerminalView: UIViewRepresentable {
    @ObservedObject var model: LiveTerminalModel

    func makeUIView(context: Context) -> TerminalView {
        let v = model.view
        DispatchQueue.main.async { model.startIfReady() }
        return v
    }

    func updateUIView(_ uiView: TerminalView, context: Context) {
        DispatchQueue.main.async { model.startIfReady() }
    }
}
