import XCTest
@testable import OneRoofCore

/// LAB-2582 · V2 F0a · Format v3: typed ports (LAB-2584), declared output values (LAB-2585), stable wire ids
/// (LAB-2587), the Acme 2015 migration (LAB-2588) and the format marker. The condition grammar (LAB-2586) is in
/// `RecipeV2Tests`.
final class FormatV3Tests: XCTestCase {
    static var reference: URL { URL(fileURLWithPath: ReferenceManifestTests.reference) }
    let codec = RecipeCodec()

    private func recipeText(_ name: String) throws -> String {
        try String(contentsOf: GraphRoundTripTests.recipesDir.appendingPathComponent(name), encoding: .utf8)
    }

    // MARK: LAB-2584 · port types

    func testEveryTypeInTheRegistryAndTheWidenings() {
        for t: PortType in [.request, .document, .pairs, .changes, .fields, .citations, .verified, .warrant, .verdict, .handoff, .scope,
                            .record, .label, .register, .controls, .queue, .flag, .intents, .result, .any, .answer, .untyped] {
            XCTAssertTrue(t.isRegistered, t.rawValue)
        }
        XCTAssertFalse(PortType("mystery").isRegistered)
        XCTAssertTrue(PortType.verified.feeds(.citations), "§ 5.3: verified → citations")
        XCTAssertFalse(PortType.citations.feeds(.verified), "a widening goes one way")
        XCTAssertFalse(PortType.warrant.feeds(.citations))
        XCTAssertFalse(PortType.flag.feeds(.warrant))
        XCTAssertTrue(PortType.result.feeds(.any))
    }

    func testEveryEnginePartFitsItsAgentType() throws {
        XCTAssertEqual(Set(EngineParts.all.map(\.id)).count, EngineParts.all.count)
        for p in EngineParts.all {
            let t = try XCTUnwrap(AgentType.named(p.type), "\(p.id): \(p.type) is an agent type")
            XCTAssertEqual(p.outputs.last?.name, "result", "\(p.id) writes its result")
            XCTAssertFalse(p.output("result")?.values?.contains("failed") ?? true, "\(p.id): a failed step always ends the case, never wired")
            for want in t.takes where want != .any {
                XCTAssertTrue(p.inputs.contains { $0.decl.type == want }, "\(p.id) takes \(want) as a \(t.name)")
            }
            for want in t.gives { XCTAssertTrue(p.outputs.contains { $0.decl.type == want }, "\(p.id) gives \(want) as a \(t.name)") }
            for d in p.inputs + p.outputs { XCTAssertTrue(d.decl.type.isRegistered, "\(p.id).\(d.name)") }
        }
        XCTAssertEqual(EngineParts.named("numbers-guard")?.output("changes")?.values, ["material", "inserted", "deleted", "moved", "reworded"])
        XCTAssertEqual(EngineParts.named("matcher")?.output("result")?.values, ["ok", "escalate"])
    }

    /// The reference's agent files are written by the exporter's `PART_PORTS`; they must say what `EngineParts` says.
    func testEveryReferenceAgentDeclaresWhatItsEnginePartDeclares() throws {
        let dir = Self.reference.appendingPathComponent("agents")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { $0.pathExtension == "yaml" }
        XCTAssertEqual(files.count, 16)
        for f in files {
            let a = try JSONValue(data: Data(contentsOf: f))
            let id = try XCTUnwrap(a["id"]?.string)
            let part = try XCTUnwrap(EngineParts.named(id), "\(id) is an engine part")
            XCTAssertEqual(a["type"]?.string, part.type, id)
            func decls(_ side: String) -> [NamedPortDecl] {
                (a["ports"]?[side]?.array ?? []).map { NamedPortDecl($0["name"]!.string!, PortType($0["type"]!.string!), values: $0["values"]?.strings) }
            }
            XCTAssertEqual(decls("inputs"), part.inputs, id)
            XCTAssertEqual(decls("outputs"), part.outputs, id)
        }
    }

    func testPortTypesComeFromTheFileThenThePartThenAGuess() {
        // Declared in the file wins.
        let declared = Ports.derive(TypeRef(.role, "guard", inputs: ["pair_scores"], outputs: ["changes"], agent: "numbers-guard",
                                            outputDecls: ["changes": PortDecl(.record)]))
        XCTAssertEqual(declared.output("changes")?.type, .record)
        XCTAssertEqual(declared.output("changes")?.origin, .declared)
        // Else the engine part (a file written before v3 whose role names a known agent).
        XCTAssertEqual(declared.input("pair_scores")?.origin, .part)
        XCTAssertEqual(declared.input("pair_scores")?.type, .changes)
        let byPart = Ports.derive(TypeRef(.role, "checker", inputs: ["affected"], outputs: ["escalate"], agent: "citation-checker"))
        XCTAssertEqual(byPart.output("escalate")?.type, .flag, "the guess said untyped; the part says flag")
        XCTAssertEqual(byPart.output("escalate")?.values, ["true", "false"])
        // Else a guess from the name, marked as one; unknown names stay untyped.
        let legacy = Ports.derive(TypeRef(.role, "x", inputs: ["candidates"], outputs: ["mystery"]))
        XCTAssertEqual(legacy.input("candidates")?.type, .pairs)
        XCTAssertEqual(legacy.input("candidates")?.origin, .guessed)
        XCTAssertEqual(legacy.output("mystery")?.type, .untyped)
    }

    // MARK: LAB-2588 · Acme 2015 in format 3

    func testAcme2015LoadsWithTypedPortsAndNoStepDone() throws {
        for f in GraphRoundTripTests.recipeFiles {
            let text = try String(contentsOf: f, encoding: .utf8)
            XCTAssertFalse(text.contains("\"step\""), "\(f.lastPathComponent): zero `{step: done}`")
            let r = try RecipeV2.parse(text)
            XCTAssertEqual(r.format, 3, f.lastPathComponent)
            XCTAssertTrue(r.transitions.allSatisfy { $0.when.unknownKeys.isEmpty && !$0.when.isAlways }, "every transition has a real condition")
            let g = try codec.graph(from: Data(text.utf8))
            XCTAssertTrue(g.unmodelled.allSatisfy { !$0.hasPrefix("transitions") && !$0.hasPrefix("stages") }, "\(g.unmodelled)")
            for b in g.blocks where b.typeRef?.part == .role {
                for p in b.ports.inputs + b.ports.outputs {
                    XCTAssertEqual(p.origin, .declared, "\(f.lastPathComponent) \(b.id).\(p.name)")
                    XCTAssertTrue(p.type.isRegistered && p.type != .untyped, "\(b.id).\(p.name): \(p.type)")
                }
                // The stage's declarations are its engine part's.
                let part = try XCTUnwrap(EngineParts.named(b.typeRef?.agent), b.id)
                for p in b.ports.inputs { XCTAssertEqual(part.input(p.name), PortDecl(p.type, values: p.values), "\(b.id).\(p.name)") }
                for p in b.ports.outputs { XCTAssertEqual(part.output(p.name), PortDecl(p.type, values: p.values), "\(b.id).\(p.name)") }
            }
            for w in g.wires where w.source == .transition && g.block(w.to.block)?.kind != .gate {
                XCTAssertTrue(g.canWire(w.from, w.to), "\(w.id): \(w.from.port) → \(w.to.port) type-checks")
            }
        }
    }

    /// The migration leaves no problem in the transitions, gates or reachability. The three builder rules F0a left
    /// (`sources: intake`, the lead plays the first stage, finish result qa / pr / report) no longer apply to a system
    /// recipe since V2 F2 (LAB-2603): a system recipe's work comes from Intake and ends in a review.
    func testAcme2015RecipesHaveNoTransitionGateOrReachabilityProblems() throws {
        for f in GraphRoundTripTests.recipeFiles {
            let r = try RecipeV2.parse(try String(contentsOf: f, encoding: .utf8))
            XCTAssertEqual(r.problems, [], f.lastPathComponent)
        }
        // The builder rules still hold for a system recipe where they make sense: it must end with a person or a record.
        var r = try RecipeV2.parse(try String(contentsOf: GraphRoundTripTests.recipeFiles[0], encoding: .utf8))
        r.finishResult = "qa"
        XCTAssertTrue(r.problems.contains { $0.contains("result must be review, record, report") }, "\(r.problems)")
        r.finishResult = "review"; r.sources = ["fax"]
        XCTAssertTrue(r.problems.contains { $0.hasPrefix("work cannot come from fax (one of intake, linear") }, "\(r.problems)")
    }

    /// Check C9's rule on the migrated files: where a stage's transitions read an output with declared values, every
    /// value has a path.
    func testEveryDeclaredValueTheTransitionsReadHasAPath() throws {
        for f in GraphRoundTripTests.recipeFiles {
            let r = try RecipeV2.parse(try String(contentsOf: f, encoding: .utf8))
            for s in r.stages {
                let out = r.transitions.filter { $0.from == s.id }
                for o in Set(out.flatMap(\.when.outputsRead)) {
                    guard let values = s.values(of: o) else { continue }
                    for v in values {
                        var st = RecipeRunState(); st.outputs["\(s.id).\(o)"] = v
                        XCTAssertTrue(out.contains { TransitionEngine.holds($0.when, from: s.id, recipe: r, state: st) },
                                      "\(f.lastPathComponent): \(s.id).\(o) = \(v) has no path")
                    }
                }
            }
        }
    }

    /// The conditions say what the lab does (conformance/cases.json): walking each recipe by its transitions with the
    /// results the lab records gives the lab's path, ending at the review gate (every case ends with a person).
    func testWalkingTheTransitionsFollowsTheLab() throws {
        func walk(_ name: String, results: [String: String], outputs: [String: String] = [:]) throws -> [String] {
            let r = try RecipeV2.parse(try recipeText(name))
            var s = RecipeRunState()
            var path: [String] = []
            guard case .start(var next) = TransitionEngine.start(r, state: &s) else { XCTFail("no start"); return [] }
            while let stage = next.first {
                path.append(stage)
                s.outputs["\(stage).result"] = results[stage] ?? "ok"
                for (k, v) in outputs where k.hasPrefix(stage + ".") { s.outputs[k] = v }
                switch TransitionEngine.after(r, state: &s, finished: stage) {
                case .start(let n): next = n
                case .gate(let g): path.append(g); return path
                case .finish: path.append("finish"); return path
                case .end(let why): path.append("end: \(why)"); return path
                case .wait: return path + ["wait"]
                }
            }
            return path
        }
        // r01: the checker escalates, the warrant is still written, the router queues it (escalated).
        XCTAssertEqual(try walk("docket-change-to-action.yaml", results: ["checker": "escalate"]),
                       ["cutter", "shortlist", "matcher", "guard", "mapper", "checker", "interpreter", "router", "review"])
        // The guard overruling the matcher does not change the path.
        XCTAssertEqual(try walk("docket-change-to-action.yaml", results: ["guard": "escalate"]).last, "review")
        // No recording for a pair: on_missing escalate sends the case to a person.
        XCTAssertEqual(try walk("docket-change-to-action.yaml", results: ["matcher": "escalate"]), ["cutter", "shortlist", "matcher", "review"])
        // A failed step ends the case.
        XCTAssertTrue(try walk("docket-change-to-action.yaml", results: ["cutter": "failed"]).last!.hasPrefix("end"))
        // r05 in the reference: the fast reader has no recording and escalates to the field owner.
        XCTAssertEqual(try walk("document-to-record.yaml", results: ["fast_reader": "escalate"]), ["fast_reader", "review"])
        XCTAssertEqual(try walk("document-to-record.yaml", results: [:], outputs: ["rules.failing": "amount"]),
                       ["fast_reader", "prover", "rules", "strong_reader", "router", "review"])
        XCTAssertEqual(try walk("document-to-record.yaml", results: [:]), ["fast_reader", "prover", "rules", "router", "review"])
        // r03 / r12.
        XCTAssertEqual(try walk("obligation-lookup.yaml", results: [:]), ["lookup", "router", "review"])
    }

    func testTheReviewGateIsReachedAndItsAnswersGoWhereTheLabSends() throws {
        let r = try RecipeV2.parse(try recipeText("docket-change-to-action.yaml"))
        let g = try XCTUnwrap(r.gate("review"))
        XCTAssertEqual(g.target(of: "approve"), "tracker_task", "Trials T0j: approve writes the tracker task, then finishes")
        XCTAssertEqual(r.write("tracker_task")?.system, "compliance-tracker")
        XCTAssertEqual(g.target(of: "correct"), "finish")
        XCTAssertEqual(g.target(of: "reject"), "end")
        XCTAssertEqual(g.target(of: "escalate"), "review")
        var s = RecipeRunState()
        XCTAssertEqual(TransitionEngine.answer(r, state: &s, gate: "review", answer: "approve"), .finish)
        XCTAssertEqual(TransitionEngine.answer(r, state: &s, gate: "review", answer: "escalate"), .gate("review"))
        if case .end = TransitionEngine.answer(r, state: &s, gate: "review", answer: "reject") {} else { XCTFail("reject ends") }
    }

    // MARK: LAB-2587 · stable wire ids

    func testOldFilesGetDeterministicIdsAndV3FilesKeepTheirs() throws {
        let yaml = """
        recipe: ids
        stages: [{id: a, role: a, outputs: [x]}, {id: b, role: b}]
        roles: {a: {by: code}, b: {by: code}}
        transitions:
          - {from: a, to: b, when: {output: x, equals: one}}
          - {from: a, to: b, when: {output: x, equals: two}}
          - {from: b, to: finish, when: {verdict: PASS}}
        """
        let r = try RecipeV2.parse(yaml)
        XCTAssertEqual(r.format, 2)
        XCTAssertEqual(r.transitions.map(\.id), ["a>b", "a>b#2", "b>finish"], "F0's scheme, so layout sidecars stay valid")
        XCTAssertEqual(try codec.graph(from: Data(yaml.utf8)).wires.filter { $0.source == .transition }.map(\.id), ["a>b", "a>b#2", "b>finish"])
        // Written as format 3, the ids are in the file; a re-targeted wire keeps its id.
        var v3 = try RecipeV2.parse(r.json)
        XCTAssertEqual(v3.format, 3)
        XCTAssertEqual(r.tree["transitions"]?.array.compactMap { $0["id"]?.string }, ["a>b", "a>b#2", "b>finish"])
        v3.transitions[1].to = "finish"
        XCTAssertEqual(try RecipeV2.parse(v3.json).transitions.map(\.id), ["a>b", "a>b#2", "b>finish"])
        // A derived id never takes an id the file already uses.
        let mixed = RecipeTransitionV2.withIds([RecipeTransitionV2(id: "a>b", from: "x", to: "y"), RecipeTransitionV2(from: "a", to: "b")])
        XCTAssertEqual(mixed.map(\.id), ["a>b", "a>b#2"])
        var dup = r; dup.transitions[1].id = "a>b"
        XCTAssertTrue(dup.problems.contains("two transitions share the id a>b"))
    }

    func testACanvasEditOfAV3FileKeepsTheWireId() throws {
        let text = try recipeText("obligation-lookup.yaml")
        var g = try codec.graph(from: Data(text.utf8))
        let i = try XCTUnwrap(g.wires.firstIndex { $0.id == "lookup>router" })
        g.wires[i].to = PortRef("review", "in")
        let saved = String(decoding: try codec.file(from: g, preserving: Data(text.utf8)), as: UTF8.self)
        let back = try codec.graph(from: Data(saved.utf8))
        XCTAssertEqual(back.wire("lookup>router")?.to.block, "review", "the id names the wire, not its ends")
    }

    // MARK: Format marker

    func testTheLoaderReadsFormatsTwoAndThreeAndRefusesNewer() throws {
        let body = """
        "stages": [{"id": "a", "role": "a"}], "roles": {"a": {"by": "code"}}, "transitions": [{"from": "a", "to": "finish", "when": {"step": "done"}}]
        """
        let v2 = try RecipeV2.parse("{\"recipe\": \"r\", \(body)}")
        XCTAssertEqual(v2.format, 2)
        XCTAssertFalse(v2.problems.contains { $0.contains("step") }, "format 2 tolerates `step: done` (ignored, as before)")
        let v3 = try RecipeV2.parse("{\"recipe\": \"r\", \"format\": 3, \(body)}")
        XCTAssertEqual(v3.format, 3)
        XCTAssertTrue(v3.problems.contains { $0.contains("`step` is not a condition") }, "format 3 refuses it")
        XCTAssertThrowsError(try RecipeV2.parse("{\"recipe\": \"r\", \"format\": 4, \(body)}"))
        XCTAssertThrowsError(try codec.graph(from: Data("{\"recipe\": \"r\", \"format\": 4, \(body)}".utf8)))
        XCTAssertEqual(RecipeV2.formatVersion, 3)
        XCTAssertEqual(RecipesV2.builtIn[0].tree["format"]?.double, 3, "the writer writes format 3")
        XCTAssertEqual(try RecipeV2.parse(RecipesV2.builtIn[0].json).format, 3)
    }

    func testAV2FileSavesUnchangedThroughTheCanvas() throws {
        let yaml = """
        recipe: old
        stages: [{id: a, role: a, outputs: [scope]}]
        roles: {a: {by: code}}
        transitions:
          - {from: a, to: finish, when: {output: scope, present: true}}
        """
        let g = try codec.graph(from: Data(yaml.utf8))
        XCTAssertEqual(try codec.file(from: g, preserving: Data(yaml.utf8)), Data(yaml.utf8))
        let fresh = String(decoding: try codec.file(from: g, preserving: nil), as: UTF8.self)
        XCTAssertFalse(fresh.contains("\"id\": \"a>finish\""), "a format-2 graph writes no ids (no silent upgrade)")
    }

    func testUndeclaredPortTypesAreProblems() throws {
        let r = try RecipeV2.parse("""
        {"recipe": "r", "format": 3, "roles": {"a": {"by": "code"}},
         "stages": [{"id": "a", "role": "a", "outputs": [{"name": "x", "type": "mystery"}, {"name": "kind", "type": "changes", "values": ["material", "reworded"]}]}],
         "transitions": [{"from": "a", "to": "finish", "when": {"output": "kind", "in": ["material", "cosmetic"]}}]}
        """)
        XCTAssertTrue(r.problems.contains("stage a: port x is declared as mystery, which is not a port type"))
        XCTAssertTrue(r.problems.contains { $0.contains("kind is never cosmetic") }, "\(r.problems)")
        XCTAssertEqual(r.stage("a")?.outputs, ["x", "kind"])
    }
}
