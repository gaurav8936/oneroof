import XCTest
@testable import OneRoofCore

/// One Roof 1.x v2 window models (LAB-ONEROOF-UI-REDESIGN M0.5): looks, the Focus ladder, places, layouts.
final class LookTests: XCTestCase {
    func testLooksMatchTheHandoverTable() {
        XCTAssertEqual(Look.skyStudio.panelThemes, PanelThemes(sidebar: .sky, files: .sky, terminal: .graphite, plan: .daylight, centre: .sky))
        XCTAssertEqual(Look.mintGarden.panelThemes.terminal, .midnight)
        XCTAssertEqual(Look.lavenderDusk.panelThemes.terminal, .midnight)
        XCTAssertEqual(Look.peachPaper.panelThemes.terminal, .graphite)
        XCTAssertEqual(Look.daylight.panelThemes, PanelThemes(sidebar: .daylight, files: .daylight, terminal: .daylight, plan: .daylight, centre: .daylight))
        XCTAssertEqual(Look.midnight.panelThemes.plan, .midnight)
        XCTAssertEqual(Look.allCases.count, 6)
    }

    func testMatchingFindsTheLookOrNil() {
        for l in Look.allCases { XCTAssertEqual(Look.matching(l.panelThemes), l) }
        XCTAssertNil(Look.matching(PanelThemes(sidebar: .mint, files: .sky, terminal: .blueprint, plan: .peach, centre: .daylight)))
    }

    /// Every look keeps body text ≥ 4.5:1 on each plane it paints (TEST_CHECKLIST: ThemeV2Tests extended).
    func testEveryLookKeepsTextReadable() {
        for l in Look.allCases {
            let t = l.panelThemes
            for (name, theme) in [("rail", l.rail), ("sessions", t.sidebar), ("plan", t.plan), ("centre", t.centre)] {
                let k = theme.tokens
                for (bgName, bg) in [("control", k.control), ("sidebar", k.sidebar), ("window", k.window), ("surface", k.surface)] {
                    XCTAssertGreaterThanOrEqual(RGB.contrast(k.text, bg), 4.5, "\(l) \(name) text on \(bgName)")
                }
            }
            // The terminal card: its text on its own surface and header, and the terminal's own colours.
            let term = t.terminal.tokens
            XCTAssertGreaterThanOrEqual(RGB.contrast(term.text, term.surface), 4.5, "\(l) terminal card text")
            XCTAssertGreaterThanOrEqual(RGB.contrast(term.text, term.surface2), 4.5, "\(l) terminal card header text")
            XCTAssertGreaterThanOrEqual(RGB.contrast(term.terminal.foreground, term.terminal.background), 4.5, "\(l) terminal text")
        }
    }

    func testFocusLadderRoundTrip() {
        for start in FocusStep.allCases {
            var s = start
            for _ in 0..<3 { s = s.next }
            XCTAssertEqual(s, .focus)
            for _ in 0..<3 { s = s.previous }
            XCTAssertEqual(s, .full)
        }
        XCTAssertEqual(FocusStep.sessions.next.next.previous.previous, .sessions)
    }

    /// LAB-1235: clicks cycle 0 → 1 → 2 → 3 → 0; three clicks from Full reach Focus.
    func testStepButtonClickCyclesAndWrapsToFull() {
        XCTAssertEqual(FocusStep.full.clicked, .sessions)
        XCTAssertEqual(FocusStep.sessions.clicked, .wide)
        XCTAssertEqual(FocusStep.wide.clicked, .focus)
        XCTAssertEqual(FocusStep.focus.clicked, .full)
        XCTAssertEqual(FocusStep.full.clicked.clicked.clicked, .focus)
        for s in FocusStep.allCases { XCTAssertEqual(s.clicked.clicked.clicked.clicked, s) }
        XCTAssertEqual(FocusStep.focus.next, .focus, "⌥⌘F's ladder still stops at Focus (the window leaves it to the step before)")
    }

    func testFocusLadderPanels() {
        XCTAssertTrue(FocusStep.full.showsRail && FocusStep.full.showsInspector && FocusStep.full.showsDock)
        XCTAssertTrue(FocusStep.sessions.showsIconRow && FocusStep.sessions.showsDockLine && FocusStep.sessions.showsInspectorTab)
        XCTAssertTrue(FocusStep.wide.showsRail && FocusStep.wide.seatsInRail && !FocusStep.wide.showsDock)
        XCTAssertTrue(FocusStep.focus.showsAvatars && !FocusStep.focus.showsSessionColumn && !FocusStep.focus.showsDock)
    }

    func testPlacesOpenAtTheirDefaultStep() {
        XCTAssertEqual(Place.sessions.defaultStep, .sessions)
        for p in [Place.home, .needsYou, .work, .machine, .loops] { XCTAssertEqual(p.defaultStep, .full, "\(p)") }
        XCTAssertEqual(SessionLayout.grid.defaultStep, .wide)
        XCTAssertEqual(SessionLayout.wall.defaultStep, .wide)
        // LAB-2332: rail order; the old places keep their digits, Trace takes History's ⌃⌘9, the new ones letters.
        // LAB-2452: Work · Build (Intake ⌃⌘I) · Run, Learn at the foot; no key moved.
        XCTAssertEqual(Place.allCases.map(\.controlKey), ["1", "2", "3", "4", "I", "P", "A", "8", "R", "6", "9", "5", "S", "E", "X", "7"])   // 2.0.16: Emulator ⌃⌘E; Trials T1a: Trials ⌃⌘X
        XCTAssertEqual(Place.home.symbol, "house")
        XCTAssertEqual(Place.learn.symbol, "graduationcap")
    }

    func testNewWindowByDefaultFrom160UnlessClassicWasChosen() throws {
        let s = AppSettings()
        XCTAssertTrue(s.ui2)
        XCTAssertEqual(s.look, .skyStudio)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))   // 0.5.2.9 settings without the keys
        XCTAssertTrue(old.ui2, "1.6.0 moves everyone who never chose to the new window")
        XCTAssertNil(old.look, "settings from before 1.0.0 keep their own panel themes")
        let saved10 = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"ui2":false}"#.utf8))   // 1.0.0-1.5.0 default off
        XCTAssertTrue(saved10.ui2)
        var classic = AppSettings(); classic.look = nil; classic.ui2 = false; classic.ui2Chosen = true
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(classic))
        XCTAssertNil(back.look)
        XCTAssertFalse(back.ui2, "Classic layout, once chosen, stays")
    }

    /// LAB-1951 · ONEROOF_SELFTEST_LOOK sets the panels' themes, by look or by theme name (it set only the look's name).
    func test_LAB1951_selfTestLookSetsEveryPanelTheme() {
        let all = { (t: ThemeName) in PanelThemes(sidebar: t, files: t, terminal: t, plan: t, centre: t) }
        XCTAssertEqual(Look.selfTestThemes("midnight"), all(.midnight))
        XCTAssertEqual(Look.selfTestThemes("graphite"), all(.graphite))
        XCTAssertEqual(Look.selfTestThemes("daylight"), all(.daylight))
        XCTAssertEqual(Look.selfTestThemes("dim"), all(.graphite), "v0.1 names map as stored themes do")
        XCTAssertEqual(Look.selfTestThemes("skyStudio"), Look.skyStudio.panelThemes)
        XCTAssertNil(Look.selfTestThemes("nonsense"))
        XCTAssertNotEqual(Look.selfTestThemes("midnight"), PanelThemes(), "differs from a fresh profile's defaults")
    }
}
