import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2798 · LAB-2799 · V2 last extras as the person sees them: two Designers open on two projects that declare the
/// same port type with different widenings (each canvas wires by its own), the Designer's "Draw this repo" button
/// (a scripted drafter, a proposal card, one undo step, Compare against the recipe as it was), port types edited and
/// deleted in the type editor (deleting one in use is refused), and presentation mode following the current block on
/// a large graph. Snapshots, light and dark, go to `app/build/test-artifacts/last-extras/` (gitignored).
@MainActor
final class LastExtrasViewTests: XCTestCase {
    static var out: URL {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/last-extras")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var reference: String { WorkbenchSnapshotTests.reference }

    var tmp = ""
    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("lastxv-\(UUID().uuidString.prefix(8))").path
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func acmeCopy(_ name: String = "acme-\(UUID().uuidString.prefix(6))") throws -> String {
        let p = tmp + "/" + name
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        try? FileManager.default.removeItem(atPath: p + "/emulator-state")
        if var sys = SystemProjectChecks.read(p, "system.yaml"), sys["read_only"] != nil {
            sys = sys.setting(["read_only": false]); try BuildPlaceFiles.write(sys, project: p, rel: "system.yaml")
            _ = try? ProjectManifest.refresh(project: p, paths: ["system.yaml"])
        }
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

    func themes(_ body: (ThemeName, String) throws -> Void) rethrows {
        for theme in [ThemeName.daylight, .midnight] { try body(theme, theme.isDark ? "dark" : "light") }
    }

    func designer(_ project: String, _ recipe: String = "docket-change-to-action", viewport: CGSize = CGSize(width: 1440 - 232 - 300, height: 900 - 46 - 30 - 40)) throws -> WorkbenchModel {
        let m = try WorkbenchModel.designer(recipe: URL(fileURLWithPath: project + "/recipes/\(recipe).yaml"))
        m.viewport = viewport
        m.fit()
        return m
    }

    static func types(widensTo: [String]) -> ProjectTypes {
        ProjectTypes(portTypes: [ProjectPortType(id: "summary", carries: "a summary", widensTo: widensTo)],
                     agentTypes: [ProjectAgentType(id: "summariser", name: "Summariser", kind: .lm, takes: [NamedPortDecl("document", .document)],
                                                   gives: [NamedPortDecl("summary", PortType("summary"))])])
    }

    // MARK: LAB-2798

    func testTwoDesignersOnTwoProjectsEachWireByTheirOwnPortTypes() throws {
        let a = try acmeCopy("a"), b = try acmeCopy("b")
        try Self.types(widensTo: ["document"]).save(project: a)
        try Self.types(widensTo: []).save(project: b)
        // Both open at once, in one process.
        let ma = try designer(a), mb = try designer(b)
        XCTAssertEqual(ma.portTypes.type(PortType("summary"))?.widensTo, ["document"])
        XCTAssertEqual(mb.portTypes.type(PortType("summary"))?.widensTo, [])
        var ids: [BlockID] = []
        for m in [ma, mb] {
            let t = try XCTUnwrap(m.palette.first { $0.section == "Your types" }?.items.first)
            ids.append(try XCTUnwrap(m.fail { try m.editor.add(t, at: GraphPoint(x: 0, y: 760)) }))
        }
        let to = PortRef("shortlist", "provisions")
        ma.connect(PortRef(ids[0], "summary"), to)
        mb.connect(PortRef(ids[1], "summary"), to)
        XCTAssertTrue(ma.graph.wires.contains { $0.from == PortRef(ids[0], "summary") && $0.to == to }, "A: summary widens to document")
        XCTAssertFalse(mb.graph.wires.contains { $0.from == PortRef(ids[1], "summary") && $0.to == to }, "B: refused")
        XCTAssertTrue(mb.message?.contains("summary") ?? false, mb.message ?? "no message")
        // Neither canvas's R0 complains about its own type; a third Designer on a plain copy does.
        ma.checkNow(announce: false); mb.checkNow(announce: false)
        XCTAssertFalse(ma.problems.contains { $0.check == "R0" && $0.message.contains("summary") })
        XCTAssertFalse(mb.problems.contains { $0.check == "R0" && $0.message.contains("summary") })
        let mp = try designer(try acmeCopy("plain"))
        XCTAssertTrue(mp.portTypes.isEmpty)
        XCTAssertFalse(mp.portTypes.feeds(PortType("summary"), .document))
        XCTAssertTrue(ma.portTypes.feeds(PortType("summary"), .document), "A's scope is unchanged by opening others")
    }

    // MARK: LAB-2799 Draw this repo

    static func scriptedDrafter() -> ScriptedDrafter {
        ScriptedDrafter([
            { _ in },
            { g in
                if let i = g.ghosts.firstIndex(where: { $0.id == "reasoner" }) {
                    var b = g.ghosts.remove(at: i); b.kind = .lm; b.label = "reasoner"; g.blocks.insert(b, at: 1)
                    g.roles.append(GraphRole(id: "reasoner", by: "model", model: "claude-sonnet-4-5"))
                }
                g.ghosts.removeAll()
                g.wires.removeAll { $0.from.block == "reasoner" || $0.to.block == "reasoner" }
                let order = ["observer", "reasoner", "executor", "learner"]
                for (a, b) in zip(order, order.dropFirst()) where g.wire("\(a)>\(b)") == nil {
                    let o = g.block(a)!.ports.outputs.first { o in g.block(b)!.ports.inputs.contains { $0.name == o.name } }!.name
                    g.wires.append(GraphWire(id: "\(a)>\(b)", from: PortRef(a, o), to: PortRef(b, o)))
                }
                g.blocks.removeAll { $0.id.contains("-") && $0.typeRef?.part == .role }
                let ids = Set(g.blocks.map(\.id))
                g.roles.removeAll { !ids.contains($0.id) }
                g.wires.removeAll { !ids.contains($0.from.block) || !ids.contains($0.to.block) }
                g.frames = [GraphFrame(id: "budget", kind: .budget, members: g.blocks.map(\.id), budget: Budget(["minutes": 5, "dollars": 0.2, "rounds": 1]))]
            },
        ])
    }

    func testDrawThisRepoInTheDesignerProposesThenAppliesAsOneUndoStepWithCompare() throws {
        let p = try acmeCopy()
        let repo = tmp + "/repo"
        for (rel, text) in [("lab/plugin.py", CodeImport.examples[.labPipeline]!), ("desk/graph.py", CodeImport.examples[.stateGraph]!),
                            ("crew/crew.yaml", CodeImport.examples[.crew]!), ("README.md", "# a repo")] {
            let f = repo + "/" + rel
            try FileManager.default.createDirectory(atPath: (f as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try text.write(toFile: f, atomically: true, encoding: .utf8)
        }
        let m = try designer(p, "obligation-lookup")
        XCTAssertEqual(m.drawRepoFolder, (p as NSString).standardizingPath, "no repository above the copy: the project itself")
        XCTAssertTrue(m.drawRepoDrafter is ImportsOnlyDrafter, "the app's default calls no agent")
        // The project folder holds no definition: refused with why, nothing changes.
        let before = m.graph, steps = m.undoSteps
        XCTAssertNil(m.drawThisRepo())
        XCTAssertTrue(m.drawn?.refusal?.contains("no definition") ?? false)
        // A picked folder, the scripted drafter (never a paid agent).
        m.drawRepoPick = repo
        m.drawRepoDrafter = Self.scriptedDrafter()
        let prop = try XCTUnwrap(m.drawThisRepo())
        XCTAssertEqual(prop.imports.map(\.format), [.labPipeline, .stateGraph, .crew])
        XCTAssertEqual(prop.rounds, 2)
        XCTAssertTrue(prop.log.contains { $0.hasPrefix("check 1: FAIL") }, prop.log.joined(separator: "\n"))
        XCTAssertFalse(prop.diff.isEmpty)
        XCTAssertEqual(m.graph, before, "proposing changes nothing on the canvas")
        XCTAssertEqual(m.undoSteps, steps)
        try themes { theme, mode in
            try render(DesignerInspector(model: m, scrolls: false, interactive: false).environment(\.wbTheme, theme.tokens)
                        .environment(\.colorScheme, theme.isDark ? .dark : .light), CGSize(width: 320, height: 1250), "lastx-draw-repo-proposal-\(mode)")
        }
        // Apply: one undo step, Compare opens against the recipe as it was.
        m.applyDrawnRepo()
        XCTAssertEqual(Set(m.graph.blocks.map(\.id)), Set(prop.graph.blocks.map(\.id)))
        XCTAssertEqual(m.undoSteps, steps + 1)
        XCTAssertEqual(m.versions.base?.label, "before Draw this repo")
        XCTAssertNotNil(m.diffOverlay)
        XCTAssertTrue(m.drawn?.applied ?? false)
        try themes { theme, mode in
            try render(WorkbenchView(model: m, theme: theme, snapshot: true), CGSize(width: 1440, height: 900), "lastx-draw-repo-applied-\(mode)")
        }
        m.undo()
        XCTAssertEqual(m.graph.blocks.map(\.id), before.blocks.map(\.id), "one ⌘Z gives the recipe back")
        try (prop.log.joined(separator: "\n") + "\n").write(to: Self.out.appendingPathComponent("lastx-draw-repo-designer.txt"), atomically: true, encoding: .utf8)
    }

    // MARK: LAB-2799 port types: edit and delete

    func testPortTypesCanBeEditedAndDeletedAndOneInUseIsNotDeleted() throws {
        let p = try acmeCopy()
        let e = AgentTypeEditorModel(project: p)
        e.newPortId = "summary"; e.newPortCarries = "a summary"; e.addPortType()
        e.newPortId = "memo"; e.newPortCarries = "a memo nobody uses"; e.addPortType()
        e.id = "summariser"; e.name = "Summariser"
        e.takes = [PortRow(name: "document", type: "document")]; e.gives = [PortRow(name: "summary", type: "summary")]
        XCTAssertTrue(e.save(), e.message ?? "")
        // In use: refused, every use named, nothing removed.
        XCTAssertFalse(e.deletePortType("summary"))
        XCTAssertTrue(e.messageIsError)
        XCTAssertTrue(e.message?.contains("agent type summariser (port summary)") ?? false, e.message ?? "")
        XCTAssertTrue(e.types.portTypes.contains { $0.id == "summary" })
        try themes { theme, mode in
            try render(AgentTypeEditorView(model: e, theme: theme, snapshot: true), CGSize(width: 1440, height: 860), "lastx-port-delete-refused-\(mode)")
        }
        // Edit: what it carries and a widening; a rename while in use is refused.
        e.editPortType("summary")
        XCTAssertEqual(e.editingPort, "summary")
        XCTAssertEqual(e.newPortCarries, "a summary")
        e.newPortId = "precis"; e.addPortType()
        // LAB-2802 (polish): a rename of a type in use now rewrites every reference, as one undo step.
        XCTAssertFalse(e.messageIsError, e.message ?? "")
        XCTAssertTrue(e.types.portTypes.contains { $0.id == "precis" })
        e.undo()
        XCTAssertTrue(e.types.portTypes.contains { $0.id == "summary" })
        e.editPortType("summary")
        e.newPortId = "summary"; e.newPortCarries = "a one-paragraph summary a person can read"; e.newPortWidens = "document"
        try themes { theme, mode in
            try render(AgentTypeEditorView(model: e, theme: theme, snapshot: true), CGSize(width: 1440, height: 860), "lastx-port-edit-\(mode)")
        }
        e.addPortType()
        XCTAssertFalse(e.messageIsError, e.message ?? "")
        XCTAssertNil(e.editingPort)
        // Not used: deleted.
        XCTAssertTrue(e.deletePortType("memo"))
        XCTAssertTrue(e.savePortTypes(), e.message ?? "")
        let disk = ProjectTypes.load(project: p)
        XCTAssertEqual(disk.portTypes.map(\.id), ["summary"])
        XCTAssertEqual(disk.portTypes.first?.carries, "a one-paragraph summary a person can read")
        XCTAssertEqual(disk.portTypes.first?.widensTo, ["document"])
        XCTAssertEqual(disk.agentTypes.map(\.id), ["summariser"], "the agent type is kept")
        // A port type a recipe declares is in use too.
        try BuildPlaceFiles.write(.object(["id": "uses-loose", "stages": .array([.object(["id": "s", "inputs": .array([.object(["name": "m", "type": "loose"])])])])]),
                                  project: p, rel: "recipes/zz-uses-loose.yaml")
        e.newPortId = "loose"; e.newPortCarries = "used by a recipe"; e.addPortType()
        XCTAssertFalse(e.deletePortType("loose"))
        XCTAssertTrue(e.message?.contains("recipes/zz-uses-loose.yaml (port m)") ?? false, e.message ?? "")
    }

    // MARK: LAB-2799 presentation follows the current block

    func testPresentationFollowsTheCurrentBlockOnALargeGraph() throws {
        let p = try acmeCopy()
        // A small viewport makes the docket a large graph: fitted whole, it is below the readable zoom.
        let m = try designer(p, viewport: CGSize(width: 720, height: 440))
        XCTAssertLessThan(m.fitZoom, PresentationModel.followBelowZoom)
        let pr = m.startPresentation()
        XCTAssertTrue(pr.follow, "a large graph follows its current block")
        XCTAssertEqual(m.zoom, m.fitZoom, accuracy: 0.0001, "the opening card shows the whole graph")
        while pr.step.block != "mapper" && !pr.atEnd { pr.next() }
        XCTAssertEqual(pr.step.block, "mapper")
        let r = try XCTUnwrap(CanvasNavigation.bounds(of: ["mapper"], in: m.scene))
        XCTAssertTrue(m.visibleRect.contains(r), "the current block is in view")
        XCTAssertGreaterThan(m.zoom, m.fitZoom + 0.1, "zoomed in on it")
        // The next step scrolls on to the next block.
        let pan = m.pan
        pr.next()
        let r2 = try XCTUnwrap(pr.step.block.flatMap { CanvasNavigation.bounds(of: [$0], in: m.scene) })
        XCTAssertTrue(m.visibleRect.contains(r2))
        XCTAssertNotEqual(m.pan, pan, "the view moved with the walk")
        try themes { theme, mode in
            try render(PresentationView(model: m, presentation: pr, snapshot: true).environment(\.wbTheme, theme.tokens)
                        .environment(\.colorScheme, theme.isDark ? .dark : .light), CGSize(width: 720, height: 486), "lastx-presentation-follow-\(mode)")
        }
        // Follow off: the whole graph again.
        pr.follow = false
        XCTAssertEqual(m.zoom, m.fitZoom, accuracy: 0.0001)
        pr.follow = true
        pr.last()
        XCTAssertEqual(m.zoom, m.fitZoom, accuracy: 0.0001, "the closing card shows the whole graph")
        m.stopPresentation()
        // A small graph in a roomy view does not follow.
        let small = try designer(p, "obligation-lookup", viewport: CGSize(width: 1600, height: 1000))
        let ps = small.startPresentation()
        XCTAssertEqual(ps.follow, small.fitZoom < PresentationModel.followBelowZoom)
        XCTAssertFalse(ps.follow, "obligation-lookup fits readably at 1600 × 1000")
        small.stopPresentation()
    }

    // MARK: LAB-2799 the contract board: C2 on a class raise, X1 fixed in one click

    func testTheBoardChecksAClassRaiseAgainstItsRecipesAndFixesX1InOneClick() throws {
        let f5 = IntakeAgentsBuildViewTests()
        let p = try acmeCopy()
        let m = try IntakeBuildModel(project: p)
        // C2, right on the board: the docket's warrant writer may see public data only.
        XCTAssertEqual(m.board.routedRecipes("regulatory_dockets"), ["docket-change-to-action", "obligation-lookup"])
        XCTAssertFalse(m.setDataClass("regulatory_dockets", "confidential"))
        XCTAssertTrue(m.messageIsRefusal)
        XCTAssertTrue(m.message?.contains("docket-change-to-action: Confidential data reaches") ?? false, m.message ?? "")
        XCTAssertEqual(m.board.lanes.first { $0.id == "regulatory_dockets" }?.dataClass, "public")
        // A lane with no recipe takes any raise.
        XCTAssertTrue(m.addUseCase("held", title: "Held", recipe: nil, restricted: true))
        XCTAssertTrue(m.setDataClass("held", "restricted"), m.message ?? "")
        // X1: a new lane routed to the docket recipe, which serves regulatory_dockets.
        XCTAssertTrue(m.addUseCase("rate cases", title: "Rate cases", recipe: "docket-change-to-action", restricted: false))
        let fix = try XCTUnwrap(m.board.recipeUseCaseFix("rate_cases"))
        XCTAssertEqual(fix.title, "Add rate_cases to docket-change-to-action's use cases")
        XCTAssertNil(m.board.recipeUseCaseFix("regulatory_dockets"), "the lane the recipe serves needs nothing")
        XCTAssertTrue(m.save())
        m.select(lane: "rate_cases")
        for theme in [ThemeName.daylight, .midnight] {
            let suffix = theme.isDark ? "dark" : "light"
            try render(f5.page(theme, place: "Intake", tabs: f5.intakeTabs, tab: "board") { IntakeBuildView(model: m, interactive: false) }, f5.size, "lastx-board-x1-fix-\(suffix)")
        }
        XCTAssertTrue(m.applyRecipeFix("rate_cases"), m.message ?? "")
        XCTAssertEqual(SystemProjectChecks.read(p, "recipes/docket-change-to-action.yaml")?["use_cases"]?.strings, ["rate_cases"])
        XCTAssertNil(m.board.recipeUseCaseFix("rate_cases"), "fixed")
        XCTAssertEqual(CrossPlaceChecks.run(project: p).problems.filter { $0.check == "X1" }.map(\.message), [])
        // The refusal as the person sees it.
        let v = try IntakeBuildModel(project: p)
        v.drop("control.class", on: "lane:regulatory_dockets")
        _ = v.setDataClass("regulatory_dockets", "confidential")
        for theme in [ThemeName.daylight, .midnight] {
            let suffix = theme.isDark ? "dark" : "light"
            try render(f5.page(theme, place: "Intake", tabs: f5.intakeTabs, tab: "board") { IntakeBuildView(model: v, interactive: false) }, f5.size, "lastx-board-c2-refused-\(suffix)")
        }
    }
}
