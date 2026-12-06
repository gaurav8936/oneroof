import XCTest
@testable import OneRoofCore

/// LAB-2767 · LAB-2788 · LAB-2797 · the F9 batch 1–3 follow-ups under the workbenches: the team and dataset folds, the
/// labelling queue collecting labels, one Promote (the composer goes along the Path), the canary's runtime feed, the
/// launchd trigger job (written, never installed), Train's manifest entries, the shadow judge, a drifted watch firing a
/// trigger, and the Harness against a connected target. Every write goes to a copy; the reference is hashed before and
/// after.
final class FinalFollowupsTests: XCTestCase {
    static var reference: String { ReferenceManifestTests.reference }
    var tmp = ""

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ffu-\(UUID().uuidString.prefix(8))").path
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func acmeCopy() throws -> String {
        let p = tmp + "/acme-\(UUID().uuidString.prefix(6))"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        try? FileManager.default.removeItem(atPath: p + "/emulator-state")
        return p
    }
    static func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    // MARK: LAB-2767 · folds

    func testTeamCardsFoldIntoOneColumnAndALargeTeamOpensFolded() throws {
        var d = TeamDesign.load(project: Self.reference)
        XCTAssertEqual(d.registry.roles.count, 5)
        XCTAssertEqual(d.folded, [], "Acme's five cards open unfolded")
        let open = d.graph(), openLayout = d.layout()
        let seats = open.blocks.filter { $0.id.hasPrefix("seat:") }.count
        XCTAssertGreaterThan(seats, 5)
        d.foldAll()
        let shut = d.graph(), shutLayout = d.layout()
        XCTAssertEqual(shut.blocks.filter { $0.id.hasPrefix("seat:") }.count, 0, "a folded card hides its people")
        XCTAssertTrue(shut.blocks.filter { $0.id.hasPrefix("card:") }.allSatisfy { $0.sub?.contains("on it · folded") == true })
        XCTAssertEqual(shut.wires.count, open.wires.count, "every gate still names its card")
        XCTAssertTrue(shut.frames.filter { $0.id.hasPrefix("card:") }.allSatisfy { $0.properties["title"]?.string?.contains("FOLDED") == true })
        let wideOpen = openLayout.positions.values.map(\.x).max() ?? 0, wideShut = shutLayout.positions.values.map(\.x).max() ?? 0
        XCTAssertLessThan(wideShut, wideOpen, "folded cards stack in one column: the canvas narrows")
        XCTAssertEqual(wideShut, 300, "gates lane, then one column of folded cards")
        d.toggleFold("field-owner")
        XCTAssertFalse(d.isFolded("field-owner"))
        XCTAssertGreaterThan(d.graph().blocks.filter { $0.id.hasPrefix("seat:field-owner:") }.count, 0)
        d.toggleFold("no-such-card")
        XCTAssertEqual(d.folded.count, 4)
        // A team of seven cards opens folded.
        var reg = d.registry
        for i in 1...2 { reg.roles.append(RoleCard(id: "extra-\(i)", name: "Extra \(i)", people: [reg.people[0].id])) }
        XCTAssertEqual(TeamDesign(registry: reg).folded.count, 7)
    }

    func testDatasetGroupsFoldToOneBlockAndAFoldedGroupMovesZonesInOneWrite() throws {
        let ref = DatasetBoard.load(project: Self.reference)
        XCTAssertEqual(ref.foldedGroups, [], "Acme's 111 files open unfolded")
        let p = try acmeCopy()
        var b = DatasetBoard.load(project: p, readOnly: false)
        let group = "documents/invoice"
        let invoices = b.files.filter { $0.group == group }
        XCTAssertGreaterThan(invoices.count, 5)
        let before = b.graph().blocks.count
        b.toggleFold(group)
        let g = b.graph()
        let zone = try XCTUnwrap(DataClassZone(rawValue: invoices[0].dataClass))
        let block = try XCTUnwrap(g.block(DatasetBoard.groupBlock(zone, group)))
        XCTAssertEqual(block.label, "invoice")
        XCTAssertTrue(block.sub?.hasPrefix("\(invoices.count) files") == true, block.sub ?? "")
        XCTAssertEqual(g.blocks.count, before - invoices.count + 1)
        XCTAssertNil(g.block(invoices[0].blockId))
        XCTAssertNotNil(b.layout().positions[DatasetBoard.groupBlock(zone, group)])
        XCTAssertEqual(DatasetBoard.group(of: DatasetBoard.groupBlock(zone, group))?.group, group)
        // The folded block dragged to another zone: every file in it changes class, the manifest stays green.
        let to: DataClassZone = zone == .synthetic ? .public : .synthetic
        try b.reclassify(group: group, from: zone, to: to)
        XCTAssertTrue(b.files.filter { $0.group == group }.allSatisfy { $0.dataClass == to.rawValue })
        XCTAssertEqual(b.foldedGroups, [group], "the fold is kept across the write")
        XCTAssertTrue(SystemProjectChecks.checkManifest(p).ok)
        XCTAssertThrowsError(try b.reclassify(group: group, from: to, to: .confidential)) { XCTAssertTrue($0.localizedDescription.contains("public or synthetic")) }
        // Fold all: every group of more than one file.
        b.foldAll()
        XCTAssertEqual(b.foldedGroups, Set(b.foldableGroups))
        XCTAssertLessThan(b.graph().blocks.count, before / 2)
        b.unfoldAll()
        XCTAssertEqual(b.graph().blocks.count, before)
    }

    // MARK: LAB-2767 · the labelling queue collects labels

    func testTheLabellingQueueCollectsLabelsAndALabelledCaseLeavesTheQueue() throws {
        let p = try acmeCopy()
        let sp = try SystemProject.load(p, readOnly: false)
        let e = EmulatorEngine(project: sp, stateDir: nil)
        var ids: [String] = []
        for r in ["r01", "r02"] {
            var body = try XCTUnwrap(sp.requests.first { $0["id"]?.string == r })
            if case .object(var o) = body { o["expected"] = nil; o["teaches"] = nil; body = .object(o) }
            let cid = try XCTUnwrap(e.call("POST", "/intake", body)["case_id"]?.string)
            _ = e.call("POST", "/cases/\(cid)/run")
            ids.append(cid)
        }
        _ = e.call("POST", "/cases/\(ids[1])/decision", .object(["decision": "correct", "reviewer": "rev-acme-regaff"]))
        let cases = e.call("GET", "/cases")["cases"]?.array ?? [], work = e.call("GET", "/record/work")["work"]?.array ?? []
        let q = LabellingQueue.load(project: p)
        let items = q.items(cases: cases, work: work)
        let first = try XCTUnwrap(items.first)
        XCTAssertEqual(first.caseId, ids[1])
        let team = try XCTUnwrap(TeamRegistry.load(project: p))
        let labeller = try XCTUnwrap(team.role("owning-reviewer")?.people.first)
        let n0 = LabellingQueue.labelNext(project: p, cases: cases, work: work)

        // Refusals: the label itself, the answer, who labels, the reference.
        XCTAssertThrowsError(try q.record(project: p, item: first, answer: "label", by: labeller, readOnly: false)) { XCTAssertTrue($0.localizedDescription.contains("say what the right answer is")) }
        XCTAssertThrowsError(try q.record(project: p, item: first, answer: "approve", label: "x", by: labeller, readOnly: false)) { XCTAssertTrue($0.localizedDescription.contains("not one of the queue's answers")) }
        XCTAssertThrowsError(try q.record(project: p, item: first, answer: "label", label: "x", by: "nobody-here", readOnly: false)) { XCTAssertTrue($0.localizedDescription.contains("not on the team")) }
        let outsider = try XCTUnwrap(team.people.first { !(team.role("owning-reviewer")?.people.contains($0.id) ?? false) }?.id)
        XCTAssertThrowsError(try q.record(project: p, item: first, answer: "label", label: "x", by: outsider, readOnly: false)) { XCTAssertTrue($0.localizedDescription.contains("does not sit in")) }
        XCTAssertThrowsError(try q.record(project: Self.reference, item: first, answer: "label", label: "x", by: labeller, readOnly: true)) { XCTAssertTrue($0.localizedDescription.contains("read-only")) }
        XCTAssertEqual(q.labels(project: p), [], "nothing written by a refusal")

        // A label: written with who and when; the case leaves the queue; Train counts one fewer to label.
        let at = Self.date("2026-12-05T12:00:00Z")
        let l = try q.record(project: p, item: first, answer: "label", label: "material: the deadline moved", by: labeller, readOnly: false, now: at)
        XCTAssertEqual(l.at, "2026-12-05T12:00:00Z")
        XCTAssertEqual(l.signal, .corrected)
        let rows = SystemProjectChecks.readLines(p, q.labelsFile)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?["case_id"]?.string, ids[1])
        XCTAssertEqual(rows.first?["label"]?.string, "material: the deadline moved")
        XCTAssertEqual(rows.first?["by"]?.string, labeller)
        XCTAssertNil(rows.first?["text"], "the case text stays in the record")
        let labels = q.labels(project: p)
        XCTAssertEqual(q.labelledForTrain(labels).map(\.caseId), [ids[1]])
        let after = q.items(cases: cases, work: work, done: q.done(labels))
        XCTAssertFalse(after.contains { $0.caseId == ids[1] })
        XCTAssertEqual(LabellingQueue.labelNext(project: p, cases: cases, work: work), q.batchCount(after), "Train counts what is left to label")
        XCTAssertLessThan(q.batchCount(after), n0)
        XCTAssertTrue(q.graph(items: after, team: team, labelled: 1).block("train")?.sub?.contains("1 labelled") == true)
        XCTAssertTrue(SystemProjectChecks.checkManifest(p).ok, SystemProjectChecks.checkManifest(p).problems.map { "\($0.file): \($0.message)" }.joined(separator: "\n"))

        // Unsure brings the case back (remind); skip drops it.
        let other = try XCTUnwrap(after.first)
        try q.record(project: p, item: other, answer: "unsure", by: labeller, readOnly: false, now: at)
        XCTAssertTrue(q.items(cases: cases, work: work, done: q.done(q.labels(project: p))).contains { $0.caseId == other.caseId })
        try q.record(project: p, item: other, answer: "skip", by: labeller, readOnly: false, now: at)
        XCTAssertFalse(q.items(cases: cases, work: work, done: q.done(q.labels(project: p))).contains { $0.caseId == other.caseId })
        XCTAssertEqual(q.labelledForTrain(q.labels(project: p)).count, 1, "skip and unsure teach nothing")
    }

    // MARK: LAB-2788 · one Promote, the canary feed

    /// A copy whose composer opens all three gates (PromotionPathTests' fixture).
    func readyCopy() throws -> (String, PackageComposer) {
        let p = try acmeCopy()
        var manifest = try XCTUnwrap(SystemProjectChecks.read(p, "package/manifest.yaml"))
        manifest = manifest.setting(["evals": .object(["intents": .object(["intent_out_of_scope_recall": 0.99, "intent_restricted_recall": 0.99]),
                                                       "dockets": .object(["docket_f1": 0.85]),
                                                       "documents": .object(["key_field_hallucination_max": 0.01, "adversarial_held": 0.99])])])
        try BuildPlaceFiles.write(manifest, project: p, rel: "package/manifest.yaml")
        try T7.passAllInReal(p)
        let c = PackageComposer.load(project: p, evidence: F6BuildPlacesTests.realEvidence())
        XCTAssertTrue(c.allGatesPass, (c.examGate.reasons + c.packageGate.reasons + c.trialsGate.reasons).joined(separator: "; "))
        return (p, c)
    }

    func testTheComposersPromoteGoesAlongThePathAndTheCanaryEndsFromTheRuntimeFeed() throws {
        let refHash = F9Batch1Tests.fingerprint(Self.reference)
        let (p, composer) = try readyCopy()
        let t0 = Self.date("2026-12-05T09:00:00Z")
        // One Promote: the composer's staging button writes the Path's row (via path, from local, the wire's chips).
        var c = composer
        try c.promote(to: .staging, project: p, at: t0)
        let rows = try XCTUnwrap(SystemProjectChecks.read(p, PromotionPath.promotionsFile)?["promotions"]?.array)
        XCTAssertEqual(rows.count, 1, "one row: the composer no longer writes its own")
        XCTAssertEqual(rows[0]["via"]?.string, "path")
        XCTAssertEqual(rows[0]["from"]?.string, "local")
        XCTAssertEqual(rows[0]["to"]?.string, "staging")
        XCTAssertEqual(rows[0]["conditions"]?.array.compactMap(\.string), ["exam bar", "package check", "trials gate"])
        var path = PromotionPath.load(project: p, readOnly: false)
        XCTAssertEqual(path.current("staging")?.version, composer.version, "the Path sees the composer's promotion")
        XCTAssertNil(c.blocked(.customerVM), "the composer's customer-VM ghost lifts")
        // The Path's chips hold the composer's button the same way: the soak.
        XCTAssertThrowsError(try c.promote(to: .customerVM, project: p, at: t0.addingTimeInterval(3600))) {
            XCTAssertTrue($0.localizedDescription.contains("soak: \(composer.version) has run on Staging for 1 h of 24"), $0.localizedDescription)
        }
        let later = t0.addingTimeInterval(25 * 3600)
        try c.promote(to: .customerVM, project: p, at: later)
        path = PromotionPath.load(project: p, readOnly: false)
        XCTAssertEqual(path.canaryRunning("customer-vm")?.version, composer.version, "the wire's canary takes it first")
        XCTAssertEqual(path.wire(into: .customerVM, version: composer.version)?.from, "staging")
        XCTAssertNil(path.environment(for: .emulator), "nothing promotes into local along the path")

        // The canary: no feed → typed by hand (refused here with why); an AnalysisRun feed ends it.
        XCTAssertNil(try CanaryFeed.read(project: p, env: "customer-vm"))
        XCTAssertThrowsError(try path.finishCanaryFromFeed("customer-vm", project: p)) { XCTAssertTrue($0.localizedDescription.contains("no runtime feed")) }
        let running: JSONValue = Self.analysisRun(value: "[0.006]", phase: "Running", version: composer.version)
        try BuildPlaceFiles.write(running, project: p, rel: CanaryFeed.file("customer-vm"))
        XCTAssertThrowsError(try path.finishCanaryFromFeed("customer-vm", project: p)) { XCTAssertTrue($0.localizedDescription.contains("still Running")) }
        try BuildPlaceFiles.write(Self.analysisRun(value: "0.006", phase: "Successful", version: "2014.9"), project: p, rel: CanaryFeed.file("customer-vm"))
        XCTAssertThrowsError(try path.finishCanaryFromFeed("customer-vm", project: p)) { XCTAssertTrue($0.localizedDescription.contains("the feed is for 2014.9")) }
        try BuildPlaceFiles.write(Self.analysisRun(value: "[0.006]", phase: "Successful", version: composer.version), project: p, rel: CanaryFeed.file("customer-vm"))
        let r = try path.finishCanaryFromFeed("customer-vm", project: p, now: later.addingTimeInterval(3600))
        XCTAssertTrue(r.passed)
        XCTAssertEqual(r.reading.errorRate, 0.006, accuracy: 1e-12)
        XCTAssertEqual(r.reading.source, "AnalysisRun acme-canary-1 · metric error-rate")
        XCTAssertEqual(path.current("customer-vm")?.how, "canary passed")
        XCTAssertEqual(F9Batch1Tests.fingerprint(Self.reference), refHash)
    }

    static func analysisRun(value: String, phase: String, version: String, name: String = "acme-canary-1", created: String = "2026-12-05T10:00:00Z") -> JSONValue {
        .object(["kind": "AnalysisRun", "metadata": .object(["name": .string(name), "creationTimestamp": .string(created),
                                                             "labels": .object(["kargo.akuity.io/freight": .string(version)])]),
                 "status": .object(["phase": .string(phase), "metricResults": .array([
                    .object(["name": "latency-p99", "measurements": .array([.object(["value": "812"])])]),
                    .object(["name": "error-rate", "phase": .string(phase), "measurements": .array([.object(["value": "0.5"]), .object(["value": .string(value)])])]),
                 ])])])
    }

    func testShipFilesAndTriggersNeverMakeATrialRunStale() {
        // An approval, a chip, a connector or a canary feed decides where a package goes, not what a story does.
        for f in ["ship/approvals.json", "ship/environments.yaml", "ship/connectors.yaml", "ship/canary/customer-vm.json", "triggers.yaml"] {
            XCTAssertTrue(ImpactParts.isQuiet(f), f)
        }
        XCTAssertFalse(ImpactParts.isQuiet("models.yaml"), "a file every run reads still reaches every story")
    }

    func testTheCanaryFeedReadsAnAnalysisRunAListOrAPlainReading() {
        XCTAssertEqual(CanaryFeed.parse(Self.analysisRun(value: "[0.012]", phase: "Successful", version: "v1"))?.errorRate ?? -1, 0.012, accuracy: 1e-12)
        let list: JSONValue = .object(["kind": "List", "items": .array([Self.analysisRun(value: "0.3", phase: "Failed", version: "v1", name: "old", created: "2026-12-01T00:00:00Z"),
                                                                       Self.analysisRun(value: "0.01", phase: "Successful", version: "v2", name: "new")])])
        let r = CanaryFeed.parse(list)
        XCTAssertEqual(r?.version, "v2", "the newest run wins")
        XCTAssertEqual(r?.errorRate ?? -1, 0.01, accuracy: 1e-12)
        XCTAssertEqual(CanaryFeed.parse(.object(["error_rate": 0.02, "source": "grafana export"]))?.source, "grafana export")
        XCTAssertNil(CanaryFeed.parse(.object(["kind": "AnalysisRun", "status": .object(["metricResults": .array([.object(["name": "latency", "measurements": .array([.object(["value": "3"])])])])])])),
                     "no error metric, no reading")
        XCTAssertFalse(CanaryReading(errorRate: 0, source: "", phase: "Running").isFinal)
    }

    // MARK: LAB-2788 · triggers fire while One Roof is closed

    func testTheTriggerJobFiresDueSchedulesOnceAndTheLaunchdAgentIsWrittenNotInstalled() throws {
        let p = try acmeCopy()
        let exe = "/usr/local/bin/oneroof-harness"
        XCTAssertThrowsError(try LaunchdTriggerJob.forProject(Self.reference, executable: exe)) { XCTAssertTrue($0.localizedDescription.contains("read-only")) }
        XCTAssertThrowsError(try LaunchdTriggerJob.forProject(p, executable: exe, readOnly: false)) { XCTAssertTrue($0.localizedDescription.contains("no schedule trigger")) }
        var d = TriggerDesign.load(project: p, readOnly: false)
        _ = try d.add(.schedule)
        _ = try d.save(project: p)

        // The job: the due schedule fires on the project's emulator state, once.
        let state = tmp + "/state"
        let monday = Self.date("2026-12-07T07:00:20Z")
        XCTAssertThrowsError(try TriggerJob.fireDue(project: Self.reference, stateDir: state, now: monday, appRunning: false)) { XCTAssertTrue($0.localizedDescription.contains("read-only")) }
        let skipped = try TriggerJob.fireDue(project: p, stateDir: state, now: monday, appRunning: true, readOnly: false)
        XCTAssertEqual(skipped.fires, [])
        XCTAssertEqual(skipped.skipped, "One Roof is running: it fires its own schedules")
        let o = try TriggerJob.fireDue(project: p, stateDir: state, now: monday, appRunning: false, readOnly: false)
        XCTAssertEqual(o.fires.map(\.outcome), ["started"], o.fires.map(\.detail).joined(separator: "; "))
        XCTAssertEqual(o.fires.first?.recipe, "docket-change-to-action")
        XCTAssertEqual(TriggerLedger.load(stateDir: state)["schedule"], monday)
        XCTAssertEqual(SystemProjectChecks.readLines(state, "triggers-log.jsonl").first?["by"]?.string, "launchd")
        let again = try TriggerJob.fireDue(project: p, stateDir: state, now: monday.addingTimeInterval(30), appRunning: false, readOnly: false)
        XCTAssertEqual(again.fires, [], "the ledger keeps it from firing twice")
        // The case it started is in the emulator's saved state (what the app's emulator opens).
        let e = EmulatorEngine(project: try SystemProject.load(p, readOnly: false), stateDir: state)
        XCTAssertNotNil(e.call("GET", "/cases/\(try XCTUnwrap(o.fires.first?.caseId))")["recipe"]?.string)

        // The agent: plist, install.sh, uninstall.sh; nothing installed.
        let job = try LaunchdTriggerJob.forProject(p, executable: exe, readOnly: false)
        XCTAssertTrue(job.label.hasPrefix("ai.oneroof.triggers.acme-"), job.label)
        let out = tmp + "/launchd"
        let files = try job.write(to: out)
        XCTAssertEqual(files.map { ($0 as NSString).lastPathComponent }, ["\(job.label).plist", "install.sh", "uninstall.sh"])
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: URL(fileURLWithPath: files[0])), format: nil) as? [String: Any])
        XCTAssertEqual(plist["Label"] as? String, job.label)
        XCTAssertEqual(plist["ProgramArguments"] as? [String], [exe, p, "fire-due"])
        XCTAssertEqual(plist["StartInterval"] as? Int, 60)
        XCTAssertEqual(plist["RunAtLoad"] as? Bool, false)
        let install = try String(contentsOfFile: files[1], encoding: .utf8)
        XCTAssertTrue(install.contains("launchctl bootstrap \"gui/$(id -u)\""))
        XCTAssertTrue(install.contains("Not installed until you run this script"))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: files[1]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: NSHomeDirectory() + "/Library/LaunchAgents/\(job.label).plist"), "One Roof never installs it")
        XCTAssertThrowsError(try LaunchdTriggerJob.forProject(p, executable: exe, interval: 0, readOnly: false))
    }

    // MARK: LAB-2797 · Train's manifest entries

    func testTrainWritesManifestEntriesForTheRegistryAndTheModelFolder() throws {
        let p = try acmeCopy()
        let throwaway = EmulatorEngine(project: try SystemProject.load(p), stateDir: nil)
        let res = PipelineRunner.run(TrainingPipeline.load(project: p), project: p, engine: throwaway, python: "/usr/bin/true")
        XCTAssertEqual(res.registered?.version, 2, res.refused ?? res.line)
        let m = try XCTUnwrap(SystemProjectChecks.read(p, ProjectManifest.file))
        let paths = Set((m["files"]?.array ?? []).compactMap { $0["path"]?.string })
        for f in ["train/registry.json", "train/models/matcher-v2/weights.json", "train/models/matcher-v2/predict.py"] {
            XCTAssertTrue(paths.contains(f), "\(f) is listed")
        }
        let entry = (m["files"]?.array ?? []).first { $0["path"]?.string == "train/registry.json" }
        XCTAssertEqual(entry?["class"]?.string, "synthetic")
        XCTAssertTrue(entry?["source"]?.string?.hasPrefix("trained in One Roof's Train pipeline") == true)
        let report = SystemProjectChecks.checkManifest(p)
        XCTAssertTrue(report.ok, report.problems.map { "\($0.file): \($0.message)" }.joined(separator: "\n"))
    }

    // MARK: LAB-2797 · the shadow judge and a drifted watch firing a trigger

    func testAJudgeNamesTheWinnerOfEachDisagreementAndCountsOnlyOnceItAgreesWithPeople() throws {
        let p = try acmeCopy()
        try F9Batch3Tests.trainMatcherV2(p)
        let e = EmulatorEngine(project: try SystemProject.load(p), stateDir: nil)
        let s = try XCTUnwrap(WatchDesign.load(project: p).shadows.first)
        let run = WatchRunner.shadow(s, engine: e, project: p)
        let ds = run.disagreements
        XCTAssertGreaterThan(ds.count, 3)
        let files = RunStore.fileHashes(p)
        // A plugged judge (a stub here: no paid call): the candidate wins material calls, else the incumbent.
        let j = ShadowJudge.judge(run, project: p, plugged: { d in ShadowVerdict(pair: d.id, winner: d.candidate == "material" ? "candidate" : "incumbent", why: "stub") }, name: "stub judge")
        XCTAssertEqual(j.verdicts.count, ds.count)
        XCTAssertEqual(j.count("candidate") + j.count("incumbent"), ds.count)
        XCTAssertEqual(j.unjudged, 0)
        XCTAssertFalse(j.trusted, "no person graded a row: the judge is not trusted yet")
        XCTAssertTrue(j.line.hasPrefix("stub judge: candidate"), j.line)
        XCTAssertEqual(RunStore.fileHashes(p), files, "the judge writes nothing")
        // Recorded verdicts with people's answers on the same rows: the judge's trust is its agreement with them.
        let rows = ds.enumerated().map { i, d -> String in
            JSONValue.object(["item": .string(d.id), "judge": .string(i % 4 == 3 ? "neither" : "candidate"), "person": .string(i % 4 == 3 ? "incumbent" : "candidate")]).text
        }
        try FileManager.default.createDirectory(atPath: p + "/evals/judges", withIntermediateDirectories: true)
        try (rows.dropLast().joined(separator: "\n") + "\n").write(toFile: p + "/" + ShadowJudge.file(run.shadow), atomically: true, encoding: .utf8)
        let rec = ShadowJudge.judge(run, project: p)
        XCTAssertEqual(rec.verdicts.count, ds.count - 1)
        XCTAssertEqual(rec.unjudged, 1, "a disagreement with no verdict is left unjudged, never invented")
        XCTAssertEqual(rec.trust.pairs.count, ds.count - 1)
        XCTAssertEqual(rec.trust.agreement.k, (0..<(ds.count - 1)).filter { $0 % 4 != 3 }.count)
        XCTAssertTrue(rec.judge.hasPrefix("recorded verdicts"))
        // The judge on the canvas: after the disagreement list, never wired to a write (W1 still clean).
        let d = WatchDesign.load(project: p)
        let g = d.graph(shadowRuns: [s.id: run], judgements: [s.id: rec])
        XCTAssertEqual(g.wire("j.\(s.id)")?.from.block, WatchDesign.sinkBlock(s.id))
        XCTAssertEqual(g.wire("j.\(s.id)")?.properties["chip"]?.string, rec.chip)
        XCTAssertTrue(ShadowRule.problems(g).isEmpty)
    }

    func testADriftedWatchFiresItsTriggerAndTheTriggerFileMatchesItsSchema() throws {
        let p = try acmeCopy()
        let sp = try SystemProject.load(p)
        let e = EmulatorEngine(project: sp, stateDir: nil)
        var d = WatchDesign.load(project: p, readOnly: false)
        var w = try XCTUnwrap(d.watches.first)
        F9Batch3Tests.runDockets(e)
        w = try WatchRunner.baseline(w, engine: e, at: Self.date("2026-12-05T10:00:00Z"))
        try d.updateWatch(w.id) { $0 = w }
        let id = try d.onDrift(w.id)
        XCTAssertEqual(d.triggers.trigger(id)?.kind, .watchDrifted)
        XCTAssertEqual(d.triggers.trigger(id)?.sentence, "\(w.id) drifts")
        XCTAssertEqual(d.driftTriggers(for: w.id).map(\.id), [id])
        XCTAssertThrowsError(try d.onDrift("nope")) { XCTAssertTrue($0.localizedDescription.contains("no drift watch")) }
        XCTAssertThrowsError(try d.triggers.rewire(id, to: "package:nightly")) { XCTAssertTrue($0.localizedDescription.contains("never a package")) }
        XCTAssertEqual(d.problems, [])
        // Holding: nothing fires.
        let holds = WatchRunner.read(w, engine: e)
        XCTAssertEqual(holds.verdict, .holds)
        XCTAssertEqual(WatchRunner.fireDrifted(d, readings: [holds], engine: e, project: sp), [])
        // Drifted: Train's pipeline is queued (the emulator only runs recipes).
        _ = e.handle(method: "PUT", path: "/emulator/slots/matcher", body: .object(["kind": "command", "command": .array(["/bin/cat"]), "timeout": 5]))
        e.slotRunner.stub = { _, _, _ in .success(.object(["equivalent": 0.02, "material": 0.97, "unrelated": 0.01])) }
        F9Batch3Tests.runDockets(e)
        let drifted = WatchRunner.read(w, engine: e)
        XCTAssertEqual(drifted.verdict, .drifted, drifted.line)
        let fires = WatchRunner.fireDrifted(d, readings: [drifted], engine: e, project: sp, at: Self.date("2026-12-05T11:00:00Z"))
        XCTAssertEqual(fires.map(\.trigger), [id])
        XCTAssertEqual(fires.first?.outcome, "queued")
        XCTAssertEqual(fires.first?.starts, "pipeline:train")
        // The canvas: watch → on-drift trigger → Train.
        let g = d.graph(readings: [w.id: drifted])
        XCTAssertEqual(g.wire("drift:\(w.id)>\(id)")?.to.block, TriggerDesign.triggerBlock(id))
        XCTAssertEqual(g.wire("starts:\(id)")?.to.block, TriggerDesign.targetBlock("pipeline:train"))
        XCTAssertEqual(Set(g.blocks.map(\.id)).count, g.blocks.count, "no block drawn twice")
        // A trigger naming a watch the design lacks is a problem; `any` fires for every watch.
        var bad = d
        try bad.triggers.update(id) { $0.settings["watch"] = "ghost-watch" }
        XCTAssertTrue(bad.problems.contains { $0.contains("ghost-watch") })
        XCTAssertEqual(d.triggers.due(TriggerInputs(now: Date(), driftedWatches: ["other"])).count, 0)
        // Saved: triggers.yaml with the new kind passes X9 (the schema knows watch_drifted).
        _ = try d.save(project: p)
        XCTAssertEqual(TriggerDesign.load(project: p).triggers.first { $0.id == id }?.kind, .watchDrifted)
        XCTAssertEqual(CrossPlaceChecks.run(project: p).problems.filter { $0.check == "X9" }.map(\.message), [])
    }

    // MARK: LAB-2797 · hook 10: the Harness against a connected target

    func testTheHarnessRequestsAndExamsAConnectedTargetThroughItsAPI() throws {
        let refHash = F9Batch1Tests.fingerprint(Self.reference)
        let wb = try HeadlessWorkbench(project: Self.reference, store: RunStore(base: tmp + "/runs", key: "t"))
        // The "connected runtime": a second engine behind the client's transport (no network).
        let remote = EmulatorEngine(project: try SystemProject.load(Self.reference), stateDir: nil)
        var seen: [String] = []
        let client = SystemClient(StudioSystem(id: "t", name: "staging", baseURL: "https://acme.example.test", placement: "hosted (staging)"))
        client.transport = { r in
            let path = String(r.url!.absoluteString.dropFirst("https://acme.example.test".count))
            seen.append("\(r.httpMethod ?? "?") \(path)")
            let body = r.httpBody.flatMap { try? JSONValue(data: $0) }
            let out = remote.call(r.httpMethod ?? "GET", path, body)
            return (200, Data(out.text.utf8))
        }
        wb.target = client
        XCTAssertEqual(wb.targetLine, "connected · staging · https://acme.example.test")
        let req = wb.request(sample: "r01")
        XCTAssertTrue(req.ok, req.json.text)
        XCTAssertEqual(req.json["target"]?.string, wb.targetLine)
        XCTAssertEqual(req.json["recipe"]?.string, "docket-change-to-action")
        XCTAssertEqual(seen.prefix(2).map { $0.split(separator: " ").first.map(String.init) ?? "" }, ["POST", "POST"])
        XCTAssertTrue(seen.first?.hasSuffix("/intake") == true)
        XCTAssertGreaterThan(remote.call("GET", "/cases")["count"]?.double ?? 0, 0, "the case opened on the target")
        XCTAssertEqual(wb.engine?.call("GET", "/cases")["count"]?.double ?? 0, 0, "and not on the in-process emulator")
        let exam = wb.exam(set: "dockets")
        XCTAssertTrue(exam.ok, exam.json.text)
        XCTAssertEqual(exam.json["target"]?.string, wb.targetLine)
        XCTAssertEqual(exam.json["promotes"]?.bool, false, "a mock-mode answer never promotes")
        // A target that fails: refused with its reason.
        client.transport = { _ in (503, Data(#"{"detail": "down for maintenance"}"#.utf8)) }
        let down = wb.request(sample: "r01")
        XCTAssertFalse(down.ok)
        XCTAssertTrue(down.json["reason"]?.string?.contains("down for maintenance") == true, down.json.text)
        // Unset: back on the emulator.
        wb.target = nil
        XCTAssertEqual(wb.request(sample: "r01").json["target"]?.string, "emulator (in process)")
        XCTAssertEqual(F9Batch1Tests.fingerprint(Self.reference), refHash)
    }
}
