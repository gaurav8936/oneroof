import Foundation

// ONR-82 (owner 2026-12-16) · "When a key is missing, or a subscription isn't there, make it clear that it's missing and
// let the user provide it right there." Three pure pieces the New Session sheet and the launch path share:
//   SignInCheck     is a subscription seat signed in? (each CLI's own sign-in file, read, never run)
//   HostedAccess    can a hosted route start, and if not, is it a missing key (fixable in place) or something else?
//   HostedKeyStore  a key pasted in One Roof: one private file per provider, owner-only, in One Roof's private folder

public enum SignInState: Equatable, Sendable { case signedIn, signedOut, unknown }

public enum SignInCheck {
    /// The seat's sign-in, from the file each CLI writes when it signs in (checked 2026-12-16 on the owner's Mac):
    ///   Claude  `.claude.json` (home for the first account, else in its CLAUDE_CONFIG_DIR) holds `oauthAccount`
    ///   Codex   `auth.json` in its CODEX_HOME
    ///   Gemini  `.gemini/oauth_creds.json` or `.gemini/google_accounts.json` in its home
    ///   Kimi    a file in `credentials/` in its KIMI_CODE_HOME
    /// Antigravity, OpenCode, Goose and terminals: unknown (no file to read), so nothing is claimed.
    public static func state(_ agent: AgentKind, _ number: Int, home: String = NSHomeDirectory(),
                             fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
                             read: (String) -> Data? = { FileManager.default.contents(atPath: $0) },
                             list: (String) -> [String]? = { try? FileManager.default.contentsOfDirectory(atPath: $0) }) -> SignInState {
        let folder = AgentAccounts.folder(agent, number, home: home)
        switch agent {
        case .claude:
            let file = number <= 1 ? home + "/.claude.json" : folder + "/.claude.json"
            guard fileExists(file) else { return .signedOut }
            guard let d = read(file), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return .unknown }
            if let a = j["oauthAccount"] as? [String: Any], !a.isEmpty { return .signedIn }
            return .signedOut
        case .codex:
            // Review R1 #7: signed in = tokens or an API key in auth.json, not just the file.
            let file = folder + "/auth.json"
            guard fileExists(file) else { return .signedOut }
            guard let j = json(read(file)) else { return .unknown }
            // Review R2 #5: a real token or API key, not just a non-empty object.
            let t = j["tokens"] as? [String: Any] ?? [:]
            let token = ["access_token", "refresh_token", "id_token"].contains { text(t[$0]) }
            return token || text(j["OPENAI_API_KEY"]) ? .signedIn : .signedOut
        case .gemini:
            // Gemini may run on an API key with no sign-in file, so a missing one proves nothing: never "signed out".
            let g = folder + "/.gemini"
            if let j = json(read(g + "/google_accounts.json")), filled(j["active"]) { return .signedIn }
            if let j = json(read(g + "/oauth_creds.json")), !j.isEmpty { return .signedIn }
            return .unknown
        case .kimi:
            // A credentials file with a token (Kimi keeps one per environment; an empty one is not a sign-in).
            // Review R3 #2: anything unreadable means "can't tell", never "signed out".
            guard fileExists(folder) else { return .signedOut }
            guard let files = list(folder + "/credentials") else { return .unknown }
            var unreadable = false
            for f in files where f.hasSuffix(".json") {
                guard let j = json(read(folder + "/credentials/" + f)) else { unreadable = true; continue }
                if text(j["access_token"]) || text(j["refresh_token"]) { return .signedIn }
            }
            return unreadable ? .unknown : .signedOut
        default:
            return .unknown
        }
    }

    /// Review R3 #1: a credential is a string with something in it (not blank, not a list or object).
    private static func text(_ v: Any?) -> Bool {
        (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    private static func json(_ d: Data?) -> [String: Any]? {
        d.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    /// A value that holds something: a non-empty string, object or list.
    private static func filled(_ v: Any?) -> Bool {
        switch v {
        case let s as String: return !s.trimmingCharacters(in: .whitespaces).isEmpty
        case let d as [String: Any]: return !d.isEmpty
        case let a as [Any]: return !a.isEmpty
        default: return false
        }
    }
}

/// Why a hosted route can or can't start. A missing key is told apart from everything else because it can be fixed in
/// place (paste the key); the rest keeps its own words.
public enum HostedAccess: Equatable, Sendable {
    case ready
    /// No saved connection for the provider at all.
    case noConnection(HostedProvider)
    /// A connection exists but its key file is missing or empty.
    case keyMissing(HostedProvider, keyFile: String)
    case blocked(String)

    public var keyIsMissing: Bool {
        switch self { case .noConnection, .keyMissing: return true; default: return false }
    }

    public var message: String? {
        switch self {
        case .ready: return nil
        case .noConnection(let p): return "\(p.displayName) key missing. Add it here to use this route."
        case .keyMissing(let p, let f): return "\(p.displayName) key missing: \(AgentAccounts.short(f)) is not there or is empty. Add the key here."
        case .blocked(let why): return why
        }
    }
}

public extension HostedModel {
    /// ONR-82 review R1 #4 · a route is its provider and model (Together and OpenRouter share `openai/gpt-oss-120b`).
    var routeKey: String { provider.rawValue + "|" + id }
}

public extension HostedRoutePicker {
    /// A key file that exists and is not empty (`~/` expanded).
    static func keyReadable(_ path: String) -> Bool {
        // Review R1 #2: a readable regular file (after links) holding a non-blank key; not a folder, a dangling link,
        // an unreadable or whitespace-only file.
        let p = (Workspace.expand(path) as NSString).resolvingSymlinksInPath
        let fm = FileManager.default
        // Review R2 #2: a regular file only (a FIFO would block, /dev/zero is not a key).
        guard (try? fm.attributesOfItem(atPath: p))?[.type] as? FileAttributeType == .typeRegular,
              fm.isReadableFile(atPath: p), let h = FileHandle(forReadingAtPath: p) else { return false }
        defer { try? h.close() }
        let head = String(decoding: h.readData(ofLength: 4096), as: UTF8.self)
        return !head.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Review R1 #3 · the exact connection a session will use, for `route`.
    static func access(_ route: HostedModel, connection c: HostedConnection?, now: Date = Date(),
                       keyReadable: (String) -> Bool = HostedRoutePicker.keyReadable) -> HostedAccess {
        guard let c, c.provider == route.provider else { return .noConnection(route.provider) }
        guard keyReadable(c.keyFile) else { return .keyMissing(route.provider, keyFile: c.keyFile) }
        if let error = (c.choosing(model: route.id) ?? c).configurationErrors(now: now).first { return .blocked(error) }
        return .ready
    }

    /// Review R1 #3/#5 · the connection a route should use: one that can start (key there, config fine), else one with
    /// its key, else any for the provider (so the sheet can say why).
    static func usableConnection(for route: HostedModel, in connections: [HostedConnection], now: Date = Date(),
                                 keyReadable: (String) -> Bool = HostedRoutePicker.keyReadable) -> HostedConnection? {
        let mine = connections.filter { $0.provider == route.provider }
        return mine.first { access(route, connection: $0, now: now, keyReadable: keyReadable) == .ready }
            ?? mine.first { keyReadable($0.keyFile) } ?? mine.first
    }

    /// Review R1 #5 · the family's default route: the cheapest that can really start, else the old order.
    static func bestUsable(_ routes: [HostedModel], in connections: [HostedConnection], now: Date = Date(),
                           keyReadable: (String) -> Bool = HostedRoutePicker.keyReadable) -> HostedModel? {
        routes.sorted(by: HostedProvider.preferred)   // Fireworks first (owner 2026-12-17), then OpenRouter, then Together
            .first { access($0, in: connections, now: now, keyReadable: keyReadable) == .ready }
            ?? best(routes, in: connections, now: now)
    }

    /// ONR-82 · whether `route` can start now, and if not why, telling a missing key apart.
    static func access(_ route: HostedModel, in connections: [HostedConnection], now: Date = Date(),
                       keyReadable: (String) -> Bool = HostedRoutePicker.keyReadable) -> HostedAccess {
        let mine = connections.filter { $0.provider == route.provider }
        guard !mine.isEmpty else { return .noConnection(route.provider) }
        return access(route, connection: usableConnection(for: route, in: mine, now: now, keyReadable: keyReadable),
                      now: now, keyReadable: keyReadable)
    }
}

public enum HostedKeyStore {
    public enum SaveError: Error, Equatable, CustomStringConvertible {
        case empty, notAKey
        public var description: String {
            switch self {
            case .empty: return "Paste the key first."
            case .notAKey: return "That doesn't look like an API key (one line, no spaces)."
            }
        }
    }

    /// Review R1 #1 · where pasted keys live: a fixed One Roof folder (never the configurable runtime storage, which could
    /// sit inside the kit or shared docs an agent may read). Hosted launches always add it to protected_read.
    public static var folder: String {
        ProcessInfo.processInfo.environment["ONEROOF_HOSTED_KEYS_DIR"]
            ?? NSHomeDirectory() + "/Library/Application Support/One Roof/HostedKeys"
    }

    /// One owner-only file per provider in `storage` (default: `folder`).
    public static func keyPath(_ p: HostedProvider, storage: String = HostedKeyStore.folder) -> String {
        (Workspace.expand(storage) as NSString).appendingPathComponent("\(p.rawValue).key")
    }

    /// The pasted text as a key: trimmed; one token, no inner whitespace.
    public static func clean(_ pasted: String) throws -> String {
        let k = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { throw SaveError.empty }
        guard !k.contains(where: { $0.isWhitespace }), k.count >= 8 else { throw SaveError.notAKey }
        return k
    }

    /// Writes the key (folder 0700, file 0600, atomically) and returns its path. The value is never logged or kept.
    @discardableResult
    public static func save(_ pasted: String, provider: HostedProvider, storage: String = HostedKeyStore.folder) throws -> String {
        let key = try clean(pasted)
        let path = keyPath(provider, storage: storage)
        let dir = (path as NSString).deletingLastPathComponent
        let fm = FileManager.default
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir)
        let tmp = dir + "/.\(provider.rawValue).\(UUID().uuidString).tmp"
        guard fm.createFile(atPath: tmp, contents: Data((key + "\n").utf8), attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        if fm.fileExists(atPath: path) { _ = try fm.replaceItemAt(URL(fileURLWithPath: path), withItemAt: URL(fileURLWithPath: tmp)) }
        else { try fm.moveItem(atPath: tmp, toPath: path) }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        return path
    }

    /// The connections after a key for `provider` was saved at `keyFile`: the connection `preferred` (or the provider's
    /// first) now uses it; with none, a new one on the provider's cheapest verified model, as Evals adoption makes.
    public static func connections(_ saved: [HostedConnection], provider: HostedProvider, keyFile: String,
                                   preferred: String? = nil) -> (all: [HostedConnection], id: String) {
        var out = saved
        if let i = out.firstIndex(where: { $0.id == preferred && $0.provider == provider }) ?? out.firstIndex(where: { $0.provider == provider }) {
            out[i].keyFile = keyFile
            return (out, out[i].id)
        }
        guard let m = provider.verifiedModels.sorted(by: { $0.inputPerMillion < $1.inputPerMillion }).first else { return (out, "") }
        var c = HostedConnection(id: HostedKeyAdoption.stableId(provider), name: "\(provider.displayName) · key added in One Roof",
                                 provider: provider, model: m.id, keyFile: keyFile)
        c.inputPerMillion = m.inputPerMillion; c.outputPerMillion = m.outputPerMillion; c.priceSource = m.priceSource
        c.ownerEdited = false   // follows the verified catalogue, like an adopted connection
        out.append(c)
        return (out, c.id)
    }
}
