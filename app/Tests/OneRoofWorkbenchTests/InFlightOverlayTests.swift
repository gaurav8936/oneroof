import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2525 / LAB-2628 · V2 F7 · The In flight overlay on the workbench: a builder recipe's spec gate approved from the
/// canvas moves the token on; tokens move as emulator cases progress (a scripted case store through the endpoint
/// contract, and the real emulator driven by a script); stage tiles; an idle canvas reads only the fingerprint (CPU
/// measured); snapshots in light and dark go to `app/build/test-artifacts/workbench/f7-inflight-*.png` (gitignored).
@MainActor
final class InFlightOverlayTests: XCTestCase {
    static var reference: String { WorkbenchSnapshotTests.reference }
    private var tmp: String!
    override func setUp() {
        tmp = NSTemporaryDirectory() + "inflight-wb-" + UUID().uuidString.prefix(8)
        try? FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    /// The build-and-check builder recipe on the canvas.
    func builderCanvas() throws -> WorkbenchModel {
        let g = try RecipeCodec().graph(from: Data(RecipesV2.buildAndCheck.json.utf8))
        let m = WorkbenchModel(graph: g, title: "build-and-check", kindTag: "BUILDER CREW", version: "v3 · live · works on One Roof itself")
        m.editor.tidy()
        return m
    }

    /// A run driven by the real runner to the spec gate (triage said "large").
    func runAtSpecGate(_ ticket: String = "LAB-2424") throws -> FactoryRun {
        let r = RecipesV2.buildAndCheck
        let task = FactoryTask(ticket: ticket, title: "Rev and up wire directions", doneWhen: "a test per direction", repoPath: "/r")
        let dir = tmp + "/\(ticket)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let (c, info) = FactoryRunnerV2.compile(r, task: task, worktree: "/w", runDir: dir, now: Date().addingTimeInterval(-3000))
        var run = FactoryRun(recipe: r, task: task, objectiveId: "o", worktree: "/w", branch: "wt/factory/\(ticket)", startedAt: Date().addingTimeInterval(-3000))
        run.v2 = info; run.status = .running
        try #"{"scope": "large", "done_when": "a test per direction", "plan": "add rev and up wire directions, with a test per direction"}"#
            .write(toFile: "\(dir)/triage.outputs.json", atomically: true, encoding: .utf8)
        var o = Objective(title: "t"); o.plan = c.plan; o.status = .done; o.stepResults["triage"] = StepResult(ok: true, text: "ok")
        _ = FactoryRunnerV2.decide(&run, recipe: r, objective: o, runDir: dir, now: Date().addingTimeInterval(-2400))
        run.dollars = 1.2
        return run
    }

    /// A run in round 2 of build after the checker sent it back once.
    func runInRoundTwo() -> FactoryRun {
        let t0 = Date().addingTimeInterval(-3600)
        var run = FactoryRun(recipe: RecipesV2.buildAndCheck, task: FactoryTask(ticket: "LAB-2453", title: "Empty wire list", repoPath: "/r"),
                             objectiveId: "o2", worktree: "/w", branch: "b", startedAt: t0)
        run.status = .running; run.round = 2; run.dollars = 2.9
        run.v2!.state.round = 2; run.v2!.state.sendBacks = 1
        run.v2!.state.reasons["check"] = ["missing test for an empty wire list"]
        run.v2!.spans = [StageSpan(stage: "triage", step: "triage", start: t0, end: t0.addingTimeInterval(360)),
                         StageSpan(stage: "build", step: "build", start: t0.addingTimeInterval(360), end: t0.addingTimeInterval(2640)),
                         StageSpan(stage: "check", step: "check", start: t0.addingTimeInterval(2640), end: t0.addingTimeInterval(3360), result: "FAIL"),
                         StageSpan(stage: "build", step: "build-2", start: t0.addingTimeInterval(3360))]
        return run
    }

    final class Runs { var all: [FactoryRun] = [] }

    func factorySource(_ runs: Runs) -> FactoryRunSource {
        let dir = tmp!
        let src = FactoryRunSource(runs: { runs.all }, recipes: { RecipesV2.builtIn }) { id, _, answer in
            guard let i = runs.all.firstIndex(where: { $0.id == id }) else { return }
            _ = FactoryRunnerV2.answerGate(&runs.all[i], recipe: RecipesV2.buildAndCheck, answer: answer, runDir: dir + "/" + (runs.all[i].task.ticket ?? ""))
        }
        src.dailyBudget = 20
        return src
    }

    // MARK: Proof 1: a builder recipe's spec gate approved from the canvas

    func testASpecGateIsApprovedFromTheCanvasAndTheTokenMovesOn() throws {
        let m = try builderCanvas()
        let runs = Runs(); runs.all = [try runAtSpecGate(), runInRoundTwo()]
        let f = m.startInFlight(source: factorySource(runs), poll: false)
        XCTAssertTrue(m.isInFlight)
        XCTAssertEqual(m.tokens["spec_gate"], "LAB-2424")
        XCTAssertEqual(m.tokens["build"], "LAB-2453 · r2", "a send-back round shows on the token")
        XCTAssertEqual(m.states["spec_gate"], .wait)
        XCTAssertEqual(f.summary, "2 in flight · 1 waiting on you")
        XCTAssertEqual(f.tiles.map(\.block), ["triage", "spec_gate", "build", "check", "finish"])
        XCTAssertEqual(f.tiles.first { $0.block == "spec_gate" }?.count, 1)
        XCTAssertEqual(f.tiles.first { $0.block == "triage" }?.medianMinutes ?? 0, 8, accuracy: 0.01, "triage took 10 min (LAB-2424) and 6 min (LAB-2453)")
        let c = try XCTUnwrap(f.waiting.first)
        XCTAssertEqual(c.answers.map(InFlightOverlayModel.buttonTitle), ["Approve", "Change…", "Cancel"])
        XCTAssertTrue(f.cases.first { $0.label == "LAB-2453" }?.note?.contains("missing test for an empty wire list") == true)

        // The inline card's Approve (and the inspector's, and the run bar's) call this.
        XCTAssertTrue(f.answer(c, "approve"))
        XCTAssertNil(m.tokens["spec_gate"])
        XCTAssertEqual(m.tokens["build"], "LAB-2453 · r2 +1", "both runs are at build now (the longest there first)")
        XCTAssertEqual(f.cases(at: "build").map(\.label).sorted(), ["LAB-2424", "LAB-2453"])
        XCTAssertNil(m.states["spec_gate"])
        XCTAssertTrue(f.waiting.isEmpty)
        XCTAssertEqual(f.tiles.first { $0.block == "build" }?.count, 2)
        XCTAssertTrue(m.announcements.last?.contains("approve at spec_gate. now at build") == true, m.announcements.last ?? "")
        XCTAssertEqual(runs.all[0].status, .running)

        m.stopInFlight()
        XCTAssertFalse(m.isInFlight)
        XCTAssertTrue(m.tokens.isEmpty)
        XCTAssertTrue(m.states.isEmpty)
    }

    /// What F3's In flight tab does (`FactoryBuildCenter.select(.inFlight)`): the Designer's recipe gets the emulator's
    /// cases; leaving the tab (or Rehearse) turns it off.
    func testTheFactoryDesignerHostsInFlightAndRehearseInTurn() throws {
        let url = URL(fileURLWithPath: Self.reference).appendingPathComponent("recipes/docket-change-to-action.yaml")
        let m = try WorkbenchModel.designer(recipe: url, readOnly: true)
        let p = try SystemProject.load(Self.reference, readOnly: true)
        let e = EmulatorEngine(project: p, stateDir: nil)
        var body = p.requests.first { $0["id"]?.string == "r01" }!
        if case .object(var o) = body { o["expected"] = nil; o["teaches"] = nil; body = .object(o) }
        let cid = e.call("POST", "/intake", body)["case_id"]?.string ?? ""
        _ = e.call("POST", "/cases/\(cid)/run")
        m.startInFlight(source: RuntimeCaseSource(engine: e, graphs: [m.graph.settings["recipe"]?.string ?? m.title: m.graph]), poll: false)
        XCTAssertEqual(m.tokens.keys.sorted(), ["review"])
        XCTAssertNotNil(m.startRehearse(project: Self.reference))
        m.stopInFlight()
        XCTAssertTrue(m.isRehearsing)
        XCTAssertFalse(m.isInFlight)
        XCTAssertFalse(m.tokens.isEmpty, "stopping In flight leaves Rehearse's token alone")
    }

    func testRehearseAndInFlightDoNotOverlap() throws {
        let m = try WorkbenchModel.open(recipe: URL(fileURLWithPath: Self.reference).appendingPathComponent("recipes/docket-change-to-action.yaml"))
        XCTAssertNotNil(m.startRehearse())
        let p = try SystemProject.load(Self.reference, readOnly: true)
        m.startInFlight(source: RuntimeCaseSource(engine: EmulatorEngine(project: p, stateDir: nil), graphs: [:]), poll: false)
        XCTAssertFalse(m.isRehearsing, "In flight turns Rehearse off")
        XCTAssertTrue(m.tokens.isEmpty)
    }

    // MARK: Proof 2: tokens move as emulator cases progress

    /// A scripted case store behind the endpoint contract: each `advance()` moves every case one step along its recipe.
    final class ScriptedStore {
        var cases: [JSONValue] = []
        var audit = 0
        var gets = 0, fingerprints = 0
        let path: [String]
        init(path: [String]) { self.path = path }
        func add(_ id: String) {
            cases.append(.object(["id": .string(id), "recipe": "docket-change-to-action", "state": "routed", "steps": .array([]),
                                  "created_at": .number(Date().timeIntervalSince1970)]))
            audit += 1
        }
        func advance() {
            for i in cases.indices {
                let steps = cases[i]["steps"]?.array ?? []
                if steps.count < path.count {
                    let next = path[steps.count]
                    let st: JSONValue = .object(["block_id": .string(next), "role": .string(next), "ms": 40])
                    cases[i] = cases[i].setting(["steps": .array(steps + [st]), "state": "running"])
                } else if cases[i]["path"] == nil || cases[i]["path"] == .null {
                    cases[i] = cases[i].setting(["state": "needs_review", "path": .object(["at": "review", "rounds": 1]),
                                                 "review": .object(["queue": "gc-reg"])])
                }
            }
            audit += 1
        }
        func call(_ m: String, _ p: String, _ b: JSONValue?) throws -> JSONValue {
            if p.hasPrefix("/audit") { fingerprints += 1; return .object(["audit": .array(audit == 0 ? [] : [.object(["seq": .number(Double(audit)), "ts": 1])])]) }
            gets += 1
            if p.hasPrefix("/cases?") { return .object(["cases": .array(cases.map { .object(["id": $0["id"]!, "state": $0["state"]!]) })]) }
            if p.hasPrefix("/cases/"), m == "GET" { return cases.first { "/cases/\($0["id"]!.string!)" == p } ?? .null }
            if p.hasSuffix("/decision") {
                let id = p.dropFirst(7).split(separator: "/").first.map(String.init) ?? ""
                if let i = cases.firstIndex(where: { $0["id"]?.string == id }) {
                    cases[i] = cases[i].setting(["state": "approved", "path": .object(["at": .null])]); audit += 1
                }
                return .object([:])
            }
            throw InFlightError("no \(m) \(p)")
        }
    }

    func testTokensMoveBlockByBlockAsAScriptedCaseStoreProgresses() throws {
        let m = try WorkbenchModel.open(recipe: URL(fileURLWithPath: Self.reference).appendingPathComponent("recipes/docket-change-to-action.yaml"))
        let path = ["cutter", "shortlist", "matcher", "guard", "mapper", "checker", "interpreter", "router"]
        let store = ScriptedStore(path: path)
        let graph = m.graph
        let src = RuntimeCaseSource(graphs: ["docket-change-to-action": graph]) { a, b, c in try store.call(a, b, c) }
        let f = m.startInFlight(source: src, poll: false)
        XCTAssertTrue(m.tokens.isEmpty)
        store.add("case-0412aaaa")
        XCTAssertTrue(f.poll())
        XCTAssertEqual(m.tokens, ["cutter": "C-0412"], "queued at the first stage")
        var seen: [BlockID] = []
        for _ in path {
            store.advance()
            XCTAssertTrue(f.poll(), "each step changes the fingerprint")
            XCTAssertEqual(m.tokens.count, 1)
            seen.append(m.tokens.keys.first!)
        }
        XCTAssertEqual(seen, path, "the token walked the recipe block by block")
        XCTAssertFalse(f.poll(), "nothing changed: no read")
        store.advance()
        f.poll()
        XCTAssertEqual(m.tokens, ["review": "C-0412"])
        XCTAssertEqual(m.states["review"], .wait)
        XCTAssertTrue(f.answer(try XCTUnwrap(f.waiting.first), "approve"))
        XCTAssertTrue(m.tokens.isEmpty, "approved: off the canvas")
    }

    func testTheRealEmulatorDrivenByAScriptMovesTheToken() throws {
        let m = try WorkbenchModel.open(recipe: URL(fileURLWithPath: Self.reference).appendingPathComponent("recipes/docket-change-to-action.yaml"))
        let p = try SystemProject.load(Self.reference, readOnly: true)
        let e = EmulatorEngine(project: p, stateDir: nil)
        let f = m.startInFlight(source: RuntimeCaseSource(engine: e, graphs: ["docket-change-to-action": m.graph]), poll: false)
        f.reviewer = "rev-acme-gc-reg"
        var body = p.requests.first { $0["id"]?.string == "r01" }!
        if case .object(var o) = body { o["expected"] = nil; o["teaches"] = nil; body = .object(o) }
        let cid = try XCTUnwrap(e.call("POST", "/intake", body)["case_id"]?.string)
        f.poll()
        XCTAssertEqual(m.tokens, ["cutter": InFlightFormat.caseLabel(cid)])
        _ = e.call("POST", "/cases/\(cid)/run")
        f.poll()
        XCTAssertEqual(m.tokens.keys.sorted(), ["review"])
        XCTAssertEqual(m.states["review"], .wait)
        XCTAssertTrue(f.answer(try XCTUnwrap(f.waiting.first), "approve"), f.message ?? "")
        XCTAssertTrue(m.tokens.isEmpty)
        XCTAssertEqual(e.call("GET", "/cases/\(cid)")["state"]?.string, "approved", "decide() ran and the recipe continued")
        XCTAssertEqual(e.call("GET", "/cases/\(cid)")["decisions"]?.array.last?["reviewer"]?.string, "rev-acme-gc-reg")
    }

    // MARK: Idle cost

    final class Counting: InFlightSource {
        let inner: InFlightSource
        var fingerprints = 0, snapshots = 0
        init(_ i: InFlightSource) { inner = i }
        func fingerprint() -> String { fingerprints += 1; return inner.fingerprint() }
        func snapshot() throws -> InFlightSnapshot { snapshots += 1; return try inner.snapshot() }
        func answer(caseId: String, gate: String, answer: String, note: String?, reviewer: String) throws {
            try inner.answer(caseId: caseId, gate: gate, answer: answer, note: note, reviewer: reviewer)
        }
    }

    static func cpuSeconds() -> Double {
        var u = rusage(); getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec) + Double(u.ru_utime.tv_usec) / 1e6 + Double(u.ru_stime.tv_sec) + Double(u.ru_stime.tv_usec) / 1e6
    }

    func testAnIdleCanvasReadsOnlyTheFingerprintAndBurnsNoCPU() async throws {
        let m = try WorkbenchModel.open(recipe: URL(fileURLWithPath: Self.reference).appendingPathComponent("recipes/docket-change-to-action.yaml"))
        let p = try SystemProject.load(Self.reference, readOnly: true)
        let e = EmulatorEngine(project: p, stateDir: nil)
        var body = p.requests.first { $0["id"]?.string == "r01" }!
        if case .object(var o) = body { o["expected"] = nil; o["teaches"] = nil; body = .object(o) }
        let cid = e.call("POST", "/intake", body)["case_id"]?.string ?? ""
        _ = e.call("POST", "/cases/\(cid)/run")
        let src = Counting(RuntimeCaseSource(engine: e, graphs: ["docket-change-to-action": m.graph]))

        // One fingerprint's cost.
        let n = 2000, t0 = Date()
        for _ in 0..<n { _ = src.inner.fingerprint() }
        let perPoll = Date().timeIntervalSince(t0) / Double(n)

        let f = m.startInFlight(source: src, poll: false)
        XCTAssertEqual(src.snapshots, 1)
        f.fastInterval = 0.05; f.idleInterval = 0.25
        let wall = 3.0
        let c0 = Self.cpuSeconds(), w0 = Date()
        f.startPolling()
        try await Task.sleep(nanoseconds: UInt64(wall * 1e9))
        f.stopPolling()
        let cpu = Self.cpuSeconds() - c0, elapsed = Date().timeIntervalSince(w0)
        XCTAssertEqual(src.snapshots, 1, "idle: the snapshot is never read again")
        XCTAssertLessThan(f.polls, 25, "three fast polls, then every 0.25 s")
        XCTAssertGreaterThan(f.polls, 5)
        // With the defaults (1 s, then 5 s idle) a poll every 5 s costs perPoll / 5 of one core.
        let defaultShare = perPoll / 5
        let line = String(format: "F7 idle: %d polls in %.1f s, 1 snapshot read, process CPU %.3f s (%.2f %% of one core, test harness included); one fingerprint %.1f µs → %.5f %% of a core at the 5 s idle poll",
                          f.polls, elapsed, cpu, cpu / elapsed * 100, perPoll * 1e6, defaultShare * 100)
        print(line)
        try line.write(toFile: WorkbenchSnapshotTests.out.appendingPathComponent("f7-idle-cpu.txt").path, atomically: true, encoding: .utf8)
        XCTAssertLessThan(cpu / elapsed, 0.10, line)
        XCTAssertLessThan(perPoll, 0.002, "a fingerprint read stays under 2 ms")

        // Something happens: the next poll reads it.
        _ = e.call("POST", "/cases/\(cid)/decision", .object(["decision": "approve", "reviewer": "x"]))
        XCTAssertTrue(f.poll())
        XCTAssertEqual(src.snapshots, 2)
        XCTAssertTrue(m.tokens.isEmpty)
    }

    // MARK: Snapshots (light and dark)

    func render(_ m: WorkbenchModel, _ theme: ThemeName, _ name: String) throws {
        let size = CGSize(width: 1500, height: 900)
        m.viewport = CGSize(width: 1500 - 232 - 300, height: 900 - 46 - 92 - 30 - 44)
        m.fit()
        let r = ImageRenderer(content: WorkbenchView(model: m, theme: theme, snapshot: true).frame(width: size.width, height: size.height))
        r.scale = 2
        let img = try XCTUnwrap(r.cgImage)
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]))
        try png.write(to: WorkbenchSnapshotTests.out.appendingPathComponent(name + ".png"))
        XCTAssertEqual(img.width, 3000)
    }

    func testSnapshotsInLightAndDark() throws {
        for theme in [ThemeName.daylight, .midnight] {
            let suffix = theme.isDark ? "dark" : "light"
            let m = try builderCanvas()
            let runs = Runs(); runs.all = [try runAtSpecGate(), runInRoundTwo()]
            let f = m.startInFlight(source: factorySource(runs), poll: false)
            try render(m, theme, "f7-inflight-1-spec-gate-\(suffix)")
            f.answer(f.waiting[0], "approve")
            try render(m, theme, "f7-inflight-2-approved-\(suffix)")

            let d = try WorkbenchModel.open(recipe: URL(fileURLWithPath: Self.reference).appendingPathComponent("recipes/docket-change-to-action.yaml"))
            d.editor.tidy()
            let p = try SystemProject.load(Self.reference, readOnly: true)
            let e = EmulatorEngine(project: p, stateDir: nil)
            for id in ["r01", "r02"] {
                var body = p.requests.first { $0["id"]?.string == id }!
                if case .object(var o) = body { o["expected"] = nil; o["teaches"] = nil; body = .object(o) }
                let cid = e.call("POST", "/intake", body)["case_id"]?.string ?? ""
                if id == "r01" { _ = e.call("POST", "/cases/\(cid)/run") }
            }
            d.startInFlight(source: RuntimeCaseSource(engine: e, graphs: ["docket-change-to-action": d.graph]), poll: false)
            try render(d, theme, "f7-inflight-3-emulator-docket-\(suffix)")
        }
    }
}
