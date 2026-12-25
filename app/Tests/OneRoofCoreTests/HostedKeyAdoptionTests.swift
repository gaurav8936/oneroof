import XCTest
@testable import OneRoofCore

/// ONR-58 · New Session uses the keys saved in Evals; catalogue prices need no daily check.
final class HostedKeyAdoptionTests: XCTestCase {
    let providers = #"{"anthropic":{"key_file":"/k/anthropic.txt"},"fireworks":{"key_file":"/k/fw.txt"},"openrouter":{"key_file":"~/k/or.txt"},"together":{"key_file":"relative.txt"}}"#

    func test_evalsKeyFiles_readsOpenWeightProvidersOnly_absoluteOrHome() {
        let k = HostedKeyAdoption.evalsKeyFiles(Data(providers.utf8))
        XCTAssertEqual(k[.fireworks], "/k/fw.txt")
        XCTAssertEqual(k[.openrouter], "~/k/or.txt")
        XCTAssertNil(k[.together], "a relative path is never a key reference")
        XCTAssertTrue(HostedKeyAdoption.evalsKeyFiles(nil).isEmpty)
        XCTAssertTrue(HostedKeyAdoption.evalsKeyFiles(Data("not json".utf8)).isEmpty)
    }

    /// The owner's 12-15 case: keys in Evals, no saved connection, every route said "No API connection saved".
    func test_adopt_makesEveryEvalsProviderLaunchableToday() {
        let k = HostedKeyAdoption.evalsKeyFiles(Data(providers.utf8))
        let conns = HostedKeyAdoption.adopt(saved: [], evalsKeyFiles: k)
        XCTAssertEqual(Set(conns.map(\.provider)), [.fireworks, .openrouter])
        for route in HostedModel.verified where k[route.provider] != nil {
            XCTAssertTrue(HostedRoutePicker.isLaunchable(route, in: conns),
                          "\(route.provider.displayName) \(route.displayName): \(HostedRoutePicker.blockReason(route, in: conns) ?? "")")
        }
    }

    func test_adopt_keepsSavedConnections_andIsStable() {
        var mine = HostedConnection(name: "mine", provider: .fireworks, model: HostedProvider.fireworks.testedModel, keyFile: "/mine")
        mine.priceChecked = HostedConnection.today()
        let k: [HostedProvider: String] = [.fireworks: "/k/fw.txt", .openrouter: "/k/or.txt"]
        let once = HostedKeyAdoption.adopt(saved: [mine], evalsKeyFiles: k)
        XCTAssertEqual(once.filter { $0.provider == .fireworks }, [mine], "a hand-saved connection is never replaced")
        XCTAssertEqual(HostedKeyAdoption.adopt(saved: once, evalsKeyFiles: k), once, "adopting again changes nothing")
        XCTAssertEqual(once.first { $0.provider == .openrouter }?.id, HostedKeyAdoption.stableId(.openrouter))
    }

    func test_pricesFromCatalogue_needNoDailyCheck_otherPricesDo() {
        let m = HostedProvider.openrouter.verifiedModels[0]
        var c = HostedConnection(name: "c", provider: .openrouter, model: m.id, keyFile: "/k")
        c.inputPerMillion = m.inputPerMillion; c.outputPerMillion = m.outputPerMillion; c.priceChecked = "2026-10-31"
        XCTAssertTrue(c.configurationErrors().isEmpty, c.configurationErrors().joined())
        c.inputPerMillion += 0.01
        XCTAssertEqual(c.configurationErrors(), ["Verify this model's prices today before starting paid work."])
    }

    func test_defaultRuntime_onlyWhenInstalled() {
        let base = "/AS/HostedRuntime"
        let all: Set<String> = [base + "/python/bin/python3", base + "/bin/opencode"]
        let r = HostedKeyAdoption.defaultRuntime(appSupport: "/AS", kit: "/kit", isExecutable: { all.contains($0) },
                                                 hasLauncher: { $0 == "/kit" })
        XCTAssertEqual(r?.nativeExecutables, ["opencode": base + "/bin/opencode"])
        XCTAssertEqual(r?.storageDirectory, base + "/private")
        XCTAssertNil(HostedKeyAdoption.defaultRuntime(appSupport: "/AS", kit: "/kit", isExecutable: { $0.hasSuffix("opencode") },
                                                      hasLauncher: { _ in true }), "no python, no runtime")
    }

    /// ONR-78 · ONR-58 saved the bundled deck as the kit before the deck carried ae/: no session could start. A saved
    /// runtime whose kit has no launcher moves to one that has it; a good kit or a missing better one changes nothing.
    func test_ONR78_runtimeWithoutLauncherMovesToTheDeck() {
        let r = HostedRuntimeConfiguration(pythonExecutable: "/py", kitDirectory: "/old-deck", nativeExecutables: ["goose": "/g"],
                                           storageDirectory: "/s")
        let has: (String) -> Bool = { $0 == "/new-deck" }
        XCTAssertEqual(HostedKeyAdoption.repaired(r, kit: "/new-deck", hasLauncher: has)?.kitDirectory, "/new-deck")
        XCTAssertEqual(HostedKeyAdoption.repaired(r, kit: "/new-deck", hasLauncher: has)?.nativeExecutables, ["goose": "/g"])
        XCTAssertNil(HostedKeyAdoption.repaired(r, kit: "/elsewhere", hasLauncher: has), "nothing better: unchanged")
        XCTAssertNil(HostedKeyAdoption.repaired(r, kit: nil, hasLauncher: has))
        XCTAssertNil(HostedKeyAdoption.repaired(r, kit: "/new-deck", hasLauncher: { _ in true }), "a working kit is kept")
    }

    /// ONR-78 review R1 #2 · no saved runtime, Python and a native agent installed, a catalog-only deck: nothing is
    /// adopted until the deck holds the launcher; then the runtime is adopted and a launch can be prepared.
    func test_ONR78_R1_defaultRuntime_needsTheLauncher() throws {
        let fm = FileManager.default
        let deck = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: deck) }
        try fm.createDirectory(at: deck.appendingPathComponent("content"), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: deck.appendingPathComponent("content/catalog.json"))
        let base = "/AS/HostedRuntime", installed: Set<String> = [base + "/python/bin/python3", base + "/bin/goose"]
        XCTAssertNil(HostedKeyAdoption.defaultRuntime(appSupport: "/AS", kit: deck.path, isExecutable: { installed.contains($0) }),
                     "a deck without ae/hostedsession.py is never adopted")
        try fm.createDirectory(at: deck.appendingPathComponent("ae"), withIntermediateDirectories: true)
        try Data("# launcher".utf8).write(to: deck.appendingPathComponent("ae/hostedsession.py"))
        let r = try XCTUnwrap(HostedKeyAdoption.defaultRuntime(appSupport: "/AS", kit: deck.path, isExecutable: { installed.contains($0) }))
        XCTAssertEqual(r.kitDirectory, deck.path)
        XCTAssertEqual(r.nativeExecutables, ["goose": base + "/bin/goose"])
    }

    func test_ONR78_R1_allKeyFiles_readsEveryProvider() {
        let json = #"{"fireworks":{"key_file":"/k/fw.txt"},"anthropic":{"key_file":"~/k2/a.txt"},"bad":{"key_file":"rel.txt"},"x":3}"#
        XCTAssertEqual(HostedKeyAdoption.allKeyFiles(Data(json.utf8)), ["~/k2/a.txt", "/k/fw.txt"])
        XCTAssertEqual(HostedKeyAdoption.allKeyFiles(nil), [])
    }

    /// Review R1 #1: an adopted connection (priceChecked "") hands the launcher today's date, and a prepared launch
    /// stays current; owner-entered prices still hand over their own date.
    func test_R1_adoptedConnection_planCarriesToday_andStaysCurrent() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = root.appendingPathComponent("repo"), kit = root.appendingPathComponent("kit")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: kit.appendingPathComponent("ae"), withIntermediateDirectories: true)
        try Data().write(to: kit.appendingPathComponent("ae/hostedsession.py"))
        let binary = root.appendingPathComponent("opencode")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        let key = root.appendingPathComponent("key"); try Data("x".utf8).write(to: key)
        let c = HostedKeyAdoption.adopt(saved: [], evalsKeyFiles: [.openrouter: key.path])[0]
        XCTAssertEqual(c.priceChecked, "")
        let runtime = HostedRuntimeConfiguration(pythonExecutable: "/usr/bin/python3", kitDirectory: kit.path,
            nativeExecutables: ["opencode": binary.path], storageDirectory: root.appendingPathComponent("private").path)
        let p = try HostedPreparation.plan(connection: c, runtime: runtime, agent: .opencode, repo: repo.path,
                                           sharedDocs: root.appendingPathComponent("shared").path)
        XCTAssertEqual(p.profile["price_checked"] as? String, HostedConnection.today())
        // ONR-143: asks stay on unless "No waiting" launches it unattended.
        XCTAssertNil(p.profile["unattended"])
        let u = try HostedPreparation.plan(connection: c, runtime: runtime, agent: .opencode, repo: repo.path,
                                           sharedDocs: root.appendingPathComponent("shared").path, unattended: true)
        XCTAssertEqual(u.profile["unattended"] as? Bool, true)
        let ready = try HostedPreparation.apply(p) { _, _, _, _ in
            (0, "{\"ready\":true,\"agent\":\"opencode\",\"provider\":\"openrouter\",\"model\":\"\(c.model)\",\"version\":\"1.19.5\"}")
        }
        XCTAssertTrue(ready.isCurrent(connection: c, runtime: runtime))
        var own = c; own.inputPerMillion += 0.01; own.priceChecked = "2000-01-01"
        XCTAssertEqual(own.effectivePriceChecked(), "2000-01-01")
    }
}

/// ONR-147: a request names an open-weight model by a short name; the connection that runs it, Fireworks first.
final class HostedPickTests: XCTestCase {
    func test_ONR147_pickingByShortName_fireworksFirst() {
        let all = [HostedConnection(name: "or", provider: .openrouter, model: HostedProvider.openrouter.testedModel, keyFile: "/k/or"),
                   HostedConnection(name: "fw", provider: .fireworks, model: HostedProvider.fireworks.testedModel, keyFile: "/k/fw")]
        for q in ["glm", "deepseek", "kimi"] {
            let fw = HostedProvider.fireworks.verifiedModels.contains { $0.id.lowercased().contains(q) }
            let or = HostedProvider.openrouter.verifiedModels.contains { $0.id.lowercased().contains(q) }
            let p = all.picking(model: q)
            if fw { XCTAssertEqual(p?.provider, .fireworks, q) } else if or { XCTAssertEqual(p?.provider, .openrouter, q) } else { XCTAssertNil(p, q) }
            if let p { XCTAssertTrue(p.model.lowercased().contains(q), p.model) }
        }
        XCTAssertNil(all.picking(model: ""))
        XCTAssertNil(all.picking(model: "no-such-model-xyz"))
    }
}
