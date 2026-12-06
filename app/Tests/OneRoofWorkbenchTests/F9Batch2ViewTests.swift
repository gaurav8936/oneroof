import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2635 · LAB-2643 · LAB-2636 · LAB-2637 · V2 F9 batch 2 · the four workbenches as the person sees them: Ship › Path
/// (Delete on a rollback wire is refused with C15's reason; a secret dragged onto the package is refused with C14's; a
/// package promoted along the path with the trials gate open), Ship › Connectors (a write block's fields mapped), Agents ›
/// Models (a hosted model dropped on the restricted zone is refused, C2) and the Emulator's Triggers (a schedule fired on
/// the emulator starts its recipe). Snapshots, light and dark, go to `app/build/test-artifacts/f9b2/` (gitignored).
@MainActor
final class F9Batch2ViewTests: XCTestCase {
    static var out: URL {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/f9b2")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var reference: String { WorkbenchSnapshotTests.reference }

    var tmp = ""
    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("f9b2v-\(UUID().uuidString.prefix(8))").path
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func acmeCopy() throws -> String {
        let p = tmp + "/acme-\(UUID().uuidString.prefix(6))"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        try? FileManager.default.removeItem(atPath: p + "/emulator-state")
        return p
    }

    @discardableResult
    func render<V: View>(_ v: V, _ size: CGSize, _ name: String) throws -> CGImage {
        let r = ImageRenderer(content: v.frame(width: size.width, height: size.height))
        r.scale = 2
        let img = try XCTUnwrap(r.cgImage, "rendered \(name)")
        let rep = NSBitmapImageRep(cgImage: img)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: Self.out.appendingPathComponent(name + ".png"))
        var seen = Set<UInt32>()
        for y in stride(from: 0, to: rep.pixelsHigh, by: max(1, rep.pixelsHigh / 60)) {
            for x in stride(from: 0, to: rep.pixelsWide, by: max(1, rep.pixelsWide / 60)) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                seen.insert(UInt32(c.redComponent * 31) << 10 | UInt32(c.greenComponent * 31) << 5 | UInt32(c.blueComponent * 31))
            }
        }
        XCTAssertGreaterThan(seen.count, 8, "\(name) is not blank")
        return img
    }

    func page<C: View>(_ place: String, _ tabs: [String], _ tab: String, _ theme: ThemeName, @ViewBuilder _ content: () -> C) -> some View {
        let t = theme.tokens
        return VStack(spacing: 0) {
            BuildPlaceHeader(place: place, mode: .constant(.build), tabs: tabs, tab: .constant(tab), interactive: false) {
                HStack(spacing: 14) {
                    Text("DESIGNING  Acme 2015 · my copy ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
                    Text("RUNNING ON ● Emulator · 127.0.0.1:8115 ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
                }
            }
            content()
        }
        .environment(\.wbTheme, t)
        .background(t.window.color)
    }

    static let size = CGSize(width: 1440, height: 1000)
    func fit(_ wb: WorkbenchModel) {
        wb.viewport = CGSize(width: 1440 - 232 - 300, height: 1000 - 92 - 46 - 40 - 48)
        wb.fit()
    }
    func themes(_ body: (ThemeName, String) throws -> Void) rethrows {
        for theme in [ThemeName.daylight, .midnight] { try body(theme, theme.isDark ? "dark" : "light") }
    }

    static let shipTabs = ["Package composer", "Path", "Connectors"]

    /// A copy whose composer opens all three gates (F6's real-mode evidence, bars a sample can clear, the Ship-gate
    /// trials passed in real mode on stand-in slots, T7).
    func readyProject() throws -> String {
        let p = try acmeCopy()
        var manifest = try XCTUnwrap(SystemProjectChecks.read(p, "package/manifest.yaml"))
        manifest = manifest.setting(["evals": .object(["intents": .object(["intent_out_of_scope_recall": 0.99, "intent_restricted_recall": 0.99]),
                                                       "dockets": .object(["docket_f1": 0.85]),
                                                       "documents": .object(["key_field_hallucination_max": 0.01, "adversarial_held": 0.99])])])
        try BuildPlaceFiles.write(manifest, project: p, rel: "package/manifest.yaml")
        let sp = try SystemProject.load(p)
        let all = ScenarioCodec.load(sp).scenarios
        let set = try XCTUnwrap(ShipGateSet.load(sp, scenarios: all))
        let res = RealModeRunner(project: sp, mode: .real, plan: RealSlotPlan.standIns(project: sp)).run(all.filter { set.members.contains($0.id) })
        var f = RealPassFile.load(p)
        f.record(res.suite, project: sp, run: 1, standIn: true)
        try f.save(p)
        return p
    }

    // MARK: Ship › Path (LAB-2635)

    func testThePathRefusesDeletingTheRollbackAndASecretOnThePackageAndSnapshots() throws {
        let ref = PromotionPathModel(project: Self.reference, evidence: F6Example.evidence())
        XCTAssertTrue(ref.readOnly)
        XCTAssertEqual(ref.palette.flatMap(\.1).filter(\.enabled).count, 0, "the reference adds nothing")
        try themes { theme, s in
            ref.workbench.selection = .frame(PromotionPath.zoneFrame("staging"))
            fit(ref.workbench)
            try render(page("Ship", Self.shipTabs, "Path", theme) { PromotionPathView(model: ref, theme: theme, snapshot: true) }, Self.size, "f9b2-path-reference-\(s)")
        }

        let p = try acmeCopy()
        let m = PromotionPathModel(project: p, readOnly: false, evidence: F6Example.evidence())
        fit(m.workbench)
        // Delete on the rollback wire: refused with C15's reason, nothing written.
        m.workbench.selection = .wire(PromotionPath.rollbackWire("staging"))
        m.workbench.deleteSelection()
        XCTAssertTrue(m.message?.hasPrefix("C15 refuses: the rollback wire can't be deleted") == true, m.message ?? "")
        XCTAssertNotNil(m.workbench.graph.wire(PromotionPath.rollbackWire("staging")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: p + "/" + PromotionPath.file))
        try render(page("Ship", Self.shipTabs, "Path", .daylight) { PromotionPathView(model: m, theme: .daylight, snapshot: true) }, Self.size, "f9b2-path-rollback-refused-light")
        // The trials chip is refused too.
        m.removeCondition(.trialsGate, from: "local", to: "staging")
        XCTAssertTrue(m.message?.hasPrefix("the trials gate stays on every promotion") == true, m.message ?? "")
        // A secret block in staging's zone, then dragged onto the package's pinned lane: refused (C14).
        m.workbench.selection = .frame(PromotionPath.zoneFrame("staging"))
        let add = try XCTUnwrap(m.palette.flatMap(\.1).first { $0.id == "secret" })
        XCTAssertTrue(add.enabled)
        add.action()
        XCTAssertNil(m.message, m.message ?? "")
        let block = PromotionPath.secretBlock("staging", "ANTHROPIC_API_KEY")
        XCTAssertNotNil(m.workbench.graph.block(block))
        XCTAssertEqual(m.savedFiles, [PromotionPath.file])
        fit(m.workbench)
        let lane = try XCTUnwrap(m.workbench.scene.frames[PromotionPath.pinnedLane])
        XCTAssertTrue(m.dropped([block: GraphPoint(x: lane.x + 2, y: lane.y + 2)]))
        XCTAssertTrue(m.message?.hasPrefix("C14 refuses: ANTHROPIC_API_KEY can't sit in") == true, m.message ?? "")
        XCTAssertEqual(PromotionPath.load(project: p).environment("staging")?.secrets.map(\.name), ["ANTHROPIC_API_KEY"], "still in staging")
        // Into the customer VM's zone it moves.
        let vm = try XCTUnwrap(m.workbench.scene.frames[PromotionPath.zoneFrame("customer-vm")])
        XCTAssertTrue(m.dropped([block: GraphPoint(x: vm.x + 10, y: vm.y + vm.height - 60)]))
        XCTAssertNil(m.message, m.message ?? "")
        XCTAssertEqual(PromotionPath.load(project: p).environment("customer-vm")?.secrets.map(\.name), ["ANTHROPIC_API_KEY"])
        XCTAssertEqual(ProjectCheck.run(project: p).all.filter { $0.check == "C14" || $0.check == "C15" }.map(\.message), [])
        try themes { theme, s in
            m.workbench.selection = .wire(PromotionPath.rollbackWire("customer-vm"))
            fit(m.workbench)
            try render(page("Ship", Self.shipTabs, "Path", theme) { PromotionPathView(model: m, theme: theme, snapshot: true) }, Self.size, "f9b2-path-rollback-inspector-\(s)")
        }
    }

    func testAPackageIsPromotedAlongThePathOnlyWithTheTrialsGateOpen() throws {
        let p = try acmeCopy()
        // Gates open except the trials: the run bar holds the promotion and says why.
        var manifest = try XCTUnwrap(SystemProjectChecks.read(p, "package/manifest.yaml"))
        manifest = manifest.setting(["evals": .object(["intents": .object(["intent_out_of_scope_recall": 0.99, "intent_restricted_recall": 0.99]),
                                                       "dockets": .object(["docket_f1": 0.85]),
                                                       "documents": .object(["key_field_hallucination_max": 0.01, "adversarial_held": 0.99])])])
        try BuildPlaceFiles.write(manifest, project: p, rel: "package/manifest.yaml")
        let held = PromotionPathModel(project: p, readOnly: false, evidence: F6Example.evidence())
        XCTAssertEqual(held.headline, "2015.1 held before Staging")
        XCTAssertTrue(held.line.hasPrefix("Trials: "), held.line)
        held.promote()
        XCTAssertTrue(held.message?.hasPrefix("Not promoted: Trials: ") == true, held.message ?? "")
        XCTAssertNil(SystemProjectChecks.read(p, PromotionPath.promotionsFile))
        try render(page("Ship", Self.shipTabs, "Path", .daylight) { PromotionPathView(model: held, theme: .daylight, snapshot: true) }, Self.size, "f9b2-path-held-by-trials-light")

        let r = try readyProject()
        let m = PromotionPathModel(project: r, readOnly: false, evidence: F6Example.evidence())
        let t0 = ISO8601DateFormatter().date(from: "2026-12-05T09:00:00Z")!
        m.now = { t0 }
        XCTAssertEqual(m.headline, "Ready to promote 2015.1 to Staging")
        m.promote()
        XCTAssertNil(m.message, m.message ?? "")
        XCTAssertEqual(m.path.current("staging")?.version, "2015.1")
        XCTAssertEqual(m.workbench.states[PromotionPath.envBlock("staging")], .lit)
        XCTAssertEqual(m.headline, "2015.1 held before Customer VM")
        XCTAssertEqual(m.line, "soak: 2015.1 has run on Staging for 0 h of 24")
        m.now = { t0.addingTimeInterval(25 * 3600) }
        m.promote()
        XCTAssertEqual(m.path.canaryRunning("customer-vm")?.version, "2015.1")
        XCTAssertEqual(m.workbench.states[PromotionPath.envBlock("customer-vm")], .wait)
        try themes { theme, s in
            m.workbench.selection = .block(PromotionPath.canaryBlock(m.path.wire("staging", "customer-vm")!))
            fit(m.workbench)
            try render(page("Ship", Self.shipTabs, "Path", theme) { PromotionPathView(model: m, theme: theme, snapshot: true) }, Self.size, "f9b2-path-canary-\(s)")
        }
        m.finishCanary("customer-vm", errorRate: 0.004)
        XCTAssertEqual(m.path.current("customer-vm")?.how, "canary passed")
        XCTAssertEqual(m.headline, "Every environment runs 2015.1")
    }

    // MARK: Ship › Connectors (LAB-2643)

    func testAWriteBlocksFieldsAreMappedToAConnectorAndSnapshots() throws {
        let p = try acmeCopy()
        var path = PromotionPath.load(project: p, readOnly: false)
        try path.addSecret(SecretRef(name: "TRACKER_TOKEN", ref: "cluster-secret:acme/tracker"), to: "staging")
        try path.save(project: p)
        let m = ConnectorsModel(project: p, readOnly: false)
        XCTAssertEqual(m.headline, "0 of 2 write blocks mapped")
        m.workbench.selection = .block("write:docket-change-to-action/tracker_task")
        let tracker = try XCTUnwrap(m.palette[0].1.first { $0.id == "connector.tracker" })
        XCTAssertEqual(tracker.sub, "for compliance-tracker")
        tracker.action()
        XCTAssertNil(m.message, m.message ?? "")
        let id = "compliance-tracker"
        m.map("docket-change-to-action/tracker_task", "what_changed", to: "title", on: id)
        m.map("docket-change-to-action/tracker_task", "owners", to: "assignees", on: id)
        m.map("docket-change-to-action/tracker_task", "recommended_action", to: "description", on: id)
        m.map("document-to-record/record_write", "queue", to: "labels", on: id)
        XCTAssertEqual(m.message, "document-to-record/record_write writes to contract-register · erp · vendor-risk; Tracker serves compliance-tracker")
        // The secret dropped on the connector fills its Key slot.
        fit(m.workbench)
        let c = try XCTUnwrap(m.workbench.layout.positions[ConnectorDesign.connectorBlock(id)])
        XCTAssertTrue(m.dropped([ConnectorDesign.secretBlock("TRACKER_TOKEN"): GraphPoint(x: c.x + 4, y: c.y + 4)]))
        XCTAssertEqual(m.design.connector(id)?.key, "TRACKER_TOKEN")
        XCTAssertEqual(m.headline, "1 of 2 write blocks mapped")
        XCTAssertEqual(m.savedFiles, [ConnectorDesign.file])
        XCTAssertEqual(m.workbench.states["write:docket-change-to-action/tracker_task"], .lit)
        try themes { theme, s in
            m.workbench.selection = .block("write:docket-change-to-action/tracker_task")
            fit(m.workbench)
            try render(page("Ship", Self.shipTabs, "Connectors", theme) { ConnectorsView(model: m, theme: theme, snapshot: true) }, Self.size, "f9b2-connectors-mapped-\(s)")
        }
        m.workbench.selection = .block(ConnectorDesign.connectorBlock(id))
        try render(page("Ship", Self.shipTabs, "Connectors", .daylight) { ConnectorsView(model: m, theme: .daylight, snapshot: true) }, Self.size, "f9b2-connectors-key-slot-light")
    }

    // MARK: Agents › Models (LAB-2636)

    func testAHostedModelDroppedOnTheRestrictedZoneIsRefusedAndSnapshots() throws {
        let ref = ModelCatalogueModel(project: Self.reference)
        XCTAssertEqual(ref.headline, "No hosted model in the restricted zone")
        try themes { theme, s in
            ref.workbench.selection = .block(ModelCatalogueDesign.modelBlock("claude-sonnet-4-5"))
            fit(ref.workbench)
            try render(page("Agents", ["Agent builder", "Agent types", "Record", "Models", "Team"], "Models", theme) { ModelCatalogueView(model: ref, theme: theme, snapshot: true) },
                       Self.size, "f9b2-models-reference-\(s)")
        }
        let p = try acmeCopy()
        let m = ModelCatalogueModel(project: p, readOnly: false)
        fit(m.workbench)
        let restricted = try XCTUnwrap(m.workbench.scene.frames[ModelCatalogueDesign.zoneFrame("restricted")])
        let drop = GraphPoint(x: restricted.x + 4, y: restricted.y + 4)
        XCTAssertTrue(m.dropped([ModelCatalogueDesign.modelBlock("claude-sonnet-4-5"): drop]))
        XCTAssertTrue(m.message?.hasPrefix("C2 refuses: claude-sonnet-4-5 is hosted") == true, m.message ?? "")
        XCTAssertFalse(m.design.model("claude-sonnet-4-5")!.dataClasses.contains("restricted"))
        XCTAssertEqual(m.workbench.layout.positions[ModelCatalogueDesign.modelBlock("claude-sonnet-4-5")], m.design.layout().positions[ModelCatalogueDesign.modelBlock("claude-sonnet-4-5")], "back in its lane")
        try render(page("Agents", ["Agent builder", "Agent types", "Record", "Models", "Team"], "Models", .daylight) { ModelCatalogueView(model: m, theme: .daylight, snapshot: true) },
                   Self.size, "f9b2-models-c2-refused-light")
        XCTAssertTrue(m.dropped([ModelCatalogueDesign.modelBlock("qwen3-1.7b-class"): drop]))
        XCTAssertNil(m.message, m.message ?? "")
        XCTAssertTrue(m.design.model("qwen3-1.7b-class")!.sees("restricted"))
        XCTAssertNotNil(m.workbench.graph.wire("sees:qwen3-1.7b-class>restricted"))
        // A fallback ladder with the breaker.
        m.workbench.selection = .block(ModelCatalogueDesign.modelBlock("claude-sonnet-4-5"))
        m.addRung("claude-haiku-4-5", to: "claude-sonnet-4-5")
        XCTAssertNil(m.message, m.message ?? "")
        XCTAssertNotNil(m.workbench.graph.block(ModelCatalogueDesign.breakerBlock))
        XCTAssertEqual(m.savedFiles, ["models.yaml"])
        try themes { theme, s in
            m.workbench.selection = .block(ModelCatalogueDesign.modelBlock("claude-sonnet-4-5"))
            fit(m.workbench)
            try render(page("Agents", ["Agent builder", "Agent types", "Record", "Models", "Team"], "Models", theme) { ModelCatalogueView(model: m, theme: theme, snapshot: true) },
                       Self.size, "f9b2-models-ladder-\(s)")
        }
    }

    // MARK: Emulator › Triggers (LAB-2637)

    func testAScheduleFiredOnTheEmulatorStartsItsRecipeAndSnapshots() throws {
        let p = try acmeCopy()
        let sp = try SystemProject.load(p, readOnly: false)
        let e = EmulatorEngine(project: sp, stateDir: nil)
        let m = TriggersModel(project: p, readOnly: false, engine: e)
        let monday = ISO8601DateFormatter().date(from: "2026-12-07T07:00:20Z")!
        m.now = { monday }
        XCTAssertEqual(m.palette[0].1.map(\.label), ["Intake request", "Linear label", "Schedule", "Webhook", "File in a folder", "Record threshold", "Exam failed", "Watch drifted"])
        m.add(.schedule)
        m.add(.recordThreshold)
        XCTAssertNil(m.message, m.message ?? "")
        XCTAssertEqual(m.savedFiles, [TriggerDesign.file])
        let fired = m.runDue()
        XCTAssertEqual(fired.map(\.outcome), ["started"], fired.map(\.detail).joined(separator: "; "))
        XCTAssertEqual(fired.first?.recipe, "docket-change-to-action")
        XCTAssertEqual(m.headline, "schedule started docket-change-to-action")
        XCTAssertEqual(m.workbench.states[TriggerDesign.targetBlock("recipe:docket-change-to-action")], .lit)
        let cid = try XCTUnwrap(fired.first?.caseId)
        XCTAssertEqual(e.call("GET", "/cases/\(cid)")["path"]?["at"]?.string, "review")
        XCTAssertEqual(m.runDue().count, 0, "fired already this minute")
        try themes { theme, s in
            m.workbench.selection = .block(TriggerDesign.triggerBlock("schedule"))
            fit(m.workbench)
            try render(page("Emulator", ["System map", "Dataset", "Triggers"], "Triggers", theme) { TriggersView(model: m, theme: theme, snapshot: true) },
                       Self.size, "f9b2-triggers-schedule-fired-\(s)")
        }
    }
}
