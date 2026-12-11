import XCTest
@testable import OneRoofCore

/// LAB-3071 · 2.2.1 · The four desks are in the shipped app (owner decision 11 Dec 2026). Documents → record and Rule
/// change → action start from the Acme 2015 reference; the Proposal desk and the Vendor renewals desk ship as example
/// projects in `Contents/Resources/examples/`. bundle.sh copies both, package-app.sh refuses a bundle without them,
/// the DESIGNING menu lists them read-only, and the renewals desk runs in Agents › Architecture and Factory › Agent run
/// on the emulator like the Proposal desk does.
final class ExampleDesksPackagingTests: XCTestCase {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    static var renewals: String { repo.appendingPathComponent("examples/vendor-renewals").path }

    func text(_ rel: String) throws -> String { try String(contentsOf: Self.repo.appendingPathComponent(rel), encoding: .utf8) }

    func tmp(_ name: String) -> String {
        let d = NSTemporaryDirectory() + "desks-\(name)-\(UUID().uuidString)"
        addTeardownBlock { try? FileManager.default.removeItem(atPath: d) }
        return d
    }

    // MARK: Packaging

    func testTheBundleCopiesBothExampleDesks() throws {
        let bundle = try text("app/scripts/bundle.sh")
        for id in ["proposal-desk", "vendor-renewals"] {
            XCTAssertTrue(bundle.contains(#"--exclude 'emulator-state'"#) && bundle.contains(#"../examples/\#(id)/ "$APP/Contents/Resources/examples/\#(id)/""#), id)
        }
        // The reference the other two desks start from ships too.
        XCTAssertTrue(bundle.contains(#"../references/ "$APP/Contents/Resources/references/""#))
    }

    func testPackageAppRefusesABundleWithoutTheDesks() throws {
        let pkg = try text("tools/package-app.sh")
        let need = try XCTUnwrap(pkg.components(separatedBy: "\n").first { $0.hasPrefix("for need in ") })
        for f in ["references/acme-2015/system.yaml", "examples/proposal-desk/system.yaml", "examples/vendor-renewals/system.yaml",
                  "examples/vendor-renewals/recipes/contract-renewal.yaml"] {
            XCTAssertTrue(need.contains(" \(f) "), f)
            XCTAssertTrue(FileManager.default.fileExists(atPath: Self.repo.appendingPathComponent(f).path), "\(f) is in the checkout")
        }
    }

    func testEveryListedDeskHasItsFolderAndTheBundledCopyWins() throws {
        XCTAssertEqual(BundledExamples.desks.map(\.id), ["vendor-renewals", "proposal-desk"])
        for d in BundledExamples.desks {
            let p = try XCTUnwrap(BundledExamples.path(d.id, resources: nil), d.id)
            XCTAssertEqual(p, Self.repo.appendingPathComponent("examples/\(d.id)").path)
        }
        // An app's Resources/examples/<id> is preferred over the checkout.
        let res = tmp("res")
        try FileManager.default.createDirectory(atPath: res + "/examples/vendor-renewals", withIntermediateDirectories: true)
        try Data("id: renewals-desk\n".utf8).write(to: URL(fileURLWithPath: res + "/examples/vendor-renewals/system.yaml"))
        XCTAssertEqual(BundledExamples.path("vendor-renewals", resources: res), res + "/examples/vendor-renewals")
        XCTAssertNil(BundledExamples.path("no-such-desk", resources: res))
    }

    /// What the desk needs in the app: its intake kind, recipe, agents and recordings, tools with contracts, fixtures and
    /// recordings, the conversation, QA stories and the promotion path. All fictitious; nothing points at a build machine.
    func testTheRenewalsDeskShipsEveryPiece() throws {
        let fm = FileManager.default
        for f in ["system.yaml", "team.yaml", "models.yaml", "types.yaml", "intake/contract.json", "intake/intents.json", "intake/use_cases.json",
                  "recipes/contract-renewal.yaml", "new-system/answers.json", "ship/environments.yaml", "package/manifest.yaml",
                  "conversations/recordings", "data/recordings/fast-reader.jsonl", "data/recordings/strong-reader.jsonl",
                  "trials/scenarios/r01-brightfern-renew.yaml", "trials/scenarios/lock-termination-notice.yaml"] {
            XCTAssertTrue(fm.fileExists(atPath: Self.renewals + "/" + f), f)
        }
        let (tools, findings) = ToolContractParser.load(project: Self.renewals)
        XCTAssertEqual(tools.count, 5)
        XCTAssertEqual(findings.filter { !$0.ok }.map(\.message), [])
        for t in tools {
            XCTAssertTrue(fm.fileExists(atPath: Self.renewals + "/tools/fixtures/\(t.id).jsonl"), "fixture for \(t.id)")
        }
        let manifest = try String(contentsOfFile: Self.renewals + "/system.yaml", encoding: .utf8)
        XCTAssertTrue(manifest.contains("(fictitious)"))
        // No build-machine path or user folder in any file the app will carry (release-check scans the built bundle too).
        let e = try XCTUnwrap(fm.enumerator(atPath: Self.renewals))
        for case let rel as String in e where !rel.hasPrefix("emulator-state") && !rel.contains("__pycache__") {
            var dir: ObjCBool = false
            guard fm.fileExists(atPath: Self.renewals + "/" + rel, isDirectory: &dir), !dir.boolValue,
                  let s = try? String(contentsOfFile: Self.renewals + "/" + rel, encoding: .utf8) else { continue }
            XCTAssertFalse(s.contains("/Users/"), rel)
        }
    }

    // MARK: Agent design (Agents › Architecture, Factory › Agent run)

    func testTheRenewalsDeskHasAnArchitecture() throws {
        let p = try SystemProject.load(Self.renewals, readOnly: true)
        let a = try XCTUnwrap(DesignRun.architecture(p))
        XCTAssertEqual(a.recipeId, "contract-renewal")
        XCTAssertEqual(a.problems, [], "\(a.problems)")
        XCTAssertEqual(Set(a.roles.map(\.id)).isSuperset(of: ["split_schedule", "read_terms", "prove", "floors", "second_read", "price", "decide", "router"]), true,
                       "\(a.roles.map(\.id))")
        XCTAssertEqual(a.gates.map(\.id), ["procurement_approval"])
        XCTAssertEqual(a.contract("decide")?.by, "code", "the decision is policy code, never a model")
    }

    func testTheRenewalsDeskRunsAsADagOnTheEmulator() throws {
        let p = try SystemProject.load(Self.renewals, readOnly: true)
        let base = tmp("runs")
        let r = try DesignRun.run(project: p, options: DesignRunOptions(requestId: "r01", base: base, runId: "t1"))
        XCTAssertEqual(r.result.status, "done", "\(r.result.stopReason ?? "") \(r.result.events.filter { $0.kind == "contract" || $0.kind == "escalate" })")
        XCTAssertEqual(r.result.outputs["decision"]?.string, "renew", "Brightfern renews (r01)")
        let q = try XCTUnwrap(r.decisions.last)
        XCTAssertEqual(q.verdict, .person, "the register write is high stakes: procurement signs off")
        XCTAssertTrue(r.labels.contains { $0.contains("not model output") })
        for f in ["manifest.json", "inputs/request.json", "dag.json", "calls.jsonl", "decisions.jsonl"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: r.folder + "/" + f), f)
        }
        // Code on L1; the readers from their recordings.
        XCTAssertGreaterThan(r.savings.calls[.l1] ?? 0, 0)
    }

    /// The second read runs only when a term failed the floors: on r01 it answers `skipped` (the path the case took), and
    /// a seeded fault on the fast reader climbs a tier and the adjudicator keeps the retry.
    func testTheConditionalSecondReadAndTheSeededFault() throws {
        let p = try SystemProject.load(Self.renewals, readOnly: true)
        let r = try DesignRun.run(project: p, options: DesignRunOptions(requestId: "r01", base: tmp("skip"), runId: "s1"))
        XCTAssertEqual(r.result.nodes["second_read"]?.result, "skipped")
        XCTAssertEqual(r.result.nodes["price"]?.status, .done)
        let f = try DesignRun.run(project: p, options: DesignRunOptions(requestId: "r01", seedFault: true, base: tmp("fault"), runId: "f1"))
        XCTAssertTrue(f.result.events.contains { $0.kind == "climb" && $0.node == "read_terms" }, "\(f.result.events.prefix(8))")
        XCTAssertEqual(f.result.status, "done")
        XCTAssertEqual(f.decisions.first { $0.caseId.hasSuffix("read_terms:contract") }?.verdict, .accept)
    }

    func testTheAdjudicatorAgreesWithTheRenewalsSeededCases() throws {
        let d = try XCTUnwrap(FileManager.default.contents(atPath: Self.renewals + "/agent-design/seeded-disagreements.json"))
        let (m, who) = AdjudicatorAgreement.measure(try JSONValue(data: d))
        XCTAssertEqual(m.total, 12)
        XCTAssertTrue(who.contains("not the owner's decisions"), "the labels say who made them")
        XCTAssertEqual(m.misses.map(\.id), [], "\(m.misses)")
    }

    // MARK: Help

    func testTheHelpNamesBothBundledDesks() throws {
        let help = try text("docs/help/25_agent-design.md")
        XCTAssertTrue(help.contains("Vendor renewals"), "Agent design help names the renewals desk")
        XCTAssertTrue(help.contains("Resources/examples/vendor-renewals"))
    }
}
