import XCTest

// ONR-IPHONE · iPad parity tour: opens every place in the iPad rail (and Settings' panes) and saves a screenshot of
// each, so a person or agent can check the iPad against the Mac page by page. Run by Tests/pad-tour.sh, never by itself:
//   PT_PAIR  the pairing link    PT_OUT  a folder for the screenshots    PT_PLACES  optional comma list of rail titles
final class PadTour: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    func test_tour() throws {
        guard let out = env["PT_OUT"], let pair = env["PT_PAIR"] else { throw XCTSkip("run it with ios/Tests/pad-tour.sh") }
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("the tour is for the iPad shell") }
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-OneRoofPair", pair, "-padPlace", "home"]
        app.launch()
        dismissAlerts()
        let titles = (env["PT_PLACES"].flatMap { $0.isEmpty ? nil : $0 } ?? "Home,Inbox,Sessions,Use Cases,Intake,Tools,Factory,Agents,Evals,Train,Loops,Trace,Resources,Ship,Emulator,QA,Experiments,Learn,Files,Macs & Settings")
            .split(separator: ",").map(String.init)
        var lines: [String] = []
        for (i, t) in titles.enumerated() {
            let row = app.collectionViews.firstMatch.staticTexts[t].firstMatch
            if !row.waitForExistence(timeout: 8) {
                app.collectionViews.firstMatch.swipeUp()
            }
            guard row.waitForExistence(timeout: 4) else {
                lines.append("MISSING \(t)")
                XCTFail("the rail has no place titled \(t)")
                continue
            }
            if !row.isHittable { app.collectionViews.firstMatch.swipeUp() }
            row.tap()
            sleep(5)   // the page loads from the Mac's helper
            dismissAlerts()
            try save(app, out, String(format: "%02d-%@", i + 1, t.replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "&", with: "and")))
            let err = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'helper' OR label CONTAINS[c] 'could not'")).firstMatch
            lines.append((err.exists ? "WARN " : "OK ") + t + (err.exists ? " · " + err.label : ""))
            if i == 0 { app.collectionViews.firstMatch.swipeDown() }
        }
        try lines.joined(separator: "\n").write(toFile: out + "/tour.txt", atomically: true, encoding: .utf8)
    }

    /// ONR-92 · the tabs the iPad gained in 1.4.0, one screenshot each (PT_TABS=1 in Tests/pad-tour.sh).
    func test_tabs() throws {
        guard let out = env["PT_OUT"], let pair = env["PT_PAIR"] else { throw XCTSkip("run it with ios/Tests/pad-tour.sh") }
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("the tour is for the iPad shell") }
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-OneRoofPair", pair, "-padPlace", "home"]
        app.launch()
        dismissAlerts()
        try tabs(app, out, report: "tabs.txt", [
            ("QA", ["Run"]), ("QA", ["Trials"]), ("Train", ["Router"]), ("Train", ["Jobs"]), ("Factory", ["Agent runs"]),
            ("Trace", ["?History", "Traces"]), ("Inbox", ["Loops"]), ("Inbox", ["Decided"]), ("Use Cases", []),
            ("Sessions", ["Agents", "@first", "Crew"]), ("Sessions", ["Agents", "@first", "Plan"]), ("Sessions", ["Agents", "@first", "Agents"]),
        ])
    }

    /// ONR-100 (1.4.1): the BUILD tabs parked from 1.4.0. PT_TEST=test_parked bash ios/Tests/pad-tour.sh → parked.txt
    func test_parked() throws {
        guard let out = env["PT_OUT"], let pair = env["PT_PAIR"] else { throw XCTSkip("run it with ios/Tests/pad-tour.sh") }
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("the tour is for the iPad shell") }
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-OneRoofPair", pair, "-padPlace", "home"]
        app.launch()
        dismissAlerts()
        try tabs(app, out, report: "parked.txt", [
            ("Agents", ["Architecture"]), ("Agents", ["Agents"]), ("Agents", ["Models"]), ("Agents", ["Capabilities"]),
            ("Evals", ["Models"]), ("Evals", ["Capabilities"]), ("Intake", ["Examples"]), ("Intake", ["Preview"]),
            ("Intake", ["Capabilities"]), ("Factory", ["Capabilities"]), ("Train", ["Capabilities"]),
            ("Emulator", ["The system"]), ("Emulator", ["The dataset"]), ("Emulator", ["Endpoints"]),
            ("Agents", ["Matrix"]), ("Emulator", ["Project"]), ("Intake", ["Overview"]), ("Evals", ["Results"]),
        ])
    }

    /// Open each place, tap its tabs in order, screenshot, and write one line per step to `report`.
    private func tabs(_ app: XCUIApplication, _ out: String, report: String, _ steps: [(String, [String])]) throws {
        var lines: [String] = []
        for (i, (place, taps)) in steps.enumerated() {
            let row = app.collectionViews.firstMatch.staticTexts[place].firstMatch
            if !row.waitForExistence(timeout: 8) { app.collectionViews.firstMatch.swipeUp() }
            guard row.waitForExistence(timeout: 4) else { lines.append("MISSING \(place)"); XCTFail("no place \(place)"); continue }
            if !row.isHittable { app.collectionViews.firstMatch.swipeUp() }
            row.tap()
            sleep(4)
            var ok = true
            for t in taps {
                if t == "@first" {
                    // the first session row of the middle column (the rail is the first collection view)
                    let cell = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'ONR:'")).firstMatch
                    if cell.waitForExistence(timeout: 6) { cell.tap(); sleep(5) } else { ok = false; lines.append("NOROW \(place)"); XCTFail("no session row in \(place)") }
                    continue
                }
                let optional = t.hasPrefix("?"), label = optional ? String(t.dropFirst()) : t   // "?" = only when it is there
                let b = app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", label, label + " ")).firstMatch   // "Crew 6"
                let e = b.waitForExistence(timeout: optional ? 2 : 5) ? b : app.staticTexts[label].firstMatch
                if e.waitForExistence(timeout: 2) { e.tap(); sleep(4) } else if !optional { ok = false; lines.append("NOTAB \(place) › \(label)"); XCTFail("no \(label) in \(place)") }   // review R1/R2: a required miss fails
            }
            dismissAlerts()
            let name = ([place] + taps.filter { $0 != "@first" && !$0.hasPrefix("?") }).joined(separator: "-")
            try save(app, out, String(format: "T%02d-%@", i + 1, name.replacingOccurrences(of: " ", with: "_")))
            let err = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'helper' OR label CONTAINS[c] 'could not'")).firstMatch
            // ONR-100: a page that never loaded (only its tab row, or still spinning) is BLANK, not OK.
            let content = app.collectionViews.count > 1 ? app.collectionViews.element(boundBy: 1) : app.collectionViews.firstMatch
            let blank = content.cells.count <= 1 || app.staticTexts["Loading…"].exists
            lines.append((ok ? (blank ? "BLANK " : (err.exists ? "WARN " : "OK ")) : "PARTIAL ") + name + (err.exists ? " · " + err.label : "")
                         + " · \(content.cells.count) rows")
            if place == "Sessions" { app.collectionViews.firstMatch.swipeDown() }
        }
        try lines.joined(separator: "\n").write(toFile: out + "/" + report, atomically: true, encoding: .utf8)
    }

    private func dismissAlerts() {
        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for b in ["Allow", "Don’t Allow", "Don't Allow", "OK"] where sb.buttons[b].exists { sb.buttons[b].tap(); break }
    }

    /// Throws when the screenshot cannot be written, so a tour never passes without its pictures.
    private func save(_ app: XCUIApplication, _ out: String, _ name: String) throws {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try png.write(to: URL(fileURLWithPath: out + "/" + name + ".png"))
    }
}
