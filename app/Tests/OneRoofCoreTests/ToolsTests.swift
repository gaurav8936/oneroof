import XCTest
@testable import OneRoofCore

/// 2.2.0 · LAB-2980–2986 · Tools: the contract (oneroof:tools@1), the catalog and "used by", Try a call's safety,
/// recordings and the emulator's replay, tool tests (fixtures + conformance), human tools and a conversation replayed
/// with recorded user turns, MCP import (the example stdio server), and Factory blocks naming tools.
final class ToolsTests: XCTestCase {
    static var repo: String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path
    }
    static var renewals: String { repo + "/examples/vendor-renewals" }
    static var mcpServer: String { repo + "/examples/mcp-servers/desk-notes/server.py" }

    func tmp(_ name: String) -> String {
        let d = NSTemporaryDirectory() + "tools-\(name)-\(UUID().uuidString)"
        addTeardownBlock { try? FileManager.default.removeItem(atPath: d) }
        return d
    }
    func copy(_ name: String) throws -> String {
        let d = tmp(name)
        try FileManager.default.copyItem(atPath: Self.renewals, toPath: d)
        return d
    }
    /// A catalog with no Mac state (no connections file, no imported MCP servers).
    func catalog(_ p: String?) -> ToolCatalog { ToolCatalog.load(project: p, registry: ConnectionRegistry(file: "/dev/null"), mcpDir: "/dev/null") }
    func runner(_ p: String?) -> ToolRunner { ToolRunner(project: p, registry: ConnectionRegistry(file: "/dev/null"), mcp: MCPServers(servers: [])) }

    static let good: JSONValue = try! JSONValue(data: Data("""
    {"format": "oneroof:tools@1", "id": "lookup-vendor", "version": "1.2.0", "summary": "Look a vendor up.", "kind": "code",
     "run": {"command": ["tools/lookup.py"]}, "input": {"type": "object"}, "output": {"type": "object"}, "side_effects": "read",
     "data_classes": ["synthetic"], "permissions": {"callers": ["*"], "approval": "none"}, "cost": {"class": "free"},
     "latency": {"class": "instant"}, "tier": "L1"}
    """.utf8))

    // MARK: LAB-2981 the contract

    func test_contract_parsesAndValidates() throws {
        let f = ToolContractParser.validate(Self.good)
        XCTAssertEqual(f.filter { !$0.ok }.map(\.message), [])
        let c = try ToolContractParser.parse(Self.good)
        XCTAssertEqual(c.kind, .code); XCTAssertEqual(c.sideEffects, .read); XCTAssertEqual(c.tier, .l1); XCTAssertEqual(c.command, ["tools/lookup.py"])
        XCTAssertTrue(c.answers(to: "tools/lookup.py")); XCTAssertTrue(c.answers(to: "lookup.py")); XCTAssertFalse(c.answers(to: "other"))
    }

    func test_contract_refusesWhatIsUnsafeOrIncomplete() throws {
        func problems(_ edit: [String: JSONValue]) -> [String] {
            ToolContractParser.validate(.object(Self.good.object.merging(edit) { _, n in n })).filter { !$0.ok }.map(\.message)
        }
        XCTAssertTrue(problems(["side_effects": "write"]).contains { $0.contains("needs permissions.approval") }, "a write needs a confirm or a gate")
        XCTAssertTrue(problems(["version": "1.2"]).contains { $0.contains("SemVer") })
        XCTAssertTrue(problems(["summary": ""]).contains { $0.contains("summary") })
        XCTAssertTrue(problems(["kind": "mcp", "run": .object(["server": "s", "tool": "t"]), "data_classes": .array(["restricted"])]).contains { $0.contains("restricted") })
        XCTAssertTrue(problems(["kind": "http", "run": .object(["url": "http://example.com"])]).contains { $0.contains("https") })
        XCTAssertTrue(problems(["kind": "human", "run": .object(["ui": "dance"])]).contains { $0.contains("run.ui") })
        XCTAssertThrowsError(try ToolContractParser.parse(.object(["id": "x", "kind": "telepathy"])))
    }

    func test_renewalsDeskTools_haveValidContracts() {
        let (tools, findings) = ToolContractParser.load(project: Self.renewals)
        XCTAssertEqual(Set(tools.map(\.id)), ["split-schedule", "price-schedule", "renewal-decision", "rekey-recordings", "register-decision"])
        XCTAssertEqual(findings.filter { !$0.ok }.map(\.message), [])
        XCTAssertNotNil(ToolSchemas.contract, "Resources/schemas/tools.schema.json is read")
    }

    // MARK: LAB-2982 / LAB-2986 catalog, used by, checks

    func test_catalog_hasEverySourceAndResolvesAliases() {
        let c = catalog(Self.renewals)
        XCTAssertNotNil(c.tool("human.confirm")); XCTAssertNotNil(c.tool("oneroof.read_file")); XCTAssertNotNil(c.tool("price-schedule"))
        XCTAssertEqual(c.resolve("tools/price-schedule.py")?.id, "price-schedule", "an old hand-typed command still resolves")
        XCTAssertEqual(c.groups.map(\.0), ["This project", "Built in"])
        let withConnectors = ToolCatalog.load(project: Self.renewals, registry: ConnectionRegistry(file: "/dev/null", connections: ConnectionRegistry.starter(examples: Self.repo + "/examples")), mcpDir: "/dev/null")
        XCTAssertNotNil(withConnectors.tool("sqlite-example.query"))
        XCTAssertEqual(withConnectors.tool("github.create_issue")?.sideEffects, .write)
        XCTAssertEqual(withConnectors.tool("github.create_issue")?.approval, "confirm")
    }

    func test_usedBy_namesRecipeBlocksAndAgents() {
        let u = catalog(Self.renewals).uses(project: Self.renewals)
        let price = u["price-schedule"] ?? []
        XCTAssertTrue(price.contains { $0.kind == .recipeBlock && $0.name == "price" && $0.byId })
        XCTAssertTrue(price.contains { $0.kind == .agentSlot && $0.name == "price-schedule" })
    }

    func test_checks_renewalsNameEveryToolById() {
        let f = ToolChecks.run(project: Self.renewals)
        XCTAssertEqual(f.filter { !$0.ok }.map(\.message), [], "no tool by a typed name, none missing")
        XCTAssertTrue(f.contains { $0.ok && $0.message.contains("uses price-schedule 1.0.0") })
        XCTAssertTrue(SystemProjectChecks.checkAll(Self.renewals).contains { $0.place == "Tools" })
    }

    func test_checks_catchAMissingToolAndATypedName() throws {
        let p = try copy("missing")
        let rel = "recipes/contract-renewal.yaml"
        var s = try String(contentsOfFile: p + "/" + rel, encoding: .utf8)
        s = s.replacingOccurrences(of: "\"tool\": \"price-schedule\",", with: "\"tool\": \"price-schedul\",")
        s = s.replacingOccurrences(of: "\"tool\": \"split-schedule\",\n", with: "")
        try s.write(toFile: p + "/" + rel, atomically: true, encoding: .utf8)
        let bad = ToolChecks.run(project: p).filter { !$0.ok }.map(\.message)
        XCTAssertTrue(bad.contains { $0.contains("price-schedul, which is not in the tool catalog") }, "\(bad)")
        XCTAssertTrue(bad.contains { $0.contains("split runs tools/split-schedule.py by a typed name: name the tool, tool: split-schedule") }, "\(bad)")
    }

    // MARK: Try a call (safety, real, recordings)

    func test_tryACall_safeBuiltInsRunAndStayInsideTheProject() {
        let r = runner(Self.renewals)
        let clock = r.call(BuiltInTools.all.first { $0.id == "oneroof.clock" }!, input: .object([:]))
        XCTAssertTrue(clock.ok); XCTAssertEqual(clock.source, .real); XCTAssertEqual(clock.outputViolations, [])
        let read = BuiltInTools.all.first { $0.id == "oneroof.read_file" }!
        XCTAssertTrue(r.call(read, input: .object(["path": "system.yaml"])).ok)
        XCTAssertEqual(r.call(read, input: .object(["path": "../../etc/passwd"])).error, "../../etc/passwd is outside the project")
        XCTAssertTrue(r.call(read, input: .object([:])).error?.contains("breaks") ?? false, "the input is checked against the contract first")
    }

    func test_tryACall_writesNeedAConfirmAndTheEmulatorReplays() {
        let c = catalog(Self.renewals)
        let reg = c.tool("register-decision")!
        XCTAssertEqual(ToolSafety.of(reg), .confirm("it writes: \(reg.summary)"))
        let input = ToolConformance.fixtures(reg, project: Self.renewals)[0].input
        let refused = runner(Self.renewals).call(reg, input: input)
        XCTAssertFalse(refused.ok); XCTAssertTrue(refused.error!.hasPrefix("needs your confirm"))
        let replay = runner(Self.renewals).call(reg, input: input, mode: .emulator)
        XCTAssertTrue(replay.ok); XCTAssertEqual(replay.source, .recording); XCTAssertEqual(replay.output?.at("written.decision"), "renew")
        let none = runner(Self.renewals).call(reg, input: input.setting(["note": "never recorded"]), mode: .emulator)
        XCTAssertFalse(none.ok); XCTAssertTrue(none.error!.contains("never invents"))
        XCTAssertEqual(ToolSafety.of(c.tool("human.ask")!), .safe)
    }

    func test_recordings_areWrittenAndReplayed() throws {
        let p = try copy("rec")
        let r = runner(p)
        let split = catalog(p).tool("split-schedule")!
        let input = ToolConformance.fixtures(split, project: p)[0].input
        try? FileManager.default.removeItem(atPath: p + "/tools/recordings/split-schedule.jsonl")
        XCTAssertFalse(r.call(split, input: input, mode: .emulator).ok)
        let real = r.call(split, input: input, record: true)
        XCTAssertTrue(real.ok, real.error ?? ""); XCTAssertNotNil(real.recordedTo)
        let again = r.call(split, input: input, mode: .emulator)
        XCTAssertTrue(again.ok); XCTAssertEqual(again.output, real.output)
    }

    // MARK: LAB-2983 tool tests

    func test_conformance_everyRenewalsToolPasses() {
        let reps = ToolConformance.runAll(project: Self.renewals, catalog: catalog(Self.renewals), runner: runner(Self.renewals))
        XCTAssertEqual(reps.count, 5)
        for r in reps { XCTAssertTrue(r.pass, "\(r.tool): \(r.results.flatMap(\.problems)) \(r.contractProblems)") }
        XCTAssertEqual(reps.first { $0.tool == "price-schedule" }?.results.first?.source, .real, "a safe code tool runs for real")
        XCTAssertEqual(reps.first { $0.tool == "register-decision" }?.results.first?.source, .recording, "a writing tool answers from its recording")
    }

    func test_conformance_aBrokenToolFailsItsCheck() throws {
        let p = try copy("broken")
        // The decision tool now answers "renew" for everything: the second fixture (a person) must fail.
        let f = p + "/tools/renewal-decision.py"
        let s = try String(contentsOfFile: f, encoding: .utf8)
        try s.replacingOccurrences(of: "\"decision\": decision, \"approver\"", with: "\"decision\": \"renew\", \"approver\"").write(toFile: f, atomically: true, encoding: .utf8)
        let rep = ToolConformance.run(catalog(p).tool("renewal-decision")!, project: p, runner: runner(p))
        XCTAssertFalse(rep.pass)
        XCTAssertTrue(rep.results.contains { !$0.pass && $0.problems.contains { $0.contains("outputs.decision: expected \"person\"") } }, "\(rep.results)")
        XCTAssertEqual(ToolConformance.matches(.object(["a": .object(["b": 1])]), .object(["a": .object(["b": 1, "c": 2])])), [])
    }

    // MARK: LAB-2984 human tools and a conversation

    func test_humanTools_haveContractsAndShapeAnswers() {
        XCTAssertEqual(HumanTools.all.map(\.id), ["human.ask", "human.confirm", "human.choose", "human.form", "human.preview"])
        for t in HumanTools.all { XCTAssertEqual(ToolSafety.of(t), .safe); XCTAssertEqual(t.kind, .human) }
        let confirm = HumanTools.all[1]
        XCTAssertEqual(SchemaValidator(confirm.output).validate(HumanTools.answer(ui: "confirm", confirmed: true)), [])
        let r = runner(nil).call(confirm, input: .object(["action": "Delete it"]))
        XCTAssertEqual(r.source, .person); XCTAssertFalse(r.ok, "a human tool never answers by itself")
        XCTAssertTrue(runner(nil).call(confirm, input: .object(["action": "Delete it"]), answer: .object(["confirmed": false])).ok)
    }

    func test_conversation_runsEndToEndWithRecordedTurns() throws {
        let c = try XCTUnwrap(ConversationDesign.load(project: Self.renewals).first { $0.id == "renew-by-chat" })
        let cat = catalog(Self.renewals), r = runner(Self.renewals)
        func call(_ t: ToolContract, _ i: JSONValue) -> ToolCallResult { r.call(t, input: i, mode: ToolSafety.of(t).runsOnClick ? .real : .emulator) }
        let yes = ConversationReplay.replay(c, turns: ConversationReplay.recordedTurns(project: Self.renewals, id: c.id), catalog: cat, call: call)
        XCTAssertNil(yes.error); XCTAssertTrue(yes.finished); XCTAssertNil(yes.stoppedAt)
        XCTAssertEqual(yes.turns.map(\.step), ["which", "vendor", "note", "confirm", "act"])
        XCTAssertEqual(yes.values["vendor"], "Brightfern Fleet Services LLC")
        XCTAssertEqual(yes.turns.last?.who, "tool (recording)", "the act never writes on the emulator")
        XCTAssertEqual(yes.turns.last?.output?["result"], "ok")
        let no = ConversationReplay.replay(c, turns: ConversationReplay.recordedTurns(project: Self.renewals, id: c.id, set: "declines"), catalog: cat, call: call)
        XCTAssertEqual(no.stoppedAt, "confirm"); XCTAssertTrue(no.finished); XCTAssertFalse(no.turns.contains { $0.step == "act" })
        let missing = ConversationReplay.replay(c, turns: [:], catalog: cat, call: call)
        XCTAssertEqual(missing.stoppedAt, "which"); XCTAssertTrue(missing.error!.contains("never invents"))
    }

    // MARK: LAB-2985 MCP import

    func test_mcp_importsTheExampleServerReadOnly() throws {
        let s = MCPServer(id: "desk-notes", command: ["python3", Self.mcpServer], env: [:], url: nil, source: "test")
        let dir = tmp("mcp")
        let imp = try MCPImportStore.importTools(s, dir: dir).get()
        XCTAssertEqual(imp.serverName, "desk-notes")
        XCTAssertEqual(imp.tools.map(\.id), ["mcp.desk-notes.list_notes", "mcp.desk-notes.read_note", "mcp.desk-notes.search_notes"])
        XCTAssertTrue(imp.tools.allSatisfy { $0.sideEffects == .read && $0.kind == .mcp })
        XCTAssertEqual(imp.tools[1].input["required"], .array(["id"]), "the schema comes with the tool")
        XCTAssertEqual(MCPImportStore.load(dir: dir).first?.tools.count, 3, "kept for the catalog")
        let hit = MCPClient.call(s, tool: "search_notes", arguments: .object(["word": "badge"]))
        XCTAssertEqual(try hit.get()["hits"]?.array.count, 1)
    }

    func test_mcp_readsAgentConfigsInPlace() throws {
        let home = tmp("home")
        try FileManager.default.createDirectory(atPath: home + "/.codex", withIntermediateDirectories: true)
        try #"{"mcpServers": {"notes": {"command": "python3", "args": ["/x/server.py"]}, "web": {"type": "http", "url": "https://mcp.example.com/mcp"}}}"#
            .write(toFile: home + "/.claude.json", atomically: true, encoding: .utf8)
        try "[mcp_servers.repl]\ncommand = \"node\"\nargs = [\"repl.js\", \"--quiet\"]\n\n[mcp_servers.repl.env]\nX = \"1\"\n\n[mcp_servers.\"remote\"]\nurl = \"https://r.example.com/mcp\"\n"
            .write(toFile: home + "/.codex/config.toml", atomically: true, encoding: .utf8)
        let s = MCPServers.discover(home: home, registry: ConnectionRegistry(file: "/dev/null"))
        XCTAssertEqual(s.servers.map(\.id), ["notes", "web", "repl", "remote"])
        XCTAssertEqual(s.server("repl")?.command, ["node", "repl.js", "--quiet"])
        XCTAssertEqual(s.server("web")?.transport, "HTTP")
    }

    // MARK: LAB-2986 a Factory block picks a tool

    func test_factoryBlock_picksAToolFromTheCatalog() throws {
        let p = try copy("pick")
        let data = try Data(contentsOf: URL(fileURLWithPath: p + "/recipes/contract-renewal.yaml"))
        let codec = RecipeCodec()
        let editor = GraphEditor(graph: try codec.graph(from: data))
        XCTAssertEqual(editor.toolName(of: "price"), "price-schedule")
        let tool = catalog(p).tool("oneroof.clock")!
        try editor.setTool("price", tool)
        XCTAssertEqual(editor.toolName(of: "price"), "oneroof.clock")
        let out = String(decoding: try codec.file(from: editor.graph, preserving: data), as: UTF8.self)
        XCTAssertTrue(out.contains("\"tool\": \"oneroof.clock\""), "written on the role")
        XCTAssertTrue(out.contains("tools/price-schedule.py"), "the old command stays as its alias")
        XCTAssertEqual(ToolSlots.fit(catalog(p).tool("price-schedule")!, blockOutputs: ["price", "result"]), [])
        XCTAssertEqual(ToolSlots.fit(catalog(p).tool("price-schedule")!, blockOutputs: ["decision"]).count, 1)
    }
}
