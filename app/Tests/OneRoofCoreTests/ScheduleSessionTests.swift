import XCTest
@testable import OneRoofCore

/// ONR-111 (owner 2026-12-17): schedule a new session for a clock time; the row says "Scheduled · 11:00 PM".
final class ScheduleSessionTests: XCTestCase {
    func test_ONR111_parse_acceptsHowPeopleWriteTimes() {
        let ok: [(String, Int, Int)] = [("23:00", 23, 0), ("2300", 23, 0), ("11pm", 23, 0), ("11:30 PM", 23, 30), ("9am", 9, 0),
                                        ("12am", 0, 0), ("12pm", 12, 0), ("0:05", 0, 5), (" 7:15 p.m. ", 19, 15), ("930", 9, 30)]
        for (t, h, m) in ok {
            let r = ScheduleTime.parse(t)
            XCTAssertEqual(r?.hour, h, t); XCTAssertEqual(r?.minute, m, t)
        }
    }

    func test_ONR111_parse_refusesWhatIsNotATime() {
        for t in ["", "tonight", "24:00", "13pm", "11:60", "2026-12-17 23:00", "1:2:3", "abc", "0am"] {
            XCTAssertNil(ScheduleTime.parse(t), t)
        }
    }

    func test_ONR111_when_todayOrTomorrow() {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        let noon = c.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 12))!
        XCTAssertEqual(ScheduleTime.when(hour: 23, minute: 0, now: noon, calendar: c), "today")
        XCTAssertEqual(ScheduleTime.when(hour: 9, minute: 0, now: noon, calendar: c), "tomorrow")
    }

    func test_ONR111_rowSaysScheduled_untilItRuns() {
        var r = ScheduleRecord(sessionId: "s", schedule: .tonight(hour: 23, minute: 0))
        XCTAssertEqual(ScheduleClock.rowLabel(r), "Scheduled · 11:00 PM")
        r.lastRun = Date()
        XCTAssertNil(ScheduleClock.rowLabel(r))
        XCTAssertEqual(ScheduleClock.rowLabel(ScheduleRecord(sessionId: "n", schedule: .nightly(hour: 2, minute: 0))), "2:00 AM")
    }

    func test_ONR111_appTakesTheScheduleAction() {
        XCTAssertTrue(PhoneRequests.actions.contains("session.schedule"))
    }
}
