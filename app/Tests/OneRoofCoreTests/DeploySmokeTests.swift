import XCTest
@testable import OneRoofCore

/// LAB-2574 · LAB-2575 · LAB-2577 · Deploy smoke on a connected target. The "staging" here is a second in-process
/// engine on Acme behind `SystemClient`'s transport: the same HTTP endpoints, no network, no cluster.
final class DeploySmokeTests: XCTestCase {
    static let reference = EmulatorScenarioTests.reference
    static let url = "https://staging.example.test"

    /// A connected target whose runtime is a fresh Acme engine; `edit` changes an answer on the way back (a drifted
    /// runtime).
    static func staging(_ p: SystemProject, name: String = "staging", edit: (@Sendable (String, String, JSONValue) -> JSONValue)? = nil) -> @Sendable () -> ScenarioTarget {
        { () -> ScenarioTarget in
            let engine = EmulatorEngine(project: p, stateDir: nil)
            let client = SystemClient(StudioSystem(id: "t", name: name, baseURL: url, placement: "hosted (staging)"))
            client.transport = { r in
                let path = String(r.url!.absoluteString.dropFirst(url.count))
                let body = r.httpBody.flatMap { try? JSONValue(data: $0) }
                let out = engine.handle(method: r.httpMethod ?? "GET", path: path, body: body)
                var v = out.json ?? .null
                if let edit { v = edit(r.httpMethod ?? "GET", path, v) }
                return (out.status, Data(v.text.utf8))
            }
            return ConnectedTarget(client: client, kind: .staging)
        }
    }

    func testStagingSmokeRunsR11R10R03GreenAndSkipsWhatIsNotSafeThere() throws {
        let p = try SystemProject.load(Self.reference, readOnly: true)
        let report = DeploySmoke.run(project: p, ids: ["r11-out-of-scope", "r10-payment-refused", "r03-obligation-lookup"],
                                     environment: "staging", version: "1.4.0", target: "staging", make: Self.staging(p))
        XCTAssertEqual(report.rows.map(\.result), ["pass", "pass", "skipped"], report.rows.map { "\($0.id) \($0.findings)" }.joined(separator: "\n"))
        // r03 is marked safe on the emulator only in Acme (`safe_on: [emulator]`): skipped with the reason, never run.
        XCTAssertEqual(report.rows[2].reason, "not safe on the staging")
        XCTAssertEqual(report.health, .healthy)
        XCTAssertEqual(report.contract, [])
        XCTAssertEqual(report.summary, "staging 1.4.0: healthy · deploy smoke 2/2 · 1 skipped")
        XCTAssertEqual(report.json["health"]?.string, "healthy")
        // The default list: the Smoke set's sample stories; on staging only the three marked safe there run.
        let ids = DeploySmoke.ids(p)
        XCTAssertEqual(ids.count, 12)
        let all = DeploySmoke.run(project: p, environment: "staging", version: "1.4.0", target: "staging", make: Self.staging(p))
        XCTAssertEqual(all.rows.filter { $0.result == "pass" }.map(\.id).sorted(), ["r08-encrypted-file-refused", "r10-payment-refused", "r11-out-of-scope"])
        XCTAssertEqual(all.skipped, 9)
        XCTAssertEqual(all.health, .healthy)
    }

    func testARedSmokeMarksTheDeployUnhealthy() throws {
        let p = try SystemProject.load(Self.reference, readOnly: true)
        // The runtime routes the payment request instead of refusing it.
        let drift: @Sendable (String, String, JSONValue) -> JSONValue = { m, path, v in
            guard m == "POST", path == "/intake", v["decision"]?.string == "refuse", v.text.contains("payment") else { return v }
            return v.setting(["decision": .string("person")])
        }
        let report = DeploySmoke.run(project: p, ids: ["r11-out-of-scope", "r10-payment-refused"], environment: "staging", version: "1.4.1",
                                     target: "staging", make: Self.staging(p, edit: drift))
        XCTAssertEqual(report.rows.map(\.result), ["pass", "fail"])
        XCTAssertEqual(report.health, .unhealthy)
        XCTAssertTrue(report.summary.hasSuffix("One-step rollback offered"), report.summary)
        // Nothing marked safe nowhere: unproven, not healthy.
        let none = DeploySmoke.run(project: p, ids: ["r03-obligation-lookup"], environment: "staging", version: "1.4.1", target: "staging", make: Self.staging(p))
        XCTAssertEqual(none.health, .unproven)
    }

    func testARenamedFieldFailsSmokeWithADifferentContractThanTheEmulator() throws {
        let p = try SystemProject.load(Self.reference, readOnly: true)
        // The runtime renamed `use_case` to `usecase` in its intake answer; every probe still holds.
        let renamed: @Sendable (String, String, JSONValue) -> JSONValue = { m, path, v in
            guard m == "POST", path == "/intake", case .object(var o) = v, let uc = o.removeValue(forKey: "use_case") else { return v }
            o["usecase"] = uc
            return .object(o)
        }
        let report = DeploySmoke.run(project: p, ids: ["r11-out-of-scope"], environment: "staging", version: "1.4.2", target: "staging",
                                     make: Self.staging(p, edit: renamed))
        XCTAssertEqual(report.rows.first?.result, "fail")
        XCTAssertEqual(report.health, .unhealthy)
        let c = try XCTUnwrap(report.contract.first)
        XCTAssertTrue(c.hasPrefix("staging speaks a different contract than the emulator: POST /intake "), c)
        XCTAssertTrue(c.contains("use_case"), c)
        // The check itself: a missing key and a changed type break it; an extra key does not.
        let emu: JSONValue = .object(["decision": .string("refuse"), "case_id": .string("c1"), "intents": .array([.string("x")]), "note": .null])
        XCTAssertEqual(RuntimeContract.check(target: emu.setting(["extra": .bool(true)]), emulator: emu), [])
        XCTAssertFalse(RuntimeContract.check(target: emu.setting(["decision": .number(1)]), emulator: emu).isEmpty)
        var missing = emu.object; missing["case_id"] = nil
        XCTAssertFalse(RuntimeContract.check(target: .object(missing), emulator: emu).isEmpty)
    }

    func testAChangedOutcomeOnTheCanaryShowsAsABaselineDiffAndHoldsTheCutOver() throws {
        let p = try SystemProject.load(Self.reference, readOnly: true)
        let ids = ["r11-out-of-scope", "r10-payment-refused", "r03-obligation-lookup"]
        // Same version on both: nothing changed, the cut-over may go on.
        let same = DeploySmoke.canary(project: p, ids: ids, environment: "staging",
                                      old: ("1.4.0", "staging", Self.staging(p)), canary: ("1.5.0", "staging canary", Self.staging(p, name: "staging canary")))
        XCTAssertFalse(same.holdsCutOver, same.summary)
        XCTAssertEqual(same.rows.map(\.diff), [[], [], []])
        XCTAssertEqual(same.rows.last?.skipped, "not safe on the staging")
        // The canary words its refusals differently: probes still hold (smoke healthy), but the outcome changed.
        let reworded: @Sendable (String, String, JSONValue) -> JSONValue = { m, path, v in
            guard m == "POST", path == "/intake", v["decision"]?.string == "refuse", let r = v["reason"]?.string else { return v }
            return v.setting(["reason": .string(r + " (v1.5)")])
        }
        let changed = DeploySmoke.canary(project: p, ids: ids, environment: "staging",
                                         old: ("1.4.0", "staging", Self.staging(p)),
                                         canary: ("1.5.0", "staging canary", Self.staging(p, name: "staging canary", edit: reworded)))
        XCTAssertEqual(changed.canary.health, .healthy)
        XCTAssertTrue(changed.holdsCutOver)
        let d = try XCTUnwrap(changed.rows.first { $0.id == "r11-out-of-scope" }?.diff)
        XCTAssertEqual(d.count, 1)
        XCTAssertTrue(d[0].hasPrefix("reason: ") && d[0].hasSuffix(" (v1.5)"), d[0])
        XCTAssertTrue(changed.summary.contains("cut-over held"), changed.summary)
    }

    func testAConnectedTargetTakesNoFaultsAndNoClock() throws {
        let p = try SystemProject.load(Self.reference, readOnly: true)
        let t = Self.staging(p)() as! ConnectedTarget
        XCTAssertThrowsError(try t.setFaults(FaultPlan([Fault(kind: .timeout, at: "matcher")])))
        XCTAssertNoThrow(try t.setFaults(nil))
        XCTAssertThrowsError(try t.advanceClock(by: 60))
        XCTAssertNil(t.standInWrites(case: "x"))
        XCTAssertNotEqual(t.control(), .null)
        // The emulator target is unchanged: still the default.
        let run = ScenarioRunner(project: p).run(ScenarioCodec.load(p).scenarios.filter { $0.id == "r03-obligation-lookup" })
        XCTAssertEqual(run.runs.first?.target, .emulator)
        XCTAssertEqual(run.runs.first?.result, .pass)
    }
}
