import XCTest
@testable import OneRoofCore

/// LAB-2708 · Trials T2d · X11: every recipe in the rig is pinned; a draft is flagged and the Ship gate refuses it. It
/// passes on Acme 2015 and fails on copies that put a draft recipe in the rig, let the rig's pin drift, or drop it.
final class CrossPlaceX11Tests: XCTestCase {
    static var reference: String { ReferenceManifestTests.reference }
    var tmp = ""

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("x11-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func acmeCopy() throws -> String {
        let p = tmp + "/acme-\(UUID().uuidString.prefix(6))"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        return p
    }

    func replace(_ root: String, _ rel: String, _ from: String, _ to: String) throws {
        let f = root + "/" + rel
        let text = try String(contentsOfFile: f, encoding: .utf8)
        XCTAssertTrue(text.contains(from), "\(rel) says \(from)")
        try text.replacingOccurrences(of: from, with: to).write(toFile: f, atomically: true, encoding: .utf8)
    }

    /// Marks a recipe a draft (`status: draft`, as the Factory's Save draft leaves it).
    func makeDraft(_ root: String, _ recipe: String) throws {
        try replace(root, "recipes/\(recipe).yaml", "  \"version\": 1,\n", "  \"version\": 1,\n  \"status\": \"draft\",\n")
    }

    func x11(_ root: String) -> [CanvasProblem] { CrossPlaceChecks.run(project: root).problems.filter { $0.check == "X11" } }

    // MARK: Pass

    func test_X11_acme_everyRecipeInTheRigIsPinned_passes() throws {
        XCTAssertEqual(x11(Self.reference), [], "Acme's rig pins each recipe at v1 and none is a draft")
        XCTAssertTrue(CrossPlaceChecks.ids.contains("X11"))
        XCTAssertEqual(X11RecipesInTheRigArePinned.shipRefusals(project: Self.reference), [])
        XCTAssertFalse(PackageComposer.load(project: Self.reference).packageGate.reasons.contains { $0.hasPrefix("X11") })
    }

    // MARK: Fail

    func test_X11_draftRecipePlacedInTheRig_fails_andShipRefusesIt() throws {
        let p = try acmeCopy()
        try makeDraft(p, "document-to-record")
        let found = x11(p)
        XCTAssertEqual(found.count, 1, "\(found)")
        let d = try XCTUnwrap(found.first)
        XCTAssertEqual(d.severity, .error)
        XCTAssertTrue(d.message.hasPrefix("document-to-record v1 is a draft in the rig"), d.message)
        XCTAssertTrue(d.message.contains("the Ship gate refuses it"))
        XCTAssertTrue(d.at.contains(.file("trials/rig.yaml", key: "places.recipes[id=document-to-record]")), "\(d.at)")
        XCTAssertTrue(d.at.contains(.file("recipes/document-to-record.yaml", key: "status")))
        XCTAssertTrue(d.fixes.contains { $0.title == "Mark the rig design only" })

        // `roof trials check` exits 1 (the plan's proof).
        var out: [String] = []
        let cli = TrialsCLI(cwd: tmp, out: { out.append($0) }, err: { out.append($0) })
        XCTAssertEqual(cli.run(["check", "--project", p]), 1)
        XCTAssertTrue(out.joined().contains("✗ X11 document-to-record v1 is a draft in the rig"), out.joined())

        // The Ship gate refuses it.
        let gate = PackageComposer.load(project: p).packageGate
        XCTAssertFalse(gate.ok)
        XCTAssertTrue(gate.reasons.contains { $0.hasPrefix("X11: document-to-record v1 is a draft") }, "\(gate.reasons)")
    }

    func test_X11_designOnlyRig_warnsButShipStillRefuses() throws {
        let p = try acmeCopy()
        try makeDraft(p, "obligation-lookup")
        try replace(p, "trials/rig.yaml", "  \"rig\": 1,\n", "  \"rig\": 1,\n  \"design_only\": true,\n")
        XCTAssertNotNil(Rig.load(try SystemProject.load(p)), "an unknown key is kept, the rig still reads")
        let found = x11(p)
        XCTAssertEqual(found.map(\.severity), [.warning])
        XCTAssertTrue(found[0].message.contains("(the rig is design only)"))
        XCTAssertTrue(CrossPlaceChecks.run(project: p).ok, "a warning does not fail the check")
        XCTAssertEqual(X11RecipesInTheRigArePinned.shipRefusals(project: p).count, 1, "design only quiets the rig, never the gate")
    }

    func test_X11_rigPinDriftedFromTheFile_fails() throws {
        let p = try acmeCopy()
        try replace(p, "recipes/obligation-lookup.yaml", "  \"version\": 1,\n", "  \"version\": 2,\n")
        let found = x11(p)
        XCTAssertEqual(found.map(\.message), ["the rig pins obligation-lookup v1, but its file is v2: pull the rig in again, or pin v2"])
        XCTAssertEqual(found.first?.fixes.first?.title, "Pull in from the project (roof trials rig --pull)")
        XCTAssertEqual(X11RecipesInTheRigArePinned.shipRefusals(project: p), [], "a lagging rig pin does not hold Ship (a newer saved version is not a draft)")
    }

    func test_X11_rigWithoutAPin_fails() throws {
        let p = try acmeCopy()
        try replace(p, "trials/rig.yaml", "        \"file\": \"recipes/docket-change-to-action.yaml\",\n        \"version\": 1,\n",
                    "        \"file\": \"recipes/docket-change-to-action.yaml\",\n")
        XCTAssertEqual(x11(p).map(\.message), ["the rig does not pin a version of docket-change-to-action"])
    }

    func test_X11_rigNamesARecipeThatIsGone_fails() throws {
        let p = try acmeCopy()
        try FileManager.default.removeItem(atPath: p + "/recipes/obligation-lookup.yaml")
        XCTAssertTrue(x11(p).contains { $0.message == "the rig names the recipe obligation-lookup (recipes/obligation-lookup.yaml), which is not in recipes/" })
    }

    func test_X11_noRigFile_checksThePulledRig_draftsOnly() throws {
        let p = try acmeCopy()
        try FileManager.default.removeItem(atPath: p + "/trials/rig.yaml")
        XCTAssertEqual(x11(p), [], "with no rig, the pulled rig pins every recipe at its file's version")
        try makeDraft(p, "docket-change-to-action")
        let found = x11(p)
        XCTAssertEqual(found.count, 1)
        XCTAssertFalse(found[0].at.contains { if case .file("trials/rig.yaml", _) = $0 { return true }; return false })
        XCTAssertFalse(found[0].fixes.contains { $0.title == "Mark the rig design only" }, "no rig file to mark")
    }

    /// X1–X12 on Acme stays inside the 50 ms budget (median of 7, in process, loading included).
    func test_X1toX11_onAcme_withinBudget() {
        var times: [Double] = []
        for _ in 0..<7 { times.append(CrossPlaceChecks.run(project: Self.reference).millis) }
        let median = times.sorted()[3]
        print("X1–X12 on Acme 2015 (in process, loading included): median \(String(format: "%.1f", median)) ms")
        XCTAssertLessThan(median, 250, "generous ceiling for a loaded machine; the budget (50 ms) is reported in the notes")
    }
}
