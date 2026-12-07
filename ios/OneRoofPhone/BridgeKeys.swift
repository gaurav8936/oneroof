import CryptoKit
import Foundation
import Security
#if canImport(UIKit)
import UIKit
#endif

// LAB-2776 / 2777 / 2778 · keys mode on the phone (helper 0.8.0): this iPhone's own key, pairing v2, the sealed
// session, the Mac's paired devices (revoke) and its audit log. Seal.swift has the byte format.

/// This iPhone's X25519 key: made once, in the Keychain, never leaves the device (AfterFirstUnlockThisDeviceOnly, so
/// it is not in backups or on a new phone). CryptoKit's Secure Enclave keys are P-256 only, so this is a Keychain key.
enum DeviceKey {
    /// Tests on the Mac: an in-memory key, never the Keychain.
    static var override: Curve25519.KeyAgreement.PrivateKey?
    private static var cached: Curve25519.KeyAgreement.PrivateKey?

    static func key() throws -> Curve25519.KeyAgreement.PrivateKey {
        if let k = override ?? cached { return k }
        // LAB-2807: the key lives in the Keychain group shared with the Notification Service Extension, which opens
        // sealed alerts with it (SealedAlert.swift); a key made by an earlier build moves there once.
        SharedDeviceKey.migrateIfNeeded()
        if let k = SharedDeviceKey.load(group: nil) {
            cached = k
            return k
        }
        if let d = UserDefaults.standard.data(forKey: Keychain.fallbackKey + ".device"),   // an unsigned simulator build
           let k = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: d) {
            cached = k
            return k
        }
        let k = Curve25519.KeyAgreement.PrivateKey()
        if !SharedDeviceKey.store(k) {
            UserDefaults.standard.set(k.rawRepresentation, forKey: Keychain.fallbackKey + ".device")
        }
        cached = k
        return k
    }

    static var name: String {
        #if canImport(UIKit)
        return UIDevice.current.name
        #else
        return Host.current().localizedName ?? "Mac test"
        #endif
    }
}

/// Keys mode's session with one Mac. The request counter only ever grows (never reset with a new session), so a
/// (session, counter) pair is never used twice even while two requests race a new handshake.
actor KeyLink {
    private var keys: SessionKeys?
    private var seq: UInt64 = 0

    func current() -> SessionKeys? {
        guard let k = keys, k.expires > Date().addingTimeInterval(60) else { return nil }
        return k
    }
    func set(_ k: SessionKeys) { keys = k }
    func drop(_ sid: String) { if keys?.sid == sid { keys = nil } }
    func next() -> UInt64 { seq += 1; return seq }
}

struct PairedDevice: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let added: Double?
    let lastSeen: Double?
    let lastAddr: String?
    let current: Bool?
    var isThisPhone: Bool { current ?? false }
}

struct AuditEntry: Codable, Hashable, Identifiable {
    let ts: Double
    let device: String
    let name: String
    let addr: String
    let action: String
    let session: String
    let summary: String
    var id: String { "\(ts)-\(device)-\(action)" }
    var date: Date { Date(timeIntervalSince1970: ts) }
}

/// A live-view WebSocket: the request, and in keys mode its sealed channel and the sealed "open" message to send first.
/// LAB-2807: `relay` set = the same sealed live view through the relay (RelayTermSocket, `relayOpen` first).
struct TerminalLink {
    let request: URLRequest
    var out: SealChannel?
    var inn: SealChannel?
    var open: Data?
    var relay: URL?
    var relayOpen: Data?

    /// The socket LiveTerminal uses: a WebSocket to the Mac, or a stream through the relay.
    func socket() -> TermSocket {
        if let relay, let relayOpen { return RelayTermSocket(url: relay, open: relayOpen) }
        return URLSession.shared.webSocketTask(with: request)
    }
}

extension BridgeClient {
    private static func refusal(_ data: Data) -> (String?, String?) {
        let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return (j?["code"] as? String, j?["error"] as? String)
    }

    private func removedMessage() -> String {
        "This iPhone was removed from \(pairing.name). To use it again: run roof-phone pair on the Mac and scan the code."
    }

    /// A plain JSON POST (pairing and the handshake are the only unauthenticated calls).
    func plainPost(_ host: String, _ path: String, _ body: [String: Any]) async throws -> (Int, Data) {
        try await post(host, path, headers: ["Content-Type": "application/json"], body: try JSONSerialization.data(withJSONObject: body))
    }

    /// One POST to the helper: straight to `host`, or (host = relayMarker, LAB-2807) through the relay with the same
    /// path, headers and body. Only the sealed protocol uses it, so the relay sees nothing but ciphertext.
    func post(_ host: String, _ path: String, headers: [String: String], body: Data, timeout: TimeInterval? = nil) async throws -> (Int, Data) {
        if host == Self.relayMarker {
            guard let pipe = relayPipe else { throw URLError(.cannotConnectToHost) }
            return try await pipe.send(method: "POST", path: path, headers: headers, body: body, timeout: timeout ?? 20)
        }
        guard let url = URL(string: "http://\(host)\(path)") else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = body
        if let timeout { req.timeoutInterval = timeout }
        let (data, resp) = try await urlSession(for: host).data(for: req)
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    /// The session (a handshake on `host` when there is none or it is about to expire).
    func sessionKeys(via host: String, macKey: Data) async throws -> SessionKeys {
        if let k = await link.current() { return k }
        guard let device = pairing.device else { throw BridgeError(message: removedMessage()) }
        let hs = try Handshake(device: try DeviceKey.key(), deviceId: device, macKey: macKey)
        let (code, data) = try await plainPost(host, "/api/session-key", hs.body)
        guard code == 200, let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            let (c, msg) = Self.refusal(data)
            if c == "revoked" { throw BridgeError(message: removedMessage()) }
            throw BridgeError(message: msg ?? "The Mac answered \(code)")
        }
        let keys = try hs.finish(reply)
        await link.set(keys)
        return keys
    }

    /// One sealed request: POST /api/s with `Authorization: Roof <sid>`. A refused session (expired, or the helper
    /// restarted) makes a new one once; a removed iPhone says so.
    func keyed<T: Decodable>(_ host: String, _ macKey: Data, _ method: String, _ path: String, _ body: Data?, _ contentType: String) async throws -> T {
        for round in 0..<2 {
            let keys = try await sessionKeys(via: host, macKey: macKey)
            let seq = await link.next()
            let sealed = try keys.sealRequest(seq: seq, method: method, path: path, body: body, contentType: contentType)
            let (code, data) = try await post(host, "/api/s", headers: ["Authorization": "Roof \(keys.sid)",
                                                                        "Content-Type": "application/octet-stream"],
                                              body: sealed, timeout: (body?.count ?? 0) > 1_000_000 ? 60 : nil)   // an image over cellular
            if host != Self.relayMarker { preferred = host }
            if code == 401 {
                let (c, msg) = Self.refusal(data)
                if c == "session", round == 0 { await link.drop(keys.sid); continue }
                throw BridgeError(message: c == "revoked" || c == "session" ? removedMessage() : msg ?? "Not paired")
            }
            guard code == 200 else { throw BridgeError(message: Self.refusal(data).1 ?? "The Mac answered \(code)") }
            let (status, inner) = try keys.openResponse(seq: seq, data)
            guard (200..<300).contains(status) else {
                throw BridgeError(message: Self.refusal(inner).1 ?? "The Mac answered \(status)")
            }
            return try JSONDecoder().decode(T.self, from: inner)
        }
        throw BridgeError(message: removedMessage())
    }

    /// Pairing v2: send this iPhone's public key, sealed to the Mac's key with the QR's one-time code. Every address
    /// at once; the first Mac that answers decides. Returns the pairing to keep (device id set, code dropped).
    static func register(_ p: Pairing) async throws -> Pairing {
        guard let mk = p.macKeyData, let code = p.code else { throw BridgeError(message: "Not a v2 pairing link") }
        let body = try RoofSeal.pairBody(device: try DeviceKey.key(), name: DeviceKey.name, macKey: mk, code: code)
        let client = BridgeClient(pairing: p)
        let result: Result<String, Error>? = await withTaskGroup(of: Result<String, Error>.self) { g in
            for host in p.hosts {
                g.addTask {
                    do {
                        let (status, data) = try await client.plainPost(host, "/api/pair", body)
                        let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                        if status == 200, let id = j?["device"] as? String { return .success(id) }
                        return .failure(BridgeError(message: j?["error"] as? String ?? "The Mac answered \(status)"))
                    } catch { return .failure(error) }
                }
            }
            var answered: Result<String, Error>?
            var last: Result<String, Error>?
            for await r in g {
                switch r {
                case .success: g.cancelAll(); return r
                case .failure(let e as BridgeError): answered = .failure(e)
                case .failure: last = r
                }
            }
            return answered ?? last
        }
        guard let result else { throw BridgeError(message: "Can't reach \(p.name)") }
        var done = p
        done.device = try result.get()
        done.code = nil
        return done
    }

    // MARK: LAB-2777 devices · LAB-2778 audit

    private struct DeviceList: Codable { let devices: [PairedDevice]; let you: String? }
    private struct Revoked: Codable {
        let revoked: String?
        let isSelf: Bool?
        enum CodingKeys: String, CodingKey { case revoked, isSelf = "self" }
    }
    private struct AuditList: Codable { let entries: [AuditEntry] }

    func pairedDevices() async throws -> [PairedDevice] { try await (request("GET", "/api/devices/paired") as DeviceList).devices }
    /// True when it was this iPhone (it is then no longer paired with that Mac).
    func revoke(_ id: String) async throws -> Bool {
        let r: Revoked = try await request("POST", "/api/devices/paired/revoke", body: ["id": id])
        if r.isSelf == true, let sid = await link.current()?.sid { await link.drop(sid) }
        return r.isSelf ?? false
    }
    func audit(limit: Int = 100) async throws -> [AuditEntry] { try await (request("GET", "/api/audit?limit=\(limit)") as AuditList).entries }

    /// The live view's WebSockets, one per address (the one that answered last first). Keys mode: /api/s/terminal with
    /// its own channel keys per socket and the session named in the first sealed message, not in the URL.
    func terminalLinks(_ id: String, cols: Int, rows: Int) async throws -> [TerminalLink] {
        guard let mk = pairing.macKeyData else {
            return terminalRequests(id, cols: cols, rows: rows).map { TerminalLink(request: $0) }
        }
        if await link.current() == nil { _ = try await hello() }   // makes the session on whichever path answers
        let order = hostsInOrder()
        guard let host = order.first else { return [] }
        let keys = try await sessionKeys(via: route.onRelay && relayPipe != nil ? Self.relayMarker : host, macKey: mk)
        // LAB-2841: follow, the size follows whoever types (helper 0.10.1+; an older helper ignores it)
        let open = try JSONSerialization.data(withJSONObject: ["type": "open", "id": id, "cols": cols, "rows": rows,
                                                               "follow": true] as [String: Any])
        var links: [TerminalLink] = order.compactMap { host in
            guard let url = URL(string: "ws://\(host)/api/s/terminal") else { return nil }
            let ch = keys.channel()
            var req = URLRequest(url: url)
            req.setValue("Roof \(keys.sid)", forHTTPHeaderField: "Authorization")
            req.setValue(ch.id, forHTTPHeaderField: "X-Roof-Channel")
            req.timeoutInterval = 8
            return TerminalLink(request: req, out: ch.out, inn: ch.inn, open: open)
        }
        // LAB-2807: the relay too: first while requests go through it, else after every address
        if let url = pairing.relayURL {
            let ch = keys.channel()
            let r = TerminalLink(request: URLRequest(url: url), out: ch.out, inn: ch.inn, open: open, relay: url,
                                 relayOpen: RelayWire.liveOpen(sid: keys.sid, channel: ch.id))
            if route.onRelay { links.insert(r, at: 0) } else { links.append(r) }
        }
        return links
    }
}
