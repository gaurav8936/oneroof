import Foundation
import Security

// 2.2.0 · LAB-2988 / LAB-2990 / LAB-2991 · test a connection, and the actions each connector offers (each one a tool of
// kind connector-action). Real where a credential can be used on this Mac without One Roof holding it (GitHub through
// gh, Linear through Settings › Linear's key, SQLite, plain HTTP, Slack with a bot token the person pasted into the
// Keychain). Google needs an OAuth client of your own: until one exists those say "not connected", never faked.

public struct ConnectorError: Error, Equatable, Sendable {
    public var message: String
    public var notConnected: Bool
    public init(_ m: String, notConnected: Bool = false) { message = m; self.notConnected = notConnected }
}

/// One Roof's own Keychain items for connectors (service "One Roof connectors"). Off in every test run
/// (`ONEROOF_NO_KEYCHAIN=1`, LAB-2251): no Keychain call at all.
public enum ConnectorKeychain {
    public static let service = "One Roof connectors"
    public static var disabled: Bool { HFKeychainPolicy.disabled(env: ProcessInfo.processInfo.environment) }

    public static func read(_ item: String) -> String? {
        if disabled { return nil }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: item, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    /// True when an item exists (attributes only: never the secret, so macOS never asks for the password).
    public static func exists(_ item: String) -> Bool {
        if disabled { return false }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: item, kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess
    }

    /// Save a value the person pasted (the pane's only write path for a secret). Replaces an older one.
    @discardableResult
    public static func save(_ item: String, value: String) -> Bool {
        if disabled { return false }
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: item]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    public static func delete(_ item: String) {
        if disabled { return }
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: item] as CFDictionary)
    }
}

public enum SecretResolver {
    /// The secret a reference names, read at call time and never stored. `.success(nil)` = no secret needed.
    public static func resolve(_ ref: String) -> Result<String?, ConnectorError> {
        if ref == "none" || ref.isEmpty { return .success(nil) }
        if ref.hasPrefix("gh-cli:") {
            guard ToolProcess.which("gh") != nil else { return .failure(ConnectorError("the GitHub CLI (gh) is not installed", notConnected: true)) }
            let o = ToolProcess.run(["gh", "auth", "token"], timeout: 10)
            let t = o.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            return o.status == 0 && !t.isEmpty ? .success(t) : .failure(ConnectorError("gh is not signed in: run gh auth login", notConnected: true))
        }
        if ref.hasPrefix("oneroof-linear:") {
            return LinearClient.findKey().map { .success($0) } ?? .failure(ConnectorError("no Linear key: connect Linear in Settings › Linear", notConnected: true))
        }
        if ref.hasPrefix("keychain:") {
            let item = String(ref.dropFirst("keychain:".count))
            if ConnectorKeychain.disabled { return .failure(ConnectorError("the Keychain is off in this test run", notConnected: true)) }
            return ConnectorKeychain.read(item).map { .success($0) } ?? .failure(ConnectorError("no Keychain item \(item): paste the token in Authorise", notConnected: true))
        }
        return .failure(ConnectorError("\(ref.split(separator: ":").first ?? "this") references are not read on this Mac", notConnected: true))
    }
}

public struct ConnectorAction: Equatable, Sendable {
    public var service: ConnectorService
    public var id: String
    public var name: String
    public var summary: String
    public var sideEffects: ToolSideEffects
    public var input: JSONValue
    public var output: JSONValue
    /// False: the action exists in the catalog but calling it is not wired yet ("not connected").
    public var wired: Bool
}

public enum ConnectorActions {
    static func obj(_ d: [String: JSONValue]) -> JSONValue { .object(d) }
    static func list(_ s: String...) -> JSONValue { .array(s.map { .string($0) }) }
    static func props(_ req: [String], _ p: [String: JSONValue]) -> JSONValue {
        obj(["type": "object", "required": .array(req.map { .string($0) }), "properties": .object(p)])
    }
    static let str: JSONValue = .object(["type": "string", "minLength": 1])
    static let anyObj: JSONValue = .object(["type": "object"])

    public static let all: [ConnectorAction] = [
        .init(service: .github, id: "whoami", name: "Who am I", summary: "The signed-in GitHub account.", sideEffects: .read,
              input: props([], [:]), output: props(["login"], ["login": str]), wired: true),
        .init(service: .github, id: "list_issues", name: "List issues", summary: "Open issues of a repository (owner/name), newest first, at most 10.", sideEffects: .read,
              input: props(["repo"], ["repo": str]), output: props(["issues"], ["issues": obj(["type": "array"])]), wired: true),
        .init(service: .github, id: "create_issue", name: "Create an issue", summary: "Open an issue in a repository.", sideEffects: .write,
              input: props(["repo", "title"], ["repo": str, "title": str, "body": obj(["type": "string"])]), output: props(["number"], ["number": obj(["type": "integer"])]), wired: true),
        .init(service: .sqlite, id: "list_tables", name: "List tables", summary: "The tables in the database (read-only).", sideEffects: .read,
              input: props([], [:]), output: props(["tables"], ["tables": obj(["type": "array", "items": obj(["type": "string"])])]), wired: true),
        .init(service: .sqlite, id: "query", name: "Query", summary: "One SELECT on the database, opened read-only (at most 50 rows).", sideEffects: .read,
              input: props(["sql"], ["sql": str]), output: props(["rows"], ["rows": obj(["type": "array"])]), wired: true),
        .init(service: .http, id: "get", name: "GET", summary: "GET a path under the connection's base address.", sideEffects: .read,
              input: props([], ["path": obj(["type": "string"])]), output: props(["status"], ["status": obj(["type": "integer"])]), wired: true),
        .init(service: .linear, id: "viewer", name: "Who am I", summary: "The Linear user the key belongs to.", sideEffects: .read,
              input: props([], [:]), output: props(["name"], ["name": str]), wired: true),
        .init(service: .linear, id: "my_issues", name: "My open issues", summary: "Issues assigned to you, at most 10.", sideEffects: .read,
              input: props([], [:]), output: props(["issues"], ["issues": obj(["type": "array"])]), wired: true),
        .init(service: .slack, id: "list_channels", name: "List channels", summary: "Public channels the bot can see.", sideEffects: .read,
              input: props([], [:]), output: props(["channels"], ["channels": obj(["type": "array"])]), wired: true),
        .init(service: .slack, id: "post_message", name: "Post a message", summary: "Post to a channel as the bot.", sideEffects: .write,
              input: props(["channel", "text"], ["channel": str, "text": str]), output: props(["ok"], ["ok": obj(["type": "boolean"])]), wired: true),
        .init(service: .gmail, id: "search", name: "Search mail", summary: "Messages matching a Gmail search.", sideEffects: .read,
              input: props(["q"], ["q": str]), output: props(["messages"], ["messages": obj(["type": "array"])]), wired: false),
        .init(service: .gmail, id: "draft", name: "Draft a reply", summary: "Save a draft (never sends).", sideEffects: .write,
              input: props(["to", "subject", "body"], ["to": str, "subject": str, "body": str]), output: props(["id"], ["id": str]), wired: false),
        .init(service: .googleCalendar, id: "list_events", name: "List events", summary: "Events in a date range.", sideEffects: .read,
              input: props(["from", "to"], ["from": str, "to": str]), output: props(["events"], ["events": obj(["type": "array"])]), wired: false),
        .init(service: .googleDrive, id: "search", name: "Search files", summary: "Files matching a Drive query.", sideEffects: .read,
              input: props(["q"], ["q": str]), output: props(["files"], ["files": obj(["type": "array"])]), wired: false),
        .init(service: .postgres, id: "query", name: "Query", summary: "One SELECT, read-only transaction, at most 50 rows.", sideEffects: .read,
              input: props(["sql"], ["sql": str]), output: props(["rows"], ["rows": obj(["type": "array"])]), wired: true),
    ]

    public static func actions(for s: ConnectorService) -> [ConnectorAction] { all.filter { $0.service == s } }

    /// Each connection's actions as tools (kind connector-action), for the catalog.
    public static func tools(_ registry: ConnectionRegistry) -> [ToolContract] {
        registry.connections.filter { $0.source == .registry }.flatMap { c in
            actions(for: c.service).map { a in
                ToolContract(id: "\(c.id).\(a.id)", name: "\(c.title) · \(a.name)", version: "1.0.0",
                             summary: a.summary + (a.wired ? "" : " (not connected: no OAuth client yet)"),
                             kind: .connectorAction, run: .object(["connection": .string(c.id), "action": .string(a.id)]),
                             input: a.input, output: a.output, sideEffects: a.sideEffects, dataClasses: ["public", "internal", "confidential"],
                             callers: ["*"], approval: a.sideEffects == .write ? "confirm" : "none", costClass: "free",
                             latencyClass: c.service == .sqlite ? "instant" : "fast", tier: .l2, origin: .connector(connection: c.id))
            }
        }
    }

    // MARK: Test (health)

    public static func test(_ c: Connection) -> ConnectionHealth {
        let t0 = Date()
        func h(_ s: ConnectionHealth.Status, _ d: String, account: String? = nil, scopes: [String]? = nil) -> ConnectionHealth {
            ConnectionHealth(status: s, detail: d, checked: ISO8601DateFormatter().string(from: Date()), account: account, scopes: scopes, ms: Date().timeIntervalSince(t0) * 1000)
        }
        switch c.service {
        case .gmail, .googleCalendar, .googleDrive:
            return h(.notConnected, "not connected: Google needs an OAuth client of your own (none on this Mac)")
        case .github:
            switch SecretResolver.resolve(c.secret) {
            case .failure(let e): return h(.notConnected, e.message)
            case .success(let token):
                var req = URLRequest(url: URL(string: "https://api.github.com/user")!, timeoutInterval: 10)
                if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
                req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                guard let (status, data, headers) = try? send(req) else { return h(.failing, "GitHub did not answer") }
                guard status == 200, let v = try? JSONValue(data: data) else { return h(.failing, "GitHub answered \(status)") }
                let scopes = (headers["X-OAuth-Scopes"] ?? headers["x-oauth-scopes"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                return h(.ok, "signed in as \(v["login"]?.string ?? "?") through gh", account: v["login"]?.string, scopes: scopes)
            }
        case .linear:
            switch SecretResolver.resolve(c.secret) {
            case .failure(let e): return h(.notConnected, e.message)
            case .success(let key):
                switch linear(key ?? "", "{ viewer { name email } }") {
                case .success(let v): let n = v.at("data.viewer.name")?.string; return h(.ok, "signed in as \(n ?? "?")", account: n)
                case .failure(let e): return h(.failing, e.message)
                }
            }
        case .slack:
            switch SecretResolver.resolve(c.secret) {
            case .failure(let e): return h(.notConnected, e.message)
            case .success(let token):
                switch slack(token ?? "", "auth.test", [:]) {
                case .success(let v): return h(.ok, "bot \(v["user"]?.string ?? "?") in \(v["team"]?.string ?? "?")", account: v["user"]?.string)
                case .failure(let e): return h(.failing, e.message)
                }
            }
        case .sqlite:
            guard let db = c.endpoint, FileManager.default.fileExists(atPath: db) else { return h(.notConnected, "no database file at \(c.endpoint ?? "(none)")") }
            switch sqlite(db, "SELECT name FROM sqlite_master WHERE type='table' ORDER BY name") {
            case .success(let rows): return h(.ok, "opened read-only · \(rows.count) table\(rows.count == 1 ? "" : "s")", account: (db as NSString).lastPathComponent, scopes: ["read"])
            case .failure(let e): return h(.failing, e.message)
            }
        case .postgres:
            guard let ep = c.endpoint, !ep.isEmpty else { return h(.notConnected, "no connection string (host, database, user) yet") }
            switch postgres(c, ep, "SELECT 1 AS ok") {
            case .success: return h(.ok, "SELECT 1 answered", account: ep)
            case .failure(let e): return h(e.notConnected ? .notConnected : .failing, e.message)
            }
        case .http:
            guard let ep = c.endpoint, let u = URL(string: ep) else { return h(.notConnected, "no base address yet") }
            guard let (status, _, _) = try? send(URLRequest(url: u, timeoutInterval: 10)) else { return h(.failing, "\(ep) did not answer") }
            return (200..<400).contains(status) ? h(.ok, "GET \(ep) → \(status)", account: u.host, scopes: ["GET"]) : h(.failing, "GET \(ep) → \(status)")
        case .mcp:
            guard let s = MCPServers.server(from: c) else { return h(.notConnected, "no command or endpoint") }
            switch MCPClient.listTools(s) {
            case .success(let r): return h(.ok, "\(r.serverName) · \(r.tools.count) tool\(r.tools.count == 1 ? "" : "s") (initialize + tools/list)", account: r.serverName, scopes: ["tools/list"])
            case .failure(let e): return h(e.message.contains("sign-in") ? .notConnected : .failing, e.message)
            }
        }
    }

    // MARK: Perform

    public static func perform(_ c: Connection, action: String, input: JSONValue) -> Result<JSONValue, ConnectorError> {
        guard let a = actions(for: c.service).first(where: { $0.id == action }) else { return .failure(ConnectorError("\(c.service.title) has no action \(action)")) }
        guard a.wired else { return .failure(ConnectorError("not connected: \(c.service.title) needs an OAuth client of your own", notConnected: true)) }
        switch (c.service, action) {
        case (.github, _):
            guard case .success(let token) = SecretResolver.resolve(c.secret), let token else { return .failure(ConnectorError("GitHub is not connected (gh auth login)", notConnected: true)) }
            let repo = input["repo"]?.string ?? ""
            switch action {
            case "whoami":
                return github(token, "GET", "/user", nil).map { .object(["login": $0["login"] ?? .null, "name": $0["name"] ?? .null]) }
            case "list_issues":
                return github(token, "GET", "/repos/\(repo)/issues?state=open&per_page=10", nil).map { v in
                    .object(["issues": .array(v.array.map { .object(["number": $0["number"] ?? .null, "title": $0["title"] ?? .null, "state": $0["state"] ?? .null]) })])
                }
            default:
                let body: JSONValue = .object(["title": input["title"] ?? "", "body": input["body"] ?? ""])
                return github(token, "POST", "/repos/\(repo)/issues", body).map { .object(["number": $0["number"] ?? .null, "url": $0["html_url"] ?? .null]) }
            }
        case (.sqlite, _):
            guard let db = c.endpoint, FileManager.default.fileExists(atPath: db) else { return .failure(ConnectorError("no database file", notConnected: true)) }
            if action == "list_tables" {
                return sqlite(db, "SELECT name FROM sqlite_master WHERE type='table' ORDER BY name").map { .object(["tables": .array($0.compactMap { $0["name"] })]) }
            }
            let sql = input["sql"]?.string ?? ""
            guard readOnlySQL(sql) else { return .failure(ConnectorError("only one SELECT (or WITH … SELECT) is allowed: the connection is read-only")) }
            return sqlite(db, sql).map { .object(["rows": .array(Array($0.prefix(50)))]) }
        case (.http, _):
            guard let ep = c.endpoint, let u = URL(string: ep + (input["path"]?.string ?? "")) else { return .failure(ConnectorError("no base address", notConnected: true)) }
            var req = URLRequest(url: u, timeoutInterval: 15)
            if case .success(let tok?) = SecretResolver.resolve(c.secret) { req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization") }
            switch HTTPTool.send(req) { case .success(let v): return .success(v); case .failure(let e): return .failure(ConnectorError(e.message)) }
        case (.linear, _):
            guard case .success(let key?) = SecretResolver.resolve(c.secret) else { return .failure(ConnectorError("no Linear key: connect Linear in Settings › Linear", notConnected: true)) }
            if action == "viewer" { return linear(key, "{ viewer { name email } }").map { .object(["name": $0.at("data.viewer.name") ?? .null, "email": $0.at("data.viewer.email") ?? .null]) } }
            return linear(key, "{ viewer { assignedIssues(first: 10, filter: {state: {type: {nin: [\"completed\", \"canceled\"]}}}) { nodes { identifier title } } } }")
                .map { .object(["issues": $0.at("data.viewer.assignedIssues.nodes") ?? .array([])]) }
        case (.slack, _):
            guard case .success(let token?) = SecretResolver.resolve(c.secret) else { return .failure(ConnectorError("no Slack bot token in the Keychain", notConnected: true)) }
            if action == "list_channels" { return slack(token, "conversations.list", ["limit": "50"]).map { .object(["channels": .array(($0["channels"]?.array ?? []).map { .object(["id": $0["id"] ?? .null, "name": $0["name"] ?? .null]) })]) } }
            return slack(token, "chat.postMessage", ["channel": input["channel"]?.string ?? "", "text": input["text"]?.string ?? ""]).map { .object(["ok": $0["ok"] ?? false, "ts": $0["ts"] ?? .null]) }
        case (.postgres, _):
            let sql = input["sql"]?.string ?? ""
            guard readOnlySQL(sql) else { return .failure(ConnectorError("only one SELECT is allowed: the connection is read-only")) }
            return postgres(c, c.endpoint ?? "", sql).map { .object(["rows": .array(Array($0.prefix(50)))]) }
        default:
            return .failure(ConnectorError("not connected", notConnected: true))
        }
    }

    /// One read-only statement: SELECT or WITH … SELECT, no second statement.
    public static func readOnlySQL(_ sql: String) -> Bool {
        let s = sql.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: ";")).lowercased()
        guard s.hasPrefix("select") || s.hasPrefix("with") else { return false }
        if s.contains(";") { return false }
        for w in ["insert ", "update ", "delete ", "drop ", "alter ", "create ", "attach ", "pragma ", "replace "] where s.contains(w) { return false }
        return true
    }

    // MARK: Transports

    static func send(_ req: URLRequest) throws -> (Int, Data, [String: String]) {
        var result: Result<(Int, Data, [String: String]), Error> = .failure(SlotError("no answer"))
        let sem = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { d, r, e in
            if let e { result = .failure(e) } else {
                let hr = r as? HTTPURLResponse
                var h: [String: String] = [:]
                for (k, v) in hr?.allHeaderFields ?? [:] { if let k = k as? String { h[k] = "\(v)" } }
                result = .success((hr?.statusCode ?? 0, d ?? Data(), h))
            }
            sem.signal()
        }.resume()
        sem.wait()
        return try result.get()
    }

    static func github(_ token: String, _ method: String, _ path: String, _ body: JSONValue?) -> Result<JSONValue, ConnectorError> {
        var req = URLRequest(url: URL(string: "https://api.github.com" + path)!, timeoutInterval: 15)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        if let body { req.httpBody = Data(body.text.utf8); req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        guard let (status, data, _) = try? send(req) else { return .failure(ConnectorError("GitHub did not answer")) }
        guard (200..<300).contains(status), let v = try? JSONValue(data: data) else { return .failure(ConnectorError("GitHub answered \(status)")) }
        return .success(v)
    }

    static func linear(_ key: String, _ query: String) -> Result<JSONValue, ConnectorError> {
        var req = URLRequest(url: URL(string: "https://api.linear.app/graphql")!, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(JSONValue.object(["query": .string(query)]).text.utf8)
        guard let (status, data, _) = try? send(req) else { return .failure(ConnectorError("Linear did not answer")) }
        guard status == 200, let v = try? JSONValue(data: data), v["errors"] == nil else { return .failure(ConnectorError("Linear answered \(status)")) }
        return .success(v)
    }

    static func slack(_ token: String, _ method: String, _ args: [String: String]) -> Result<JSONValue, ConnectorError> {
        var req = URLRequest(url: URL(string: "https://slack.com/api/\(method)")!, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(JSONValue.object(args.mapValues { .string($0) }).text.utf8)
        guard let (_, data, _) = try? send(req), let v = try? JSONValue(data: data) else { return .failure(ConnectorError("Slack did not answer")) }
        guard v["ok"]?.bool == true else { return .failure(ConnectorError("Slack said \(v["error"]?.string ?? "no")")) }
        return .success(v)
    }

    static func sqlite(_ db: String, _ sql: String) -> Result<[JSONValue], ConnectorError> {
        let o = ToolProcess.run(["sqlite3", "-readonly", "-json", db, sql], timeout: 10)
        guard o.status == 0 else { return .failure(ConnectorError(o.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "sqlite3 failed" : o.stderr.trimmingCharacters(in: .whitespacesAndNewlines))) }
        let t = o.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return .success([]) }
        return (try? JSONValue(data: Data(t.utf8))).map { .success($0.array) } ?? .failure(ConnectorError("sqlite3 gave no JSON"))
    }

    static func postgres(_ c: Connection, _ endpoint: String, _ sql: String) -> Result<[JSONValue], ConnectorError> {
        guard ToolProcess.which("psql") != nil || FileManager.default.isExecutableFile(atPath: "/Library/PostgreSQL/15/bin/psql") else {
            return .failure(ConnectorError("psql is not installed", notConnected: true))
        }
        var env: [String: String] = [:]
        switch SecretResolver.resolve(c.secret) {
        case .failure(let e): return .failure(e)
        case .success(let pw): if let pw { env["PGPASSWORD"] = pw }
        }
        let psql = ToolProcess.which("psql") ?? "/Library/PostgreSQL/15/bin/psql"
        let wrapped = "SELECT coalesce(json_agg(t), '[]'::json) FROM (\(sql)) t"
        let o = ToolProcess.run([psql, endpoint, "-X", "-A", "-t", "-v", "ON_ERROR_STOP=1", "-c", "SET default_transaction_read_only = on; " + wrapped],
                                timeout: 15, environment: env)
        guard o.status == 0 else { return .failure(ConnectorError(String(o.stderr.trimmingCharacters(in: .whitespacesAndNewlines).suffix(200)))) }
        let last = o.stdout.split(separator: "\n").last.map(String.init) ?? "[]"
        return (try? JSONValue(data: Data(last.utf8))).map { .success($0.array) } ?? .failure(ConnectorError("psql gave no JSON"))
    }
}
