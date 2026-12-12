import XCTest
@testable import OneRoofCore

/// LAB-2332 / LAB-2331: the rail's places, groups, keys, placeholders and spacing. LAB-2452 (owner 2026-12-03): 14
/// places in three labelled groups (WORK · BUILD · RUN) Intake is new; Learn sits under Ship (owner 2026-12-03), Settings alone in the foot.
final class RailPlacesTests: XCTestCase {
    func testFourteenPlacesInOrderAndGroups() {
        XCTAssertEqual(Place.allCases, [.home, .needsYou, .sessions, .work,
                                        .intake, .tools, .factory, .agents, .evals, .train,
                                        .loops, .trace, .machine, .ship,
                                        .emulator, .trials, .experiments, .learn])
        XCTAssertEqual(Place.allCases.map(\.title), ["Home", "Inbox", "Sessions", "Use Cases",
                                                     "Intake", "Tools", "Factory", "Agents", "Evals", "Train",
                                                     "Loops", "Trace", "Resources", "Ship", "Emulator", "QA", "Experiments", "Learn"])   // LAB-3007: Trials → QA; LAB-3132: Projects → Use Cases
        XCTAssertEqual(PlaceGroup.allCases, [.work, .build, .run, .sandbox, .foot])
        XCTAssertEqual(PlaceGroup.allCases.map { $0.places.count }, [4, 6, 4, 4, 0], "2.2.0 (LAB-2982): Tools joins BUILD; LAB-3007: Experiments joins SANDBOX")
        XCTAssertEqual(PlaceGroup.run.places.last, .ship)
        XCTAssertEqual(PlaceGroup.sandbox.places, [.emulator, .trials, .experiments, .learn], "LAB-3007: SANDBOX is Emulator · QA · Experiments · Learn, under the line below Ship (LAB-2492)")
        XCTAssertTrue(PlaceGroup.foot.places.isEmpty)
        // Groups are contiguous in the rail order.
        let groups = Place.allCases.map(\.group)
        XCTAssertEqual(groups.enumerated().filter { $0.offset == 0 || groups[$0.offset - 1] != $0.element }.map(\.element), PlaceGroup.labelled)
    }

    func testAgentsSitsNextToEvals() {
        let order = Array(Place.allCases)
        XCTAssertEqual(order.firstIndex(of: .agents)! + 1, order.firstIndex(of: .evals)!, "both measure: the record and the exam")
        XCTAssertEqual(Place.agents.group, .build); XCTAssertEqual(Place.evals.group, .build)
    }

    func testGroupLabelsAndTheListWithoutTheFoot() {
        XCTAssertEqual(PlaceGroup.labelled, [.work, .build, .run, .sandbox])
        XCTAssertEqual(PlaceGroup.labelled.map(\.label), ["WORK", "BUILD", "RUN", "SANDBOX"], "Trials T1a (D70): LEARN is renamed SANDBOX")
        // LAB-2838: D10's line below Ship became the Sandbox group's own (deepest) tray.
        XCTAssertLessThan(V2Layout.Rail.trayTint(depth: 0, dark: false), V2Layout.Rail.trayTint(depth: 3, dark: false), "each group's tray is deeper than the one above")
        XCTAssertEqual(V2Layout.Rail.headings(groups: 4), 4 * (V2Layout.Rail.label + V2Layout.Rail.labelGap + V2Layout.Rail.trayTop + V2Layout.Rail.trayBottom))
        XCTAssertNil(PlaceGroup.foot.label)
        for g in PlaceGroup.allCases { XCTAssertFalse(g.purpose.isEmpty, "\(g)") }
        XCTAssertEqual(Place.railList.count, 18)
        XCTAssertEqual(Place.railList.last, .learn, "Learn is the list's last place")
        XCTAssertEqual(Place.railList, Array(Place.allCases))
    }

    func testEveryPlaceHasAUniqueKeyAndASymbol() {
        let keys = Place.allCases.map(\.controlKey)
        XCTAssertEqual(Set(keys).count, keys.count, "no two places share a key")
        XCTAssertFalse(keys.contains("F"), "⌃⌘F is macOS's full screen")
        XCTAssertFalse(keys.contains("Q"), "⌃⌘Q is macOS's lock screen")
        XCTAssertFalse(keys.contains("D"), "⌃⌘D is macOS's look up")
        for k in ["N", "O", "T", "W", "J"] { XCTAssertFalse(keys.contains(Character(k)), "⌃⌘\(k) is a menu item's") }
        for p in Place.allCases { XCTAssertFalse(p.symbol.isEmpty, "\(p)") }
        let old: [Place: Character] = [.home: "1", .needsYou: "2", .sessions: "3", .work: "4", .machine: "5", .loops: "6", .learn: "7", .evals: "8",
                                       .trace: "9", .agents: "A", .factory: "P", .train: "R", .ship: "S"]
        for (p, k) in old { XCTAssertEqual(p.controlKey, k, "\(p) keeps ⌃⌘\(k)") }
        XCTAssertEqual(Place.intake.controlKey, "I")
        XCTAssertEqual(Place.trials.controlKey, "X", "Trials T1a: ⌃⌘X (⌃⌘T is a menu item's)")
        XCTAssertEqual(Place.trials.symbol, "flask", "Trials T1a: the flask (D70)")
        XCTAssertEqual(Place(rawValue: "trials"), .trials)
        XCTAssertEqual(Place.experiments.controlKey, "M", "LAB-3007: ⌃⌘M")
        XCTAssertEqual(Place.tools.controlKey, "L", "2.2.0 (LAB-2982): ⌃⌘L")
        XCTAssertEqual(Place.tools.group, .build)
        XCTAssertFalse(Place.tools.isPlanned)
    }

    /// LAB-3007: Trials is shown as QA; the stored name, ⌃⌘X, the flask, menus and links set on the old name all keep working.
    func test_LAB3007_trialsRenamedQAWithAliases() throws {
        XCTAssertEqual(Place.trials.title, "QA")
        XCTAssertEqual(Place.trials.rawValue, "trials", "window state and settings keep the stored name: nothing to migrate, nothing lost")
        XCTAssertEqual(Place(rawValue: "qa"), .trials, "the new name opens it too (self-test, deep links)")
        XCTAssertEqual(Place(rawValue: "trials"), .trials, "the old name still opens it")
        XCTAssertEqual(try JSONDecoder().decode([Place].self, from: Data(#"["trials","qa","experiments"]"#.utf8)), [.trials, .trials, .experiments])
        XCTAssertEqual(MenuRenames.carry(["Open Trials": "^@x"])["Open QA"], "^@x", "a shortcut set on Open Trials reaches Open QA")
        XCTAssertEqual(Place.experiments.title, "Experiments")
        XCTAssertEqual(Place.experiments.group, .sandbox)
        XCTAssertFalse(Place.experiments.isPlanned)
    }

    func testToolsSitsBetweenIntakeAndFactory() {
        let order = Array(Place.allCases)
        XCTAssertEqual(order.firstIndex(of: .intake)! + 1, order.firstIndex(of: .tools)!, "recipes and agents use tools, so tools come first")
        XCTAssertEqual(order.firstIndex(of: .tools)! + 1, order.firstIndex(of: .factory)!)
    }

    func testStoredHistoryReadsAsTrace() throws {
        XCTAssertEqual(Place(rawValue: "history"), .trace)
        XCTAssertEqual(Place(rawValue: "machine"), .machine)
        XCTAssertEqual(Place(rawValue: "intake"), .intake)
        XCTAssertNil(Place(rawValue: "nowhere"))
        let decoded = try JSONDecoder().decode([Place].self, from: Data(#"["history","evals"]"#.utf8))
        XCTAssertEqual(decoded, [.trace, .evals])
        XCTAssertEqual(try JSONDecoder().decode([Place].self, from: JSONEncoder().encode(Place.allCases)), Place.allCases)
    }

    func testPlannedPlacesHaveTheirCopy() {
        XCTAssertEqual(Place.allCases.filter(\.isPlanned), [], "LAB-ONEROOF-STUDIO: Intake, Factory, Agents, Train and Ship are studio places now")
        for c in PlannedPlaceCopy.all {
            XCTAssertFalse(c.oneLine.isEmpty, "\(c.place)")
            XCTAssertTrue((3...5).contains(c.coming.count), "\(c.place): 3 to 5 coming lines")
            XCTAssertFalse(c.today.isEmpty, "\(c.place)")
            XCTAssertFalse(c.tickets.isEmpty, "\(c.place)")
            for t in c.tickets { XCTAssertNotNil(PlannedPlaceCopy.ticketURL(t, workspace: "example")); XCTAssertTrue(t.hasPrefix("LAB-")) }
            for (_, link) in c.today { if case .place(let p) = link { XCTAssertFalse(p.isPlanned, "\(c.place) points at a real place") } }
        }
        XCTAssertEqual(PlannedPlaceCopy.of(.factory)?.tickets, ["LAB-2362", "LAB-2427", "LAB-2430", "LAB-2431", "LAB-2478"], "LAB-2362: Factory runs; the copy says what is next")
        XCTAssertNil(PlannedPlaceCopy.of(.trace), "Trace is real: it opens on History")
        XCTAssertNil(PlannedPlaceCopy.ticketURL("LAB-1", workspace: nil), "no Linear connected: the id shows as text")
        XCTAssertEqual(PlannedPlaceCopy.workspace(fromLinearURLs: ["", "https://example.com/a/b", "https://linear.app/acme/project/x-1"]), "acme")
        XCTAssertNil(PlannedPlaceCopy.workspace(fromLinearURLs: ["https://linear.app/"]))
    }

    func testIntakeIsTheContractWithTheCustomer() throws {
        let c = try XCTUnwrap(PlannedPlaceCopy.of(.intake))
        XCTAssertTrue(c.oneLine.hasPrefix("The contract with the customer"))
        for word in ["use cases", "intent classification", "channels and APIs", "restrictions", "customer controls", "input safety"] {
            XCTAssertTrue(c.oneLine.contains(word), word)
        }
        XCTAssertEqual(c.coming.count, 4)
        XCTAssertTrue(c.coming[0].hasPrefix("Now: try a request"), "LAB-2477: Intake drives a connected system")
        XCTAssertEqual(c.today.map(\.link), [.place(.work), .place(.evals)], "Projects (+ New work item) and Evals today")
        XCTAssertEqual(c.tickets, ["LAB-2477", "LAB-2453"])
    }

    func testIconRowFollowsTheRailOrderAndGroups() {
        XCTAssertEqual(Place.iconRowGroups.flatMap { $0 }, Array(Place.allCases), "every place, rail order, no more menu")
        XCTAssertEqual(Place.iconRowGroups, [PlaceGroup.work.places, PlaceGroup.build.places, PlaceGroup.run.places, PlaceGroup.sandbox.places])
        // 4 padding + 18 × 20 + 14 in-group gaps × 1 + 3 group gaps × 9 (2.2.0: Tools and Experiments)
        XCTAssertEqual(V2Layout.Bar.placesRow, 405, "2.2.0: 18 places (Tools, Experiments)")
        XCTAssertEqual(V2Layout.sessionsColumnMin(), 91 + 405 + 12)
        XCTAssertEqual(V2Layout.toolbarStart(divider: 200, placesRow: true), 91 + 405 + V2Layout.Bar.sectionLead)
        XCTAssertGreaterThanOrEqual(V2Layout.sessionsColumnMin(windowWidth: 1280), V2Layout.Bar.lights + V2Layout.Bar.placesRow,
                                    "a 1280 pt window still holds the whole row over the column")
        XCTAssertGreaterThan(V2Layout.columnMax, V2Layout.sessionsColumnMin() + 100, "the column still drags well past its step-1 minimum")
    }

    // MARK: LAB-2331 spacing (LAB-2452: label rows, Learn in the foot)

    func testTallWindowSpreadsThePlaces() {
        // 2.2.0 (Tools and Experiments, 18 places): a 1200 pt window keeps full buttons and group gaps at 4 pt apart (1100 pt did with 16);
        // from 1300 pt the places spread looser than 2.0.7's 4 pt.
        let f = V2Layout.Rail.fit(available: V2Layout.Rail.available(windowHeight: 1200))
        XCTAssertEqual(f.button, 48); XCTAssertEqual(f.groupGap, V2Layout.Rail.groupGap); XCTAssertFalse(f.scrolls)
        XCTAssertGreaterThanOrEqual(f.gap, 4)
        XCTAssertGreaterThan(V2Layout.Rail.fit(available: V2Layout.Rail.available(windowHeight: 1300)).gap, 4, "looser than 2.0.7's 4 pt")
    }

    func testEveryWindowHeightFitsWithoutClipping() {
        // 2.0.16: 15 places (Emulator joined LEARN); 2.2.0: 17 (Tools): from 850 pt every place shows (800 with 16), at 700 the list scrolls and the
        // foot stays (fit step 4).
        XCTAssertTrue(V2Layout.Rail.fit(available: V2Layout.Rail.available(windowHeight: 700)).scrolls)
        for h in [850.0, 900, 1000, 1100, 1400] {
            let avail = V2Layout.Rail.available(windowHeight: h)
            let f = V2Layout.Rail.fit(available: avail)
            XCTAssertFalse(f.scrolls, "\(h) pt scrolls")
            XCTAssertLessThanOrEqual(f.height(places: Place.railList.count, groups: PlaceGroup.labelled.count), avail, "\(h) pt overflows")
            XCTAssertTrue((V2Layout.Rail.gapMin...V2Layout.Rail.gapMax).contains(f.gap))
            XCTAssertGreaterThanOrEqual(f.button, V2Layout.Rail.buttonMin)
            XCTAssertGreaterThanOrEqual(f.groupGap, V2Layout.Rail.groupGapMin, "groups stay apart")
        }
    }

    func testTheLabelRowsNeverShrink() {
        let r = V2Layout.Rail.self
        let tight = r.fit(available: r.available(windowHeight: 700)), loose = r.fit(available: r.available(windowHeight: 1400))
        // Four labelled headings, each with its tray padding (LAB-2838; the tray replaced D10's line).
        let labels = 4 * (r.label + r.labelGap + r.trayTop + r.trayBottom)
        XCTAssertEqual(tight.height(places: 17, groups: 4) - (17 * tight.button + 13 * tight.gap + 3 * tight.groupGap), labels)
        XCTAssertEqual(loose.height(places: 17, groups: 4) - (17 * loose.button + 13 * loose.gap + 3 * loose.groupGap), labels)
    }

    func testShortWindowTakesRoomBackInOrder() {
        let r = V2Layout.Rail.self
        // 1200 pt (2.2.0, 18 places; 1100 pt with 16): full buttons, full group gaps.
        let at1200 = r.fit(available: r.available(windowHeight: 1200))
        XCTAssertEqual(at1200.button, 48); XCTAssertEqual(at1200.groupGap, V2Layout.Rail.groupGap)
        // 850 pt (2.2.0, 18 places; 800 with 16; LAB-3007: buttons down to 28 pt): places at 4, group gaps at their minimum, buttons shorter (the icon shrinks with them).
        let at850 = r.fit(available: r.available(windowHeight: 850))
        XCTAssertEqual(at850.gap, 4); XCTAssertEqual(at850.groupGap, V2Layout.Rail.groupGapMin); XCTAssertLessThan(at850.button, 40)
        XCTAssertTrue(r.fit(available: r.available(windowHeight: 800)).scrolls, "18 places: an 800 pt window scrolls the list; the foot stays")
        XCTAssertEqual(r.footer(), 38 + 8, "Settings alone in the foot (Learn moved under Ship)")
        XCTAssertEqual(r.available(windowHeight: 700), 700 - 52 - 50 - 8 - 10 - 46)
        XCTAssertEqual(r.iconFrame(button: 48), 24); XCTAssertEqual(r.iconFrame(button: 35), 21); XCTAssertEqual(r.iconFrame(button: 30), 16)
        // Smaller than the window minimum: the list scrolls, the foot stays.
        XCTAssertTrue(r.fit(available: 300).scrolls)
        // The seat bars at step 2 take room from the places, never from the foot.
        XCTAssertLessThan(r.available(windowHeight: 900, seats: 80), r.available(windowHeight: 900))
    }
}
