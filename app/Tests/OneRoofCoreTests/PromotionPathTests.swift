import XCTest
import CryptoKit
@testable import OneRoofCore

/// LAB-2635 · V2 F9 batch 2 · Ship › Path: environments as zones (local · staging · customer VM), promotion wires whose
/// exam bar, package check and trials gate never come off, a canary block, and a rollback wire that cannot be deleted
/// (C15). Promotion along the path keeps T7's trials gate. Every write goes to a copy of the reference; the reference is
/// hashed before and after.
final class PromotionPathTests: XCTestCase {
    static var reference: String { ReferenceManifestTests.reference }
    var tmp = ""

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("f9b2p-\(UUID().uuidString.prefix(8))").path
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func acmeCopy() throws -> String {
        let p = tmp + "/acme-\(UUID().uuidString.prefix(6))"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        try? FileManager.default.removeItem(atPath: p + "/emulator-state")
        return p
    }

    static func fingerprint(_ root: String) -> String { F9Batch1Tests.fingerprint(root) }

    /// A copy whose composer passes all three gates: real-mode exam evidence (F6's stand-in), bars a finite sample can
    /// clear, and the Ship-gate trials passed in real mode with stand-in slots (T7).
    func readyCopy() throws -> (String, PackageComposer) {
        let p = try acmeCopy()
        var manifest = try XCTUnwrap(SystemProjectChecks.read(p, "package/manifest.yaml"))
        manifest = manifest.setting(["evals": .object(["intents": .object(["intent_out_of_scope_recall": 0.99, "intent_restricted_recall": 0.99]),
                                                       "dockets": .object(["docket_f1": 0.85]),
                                                       "documents": .object(["key_field_hallucination_max": 0.01, "adversarial_held": 1.0])])])
        try BuildPlaceFiles.write(manifest, project: p, rel: "package/manifest.yaml")
        try T7.passAllInReal(p)
        let c = PackageComposer.load(project: p, evidence: F6BuildPlacesTests.realEvidence())
        XCTAssertTrue(c.allGatesPass, (c.examGate.reasons + c.packageGate.reasons + c.trialsGate.reasons).joined(separator: "; "))
        return (p, c)
    }

    // MARK: The default path on Acme

    func testAcmeGetsTheDefaultPathWithRollbacksAndTheThreeChipsOnEveryWire() throws {
        let path = PromotionPath.load(project: Self.reference)
        XCTAssertTrue(path.readOnly)
        XCTAssertTrue(path.isDefault, "Acme has no ship/environments.yaml: the default path is drawn")
        XCTAssertEqual(path.ordered.map(\.id), ["local", "staging", "customer-vm"])
        XCTAssertEqual(path.ordered.map(\.name), ["Local · emulator", "Staging", "Customer VM"])
        for w in path.wires { XCTAssertEqual(w.missingRequired, [], w.id); XCTAssertTrue(w.conditions.contains(.trialsGate)) }
        XCTAssertEqual(path.wire("staging", "customer-vm")?.canary, Canary(percent: 10, errorMax: 0.02))
        XCTAssertTrue(path.wire("staging", "customer-vm")?.conditions.contains(.soak(hours: 24)) == true)
        XCTAssertEqual(path.checkProblems, [], "C15 and C14 hold on the default path")
        XCTAssertEqual(path.problems, [])
        XCTAssertEqual(path.warnings, ["Staging holds no secret block for ANTHROPIC_API_KEY (named in the package's env)",
                                       "Customer VM holds no secret block for ANTHROPIC_API_KEY (named in the package's env)"])
        let g = path.graph(packageVersion: "2015.1")
        XCTAssertEqual(g.frames.filter { $0.kind == .zone }.map(\.id), ["zone:env:local", "zone:env:staging", "zone:env:customer-vm"])
        for env in ["staging", "customer-vm"] {
            let w = try XCTUnwrap(g.wire(PromotionPath.rollbackWire(env)), env)
            XCTAssertTrue(w.isSendBack, "drawn dashed and reverse")
            XCTAssertEqual(w.to.block, PromotionPath.freightBlock(env))
            XCTAssertEqual(w.properties["chip"]?.string, "rollback · previous freight")
        }
        XCTAssertNil(g.wire(PromotionPath.rollbackWire("local")), "nothing promotes into local")
        XCTAssertEqual(g.wire("promote:local>staging")?.properties["chip"]?.string, "exam bar · package check · trials gate")
        XCTAssertNotNil(g.block("canary:staging>customer-vm"))
        XCTAssertEqual(g.wire("into:staging>customer-vm")?.to.block, "env:customer-vm")
        XCTAssertNotNil(g.frame(PromotionPath.pinnedLane))
        // Nothing promotes on the reference.
        var ref = path
        XCTAssertThrowsError(try ref.connect("staging", "local"))
        XCTAssertThrowsError(try ref.removeRollback("staging")) { XCTAssertTrue("\($0.localizedDescription)".contains("read-only")) }
    }

    // MARK: The rollback wire can't be deleted (C15)

    func testRemovingTheRollbackIsRefused() throws {
        let before = Self.fingerprint(Self.reference)
        let p = try acmeCopy()
        var path = PromotionPath.load(project: p, readOnly: false)
        XCTAssertThrowsError(try path.removeRollback("staging")) { e in
            XCTAssertTrue(e.localizedDescription.hasPrefix("C15 refuses: the rollback wire can't be deleted"), e.localizedDescription)
        }
        XCTAssertThrowsError(try path.setRollback("customer-vm", to: "")) { XCTAssertTrue($0.localizedDescription.hasPrefix("C15 refuses")) }
        XCTAssertThrowsError(try path.setRollback("customer-vm", to: "customer-vm")) { XCTAssertEqual($0.localizedDescription, "C15 refuses: Customer VM can't roll back to itself") }
        XCTAssertThrowsError(try path.setRollback("customer-vm", to: "prod-eu")) { XCTAssertTrue($0.localizedDescription.contains("not an environment")) }
        XCTAssertEqual(path.environment("staging")?.rollback, EnvironmentsModel.previousFreight, "unchanged")
        // Pointing it elsewhere is fine: the customer VM rolls back to what staging runs.
        try path.setRollback("customer-vm", to: "staging")
        XCTAssertEqual(path.graph().wire(PromotionPath.rollbackWire("customer-vm"))?.to.block, "env:staging")
        // Staging can't be removed while the customer VM rolls back to it.
        XCTAssertThrowsError(try path.removeEnvironment("staging")) { XCTAssertTrue($0.localizedDescription.hasPrefix("C15 refuses")) }
        // A new zone wired in gets a rollback by itself.
        let eu = try path.addEnvironment(kind: "customer-vm", title: "Customer VM (EU)")
        try path.connect("staging", eu)
        XCTAssertEqual(path.environment(eu)?.rollback, EnvironmentsModel.previousFreight)
        XCTAssertThrowsError(try path.connect(eu, "staging")) { XCTAssertTrue($0.localizedDescription.contains("never loops")) }
        XCTAssertEqual(try path.save(project: p), [PromotionPath.file])
        XCTAssertEqual(try path.save(project: p), [], "an unchanged path writes nothing")
        // Read back: F2's model and the check agree.
        let back = PromotionPath.load(project: p, readOnly: false)
        XCTAssertFalse(back.isDefault)
        XCTAssertEqual(back.environments, path.environments)
        XCTAssertEqual(back.wires, path.wires)
        XCTAssertEqual(EnvironmentsModel(json: SystemProjectChecks.read(p, PromotionPath.file))?.environments.map(\.id), ["local", "staging", "customer-vm", eu])
        let report = ProjectCheck.run(project: p)
        XCTAssertEqual(report.all.filter { $0.check == "C15" || $0.check == "C14" }.map(\.message), [])
        XCTAssertTrue(SystemProjectChecks.checkManifest(p).ok, SystemProjectChecks.checkManifest(p).problems.map(\.message).joined(separator: "; "))
        XCTAssertEqual(CrossPlaceChecks.run(project: p).problems.filter { $0.check == "X9" }.map(\.message), [], "ship/environments.yaml matches its schema")
        // A file edited by hand to drop the rollback: C15 says so, and the path refuses to save on top of it.
        var raw = try XCTUnwrap(SystemProjectChecks.read(p, PromotionPath.file))
        var envs = raw["environments"]?.array ?? []
        envs[1] = envs[1].setting(["rollback": .null])
        raw = raw.setting(["environments": .array(envs)])
        try BuildPlaceFiles.write(raw, project: p, rel: PromotionPath.file)
        var broken = PromotionPath.load(project: p, readOnly: false)
        XCTAssertTrue(broken.checkProblems.contains { $0.hasPrefix("C15: staging is promoted into but has no rollback path") }, broken.checkProblems.joined(separator: "\n"))
        XCTAssertTrue(ProjectCheck.run(project: p).all.contains { $0.check == "C15" })
        try broken.setConfig("region", "us-west", in: "staging")
        XCTAssertThrowsError(try broken.save(project: p)) { XCTAssertTrue($0.localizedDescription.contains("C15")) }
        XCTAssertEqual(Self.fingerprint(Self.reference), before, "the reference is never written")
    }

    // MARK: Promotion keeps the trials gate

    func testPromotionWithoutTheTrialsGateIsRefused() throws {
        let p = try acmeCopy()
        var path = PromotionPath.load(project: p, readOnly: false)
        // The chip never comes off.
        XCTAssertThrowsError(try path.removeCondition(.trialsGate, from: "local", to: "staging")) {
            XCTAssertTrue($0.localizedDescription.hasPrefix("the trials gate stays on every promotion"), $0.localizedDescription)
        }
        XCTAssertThrowsError(try path.removeCondition(.examBar, from: "local", to: "staging"))
        XCTAssertThrowsError(try path.removeCondition(.packageCheck, from: "staging", to: "customer-vm"))
        try path.removeCondition(.soak(hours: 24), from: "staging", to: "customer-vm")
        XCTAssertFalse(path.wire("staging", "customer-vm")!.conditions.contains(.soak(hours: 24)), "an added chip can come off")
        // A file edited by hand to leave the trials gate off: the wire is a problem and a promotion along it is refused,
        // even when every other gate opens.
        let (ready, composer) = try readyCopy()
        let raw: JSONValue = .object(["format": 1, "environments": .array([
            .object(["id": "local", "kind": "local", "promotes_to": .array([.string("staging")])]),
            .object(["id": "staging", "kind": "staging", "promotes_to": .array([]), "rollback": "previous-freight"])]),
            "promotions": .array([.object(["from": "local", "to": "staging", "conditions": .array([.string("exam_bar"), .string("package_check")])])])])
        try BuildPlaceFiles.write(raw, project: ready, rel: PromotionPath.file)
        var hand = PromotionPath.load(project: ready, readOnly: false)
        XCTAssertEqual(hand.wire("local", "staging")?.missingRequired, [.trialsGate])
        XCTAssertTrue(hand.problems.contains { $0.contains("has no trials gate") }, hand.problems.joined(separator: "\n"))
        XCTAssertThrowsError(try hand.promote(from: "local", to: "staging", composer: composer, project: ready)) {
            XCTAssertTrue($0.localizedDescription.contains("the wire has no trials gate: Ship never promotes without"), $0.localizedDescription)
        }
        XCTAssertNil(SystemProjectChecks.read(ready, PromotionPath.promotionsFile), "nothing recorded")
        // With the chip back, the same composer promotes.
        try hand.addCondition(.trialsGate, from: "local", to: "staging")
        try hand.promote(from: "local", to: "staging", composer: composer, project: ready)
        XCTAssertEqual(hand.current("staging")?.version, "2015.1")
    }

    func testTheTrialsGateHoldsAPromotionAlongThePathUntilTheShipGateTrialsPass() throws {
        let p = try acmeCopy()
        var manifest = try XCTUnwrap(SystemProjectChecks.read(p, "package/manifest.yaml"))
        manifest = manifest.setting(["evals": .object(["intents": .object(["intent_out_of_scope_recall": 0.99, "intent_restricted_recall": 0.99]),
                                                       "dockets": .object(["docket_f1": 0.85]),
                                                       "documents": .object(["key_field_hallucination_max": 0.01, "adversarial_held": 1.0])])])
        try BuildPlaceFiles.write(manifest, project: p, rel: "package/manifest.yaml")
        let held = PackageComposer.load(project: p, evidence: F6BuildPlacesTests.realEvidence())
        XCTAssertTrue(held.examGate.ok && held.packageGate.ok)
        XCTAssertFalse(held.trialsGate.ok, "no real pass yet")
        var path = PromotionPath.load(project: p, readOnly: false)
        let why = path.blocked(from: "local", to: "staging", version: held.version, composer: held)
        XCTAssertFalse(why.isEmpty)
        XCTAssertTrue(why.allSatisfy { $0.hasPrefix("Trials: ") }, why.joined(separator: "\n"))
        // The same reasons `PromotionGate.decide(…, trials:)` gives (T7).
        let decided = PromotionGate.decide(exams: held.evidence.filter(\.isReal).map(\.run), package: PackageChecks.run(held.manifest), trials: held.trials)
        XCTAssertFalse(decided.ok)
        XCTAssertEqual(Set(why), Set(decided.reasons.filter { $0.hasPrefix("Trials: ") }))
        XCTAssertThrowsError(try path.promote(from: "local", to: "staging", composer: held, project: p)) { XCTAssertTrue($0.localizedDescription.hasPrefix("Not promoted: Trials: ")) }
        // Mock-only exam results never open the exam bar on the path either (D18).
        let mock = PackageComposer.load(project: p, evidence: F6BuildPlacesTests.realEvidence(mode: "emulator (mock)"))
        XCTAssertTrue(path.blocked(from: "local", to: "staging", version: mock.version, composer: mock).contains { $0.contains(PromotionGate.emulatorReason) })
    }

    // MARK: Promote, soak, canary, roll back

    func testAPackageWalksThePathWithASoakACanaryAndRollsBack() throws {
        let before = Self.fingerprint(Self.reference)
        let (p, composer) = try readyCopy()
        var path = PromotionPath.load(project: p, readOnly: false)
        let t0 = ISO8601DateFormatter().date(from: "2026-12-05T09:00:00Z")!
        // The customer VM is held until staging runs the package.
        XCTAssertTrue(path.blocked(from: "staging", to: "customer-vm", version: "2015.1", composer: composer, now: t0).contains("2015.1 has not reached Staging yet"))
        try path.promote(from: "local", to: "staging", composer: composer, project: p, now: t0)
        XCTAssertEqual(path.current("staging"), Freight(version: "2015.1", at: "2026-12-05T09:00:00Z", how: "promoted", from: "local"))
        // F6's composer reads the same record: its customer VM ghost lifts.
        XCTAssertNil(PackageComposer.load(project: p, evidence: F6BuildPlacesTests.realEvidence()).blocked(.customerVM))
        let rows = try XCTUnwrap(SystemProjectChecks.read(p, PromotionPath.promotionsFile)?["promotions"]?.array)
        XCTAssertEqual(rows.last?["to"]?.string, "staging")
        XCTAssertEqual(rows.last?["conditions"]?.array.compactMap(\.string), ["exam bar", "package check", "trials gate"])
        XCTAssertFalse(rows.last?["trials"]?.array.isEmpty ?? true, "the trials line is recorded with the promotion")
        // The soak holds the next wire.
        let soon = t0.addingTimeInterval(3 * 3600)
        XCTAssertEqual(path.blocked(from: "staging", to: "customer-vm", version: "2015.1", composer: composer, now: soon), ["soak: 2015.1 has run on Staging for 3 h of 24"])
        XCTAssertThrowsError(try path.promote(from: "staging", to: "customer-vm", composer: composer, project: p, now: soon))
        let later = t0.addingTimeInterval(25 * 3600)
        XCTAssertEqual(path.blocked(from: "staging", to: "customer-vm", version: "2015.1", composer: composer, now: later), [])
        try path.promote(from: "staging", to: "customer-vm", composer: composer, project: p, now: later)
        XCTAssertEqual(path.canaryRunning("customer-vm")?.version, "2015.1", "the wire's canary takes 10% first")
        XCTAssertEqual(path.graph().block("env:customer-vm")?.sub, "runs 2015.1 (canary)")
        XCTAssertTrue(try path.finishCanary("customer-vm", observedErrorRate: 0.01, project: p, now: later.addingTimeInterval(3600)))
        XCTAssertEqual(path.current("customer-vm")?.how, "canary passed")
        XCTAssertNil(path.canaryRunning("customer-vm"))

        // A second version: on staging, then rolled back along the rollback wire to the previous freight.
        var next = composer
        next.version = "2015.2"
        let t1 = later.addingTimeInterval(86_400)
        try path.promote(from: "local", to: "staging", composer: next, project: p, now: t1)
        XCTAssertEqual(path.current("staging")?.version, "2015.2")
        XCTAssertEqual(path.previousFreight("staging"), "2015.1")
        try path.rollBack("staging", project: p, now: t1.addingTimeInterval(600))
        XCTAssertEqual(path.current("staging")?.version, "2015.1")
        XCTAssertEqual(path.current("staging")?.how, "rolled back")
        // Back on 2015.2 and its canary into the customer VM fails its error bar: it rolls back by itself.
        try path.promote(from: "local", to: "staging", composer: next, project: p, now: t1.addingTimeInterval(1200))
        let t2 = t1.addingTimeInterval(1200 + 25 * 3600)
        try path.promote(from: "staging", to: "customer-vm", composer: next, project: p, now: t2)
        XCTAssertFalse(try path.finishCanary("customer-vm", observedErrorRate: 0.05, project: p, now: t2.addingTimeInterval(600)))
        XCTAssertEqual(path.current("customer-vm")?.version, "2015.1")
        let last = try XCTUnwrap(SystemProjectChecks.read(p, PromotionPath.promotionsFile)?["promotions"]?.array.last)
        XCTAssertEqual(last["rolled_back_from"]?.string, "2015.2")
        XCTAssertEqual(last["why"]?.string, "canary errors 5% > 2%")
        XCTAssertThrowsError(try path.finishCanary("customer-vm", observedErrorRate: 0, project: p)) { XCTAssertTrue($0.localizedDescription.contains("no canary is running")) }
        // An approval chip holds until a person on that role card approves.
        try path.addCondition(.approvedBy(card: "escalation"), from: "staging", to: "customer-vm")
        XCTAssertThrowsError(try path.addCondition(.approvedBy(card: "nobody-card"), from: "staging", to: "customer-vm")) { XCTAssertTrue($0.localizedDescription.hasPrefix("C8 refuses")) }
        let t3 = t2.addingTimeInterval(86_400)
        XCTAssertTrue(path.blocked(from: "staging", to: "customer-vm", version: "2015.2", composer: next, now: t3).contains { $0.hasPrefix("approval: nobody on") })
        let gc = try XCTUnwrap(path.team?.role("escalation")?.people.first)
        try path.approve(version: "2015.2", for: "customer-vm", by: gc, project: p, now: t3)
        XCTAssertEqual(path.blocked(from: "staging", to: "customer-vm", version: "2015.2", composer: next, now: t3), [])
        // The fixture itself edits package/manifest.yaml and trials/; the path's own files keep their manifest entries.
        let mine = SystemProjectChecks.checkManifest(p).problems.filter { [PromotionPath.promotionsFile, PromotionPath.approvalsFile].contains($0.file) }
        XCTAssertEqual(mine.map(\.message), [])
        XCTAssertEqual(Self.fingerprint(Self.reference), before)
    }

    // MARK: Zones hold secrets and config by reference

    func testZonesHoldSecretsByReferenceAndConfigWithoutValues() throws {
        let p = try acmeCopy()
        var path = PromotionPath.load(project: p, readOnly: false)
        try path.addSecret(SecretRef(name: "ANTHROPIC_API_KEY", ref: "cluster-secret:acme/anthropic"), to: "staging")
        try path.addSecret(SecretRef(name: "ANTHROPIC_API_KEY", ref: "keychain:oneroof/acme-anthropic"), to: "local")
        XCTAssertThrowsError(try path.addSecret(SecretRef(name: "ANTHROPIC_API_KEY", ref: "cluster-secret:acme/x"), to: "staging")) { XCTAssertTrue($0.localizedDescription.contains("already holds")) }
        XCTAssertThrowsError(try path.addSecret(SecretRef(name: "TRACKER_TOKEN", ref: "sk-" + "abcdefghijklmnopqrstuvwxyz123456"), to: "staging")) {   // ae:allow-secret (a fake token: the refusal is the test)
            XCTAssertTrue($0.localizedDescription.hasPrefix("C14 refuses"), $0.localizedDescription)
        }
        XCTAssertThrowsError(try path.addSecret(SecretRef(name: "TRACKER_TOKEN", ref: "hunter2"), to: "staging")) { XCTAssertTrue($0.localizedDescription.contains("needs a reference")) }
        try path.moveSecret("ANTHROPIC_API_KEY", from: "staging", to: "customer-vm")
        XCTAssertEqual(path.environment("customer-vm")?.secrets.map(\.name), ["ANTHROPIC_API_KEY"])
        XCTAssertEqual(path.environment("staging")?.secrets, [])
        try path.addSecret(SecretRef(name: "ANTHROPIC_API_KEY", ref: "cluster-secret:acme/anthropic"), to: "staging")
        XCTAssertEqual(path.warnings, [])
        XCTAssertThrowsError(try path.setConfig("api_key", .string("sk-" + "abcdefghijklmnopqrstuvwxyz123456"), in: "staging")) { XCTAssertTrue($0.localizedDescription.hasPrefix("C14 refuses")) }   // ae:allow-secret (a fake token: the refusal is the test)
        try path.setConfig("region", .string("us-west"), in: "staging")
        try path.save(project: p)
        let text = try String(contentsOfFile: p + "/" + PromotionPath.file, encoding: .utf8)
        XCTAssertTrue(text.contains("\"ref\": \"cluster-secret:acme/anthropic\""))
        XCTAssertFalse(text.contains("sk-"), "no value is ever written")
        let g = PromotionPath.load(project: p).graph()
        XCTAssertEqual(g.frame("zone:env:staging")?.members.sorted(), ["config:staging", "env:staging", "freight:staging", "secret:staging:ANTHROPIC_API_KEY"])
        XCTAssertEqual(g.block("secret:staging:ANTHROPIC_API_KEY")?.sub, "secret · cluster secret")
        XCTAssertEqual(ProjectCheck.run(project: p).all.filter { $0.check == "C14" }.map(\.message), [])
    }
}
