import Foundation

// 2.2.0 · LAB-2987 / LAB-2989 / LAB-2990 · connectors split by what they are (decision
// docs/decisions/20261210_12_connectors-settings-tools-ship.md):
//
//   Settings › Connectors   the CONNECTION: who we are connected to, the account, scopes, a secret by reference, health,
//                           and where it may be used. Per Mac: `connections.yaml` in One Roof's data folder.
//   Tools                   the ACTIONS: each connector action is a tool (kind connector-action) with a contract.
//   Ship › Connectors       the DEPLOY MAPPING (`ship/connectors.yaml`), which names a Settings connection.
//
// `connections.yaml` (JSON syntax, schema `oneroof:connections@1`):
//   {"format": "oneroof:connections@1", "connections": [
//     {"id": "github", "service": "github", "kind": "api", "account": "…", "scopes": ["repo"],
//      "secret": "gh-cli:", "allowed": ["*"], "health": {"status": "ok", "detail": "…", "checked": "…"}}]}
//
// A secret is ALWAYS a reference, never a value:
//   keychain:<item>     One Roof's own Keychain item (service "One Roof connectors"); the person pastes the value in the
//                       pane, which writes it straight to the Keychain
//   gh-cli:             the GitHub CLI's own sign-in (`gh auth token` at call time; One Roof keeps no copy)
//   oneroof-linear:     Settings › Linear's key (one key for both, no duplicate)
//   vault:<path>        an outside vault (not read on this Mac: "not connected")
//   none                no secret (SQLite file, a public HTTP address, a local MCP server)
// MCP servers count as connectors (kind mcp-stdio / mcp-http). The hosted model connections (Settings › Hosted) and the
// agents' accounts (Settings › Seats & accounts) stay where they are and are listed here, folded in, never copied.

public enum ConnectorService: String, CaseIterable, Codable, Sendable {
    case gmail, googleCalendar = "google-calendar", googleDrive = "google-drive", slack, linear, github, postgres, sqlite, http, mcp

    public var title: String {
        switch self {
        case .gmail: return "Gmail"; case .googleCalendar: return "Google Calendar"; case .googleDrive: return "Google Drive"
        case .slack: return "Slack"; case .linear: return "Linear"; case .github: return "GitHub"; case .postgres: return "Postgres"
        case .sqlite: return "SQLite"; case .http: return "HTTP / REST"; case .mcp: return "MCP server"
        }
    }
    public var kind: String {
        switch self {
        case .gmail, .googleCalendar, .googleDrive: return "oauth-app"
        case .slack, .linear, .github: return "api"
        case .postgres, .sqlite: return "database"
        case .http: return "http"
        case .mcp: return "mcp-stdio"
        }
    }
    /// The scopes a new connection asks for (read first; a write scope only where an action writes).
    public var defaultScopes: [String] {
        switch self {
        case .gmail: return ["gmail.readonly"]
        case .googleCalendar: return ["calendar.readonly"]
        case .googleDrive: return ["drive.readonly"]
        case .slack: return ["channels:read", "chat:write"]
        case .linear: return ["read", "write"]
        case .github: return ["repo", "read:org"]
        case .postgres, .sqlite: return ["read"]
        case .http: return ["GET"]
        case .mcp: return ["tools/list"]
        }
    }
    /// The secret reference a new connection starts with.
    public var defaultSecret: String {
        switch self {
        case .github: return "gh-cli:"
        case .linear: return "oneroof-linear:"
        case .sqlite, .http, .mcp: return "none"
        case .postgres: return "keychain:postgres"
        case .slack: return "keychain:slack-bot-token"
        case .gmail, .googleCalendar, .googleDrive: return "keychain:google-oauth"
        }
    }
    /// How it is authorised, in one line (the pane's Authorise help).
    public var authorise: String {
        switch self {
        case .gmail, .googleCalendar, .googleDrive:
            return "Google needs an OAuth client of your own (Google Cloud › Credentials) and a consent screen; One Roof ships no client id. Until one is added this stays not connected."
        case .slack: return "Make a Slack app, install it to your workspace and paste its bot token (xoxb-…): it goes straight to the Keychain."
        case .linear: return "Uses the key in Settings › Linear (one key, no copy). Connect Linear there."
        case .github: return "Uses the GitHub CLI's sign-in (gh auth login). One Roof asks gh for the token at call time and keeps no copy."
        case .postgres: return "A connection string's password goes to the Keychain; the host, database and user are in the endpoint."
        case .sqlite: return "A database file on this Mac, opened read-only. No secret."
        case .http: return "A base address (https://…, or localhost). A token, if any, goes to the Keychain."
        case .mcp: return "A local MCP server started with its command (stdio), or an address (HTTP). Discovery is read-only: initialize and tools/list."
        }
    }
    /// The starter set (LAB-2990), in the pane's order.
    public static let starterSet: [ConnectorService] = [.gmail, .googleCalendar, .googleDrive, .slack, .linear, .github, .postgres, .sqlite, .http]
}

public struct ConnectionHealth: Equatable, Sendable, Codable {
    public enum Status: String, Codable, Sendable { case ok, failing, notConnected = "not-connected", unknown }
    public var status: Status
    public var detail: String
    public var checked: String?
    public var account: String?
    public var scopes: [String]?
    public var ms: Double?
    public init(status: Status, detail: String, checked: String? = nil, account: String? = nil, scopes: [String]? = nil, ms: Double? = nil) {
        self.status = status; self.detail = detail; self.checked = checked; self.account = account; self.scopes = scopes; self.ms = ms
    }
    public static let untested = ConnectionHealth(status: .unknown, detail: "not tested yet")
    public var word: String {
        switch status { case .ok: return "connected"; case .failing: return "failing"; case .notConnected: return "not connected"; case .unknown: return "not tested" }
    }
}

public struct Connection: Equatable, Sendable, Identifiable {
    public enum Source: String, Sendable { case registry, hostedModels = "Settings › Hosted", agentAccounts = "Settings › Seats & accounts", settingsLinear = "Settings › Linear" }
    public var id: String
    public var service: ConnectorService
    public var kind: String
    public var title: String
    public var account: String?
    public var scopes: [String]
    public var secret: String
    public var endpoint: String?
    public var command: [String]
    /// Workspaces or projects (folder names) that may use it; "*" = everywhere.
    public var allowed: [String]
    public var health: ConnectionHealth
    public var source: Source

    public init(id: String, service: ConnectorService, kind: String? = nil, title: String? = nil, account: String? = nil, scopes: [String]? = nil,
                secret: String? = nil, endpoint: String? = nil, command: [String] = [], allowed: [String] = ["*"],
                health: ConnectionHealth = .untested, source: Source = .registry) {
        self.id = id; self.service = service; self.kind = kind ?? service.kind; self.title = title ?? service.title; self.account = account
        self.scopes = scopes ?? service.defaultScopes; self.secret = secret ?? service.defaultSecret; self.endpoint = endpoint; self.command = command
        self.allowed = allowed; self.health = health; self.source = source
    }

    public func mayBeUsed(in project: String) -> Bool {
        allowed.contains("*") || allowed.contains((project as NSString).lastPathComponent) || allowed.contains(project)
    }

    public var json: JSONValue {
        var o: [String: JSONValue] = ["id": .string(id), "service": .string(service.rawValue), "kind": .string(kind), "title": .string(title),
                                      "scopes": .array(scopes.map { .string($0) }), "secret": .string(secret), "allowed": .array(allowed.map { .string($0) })]
        if let account { o["account"] = .string(account) }
        if let endpoint { o["endpoint"] = .string(endpoint) }
        if !command.isEmpty { o["command"] = .array(command.map { .string($0) }) }
        var h: [String: JSONValue] = ["status": .string(health.status.rawValue), "detail": .string(health.detail)]
        if let c = health.checked { h["checked"] = .string(c) }
        if let a = health.account { h["account"] = .string(a) }
        if let s = health.scopes { h["scopes"] = .array(s.map { .string($0) }) }
        o["health"] = .object(h)
        return .object(o)
    }

    public static func parse(_ v: JSONValue) -> Connection? {
        guard let id = v["id"]?.string, let s = v["service"]?.string, let service = ConnectorService(rawValue: s) else { return nil }
        let h = v["health"]
        let health = ConnectionHealth(status: ConnectionHealth.Status(rawValue: h?["status"]?.string ?? "") ?? .unknown,
                                      detail: h?["detail"]?.string ?? "not tested yet", checked: h?["checked"]?.string,
                                      account: h?["account"]?.string, scopes: h?["scopes"].map { $0.array.compactMap(\.string) })
        return Connection(id: id, service: service, kind: v["kind"]?.string, title: v["title"]?.string, account: v["account"]?.string,
                          scopes: v["scopes"].map { $0.array.compactMap(\.string) }, secret: v["secret"]?.string, endpoint: v["endpoint"]?.string,
                          command: v["command"]?.array.compactMap(\.string) ?? [], allowed: v["allowed"].map { $0.array.compactMap(\.string) } ?? ["*"],
                          health: health)
    }
}

public enum ConnectionSecret {
    public static let prefixes = ["keychain:", "gh-cli:", "oneroof-linear:", "vault:", "cluster-secret:"]
    /// nil when `ref` is a valid reference; otherwise why not. A value that looks like a key is refused (C14's rule).
    public static func problem(_ ref: String) -> String? {
        if ref == "none" { return nil }
        if SecretPlacement.isValue(ref) { return "that is a key or token value, not a reference: keep the value in the Keychain and give keychain:<name>" }
        guard prefixes.contains(where: ref.hasPrefix) else { return "a secret is a reference: keychain:…, gh-cli:, oneroof-linear:, vault:… or none" }
        if ref.hasPrefix("keychain:") && ref.count <= 9 { return "keychain: needs the item's name" }
        return nil
    }
}

/// The per-Mac registry: `connections.yaml` in One Roof's data folder (`ONEROOF_CONNECTIONS` overrides the path).
public struct ConnectionRegistry: Equatable, Sendable {
    public var file: String
    public var connections: [Connection]

    public static var defaultFile: String {
        if let e = ProcessInfo.processInfo.environment["ONEROOF_CONNECTIONS"], !e.isEmpty { return e }
        return Workspace.appSupport + "/connections.yaml"
    }

    public init(file: String = ConnectionRegistry.defaultFile, connections: [Connection] = []) { self.file = file; self.connections = connections }

    /// Read the file; a Mac with no file yet starts with the local starter set (GitHub through gh, the example SQLite
    /// database, a localhost HTTP check and the example MCP server when the checkout or app holds them). Nothing is
    /// written until something changes.
    public static func load(file: String = ConnectionRegistry.defaultFile, examples: String? = ConnectionRegistry.examplesFolder) -> ConnectionRegistry {
        if let d = FileManager.default.contents(atPath: file), let v = try? JSONValue(data: d) {
            return ConnectionRegistry(file: file, connections: v["connections"]?.array.compactMap(Connection.parse) ?? [])
        }
        return ConnectionRegistry(file: file, connections: starter(examples: examples))
    }

    /// The local starter set a new Mac sees (each one honest: tested when it can be, otherwise not connected).
    public static func starter(examples: String?) -> [Connection] {
        var out: [Connection] = []
        for s in ConnectorService.starterSet {
            switch s {
            case .sqlite:
                let db = examples.map { ($0 as NSString).appendingPathComponent("connectors/desks.sqlite") }
                out.append(Connection(id: "sqlite-example", service: .sqlite, title: "SQLite · example desks", endpoint: db, allowed: ["*"]))
            case .http:
                out.append(Connection(id: "http-example", service: .http, title: "HTTP · GitHub's public API", endpoint: "https://api.github.com", allowed: ["*"]))
            default:
                out.append(Connection(id: s.rawValue, service: s))
            }
        }
        if let ex = examples {
            let server = (ex as NSString).appendingPathComponent("mcp-servers/desk-notes/server.py")
            if FileManager.default.fileExists(atPath: server) {
                out.append(Connection(id: "mcp-desk-notes", service: .mcp, kind: "mcp-stdio", title: "MCP · desk notes (example)",
                                      secret: "none", command: ["python3", server]))
            }
        }
        return out
    }

    /// `examples/` in the checkout (debug builds and tests) or the app's Resources.
    public static var examplesFolder: String? { AppResources.path(bundled: "examples", checkout: "examples") }

    public var json: JSONValue {
        .object(["format": .string("oneroof:connections@1"), "connections": .array(connections.filter { $0.source == .registry }.map(\.json))])
    }

    public func save() throws {
        try FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        for c in connections where c.source == .registry {
            if let p = ConnectionSecret.problem(c.secret) { throw ToolContractParser.Failure(message: "\(c.id): \(p)") }
        }
        try Data((json.pretty + "\n").utf8).write(to: URL(fileURLWithPath: file), options: .atomic)
    }

    public func connection(_ id: String) -> Connection? { connections.first { $0.id == id } }

    public mutating func upsert(_ c: Connection) {
        if let i = connections.firstIndex(where: { $0.id == c.id }) { connections[i] = c } else { connections.append(c) }
    }
    public mutating func remove(_ id: String) { connections.removeAll { $0.id == id && $0.source == .registry } }

    /// The registry's own rules (`oneroof-check` and the pane show the same list).
    public static func validate(_ v: JSONValue) -> [String] {
        var out = (ToolSchemas.connections?.validate(v) ?? []).map(\.description)
        var seen = Set<String>()
        for c in v["connections"]?.array ?? [] {
            let id = c["id"]?.string ?? "(no id)"
            if !seen.insert(id).inserted { out.append("\(id): two connections share this id") }
            if let s = c["secret"]?.string, let p = ConnectionSecret.problem(s) { out.append("\(id): \(p)") }
            if c["service"]?.string == "mcp" && (c["command"]?.array.isEmpty ?? true) && c["endpoint"]?.string == nil {
                out.append("\(id): an MCP server needs its command (stdio) or its endpoint (HTTP)")
            }
        }
        return out
    }

    /// Folded in, read-only: the hosted model connections and the agents' accounts, from where they already live.
    public func withFolded(hosted: [HostedConnection], accounts: [AgentAccount]) -> ConnectionRegistry {
        var r = self
        for h in hosted {
            r.connections.append(Connection(id: "hosted-\(h.id.prefix(8).lowercased())", service: .http, kind: "api", title: "\(h.name) · \(h.provider.displayName)",
                                            account: h.model, scopes: ["inference"], secret: "file:" + h.keyFile, endpoint: h.provider.baseURL,
                                            health: ConnectionHealth(status: .unknown, detail: "managed in Settings › Hosted"), source: .hostedModels))
        }
        for a in accounts {
            r.connections.append(Connection(id: "agent-\(a.id.lowercased())", service: .http, kind: "api", title: "\(a.label) · agent account",
                                            account: a.id, scopes: ["agent sign-in"], secret: "none", endpoint: nil,
                                            health: ConnectionHealth(status: .unknown, detail: "managed in Settings › Seats & accounts"), source: .agentAccounts))
        }
        return r
    }
}

// MARK: - Ship › Connectors names a Settings connection (LAB-2992)

public struct ShipConnectorLink: Equatable, Sendable, Identifiable {
    public var id: String
    public var system: String
    public var connection: String?
    public var resolved: Bool
    public var problem: String?
}

public enum ShipConnectorLinks {
    /// Each `ship/connectors.yaml` connector and the Settings connection it names (`connection:`), or the one its kind
    /// implies (`linear` → the Linear connection). A connector that also holds its own `key` while naming a connection is
    /// a duplicate credential.
    public static func resolve(project: String, registry: ConnectionRegistry) -> [ShipConnectorLink] {
        let v = ["ship/connectors.yaml", "ship/connectors.yml", "ship/connectors.json"].lazy.compactMap { SystemProjectChecks.read(project, $0) }.first
        var named: [String: String] = [:], keyed: [String: String] = [:]
        for c in v?["connectors"]?.array ?? [] {
            guard let id = c["id"]?.string else { continue }
            if let n = c["connection"]?.string { named[id] = n }
            if let k = c["key"]?.string, !k.isEmpty { keyed[id] = k }
        }
        // Every connector the Ship design knows: the file's and the ones its write blocks imply.
        return ConnectorDesign.load(project: project).connectors.map { c in
            let conn = named[c.id] ?? implied(kind: c.kind, registry: registry)
            let hit = conn.flatMap(registry.connection)
            var problem: String?
            if conn == nil { problem = "names no Settings connection (add connection: <id> in ship/connectors.yaml); on the emulator its writes go to the stand-in" }
            else if hit == nil { problem = "names \(conn!), which Settings › Connectors does not have" }
            else if named[c.id] != nil, let k = keyed[c.id] { problem = "holds its own key \(k) and names \(conn!): one credential, kept in Settings" }
            return ShipConnectorLink(id: c.id, system: c.system, connection: conn, resolved: hit != nil && problem == nil, problem: problem)
        }
    }

    static func implied(kind: String?, registry: ConnectionRegistry) -> String? {
        let service: ConnectorService?
        switch kind { case "linear", "tracker": service = .linear; case "mail": service = .gmail; case "document-store": service = .googleDrive; default: service = nil }
        return service.flatMap { s in registry.connections.first { $0.service == s }?.id }
    }
}
