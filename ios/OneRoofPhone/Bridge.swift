import Foundation
import Security

// LAB-2356 · the phone side of bridge/roof_bridge.py: the sessions on the owner's Mac, over plain HTTP on home Wi-Fi
// (or Tailscale), with the pairing token as a bearer token. No server in between.
// LAB-2776 (helper 0.8.0): a pairing from a v2 QR has the Mac's public key instead: this iPhone's own key, every
// request and the live view sealed end to end (Seal.swift, BridgeKeys.swift). Token pairings still work.
// LAB-2807 (iPhone 1.1, helper 0.9.0): when no address answers, keys mode falls back to the relay the helper names
// (RelayTransport.swift): the same sealed requests and live view, through a pipe that sees only ciphertext.

struct RemoteSession: Codable, Identifiable, Hashable {
    let id: String
    let label: String
    let title: String
    let agent: String?
    let status: String
    let question: String
    let cwd: String
    let active: Double?
    let created: Double?
    let attached: Bool
    let exited: Bool
    let fromPhone: Bool
    // Bridge 0.4.0+ (LAB-2514): the Mac's own row — its name, group, tier, stickers, project, caption and seat.
    // Optional, so an older bridge still decodes.
    var name: String?
    var group: String?          // pinned · needsYou · active · next · planned · exited · dnu
    var tier: String?           // now · parked · shipped (inside Active)
    var tags: [Sticker]?
    var repo: String?  // ONR-97
    var workstream: String?
    var caption: String?
    var badge: SeatBadge?
    var seat: String?
    var pinned: Bool?
    var old: Bool?
    var isShell: Bool?
    var live: Bool?
    var place: String?
    /// LAB-2667: which paired Mac the row came from (set on the phone, not by the bridge).
    var mac: String?
    /// ONR-69 (owner 12-15): a loop's round (tagged `loop:<id>`, the Mac's SessionScope.isLoop) is not a session the
    /// owner works in; the Mac keeps it out of its list and so does the phone.
    var isLoopRound: Bool {
        (tags ?? []).contains { $0.id.hasPrefix("loop:") || $0.label.hasPrefix("loop:") }
    }
    /// LAB-2775 (helper 0.7.0+): where the session lives: oneroof · roof-phone · tmux · terminal · iterm.
    var source: String?
    /// ONR-40 (helper 0.19.0+): the row of the session that started this one (an adversarial review round's author).
    var windowId: String?
    var relationship: String?
    var roleTitle: String?
    var familyKind: AgentGroupKind {
        relationship.flatMap(AgentGroupKind.init(rawValue:)) ?? .of(reviewer: reviewer, name: displayName)
    }
    var parent: String?
    /// ONR-73 (helper 0.20.0+, iPad parity G-01): the Mac's review tree (option D): a reviewer row, its badge, and a
    /// parent's review loop.
    var reviewer: Bool?
    /// ONR-73 (G-13): the model the session runs (an open-weight id, Hermes, or the seat's model name).
    var model: String?
    var review: ReviewBadge?
    var reviewLoop: ReviewLoopInfo?
    /// ONR-98: the Mac's own id for a saved session (a launch the app made from the iPad is found by it).
    var uuid: String?
    /// The badge text for a session that isn't One Roof's own (nil for One Roof rows and older helpers).
    var sourceLabel: String? {
        switch source {
        case "roof-phone": return "roof-phone"
        case "tmux": return "tmux"
        case "terminal": return "Terminal tab"
        case "iterm": return "iTerm tab"
        default: return nil
        }
    }

    /// Bridge 0.5.0 sends the Mac's own flag (true for a pinned row that needs you too); `wantsYou` falls back for
    /// older bridges.
    var needsYou: Bool?
    var wantsYou: Bool { needsYou ?? (group == "needsYou" || (group == nil && (status == "blocked" || !question.isEmpty))) }
    var shell: Bool { isShell ?? (agent == nil) }
    var displayName: String { name ?? label }
    var openable: Bool { live ?? !exited }
    var agentName: String {
        switch agent {
        case "claude": return "Claude"
        case "codex": return "Codex"
        case "kimi": return "Kimi"
        case "agy": return "Antigravity"
        case "gemini": return "Gemini"
        case "opencode": return "Open-weight"
        case "hermes": return "Hermes"
        case nil: return "Terminal"
        case let a?: return a.capitalized
        }
    }
    var activeDate: Date? { active.map { Date(timeIntervalSince1970: $0) } }
}

struct Sticker: Codable, Hashable {
    let id: String
    let label: String
    let fill: String
    let ink: String
}

struct SeatBadge: Codable, Hashable {
    let mono: String
    let fill: String
    let ink: String
}

/// One card of the Mac's New session sheet (bridge 0.4.0+, LAB-2516): Claude1, Claude2, Codex1 … Terminal.
struct Seat: Codable, Hashable, Identifiable {
    let id: String
    let agent: String
    let number: Int
    let label: String
    let name: String
    let badge: SeatBadge
    let permission: String
    var signedIn: Bool?  // ONR-97
    var usage: Int?
    var isShell: Bool { agent == "shell" }
}

struct Project: Codable, Identifiable, Hashable {
    let path: String
    let name: String
    var id: String { path }
}

struct Screen: Codable {
    let text: String
    let session: RemoteSession
}

struct Hello: Codable {
    let name: String
    let bridge: String
    let roofd: String?
    let sessions: Int?
    let hosts: [String]?   // LAB-2503: the Mac's addresses now (bridge 0.3.0+), Tailscale included
    /// LAB-2747 (helper 0.6.0+): "roofd" with the One Roof Mac app, "standalone" without it; whether Linear is set up.
    var backend: String?
    var linear: Bool?
    var withOneRoof: Bool { backend != "standalone" }
    /// LAB-2776 (helper 0.8.0+): ["token", "keys"]: how phones may pair; `you` is this iPhone's device id in keys mode.
    var auth: [String]?
    var you: String?
    var offersKeys: Bool { auth?.contains("keys") ?? false }
    /// LAB-2807 (helper 0.9.0+): the relay this Mac keeps a connection to, and whether that connection is up now.
    var relay: String?
    var relayUp: Bool?
}

/// Where the Mac is and what lets this phone in: the shared token (older pairing) or, from a v2 QR, the Mac's public
/// key and this iPhone's device id there (LAB-2776).
struct Pairing: Codable, Equatable {
    var hosts: [String]          // "MacBook-Pro.local:3972", "192.168.1.133:3972" — tried in order
    var token: String            // "" in keys mode
    var name: String
    var macKey: String?          // the Mac's X25519 public key, base64url (keys mode)
    var device: String?          // this iPhone's id on that Mac, from /api/pair
    /// LAB-2807: the relay the Mac's helper uses ("relay.zibajoon.com"), from the link or /api/hello (keys mode only).
    var relay: String?
    /// The one-time code from the QR, used once by /api/pair and never stored.
    var code: String?
    var isDemo: Bool { hosts == [DemoMac.host] }
    var usesKeys: Bool { macKey != nil }
    var macKeyData: Data? { macKey.flatMap(RoofSeal.unb64u) }
    /// The relay's phone URL for this Mac, when this pairing can use it (keys mode and a relay).
    var relayURL: URL? {
        guard let r = relay, let mk = macKeyData else { return nil }
        return RelayWire.phoneURL(relay: r, macKey: mk)
    }

    private enum CodingKeys: String, CodingKey { case hosts, token, name, macKey, device, relay }

    /// `oneroof://pair?hosts=a:3972,b:3972&token=…&name=…` (the QR from bridge/pair.sh), or (helper 0.8.0, LAB-2776)
    /// `oneroof://pair?v=2&hosts=…&name=…&mk=<Mac public key>&code=<one-time code>` from `roof-phone pair`.
    init?(url: URL) {
        guard url.scheme == "oneroof", url.host == "pair",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        func q(_ k: String) -> String? { items.first { $0.name == k }?.value }
        guard let hosts = q("hosts") ?? q("host") else { return nil }
        if q("v") == "2" {
            guard let mk = q("mk"), RoofSeal.unb64u(mk)?.count == 32, let code = q("code"), !code.isEmpty else { return nil }
            self.token = ""
            self.macKey = mk
            self.code = code
            self.relay = RelayWire.valid(q("relay"))   // LAB-2807
        } else {
            guard let token = q("token"), !token.isEmpty else { return nil }
            self.token = token
        }
        self.hosts = hosts.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        self.name = q("name") ?? "Mac"
        if self.hosts.isEmpty { return nil }
    }

    init(hosts: [String], token: String, name: String) {
        self.hosts = hosts; self.token = token; self.name = name
    }

    /// What an address is, in words: Tailscale (100.64.0.0/10) works away from home; the others only on home Wi-Fi.
    static func kind(_ host: String) -> String {
        let ip = host.split(separator: ":").first.map(String.init) ?? host
        let p = ip.split(separator: ".").compactMap { Int($0) }
        if p.count == 4, p[0] == 100, (64...127).contains(p[1]) { return "Tailscale (away from home)" }
        if ip.hasSuffix(".ts.net") { return "Tailscale (away from home)" }
        return "Home network"
    }

    var hasAwayAddress: Bool { hosts.contains { Pairing.kind($0).hasPrefix("Tailscale") } }

    /// LAB-2503: add the addresses the Mac reports now (a pairing made before Tailscale lacks its address).
    func adding(_ more: [String]) -> Pairing {
        var p = self
        for h in more where !p.hosts.contains(h) { p.hosts.append(h) }
        return p
    }

    /// LAB-2807: what /api/hello says now (addresses, relay). A Mac that turned its relay off clears it here.
    func updated(from hello: Hello) -> Pairing {
        var p = adding(hello.hosts ?? [])
        if usesKeys, hello.relayUp != nil {   // helper 0.9.0+ always sends relayUp; relay null = turned off
            p.relay = RelayWire.valid(hello.relay)
        }
        return p
    }
}

enum Keychain {
    static let service = "io.github.gaurav8936.oneroof.ios"
    static let fallbackKey = "pairing.fallback"

    /// LAB-2667: every paired Mac, in order (the first is the default for New session).
    static func saveAll(_ ps: [Pairing]) {
        guard let data = try? JSONEncoder().encode(ps) else { return }
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: "pairings"]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        if SecItemAdd(add as CFDictionary, nil) != errSecSuccess { UserDefaults.standard.set(data, forKey: fallbackKey + "s") }
        save(ps.first)   // older builds read the single pairing
    }

    static func loadAll() -> [Pairing] {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: "pairings", kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        let data = SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : UserDefaults.standard.data(forKey: fallbackKey + "s")
        if let data, let ps = try? JSONDecoder().decode([Pairing].self, from: data), !ps.isEmpty { return ps }
        return load().map { [$0] } ?? []
    }

    static func save(_ p: Pairing?) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: "pairing"]
        SecItemDelete(base as CFDictionary)
        UserDefaults.standard.removeObject(forKey: fallbackKey)
        guard let p, let data = try? JSONEncoder().encode(p) else { return }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        // An unsigned simulator build has no keychain: keep the pairing in the app's own defaults instead.
        if SecItemAdd(add as CFDictionary, nil) != errSecSuccess { UserDefaults.standard.set(data, forKey: fallbackKey) }
    }

    static func load() -> Pairing? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: "pairing", kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else {
            return UserDefaults.standard.data(forKey: fallbackKey).flatMap { try? JSONDecoder().decode(Pairing.self, from: $0) }
        }
        return try? JSONDecoder().decode(Pairing.self, from: data)
    }
}

struct BridgeError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Talks to roof-bridge. Remembers which of the paired host addresses answered last.
final class BridgeClient {
    let pairing: Pairing
    var preferred: String?   // internal: BridgeKeys.swift sets it too
    let session: URLSession
    /// LAB-2776: keys mode's session with the Mac (made on first use, again when the Mac refuses it).
    let link = KeyLink()
    var host: String? { preferred ?? pairing.hosts.first }

    /// LAB-2801: Tailscale addresses (often cellular, sometimes relayed) get 12 s to answer; home addresses keep 6 s so
    /// an unreachable one fails fast in the address race.
    private let slowSession: URLSession
    /// LAB-2807: the relay fallback (keys mode with a relay only) and which way requests go now.
    let relayPipe: RelayPipe?
    let route = RouteState()
    /// The "host" a relayed attempt uses in attempt()/keyed(): never a real address.
    static let relayMarker = "relay"

    init(pairing: Pairing) {
        self.pairing = pairing
        relayPipe = pairing.relayURL.map(RelayPipe.init)
        func make(_ timeout: TimeInterval) -> URLSession {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = timeout
            cfg.waitsForConnectivity = false
            return URLSession(configuration: cfg)
        }
        session = make(6)
        slowSession = make(12)
    }

    /// LAB-2801 for every call (plain, pairing, handshake and sealed): Tailscale addresses get the slower session.
    func urlSession(for host: String) -> URLSession {
        Pairing.kind(host).hasPrefix("Tailscale") ? slowSession : session
    }

    func hostsInOrder() -> [String] {
        guard let p = preferred else { return pairing.hosts }
        return [p] + pairing.hosts.filter { $0 != p }
    }

    /// The address that answered last first; if it does not answer, every other address at once and the first that
    /// answers wins (LAB-2503: on cellular the home addresses only time out, so trying them one by one took 12 s+).
    /// LAB-2807: then the relay (keys mode); while on the relay, the relay first and the addresses re-tried each minute.
    func request<T: Decodable>(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> T {
        try await request(method, path, data: try body.map { try JSONSerialization.data(withJSONObject: $0) })
    }

    /// `contentType` other than JSON: a raw body (image uploads, LAB-2682).
    func request<T: Decodable>(_ method: String, _ path: String, data bodyData: Data?, contentType: String = "application/json") async throws -> T {
        let plan = route.plan(hasRelay: relayPipe != nil && !pairing.isDemo)
        if plan == .relayOnly || plan == .relayAndProbeDirect {
            if plan == .relayAndProbeDirect { probeDirect() }
            do {
                let r: T = try await attempt(Self.relayMarker, method, path, bodyData, contentType)
                route.relayWorked()
                return r
            } catch let e as BridgeError { throw e }   // the Mac answered through the relay
            catch { route.relayFailed() }               // the relay is down: the addresses get their turn
        }
        // LAB-2823: a read (GET) races the relay against the direct addresses, the relay starting 1.5 s later, so with
        // Wi-Fi and Tailscale off the list appears in ~2 s instead of after every address times out (~20 s). Only reads
        // race: a write (typing, an answer) sent both ways could reach the Mac twice; writes follow the route the
        // constant list refresh has already found.
        if plan == .directThenRelay, method == "GET", relayPipe != nil, !pairing.isDemo {
            return try await raceDirectAndRelay(method, path, bodyData, contentType)
        }
        do {
            let r: T = try await direct(method, path, bodyData, contentType)
            route.directWorked()
            return r
        } catch let e as BridgeError where !e.message.hasPrefix("Can't reach") || relayPipe == nil || pairing.isDemo {
            throw e
        } catch let direct {
            do {
                let r: T = try await attempt(Self.relayMarker, method, path, bodyData, contentType)
                route.relayWorked()
                return r
            } catch let e as BridgeError { throw e }
            catch {
                route.relayFailed()
                throw BridgeError(message: "\(direct.localizedDescription) The relay did not answer either (\(error.localizedDescription)).")
            }
        }
    }

    static let relayHeadStart: UInt64 = 1_500_000_000   // LAB-2823: direct gets 1.5 s before the relay joins

    private enum Leg { case direct, relay }

    /// LAB-2823: the direct race and, 1.5 s later, the relay; the first answer wins and sets the route. A Mac that
    /// answered with an error (BridgeError) wins too: it was reached.
    private func raceDirectAndRelay<T: Decodable>(_ method: String, _ path: String, _ bodyData: Data?, _ ct: String) async throws -> T {
        let outcome: (Leg, Result<T, Error>)? = await withTaskGroup(of: (Leg, Result<T, Error>).self) { g in
            g.addTask {
                do { return (.direct, .success(try await self.direct(method, path, bodyData, ct))) } catch { return (.direct, .failure(error)) }
            }
            g.addTask {
                try? await Task.sleep(nanoseconds: Self.relayHeadStart)
                if Task.isCancelled { return (.relay, .failure(CancellationError())) }
                do { return (.relay, .success(try await self.attempt(Self.relayMarker, method, path, bodyData, ct))) } catch { return (.relay, .failure(error)) }
            }
            var failures: [(Leg, Error)] = []
            for await r in g {
                switch r.1 {
                case .success:
                    g.cancelAll(); return r
                case .failure(let e as BridgeError) where !e.message.hasPrefix("Can't reach"):
                    g.cancelAll(); return r          // the Mac answered (with an error) on this leg
                case .failure(let e):
                    failures.append((r.0, e))
                }
            }
            return failures.first(where: { $0.0 == .direct }).map { (.direct, .failure($0.1)) }
        }
        guard let (leg, result) = outcome else { throw BridgeError(message: "Can't reach \(pairing.name)") }
        switch result {
        case .success(let v):
            if leg == .direct { route.directWorked() } else { route.relayWorked() }
            return v
        case .failure(let e as BridgeError) where !e.message.hasPrefix("Can't reach"):
            if leg == .direct { route.directWorked() } else { route.relayWorked() }
            throw e
        case .failure(let e):
            route.relayFailed()
            throw BridgeError(message: "\(e.localizedDescription) The relay did not answer either.")
        }
    }

    /// LAB-2807: while on the relay, one quiet sealed /api/hello over the direct addresses; if one answers, requests go
    /// direct again.
    private func probeDirect() {
        Task.detached { [weak self] in
            guard let self else { return }
            if (try? await self.direct("GET", "/api/hello", nil, "application/json") as Hello) != nil { self.route.directWorked() }
        }
    }

    /// The direct addresses: the one that answered last, then every other one at once.
    private func direct<T: Decodable>(_ method: String, _ path: String, _ bodyData: Data?, _ contentType: String) async throws -> T {
        let ct = contentType
        let order = hostsInOrder()
        var lastError: Error = BridgeError(message: "Can't reach \(pairing.name)")
        if let first = order.first, preferred != nil {
            do { return try await attempt(first, method, path, bodyData, ct) }
            catch let e as BridgeError { throw e }   // the Mac answered: don't try the next address
            catch { lastError = error }
        }
        let rest = preferred != nil ? Array(order.dropFirst()) : order
        if !rest.isEmpty {
            let result: Result<T, Error>? = await withTaskGroup(of: Result<T, Error>.self) { group in
                for host in rest { group.addTask { do { return .success(try await self.attempt(host, method, path, bodyData, ct)) } catch { return .failure(error) } } }
                var answered: Result<T, Error>?
                for await r in group {
                    switch r {
                    case .success: group.cancelAll(); return r
                    case .failure(let e as BridgeError): answered = .failure(e)
                    case .failure(let e): lastError = e
                    }
                }
                return answered
            }
            if let result { return try result.get() }
        }
        throw BridgeError(message: "Can't reach \(pairing.name). At home: is the Mac awake? Away: is Tailscale on, on this iPhone and the Mac? (\(lastError.localizedDescription))")
    }

    private func attempt<T: Decodable>(_ host: String, _ method: String, _ path: String, _ body: Data?, _ contentType: String) async throws -> T {
        if host == DemoMac.host {   // LAB-2745: the built-in demo Mac answers from memory
            return try JSONDecoder().decode(T.self, from: DemoMac.respond(method, path, body))
        }
        if let mk = pairing.macKeyData {   // LAB-2776: one sealed POST /api/s carries the real request
            return try await keyed(host, mk, method, path, body, contentType)
        }
        if host == Self.relayMarker { throw URLError(.cannotConnectToHost) }   // the token never goes through the relay
        guard let url = URL(string: "http://\(host)\(path)") else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer \(pairing.token)", forHTTPHeaderField: "Authorization")
        if let body {
            req.setValue(contentType, forHTTPHeaderField: "Content-Type")
            req.httpBody = body
            if body.count > 1_000_000 { req.timeoutInterval = 60 }   // an image over cellular
        }
        let (data, resp) = try await urlSession(for: host).data(for: req)
        preferred = host
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw BridgeError(message: msg ?? "The Mac answered \(code)")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    /// The address in use now ("Home network", "Tailscale", "Relay"), for Settings.
    var connectedVia: String? {
        if route.onRelay { return "Relay (\(pairing.relay ?? "relay")), sealed end to end" }
        return preferred.map(Pairing.kind)
    }
    var onRelay: Bool { route.onRelay }

    struct Older: Codable { let sessions: Int; let terminals: Int }
    struct MacWindow: Codable, Equatable, Identifiable {
        let id: String
        let name: String
        let older: Int
    }
    struct SessionList: Codable {
        let sessions: [RemoteSession]
        let older: Older?
        let windows: [MacWindow]?
    }
    private struct ProjectList: Codable { let projects: [Project] }
    private struct SeatList: Codable { let seats: [Seat] }
    private struct OK: Codable { let ok: Bool? }

    func hello() async throws -> Hello { try await request("GET", "/api/hello") }
    /// The Mac's rows; day-old exited ones only when `older` (bridge 0.4.0 counts them otherwise, to keep the poll
    /// small on cellular).
    func sessions(older: Bool = false) async throws -> SessionList {
        let l: SessionList = try await request("GET", older ? "/api/sessions?older=1" : "/api/sessions")
        return l
    }
    func projects() async throws -> [Project] { try await (request("GET", "/api/projects") as ProjectList).projects }
    func seats() async throws -> [Seat] { try await (request("GET", "/api/seats") as SeatList).seats }
    func screen(_ id: String, lines: Int = 400) async throws -> Screen { try await request("GET", "/api/sessions/\(id)/screen?lines=\(lines)") }

    /// `answer`: a reply to the session's question (the Mac's audit log says "answer", not "input": LAB-2778).
    func send(_ id: String, text: String = "", key: String? = nil, submit: Bool = false, answer: Bool = false) async throws {
        var body: [String: Any] = ["text": text, "submit": submit]
        if let key { body["key"] = key }
        if answer { body["answer"] = true }
        let _: OK = try await request("POST", "/api/sessions/\(id)/input", body: body)
    }

    /// The live terminal stream (LAB-2405): a WebSocket per address, the one that answered last first (LAB-2503).
    func terminalRequests(_ id: String, cols: Int, rows: Int) -> [URLRequest] {
        hostsInOrder().compactMap { host in
            // LAB-2841: follow=1, the size follows whoever types (helper 0.10.1+; an older helper ignores it)
            guard let url = URL(string: "ws://\(host)/api/sessions/\(id)/terminal?cols=\(cols)&rows=\(rows)&follow=1") else { return nil }
            var req = URLRequest(url: url)
            req.setValue("Bearer \(pairing.token)", forHTTPHeaderField: "Authorization")
            req.timeoutInterval = 8
            return req
        }
    }

    func interrupt(_ id: String) async throws { let _: OK = try await request("POST", "/api/sessions/\(id)/interrupt", body: [:]) }
    func close(_ id: String) async throws { let _: OK = try await request("POST", "/api/sessions/\(id)/close", body: [:]) }

    /// `seat` is a Mac seat id (bridge 0.4.0+); `agent` is what a 0.3 bridge understands (claude, codex, shell).
    func start(seat: String?, agent: String, cwd: String, prompt: String, label: String) async throws -> RemoteSession {
        var body: [String: Any] = ["agent": agent, "cwd": cwd, "prompt": prompt, "label": label]
        if let seat { body["seat"] = seat }
        return try await request("POST", "/api/sessions", body: body)
    }
}


/// ONR-73 · a reviewer row's state, as the Mac's ReviewHold.state says it (working · pass · findings · notAnswered · idle).
struct ReviewBadge: Codable, Hashable {
    let state: String
    var seconds: Int?
    var count: Int?
    var text: String {
        switch state {
        case "working": let s = seconds ?? 0; return "reviewing " + (s < 60 ? "\(s)s" : "\(s / 60)m")
        case "pass": return "PASS ✓"
        case "findings": return "FINDINGS · \(count ?? 1)"
        case "notAnswered": return "no verdict"
        default: return "idle"
        }
    }
}

/// ONR-73 · a session's adversarial review loop (phase: inactive · awaitingDeliverable · reviewing · fixing · needsDecision …).
struct ReviewLoopInfo: Codable, Hashable {
    let phase: String
    let round: Int
    let maxRounds: Int
}
