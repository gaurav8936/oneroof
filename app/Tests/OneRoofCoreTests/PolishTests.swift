import XCTest
@testable import OneRoofCore

/// LAB-2802 · LAB-2803 · the polish lane, the core: declared wire types compared in recipe files (measured on Acme and
/// the F8 example project), Draw this repo's scan off the main thread (progress, cancel), per-field data classes traced
/// along wires, a port-type rename that rewrites every reference, collected labels as a Train dataset source, connector
/// mappings per routed system, route edits on a write block, and a connected target's real exam as exam-gate evidence.
/// Text artifacts go to `app/build/test-artifacts/polish/` (gitignored).
final class PolishTests: XCTestCase {
    static var reference: String { ReferenceManifestTests.reference }
    static var out: URL {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/polish")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    var tmp = ""
    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("polish-\(UUID().uuidString.prefix(8))").path
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func acmeCopy(_ name: String = "acme") throws -> String {
        let p = tmp + "/" + name
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        try? FileManager.default.removeItem(atPath: p + "/emulator-state")
        if var sys = SystemProjectChecks.read(p, "system.yaml"), sys["read_only"] != nil {
            sys = sys.setting(["read_only": false]); try BuildPlaceFiles.write(sys, project: p, rel: "system.yaml")
            _ = try? ProjectManifest.refresh(project: p, paths: ["system.yaml"])
        }
        return p
    }

    /// Every recipe's wire-type mismatches, in the project's own port-type scope.
    static func wireFindings(_ project: String) throws -> [String: [String]] {
        let ctx = CheckContext.load(project: project, place: .design)
        var out: [String: [String]] = [:]
        for rel in ProjectCheck.recipeFiles(project) {
            let url = URL(fileURLWithPath: project).appendingPathComponent("recipes").appendingPathComponent((rel as NSString).lastPathComponent)
            let g = try ctx.portTypes.run { try RecipeCodec().load(url).graph }
            out[(rel as NSString).lastPathComponent] = ctx.portTypes.run { RecipeWireTypes.mismatches(g).map(\.message) }
        }
        return out
    }

    // MARK: LAB-2802 · 1 · declared wire types, measured first

    func testDeclaredWireTypesAreMeasuredOnAcmeAndTheF8Example() throws {
        let acme = try Self.wireFindings(Self.reference)
        let f8dir = tmp + "/f8"
        try NewSystem.create(.example, reference: Self.reference, to: f8dir)
        let f8 = try Self.wireFindings(f8dir)
        var lines = ["# Declared wire types (W1)", "", "## Acme 2015"]
        func section(_ m: [String: [String]]) {
            for k in m.keys.sorted() {
                let n = m[k]!.count
                lines.append("- " + k + ": " + (n == 0 ? "clean" : String(n)))
                lines += m[k]!.map { "  - " + $0 }
            }
        }
        section(acme)
        lines += ["", "## F8 example (New system, SixAnswers.example)"]
        section(f8)
        try (lines.joined(separator: "\n") + "\n").write(to: Self.out.appendingPathComponent("polish-wire-types.txt"), atomically: true, encoding: .utf8)
        XCTAssertEqual(acme.values.flatMap { $0 }, [], "Acme is clean: the rule is part of R0")
        XCTAssertEqual(f8.values.flatMap { $0 }, [], "the F8 example is clean")
        XCTAssertEqual(acme.count, 3); XCTAssertEqual(f8.count, 2)
        // The rule really compared something: every Acme recipe has wires with a declared type at both ends.
        for rel in ProjectCheck.recipeFiles(Self.reference) {
            let g = try RecipeCodec().load(URL(fileURLWithPath: Self.reference + "/recipes/" + (rel as NSString).lastPathComponent)).graph
            XCTAssertGreaterThan(RecipeWireTypes.compare(g).compared, 0, rel)
        }

        // A hand edit that declares the router's input as a warrant: R0 names the wire and both types, as an error.
        let p = try acmeCopy("wires")
        var r = try XCTUnwrap(SystemProjectChecks.read(p, "recipes/obligation-lookup.yaml"))
        r = r.setting(["stages": .array((r["stages"]?.array ?? []).map { st in
            st["id"]?.string == "router" ? st.setting(["inputs": .array([.object(["name": "obligations", "type": "warrant"])])]) : st
        })])
        try BuildPlaceFiles.write(r, project: p, rel: "recipes/obligation-lookup.yaml")
        let found = try Self.wireFindings(p)
        XCTAssertEqual(found["obligation-lookup.yaml"], ["wire lookup>router: lookup.obligations is declared as register, which cannot feed router.obligations (declared as warrant)"])
        let g = try RecipeCodec().load(URL(fileURLWithPath: p + "/recipes/obligation-lookup.yaml")).graph
        let r0 = CanvasChecks.run(g, CheckContext.load(project: p, place: .design)).filter { $0.check == "R0" && $0.message.hasPrefix("wire ") }
        XCTAssertEqual(r0.count, 1)
        XCTAssertEqual(r0.first?.severity, .error)
        XCTAssertEqual(r0.first?.wires, ["lookup>router"])
        XCTAssertTrue(r0.first?.fixes.first?.title.contains("Declare router.obligations as register") ?? false)
        // oneroof-check's project run sees it too.
        let pc = ProjectCheck.run(project: p, place: .design, crossPlace: false)
        XCTAssertTrue(pc.recipes.contains { $0.problems.contains { $0.check == "R0" && $0.message.hasPrefix("wire lookup>router") } })
        XCTAssertTrue(ProjectCheck.run(project: Self.reference, place: .design, crossPlace: false).recipes.allSatisfy { !$0.problems.contains { $0.message.hasPrefix("wire ") } })
    }

    // MARK: LAB-2802 · 2 · Draw this repo: the scan off the main thread, with progress and cancel

    func testDrawThisRepoGathersWithProgressAndStopsWhenCancelled() throws {
        let repo = tmp + "/big"
        try FileManager.default.createDirectory(atPath: repo + "/pkg", withIntermediateDirectories: true)
        for i in 0..<180 { try "x = \(i)\n".write(toFile: repo + "/pkg/m\(i).py", atomically: true, encoding: .utf8) }
        try CodeImport.examples[.crew]!.write(toFile: repo + "/crew.yaml", atomically: true, encoding: .utf8)
        final class Seen: @unchecked Sendable { let lock = NSLock(); var values: [Int] = []; func add(_ n: Int) { lock.lock(); values.append(n); lock.unlock() } }
        let seen = Seen()
        let g = try DrawRepo.gather(repo: repo, progress: { seen.add($0) })
        XCTAssertEqual(g.scan.looked, 181)
        XCTAssertEqual(g.scan.found.map(\.path), ["crew.yaml"])
        XCTAssertEqual(seen.values.last, 181, "the last report is the whole count")
        XCTAssertEqual(seen.values.dropLast(), Array(stride(from: DrawRepo.progressEvery, through: 180, by: DrawRepo.progressEvery)), "every 25 files")
        // The same proposal as the synchronous path.
        let a = try DrawRepo.propose(gathered: g, drafter: ImportsOnlyDrafter())
        let b = try DrawRepo.propose(repo: repo, drafter: ImportsOnlyDrafter())
        XCTAssertEqual(a.graph, b.graph)
        XCTAssertEqual(a.log, b.log)
        // Cancelled: refused, nothing returned.
        XCTAssertThrowsError(try DrawRepo.gather(repo: repo, isCancelled: { true })) { XCTAssertEqual($0.localizedDescription, DrawRepo.cancelled) }
        // Cancelled part-way: it stops before reading every file.
        final class Count: @unchecked Sendable { let lock = NSLock(); var n = 0; func next() -> Int { lock.lock(); defer { lock.unlock() }; n += 1; return n } }
        let c = Count()
        XCTAssertThrowsError(try DrawRepo.gather(repo: repo, isCancelled: { c.next() > 40 }))
        XCTAssertEqual(c.n, 41)
    }

    // MARK: LAB-2802 · 3 · per-field data classes traced along wires

    func testAFieldReachesEveryBlockDownstreamOfWhereItEntersAndC2ChecksEachModelItReaches() throws {
        let p = try acmeCopy("trace")
        var m = try XCTUnwrap(SystemProjectChecks.read(p, "agents/matcher.yaml"))
        m = m.setting(["fields": .object(["filer_ssn": "restricted"])])
        try BuildPlaceFiles.write(m, project: p, rel: "agents/matcher.yaml")
        let ctx = CheckContext.load(project: p)
        let g = try RecipeCodec().load(URL(fileURLWithPath: p + "/recipes/docket-change-to-action.yaml")).graph
        let t = FieldTrace.trace(g, ctx)
        let f = try XCTUnwrap(t.field("filer_ssn"))
        XCTAssertEqual(f.entries, ["matcher"])
        XCTAssertEqual(f.dataClass, "restricted")
        XCTAssertEqual(f.source, "agent matcher marks it restricted")
        for b in ["guard", "mapper", "checker", "interpreter", "router", "review"] { XCTAssertTrue(f.reached.contains(b), "\(b) is downstream of the matcher") }
        for b in ["cutter", "shortlist"] { XCTAssertFalse(f.reached.contains(b), "\(b) is upstream") }
        XCTAssertEqual(t.fields(reaching: "cutter"), [])
        // C2: the interpreter (a hosted model downstream) is told the field reaches it and where it entered.
        let c2 = CanvasChecks.run(g, ctx).filter { $0.check == "C2" && $0.message.hasPrefix("Field filer_ssn") }
        let downstream = try XCTUnwrap(c2.first { $0.blocks == ["interpreter"] })
        XCTAssertTrue(downstream.message.hasPrefix("Field filer_ssn (restricted: agent matcher marks it restricted; it enters at matcher) reaches interpreter on claude-haiku-4-5:"), downstream.message)
        XCTAssertEqual(downstream.severity, .error)
        // Before LAB-2802 only the matcher's own block was checked: the downstream model was missed.
        XCTAssertTrue(c2.contains { $0.blocks == ["interpreter"] })
        // Nothing changes for Acme as shipped (no fields).
        XCTAssertTrue(FieldTrace.trace(g, CheckContext.load(project: Self.reference)).isEmpty)
        try (c2.map(\.message).joined(separator: "\n") + "\n").write(to: Self.out.appendingPathComponent("polish-field-trace.txt"), atomically: true, encoding: .utf8)
    }

    func testFieldsAreEditedOnAnIntentAndOnAnAgentAndTheChecksReadThem() throws {
        let p = try acmeCopy("fields-edit")
        var board = try IntakeBoard.load(p)
        try board.setField(intent: "reg_change_assess", "filer_ssn", class: "restricted")
        try board.setField(intent: "reg_change_assess", "docket_number", class: nil)
        XCTAssertEqual(board.fields(ofIntent: "reg_change_assess"), ["filer_ssn": "restricted", "docket_number": ""])
        XCTAssertThrowsError(try board.setField(intent: "reg_change_assess", "x", class: "secret")) { XCTAssertTrue($0.localizedDescription.contains("not one of")) }
        XCTAssertThrowsError(try board.setField(intent: "no_such_intent", "x", class: nil))
        try board.setField(intent: "reg_change_assess", "docket_number", class: nil, remove: true)
        _ = try board.save()
        XCTAssertEqual(DataFields.read(SystemProjectChecks.read(p, "intake/intents.json")?["intents"]?.array.first { $0["id"]?.string == "reg_change_assess" }?["fields"]),
                       ["filer_ssn": "restricted"])
        var ab = try AgentBuilder.load(p, agent: "warrant-writer")
        try ab.setField("filer_ssn", class: nil)
        try ab.setField("reviewer_notes", class: "confidential")
        XCTAssertThrowsError(try ab.setField("", class: nil))
        XCTAssertEqual(ab.fields, ["filer_ssn": "", "reviewer_notes": "confidential"])
        _ = try ab.save()
        let ctx = CheckContext.load(project: p)
        XCTAssertEqual(ctx.agents["warrant-writer"]?.fields, ["filer_ssn": "", "reviewer_notes": "confidential"])
        let g = try RecipeCodec().load(URL(fileURLWithPath: p + "/recipes/docket-change-to-action.yaml")).graph
        let msgs = CanvasChecks.run(g, ctx).filter { $0.check == "C2" }.map(\.message)
        XCTAssertTrue(msgs.contains { $0.hasPrefix("Field filer_ssn (restricted: an intent routed here marks it restricted) reaches interpreter") }, msgs.joined(separator: "\n"))
        XCTAssertTrue(msgs.contains { $0.hasPrefix("Field reviewer_notes (confidential: agent warrant-writer marks it confidential) reaches interpreter") })
    }

    // MARK: LAB-2802 · 4 · a port-type rename rewrites every reference

    func testRenamingAPortTypeInUseRewritesEveryReferenceAndUndoesAsOneStep() throws {
        let p = try acmeCopy("rename")
        let t = ProjectTypes(portTypes: [ProjectPortType(id: "summary", carries: "a summary"), ProjectPortType(id: "memo", carries: "a memo", widensTo: ["summary"])],
                             agentTypes: [ProjectAgentType(id: "summariser", name: "Summariser", kind: .lm, takes: [NamedPortDecl("document", .document)],
                                                           gives: [NamedPortDecl("summary", PortType("summary"))])])
        try t.save(project: p)
        // Written the way the project's own files are (expanded JSON, two-space indent), so bytes can be compared.
        try """
        {
          "id": "uses-summary",
          "stages": [
            {
              "id": "s",
              "inputs": [
                {
                  "name": "m",
                  "type": "summary"
                }
              ],
              "note": "summary stays a word here"
            }
          ]
        }

        """.write(toFile: p + "/recipes/zz-uses-summary.yaml", atomically: true, encoding: .utf8)
        var ww = try XCTUnwrap(SystemProjectChecks.read(p, "agents/warrant-writer.yaml"))
        ww = ww.setting(["ports": .object(["outputs": .array([.object(["name": "summary", "type": "summary"])])])])
        try BuildPlaceFiles.write(ww, project: p, rel: "agents/warrant-writer.yaml")
        _ = try ProjectManifest.refresh(project: p, paths: ["types.yaml", "recipes/zz-uses-summary.yaml", "agents/warrant-writer.yaml"])
        let files = ["types.yaml", "recipes/zz-uses-summary.yaml", "agents/warrant-writer.yaml", "data/MANIFEST.yaml", "recipes/docket-change-to-action.yaml"]
        func bytes() -> [String: Data] { Dictionary(uniqueKeysWithValues: files.map { ($0, FileManager.default.contents(atPath: p + "/" + $0) ?? Data()) }) }
        let before = bytes()
        let manifestBefore = Set(ProjectManifest.check(p).problems.map(\.message))
        // Refusals.
        XCTAssertThrowsError(try ProjectTypes.renamePortType("summary", to: "document", in: t, project: p)) { XCTAssertTrue($0.localizedDescription.contains("built-in")) }
        XCTAssertThrowsError(try ProjectTypes.renamePortType("summary", to: "memo", in: t, project: p)) { XCTAssertTrue($0.localizedDescription.contains("already exists")) }
        XCTAssertThrowsError(try ProjectTypes.renamePortType("nothing", to: "x", in: t, project: p))
        XCTAssertThrowsError(try ProjectTypes.renamePortType("summary", to: "precis", in: t, project: Self.reference)) { XCTAssertTrue($0.localizedDescription.contains("read-only")) }
        XCTAssertEqual(bytes(), before, "a refusal writes nothing")

        let (renamed, r) = try ProjectTypes.renamePortType("summary", to: "precis", in: t, project: p)
        XCTAssertEqual(r.changedFiles, ["agents/warrant-writer.yaml", "recipes/zz-uses-summary.yaml", "types.yaml"])
        XCTAssertEqual(r.rewrote.sorted(), ["agent type summariser (port summary)", "agents/warrant-writer.yaml (port summary)", "port type memo widens to it", "recipes/zz-uses-summary.yaml (port m)"])
        let disk = ProjectTypes.load(project: p)
        XCTAssertEqual(disk, renamed)
        XCTAssertEqual(disk.portTypes.map(\.id), ["precis", "memo"])
        XCTAssertEqual(disk.portTypes[1].widensTo, ["precis"])
        XCTAssertEqual(disk.agentTypes[0].gives[0].decl.type, PortType("precis"))
        XCTAssertEqual(disk.uses(ofPortType: "summary", project: p), [], "nothing names the old id")
        XCTAssertEqual(disk.uses(ofPortType: "precis", project: p).count, 4)
        // Only the types changed: names, other keys and the word "summary" elsewhere are kept byte for byte.
        let rec = try String(contentsOfFile: p + "/recipes/zz-uses-summary.yaml", encoding: .utf8)
        XCTAssertEqual(rec.replacingOccurrences(of: "\"precis\"", with: "\"summary\""), String(decoding: before["recipes/zz-uses-summary.yaml"]!, as: UTF8.self))
        XCTAssertTrue(rec.contains("summary stays a word here"))
        XCTAssertEqual(FileManager.default.contents(atPath: p + "/recipes/docket-change-to-action.yaml"), before["recipes/docket-change-to-action.yaml"], "untouched files stay")
        XCTAssertEqual(manifestBefore, [], "the copy's manifest is clean before")
        XCTAssertEqual(Set(ProjectManifest.check(p).problems.map(\.message)), manifestBefore, "the manifest follows the rewritten files")
        // R0 in the project scope: the renamed type is known, the old one is not referenced.
        let ctx = CheckContext.load(project: p, place: .design)
        XCTAssertTrue(ctx.portTypes.run { PortType("precis").isRegistered })
        // Undo: every file as it was, in one step.
        try ProjectTypes.undo(r, project: p)
        XCTAssertEqual(bytes(), before)
        XCTAssertEqual(ProjectTypes.load(project: p), t)
    }

    // MARK: LAB-2803 · 1 · collected labels feed a training job

    func testCollectedLabelsArePlacedOnTheTrainingPairsAndHeldOutDocketsKeepTheTeachersLabel() throws {
        let sp = try SystemProject.load(Self.reference)
        let e = EmulatorEngine(project: sp, stateDir: nil)
        func addCase(_ id: String, _ ref: String) { e.cases.append(.object(["id": .string(id), "attachments": .array([.object(["kind": "docket_pair", "ref": .string(ref)])])])) }
        addCase("c1", "FERC-A"); addCase("c2", "NERC-B"); addCase("c3", "FERC-C"); addCase("c5", "FERC-D")
        let pairs = [MatcherPair(docket: "FERC-A", old: "a", new: "b", label: "material"), MatcherPair(docket: "FERC-A", old: "c", new: "c", label: "equivalent"),
                     MatcherPair(docket: "NERC-B", old: "d", new: "e", label: "material"), MatcherPair(docket: "FERC-D", old: "f", new: "f", label: "equivalent")]
        func label(_ c: String, _ text: String) -> LabellingQueue.Label { LabellingQueue.Label(caseId: c, answer: "label", label: text, by: "x", at: "t") }
        let (out, use) = LabelsSource.apply([label("c1", "equivalent: the deadline did not move"), label("c2", "unrelated"), label("c3", "looks fine"),
                                             label("c4", "material"), label("c5", "material: a new duty")], to: pairs, engine: e, heldOut: ["NERC"])
        XCTAssertEqual(out.map(\.label), ["equivalent", "equivalent", "material", "equivalent"], "only the training docket's material pair is relabelled")
        XCTAssertEqual(use.read, 5)
        XCTAssertEqual(use.joined, 1)
        XCTAssertEqual(use.relabelled, 1)
        XCTAssertEqual(use.heldOut, 1, "the exam keeps the teacher's label")
        XCTAssertEqual(use.notJoined, ["case c3: no matcher class in “looks fine”", "case c4: not in this emulator", "case c5: the teacher found no material change in FERC-D"])
        XCTAssertEqual(use.line, "5 labels read · 1 joined (1 pair relabelled) · 1 on held-out dockets · 3 not joined")
        XCTAssertEqual(LabelsSource.matcherClass("Not material: same text"), "equivalent")
        XCTAssertEqual(LabelsSource.matcherClass("material"), "material")
        XCTAssertNil(LabelsSource.matcherClass("materially fine"))
    }

    func testTrainsPipelineReadsTheLabelsFileAsADatasetSource() throws {
        let p = try acmeCopy("labels")
        let sp = try SystemProject.load(p, readOnly: false)
        let e = EmulatorEngine(project: sp, stateDir: nil)
        XCTAssertFalse(TrainingPipeline.load(project: p).datasets.contains { $0.kind == .labels }, "no labels yet: the pipeline is as before")
        var body = try XCTUnwrap(sp.requests.first { $0["id"]?.string == "r02" })
        if case .object(var o) = body { o["expected"] = nil; o["teaches"] = nil; body = .object(o) }
        let cid = try XCTUnwrap(e.call("POST", "/intake", body)["case_id"]?.string)
        _ = e.call("POST", "/cases/\(cid)/run")
        _ = e.call("POST", "/cases/\(cid)/decision", .object(["decision": "correct", "reviewer": "rev-acme-regaff"]))
        let q = LabellingQueue.load(project: p)
        let item = try XCTUnwrap(q.items(cases: e.call("GET", "/cases")["cases"]?.array ?? [], work: e.call("GET", "/record/work")["work"]?.array ?? []).first)
        let team = try XCTUnwrap(TeamRegistry.load(project: p))
        try q.record(project: p, item: item, answer: "label", label: "unrelated: a different duty", by: try XCTUnwrap(team.role("owning-reviewer")?.people.first), readOnly: false)
        let pl = TrainingPipeline.load(project: p)
        let ds = try XCTUnwrap(pl.datasets.first { $0.kind == .labels })
        XCTAssertEqual(ds.name, "train/labelling/label-next-labels.jsonl")
        XCTAssertEqual(ds.items, 1)
        XCTAssertEqual(ds.dataClass, "confidential")
        XCTAssertNotNil(ds.version)
        XCTAssertEqual(pl.boundaryProblems().count, 0, "a confidential source in this Mac's zone is inside the data boundary (C17)")
        // Saved and loaded again, the source keeps reading the file.
        try pl.save(project: p)
        XCTAssertEqual(TrainingPipeline.load(project: p).datasets.first { $0.kind == .labels }?.items, 1)
        // The run reads it: the label is read and accounted for.
        let res = PipelineRunner.run(TrainingPipeline.load(project: p), project: p, engine: e)
        let use = try XCTUnwrap(res.labels, res.line)
        XCTAssertEqual(use.read, 1)
        XCTAssertEqual(use.joined + use.heldOut + use.notJoined.count, 1)
        XCTAssertTrue(res.line.contains("1 label read"), res.line)
        try (res.line + "\n" + use.notJoined.joined(separator: "\n") + "\n").write(to: Self.out.appendingPathComponent("polish-train-labels.txt"), atomically: true, encoding: .utf8)
    }

    // MARK: LAB-2803 · 2 · connector field mappings per routed system

    func testARoutedWriteKeepsAFieldMappingPerSystem() throws {
        let p = try acmeCopy("connectors")
        var d = ConnectorDesign.load(project: p)
        let w = try XCTUnwrap(d.writes.first { $0.id == "document-to-record/record_write" })
        XCTAssertEqual(w.allSystems, ["contract-register", "erp", "vendor-risk"])
        XCTAssertEqual(d.connectors(serving: w).map(\.system), ["contract-register", "erp", "vendor-risk"])
        XCTAssertFalse(d.isMapped(w))
        let cr = try d.addConnector(system: "contract-register", kind: "records")
        let erp = try d.addConnector(system: "erp", kind: "erp")
        try d.map(write: w.id, field: "document", to: "document_ref", on: cr)
        try d.map(write: w.id, field: "doc_type", to: "record_type", on: cr)
        try d.map(write: w.id, field: "reviewer", to: "approver", on: erp)
        XCTAssertEqual(d.connector(cr)?.mapping(for: w.id).map { "\($0.0)=\($0.1)" }, ["document_ref=document", "record_type=doc_type"])
        XCTAssertEqual(d.connector(erp)?.mapping(for: w.id).map { "\($0.0)=\($0.1)" }, ["approver=reviewer"], "each system keeps its own mapping")
        XCTAssertFalse(d.isMapped(w), "vendor-risk is still a stand-in")
        let g = d.graph()
        XCTAssertEqual(g.wires.filter { $0.id.hasPrefix("maps:\(w.id)@") }.map { $0.properties["chip"]?.string ?? "" },
                       ["contract-register: 2 of 5 fields", "erp: 1 of 5 fields", "vendor-risk: stand-in"])
        let vr = try d.addConnector(system: "vendor-risk", kind: "records")
        try d.mapSameNames(write: w.id, on: vr)
        try d.map(write: w.id, field: "document", to: "document_ref", on: vr)
        XCTAssertTrue(d.isMapped(w))
        // A mapping onto a system the write does not name is refused.
        let other = try XCTUnwrap(d.writes.first { !$0.allSystems.contains("erp") })
        XCTAssertThrowsError(try d.map(write: other.id, field: other.fields.first ?? "x", to: "approver", on: erp))
        try d.save(project: p)
        let back = ConnectorDesign.load(project: p)
        XCTAssertEqual(back.connectors(serving: w).map { $0.mapping(for: w.id).count }, [2, 1, 1])
        XCTAssertTrue(back.isMapped(w))
        // A single-system write keeps its one wire id.
        XCTAssertTrue(back.graph().wires.contains { $0.id == "maps:\(other.id)" })
    }

    // MARK: LAB-2803 · 3 · the write block's route, edited on the canvas

    func testAWriteBlocksRouteIsEditedAsUndoStepsAndSavedInPlace() throws {
        let p = try acmeCopy("route")
        let url = URL(fileURLWithPath: p + "/recipes/document-to-record.yaml")
        let original = try Data(contentsOf: url)
        let (g, l) = try RecipeCodec().load(url)
        let ed = GraphEditor(graph: g, layout: l)
        let id: BlockID = "record_write"
        XCTAssertEqual(GraphEditor.writeRoute(try XCTUnwrap(ed.graph.block(id)))?.systems.map(\.value), ["contract", "invoice", "soc2"])
        try ed.setWriteRouteSystem(id, value: "nda", system: "contract-register")
        try ed.setWriteRouteSystem(id, value: "invoice", system: "erp-eu")
        XCTAssertEqual(ed.graph.block(id)?.sub, "routed: contract-register · erp-eu · vendor-risk", "each system once")
        try ed.setWriteRouteBy(id, "attachments.0.kind")
        XCTAssertThrowsError(try ed.setWriteRouteBy(id, " "))
        XCTAssertThrowsError(try ed.setWriteRouteSystem(id, value: "x", system: " "))
        let r = try XCTUnwrap(GraphEditor.writeRoute(try XCTUnwrap(ed.graph.block(id))))
        XCTAssertEqual(r.by, "attachments.0.kind")
        XCTAssertEqual(r.systems.map { "\($0.value)=\($0.system)" }, ["contract=contract-register", "invoice=erp-eu", "nda=contract-register", "soc2=vendor-risk"])
        // Saved in place: only the route changed.
        let saved = try RecipeCodec().file(from: ed.graph, preserving: original)
        let json = try XCTUnwrap(try JSONValue(data: saved)["writes"]?.array.first)
        XCTAssertEqual(json["route"]?["systems"]?["nda"]?.string, "contract-register")
        XCTAssertEqual(json["key"]?.string, "{case.id}:{attachments.0.doc_type}")
        XCTAssertEqual(StandIns.systems(ofWrite: json), ["contract-register", "erp-eu", "vendor-risk"])
        // Undo: one step per change.
        ed.undo(); ed.undo(); ed.undo()
        XCTAssertEqual(try RecipeCodec().file(from: ed.graph, preserving: original), original, "three undos give the file back byte for byte")
        // The last value goes only while the write names a system of its own.
        try ed.setWriteRouteSystem(id, value: "contract", system: nil)
        try ed.setWriteRouteSystem(id, value: "invoice", system: nil)
        XCTAssertThrowsError(try ed.setWriteRouteSystem(id, value: "soc2", system: nil)) { XCTAssertTrue($0.localizedDescription.contains("write nowhere")) }
        try ed.setWriteSystem(id, "records")
        try ed.setWriteRouteSystem(id, value: "soc2", system: nil)
        XCTAssertNil(ed.graph.block(id)?.properties["route"])
        XCTAssertEqual(ed.graph.block(id)?.sub, "records")
    }

    // MARK: LAB-2803 · 4 · a connected target's real exam is evidence for the exam gate

    func testAConnectedTargetsRealExamOpensTheExamGateThroughTheEvidencePath() throws {
        let refHash = F9Batch1Tests.fingerprint(Self.reference)
        let wb = try HeadlessWorkbench(project: Self.reference, store: RunStore(base: tmp + "/runs", key: "t"))
        let remote = EmulatorEngine(project: try SystemProject.load(Self.reference), stateDir: nil)
        let client = SystemClient(StudioSystem(id: "t", name: "staging", baseURL: "https://acme.example.test", placement: "hosted (staging)"))
        // A stand-in target: the second engine answers, and says it ran in real mode (as a connected runtime would).
        var mode: String? = "real"
        client.transport = { r in
            let path = String(r.url!.absoluteString.dropFirst("https://acme.example.test".count))
            var out = remote.call(r.httpMethod ?? "GET", path, r.httpBody.flatMap { try? JSONValue(data: $0) })
            if path.hasPrefix("/evals/") {
                out = out.setting(["mode": mode.map(JSONValue.string) ?? .null, "metrics": .object(["docket_f1": .object(["k": 190, "n": 200, "rate": 0.95])])])
            }
            return (200, Data(out.text.utf8))
        }
        // Before: the exam gate is closed for dockets (no exam has run).
        XCTAssertTrue(wb.package().json["gates"]?["exam"]?["reasons"]?.array.contains { $0.string == "dockets: no exam has run" } ?? false)
        // In-process (mock) and an unstated mode: no evidence.
        XCTAssertEqual(wb.exam(set: "dockets").json["evidence"], .null)
        wb.target = client
        mode = nil
        XCTAssertEqual(wb.exam(set: "dockets").json["evidence"], .null, "a connected runtime that does not say real is not assumed real")
        XCTAssertTrue(wb.evidence.isEmpty)
        mode = "real"
        let exam = wb.exam(set: "dockets")
        XCTAssertEqual(exam.json["evidence"]?.string, "dockets · real · connected · staging · https://acme.example.test")
        XCTAssertEqual(wb.evidence.count, 1)
        XCTAssertTrue(wb.evidence[0].isReal)
        let gate = try XCTUnwrap(wb.package().json["gates"]?["exam"])
        XCTAssertTrue(gate["passes"]?.array.contains { $0.string == "dockets passed in real mode · connected · staging · https://acme.example.test" } ?? false, gate.text)
        XCTAssertFalse(gate["reasons"]?.array.contains { ($0.string ?? "").hasPrefix("dockets") } ?? true, gate.text)
        // Run again: replaced, not stacked.
        _ = wb.exam(set: "dockets")
        XCTAssertEqual(wb.evidence.count, 1)
        try (gate.text + "\n").write(to: Self.out.appendingPathComponent("polish-exam-evidence.txt"), atomically: true, encoding: .utf8)
        XCTAssertEqual(F9Batch1Tests.fingerprint(Self.reference), refHash, "nothing written to the reference")
    }
}
