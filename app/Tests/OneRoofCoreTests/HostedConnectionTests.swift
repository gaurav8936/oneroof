import XCTest
@testable import OneRoofCore

final class HostedConnectionTests: XCTestCase {
    func connection() -> HostedConnection {
        var c = HostedConnection(name: "Together fixture", provider: .together,
                                 model: "zai-org/GLM-5.3-Flash", keyFile: "/private/key-reference.txt")
        c.priceChecked = HostedConnection.today()
        c.inputPerMillion = 0.15
        c.outputPerMillion = 0.5
        return c
    }

    func testConnectionKeepsProviderModelAndCredentialReferenceSeparate() throws {
        let c = connection()
        XCTAssertTrue(c.configurationErrors().isEmpty)
        let data = try JSONEncoder().encode(c)
        XCTAssertEqual(try JSONDecoder().decode(HostedConnection.self, from: data), c)
        XCTAssertEqual(c.provider.baseURL, "https://api.together.ai/v1")
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("Authorization"))
    }

    func testMissingStaleOrInvalidPricingCannotBeReady() {
        var c = connection()
        c.priceChecked = "2000-01-01"
        // ONR-58: catalogue prices need no daily check; owner-entered prices still do.
        XCTAssertEqual(c.configurationErrors().isEmpty, c.pricesFromVerifiedCatalogue)
        c.inputPerMillion += 0.01
        XCTAssertFalse(c.configurationErrors().isEmpty)
        c.inputPerMillion -= 0.01
        c.priceChecked = HostedConnection.today(); c.inputPerMillion = .infinity
        XCTAssertFalse(c.configurationErrors().isEmpty)
        c.inputPerMillion = 0.15; c.keyFile = "not-a-file-reference"
        XCTAssertFalse(c.configurationErrors().isEmpty)
        c.keyFile = "/private/reference"; c.model = ""
        XCTAssertFalse(c.configurationErrors().isEmpty)
    }

    func testOldAppSettingsDecodeWithoutInventingHostedAccounts() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        XCTAssertTrue(s.hostedConnections.isEmpty)
        XCTAssertNil(s.hostedRuntime)
        var changed = s
        let c = connection(); changed.hostedConnections = [c]
        let restored = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(changed))
        XCTAssertEqual(restored.hostedConnections.first?.id, c.id)
        XCTAssertEqual(restored.hostedConnections.first?.keyFile, c.keyFile)
    }

    func testLaunchPreparationUsesPrivateReferencesAndRetainsSharedBudgetIdentity() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let runtime = HostedRuntimeConfiguration(pythonExecutable: "/usr/bin/python3", kitDirectory: root.path,
            nativeExecutables: ["goose": "/pinned/goose"], storageDirectory: root.appendingPathComponent("private").path)
        let c = connection()
        let one = try HostedPreparation.plan(connection: c, runtime: runtime, agent: .goose,
            repo: root.appendingPathComponent("repo").path, sharedDocs: root.appendingPathComponent("shared").path)
        let two = try HostedPreparation.plan(connection: c, runtime: runtime, agent: .goose,
            repo: root.appendingPathComponent("repo").path, sharedDocs: root.appendingPathComponent("shared").path)
        XCTAssertNotEqual(one.profilePath, two.profilePath)
        XCTAssertEqual(one.profile["shared_ledger"] as? String, two.profile["shared_ledger"] as? String)
        XCTAssertEqual(one.profile["key_file"] as? String, c.keyFile)
        XCTAssertEqual(one.profile["model"] as? String, c.model)
        XCTAssertEqual(one.profile["provider"] as? String, "together")
        XCTAssertTrue(one.arguments.contains("ae.hostedsession"))
        XCTAssertFalse(one.arguments.contains(c.keyFile))
        XCTAssertNil(one.environment["TOGETHER_API_KEY"])
        XCTAssertEqual(one.environment["PYTHONPATH"], root.path)
    }

    func testONR200GLM53ProfileCarriesItsVerifiedContextWindow() throws {
        // ONR-200: OpenCode was told 32768 for every model, so GLM-5.3 (1,040K on Fireworks) compacted at ~19K tokens.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let runtime = HostedRuntimeConfiguration(pythonExecutable: "/usr/bin/python3", kitDirectory: root.path,
            nativeExecutables: ["opencode": "/pinned/opencode"], storageDirectory: root.appendingPathComponent("private").path)
        var glm = HostedConnection(name: "fw", provider: .fireworks, model: "accounts/fireworks/models/glm-5p3", keyFile: "/k/fw")
        glm.inputPerMillion = 1.4; glm.outputPerMillion = 4.4; glm.priceChecked = HostedConnection.today()
        XCTAssertEqual(glm.contextTokens, 1_040_000)
        let p = try HostedPreparation.plan(connection: glm, runtime: runtime, agent: .opencode,
            repo: root.appendingPathComponent("repo").path, sharedDocs: root.appendingPathComponent("shared").path)
        XCTAssertEqual(p.profile["context_tokens"] as? Int, 1_040_000)
        // A model with no verified window keeps the kit's default and the saved byte limit.
        var kimi = HostedConnection(name: "fw", provider: .fireworks, model: "accounts/fireworks/models/kimi-k3", keyFile: "/k/fw")
        kimi.inputPerMillion = 3; kimi.outputPerMillion = 15; kimi.priceChecked = HostedConnection.today()
        XCTAssertNil(kimi.contextTokens)
        let q = try HostedPreparation.plan(connection: kimi, runtime: runtime, agent: .opencode,
            repo: root.appendingPathComponent("repo").path, sharedDocs: root.appendingPathComponent("shared").path)
        XCTAssertNil(q.profile["context_tokens"])
    }

    func testONR200ProfilesHaveNoDollarCeiling() throws {
        // Owner 2026-12-18: "remove the ceiling entirely". The profile is explicitly uncapped, carries no budgets, and
        // counts into a fresh spend ledger; a connection's old ceiling values (or $0) no longer block it.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let runtime = HostedRuntimeConfiguration(pythonExecutable: "/usr/bin/python3", kitDirectory: root.path,
            nativeExecutables: ["opencode": "/pinned/opencode"], storageDirectory: root.appendingPathComponent("private").path)
        var c = HostedConnection(name: "fw", provider: .fireworks, model: "accounts/fireworks/models/glm-5p3", keyFile: "/k/fw")
        c.inputPerMillion = 1.4; c.outputPerMillion = 4.4; c.priceChecked = HostedConnection.today()
        c.sessionBudgetUSD = 0; c.sharedBudgetUSD = 0
        XCTAssertTrue(c.configurationErrors().filter { $0.contains("ceiling") }.isEmpty)
        let p = try HostedPreparation.plan(connection: c, runtime: runtime, agent: .opencode,
            repo: root.appendingPathComponent("repo").path, sharedDocs: root.appendingPathComponent("shared").path)
        XCTAssertEqual(p.profile["uncapped"] as? Bool, true)
        XCTAssertNil(p.profile["budget_usd"]); XCTAssertNil(p.profile["shared_budget_usd"])
        // …and no limits of One Roof's own at all (owner: the Fireworks key's limits are the only ones).
        for k in ["max_requests", "max_request_bytes", "max_turns"] { XCTAssertNil(p.profile[k], k) }
        c.maxRequests = 0; c.maxTurns = 0; c.maxRequestBytes = 0
        XCTAssertTrue(c.configurationErrors().isEmpty, "\(c.configurationErrors())")
        XCTAssertTrue((p.profile["shared_ledger"] as? String ?? "").hasSuffix("/spend-ledger.json"))
    }

    func testONR200UsageLineCallsOnlyProviderReportedCostSpent() {
        // Codex (review loop 3): a failed request's estimate was shown as "spent (provider-reported)".
        let mixed = HostedSessionUsage(requests: 3, reservedUSD: 0.0456, ceilingUSD: nil, reportedTokens: 15_511, settledUSD: 0.0200)
        XCTAssertTrue(mixed.line.contains("$0.0200 spent (provider-reported)"), mixed.line)
        XCTAssertTrue(mixed.line.contains("$0.0256 held (estimates"), mixed.line)
        let clean = HostedSessionUsage(requests: 2, reservedUSD: 0.0400, ceilingUSD: nil, reportedTokens: nil, settledUSD: 0.0400)
        XCTAssertEqual(clean.line, "2 requests · $0.0400 spent (provider-reported) · no ceiling")
        let old = HostedSessionUsage(requests: 1, reservedUSD: 0.0256, ceilingUSD: nil, reportedTokens: nil)
        XCTAssertFalse(old.line.contains("spent"), "an older ledger without settled_usd never claims spend: \(old.line)")
        // Antigravity (loop 3 R2): answer 1 cost $0.1620 (above its $0.0604 bound), request 2 failed with a $0.1416 estimate.
        // Derived it showed $0.0400 held (or nothing); the kit's held_usd gives the exact $0.1416.
        let over = HostedSessionUsage(requests: 2, reservedUSD: 0.2020, ceilingUSD: nil, reportedTokens: nil,
                                      settledUSD: 0.1620, heldUSD: 0.1416)
        XCTAssertTrue(over.line.contains("$0.1620 spent (provider-reported)") && over.line.contains("$0.1416 held"), over.line)
        let hidden = HostedSessionUsage(requests: 2, reservedUSD: 0.2020, ceilingUSD: nil, reportedTokens: nil,
                                        settledUSD: 0.2500, heldUSD: 0.1416)
        XCTAssertTrue(hidden.line.contains("$0.1416 held"), "never hidden when the answer cost more: \(hidden.line)")
        let capped = HostedSessionUsage(requests: 1, reservedUSD: 0.1, ceilingUSD: 1, reportedTokens: nil, settledUSD: 0.02)
        XCTAssertTrue(capped.line.contains("session ceiling"))
    }

    func testApplyingSetupUsesOnlyReferencesAndChecksTheHelperResponse() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = root.appendingPathComponent("repo"), kit = root.appendingPathComponent("kit")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: kit.appendingPathComponent("ae"), withIntermediateDirectories: true)
        try Data().write(to: kit.appendingPathComponent("ae/hostedsession.py"))
        let binary = root.appendingPathComponent("goose")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        let key = root.appendingPathComponent("credential")
        try Data("fake-upstream-value-never-serialized".utf8).write(to: key)
        var c = connection(); c.keyFile = key.path
        let runtime = HostedRuntimeConfiguration(pythonExecutable: "/usr/bin/python3", kitDirectory: kit.path,
            nativeExecutables: ["goose": binary.path], storageDirectory: root.appendingPathComponent("private").path)
        let p = try HostedPreparation.plan(connection: c, runtime: runtime, agent: .goose, repo: repo.path,
            sharedDocs: root.appendingPathComponent("shared").path)
        var calls = 0
        let ready = try HostedPreparation.apply(p) { exe, args, cwd, env in
            calls += 1
            XCTAssertEqual(exe, "/usr/bin/python3")
            XCTAssertTrue(args.contains("--prepare"))
            XCTAssertFalse(args.contains(key.path))
            XCTAssertNil(env["OPENAI_API_KEY"])
            return (0, "{\"ready\":true,\"agent\":\"goose\",\"provider\":\"together\",\"model\":\"zai-org/GLM-5.3-Flash\",\"version\":\"1.57.0\"}")
        }
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(ready.connectionID, c.id)
        XCTAssertTrue(ready.isCurrent(connection: c, runtime: runtime))
        var repriced = c; repriced.inputPerMillion = 0.2
        XCTAssertFalse(ready.isCurrent(connection: repriced, runtime: runtime))
        var changedRuntime = runtime; changedRuntime.timeoutSeconds = 20
        XCTAssertFalse(ready.isCurrent(connection: c, runtime: changedRuntime))
        let text = try String(contentsOfFile: p.profilePath)
        XCTAssertFalse(text.contains("fake-upstream-value-never-serialized"))
        XCTAssertTrue(text.contains(key.path))
        XCTAssertFalse(try JSONEncoder().encode(ready).isEmpty)
        XCTAssertThrowsError(try HostedPreparation.apply(p) { _, _, _, _ in (0, "not a readiness response") })
        let refreshed = try HostedPreparation.refreshPrices(connection: c, runtime: runtime, repo: repo.path) { _, args, _, env in
            XCTAssertTrue(args.contains("--refresh-prices")); XCTAssertNil(env["OPENAI_API_KEY"])
            return (0, "{\"provider\":\"together\",\"model\":\"zai-org/GLM-5.3-Flash\",\"price_checked\":\"\(HostedConnection.today())\",\"unit\":\"USD per million tokens\",\"input_per_million\":0.2,\"output_per_million\":0.6}")
        }
        XCTAssertEqual(refreshed.inputPerMillion, 0.2)
        XCTAssertEqual(c.inputPerMillion, 0.15, "Refreshing a draft must not mutate the saved connection")
        XCTAssertThrowsError(try HostedPreparation.refreshPrices(connection: c, runtime: runtime, repo: repo.path) { _, _, _, _ in
            (0, "{\"provider\":\"together\",\"model\":\"wrong/model\"}")
        })
    }
}
