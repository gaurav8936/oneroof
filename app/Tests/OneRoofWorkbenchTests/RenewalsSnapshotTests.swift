import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// Renewals example · Real screens of the renewals desk (`examples/vendor-renewals`) for The Agent System Blueprint v2, Part 3:
/// New system with the six answers, the contract-renewal recipe in the Factory (and its decide block's inspector), and
/// Trials after a run (Overview, Rig, Faults). PNGs in `app/build/test-artifacts/renewals/` (gitignored).
@MainActor
final class RenewalsSnapshotTests: XCTestCase {
    static var project: String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("examples/vendor-renewals").path
    }
    static var out: URL {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/renewals")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    var tmp = ""
    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("renewals-snap-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: tmp + "/trial-runs", withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    /// A writable copy (a Trials run stores its results; the example is never written).
    func projectCopy() throws -> String {
        let root = tmp + "/vendor-renewals"
        try FileManager.default.copyItem(atPath: Self.project, toPath: root)
        return root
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

    func trailing(_ t: ThemeTokens) -> AnyView {
        AnyView(HStack(spacing: 14) {
            Text("DESIGNING  Renewals desk ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
            Text("RUNNING ON ● Emulator · in-process ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
        })
    }

    func testNewSystemWithTheSixAnswers() throws {
        let d = try XCTUnwrap(FileManager.default.contents(atPath: Self.project + "/new-system/answers.json"))
        let m = NewSystemModel(answers: try JSONDecoder().decode(SixAnswers.self, from: d))
        XCTAssertEqual(m.plan.primary, .documents)
        for theme in [ThemeName.daylight, .midnight] {
            let t = theme.tokens
            let v = NewSystemPage(model: m, interactive: false, trailing: trailing(t))
                .environment(\.wbTheme, t).environment(\.colorScheme, t.isDark ? .dark : .light)
            try render(v, CGSize(width: 1500, height: 1040), "renewals-new-system-\(theme.isDark ? "dark" : "light")")
        }
        m.select("read")
        XCTAssertEqual(m.selectedBlock?.agentType, "reader")
        let t = ThemeName.daylight.tokens
        try render(NewSystemPage(model: m, interactive: false, trailing: trailing(t)).environment(\.wbTheme, t).environment(\.colorScheme, .light),
                   CGSize(width: 1500, height: 1040), "renewals-new-system-why-light")
    }

    func testTheRecipeInTheFactory() throws {
        let views = FactoryBuildViewTests()
        let size = CGSize(width: 1440, height: 960)
        let url = URL(fileURLWithPath: Self.project + "/recipes/contract-renewal.yaml")
        for theme in [ThemeName.daylight, .midnight] {
            let w = try views.designer(url, size: size)
            w.checkNow(announce: false)
            XCTAssertTrue(w.problems.filter { $0.severity == .error }.isEmpty, w.problems.map(\.message).joined(separator: "; "))
            let t = theme.tokens
            let page = VStack(spacing: 0) {
                FactoryBuildHeader(mode: .constant(.build), tab: .constant(.designer), interactive: false) { trailing(t) }
                WorkbenchView(model: w, theme: theme, snapshot: true)
            }.background(t.window.color).environment(\.wbTheme, t).environment(\.colorScheme, t.isDark ? .dark : .light)
            try render(page, size, "renewals-recipe-\(theme.isDark ? "dark" : "light")")
            if !theme.isDark {
                w.selection = .block("decide")
                let sel = VStack(spacing: 0) {
                    FactoryBuildHeader(mode: .constant(.build), tab: .constant(.designer), interactive: false) { trailing(t) }
                    WorkbenchView(model: w, theme: theme, snapshot: true)
                }.background(t.window.color).environment(\.wbTheme, t).environment(\.colorScheme, .light)
                try render(sel, size, "renewals-recipe-decide-light")
            }
        }
    }

    func testTrialsAfterARun() throws {
        let root = try projectCopy()
        let m = TrialsPlaceModel(projectRoot: root, base: tmp + "/trial-runs")
        m.load()
        m.runAll(trigger: "roof trials run", wait: true)
        XCTAssertNotNil(m.run)
        let size = CGSize(width: 1440, height: 1000)
        for (tab, name) in [(TrialsTab.overview, "overview"), (.rig, "rig"), (.faults, "faults")] {
            m.tab = tab
            let t = ThemeName.daylight.tokens
            try render(TrialsPlaceView(model: m, theme: .daylight, snapshot: true, trailing: trailing(t)), size, "renewals-trials-\(name)-light")
        }
    }
}
