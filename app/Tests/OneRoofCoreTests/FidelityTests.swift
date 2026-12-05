import XCTest
@testable import OneRoofCore

/// LAB-2723 · Trials T5e · Fidelity per mocked slot (Q4, provisional, never a gate): Acme's slots from a stored run, and
/// the three classes on hand-made steps: content-keyed and current (high), request-keyed or older than the pin (low), a
/// template fallback or no recording (zero).
final class FidelityTests: XCTestCase {
    var tmp = ""
    override func setUpWithError() throws {
        tmp = NSTemporaryDirectory() + "fidelity-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func testAcmesSlotsFromAStoredRun() throws {
        let p = try SystemProject.load(EmulatorScenarioTests.reference)
        let loaded = ScenarioCodec.load(p)
        var suite = ScenarioRunner(project: p).run(loaded.scenarios)
        Baselines.compare(&suite, project: p)
        let run = try RunStore(project: p, base: tmp).store(suite, project: p, scenarios: loaded.scenarios, trigger: "test")
        let f = Fidelity.build(run: run, project: p, scenarios: loaded.scenarios)

        XCTAssertEqual(f.slots.map(\.agent), ["fast-reader", "intent-refiner", "judge", "matcher", "strong-reader", "warrant-writer"], "the rig's model slots, in its order")
        // By hand from the run's case steps (fault story F-01 left out: its matcher miss is the point of the story):
        // fast-reader answered r04, r05, r06 from content-keyed recordings, and since Trials T3g the r05 thread, AP's
        // approve and Procurement's reject (6); the matcher every docket story (10); the warrant writer the same ten by
        // the docket's content (LAB-2646 fixed), but eval item int-016's docket has no recording, so the fixed template
        // wrote that warrant: 9 of 10 high (its declared gap); the strong reader r06 and Procurement's reject on the same
        // MSA from a recording, and r04 with none (its declared period_end gap).
        XCTAssertEqual(f.slot("fast-reader")?.text, "6/6 high")
        XCTAssertEqual(f.slot("matcher")?.text, "10/10 high")
        XCTAssertEqual(f.slot("warrant-writer")?.text, "9/10 high", "content-keyed by docket since LAB-2646; int-016's template warrant is the one miss")
        let sr = try XCTUnwrap(f.slot("strong-reader"))
        XCTAssertEqual([sr.calls, sr.high, sr.low, sr.zero], [3, 2, 0, 1])
        XCTAssertEqual(sr.level, "mixed")
        XCTAssertEqual(sr.notes, ["no recording for the input"])
        XCTAssertEqual(f.slot("judge")?.text, "no calls"); XCTAssertEqual(f.slot("intent-refiner")?.text, "no calls")
        // What it does not score, it says: three slots' recordings were made by a stand-in, not the pinned model.
        XCTAssertEqual(f.slot("warrant-writer")?.recordedFrom, ["recorded from template, not claude-haiku-4-5"])
        XCTAssertEqual(f.slot("fast-reader")?.recordedFrom, ["recorded from stub, not claude-haiku-4-5"])
        XCTAssertEqual(f.slot("matcher")?.recordedFrom, [])
        // Never a gate: the strong reader is at 1 of 2 and the run still passes every scenario (Trials T6d: but the three
        // fault stories that are filed findings, which fail for their own reasons).
        XCTAssertEqual(run.passed, run.total - AcmeFacts.findings.count)
        XCTAssertEqual(Set(run.scenarios.filter { !$0.passed }.map(\.id)), AcmeFacts.findings)
    }

    func step(mode: String = "mock", decided: String = "recording", rf: JSONValue, output: JSONValue = .object([:])) -> JSONValue {
        .object(["mode": .string(mode), "decided_by": .string(decided), "recorded_from": rf, "output": output])
    }

    func testRequestKeyedCountsLowAndContentKeyedCountsHigh() {
        let rf: JSONValue = .object(["lab": "acme-lab", "model": "claude-haiku-4-5", "version": "20251001", "date": "2026-12-04"])
        let content = Recording(role: "warrant-writer", key: "sha256:abc", inputRef: nil, output: .object(["text": "W"]), recordedFrom: rf)
        var byRequest = Recording(role: "warrant-writer", key: nil, inputRef: nil, output: .object(["text": "W"]), recordedFrom: rf)
        byRequest.inputRefValue = .object(["request": "r01"])
        var tagged = Recording(role: "warrant-writer", key: "sha256:def", inputRef: nil, output: .object(["text": "W"]), recordedFrom: rf)
        tagged.inputRefValue = .object(["request": "r01"])

        XCTAssertTrue(Fidelity.requestKeyed(byRequest))
        XCTAssertTrue(Fidelity.requestKeyed(tagged), "an input_ref that names only the request is request-keyed even with a key")
        XCTAssertFalse(Fidelity.requestKeyed(content))
        XCTAssertEqual(Fidelity.classify(step: step(rf: rf), recordings: [content], pin: "20251001").0, .high)
        XCTAssertEqual(Fidelity.classify(step: step(rf: rf), recordings: [byRequest], pin: "20251001").0, .low)
        XCTAssertEqual(Fidelity.classify(step: step(rf: rf), recordings: [tagged], pin: "20251001").0, .low)
        XCTAssertEqual(Fidelity.classify(step: step(rf: rf), recordings: [], pin: "20251001").0, .low, "nothing on file matches what answered")
        // With the output it can tell which line answered.
        let other = Recording(role: "warrant-writer", key: "sha256:x", inputRef: nil, output: .object(["text": "OTHER"]), recordedFrom: rf)
        XCTAssertEqual(Fidelity.classify(step: step(rf: rf, output: .object(["text": "W"])), recordings: [byRequest, other], pin: nil).0, .low)
    }

    func testTemplateFallbacksAndMissesCountZero() {
        XCTAssertEqual(Fidelity.classify(step: step(mode: "real", decided: "template (no recording)", rf: .null), recordings: [], pin: nil).0, .zero)
        XCTAssertEqual(Fidelity.classify(step: step(mode: "no recording", decided: "no recording", rf: .null), recordings: [], pin: nil).0, .zero)
        let s = SlotFidelity(agent: "x", model: nil, pin: nil, plays: [], calls: 4, high: 1, low: 1, zero: 2, recordedFrom: [], notes: [])
        XCTAssertEqual(s.text, "1/4 low"); XCTAssertEqual(s.share, 0.25)
    }

    func testRecordingsOlderThanThePinCountLow() {
        let rec = { (v: String, d: String) -> JSONValue in .object(["version": .string(v), "date": .string(d)]) }
        XCTAssertTrue(Fidelity.current(rec("int8-23MB", "2026-12-04"), pin: "int8-23MB"), "same version")
        XCTAssertTrue(Fidelity.current(rec("stub", "2026-12-04"), pin: "20251001"), "made after a dated pin")
        XCTAssertFalse(Fidelity.current(rec("stub", "2026-12-04"), pin: "20270101"), "made before the pin")
        XCTAssertFalse(Fidelity.current(rec("int8-12MB", "2026-12-04"), pin: "int8-23MB"), "another version, undated pin")
        XCTAssertFalse(Fidelity.current(.null, pin: "20251001"), "no recorded_from: cannot say it is current")
        let rf = rec("stub", "2026-12-04")
        let r = Recording(role: "m", key: "sha256:a", inputRef: nil, output: .object([:]), recordedFrom: rf)
        let (c, why) = Fidelity.classify(step: step(rf: rf), recordings: [r], pin: "20270101")
        XCTAssertEqual(c, .low)
        XCTAssertTrue(why?.contains("older than the pin 20270101") ?? false, why ?? "")
    }
}
