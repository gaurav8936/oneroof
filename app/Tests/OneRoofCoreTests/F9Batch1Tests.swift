import XCTest
import CryptoKit
@testable import OneRoofCore

/// LAB-2633 · LAB-2634 · LAB-2649 · LAB-2650 · V2 F9 batch 1 · the models under the team workbench (every Acme gate names
/// a role card; edits write team.yaml, the register and the manifest; C16 caps the dials), the labelling queue (a review
/// correction reaches Train's label-next block), the run replay (a finished run's path from its record) and the dataset
/// board (a Finder drop adds a sample and the manifest check stays green; the reference is read-only). Every write goes to
/// a copy of the reference; the reference is hashed before and after.
final class F9Batch1Tests: XCTestCase {
    static var reference: String { ReferenceManifestTests.reference }
    var tmp = ""

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("f9b1-\(UUID().uuidString.prefix(8))").path
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    /// A byte-for-byte copy (system.yaml keeps `read_only`, so its manifest hash still holds); the tests pass
    /// `readOnly: false` to the loaders, the way the app treats a project of the person's own.
    func acmeCopy() throws -> String {
        let p = tmp + "/acme-\(UUID().uuidString.prefix(6))"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        try? FileManager.default.removeItem(atPath: p + "/emulator-state")
        return p
    }

    /// One hash over every file of the reference (what "the reference is never written" checks).
    static func fingerprint(_ root: String) -> String {
        var h = SHA256()
        for rel in SystemProjectChecks.allFiles(root) {
            h.update(data: Data(rel.utf8))
            h.update(data: FileManager.default.contents(atPath: (root as NSString).appendingPathComponent(rel)) ?? Data())
        }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Team (LAB-2633)

    func testEveryAcmeGateNamesARoleCardAndC8Passes() throws {
        let d = TeamDesign.load(project: Self.reference)
        XCTAssertTrue(d.readOnly)
        XCTAssertFalse(d.gates.isEmpty)
        for g in d.gates {
            XCTAssertNotNil(g.card, "\(g.id) asks “\(g.names)”")
            XCTAssertNil(g.person, "\(g.id) names a role card, not a person")
        }
        XCTAssertEqual(Set(d.gates.map(\.recipe)), ["docket-change-to-action", "document-to-record", "obligation-lookup"])
        XCTAssertEqual(d.problems, [])
        let report = ProjectCheck.run(project: Self.reference)
        XCTAssertEqual(report.all.filter { $0.check == "C8" }.map(\.message), [], "C8 on every recipe of Acme 2015")
        XCTAssertEqual(report.teamProblems, [])
        // On the canvas: one wire per gate, into the card it names.
        let g = d.graph()
        for gate in d.gates {
            let w = try XCTUnwrap(g.wires.first { $0.from.block == gate.blockId }, gate.id)
            XCTAssertEqual(w.to.block, TeamDesign.cardBlock(gate.card!))
        }
        XCTAssertEqual(g.frames.filter { $0.id.hasPrefix("card:") }.count, d.registry.roles.count)
        let field = try XCTUnwrap(g.frame(TeamDesign.cardFrame("field-owner")))
        XCTAssertTrue(field.properties["title"]?.string?.contains("APPROVES ≤ 25000 INVOICE_USD") == true, field.properties["title"]?.string ?? "")
        XCTAssertEqual(field.members.count, 1 + 3, "the card's own block and its three people")
    }

    func testTheTeamFileRoundTripsByteForByte() throws {
        let d = TeamDesign.load(project: Self.reference)
        let disk = try String(contentsOfFile: Self.reference + "/team.yaml", encoding: .utf8)
        XCTAssertEqual(d.text, disk)
        XCTAssertEqual(try TeamRegistry.parse(try JSONValue(data: Data(d.text.utf8))), d.registry)
    }

    func testTeamEditsWriteTheTeamTheRegisterAndTheManifestOnACopy() throws {
        let before = Self.fingerprint(Self.reference)
        let p = try acmeCopy()
        var d = TeamDesign.load(project: p, readOnly: false)
        let id = try d.addPerson(name: "Treasury analyst", to: "field-owner", queue: "treasury")
        try d.setLimit("field-owner", kind: "invoice_usd", to: 20_000)
        try d.move("rev-acme-ciso", from: "field-owner", to: "escalation")
        let written = try d.save(project: p)
        XCTAssertEqual(written, ["team.yaml", "data/register/reviewers.json"])

        let back = try XCTUnwrap(TeamRegistry.load(project: p))
        XCTAssertEqual(back.role("field-owner")?.people, ["rev-acme-ap", "rev-acme-procurement", id])
        XCTAssertEqual(back.role("field-owner")?.approvalLimits["invoice_usd"], 20_000)
        XCTAssertTrue(back.role("escalation")?.people.contains("rev-acme-ciso") == true)
        XCTAssertEqual(back.person("rev-acme-ciso")?.role, "escalation")
        let reg = SystemProjectChecks.read(p, "data/register/reviewers.json")?["reviewers"]?.array ?? []
        XCTAssertEqual(reg, back.reviewersRegister, "the register is rebuilt from the team")
        XCTAssertEqual(reg.last?["queue_slug"]?.string, "treasury")
        XCTAssertEqual(reg.first { $0["id"]?.string == "rev-acme-ciso" }?["role"]?.string, "escalation")

        let m = SystemProjectChecks.checkManifest(p)
        XCTAssertTrue(m.ok, m.problems.map { "\($0.file): \($0.message)" }.joined(separator: "\n"))
        let r = ProjectCheck.run(project: p)
        XCTAssertEqual(r.all.filter { ["C8", "C16"].contains($0.check) }.map(\.message), [])
        XCTAssertEqual(r.teamProblems, [])
        // A save with nothing changed writes nothing.
        XCTAssertEqual(try TeamDesign.load(project: p, readOnly: false).save(project: p), [])
        XCTAssertEqual(Self.fingerprint(Self.reference), before, "the reference is never written")
    }

    func testTheDialsAndTheCardsRefuseWithTheChecksReasons() throws {
        let p = try acmeCopy()
        var d = TeamDesign.load(project: p, readOnly: false)
        XCTAssertEqual(d.customerLimits["invoice_usd"], 25_000)
        XCTAssertEqual(d.limitKinds(for: "field-owner"), ["invoice_usd"])
        XCTAssertThrowsError(try d.setLimit("field-owner", kind: "invoice_usd", to: 30_000)) { e in
            let m = (e as? LocalizedError)?.errorDescription ?? ""
            XCTAssertTrue(m.hasPrefix("C16 refuses") && m.contains("30000") && m.contains("25000"), m)
        }
        XCTAssertEqual(d.card("field-owner")?.approvalLimits["invoice_usd"], 25_000, "a refused dial changes nothing")
        try d.setLimit("escalation", kind: "invoice_usd", to: 25_000)
        XCTAssertThrowsError(try d.removeCard("owning-reviewer")) { e in XCTAssertTrue("\(e.localizedDescription)".contains("C8 would fail")) }
        let alone = try d.addCard(name: "Treasury")
        let pid = try d.addPerson(name: "Cash manager", to: alone)
        XCTAssertThrowsError(try d.unseat(pid, from: alone)) { e in XCTAssertTrue(e.localizedDescription.contains("no role card")) }
        try d.seat(pid, in: "field-owner")
        try d.unseat(pid, from: alone)
        try d.removeCard(alone)
        XCTAssertThrowsError(try d.removePerson("rev-acme-gc-reg")) { e in XCTAssertTrue(e.localizedDescription.contains("escalate")) }
        XCTAssertEqual(d.problems, [])
    }

    func testTheReferenceRefusesTeamChanges() throws {
        var d = TeamDesign.load(project: Self.reference)
        XCTAssertThrowsError(try d.addCard(name: "x")) { e in XCTAssertTrue(e.localizedDescription.contains("read-only")) }
        XCTAssertThrowsError(try d.save(project: Self.reference))
    }

    // MARK: Labelling queue (LAB-2634)

    /// The reference's emulator with r01 and r02 taken in and run to their review gates.
    func engineWithTwoCasesAtReview(_ p: String) throws -> (EmulatorEngine, [String]) {
        let sp = try SystemProject.load(p, readOnly: false)
        let e = EmulatorEngine(project: sp, stateDir: nil)
        var ids: [String] = []
        for r in ["r01", "r02"] {
            var body = try XCTUnwrap(sp.requests.first { $0["id"]?.string == r })
            if case .object(var o) = body { o["expected"] = nil; o["teaches"] = nil; body = .object(o) }
            let cid = try XCTUnwrap(e.call("POST", "/intake", body)["case_id"]?.string, r)
            _ = e.call("POST", "/cases/\(cid)/run")
            ids.append(cid)
        }
        return (e, ids)
    }

    func testAReviewCorrectionReachesTrainsLabelNextBlock() throws {
        let p = try acmeCopy()
        let (e, ids) = try engineWithTwoCasesAtReview(p)
        let q = LabellingQueue.load(project: p)
        XCTAssertEqual(q.who, "owning-reviewer", "the card the review gates name labels by default")
        func record() -> ([JSONValue], [JSONValue]) { (e.call("GET", "/cases")["cases"]?.array ?? [], e.call("GET", "/record/work")["work"]?.array ?? []) }
        let (c0, w0) = record()
        let waiting = q.items(cases: c0, work: w0)
        let waitingSignals: [LabellingQueue.Signal] = waiting.map(\.signal)
        XCTAssertTrue(waitingSignals.allSatisfy { s in s == .needsReview || s == .withPerson }, "\(waiting)")
        let n0 = LabellingQueue.labelNext(project: p, cases: c0, work: w0)

        // A reviewer corrects r02 at its review gate.
        let body: JSONValue = .object(["decision": .string("correct"), "reviewer": .string("rev-acme-regaff"), "note": .string("the guard's 75 days is right")])
        let res = e.call("POST", "/cases/\(ids[1])/decision", body)
        XCTAssertEqual(res["state"]?.string, "corrected", res.text)
        let (c1, w1) = record()
        let items = q.items(cases: c1, work: w1)
        XCTAssertEqual(items.first?.caseId, ids[1], "a correction is labelled first")
        XCTAssertEqual(items.first?.signal, .corrected)
        XCTAssertEqual(items.first?.why, "a person corrected it")
        let n1 = LabellingQueue.labelNext(project: p, cases: c1, work: w1)
        XCTAssertGreaterThanOrEqual(n1, 1)
        XCTAssertGreaterThanOrEqual(n1, n0)

        // Train's pipeline counts it in its label-next block (what the app passes to TrainingPipeline.load).
        let pipe = TrainingPipeline.load(project: p, labelNext: n1)
        XCTAssertEqual(pipe.datasets.first { $0.kind == .labelNext }?.items, n1)
        let block = try XCTUnwrap(pipe.graph().block("data.label_next"))
        XCTAssertEqual(block.kind, .person)
        XCTAssertTrue(block.sub?.contains("disagreements first") == true || block.sub?.contains("\(n1)") == true, block.sub ?? "")

        // The queue's own canvas: the correction lights the corrections signal and `label` goes to Train.
        let g = q.graph(items: items, team: TeamRegistry.load(project: p))
        XCTAssertEqual(g.block(LabellingQueue.queueBlock)?.kind, .gate)
        XCTAssertEqual(g.block(LabellingQueue.queueBlock)?.ports.outputs.map(\.name), ["label", "skip", "unsure"])
        XCTAssertEqual(g.wires.first { $0.id == "w.answer.label" }?.to.block, "train")
        XCTAssertTrue(g.block("signal.corrected")?.sub?.hasPrefix("1 now") == true, g.block("signal.corrected")?.sub ?? "")
        XCTAssertTrue(g.block("train")?.sub?.contains("\(n1) items") == true)

        // Saved: the design and the queue as fed (ids, not text), and the manifest stays green.
        XCTAssertEqual(try q.save(project: p, items: items, readOnly: false), ["train/labelling/label-next.yaml", "train/labelling/label-next.jsonl"])
        let fed = SystemProjectChecks.readLines(p, "train/labelling/label-next.jsonl")
        XCTAssertEqual(fed.first?["case_id"]?.string, ids[1])
        XCTAssertEqual(fed.first?["signal"]?.string, "corrected")
        XCTAssertNil(fed.first?["text"], "the case text stays in the record")
        let m = SystemProjectChecks.checkManifest(p)
        XCTAssertTrue(m.ok, m.problems.map { "\($0.file): \($0.message)" }.joined(separator: "\n"))
        XCTAssertEqual(LabellingQueue.load(project: p), q)
    }

    func testTheQueueOrderSignalsAndProblems() throws {
        let cases: [JSONValue] = [
            .object(["id": "C-1", "state": "needs_review", "recipe": "docket-change-to-action"]),
            .object(["id": "C-2", "state": "rejected", "recipe": "document-to-record"]),
            .object(["id": "C-3", "state": "corrected", "recipe": "docket-change-to-action"]),
            .object(["id": "C-4", "state": "with_person"]),
            .object(["id": "C-5", "state": "routed", "recipe": "docket-change-to-action"]),
        ]
        let work: [JSONValue] = [.object(["case_id": "C-2", "kind": "review.decision", "result": "reject"]),
                                 .object(["case_id": "C-3", "kind": "review.decision", "result": "correct"])]
        var q = LabellingQueue(who: "owning-reviewer")
        XCTAssertEqual(q.items(cases: cases, work: work).map(\.caseId), ["C-3", "C-2", "C-4", "C-1"])
        q.move(.needsReview, by: -4)
        XCTAssertEqual(q.items(cases: cases, work: work).map(\.caseId), ["C-1", "C-3", "C-2", "C-4"])
        q.toggle(.withPerson)
        XCTAssertEqual(q.items(cases: cases, work: work).map(\.caseId), ["C-1", "C-3", "C-2"])
        q.toggleSource("docket-change-to-action")
        XCTAssertEqual(q.items(cases: cases, work: work).map(\.caseId), ["C-1", "C-3"])
        q.setBatch(1)
        XCTAssertEqual(q.batch, LabellingQueue.batchRange.lowerBound)

        let team = TeamRegistry.load(project: Self.reference)
        XCTAssertEqual(q.problems(team: team), [])
        q.setAnswer("label", to: "drop")
        XCTAssertTrue(q.problems(team: team).first?.contains("labels would go nowhere") == true)
        q.setAnswer("label", to: "train"); q.setWho("the night shift")
        XCTAssertTrue(q.problems(team: team).first?.contains("C8") == true)
        XCTAssertThrowsError(try LabellingQueue(who: "owning-reviewer").save(project: Self.reference, items: [], readOnly: true))
    }

    // MARK: Run replay (LAB-2649)

    /// A build-and-check run that finished: triage said large, the spec gate approved, the checker failed round 1 with
    /// a reason, round 2 passed, the finish line exited 0.
    static func finishedRun(passed: Bool = true) -> FactoryRun {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ m: Double) -> Date { t0.addingTimeInterval(m * 60) }
        var run = FactoryRun(id: passed ? "run-passed" : "run-failed", recipe: RecipesV2.buildAndCheck,
                             task: FactoryTask(ticket: passed ? "LAB-2424" : "LAB-2453", title: "Rev and up wire directions", doneWhen: "a test per direction", repoPath: "/r"),
                             objectiveId: "o", worktree: "/w", branch: "wt/factory/x", startedAt: t0)
        run.v2!.state.outputs["triage.scope"] = "large"
        run.v2!.state.sendBacks = 1
        run.v2!.state.reasons["check"] = ["no test covers the empty-input case"]
        run.v2!.spans = [StageSpan(stage: "triage", step: "triage", start: at(0), end: at(3)),
                         StageSpan(stage: "build", step: "build", start: at(74), end: at(92)),
                         StageSpan(stage: "check", step: "check", start: at(92), end: at(98), result: "FAIL"),
                         StageSpan(stage: "build", step: "build-2", start: at(98), end: at(109)),
                         StageSpan(stage: "check", step: "check-2", start: at(109), end: at(113), result: passed ? "PASS" : "FAIL")]
        run.v2!.gateSpans = [StageSpan(stage: "spec_gate", step: "spec_gate", start: at(3), end: at(73), result: "approve")]
        run.verdicts["check"] = Verdict(pass: false, reasons: ["no test covers the empty-input case", "the README still names the old flag"])
        run.verdicts["check-2"] = Verdict(pass: passed, reasons: passed ? ["both reasons from round 1 are fixed"] : ["still no empty-input test"])
        run.round = 2
        run.status = passed ? .passed : .failed
        run.finishedAt = at(passed ? 115 : 113)
        run.dollars = 6.10
        if passed { run.finish = FinishResult(command: "swift test", exitCode: 0, outputTail: "… all checks passed", seconds: 120) }
        else { run.outcome = "the checker still says FAIL and no rounds are left" }
        return run
    }

    func testAFinishedRunIsLitStepByStepFromItsRecord() throws {
        let g = try RecipeCodec().graph(from: Data(RecipesV2.buildAndCheck.json.utf8))
        let r = try RunReplay.rehearsal(Self.finishedRun(), graph: g)
        XCTAssertEqual(r.steps.map(\.block), ["intake", "triage", "spec_gate", "build", "check", "build", "check", "finish"])
        XCTAssertEqual(r.steps.map(\.phase), [.intake, .recipe, .gate, .recipe, .recipe, .recipe, .recipe, .recipe])
        XCTAssertEqual(r.steps.map(\.result), ["plan approved", nil, "approve", nil, "FAIL", nil, "PASS", "exit 0"])
        XCTAssertTrue(r.matches)
        XCTAssertNil(r.divergence)
        XCTAssertEqual(r.chip, "LAB-2424 · passed · round 2")
        // Every step after the task took a wire that is on the canvas, by the value the record holds.
        let hops = r.steps.dropFirst().flatMap(\.hops)
        XCTAssertEqual(hops.map { "\($0.from)>\($0.to)" }, ["triage>spec_gate", "spec_gate>build", "build>check", "check>build", "build>check", "check>finish"])
        XCTAssertTrue(hops.allSatisfy(\.onGraph), hops.filter { !$0.onGraph }.map(\.id).joined(separator: ", "))
        XCTAssertEqual(hops[0].value, "large", "triage's wire fired on scope = large")
        XCTAssertEqual(hops[1].value, "approve")
        XCTAssertEqual(hops[3].value, "FAIL")
        XCTAssertTrue(g.wire(hops[3].id)?.isSendBack == true, "the checker's FAIL took the send-back")
        XCTAssertEqual(hops[5].value, "PASS")
        XCTAssertTrue(r.steps[4].output.contains("the README still names the old flag"))
        XCTAssertEqual(r.steps[4].input.hasPrefix("round 1"), true)
        XCTAssertEqual(r.steps[6].input.hasPrefix("round 2"), true)
        XCTAssertEqual(r.notable, "sent back once: no test covers the empty-input case")
        XCTAssertEqual(r.summary.usd, 6.10, accuracy: 1e-9)
        // Lit as the overlay draws it: through step 5 the path so far, at the end the finish line.
        XCTAssertEqual(r.litBlocks(through: 4), ["triage", "spec_gate", "build", "check"])
        XCTAssertTrue(r.litBlocks(through: r.steps.count - 1).contains("finish"))
    }

    func testAFailedRunRingsWhereItWentWrongAndUnfinishedRunsAreRefused() throws {
        let g = try RecipeCodec().graph(from: Data(RecipesV2.buildAndCheck.json.utf8))
        let r = try RunReplay.rehearsal(Self.finishedRun(passed: false), graph: g)
        XCTAssertFalse(r.matches)
        XCTAssertEqual(r.divergence?.step, 7)
        XCTAssertEqual(r.divergence?.block, "check")
        XCTAssertEqual(r.divergence?.message, "the checker still says FAIL and no rounds are left")
        XCTAssertTrue(r.steps[6].diverges)
        XCTAssertEqual(r.steps.last?.block, "check", "no finish line ran")

        var running = Self.finishedRun(); running.status = .running; running.finishedAt = nil
        XCTAssertThrowsError(try RunReplay.rehearsal(running, graph: g)) { e in XCTAssertTrue(e.localizedDescription.contains("In flight")) }
        var v1 = Self.finishedRun(); v1.v2 = nil
        XCTAssertThrowsError(try RunReplay.rehearsal(v1, graph: g)) { e in XCTAssertTrue(e.localizedDescription.contains("v1 run")) }
        let list = RunReplay.replayable([running, v1, Self.finishedRun(), Self.finishedRun(passed: false)], recipe: "build-and-check")
        XCTAssertEqual(list.map(\.id), ["run-passed", "run-failed"], "finished v2 runs only, newest first")
    }

    // MARK: Dataset board (LAB-2650)

    func testTheBoardShowsEveryDatasetFileInItsClassZone() throws {
        let b = DatasetBoard.load(project: Self.reference)
        XCTAssertTrue(b.readOnly)
        let manifest = SystemProjectChecks.read(Self.reference, "data/MANIFEST.yaml")?["files"]?.array ?? []
        let dataset = manifest.filter { DatasetBoard.isDataset($0["path"]?.string ?? "") }
        XCTAssertEqual(b.files.count, dataset.count)
        XCTAssertGreaterThan(b.files.count, 90)
        for z in DataClassZone.allCases {
            XCTAssertEqual(b.files(in: z).count, dataset.filter { $0["class"]?.string == z.rawValue }.count, z.rawValue)
        }
        XCTAssertTrue(b.groups.contains("requests"))
        XCTAssertTrue(b.groups.contains("golden sets"))
        let g = b.graph()
        XCTAssertEqual(g.frames.map(\.id), DataClassZone.allCases.map(\.frameId))
        XCTAssertEqual(g.blocks.filter { $0.id.hasPrefix("file:") }.count, b.files.count)
        XCTAssertTrue(g.blocks.allSatisfy { $0.kind == .data })
        XCTAssertNotNil(g.block("empty:confidential"), "an empty zone is still drawn, to take a drop")
        XCTAssertEqual(Set(b.layout().positions.keys), Set(g.blocks.map(\.id)))
        XCTAssertEqual(b.refusal(zone: .synthetic), "Acme 2015 is read-only: copy it to a project of your own to add samples")
    }

    func testAFinderDropAddsASampleAndTheManifestStaysGreen() throws {
        let before = Self.fingerprint(Self.reference)
        let p = try acmeCopy()
        var b = DatasetBoard.load(project: p, readOnly: false)
        let n = b.files.count
        // Two files "in Finder", outside the project.
        let outside = tmp + "/finder"
        try FileManager.default.createDirectory(atPath: outside, withIntermediateDirectories: true)
        try #"{"id": "r13", "channel": "rest", "text": "What does GO 167 change for our substations?"}"#.write(toFile: outside + "/r13.json", atomically: true, encoding: .utf8)
        try "Invoice INV-2026-0100 · 1,200.00 USD".write(toFile: outside + "/inv-2026-0100.txt", atomically: true, encoding: .utf8)

        let req = try b.add(file: URL(fileURLWithPath: outside + "/r13.json"), zone: .synthetic, now: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(req.path, "data/requests/r13.json")
        XCTAssertEqual(req.dataClass, "synthetic")
        XCTAssertTrue(req.source.hasPrefix("added from Finder (r13.json)"))
        let doc = try b.add(file: URL(fileURLWithPath: outside + "/inv-2026-0100.txt"), zone: .public, group: "invoice")
        XCTAssertEqual(doc.path, "data/documents/invoice/inv-2026-0100.txt")
        XCTAssertEqual(b.files.count, n + 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside + "/r13.json"), "copied, never moved")
        // A second drop of the same name gets -2.
        XCTAssertEqual(try b.add(file: URL(fileURLWithPath: outside + "/r13.json"), zone: .synthetic).path, "data/requests/r13-2.json")

        var m = SystemProjectChecks.checkManifest(p)
        XCTAssertTrue(m.ok, m.problems.map { "\($0.file): \($0.message)" }.joined(separator: "\n"))
        let total = SystemProjectChecks.read(p, "data/MANIFEST.yaml")?["total_bytes"]?.double
        XCTAssertEqual(total.map(Int.init), m.bytes, "total_bytes is written for you")

        // Drag a file to another zone; take one off the board: still green.
        try b.reclassify(doc.path, to: .synthetic)
        XCTAssertEqual(b.files.first { $0.path == doc.path }?.dataClass, "synthetic")
        try b.remove("data/requests/r13-2.json")
        m = SystemProjectChecks.checkManifest(p)
        XCTAssertTrue(m.ok, m.problems.map { "\($0.file): \($0.message)" }.joined(separator: "\n"))
        XCTAssertEqual(b.files.count, n + 2)

        // A reference copy holds public or synthetic data only.
        XCTAssertThrowsError(try b.add(file: URL(fileURLWithPath: outside + "/r13.json"), zone: .confidential)) { e in XCTAssertTrue(e.localizedDescription.contains("§ 5.7")) }
        XCTAssertThrowsError(try b.reclassify(req.path, to: .restricted))
        XCTAssertTrue(SystemProjectChecks.checkManifest(p).ok)
        // The emulator reads the new request after a reload.
        XCTAssertTrue(try SystemProject.load(p, readOnly: false).requests.contains { $0["id"]?.string == "r13" })
        XCTAssertEqual(Self.fingerprint(Self.reference), before, "the reference is never written")
    }

    func testTheReferenceIsReadOnlyAndAProjectOfYourOwnTakesEveryClass() throws {
        let before = Self.fingerprint(Self.reference)
        var b = DatasetBoard.load(project: Self.reference)
        let f = tmp + "/x.csv"
        try "a,b\n1,2\n".write(toFile: f, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try b.add(file: URL(fileURLWithPath: f), zone: .synthetic)) { e in XCTAssertTrue(e.localizedDescription.contains("read-only")) }
        XCTAssertThrowsError(try b.reclassify(b.files[0].path, to: .synthetic))
        XCTAssertThrowsError(try b.remove(b.files[0].path))
        XCTAssertEqual(Self.fingerprint(Self.reference), before)
        XCTAssertTrue(SystemProjectChecks.checkManifest(Self.reference).ok)

        // A project of the person's own (no `reference` key) may hold confidential data; its check allows every class.
        let p = try acmeCopy()
        for rel in ["system.yaml", "data/MANIFEST.yaml"] {
            let path = p + "/" + rel
            let t = try String(contentsOfFile: path, encoding: .utf8).replacingOccurrences(of: "\"reference\": \"acme-2015\",", with: "")
            try t.write(toFile: path, atomically: true, encoding: .utf8)
        }
        try ProjectManifest.refresh(project: p, paths: ["system.yaml"])
        var own = DatasetBoard.load(project: p, readOnly: false)
        XCTAssertEqual(own.allowed, Set(DataClassZone.allCases.map(\.rawValue)))
        let added = try own.add(file: URL(fileURLWithPath: f), zone: .confidential)
        XCTAssertEqual(added.path, "data/samples/x.csv")
        XCTAssertEqual(added.dataClass, "confidential")
        let m = ProjectManifest.check(p)
        XCTAssertTrue(m.ok, m.problems.map { "\($0.file): \($0.message)" }.joined(separator: "\n"))
        XCTAssertFalse(SystemProjectChecks.checkManifest(p).ok, "the reference rule still refuses confidential data")
    }
}
