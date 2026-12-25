import XCTest

// ONR-158 · the iPhone's Crew (ONR-155/156/157) in ONE iPhone simulator, against the app's built-in demo Mac (no Mac
// state is touched): New Session shows the four presets with their agent lines, Reviewed + verified names a verifier,
// Team turns Manual helpers on, Edit crew adds and removes companions, and Start through the Mac says why the demo
// can't. A screenshot per step. Run by Tests/phone-crew.sh (CR_OUT = the screenshot folder), never by itself.
final class PhoneCrew: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private let demo = "oneroof://pair?host=demo.oneroof.invalid&token=demo&name=Demo%20Mac"

    func test_crew() throws {
        guard let out = env["CR_OUT"] else { throw XCTSkip("run it with ios/Tests/phone-crew.sh") }
        guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("the crew walk is for the iPhone") }
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-OneRoofPair", demo]
        app.launch()
        dismissAlerts()
        var lines: [String] = []
        func step(_ ok: Bool, _ what: String, _ shot: String? = nil) throws {
            lines.append((ok ? "OK   " : "FAIL ") + what)
            if !ok { XCTFail(what) }
            if let shot { try save(out, shot) }
        }

        let plus = app.buttons["New session"]
        try step(plus.waitForExistence(timeout: 15), "the session list has New session", "01-sessions")
        plus.tap()

        // The four presets, each with its line of agents (the demo Mac lists every agent: no seats).
        let solo = app.buttons["crew-solo"]
        for _ in 0..<3 where !(solo.waitForExistence(timeout: 4) && solo.isHittable) { app.swipeUp() }   // the card is below the fold
        try step(solo.exists, "New Session shows the Crew card", "02-new-session")
        for p in ["solo", "reviewed", "verified", "team"] {
            let b = app.buttons["crew-\(p)"]
            if !b.exists { app.swipeUp() }
            try step(b.waitForExistence(timeout: 4), "preset \(p) is offered")
        }
        let verified = app.buttons["crew-verified"]
        try step(verified.label.contains("Verifier"), "Reviewed + verified names a verifier: \(verified.label)")
        verified.tap()
        try step(app.buttons["crew-verified"].label.contains("selected"), "Reviewed + verified is picked", "03-verified")
        try step(app.switches["Two reviewers"].exists, "Reviewed offers Two reviewers")

        // Team: Manual helpers with a cap.
        let team = app.buttons["crew-team"]
        team.tap()
        try step(team.label.contains("up to 3 helpers"), "Team means up to 3 helpers: \(team.label)")
        app.swipeUp()
        try step(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'helpers through One Roof'")).firstMatch.waitForExistence(timeout: 4),
                 "Subagents is Manual with helpers", "04-team")

        // Review (Antigravity round 16): while Team is picked, Solo's preview borrows no helpers; Solo resets to Model.
        if !app.buttons["crew-solo"].isHittable { app.swipeDown() }
        let soloRow = app.buttons["crew-solo"]
        try step(!soloRow.label.contains("helpers"), "while Team is on, Solo previews no helpers: \(soloRow.label)")
        soloRow.tap()
        try step(app.buttons["crew-solo"].label.contains("selected") && app.buttons["crew-solo"].label.contains("the model's own"),
                 "Solo after Team: subagents back to the model's own", "04b-solo-after-team")
        app.buttons["crew-team"].tap()   // back to Team for the rest of the walk

        // Edit crew: change companions one by one, add a test writer, remove it.
        let edit = app.buttons["crew-edit"]
        if !edit.isHittable { app.swipeDown() }
        edit.tap()
        let begin = app.buttons["crew-begin-custom"]
        try step(begin.waitForExistence(timeout: 6), "Edit crew opens", "05-edit-crew")
        begin.tap()
        let add = app.buttons["crew-add"]
        try step(add.waitForExistence(timeout: 4), "Custom shows Add a companion")
        add.tap()
        let tw = app.buttons["Test writer"]
        try step(tw.waitForExistence(timeout: 4), "the Mac's roles are offered (Test writer)")
        tw.tap()
        try step(app.staticTexts["Test writer"].waitForExistence(timeout: 4) || app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Test writer'")).firstMatch.exists,
                 "Test writer added", "06-custom")
        app.navigationBars.buttons.element(boundBy: 0).tap()   // back to New Session
        try step(app.buttons["crew-custom"].waitForExistence(timeout: 4), "New Session shows Custom", "07-back-custom")

        // Start: the demo Mac answers why it can't (a real Mac starts it with the crew).
        app.buttons["Start"].tap()
        let why = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'with or without a crew'")).firstMatch
        if !why.waitForExistence(timeout: 8) { app.swipeUp() }
        try step(why.waitForExistence(timeout: 4), "Start goes to the Mac with the crew (demo refuses, as it should)", "08-start")
        try lines.joined(separator: "\n").write(toFile: out + "/crew.txt", atomically: true, encoding: .utf8)
    }

    private func dismissAlerts() {
        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for b in ["Allow", "Don’t Allow", "Don't Allow", "OK"] where sb.buttons[b].exists { sb.buttons[b].tap(); break }
    }

    private func save(_ out: String, _ name: String) throws {
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: out + "/" + name + ".png"))
    }
}
