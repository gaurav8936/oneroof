import CryptoKit
import Foundation

// LAB-2807 · iPhone 1.1: the relay fallback. When no direct address answers (cellular without Tailscale), the phone
// reaches its Mac through the relay (`wss://<relay>/v1/phone?mac=<mac id>`), a dumb pipe that sees only ciphertext,
// sizes and timing. Inside, the phone speaks exactly the sealed protocol it speaks directly (session-key, POST /api/s,
// the sealed live view): the helper runs relayed requests through the same code as direct ones. The stream layer
// (chunks, request ids, live-view messages) is documented in bridge/roofrelay.py and bridge/README.md § 0.9.0.
// Foundation + CryptoKit only, so ios/Tests/run.sh compiles it on the Mac and runs it against a fake relay.

enum RelayWire {
    /// Stream-layer chunk size: + 1 flag byte stays under the relay's 16 KB frame cap.
    static let chunk = 15 * 1024
    static let messageMax = 32 << 20
    static let req: UInt8 = 1, res: UInt8 = 2, wsOpen: UInt8 = 3, wsOK: UInt8 = 4, wsMsg: UInt8 = 5, wsClose: UInt8 = 6

    /// The Mac's routing id at the relay: the first 16 hex digits of SHA-256 of its public key.
    static func macId(_ macKey: Data) -> String {
        SHA256.hash(data: macKey).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// `relay` as the helper advertises it: a bare host ("relay.zibajoon.com" → wss://host) or a ws(s):// URL (tests).
    static func phoneURL(relay: String, macKey: Data) -> URL? {
        let base: String
        if relay.hasPrefix("wss://") || relay.hasPrefix("ws://") {
            base = relay.hasSuffix("/") ? String(relay.dropLast()) : relay
        } else {
            guard isHost(relay) else { return nil }
            base = "wss://" + relay
        }
        return URL(string: "\(base)/v1/phone?mac=\(macId(macKey))")
    }

    /// A relay value from a pairing link or /api/hello: a host name (letters, digits, dots, dashes, optional :port) or
    /// a ws(s):// URL. Anything else is ignored, so a link can't point the phone somewhere odd.
    static func valid(_ s: String?) -> String? {
        guard let s, !s.isEmpty, s.count < 200 else { return nil }
        if s.hasPrefix("wss://") || s.hasPrefix("ws://") { return URL(string: s)?.host != nil ? s : nil }
        return isHost(s) ? s : nil
    }

    private static func isHost(_ s: String) -> Bool {
        !s.isEmpty && s.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == ":" } && s.first != "."
    }

    static func be32(_ n: UInt32) -> Data { withUnsafeBytes(of: n.bigEndian) { Data($0) } }

    static func u32(_ d: Data) -> UInt32 { d.prefix(4).reduce(0) { $0 << 8 | UInt32($1) } }

    /// A message → relay payloads (flag ‖ chunk; flag 1 = more follow).
    static func chunks(_ m: Data) -> [Data] {
        if m.isEmpty { return [Data([0])] }
        var out: [Data] = []
        var i = m.startIndex
        while i < m.endIndex {
            let j = m.index(i, offsetBy: chunk, limitedBy: m.endIndex) ?? m.endIndex
            out.append(Data([j < m.endIndex ? 1 : 0]) + m[i..<j])
            i = j
        }
        return out
    }

    /// REQ: id ‖ {"m","p","h"} ‖ \n ‖ body.
    static func request(id: UInt32, method: String, path: String, headers: [String: String], body: Data) -> Data {
        let head = (try? JSONSerialization.data(withJSONObject: ["m": method, "p": path, "h": headers])) ?? Data("{}".utf8)
        return Data([req]) + be32(id) + head + Data([0x0A]) + body
    }

    /// RES → (id, status, content type, body).
    static func response(_ m: Data) -> (id: UInt32, status: Int, type: String, body: Data)? {
        let b = Data(m)
        guard b.count >= 5, b[0] == res else { return nil }
        let rest = b.subdata(in: 5..<b.count)
        guard let nl = rest.firstIndex(of: 0x0A),
              let head = (try? JSONSerialization.jsonObject(with: rest.subdata(in: 0..<nl))) as? [String: Any],
              let s = head["s"] as? Int else { return nil }
        return (u32(b.subdata(in: 1..<5)), s, head["t"] as? String ?? "", rest.subdata(in: (nl + 1)..<rest.count))
    }

    /// WSOPEN: the live view's path and headers (the same the phone sends a direct /api/s/terminal).
    static func liveOpen(sid: String, channel: String) -> Data {
        let j = (try? JSONSerialization.data(withJSONObject: ["p": "/api/s/terminal",
                                                               "h": ["Authorization": "Roof \(sid)", "X-Roof-Channel": channel]])) ?? Data()
        return Data([wsOpen]) + j
    }
}

/// Joins chunks back into messages.
struct RelayReassembler {
    private var buf = Data()

    mutating func feed(_ payload: Data) throws -> Data? {
        let p = Data(payload)
        guard let flag = p.first else { return nil }
        buf.append(p.dropFirst())
        if buf.count > RelayWire.messageMax { buf = Data(); throw BridgeError(message: "The relay sent too much") }
        guard flag == 0 else { return nil }
        defer { buf = Data() }
        return buf
    }
}

/// Which way to try first (pure, so ios/Tests can check it). Direct addresses first; after a request had to go through
/// the relay, the next ones go straight to the relay (no 6–12 s wait on dead home addresses) and the direct addresses
/// are tried again in the background once a minute, so the phone moves back as soon as home Wi-Fi or Tailscale answers.
struct RouteChooser {
    enum Plan: Equatable { case directOnly, directThenRelay, relayOnly, relayAndProbeDirect }
    static let recheck: TimeInterval = 60
    private(set) var onRelay = false
    private(set) var lastDirectTry: Date?

    func plan(hasRelay: Bool, now: Date = Date()) -> Plan {
        guard hasRelay else { return .directOnly }
        guard onRelay else { return .directThenRelay }
        if let t = lastDirectTry, now.timeIntervalSince(t) < Self.recheck { return .relayOnly }
        return .relayAndProbeDirect
    }
    mutating func probing(now: Date = Date()) { lastDirectTry = now }
    mutating func directWorked() { onRelay = false; lastDirectTry = nil }
    mutating func relayWorked(now: Date = Date()) {
        if !onRelay { lastDirectTry = now }   // the direct race just failed: wait a minute before probing it
        onRelay = true
    }
    mutating func relayFailed() { onRelay = false }
}

/// RouteChooser behind a lock (BridgeClient is used from several tasks at once).
final class RouteState: @unchecked Sendable {
    private var r = RouteChooser()
    private let lock = NSLock()
    func plan(hasRelay: Bool) -> RouteChooser.Plan {
        lock.lock(); defer { lock.unlock() }
        let p = r.plan(hasRelay: hasRelay)
        if p == .relayAndProbeDirect { r.probing() }
        return p
    }
    var onRelay: Bool { lock.lock(); defer { lock.unlock() }; return r.onRelay }
    func directWorked() { lock.lock(); r.directWorked(); lock.unlock() }
    func relayWorked() { lock.lock(); r.relayWorked(); lock.unlock() }
    func relayFailed() { lock.lock(); r.relayFailed(); lock.unlock() }
}

/// The request stream through the relay: one WebSocket, many requests in flight (each with its own id), opened on
/// first use and again after it drops.
final class RelayPipe: @unchecked Sendable {
    let url: URL
    private let session: URLSession
    private var task: URLSessionWebSocketTask?
    private var waiting: [UInt32: CheckedContinuation<(Int, Data), Error>] = [:]
    private var nextId: UInt32 = 0
    private var reasm = RelayReassembler()
    private let lock = NSLock()

    init(url: URL) {
        self.url = url
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.waitsForConnectivity = false
        session = URLSession(configuration: cfg)
    }

    /// One HTTP-shaped request to the Mac's helper: (status, body). Throws a URLError-like error when the relay or the
    /// Mac can't be reached (the caller then reports "Can't reach"); a BridgeError only comes from the Mac itself.
    func send(method: String, path: String, headers: [String: String], body: Data, timeout: TimeInterval = 20) async throws -> (Int, Data) {
        let (t, id) = open()
        let msg = RelayWire.request(id: id, method: method, path: path, headers: headers, body: body)
        return try await withCheckedThrowingContinuation { (c: CheckedContinuation<(Int, Data), Error>) in
            lock.lock()
            waiting[id] = c
            lock.unlock()
            Task {
                do {
                    for part in RelayWire.chunks(msg) { try await t.send(.data(part)) }
                } catch {
                    self.finish(id, .failure(error))
                    self.drop(t, error)
                    return
                }
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                self.finish(id, .failure(URLError(.timedOut)))
            }
        }
    }

    private func open() -> (URLSessionWebSocketTask, UInt32) {
        lock.lock()
        defer { lock.unlock() }
        nextId &+= 1
        if let t = task { return (t, nextId) }
        let t = session.webSocketTask(with: url)
        task = t
        reasm = RelayReassembler()
        t.resume()
        receive(t)
        return (t, nextId)
    }

    private func finish(_ id: UInt32, _ r: Result<(Int, Data), Error>) {
        lock.lock()
        let c = waiting.removeValue(forKey: id)
        lock.unlock()
        c?.resume(with: r)
    }

    private func drop(_ t: URLSessionWebSocketTask, _ e: Error) {
        lock.lock()
        guard task === t else { lock.unlock(); return }
        task = nil
        let all = waiting
        waiting = [:]
        lock.unlock()
        t.cancel(with: .goingAway, reason: nil)
        for c in all.values { c.resume(throwing: e) }
    }

    private func receive(_ t: URLSessionWebSocketTask) {
        t.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let e):
                self.drop(t, e)
            case .success(let m):
                if case .data(let d) = m {
                    self.lock.lock()
                    let whole = try? self.reasm.feed(d)
                    self.lock.unlock()
                    if let whole, let r = RelayWire.response(whole) { self.finish(r.id, .success((r.status, r.body))) }
                }
                self.receive(t)
            }
        }
    }

    func close() {
        lock.lock()
        let t = task
        task = nil
        lock.unlock()
        t?.cancel(with: .normalClosure, reason: nil)
    }
}

/// What LiveTerminal.swift needs from a live-view socket: URLSessionWebSocketTask has exactly this shape, and
/// RelayTermSocket gives the same over the relay.
protocol TermSocket: AnyObject {
    func resume()
    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?)
    func send(_ message: URLSessionWebSocketTask.Message, completionHandler: @escaping @Sendable (Error?) -> Void)
    func receive(completionHandler: @escaping @Sendable (Result<URLSessionWebSocketTask.Message, Error>) -> Void)
}

extension URLSessionWebSocketTask: TermSocket {}

/// The sealed live view through the relay: its own phone stream; WSOPEN names /api/s/terminal with the session and
/// channel headers, then every sealed frame is one WSMSG each way. The Mac keeps frames sent before WSOK.
final class RelayTermSocket: TermSocket, @unchecked Sendable {
    private let task: URLSessionWebSocketTask
    private let openMessage: Data
    private var reasm = RelayReassembler()
    private let lock = NSLock()

    init(url: URL, open: Data) {
        task = URLSession.shared.webSocketTask(with: url)
        openMessage = open
    }

    func resume() {
        task.resume()
        for part in RelayWire.chunks(openMessage) { task.send(.data(part)) { _ in } }
    }

    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        task.send(.data(Data([0, RelayWire.wsClose]) + Data(#"{"s":0}"#.utf8))) { _ in }
        task.cancel(with: closeCode, reason: reason)
    }

    func send(_ message: URLSessionWebSocketTask.Message, completionHandler: @escaping @Sendable (Error?) -> Void) {
        let payload: Data
        switch message {
        case .data(let d): payload = d
        case .string(let s): payload = Data(s.utf8)   // keys mode only sends sealed data; kept for the protocol's shape
        @unknown default: return completionHandler(nil)
        }
        let parts = RelayWire.chunks(Data([RelayWire.wsMsg]) + payload)
        for (i, part) in parts.enumerated() {
            task.send(.data(part)) { e in if e != nil || i == parts.count - 1 { completionHandler(e) } }
        }
    }

    func receive(completionHandler: @escaping @Sendable (Result<URLSessionWebSocketTask.Message, Error>) -> Void) {
        task.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let e):
                completionHandler(.failure(e))
            case .success(.data(let d)):
                self.lock.lock()
                let whole: Data?
                do { whole = try self.reasm.feed(d) } catch { self.lock.unlock(); return completionHandler(.failure(error)) }
                self.lock.unlock()
                guard let m = whole, let kind = m.first else { return self.receive(completionHandler: completionHandler) }
                switch kind {
                case RelayWire.wsMsg:
                    completionHandler(.success(.data(m.dropFirst())))
                case RelayWire.wsClose:
                    let j = (try? JSONSerialization.jsonObject(with: m.dropFirst())) as? [String: Any]
                    let s = j?["s"] as? Int ?? 0
                    let msg = s == 401 ? "The Mac refused the live view's session" : (j?["error"] as? String ?? "The live view closed")
                    completionHandler(.failure(BridgeError(message: msg)))
                default:   // WSOK and anything newer: wait for the next message
                    self.receive(completionHandler: completionHandler)
                }
            case .success:
                self.receive(completionHandler: completionHandler)
            }
        }
    }
}
