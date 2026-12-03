import Foundation
import Security

// LAB-2356 · the phone side of bridge/roof_bridge.py: the sessions on the owner's Mac, over plain HTTP on home Wi-Fi
// (or Tailscale), with the pairing token as a bearer token. No server in between.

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

    var needsYou: Bool { status == "blocked" || !question.isEmpty }
    var agentName: String {
        switch agent {
        case "claude": return "Claude"
        case "codex": return "Codex"
        case "kimi": return "Kimi"
        case "agy": return "Antigravity"
        case "gemini": return "Gemini"
        case nil: return "Terminal"
        case let a?: return a.capitalized
        }
    }
    var activeDate: Date? { active.map { Date(timeIntervalSince1970: $0) } }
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
}

/// Where the Mac is and the token that lets this phone in.
struct Pairing: Codable, Equatable {
    var hosts: [String]          // "MacBook-Pro.local:3972", "192.168.1.133:3972" — tried in order
    var token: String
    var name: String

    /// `oneroof://pair?hosts=a:3972,b:3972&token=…&name=…` (the QR from bridge/pair.sh).
    init?(url: URL) {
        guard url.scheme == "oneroof", url.host == "pair",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        func q(_ k: String) -> String? { items.first { $0.name == k }?.value }
        guard let token = q("token"), !token.isEmpty, let hosts = q("hosts") ?? q("host") else { return nil }
        self.hosts = hosts.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        self.token = token
        self.name = q("name") ?? "Mac"
        if self.hosts.isEmpty { return nil }
    }

    init(hosts: [String], token: String, name: String) {
        self.hosts = hosts; self.token = token; self.name = name
    }
}

enum Keychain {
    static let service = "io.github.gaurav8936.oneroof.ios"
    static let fallbackKey = "pairing.fallback"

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
    private var preferred: String?
    private let session: URLSession

    init(pairing: Pairing) {
        self.pairing = pairing
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6
        cfg.waitsForConnectivity = false
        session = URLSession(configuration: cfg)
    }

    private func hostsInOrder() -> [String] {
        guard let p = preferred else { return pairing.hosts }
        return [p] + pairing.hosts.filter { $0 != p }
    }

    private func request<T: Decodable>(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> T {
        var lastError: Error = BridgeError(message: "Can't reach \(pairing.name)")
        for host in hostsInOrder() {
            guard let url = URL(string: "http://\(host)\(path)") else { continue }
            var req = URLRequest(url: url)
            req.httpMethod = method
            req.setValue("Bearer \(pairing.token)", forHTTPHeaderField: "Authorization")
            if let body {
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = try JSONSerialization.data(withJSONObject: body)
            }
            do {
                let (data, resp) = try await session.data(for: req)
                preferred = host
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(code) else {
                    let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
                    throw BridgeError(message: msg ?? "The Mac answered \(code)")
                }
                return try JSONDecoder().decode(T.self, from: data)
            } catch let e as BridgeError {
                throw e   // the Mac answered: don't try the next address
            } catch {
                lastError = error
                continue
            }
        }
        throw BridgeError(message: "Can't reach \(pairing.name). Is the Mac awake and on the same Wi-Fi? (\(lastError.localizedDescription))")
    }

    private struct SessionList: Codable { let sessions: [RemoteSession] }
    private struct ProjectList: Codable { let projects: [Project] }
    private struct OK: Codable { let ok: Bool? }

    func hello() async throws -> Hello { try await request("GET", "/api/hello") }
    func sessions() async throws -> [RemoteSession] { try await (request("GET", "/api/sessions") as SessionList).sessions }
    func projects() async throws -> [Project] { try await (request("GET", "/api/projects") as ProjectList).projects }
    func screen(_ id: String, lines: Int = 400) async throws -> Screen { try await request("GET", "/api/sessions/\(id)/screen?lines=\(lines)") }

    func send(_ id: String, text: String = "", key: String? = nil, submit: Bool = false) async throws {
        var body: [String: Any] = ["text": text, "submit": submit]
        if let key { body["key"] = key }
        let _: OK = try await request("POST", "/api/sessions/\(id)/input", body: body)
    }

    /// The live terminal stream (LAB-2405): a WebSocket on the address that answered last.
    func terminalRequest(_ id: String, cols: Int, rows: Int) -> URLRequest? {
        guard let host = hostsInOrder().first,
              let url = URL(string: "ws://\(host)/api/sessions/\(id)/terminal?cols=\(cols)&rows=\(rows)") else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(pairing.token)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 10
        return req
    }

    func interrupt(_ id: String) async throws { let _: OK = try await request("POST", "/api/sessions/\(id)/interrupt", body: [:]) }
    func close(_ id: String) async throws { let _: OK = try await request("POST", "/api/sessions/\(id)/close", body: [:]) }

    func start(agent: String, cwd: String, prompt: String, label: String) async throws -> RemoteSession {
        try await request("POST", "/api/sessions", body: ["agent": agent, "cwd": cwd, "prompt": prompt, "label": label])
    }
}
