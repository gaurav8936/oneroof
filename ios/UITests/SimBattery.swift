import XCTest

// ONR-52 · the simulator battery (owner 12-14, after the Antigravity flashing regression: "a full battery of
// comprehensive tests on the simulator for all agents, and only then you certify and push").
// Drives the real app against ONE throwaway session on this Mac's helper. Run by Tests/sim-battery.py, which starts the
// session (one per agent), plays the Mac window next to it, watches the session's size from outside, and passes:
//   SB_PAIR   the pairing link (127.0.0.1 first)      SB_SID   the session id      SB_AGENT  claude|codex|agy|…
//   SB_OUT    a folder for screenshots + the result lines the harness reads
// The app shows its live view's counters in the element `uitest.live` when launched with -OneRoofUITest YES.

final class SimBattery: XCTestCase {
    private var app: XCUIApplication!
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var agent: String { env["SB_AGENT"] ?? "?" }
    private var out: String { env["SB_OUT"] ?? NSTemporaryDirectory() }

    override func setUpWithError() throws {
        // ONR-52 review: only Tests/sim-battery.py runs this (its own scheme, OneRoofSimBattery), with a throwaway
        // session it started and a Mac stand-in; anywhere else there is nothing to drive.
        guard env["SB_PAIR"] != nil, env["SB_OUT"] != nil else {
            throw XCTSkip("simulator battery: run it with python3.11 ios/Tests/sim-battery.py")
        }
        continueAfterFailure = true
        app = XCUIApplication()
        addUIInterruptionMonitor(withDescription: "alerts") { alert in
            for b in ["Don’t Allow", "Don't Allow", "Allow", "OK"] where alert.buttons[b].exists {
                alert.buttons[b].tap()
                return true
            }
            return false
        }
    }

    /// Launches the app; with a session, opens it from its row and returns false (no gesture may follow) unless the
    /// screen on top is exactly that throwaway session. The owner's own sessions are never touched.
    @discardableResult
    private func launch(open sid: String?) -> Bool {
        try? FileManager.default.removeItem(atPath: readoutPath)
        app.launchArguments = ["-OneRoofUITest", "YES", "-OneRoofUITestFile", readoutPath, "-OneRoofPair", env["SB_PAIR"] ?? "",
                               "-padPlace", "sessions"]   // the iPad starts on its Sessions place (the iPhone ignores it)
        // ONR-71: the turn bar is off by default; --rail runs the battery with it on.
        app.launchArguments += ["-showTurnRail", env["SB_RAIL"] == "1" ? "YES" : "NO"]
        // iOS sometimes hands XCUITest a prewarmed process that never saw the launch arguments (no test mode: the
        // cursor keeps animating, no counters): relaunch until the app says it is in test mode.
        var ready = false
        for attempt in 1...4 where !ready {
            try? FileManager.default.removeItem(atPath: readoutPath + ".ready")
            if attempt > 1 { app.terminate(); report("INFO relaunch \(attempt): the app started without its test arguments") }
            app.launch()
            for _ in 0..<40 where !ready {
                ready = FileManager.default.fileExists(atPath: readoutPath + ".ready")
                if !ready { usleep(250_000) }
            }
        }
        guard ready else { report("FAIL the app never started in test mode (stopping: no gestures)"); return false }
        dismissSpringboardAlert()
        guard sid != nil else { return true }
        // Open it as the owner does: a tap on its row, in the right tab (the app remembers the last tab).
        let tab = app.buttons[agent == "shell" ? "Terminals" : "Sessions"].firstMatch
        if tab.waitForExistence(timeout: 10) { tab.tap() }
        let title = "ONR-52 battery: \(agent) (throwaway)"
        let row = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "ONR-52 battery: \(agent) ")).firstMatch
        guard row.waitForExistence(timeout: 30) else {
            report("FAIL the session's row is not in the list (stopping: no gestures)")
            shot("0-no-row")
            return false
        }
        row.tap()
        guard app.navigationBars[title].waitForExistence(timeout: 10) else {
            report("FAIL the opened screen is not the throwaway session (stopping: no gestures)")
            shot("0-wrong-screen")
            return false
        }
        return true
    }

    private func dismissSpringboardAlert() {
        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<3 {
            for b in ["Don’t Allow", "Don't Allow"] where sb.buttons[b].waitForExistence(timeout: 1.5) {
                sb.buttons[b].tap()
            }
        }
    }

    // MARK: readout

    /// The live view's counters, written by the app 4×/s to a file (OneRoofUITestFile). Fresh = written in the last 2 s.
    private var readoutPath: String { (out as NSString).appendingPathComponent("live-\(agent).txt") }
    private var readout: String? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: readoutPath),
              let m = a[.modificationDate] as? Date, Date().timeIntervalSince(m) < 2,
              let t = try? String(contentsOfFile: readoutPath, encoding: .utf8) else { return nil }
        return t
    }
    private var shown: String { readout ?? "no live view" }

    private func line() -> [String: String] {
        guard let r = readout else { return [:] }
        var d: [String: String] = [:]
        for part in r.split(separator: " ") {
            let kv = part.split(separator: "=", maxSplits: 1)
            if kv.count == 2 { d[String(kv[0])] = String(kv[1]) }
        }
        return d
    }

    private func int(_ k: String) -> Int { Int(line()[k] ?? "") ?? -1 }

    private func waitFor(_ what: String, timeout: TimeInterval = 20, _ ok: ([String: String]) -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if ok(line()) { return true }
            usleep(200_000)
        }
        report("WAIT-TIMEOUT \(what): \(shown)")
        try? app.debugDescription.write(toFile: (out as NSString).appendingPathComponent("\(agent)-tree-\(what).txt"),
                                        atomically: true, encoding: .utf8)
        return false
    }

    /// One line per check for the harness (and the owner's QA record).
    private func report(_ s: String) {
        let f = (out as NSString).appendingPathComponent("results-\(agent).txt")
        let l = "\(agent) \(name) \(s)\n"
        if let h = FileHandle(forWritingAtPath: f) { h.seekToEndOfFile(); h.write(Data(l.utf8)); h.closeFile() }
        else { FileManager.default.createFile(atPath: f, contents: Data(l.utf8)) }
    }

    private func check(_ ok: Bool, _ what: String, file: StaticString = #filePath, line ln: UInt = #line) {
        report("\(ok ? "PASS" : "FAIL") \(what) | \(shown)")
        XCTAssert(ok, what, file: file, line: ln)
    }

    private func shot(_ step: String) {
        let s = XCUIScreen.main.screenshot()
        try? s.pngRepresentation.write(to: URL(fileURLWithPath: (out as NSString).appendingPathComponent("\(agent)-\(step).png")))
        let a = XCTAttachment(screenshot: s)
        a.name = "\(agent)-\(step)"
        a.lifetime = .keepAlways
        add(a)
    }

    /// Still on the session screen: the live view is on screen, nothing slid in over it.
    /// Still on the session: its live view is writing, and the bar on top is the throwaway session's (nothing pushed).
    private var onSession: Bool {
        readout != nil && app.navigationBars["ONR-52 battery: \(agent) (throwaway)"].exists && !app.navigationBars.element(boundBy: 1).exists
            || line()["inplace"] == "true"
    }

    /// A drag in the terminal's text, left of the rail. Finger moving down = earlier output.
    private func drag(from y0: CGFloat, to y1: CGFloat, x: CGFloat = 0.42, hold: TimeInterval = 0.02, x1: CGFloat? = nil,
                      velocity: XCUIGestureVelocity = .fast) {
        let a = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y0))
        let b = app.coordinate(withNormalizedOffset: CGVector(dx: x1 ?? x, dy: y1))
        a.press(forDuration: hold, thenDragTo: b, withVelocity: velocity, thenHoldForDuration: 0.05)
    }

    // MARK: the live session

    func test_1_live_session() throws {
        guard let sid = env["SB_SID"] else { throw XCTSkip("no throwaway session: run it with ios/Tests/sim-battery.py") }
        guard launch(open: sid) else { XCTFail("the throwaway session did not open; nothing else was done"); return }
        check(waitFor("live view", timeout: 25) { !$0.isEmpty }, "opens the session's live view")
        check(waitFor("live", timeout: 25) { $0["state"] == "live" && $0["size"] != "-" }, "connects live and gets the session's size")
        sleep(3)   // the take on open (ONR-29) and the agent's redraw settle
        shot("1-open")
        let alt = line()["alt"] == "true"
        report("INFO alt=\(alt) milestones=\(line()["milestones"] ?? "?")")
        if env["SB_READABLE"] == "1" {   // Claude, Codex, Antigravity, Gemini: the phone reads their record (ONR-38)
            check(waitFor("milestones", timeout: 25) { Int($0["milestones"] ?? "0") ?? 0 > 0 },
                  "the phone has the conversation (turns on the rail)")
        }

        // A. Steady: nothing typed by the phone while it only watches (the flashing came from automatic replies).
        let typed0 = int("typed")
        sleep(6)
        check(int("typed") == typed0, "watching sends no typed input (typed stays \(typed0))")
        shot("2-steady")

        // B. ONR-71 (owner 12-15): simple scrolling. With the turn bar off (the default) a swipe scrolls the terminal
        // itself: never a history view, never a screen pushed, never typing; Back to bottom brings it home.
        let ticks0 = int("ticks"), y0 = int("ydisp"), off0 = int("offset")
        let railOn = env["SB_RAIL"] == "1"
        drag(from: 0.35, to: 0.75)                       // finger down = earlier output
        sleep(1)
        shot("3-swipe-down")
        check(int("typed") == typed0, "swipe down sends no typing")
        check(onSession, "swipe down: still on the session (no slide-in)")
        if !railOn {
            check(line()["inplace"] == "false", "swipe down never swaps to a history view (simple scrolling)")
            if alt {
                check(int("back") > 0, "full-screen agent: swipe down scrolls the agent's own view back (back \(int("back")))")
            } else {
                check(int("bottom") > 0 || y0 > 0, "normal screen: there is history to scroll (the test is real)")
                check(int("ydisp") != y0 || int("offset") != off0,
                      "normal screen: swipe down scrolls the phone's own history (ydisp \(y0) → \(int("ydisp")), offset \(off0) → \(int("offset")))")
            }
            let bottom = app.buttons["Back to bottom"]
            check(bottom.waitForExistence(timeout: 3), "Back to bottom shows once scrolled back")
            shot("4-scrolled-back")
            // ONR-212: Claude Code draws its own "Jump to bottom (click) ↓" line while scrolled back; the phone reads it
            let drawsLine = agent == "claude"
            if drawsLine {
                check(waitFor("agent's line", timeout: 4) { ($0["marker"] ?? "-") != "-" }, "Claude's own Jump to bottom line is seen on the screen (marker \(line()["marker"] ?? "-"))")
            }
            let clicks0 = int("clicks")
            if bottom.exists { bottom.tap() }
            check(waitFor("home", timeout: 8) { $0["away"] == "false" }, "Back to bottom returns to the newest line (back \(int("back")))")
            check(waitFor("button gone", timeout: 3) { _ in !self.app.buttons["Back to bottom"].exists }, "Back to bottom hides at the bottom")
            if drawsLine {
                check(int("clicks") > clicks0, "Back to bottom clicked Claude's own line (clicks \(clicks0) → \(int("clicks")))")
                check(waitFor("line gone", timeout: 4) { ($0["marker"] ?? "-") == "-" }, "Claude's line is gone: really at the bottom")
                // ONR-212: a tap on Claude's own line works too (it was a dead tap: the phone never sent a click)
                drag(from: 0.35, to: 0.75)
                if waitFor("line again", timeout: 4, { ($0["markerat"] ?? "-") != "-" }) {
                    let xy = (line()["markerat"] ?? "-").split(separator: ",").compactMap { Double($0) }
                    shot("4b-line-before-tap")
                    // Review R1 #4: the line can go between the wait and this read; never index an empty spot
                    guard xy.count == 2 else { check(false, "Claude's line has a spot to tap (markerat \(line()["markerat"] ?? "-"))"); return }
                    let c1 = int("clicks")
                    app.coordinate(withNormalizedOffset: CGVector(dx: xy[0], dy: xy[1])).tap()
                    check(waitFor("home by the line", timeout: 8) { $0["away"] == "false" && ($0["marker"] ?? "-") == "-" },
                          "a tap on Claude's own Jump to bottom line returns to the newest line")
                    check(int("clicks") > c1, "the tap on the line sent a click (clicks \(c1) → \(int("clicks")))")
                    check(int("typed") == typed0, "the tap on the line typed nothing")
                } else {
                    check(false, "Claude's line shows again after a second swipe back")
                }
            }
        } else if alt, Int(line()["milestones"] ?? "0") ?? 0 > 0 {
            check(line()["inplace"] == "true", "turn bar on: full-screen agent: swipe down opens the phone's own history in place")
            if app.buttons["Back to the live terminal"].exists { app.buttons["Back to the live terminal"].tap(); usleep(400_000) }
        }

        // C. Quick flicks, both directions, also near the right edge: never a slide-in, never a history view, no typing.
        for i in 0..<4 {
            drag(from: i % 2 == 0 ? 0.3 : 0.75, to: i % 2 == 0 ? 0.75 : 0.3, x: i < 2 ? 0.42 : 0.92)
            usleep(300_000)
            if railOn, line()["inplace"] == "true", app.buttons["Back to the live terminal"].exists { app.buttons["Back to the live terminal"].tap(); usleep(400_000) }
            if !railOn { check(line()["inplace"] == "false", "flick \(i + 1): no history view") }
        }
        sleep(1)
        shot("5-after-flicks")
        check(onSession, "after quick flicks (also by the right edge): still on the session")
        check(int("typed") == typed0, "flicks send no typing")
        if app.buttons["Back to bottom"].exists { app.buttons["Back to bottom"].tap(); _ = waitFor("home", timeout: 8) { $0["away"] == "false" } }

        // D. A sideways swipe in the text does not navigate.
        drag(from: 0.5, to: 0.5, x: 0.3, x1: 0.8)
        usleep(800_000)
        check(onSession, "a sideways swipe in the text does not leave the session")

        // E. ONR-69 (owner 12-15: "the snippets are gone"): a drag ON the rail shows the turn previews straight away;
        // a swipe just left of it is a scroll and shows none.
        if !railOn {
            report("INFO turn bar off (default): rail checks skipped (run with --rail)")
        } else if Int(line()["milestones"] ?? "0") ?? 0 > 1 {
            if line()["inplace"] == "true", app.buttons["Back to the live terminal"].exists { app.buttons["Back to the live terminal"].tap(); usleep(400_000) }
            let w = app.frame.width
            let p0 = int("previews")
            drag(from: 0.30, to: 0.62, x: 5 / w, hold: 0.05)   // ONR-70: the rail is on the LEFT edge
            sleep(1)
            check(int("previews") > p0, "a drag on the rail shows a turn preview (previews \(p0) → \(int("previews")))")
            check(onSession, "after the rail drag: still on the session")
            let p1 = int("previews")
            drag(from: 0.62, to: 0.30, x: 34 / w)
            sleep(1)
            check(int("previews") == p1, "a swipe 34 pt from the edge is a scroll, never a preview")
            if line()["inplace"] == "true", app.buttons["Back to the live terminal"].exists { app.buttons["Back to the live terminal"].tap(); usleep(400_000) }
            check(int("ticks") == ticks0 && int("typed") == typed0, "rail drags send nothing to the Mac")
            shot("5c-after-rail")
        } else if railOn, env["SB_READABLE"] == "1", Int(env["SB_TURNS"] ?? "0") ?? 0 > 0 {   // review R3: readable agents only
            // ONR-69 review R2: turns were asked for, so the rail checks must run; fewer turns is a failure, not a skip.
            check(false, "the rail checks ran: \(env["SB_TURNS"] ?? "?") extra turns were asked for but the phone has \(line()["milestones"] ?? "0") turn(s)")
        } else {
            report("INFO rail previews not checked: fewer than 2 turns (run with --turns)")
        }

        // F. ONR-70 (owner 12-15 on a real iPhone: "when I try to scroll it pops on the right" and "the Mac scrolls too"):
        // fast thumb swipes on the right side of the screen, both ways. Nothing may reach the Mac by ANY path (sent=),
        // no turn preview may open, the session stays on screen.
        do {
            if line()["inplace"] == "true", app.buttons["Back to the live terminal"].exists { app.buttons["Back to the live terminal"].tap(); usleep(400_000) }
            let sent0 = int("sent"), prev0 = int("previews")
            for (i, x) in [0.86, 0.92, 0.95, 0.97, 0.86, 0.92].enumerated() {
                let down = i % 2 == 0
                drag(from: down ? 0.30 : 0.72, to: down ? 0.72 : 0.30, x: CGFloat(x), hold: 0.01)
                usleep(350_000)
                report("INFO thumb swipe \(down ? "down" : "up") at x=\(x): sent=\(int("sent")) scrollsent=\(int("scrollsent")) previews=\(int("previews")) inplace=\(line()["inplace"] ?? "?")")
                if line()["inplace"] == "true", app.buttons["Back to the live terminal"].exists { app.buttons["Back to the live terminal"].tap(); usleep(400_000) }
            }
            // ONR-70: a slow read-along drag at the very edge, the kind that opened the reader on Codex.
            for (i, x) in [0.97, 0.97].enumerated() {
                drag(from: i == 0 ? 0.30 : 0.70, to: i == 0 ? 0.70 : 0.30, x: CGFloat(x), hold: 0.01, velocity: .slow)
                usleep(500_000)
                report("INFO slow edge drag \(i == 0 ? "down" : "up"): previews=\(int("previews")) onSession=\(onSession)")
                check(onSession, "a slow drag along the edge never opens a screen (reader)")
                if !onSession, app.navigationBars.buttons.firstMatch.exists { app.navigationBars.buttons.firstMatch.tap(); sleep(1) }
            }
            shot("5d-after-thumb")
            check(int("typed") == typed0, "thumb swipes send no typing (scroll only: sent \(sent0) → \(int("sent")))")
            if !railOn { check(line()["inplace"] == "false", "thumb swipes never swap to a history view") }
            check(int("previews") == prev0, "thumb swipes on the right side never open a turn preview (previews \(prev0) → \(int("previews")))")
            check(onSession, "after thumb swipes: still on the session")
        }

        // D2. "Read from newest" (the ⋯ menu): the phone's own copy of the conversation, in place; ↓ Current returns.
        let ticksR = int("ticks")   // ONR-71: swipes now scroll the agent; reading is judged from here
        if env["SB_READABLE"] == "1", Int(line()["milestones"] ?? "0") ?? 0 > 0 {
            app.buttons["session.more"].firstMatch.tap()
            let item = app.buttons["Read from newest"].firstMatch
            check(item.waitForExistence(timeout: 4), "the ⋯ menu offers Read from newest")
            if item.exists {
                item.tap()
                check(waitFor("inplace", timeout: 5) { $0["inplace"] == "true" }, "Read from newest opens the history in place")
                let prompt = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'numbers 1 to 120'")).firstMatch
                check(prompt.waitForExistence(timeout: 6), "the history shows the question that was asked")
                let reply = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '119'")).firstMatch
                check(reply.waitForExistence(timeout: 6), "the history shows the agent's answer")
                shot("5b-read-from-newest")
                check(int("ticks") == ticksR && int("typed") == typed0, "reading sends nothing to the Mac")
                if app.buttons["Back to the live terminal"].exists { app.buttons["Back to the live terminal"].tap() }
                check(waitFor("back", timeout: 4) { $0["inplace"] == "false" }, "↓ Current returns")
            }
        }

        // E. Size ownership (ONR-29, restored by ONR-71: readable text on the phone): the phone took the size on open,
        // the Mac's keypress gave it back, and it stays the Mac's.
        check(line()["took"] == "true", "the phone took the session's size on open (readable text)")
        let mac = env["SB_MAC_SIZE"] ?? "169x72"
        check(waitFor("mac size", timeout: 15) { $0["holds"] == "false" && $0["size"] == mac && $0["state"] == "live" },
              "the Mac's keypress gives it its size back (\(mac), the phone does not hold it)")
        var reverted = false
        for _ in 0..<20 {   // 10 s: it must stay the Mac's
            let l = line()
            if l["holds"] == "true" || l["size"] != mac || l["state"] != "live" { reverted = true; break }
            usleep(500_000)
        }
        check(!reverted, "the size stays the Mac's for 10 s (no retake by the phone)")
        check(int("typed") == typed0, "still nothing typed")
        report("INFO final \(shown)")
        shot("6-end")
    }

    // MARK: the session list (ONR-40 families) — reads only, attaches to nothing

    func test_2_session_list_families() {
        launch(open: nil)
        let strip = app.buttons.matching(NSPredicate(format: "label CONTAINS 'review round' OR label CONTAINS 'sub-session'")).firstMatch
        guard strip.waitForExistence(timeout: 20) else {
            report("SKIP no session family on this Mac right now")
            shot("list")
            return
        }
        shot("list-1")
        let before = strip.label, was = before.contains("expanded")
        // Nested rows (the list draws only what is on screen, so the family opened is the top one).
        let reviewRows = { self.app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Nested under its primary'")).count }
        let rowsBefore = reviewRows()
        strip.tap()
        sleep(1)
        let again = app.buttons.matching(NSPredicate(format: "label CONTAINS 'review round' OR label CONTAINS 'sub-session'")).firstMatch
        let after = again.label
        check(after.contains("expanded") != was, "a family's strip toggles open/closed (\(before) → \(after))")
        check(was ? reviewRows() < rowsBefore : reviewRows() > rowsBefore,
              "the review sessions \(was ? "fold away" : "show under their primary") (nested rows \(rowsBefore) → \(reviewRows()))")
        shot("list-2")
        again.tap()
        sleep(1)
        let back = app.buttons.matching(NSPredicate(format: "label CONTAINS 'review round' OR label CONTAINS 'sub-session'")).firstMatch
        check(back.label.contains("expanded") == was, "and back")
    }
}
