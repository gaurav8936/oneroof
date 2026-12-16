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
        let titles = (env["PT_PLACES"].flatMap { $0.isEmpty ? nil : $0 } ?? "Home,Inbox,Sessions,Projects,Intake,Tools,Factory,Agents,Evals,Train,Loops,Trace,Resources,Ship,Emulator,QA,Experiments,Learn,Files,Macs & Settings")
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
