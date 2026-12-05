import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2709 · Trials T2g · the Cast page, and LAB-2739 · the T1 follow-ups (pruning stored runs, the replay's actual
/// path red after the divergence, Open in Intake at the block). Every test runs on real Acme files: a writable copy of
/// `references/acme-2015` with one stored run, whose cast (12 people from team.yaml) answers every gate a scenario does
/// not script. Snapshots, light and dark, go to `app/build/test-artifacts/trials/` (gitignored).
@MainActor
final class CastPageTests: XCTestCase {
    static var reference: String { AcmeFacts.t5Reference }   // T2g's hand counts
    static var out: URL { TrialsPlaceViewTests.out }

    var tmp = ""
    var runs = ""
    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cast-page-\(UUID().uuidString)").path
        runs = tmp + "/trial-runs"
        try FileManager.default.createDirectory(atPath: runs, withIntermediateDirectories: true)
        setenv("ONEROOF_TRIAL_RUNS_DIR", runs, 1)
    }
    override func tearDownWithError() throws {
        unsetenv("ONEROOF_TRIAL_RUNS_DIR")
        try? FileManager.default.removeItem(atPath: tmp)
    }

    func setFile(_ root: String, _ file: String, _ from: String, _ to: String) throws {
        let f = root + "/" + file
        let text = try String(contentsOfFile: f, encoding: .utf8)
        XCTAssertTrue(text.contains(from), "\(file) says \(from)")
        try text.replacingOccurrences(of: from, with: to).write(toFile: f, atomically: true, encoding: .utf8)
    }

    /// A writable Acme copy with one stored run, its place model on the Cast tab.
    func acme() throws -> (root: String, place: TrialsPlaceModel, cast: CastPageModel) {
        let root = tmp + "/acme"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: root)
        try setFile(root, "system.yaml", "\"read_only\": true", "\"read_only\": false")
        let m = TrialsPlaceModel(projectRoot: root, base: runs)
        m.load()
        m.runAll(trigger: "roof trials run", wait: true)
        XCTAssertEqual(m.run?.number, 1)
        m.tab = .cast
        return (root, m, try XCTUnwrap(m.castPageModel, "the Cast tab makes its model"))
    }

    static let vpAsset = "rev-acme-vp-asset"           // answers r02 through the cast
    static let compliance = "rev-acme-dir-compliance"   // answers r03 and r12 through the cast
    static let r02 = "r02-go174-webhook-rule-change"

    // MARK: Reorder: first match wins

    func testReorderChangesTheOutcomeOfAScenario() throws {
        let (_, _, c) = try acme()
        XCTAssertEqual(c.doc.person(Self.vpAsset)?.rules.map(\.answer), ["approve"])
        c.addRule(Self.vpAsset, CastRuleRow(when: nil, answer: "reject", note: "a test rule"))
        XCTAssertEqual(c.doc.person(Self.vpAsset)?.rules.map(\.answer), ["approve", "reject"])
        // Below the always-approve rule the new rule never answers: r02 passes as before.
        let before = try XCTUnwrap(c.tryRun([Self.r02]).run(Self.r02))
        XCTAssertEqual(before.result, .pass, before.line)
        XCTAssertEqual(before.evidence?.answers.first?["answer"]?.string, "approve")
        XCTAssertEqual(before.evidence?.answers.first?["rule"]?.double, 0)
        // Dragged to the top it answers first, and r02 now ends rejected.
        c.moveRule(Self.vpAsset, from: 1, to: 0)
        XCTAssertEqual(c.doc.person(Self.vpAsset)?.rules.map(\.answer), ["reject", "approve"])
        let after = try XCTUnwrap(c.tryRun([Self.r02]).run(Self.r02))
        XCTAssertEqual(after.evidence?.answers.first?["answer"]?.string, "reject")
        XCTAssertNotEqual(after.result, .pass, "reordering the rules changed r02's outcome: \(after.line)")
        XCTAssertNotEqual(after.outcome, before.outcome)
        // The page offers to re-run the trials this person appears in.
        XCTAssertEqual(c.rerunOffer?.who, Self.vpAsset)
        // Trials T3g: two r02 variants script VP Asset Management, so the person appears in three trials.
        XCTAssertEqual(c.rerunOffer?.scenarios, [Self.r02, "variant-r02-vp-asset-escalates-to-deputy", "writes-r02-corrected-no-tracker-task"])
        XCTAssertEqual(c.rerunOffer?.label, "Re-run the 3 trials VP Asset Management (storage, solar, generation) appears in")
        // Undo puts it back.
        c.undo()
        XCTAssertEqual(c.doc.person(Self.vpAsset)?.rules.map(\.answer), ["approve", "reject"])
    }

    func testTheRerunOfferStoresARunWithTheDraftRules() throws {
        let (_, place, c) = try acme()
        c.addRule(Self.vpAsset, CastRuleRow(when: nil, answer: "reject"))
        c.moveRule(Self.vpAsset, from: 1, to: 0)
        c.rerun(wait: true)
        XCTAssertEqual(place.run?.number, 2)
        XCTAssertEqual(place.run?.set, "only " + [Self.r02, "variant-r02-vp-asset-escalates-to-deputy", "writes-r02-corrected-no-tracker-task"].joined(separator: ","))
        XCTAssertTrue(place.run?.trigger.contains("(not saved)") ?? false, place.run?.trigger ?? "")
        XCTAssertEqual(place.run?.scenario(Self.r02)?.evidence?.answers.first?["answer"]?.string, "reject")
        XCTAssertNil(c.rerunOffer, "the offer is taken")
        XCTAssertEqual(c.coverage.run, 2, "the page reads coverage from the new run")
    }

    // MARK: Pause and ask me

    func testPauseAndAskMeFailsInTheCLIWithItsReason() throws {
        let (root, _, c) = try acme()
        c.setMode(Self.vpAsset, .pause)
        XCTAssertTrue(c.save(), c.message ?? "")
        let text = try String(contentsOfFile: root + "/trials/cast.yaml", encoding: .utf8)
        XCTAssertTrue(text.contains("  - who: rev-acme-vp-asset\n    plays: [review]\n    mode: pause\n    rules:\n"), text)
        var lines: [String] = []
        let code = TrialsCLI(cwd: root, out: { lines.append($0) }, err: { lines.append($0) }).run(["run", "--project", root, "--mode", "mock", "--no-store"])
        let all = lines.joined(separator: "\n")
        XCTAssertNotEqual(code, 0, all)
        XCTAssertTrue(all.contains("\(Self.r02): cast: rev-acme-vp-asset is set to Pause and ask me at review, and a run outside the app never pauses, so this scenario fails."), all)
        XCTAssertTrue(all.contains("31/32"), "only r02 fails (the r02 variants script VP Asset Management): \(all)")
        // The same run with nobody to ask (a runner without an asker, as CI uses it) says the same.
        let p = try SystemProject.load(root)
        let s = ScenarioRunner(project: p).run(ScenarioCodec.load(p).scenarios.filter { $0.id == Self.r02 })
        XCTAssertEqual(s.runs.first?.result, .fail)
        XCTAssertTrue(s.runs.first?.expectations.contains { $0.id == "cast" && $0.message.contains("Pause and ask me") } ?? false)
    }

    func testAPausedRunInTheAppWaitsForTheOwner() throws {
        let (_, place, c) = try acme()
        c.setMode(Self.vpAsset, .pause)
        c.runPaused([Self.r02])
        let deadline = Date().addingTimeInterval(30)
        while c.paused == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let q = try XCTUnwrap(c.paused, "the run stops at the gate")
        XCTAssertEqual(q.who, Self.vpAsset)
        XCTAssertEqual(q.gate, "review")
        XCTAssertEqual(q.answers, ["approve", "correct", "reject", "escalate", "none"], "the gate's declared answers, then none")
        XCTAssertEqual(q.fields.first?.key, "warrant.citations", "the fields the gate shows come first")
        c.answerPaused("approve")
        while c.isRunning && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertFalse(c.isRunning)
        XCTAssertEqual(place.run?.number, 2)
        XCTAssertEqual(place.run?.passed, 1, place.run?.scenarios.first?.line ?? "")
        XCTAssertEqual(place.run?.scenario(Self.r02)?.evidence?.answers.first?["by"]?.string, "owner")
        XCTAssertEqual(c.answered.map(\.answer), ["approve"])
        XCTAssertEqual(c.doc.person(Self.vpAsset)?.rules.count, 1, "Pause and ask me records nothing")
    }

    // MARK: Record my answers

    func testRecordTurnsTwoAnswersAtAPausedGateIntoTwoRules() throws {
        let (root, place, c) = try acme()
        c.setMode(Self.compliance, .record)
        // Trials T3g: eval item int-134 waits with the compliance desk too, and its escalation variant of r12 scripts it.
        XCTAssertEqual(c.affected(Self.compliance), ["r03-obligation-lookup", "r12-filing-deadline-lookup", "route-int134-obligation-and-deadline",
                                                     "variant-r12-compliance-escalates-to-deputy"])
        var asked: [CastQuestion] = []
        c.runPaused(wait: true) { q in asked.append(q); return "approve" }
        XCTAssertEqual(asked.map(\.scenario), ["r03-obligation-lookup", "r12-filing-deadline-lookup", "route-int134-obligation-and-deadline"],
                       "the scripted variant is never paused")
        XCTAssertEqual(place.run?.score, "4/4", place.run?.scenarios.map(\.line).joined(separator: "; ") ?? "")
        let rules = try XCTUnwrap(c.doc.person(Self.compliance)?.rules)
        XCTAssertEqual(rules.count, 4, "three recorded rules above the desk's own rule (Trials T2h)")
        XCTAssertEqual(rules.map(\.whenText), ["warrant.citations = 5", "warrant.citations = 7", "warrant.citations = 8", "warrant.citations >= 1"])
        XCTAssertEqual(rules.prefix(3).map(\.answer), ["approve", "approve", "approve"])
        XCTAssertTrue(c.message?.contains("3 recorded as rules") ?? false, c.message ?? "")
        // Saved, set back to Script, the recorded rules answer in the CLI.
        c.setMode(Self.compliance, .script)
        XCTAssertTrue(c.save(), c.message ?? "")
        let text = try String(contentsOfFile: root + "/trials/cast.yaml", encoding: .utf8)
        XCTAssertTrue(text.contains("      - {when: {warrant.citations: 5}, answer: approve, note: \"recorded from r03-obligation-lookup at review\", recorded: true}"), text)
        var lines: [String] = []
        let code = TrialsCLI(cwd: root, out: { lines.append($0) }, err: { lines.append($0) })
            .run(["run", "--project", root, "--mode", "mock", "--no-store", "--only", "r03-obligation-lookup,r12-filing-deadline-lookup"])
        XCTAssertEqual(code, 0, lines.joined(separator: "\n"))
        // The same answer recorded again changes nothing; a different answer replaces the recorded rule.
        var d = c.doc
        XCTAssertFalse(d.record(asked[0], answer: "approve"))
        XCTAssertTrue(d.record(asked[0], answer: "reject"))
        XCTAssertEqual(d.person(Self.compliance)?.rules.count, 4)
        XCTAssertEqual(d.person(Self.compliance)?.rules.first?.answer, "reject")
    }

    // MARK: The gap callout

    /// Hand count on Acme (run #1, every scenario; `tools`-free: read off the stored run's answers): the cast answered
    /// r02 (VP Asset), r03 and r12 (Director, Compliance), r04 (CISO, then the Director, Regulatory Affairs), r05 (AP),
    /// r06 (Procurement), and since Trials T2h/T0m General Counsel's first rule in the multi-request story (r01 sent
    /// twice), and since Trials T3g VP Rates (eval item int-016) and General Counsel's first rule again in the docket
    /// follow-up and int-002. r01 and the deputy story script General Counsel and the deputy themselves. So 5 rules are
    /// used by no scenario (7 before T2h, 6 before T3g): General Counsel's second, and the one rule each of VP Operations
    /// (the away person), Environment, Controller and CRO. No Acme request reaches them by the cast (T3g notes). Every declared answer at `review` (approve, correct, reject, escalate)
    /// has a rule, and everyone plays it.
    func testTheGapCalloutMatchesAHandCountOnAcme() throws {
        let (_, _, c) = try acme()
        let unused = c.coverage.gaps.filter { $0.kind == .unusedRule }
        XCTAssertEqual(Set(unused.map { "\($0.who!)#\($0.rule!)" }),
                       ["rev-acme-gc-reg#1", "rev-acme-vp-ops#0", "rev-acme-env#0", "rev-acme-controller#0", "rev-acme-cro#0"])
        XCTAssertEqual(c.coverage.gaps.count, 5, "no unanswered answer and no unplayed gate: \(c.coverage.gaps.map(\.text))")
        XCTAssertTrue(unused.contains { $0.text.hasPrefix("No scenario uses General Counsel — Regulatory → reject (when warrant.citations = 0).") },
                      unused.map(\.text).joined(separator: "\n"))
        // Used rules count their scenarios.
        XCTAssertEqual(c.coverage.uses(Self.compliance, c.doc.person(Self.compliance)!.rules[0]),
                       ["r03-obligation-lookup", "r12-filing-deadline-lookup", "route-int134-obligation-and-deadline"])
        XCTAssertEqual(c.coverage.scenarios("rev-acme-gc-reg"), ["r01-go166-rule-change", "thread-r01-docket-follow-up-deadline", "thread-r01-resubmitted-duplicate",
                                                                 "variant-r01-gc-rejects", "wait-r01-gc-away-to-deputy", "writes-int002-webhook-warrant-in-budget"])
        XCTAssertEqual(c.coverage.uses("rev-acme-gc-reg", c.doc.person("rev-acme-gc-reg")!.rules[0]),
                       ["thread-r01-docket-follow-up-deadline", "thread-r01-resubmitted-duplicate", "writes-int002-webhook-warrant-in-budget"])
        // A rule nobody gives at the gate is a gap too: take away the only `correct` (AP) and the only `escalate` (CISO).
        c.setAnswer("rev-acme-ap", 0, "approve")
        c.setAnswer("rev-acme-ciso", 0, "approve")
        XCTAssertEqual(c.coverage.gaps.filter { $0.kind == .unansweredAnswer }.map(\.answer), ["correct", "escalate"])
        // And a gate nobody plays.
        var d = CastDocument.from(.object(["people": .array([])]))
        d.people = []
        let cov = CastCoverage.build(doc: d, gates: c.gates, run: c.run)
        XCTAssertEqual(cov.gaps.map(\.kind), [.unplayedGate])
    }

    // MARK: Saving through the codec

    func testSavingKeepsKeyOrderAndTheReferenceIsReadOnly() throws {
        // Acme's cast reads and writes back byte for byte.
        let text = try String(contentsOfFile: Self.reference + "/trials/cast.yaml", encoding: .utf8)
        XCTAssertEqual(try CastDocument.parse(text).yaml, text)
        // A reference refuses to save, and says how to get a copy.
        let ref = TrialsPlaceModel(projectRoot: Self.reference, base: runs)
        ref.load()
        ref.tab = .cast
        let rc = try XCTUnwrap(ref.castPageModel)
        XCTAssertTrue(rc.readOnly)
        rc.setMode(Self.vpAsset, .pause)
        XCTAssertFalse(rc.save())
        XCTAssertTrue(rc.message?.contains("read-only reference") ?? false, rc.message ?? "")
        XCTAssertEqual(try String(contentsOfFile: Self.reference + "/trials/cast.yaml", encoding: .utf8), text, "the reference is untouched")
        // A copy saves: only the edited person's lines change, keys in order, the header kept.
        let (root, _, c) = try acme()
        c.setAnswersAfter("rev-acme-gc-reg", "2h")
        c.setWhen("rev-acme-gc-reg", 0, field: "warrant.citations", matcher: CastPageModel.matcher(">= 2"))
        XCTAssertTrue(c.save(), c.message ?? "")
        let saved = try String(contentsOfFile: root + "/trials/cast.yaml", encoding: .utf8)
        let a = text.components(separatedBy: "\n"), b = saved.components(separatedBy: "\n")
        XCTAssertEqual(b.count, a.count + 1)
        XCTAssertTrue(saved.hasPrefix("# Generated from team.yaml"), "the header stays")
        XCTAssertTrue(saved.contains("""
          - who: rev-acme-gc-reg
            plays: [review]
            answers_after: 2h
            rules:
              - {when: {warrant.citations: ">= 2"}, answer: approve, note: "the warrant cites the docket"}
              - {when: {warrant.citations: 0}, answer: reject, note: "no citation: nothing to approve"}
            no_match: fail
        """), saved)
        XCTAssertEqual(Set(b).subtracting(a).count, 2, "two new or changed lines")
        // The saved file reads with the runner's own reader, the person's time and rule intact.
        let p = try SystemProject.load(root)
        let (cast, problems) = Cast.load(p)
        XCTAssertEqual(problems, [])
        XCTAssertEqual(cast.member("rev-acme-gc-reg")?.answersAfter, 7200)
        XCTAssertFalse(c.isDirty)
        // An unknown person is refused before anything is written.
        c.addPerson("rev-acme-gc-reg")   // already in: nothing happens
        XCTAssertEqual(c.doc.people.count, 12)
    }

    func testTimingIsShownOnTheVirtualClock() throws {
        let (_, _, c) = try acme()
        c.setAnswersAfter("rev-acme-gc-reg", "2h")
        let t = c.timing("rev-acme-gc-reg")
        XCTAssertEqual(t.line, "answers after 2 h (clock fast-forwards)")
        XCTAssertEqual(t.reminderAt, 72 * 3600)
        XCTAssertEqual(t.deputyAt, 144 * 3600)
        XCTAssertEqual(t.deputy, "Director, Regulatory Affairs", "General Counsel has no one above: the root reviewer deputises (T0h)")
        XCTAssertEqual(t.waitLine, "review reminds at +72h, then Director, Regulatory Affairs takes it at +144h")
        XCTAssertFalse(t.remindedFirst)
        c.setAnswersAfter("rev-acme-gc-reg", "96h")
        XCTAssertTrue(c.timing("rev-acme-gc-reg").remindedFirst)
        c.setAnswersAfter("rev-acme-gc-reg", "two hours")
        XCTAssertEqual(c.message, "two hours is not a time (2h, 30m, 1h30m)")
        XCTAssertEqual(c.timing("rev-acme-vp-asset").line, "answers at once")
    }

    func testPickersComeFromTheGateAndTheCase() throws {
        let (_, _, c) = try acme()
        XCTAssertEqual(c.answerChoices("rev-acme-gc-reg"), ["approve", "correct", "reject", "escalate", "none"])
        let fields = c.fieldChoices("rev-acme-gc-reg").map(\.key)
        XCTAssertEqual(fields.first, "warrant.citations", "the field General Counsel's rules read comes first")
        XCTAssertTrue(fields.contains("guard.result"), "run-state outputs from the run's cases: \(fields)")
        XCTAssertFalse(fields.contains("warrant.text"), "a paragraph of text is no condition")
        XCTAssertEqual(CastPageModel.matcher(">= 1"), .string(">= 1"))
        XCTAssertEqual(CastPageModel.matcher("3"), .number(3))
        XCTAssertEqual(CastPageModel.matcher("ok, escalate"), .array([.string("ok"), .string("escalate")]))
        XCTAssertEqual(CastPageModel.matcher("present"), .object(["present": .bool(true)]))
    }

    // MARK: Snapshots

    func testCastPageSnapshots() throws {
        let (_, place, c) = try acme()
        c.selected = "rev-acme-gc-reg"
        c.selectedRule = 1
        c.setAnswersAfter("rev-acme-gc-reg", "2h")
        let size = CGSize(width: 1440, height: 2150)   // every card, three gaps and the run bar
        for theme in [ThemeName.daylight, .midnight] {
            let t = theme.tokens
            let v = TrialsPlaceView(model: place, theme: theme, snapshot: true, trailing: AnyView(HStack(spacing: 14) {
                Text("DESIGNING  Acme 2015 · my copy ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
                Text("RUNNING ON ● Emulator · in-process ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
            }))
            let r = ImageRenderer(content: v.frame(width: size.width, height: size.height))
            r.scale = 2
            let img = try XCTUnwrap(r.cgImage)
            let rep = NSBitmapImageRep(cgImage: img)
            try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                .write(to: Self.out.appendingPathComponent("trials-4-cast-\(theme == .daylight ? "light" : "dark").png"))
        }
    }

    // MARK: LAB-2739 · pruning stored runs

    func testPruningKeepsTheLastNAndEveryRunABaselineCameFrom() throws {
        let root = tmp + "/acme-prune"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: root)
        try setFile(root, "system.yaml", "\"read_only\": true", "\"read_only\": false")
        let p = try SystemProject.load(root)
        let loaded = ScenarioCodec.load(p)
        var suite = ScenarioRunner(project: p).run(loaded.scenarios)
        Baselines.compare(&suite, project: p)
        let store = RunStore(project: p, base: runs)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        for i in 0..<6 { try store.store(suite, project: p, scenarios: loaded.scenarios, trigger: "test", at: t0.addingTimeInterval(Double(i) * 60)) }
        XCTAssertEqual(store.numbers(), [1, 2, 3, 4, 5, 6], "fewer than 50: nothing pruned")
        // r03's baseline is accepted again just after run #2: run #2 is the run it came from.
        let id = "r03-obligation-lookup"
        try FileManager.default.removeItem(atPath: root + "/trials/.baseline/\(id).json")
        let outcome = try XCTUnwrap(try store.load(2).scenario(id)?.outcome)
        XCTAssertTrue(try Baselines.write(p, id, outcome: outcome, note: "accepted from run 2", by: "test", at: t0.addingTimeInterval(65)))
        XCTAssertEqual(store.baselineRuns(p), [2])
        let removed = store.prune(keep: 3, project: p)
        XCTAssertEqual(removed, [1, 3])
        XCTAssertEqual(store.numbers(), [2, 4, 5, 6])
        XCTAssertEqual(RunStore.keep, 50)
        setenv("ONEROOF_TRIAL_RUNS_KEEP", "7", 1)
        XCTAssertEqual(RunStore.keep, 7)
        unsetenv("ONEROOF_TRIAL_RUNS_KEEP")
    }

    // MARK: LAB-2739 · the replay's actual path red after the divergence; Open in Intake at the block

    func testTheReplayTurnsRedAfterTheDivergenceAndOpensIntakeAtTheIntent() throws {
        let (root, place, _) = try acme()
        try setFile(root, "intake/controls.defaults.yaml", "\"intent_threshold\": 0.85", "\"intent_threshold\": 0.80")
        place.load()
        place.runAll(trigger: "save · intake/controls.defaults.yaml", wait: true)
        place.openReplay("r03-obligation-lookup")
        let overlay = try XCTUnwrap(place.replayCanvas?.rehearse)
        XCTAssertTrue(overlay.redAfterDivergence)
        overlay.toEnd()
        let before = try XCTUnwrap(overlay.hopsBeforeDivergence)
        let fired = overlay.firedHops.filter(\.onGraph).count
        XCTAssertGreaterThan(fired, before, "wires after the recogniser are drawn red")
        XCTAssertEqual(before, 2, "schema → input gate → recogniser: two wires before it stay green")
        // F4's Rehearse keeps its look: the option is off by default.
        let plain = RehearseOverlayModel(session: RehearseSession(project: try SystemProject.load(root), recipe: "x", recipeFile: "", graph: Graph(), blockers: [], all: []))
        XCTAssertFalse(plain.redAfterDivergence)
        XCTAssertNil(plain.hopsBeforeDivergence)
        // Open in Intake selects the near-miss intent on the Contract board (F5's Intake Build).
        let req = try XCTUnwrap(place.openTarget)
        XCTAssertEqual(req.intent, "reg_change_assess")
        let intake = try IntakeBuildModel(project: root)
        intake.tab = .examples
        XCTAssertEqual(intake.focus(step: req.block!, intent: req.intent, useCase: req.useCase), "intent reg_change_assess")
        XCTAssertEqual(intake.tab, .board)
        XCTAssertEqual(intake.selectedCard, "reg_change_assess")
        XCTAssertEqual(intake.focus(step: "intake.decision", intent: nil, useCase: "regulatory_dockets"), "use case regulatory_dockets")
        XCTAssertEqual(intake.selectedLane, "regulatory_dockets")
        XCTAssertEqual(intake.focus(step: "intake.input_gate"), "the input gate")
        XCTAssertEqual(intake.tab, .gate)
        overlay.move(to: (place.replay?.divergence?.step ?? 1) - 1)
        place.replayCanvas?.viewport = CGSize(width: 1100, height: 520); place.replayCanvas?.fit()
        for theme in [ThemeName.daylight, .midnight] {
            let r = ImageRenderer(content: TrialsPlaceView(model: place, theme: theme, snapshot: true).frame(width: 1440, height: 1000))
            r.scale = 2
            let rep = NSBitmapImageRep(cgImage: try XCTUnwrap(r.cgImage))
            try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                .write(to: Self.out.appendingPathComponent("trials-3-failure-replayed-red-\(theme == .daylight ? "light" : "dark").png"))
        }
    }
}
