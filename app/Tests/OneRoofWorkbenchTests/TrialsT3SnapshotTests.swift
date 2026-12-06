import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// Shared PNG writer for the Trials T3 snapshots (`app/build/test-artifacts/trials/`, gitignored).
@MainActor
enum T3Snapshots {
    static var out: URL { TrialsPlaceViewTests.out }

    @discardableResult
    static func render<V: View>(_ v: V, _ name: String, size: CGSize) throws -> NSBitmapImageRep {
        let r = ImageRenderer(content: v.frame(width: size.width, height: size.height))
        r.scale = 2
        let img = try XCTUnwrap(r.cgImage, "rendered \(name)")
        let rep = NSBitmapImageRep(cgImage: img)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: out.appendingPathComponent(name + ".png"))
        var seen = Set<UInt32>()
        for y in stride(from: 0, to: rep.pixelsHigh, by: max(1, rep.pixelsHigh / 40)) {
            for x in stride(from: 0, to: rep.pixelsWide, by: max(1, rep.pixelsWide / 60)) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                seen.insert(UInt32(c.redComponent * 31) << 10 | UInt32(c.greenComponent * 31) << 5 | UInt32(c.blueComponent * 31))
            }
        }
        XCTAssertGreaterThan(seen.count, 3, "\(name) is not blank")
        return rep
    }
}

/// LAB-2713 · LAB-2712 · Trials T3d/T3b · the header badge in its states (green, amber changed, red, grey stale), read
/// from real stored runs of an Acme copy, with its idle cost measured; and the Suites page, light and dark.
@MainActor
final class TrialsT3SnapshotTests: XCTestCase {
    var tmp = ""
    var runs = ""
    var root: String { tmp + "/acme" }

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("trials-t3-\(UUID().uuidString)").path
        runs = tmp + "/trial-runs"
        try FileManager.default.createDirectory(atPath: runs, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: AcmeFacts.t5Reference, toPath: root)   // T3's hand counts
        try setFile("system.yaml", "\"read_only\": true", "\"read_only\": false")
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func setFile(_ file: String, _ from: String, _ to: String) throws {
        let f = root + "/" + file
        let text = try String(contentsOfFile: f, encoding: .utf8)
        XCTAssertTrue(text.contains(from), "\(file) says \(from)")
        try text.replacingOccurrences(of: from, with: to).write(toFile: f, atomically: true, encoding: .utf8)
    }

    /// Runs (some of) Acme and stores the run; returns its number.
    @discardableResult
    func storeRun(only: [ScenarioID]? = nil, set: String = "all", trigger: String = "test", at: Date = Date()) throws -> Int {
        let p = try SystemProject.load(root)
        let all = ScenarioCodec.load(p).scenarios
        var suite = ScenarioRunner(project: p).run(only.map { o in all.filter { o.contains($0.id) } } ?? all)
        Baselines.compare(&suite, project: p)
        return try RunStore(project: p, base: runs).store(suite, project: p, scenarios: all, trigger: trigger, set: set, at: at).number
    }

    func header(_ badge: TrialBadge, _ theme: ThemeName) -> some View {
        let t = theme.tokens
        return HStack(spacing: 14) {
            Text("Factory").wbFont(15, .semibold).foregroundStyle(t.text.color)
            Spacer()
            TrialsBadgeView(badge: badge, interactive: false)
            Text("RUNNING ON").wbFont(10.5, .bold).foregroundStyle(t.text3.color)
            Text("● Emulator · in-process ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(t.window.color)
        .environment(\.wbTheme, t)
    }

    func testTheHeaderBadgeInEachStateFromStoredRuns() throws {
        let reader = TrialBadgeReader(root: root, base: runs)
        XCTAssertEqual(reader.read().tone, .none, "no run yet")
        let t0 = Date()
        try storeRun(at: t0)
        let green = reader.read(now: t0.addingTimeInterval(40))
        XCTAssertEqual(green.tone, .green, green.help)
        XCTAssertEqual(green.text, "Trials 32/32 · 40 s ago")
        XCTAssertEqual(green.run, 1)

        // Amber: r03's baseline says another dollar figure, so its outcome is changed.
        let bfile = root + "/trials/.baseline/r03-obligation-lookup.json"
        var b = try JSONDecoder().decode(Baseline.self, from: Data(contentsOf: URL(fileURLWithPath: bfile)))
        b.outcome.usd += 1
        try b.json.write(to: URL(fileURLWithPath: bfile))
        try storeRun(at: Date().addingTimeInterval(1))
        let amber = reader.read()
        XCTAssertEqual(amber.tone, .amber, amber.help)
        XCTAssertEqual(amber.text, "Trials 31/32 · 1 changed")

        // Red: a breaking save (r11's expected decision flipped) and the run after it.
        // Since Trials T2h r11 says it as a probe: `refused` flipped to `routed_to`.
        try setFile("trials/scenarios/r11-out-of-scope.yaml", "refused: {intents: [out_of_scope], recipe: null}", "routed_to: {intents: [out_of_scope]}")
        let saved = Date()
        let n = try storeRun(only: ["r11-out-of-scope"], set: "hold · Smoke, Regression", trigger: "Save as live · Factory", at: Date().addingTimeInterval(2))
        let red = reader.read()
        let redAfter = Date().timeIntervalSince(saved)
        XCTAssertEqual(red.tone, .red, red.help)
        XCTAssertEqual(red.run, n)
        XCTAssertEqual(red.text, "Trials 0/1 · 1 failed")

        // Grey: a file changed after the newest run, and nothing re-ran.
        Thread.sleep(forTimeInterval: 2.1)   // the run above is dated +2 s
        try setFile("intake/controls.defaults.yaml", "\"intent_threshold\": 0.85", "\"intent_threshold\": 0.84")
        let grey = reader.read()
        XCTAssertEqual(grey.tone, .grey, grey.help)
        XCTAssertEqual(grey.text, "Trials 0/1 · stale")
        XCTAssertEqual(grey.changedFiles, ["intake/controls.defaults.yaml"])
        // Putting it back is not stale: the content equals the run's stamps.
        try setFile("intake/controls.defaults.yaml", "\"intent_threshold\": 0.84", "\"intent_threshold\": 0.85")
        XCTAssertEqual(reader.read().tone, .red)

        for theme in [ThemeName.daylight, .midnight] {
            let suffix = theme == .daylight ? "light" : "dark"
            for (name, badge) in [("green", green), ("amber", amber), ("red", red), ("grey", grey)] {
                try T3Snapshots.render(header(badge, theme), "t3-badge-\(name)-\(suffix)", size: CGSize(width: 720, height: 48))
            }
        }

        // Idle cost: a read with no new run at the 2 s interval. LAB-2768: the app's reader watches the folder (FSEvents),
        // so an idle read dates the run folder only; the mean of 300 includes its once-a-minute full read.
        let watched = TrialBadgeReader(root: root, base: runs, watch: true)
        _ = watched.read()
        Thread.sleep(forTimeInterval: 0.3)
        _ = watched.read()
        let reads = 300
        var ms: [Double] = []
        for _ in 0..<reads { _ = watched.read(); ms.append(watched.lastReadMs) }
        let mean = ms.reduce(0, +) / Double(reads)
        let share = mean / 2000 * 100
        let line = String(format: "badge idle read (watched): %.4f ms mean of %d (median %.4f, debug build, Acme copy: %d files, %d full reads) · at one read per 2 s = %.4f%% of a core · red seen %.3f s after the breaking run was stored (poll ≤ 2 s)",
                          mean, reads, ms.sorted()[reads / 2], RunStore.fileHashes(root).count, watched.fullReads, share, redAfter)
        try line.write(to: T3Snapshots.out.appendingPathComponent("t3-badge-idle.txt"), atomically: true, encoding: .utf8)
        print(line)
        PerfBudget.check(share, le: 0.03, line)
    }

    func testTheSuitesPageLightAndDark() throws {
        try storeRun(trigger: "roof trials run")
        // A Regression run where r03 breaks (the T1 forced failure: the intake threshold lowered), so a card shows fail.
        try setFile("intake/controls.defaults.yaml", "\"intent_threshold\": 0.85", "\"intent_threshold\": 0.80")
        let p = try SystemProject.load(root)
        let s = try XCTUnwrap(try TrialSuites.load(p))
        let reg = s.members("regression", scenarios: ScenarioCodec.load(p).scenarios, folders: TrialSuites.storyFolders(p))
        try storeRun(only: reg, set: "regression", trigger: "save · intake/controls.defaults.yaml")
        try setFile("intake/controls.defaults.yaml", "\"intent_threshold\": 0.80", "\"intent_threshold\": 0.85")

        let m = SuitesPageModel(projectRoot: root, base: runs)
        m.load()
        XCTAssertEqual(m.sets.map(\.id), ["smoke", "regression", "faults", "ship-gate"])
        XCTAssertEqual(m.cards("smoke").count, 12)
        XCTAssertEqual(m.cards("regression").first { $0.id == "r03-obligation-lookup" }?.result, "fail")
        XCTAssertEqual(m.score("regression"), "27/31", "at 0.80 r03 and int-134 break their path, and int-139 and the auto-renew example change their reason (it names the threshold)")
        XCTAssertEqual(m.selected, "regression")
        // The graph is the file: every trigger → set and set → hold edge, "must pass" on the holds that block.
        XCTAssertEqual(Set(m.edges), Set([
            .init(from: "trigger:every_save", to: "set:smoke", label: nil),
            .init(from: "trigger:touched_save", to: "set:regression", label: nil),
            .init(from: "trigger:nightly", to: "set:faults", label: nil),
            .init(from: "trigger:before_ship", to: "set:ship-gate", label: nil),
            .init(from: "set:smoke", to: "hold:save_as_live", label: "must pass"),
            .init(from: "set:smoke", to: "hold:badge", label: nil),
            .init(from: "set:regression", to: "hold:save_as_live", label: "must pass"),
            .init(from: "set:regression", to: "hold:badge", label: nil),
            .init(from: "set:faults", to: "hold:badge", label: nil),
            .init(from: "set:ship-gate", to: "hold:promote", label: "must pass"),
        ]))
        XCTAssertEqual(m.footer, "next: Faults tonight 02:00 · Ship gate waits for Promote")

        for theme in [ThemeName.daylight, .midnight] {
            let t = theme.tokens
            try T3Snapshots.render(SuitesPage(model: m, snapshot: true).environment(\.wbTheme, t).environment(\.colorScheme, t.isDark ? .dark : .light),
                                   "t3-suites-\(theme == .daylight ? "light" : "dark")", size: CGSize(width: 1440, height: 1000))
        }

        // Dragging a card writes suites.yaml, and the graph and columns follow the file.
        XCTAssertTrue(m.drop(SuitesPageModel.payload("r11-out-of-scope", from: "smoke"), on: "faults"))
        let after = try XCTUnwrap(try TrialSuites.load(try SystemProject.load(root)))
        XCTAssertEqual(after.set("smoke")?.select.exclude, ["r11-out-of-scope"])
        XCTAssertEqual(after.set("faults")?.select.ids, ["r11-out-of-scope"])
        XCTAssertEqual(m.cards("smoke").count, 11)
        XCTAssertEqual(m.cards("faults").map(\.id), ["r01-matcher-times-out", "r11-out-of-scope"])
        XCTAssertTrue(m.message?.contains("saved trials/suites.yaml") ?? false, m.message ?? "")
        // The page inside the Trials place.
        let place = TrialsPlaceModel(projectRoot: root, base: runs)
        place.load()
        place.tab = .suites
        XCTAssertNotNil(place.suitesPageModel)
        XCTAssertNil(TrialsTab.suites.comes, "Suites is built (T3)")
        try T3Snapshots.render(TrialsPlaceView(model: place, theme: .daylight, snapshot: true), "t3-suites-in-place-light", size: CGSize(width: 1440, height: 1000))
    }
}
