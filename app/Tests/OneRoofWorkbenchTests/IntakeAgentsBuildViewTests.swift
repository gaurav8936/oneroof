import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2523 · LAB-2618 – LAB-2623 · LAB-2642 · V2 F5 · Intake and Agents Build in the workbench: the models behind the
/// views (refusals in the check's words, the replay line, the gate's "Order changed", examples dropped between lanes,
/// Intake Rehearse's lit path, the Model slot's compare, palette drops on slots), and snapshots of the contract board,
/// the input gate, the examples, Intake Rehearse, the agent builder (with the compare, the prompt strip and the
/// permission tiles) and the agent types, light and dark, in `app/build/test-artifacts/intake-agents/`.
@MainActor
final class IntakeAgentsBuildViewTests: XCTestCase {
    static var out: URL {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/intake-agents")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var reference: String { WorkbenchSnapshotTests.reference }

    func projectCopy() throws -> String {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("f5-view-\(UUID().uuidString)")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: Self.reference), to: u)
        addTeardownBlock { try? FileManager.default.removeItem(at: u) }
        return u.path
    }

    @discardableResult
    func render<V: View>(_ v: V, _ size: CGSize, _ name: String, minColours: Int = 8) throws -> CGImage {
        let r = ImageRenderer(content: v.frame(width: size.width, height: size.height))
        r.scale = 2
        let img = try XCTUnwrap(r.cgImage, "rendered \(name)")
        let rep = NSBitmapImageRep(cgImage: img)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: Self.out.appendingPathComponent(name + ".png"))
        var seen = Set<UInt32>()
        let stepX = max(1, rep.pixelsWide / 60), stepY = max(1, rep.pixelsHigh / 60)
        for y in stride(from: 0, to: rep.pixelsHigh, by: stepY) {
            for x in stride(from: 0, to: rep.pixelsWide, by: stepX) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                seen.insert(UInt32(c.redComponent * 31) << 10 | UInt32(c.greenComponent * 31) << 5 | UInt32(c.blueComponent * 31))
            }
        }
        XCTAssertGreaterThan(seen.count, minColours, "\(name) is not blank")
        XCTAssertEqual(img.width, Int(size.width * 2))
        return img
    }

    /// The Build page as the app draws it: the place header over the workbench.
    func page<C: View>(_ theme: ThemeName, place: String, tabs: [(String, String, Bool)], tab: String, @ViewBuilder _ content: () -> C) -> some View {
        let t = theme.tokens
        return VStack(spacing: 0) {
            PlaceBuildHeader(place: place, mode: .constant(.build), tabs: tabs.map { ($0.0, $0.1, $0.2) }, tab: .constant(tab), interactive: false) {
                HStack(spacing: 14) {
                    Text("DESIGNING  Acme 2015 · my copy ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
                    Text("RUNNING ON ● Emulator · 127.0.0.1:8115 ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
                }
            }
            content()
        }
        .background(t.window.color)
        .environment(\.wbTheme, t)
        .environment(\.colorScheme, t.isDark ? .dark : .light)
    }

    let size = CGSize(width: 1440, height: 980)
    var intakeTabs: [(String, String, Bool)] { IntakeBuildTab.allCases.map { ($0.rawValue, $0.title, true) } }
    var agentTabs: [(String, String, Bool)] { AgentsBuildTab.allCases.map { ($0.rawValue, $0.title, $0.available) } }

    func intake(_ root: String? = nil) throws -> IntakeBuildModel { try IntakeBuildModel(project: root ?? Self.reference, readOnly: root == nil) }

    // MARK: Intake model

    func testTheBoardModelRefusesInTheChecksWordsAndChangesNothing() throws {
        let m = try intake()
        XCTAssertEqual(m.selectedCard, "reg_change_assess")
        XCTAssertTrue(m.replay.matchesContract)
        let before = m.board.files
        XCTAssertFalse(m.route("vendor_bank_change", to: .recipe("document-to-record")))
        XCTAssertTrue(m.messageIsRefusal)
        XCTAssertTrue(m.message?.hasPrefix("C3 refuses: intent vendor_bank_change is a lock") == true, m.message ?? "")
        XCTAssertEqual(m.board.files, before)
        XCTAssertFalse(m.setThreshold("reg_change_assess", 0.7))
        XCTAssertTrue(m.message?.hasPrefix("C16 refuses") == true)
        XCTAssertTrue(m.setThreshold("reg_change_assess", 0.9))
        XCTAssertTrue(m.isDirty)
        m.undo()
        XCTAssertNil(m.board.card("reg_change_assess")?.threshold)
        // A palette lock dropped on a routable card hands it to a person; the replay follows.
        XCTAssertTrue(m.drop("intake.person", on: "card:reg_obligation_question"))
        XCTAssertEqual(m.board.card("reg_obligation_question")?.target, .person(nil))
        XCTAssertEqual(m.replay.outcomes.first { $0.sample.id == "r03" }?.decision, "person")
        XCTAssertFalse(m.replay.matchesContract)
    }

    func testReorderingTheGateSaysOrderChangedAndReRunsTheSamples() throws {
        let m = try intake()
        m.tab = .gate
        XCTAssertFalse(m.gateChanged)
        XCTAssertTrue(m.dropGate("gate:encryption", on: "gate:file_type"))
        XCTAssertTrue(m.gateChanged)
        XCTAssertEqual(m.strip.checks.first?.id, "encryption")
        XCTAssertTrue(m.gateRerun?.contains("re-ran 12 samples: same outcomes, about") == true, m.gateRerun ?? "")
        XCTAssertEqual(m.onSamples("encryption"), "11 pass · 1 blocked (sample 08)")
        XCTAssertTrue(m.onSamples("personal_data").contains("noted"))
        XCTAssertFalse(m.removeCheck("encryption"))
        XCTAssertTrue(m.message?.contains("never removed (D37)") == true)
        XCTAssertTrue(m.dropGate("intake.custom", on: "gate:file_type"))
        XCTAssertEqual(m.selectedCheck, "your_check_1")
        XCTAssertEqual(m.strip.customCount, 1)
        m.undo(); m.undo()
        XCTAssertFalse(m.gateChanged)
    }

    func testDroppingAnExampleInAnotherLaneReScoresIt() throws {
        let m = try intake()
        m.tab = .examples
        let ex = try XCTUnwrap(m.board.card("reg_change_assess")?.examples[.yes]?.first)
        XCTAssertTrue(m.moveExample("reg_change_assess", ex, to: .nearMiss))
        let s = try XCTUnwrap(m.board.scoredExamples("reg_change_assess").first { $0.text == ex })
        XCTAssertEqual(s.lane, .nearMiss)
        XCTAssertFalse(s.agrees)
        XCTAssertEqual(m.message, "moved to near miss: re-scored")
    }

    func testIntakeRehearseLightsBothPartsOfTheBankDetailsSample() throws {
        let m = try intake()
        m.rehearse("r09")
        XCTAssertEqual(m.tab, .rehearse)
        m.runAll()
        let marks = m.rehearsalMarks()
        XCTAssertTrue(marks.lit.isSuperset(of: ["request", "gate", "recogniser", "card:vendor_bank_change", "card:doc_invoice_process",
                                                "target:vendor_bank_change", "target:doc_invoice_process"]), "\(marks.lit)")
        XCTAssertTrue(marks.wires.contains("card:doc_invoice_process>target:doc_invoice_process"))
        XCTAssertTrue(m.rehearsal?.verdict.hasPrefix("splits") == true)
        m.rehearse("r08"); m.runAll()
        XCTAssertEqual(m.rehearsalMarks().current, "refuse")
    }

    func testSavingFromTheModelWritesTheIntakeAndGateFiles() throws {
        let root = try projectCopy()
        let m = try intake(root)
        XCTAssertTrue(m.setThreshold("reg_change_assess", 0.9))
        XCTAssertTrue(m.moveCheck("encryption", to: 0))
        XCTAssertTrue(m.save())
        XCTAssertEqual(m.savedTo, "saved intake/contract.json, intake/intents.json, intake/input_gate.yaml")
        XCTAssertFalse(m.isDirty)
        let again = try intake(root)
        XCTAssertEqual(again.strip.checks.first?.id, "encryption")
        XCTAssertEqual(again.board.card("reg_change_assess")?.threshold, 0.9)
        // The reference refuses.
        let ref = try intake()
        XCTAssertTrue(ref.setThreshold("reg_change_assess", 0.9))
        XCTAssertFalse(ref.save())
        XCTAssertTrue(ref.message?.contains("read-only reference") == true)
    }

    // MARK: Agents model

    func testTheModelSlotComparesWithoutChangingAndPicksOnlyWhatC2Allows() throws {
        let m = try AgentBuilderModel(project: try projectCopy(), agent: "warrant-writer")
        XCTAssertEqual(m.slots[.model]?.value, "claude-haiku-4-5")
        XCTAssertTrue(m.drop("model:moonshot/kimi-k3", on: .model))
        XCTAssertEqual(m.compare?.rows.count, 7)
        XCTAssertEqual(m.builder.model, "claude-haiku-4-5", "nothing changes until one is picked")
        XCTAssertFalse(m.pick("qwen3-1.7b-class"))
        XCTAssertTrue(m.message?.hasPrefix("C2 refuses qwen3-1.7b-class") == true)
        XCTAssertTrue(m.pick("moonshot/kimi-k3"))
        XCTAssertNil(m.compare)
        XCTAssertEqual(m.slots[.model]?.value, "moonshot/kimi-k3")
        XCTAssertTrue(m.drop("harness:Claude Code CLI"))
        XCTAssertEqual(m.slots[.harness]?.value, "Claude Code CLI")
        XCTAssertTrue(m.setTile(.write, "register", on: true))
        XCTAssertEqual(m.slots[.permissions]?.problem, "writes beyond its recipe: register")
        XCTAssertTrue(m.drop("perm:case-only"))
        XCTAssertNil(m.slots[.permissions]?.problem)
        XCTAssertFalse(m.setType("matcher"))
        XCTAssertTrue(m.message?.hasPrefix("refused: a Matcher takes pairs") == true, m.message ?? "")
        XCTAssertTrue(m.save())
    }

    // MARK: Snapshots

    func testContractBoardSnapshots() throws {
        for theme in [ThemeName.daylight, .midnight] {
            let m = try intake()
            try render(page(theme, place: "Intake", tabs: intakeTabs, tab: "board") { IntakeBuildView(model: m, interactive: false) }, size,
                       "f5-contract-board-\(theme == .daylight ? "light" : "dark")")
        }
    }

    func testInputGateSnapshots() throws {
        for theme in [ThemeName.daylight, .midnight] {
            let m = try intake()
            m.tab = .gate
            m.moveCheck("prompt_injection", to: 6)
            m.addCheck(GateCheck(id: "docket_number", kind: .rule(lookAt: .textAndFirstPage, pattern: #"(GO|R\.)\s?\d{2,4}"#), mode: .note,
                                 intent: "reg_change_assess", label: "Docket number present"))
            try render(page(theme, place: "Intake", tabs: intakeTabs, tab: "gate") { IntakeBuildView(model: m, interactive: false) }, size,
                       "f5-input-gate-\(theme == .daylight ? "light" : "dark")")
        }
    }

    func testExamplesAndRehearseSnapshots() throws {
        for theme in [ThemeName.daylight, .midnight] {
            let suffix = theme == .daylight ? "light" : "dark"
            let m = try intake()
            m.tab = .examples
            m.addExample("reg_change_assess", "Who owns our GO 174 substation inspection obligation?", lane: .nearMiss)
            m.addExample("reg_change_assess", "What's the weather tomorrow?", lane: .no)
            try render(page(theme, place: "Intake", tabs: intakeTabs, tab: "examples") { IntakeBuildView(model: m, interactive: false) }, size, "f5-examples-\(suffix)")
            m.rehearse("r09"); m.runAll()
            try render(page(theme, place: "Intake", tabs: intakeTabs, tab: "rehearse") { IntakeBuildView(model: m, interactive: false) }, size, "f5-intake-rehearse-r09-\(suffix)")
        }
    }

    func testAgentBuilderSnapshots() throws {
        let root = try projectCopy()
        for theme in [ThemeName.daylight, .midnight] {
            let suffix = theme == .daylight ? "light" : "dark"
            // Screen 03-1: the warrant writer with an empty Exam slot (one problem).
            let m = try AgentBuilderModel(project: root, agent: "warrant-writer")
            m.setExam(nil)
            XCTAssertEqual(m.problems.count, 1)
            try render(page(theme, place: "Agents", tabs: agentTabs, tab: "builder") { AgentsBuildView(model: m, interactive: false) }, size, "f5-agent-builder-\(suffix)")
            m.compareWith("moonshot/kimi-k3")
            try render(page(theme, place: "Agents", tabs: agentTabs, tab: "builder") { AgentsBuildView(model: m, interactive: false) }, size, "f5-agent-compare-\(suffix)")
            m.cancelCompare()
            m.selectedSlot = .instructions
            m.addSection("Read {{affected}} and {{verified:citations}}; never {{affected:warrant}}")
            m.moveSection("s3", to: 0)
            try render(page(theme, place: "Agents", tabs: agentTabs, tab: "builder") { AgentsBuildView(model: m, interactive: false) }, size, "f5-agent-prompt-strip-\(suffix)")
            m.selectedSlot = .permissions
            m.setTile(.write, "register", on: true)
            try render(page(theme, place: "Agents", tabs: agentTabs, tab: "builder") { AgentsBuildView(model: m, interactive: false) }, size, "f5-agent-permissions-\(suffix)")
            m.tab = .types
            try render(page(theme, place: "Agents", tabs: agentTabs, tab: "types") { AgentsBuildView(model: m, interactive: false) }, size, "f5-agent-types-\(suffix)")
        }
    }
}
