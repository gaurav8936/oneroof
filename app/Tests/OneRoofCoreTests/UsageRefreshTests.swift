import XCTest
@testable import OneRoofCore

/// ONR-189 · live usage parsing, expired reset-window pruning, passive fallback hygiene, and merge precedence.
final class UsageRefreshTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_648_000)   // 2026-12-19T02:40:00Z

    func test_pruningExpiredWindows_clearsPastResetsOnly() {
        let u = SeatUsage(
            seat: "Claude2",
            fiveHour: 88,
            fiveHourResets: now.addingTimeInterval(-3600),
            sevenDay: 14,
            sevenDayResets: now.addingTimeInterval(86_400),
            updated: now.addingTimeInterval(-7200)
        )
        let pruned = u.pruningExpiredWindows(at: now)
        XCTAssertNil(pruned.fiveHour)
        XCTAssertNil(pruned.fiveHourResets)
        XCTAssertEqual(pruned.sevenDay, 14)
        XCTAssertEqual(pruned.worst, 14)
        XCTAssertEqual(pruned.worstWindow, "week")
    }

    func test_parseCodexRateLimits_readsLiveJSONRPCResponse() {
        let line = """
        {"id":2,"result":{"ordinaryUsageAllowed":true,"rateLimits":{"limitId":"codex","primary":{"usedPercent":1,"windowDurationMins":300,"resetsAt":1797665603},"secondary":{"usedPercent":98,"windowDurationMins":10080,"resetsAt":1797966731}}}}
        """
        let u = Usage.parseCodexRateLimits(line, seat: "Codex", now: now)
        XCTAssertEqual(u?.seat, "Codex")
        XCTAssertEqual(u?.fiveHour, 1)
        XCTAssertEqual(u?.sevenDay, 98)
        XCTAssertEqual(u?.worst, 98)
        XCTAssertEqual(u?.worstWindow, "week")
        XCTAssertNotNil(u?.fiveHourResets)
        XCTAssertNotNil(u?.sevenDayResets)
    }

    func test_parseCodexRateLimits_ignoresErrorAndExpiredWindows() {
        let err = #"{"error":{"code":-32600,"message":"codex account authentication required"},"id":2}"#
        XCTAssertNil(Usage.parseCodexRateLimits(err, now: now))

        let expired = """
        {"id":2,"result":{"rateLimits":{"primary":{"usedPercent":55,"resetsAt":1797640000},"secondary":{"usedPercent":19,"resetsAt":1797966731}}}}
        """
        let u = Usage.parseCodexRateLimits(expired, now: now)
        XCTAssertNil(u?.fiveHour)
        XCTAssertEqual(u?.sevenDay, 19)
    }

    func test_codexPassiveLog_skipsEmptyPremiumEntryAndUsesEventTimestamp() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("onr189-codex-\(UUID().uuidString)")
        let sess = root.appendingPathComponent("sessions/2026/12/18")
        try FileManager.default.createDirectory(at: sess, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let log = """
        {"timestamp":"2026-12-18T21:57:57.523Z","type":"event_msg","payload":{"rate_limits":{"limit_id":"codex","primary":{"used_percent":3.0,"resets_at":1797665603},"secondary":{"used_percent":97.0,"resets_at":1797966731}}}}
        {"timestamp":"2026-12-18T22:00:00.000Z","type":"event_msg","payload":{"rate_limits":{"limit_id":"premium","primary":null,"secondary":null}}}
        """
        try log.write(to: sess.appendingPathComponent("rollout.jsonl"), atomically: true, encoding: .utf8)

        let u = Usage.codex(home: root.path)
        XCTAssertEqual(u?.fiveHour, 3)
        XCTAssertEqual(u?.sevenDay, 97)
        XCTAssertEqual(u?.updated.timeIntervalSince1970 ?? 0, 1_797_631_077.523, accuracy: 1.0)
    }

    func test_parseClaudeOAuthUsage_handlesActiveAndNullWindows() throws {
        let body = Data("""
        {
          "five_hour": null,
          "seven_day": {"utilization": 12.5, "resets_at": "2026-12-26T02:00:00+00:00"}
        }
        """.utf8)
        let u = Usage.parseClaudeOAuthUsage(body, seat: "Claude1", now: now)
        XCTAssertEqual(u?.seat, "Claude1")
        XCTAssertNil(u?.fiveHour)
        XCTAssertEqual(u?.sevenDay, 12.5)
        XCTAssertNotNil(u?.sevenDayResets)

        let both = Data("""
        {
          "five_hour": {"utilization": 18.0, "resets_at": "2026-12-19T06:00:00.250+00:00"},
          "seven_day": {"utilization": 42.0, "resets_at": "2026-12-26T02:00:00+00:00"}
        }
        """.utf8)
        let u2 = Usage.parseClaudeOAuthUsage(both, seat: "Claude2", now: now)
        XCTAssertEqual(u2?.fiveHour, 18.0)
        XCTAssertEqual(u2?.sevenDay, 42.0)
    }

    func test_claudeKeychainService_matchesDefaultAndHashedFolder() {
        XCTAssertEqual(Usage.claudeKeychainService(account: "Claude1", home: "/Users/example"), "Claude Code-credentials")
        let svc2 = Usage.claudeKeychainService(account: "Claude2", home: "/Users/example")
        XCTAssertTrue(svc2.hasPrefix("Claude Code-credentials-"))
        XCTAssertEqual(svc2.count, "Claude Code-credentials-".count + 8)
    }

    func test_persistClaudeStatusFile_preservesModelAndRoundTrips() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("onr189-claude-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let seed = #"{"lane":"Claude1","model":"Opus 5.5","rate_limits":{"five_hour":{"used_percentage":50}},"updated":1000}"#
        try seed.write(to: dir.appendingPathComponent("Claude1.json"), atomically: true, encoding: .utf8)

        let fresh = SeatUsage(seat: "Claude1", fiveHour: 4, fiveHourResets: now.addingTimeInterval(3600),
                              sevenDay: 11, sevenDayResets: now.addingTimeInterval(86_400), updated: now)
        Usage.persistClaudeStatusFile(fresh, dir: dir.path)

        let readBack = Usage.claude(dir: dir.path, accounts: ["Claude1"])
        XCTAssertEqual(readBack.first?.fiveHour, 4)
        XCTAssertEqual(readBack.first?.sevenDay, 11)
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("Claude1.json"))) as? [String: Any])
        XCTAssertEqual(raw["model"] as? String, "Opus 5.5")
    }

    func test_merge_prefersNewerLiveKeepsCachedOnTransientFailureAndPrunesExpired() {
        let passiveCodex = SeatUsage(seat: "Codex", fiveHour: 0, fiveHourResets: now.addingTimeInterval(3600),
                                     sevenDay: 97, sevenDayResets: now.addingTimeInterval(86_400),
                                     updated: now.addingTimeInterval(-600))
        let liveCodex = SeatUsage(seat: "Codex", fiveHour: 1, fiveHourResets: now.addingTimeInterval(3600),
                                  sevenDay: 98, sevenDayResets: now.addingTimeInterval(86_400),
                                  updated: now)
        let cachedAgy = SeatUsage(seat: "Antigravity", fiveHour: 3, fiveHourResets: now.addingTimeInterval(1800),
                                  sevenDay: 25, sevenDayResets: now.addingTimeInterval(86_400),
                                  updated: now.addingTimeInterval(-180))
        let expiredClaude = SeatUsage(seat: "Claude2", fiveHour: 95, fiveHourResets: now.addingTimeInterval(-60),
                                      sevenDay: nil, sevenDayResets: nil,
                                      updated: now.addingTimeInterval(-120))

        let merged = Usage.merge(
            passive: [passiveCodex, expiredClaude],
            live: [liveCodex],
            previousLive: ["Antigravity": cachedAgy],
            now: now
        )
        let bySeat = Dictionary(uniqueKeysWithValues: merged.map { ($0.seat, $0) })
        XCTAssertEqual(bySeat["Codex"]?.sevenDay, 98, "live reading overrides older passive log")
        XCTAssertEqual(bySeat["Antigravity"]?.sevenDay, 25, "previous live reading survives transient probe failure")
        XCTAssertNil(bySeat["Claude2"], "seat with only expired windows is pruned out")
    }

    func test_routerSuggest_doesNotSkipSeatWhoseHighWindowAlreadyReset() {
        let policy = RoutingPolicy.builtIn
        let expiredFull = SeatUsage(seat: "Claude1", fiveHour: 99, fiveHourResets: now.addingTimeInterval(-10),
                                    sevenDay: 10, sevenDayResets: now.addingTimeInterval(86_400),
                                    updated: now.addingTimeInterval(-120))
        let suggestion = Router.suggest(kind: "code", usage: [expiredFull], policy: policy,
                                        claudeSeats: ["Claude1"], now: now)
        XCTAssertEqual(suggestion.agent, .claude)
        XCTAssertEqual(suggestion.account, "Claude1")
    }

    func test_ageLabel_formatsRanges() {
        let s0 = SeatUsage(seat: "Codex", fiveHour: 1, updated: now.addingTimeInterval(-20))
        let s1 = SeatUsage(seat: "Codex", fiveHour: 1, updated: now.addingTimeInterval(-185))
        let s2 = SeatUsage(seat: "Codex", fiveHour: 1, updated: now.addingTimeInterval(-7200))
        let s3 = SeatUsage(seat: "Codex", fiveHour: 1, updated: now.addingTimeInterval(-100_000))
        XCTAssertEqual(s0.ageLabel(now: now), "just now")
        XCTAssertEqual(s1.ageLabel(now: now), "3m ago")
        XCTAssertEqual(s2.ageLabel(now: now), "2h ago")
        XCTAssertEqual(s3.ageLabel(now: now), "1d ago")
    }
}
