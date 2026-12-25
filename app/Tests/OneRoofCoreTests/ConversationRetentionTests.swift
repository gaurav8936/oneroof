import XCTest
@testable import OneRoofCore

/// LAB-1533: one setting for how long Claude keeps conversations, applied to every account's settings file.
final class ConversationRetentionTests: XCTestCase {
    var home = ""
    override func setUpWithError() throws {
        home = NSTemporaryDirectory() + "lab1533-\(UUID().uuidString)"
        let fm = FileManager.default
        for d in [".claude", ".claude-2", ".claude-max-1"] { try fm.createDirectory(atPath: "\(home)/\(d)", withIntermediateDirectories: true) }
        try #"{"hooks":{"Stop":[{"command":"x"}]},"model":"opus"}"#.write(toFile: "\(home)/.claude/settings.json", atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(atPath: "\(home)/.claude-2/settings.json", withDestinationPath: "\(home)/.claude/settings.json")
        try fm.createSymbolicLink(atPath: "\(home)/.claude-max-1/settings.json", withDestinationPath: "\(home)/.claude/settings.json")
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: home) }

    func test_LAB1533_appliesThroughLinksKeepingOtherKeys() throws {
        XCTAssertNil(ConversationRetention.current(home: home))                       // not set: Claude's default
        let written = try ConversationRetention.apply(ConversationRetention.forever, home: home)
        XCTAssertEqual(written.count, 1)                                               // three accounts, one real file
        XCTAssertEqual(ConversationRetention.current(home: home), 36_500)
        let o = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "\(home)/.claude/settings.json"))) as? [String: Any])
        XCTAssertEqual(o["model"] as? String, "opus")
        XCTAssertNotNil(o["hooks"])
        for d in [".claude-2", ".claude-max-1"] {
            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: "\(home)/\(d)/settings.json"), "\(home)/.claude/settings.json")
        }
        try ConversationRetention.apply(nil, home: home)                                // back to Claude's default
        XCTAssertNil(ConversationRetention.current(home: home))
    }

    func test_LAB1533_loweringIsFlagged() {
        XCTAssertTrue(ConversationRetention.deletes(from: 365, to: nil))     // 1 year → 30 days
        XCTAssertTrue(ConversationRetention.deletes(from: ConversationRetention.forever, to: 90))
        XCTAssertFalse(ConversationRetention.deletes(from: nil, to: 365))
        XCTAssertFalse(ConversationRetention.deletes(from: 365, to: 365))
        XCTAssertEqual(ConversationRetention.label(nil), "Claude's default: 30 days")
        XCTAssertEqual(ConversationRetention.label(ConversationRetention.forever), "Keep forever")
    }

    // MARK: ONR-101 · keep forever at launch

    private func defaults() -> UserDefaults {
        let name = "onr101-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    private func real(_ path: String) -> String { (path as NSString).resolvingSymlinksInPath }

    private func json(_ path: String) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as? [String: Any])
    }

    func test_ONR101_defaultChoiceIsKeepForever() {
        XCTAssertEqual(ConversationRetention.choices.first?.days, ConversationRetention.forever)
        XCTAssertEqual(ConversationRetention.choices.first?.label, "Keep forever")
        XCTAssertEqual(ConversationRetention.forever, 36_500)
    }

    func test_ONR101_mergeWrites36500AndKeepsOtherKeys() throws {
        let d = defaults()
        let written = ConversationRetention.keepForever(home: home, defaults: d)
        XCTAssertEqual(written, [real("\(home)/.claude/settings.json")])              // three accounts, one real file
        let o = try json("\(home)/.claude/settings.json")
        XCTAssertEqual(o["cleanupPeriodDays"] as? Int, 36_500)
        XCTAssertEqual(o["model"] as? String, "opus")
        XCTAssertEqual(((o["hooks"] as? [String: Any])?["Stop"] as? [Any])?.count, 1)
        for a in [".claude-2", ".claude-max-1"] {                                     // links stay links
            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: "\(home)/\(a)/settings.json"), "\(home)/.claude/settings.json")
        }
        XCTAssertEqual(ConversationRetention.keepForever(home: home, defaults: d), [], "already forever: nothing rewritten")
    }

    func test_ONR101_raisesShortLimitButNeverLowersALargerOne() throws {
        let f = "\(home)/.claude/settings.json"
        try #"{"cleanupPeriodDays":30,"theme":"dark"}"#.write(toFile: f, atomically: true, encoding: .utf8)
        XCTAssertTrue(try ConversationRetention.ensure(settingsFile: f))
        XCTAssertEqual(try json(f)["cleanupPeriodDays"] as? Int, 36_500)
        XCTAssertEqual(try json(f)["theme"] as? String, "dark")
        try #"{"cleanupPeriodDays":99999}"#.write(toFile: f, atomically: true, encoding: .utf8)
        XCTAssertFalse(try ConversationRetention.ensure(settingsFile: f))
        XCTAssertEqual(try json(f)["cleanupPeriodDays"] as? Int, 99_999)
    }

    func test_ONR101_neverClobbersAFileThatIsNotJSON() throws {
        let f = "\(home)/.claude/settings.json"
        try "{ not json".write(toFile: f, atomically: true, encoding: .utf8)
        XCTAssertFalse(try ConversationRetention.ensure(settingsFile: f))
        XCTAssertEqual(try String(contentsOfFile: f, encoding: .utf8), "{ not json")
    }

    func test_ONR101_launchAccountOutsideHomeAndMissingFile() throws {
        let other = home + "/elsewhere/claude-acct"
        let written = ConversationRetention.keepForever(home: home, configDirs: [other], defaults: defaults())
        XCTAssertTrue(written.contains(real("\(other)/settings.json")))
        XCTAssertEqual(try json("\(other)/settings.json")["cleanupPeriodDays"] as? Int, 36_500)
        XCTAssertEqual(ConversationRetention.settingsFile(configDir: nil, home: home), real("\(home)/.claude/settings.json"))
        XCTAssertEqual(ConversationRetention.settingsFile(configDir: "", home: home), real("\(home)/.claude/settings.json"))
    }

    func test_ONR101_aLimitChosenInSettingsIsRespected() throws {
        let d = defaults()
        XCTAssertTrue(ConversationRetention.chosen(d) == nil)
        ConversationRetention.remember(90, d)
        XCTAssertEqual(ConversationRetention.chosen(d), .some(90))
        XCTAssertEqual(ConversationRetention.keepForever(home: home, defaults: d), [], "an opt-in limit is left alone")
        ConversationRetention.remember(nil, d)
        XCTAssertEqual(ConversationRetention.chosen(d), .some(nil))                     // Claude's default, chosen
        ConversationRetention.remember(ConversationRetention.forever, d)
        XCTAssertTrue(ConversationRetention.chosen(d) == nil, "forever clears the opt-in")
        XCTAssertEqual(ConversationRetention.keepForever(home: home, defaults: d).count, 1)
    }
}
