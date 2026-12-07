import Foundation

/// LAB-2728 · Trials T6d · what Acme 2015 ships, said once for the tests that count it: 31 stories in
/// `trials/scenarios/` (Trials T3g grew it from 15) and 14 fault stories in `trials/faults/` (F-01 … F-14). Three fault
/// stories found a real unsafe path (F-03 LAB-2761, F-04 LAB-2760, F-05 LAB-2762). Their probes were never edited
/// (TR-39); the engine and the reference were fixed instead (lane B, fault findings), so a full all-mock run passes 45 of 45.
enum AcmeFacts {
    static let stories = 31
    static let faultStories = 14
    static let total = stories + faultStories
    /// Fault stories whose unsafe result is an open filed Bug. None since LAB-2760, LAB-2761 and LAB-2762 were fixed
    /// (F-04, F-03 and F-05 now hold with their probes unchanged); a new finding is listed here until it is fixed.
    static let findings: Set<String> = []
    static let passing = total - findings.count
    /// The summary line a CLI run prints today.
    static var score: String { "\(passing)/\(total)" }

    /// The fault stories Trials T6d added (F-02 … F-14); F-01 came with Scenarios H1.
    static let t6Faults = ["r01-matcher-wrong-label", "r01-root-reviewer-gone-matcher-down", "r01-writer-down", "r02-docket-poisoned",
                           "r05-invoice-poisoned", "r05-reader-malformed", "r06-reader-empty", "reviewer-gc-away", "reviewer-missing-lookup",
                           "tracker-slow", "tracker-write-fails-once", "tracker-write-fails-twice", "unrecorded-matcher-pairs"]

    /// Acme without the T6d fault stories (31 stories and F-01 since Trials T3g; 15 and F-01 as T2h/T0m counted it): a read-only copy without them and
    /// their baselines, made once per test run. The tests whose numbers are T5's hand counts (coverage, the Overview,
    /// the rig, rehearsal of every story, the cast page) keep them on this copy; the full reference, fault stories and
    /// filed findings included, is held by the runner, CLI, efficacy, layout and Faults tests.
    static let t5Reference: String = {
        let fm = FileManager.default
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let src = app.deletingLastPathComponent().appendingPathComponent("references/acme-2015").path
        // Inside the checkout (app/.build is git-ignored), so git stamps read as they do for the reference.
        let dst = app.appendingPathComponent(".build/test-fixtures/acme-t5-shape-\(ProcessInfo.processInfo.processIdentifier)").path
        try? fm.createDirectory(atPath: (dst as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? fm.removeItem(atPath: dst)
        try? fm.copyItem(atPath: src, toPath: dst)
        for id in t6Faults {
            try? fm.removeItem(atPath: dst + "/trials/faults/\(id).yaml")
            try? fm.removeItem(atPath: dst + "/trials/.baseline/\(id).json")
        }
        return dst
    }()

    /// LAB-2842 · Takes the wall-clock `seconds` out of every story's `within:` in a writable Acme copy (dollars, model
    /// calls, hosted calls and wait stay). A mock step's `ms` is wall time: with every story run side by side and a second
    /// `swift test` on the same Mac (Mac CI's `swift` and `roofd` steps run at once), r01-go166-rule-change,
    /// wait-r01-gc-away-to-deputy and writes-int002-webhook-warrant-in-budget (0.4 s on a quiet Mac) went over their 2 s
    /// and failed tests that are about stored runs, replays and the badge, not time. Story time stays judged where it
    /// belongs: `oneroof-trials` (CI's `trials` step, run alone) and the Acme runner tests through `ScenarioTimeBudget`.
    static func dropWallClockBudgets(in root: String) throws {
        let dir = root + "/trials/scenarios"
        let rx = try NSRegularExpression(pattern: #"within: \{seconds: [0-9.]+, "#)
        for f in try FileManager.default.contentsOfDirectory(atPath: dir) where f.hasSuffix(".yaml") {
            let path = dir + "/" + f
            let text = try String(contentsOfFile: path, encoding: .utf8)
            let new = rx.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "within: {")
            if new != text { try new.write(toFile: path, atomically: true, encoding: .utf8) }
        }
    }
}
