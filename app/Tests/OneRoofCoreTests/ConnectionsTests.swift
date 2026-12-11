import XCTest
@testable import OneRoofCore

/// 2.2.0 · LAB-2987–2992 · connectors: the registry (connections.yaml, secrets by reference only), the starter set,
/// a SQLite connection tested for real (read-only), connector actions as tools, and Ship › Connectors naming a Settings
/// connection. Nothing here reaches the network or the Keychain.
final class ConnectionsTests: XCTestCase {
    static var examples: String { ToolsTests.repo + "/examples" }

    func tmp(_ name: String) -> String {
        let d = NSTemporaryDirectory() + "conn-\(name)-\(UUID().uuidString)"
        addTeardownBlock { try? FileManager.default.removeItem(atPath: d) }
        return d
    }

    func test_starterSet_listsEveryServiceHonestly() {
        let s = ConnectionRegistry.starter(examples: Self.examples)
        XCTAssertEqual(s.map(\.service), ConnectorService.starterSet + [.mcp])
        XCTAssertEqual(s.first { $0.service == .github }?.secret, "gh-cli:", "GitHub uses gh's own sign-in: no copy")
        XCTAssertEqual(s.first { $0.service == .linear }?.secret, "oneroof-linear:", "Linear uses Settings › Linear's key")
        for c in s { XCTAssertNil(ConnectionSecret.problem(c.secret), c.id); XCTAssertEqual(c.health.status, .unknown) }
        for g in [ConnectorService.gmail, .googleCalendar, .googleDrive] {
            let h = ConnectorActions.test(Connection(id: g.rawValue, service: g))
            XCTAssertEqual(h.status, .notConnected, "\(g): never green without an OAuth client")
        }
    }

    func test_registry_roundTripsAndRefusesSecretValues() throws {
        let f = tmp("reg") + "/connections.yaml"
        var r = ConnectionRegistry(file: f, connections: ConnectionRegistry.starter(examples: Self.examples))
        try r.save()
        let back = ConnectionRegistry.load(file: f)
        XCTAssertEqual(back.connections.map(\.id), r.connections.map(\.id))
        let v = try JSONValue(data: Data(contentsOf: URL(fileURLWithPath: f)))
        XCTAssertEqual(ConnectionRegistry.validate(v), [], "the file meets its schema and rules")
        XCTAssertEqual(v["format"], "oneroof:connections@1")
        r.upsert(Connection(id: "leaky", service: .slack, secret: "xo" + "xb-1234567890-abcdefghijklmnop"   /* a made-up token, split so scanners see no secret */))
        XCTAssertThrowsError(try r.save(), "a token value is refused; only references are kept")
        XCTAssertNotNil(ConnectionSecret.problem("gh" + "p_abcdefghijklmnopqrstuvwxyz0123456789"))
        XCTAssertNotNil(ConnectionSecret.problem("password123"))
        XCTAssertNil(ConnectionSecret.problem("keychain:slack-bot"))
        let dup: JSONValue = .object(["format": "oneroof:connections@1", "connections": .array([.object(["id": "a", "service": "mcp", "kind": "mcp-stdio"]),
                                                                                                   .object(["id": "a", "service": "sqlite", "kind": "database"])])])
        let problems = ConnectionRegistry.validate(dup)
        XCTAssertTrue(problems.contains { $0.contains("share this id") }); XCTAssertTrue(problems.contains { $0.contains("MCP server needs") })
    }

    func test_sqlite_testsGreenAndStaysReadOnly() throws {
        let c = try XCTUnwrap(ConnectionRegistry.starter(examples: Self.examples).first { $0.service == .sqlite })
        let h = ConnectorActions.test(c)
        XCTAssertEqual(h.status, .ok, h.detail); XCTAssertTrue(h.detail.contains("3 tables"))
        let rows = try ConnectorActions.perform(c, action: "query", input: .object(["sql": "SELECT id, city FROM offices ORDER BY id"])).get()
        XCTAssertEqual(rows["rows"]?.array.count, 2)
        XCTAssertEqual(try ConnectorActions.perform(c, action: "list_tables", input: .object([:])).get()["tables"], .array(["bookings", "desks", "offices"]))
        for sql in ["UPDATE desks SET kind = 'x'", "SELECT 1; DROP TABLE desks", "PRAGMA table_info(desks)"] {
            XCTAssertThrowsError(try ConnectorActions.perform(c, action: "query", input: .object(["sql": .string(sql)])).get(), sql)
        }
        // As a tool: kind connector-action, and Try a call records it for the emulator.
        let reg = ConnectionRegistry(file: tmp("r") + "/c.yaml", connections: [c])
        let t = try XCTUnwrap(ConnectorActions.tools(reg).first { $0.id == "sqlite-example.list_tables" })
        XCTAssertEqual(t.kind, .connectorAction); XCTAssertEqual(t.origin, .connector(connection: "sqlite-example"))
        let p = tmp("proj"); try FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: true)
        let runner = ToolRunner(project: p, registry: reg, mcp: MCPServers(servers: []))
        XCTAssertFalse(runner.call(t, input: .object([:])).ok, "an outside call needs a confirm")
        let real = runner.call(t, input: .object([:]), confirmed: true)
        XCTAssertTrue(real.ok, real.error ?? ""); XCTAssertNotNil(real.recordedTo, "connector actions are recorded for the emulator")
        XCTAssertEqual(runner.call(t, input: .object([:]), mode: .emulator).output, real.output)
    }

    func test_connections_mayBeLimitedToProjects() {
        let c = Connection(id: "x", service: .http, endpoint: "http://localhost:1", allowed: ["proposal-desk"])
        XCTAssertTrue(c.mayBeUsed(in: "/a/b/proposal-desk")); XCTAssertFalse(c.mayBeUsed(in: "/a/b/vendor-renewals"))
    }

    func test_foldedConnections_comeFromWhereTheyLive() {
        let h = HostedConnection(name: "Hosted coding", provider: .together, model: "zai-org/GLM-5.3-Flash", keyFile: "~/keys/together.txt")
        let r = ConnectionRegistry(file: "/dev/null").withFolded(hosted: [h], accounts: [AgentAccount(agent: .claude, number: 2)])
        XCTAssertEqual(r.connections.map(\.source), [.hostedModels, .agentAccounts])
        XCTAssertEqual(r.json["connections"], .array([]), "folded ones are never written to connections.yaml")
    }

    func test_shipConnectors_nameASettingsConnection() throws {
        let p = tmp("ship")
        try FileManager.default.createDirectory(atPath: p + "/ship", withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: ToolsTests.renewals + "/system.yaml", toPath: p + "/system.yaml")
        try #"{"connectors": [{"id": "tracker", "system": "issue-tracker", "kind": "linear", "connection": "linear"},{"id": "crm", "system": "crm", "kind": "crm", "connection": "nope"},{"id": "dup", "system": "mail", "kind": "mail", "connection": "linear", "key": "LINEAR_API_KEY"}]}"#
            .write(toFile: p + "/ship/connectors.yaml", atomically: true, encoding: .utf8)
        let reg = ConnectionRegistry(file: "/dev/null", connections: ConnectionRegistry.starter(examples: Self.examples))
        let links = Dictionary(uniqueKeysWithValues: ShipConnectorLinks.resolve(project: p, registry: reg).map { ($0.id, $0) })
        XCTAssertEqual(links["tracker"]?.resolved, true)
        XCTAssertTrue(links["crm"]?.problem?.contains("does not have") ?? false)
        XCTAssertTrue(links["dup"]?.problem?.contains("one credential") ?? false, "no duplicate credentials")
    }

    func test_readOnlySQL() {
        XCTAssertTrue(ConnectorActions.readOnlySQL("select * from desks;"))
        XCTAssertTrue(ConnectorActions.readOnlySQL("WITH x AS (SELECT 1) SELECT * FROM x"))
        XCTAssertFalse(ConnectorActions.readOnlySQL("delete from desks"))
        XCTAssertFalse(ConnectorActions.readOnlySQL("select 1; select 2"))
    }
}
