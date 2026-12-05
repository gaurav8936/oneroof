import XCTest
@testable import OneRoofCore

/// LAB-2636 · V2 F9 batch 2 · The model catalogue workbench: models in kind lanes, data-class zones, serving, cost tiers,
/// the gateway's fallback ladder and its circuit breaker. A hosted model can't enter a restricted zone (C2). The breaker
/// is replayed, never run against a model.
final class ModelCatalogueTests: XCTestCase {
    static var reference: String { ReferenceManifestTests.reference }
    var tmp = ""

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("f9b2m-\(UUID().uuidString.prefix(8))").path
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func acmeCopy() throws -> String {
        let p = tmp + "/acme-\(UUID().uuidString.prefix(6))"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        try? FileManager.default.removeItem(atPath: p + "/emulator-state")
        return p
    }

    func testAcmesCatalogueIsDrawnInKindLanesWithZonesAndRoundTrips() throws {
        let d = ModelCatalogueDesign.load(project: Self.reference)
        XCTAssertTrue(d.readOnly)
        XCTAssertEqual(d.models.map(\.id), ["claude-haiku-4-5", "claude-sonnet-4-5", "moonshot/kimi-k3", "qwen3-1.7b-class", "ed-minilm-l6-3way", "rules"])
        XCTAssertEqual(d.models(in: "closed").map(\.id), ["claude-haiku-4-5", "claude-sonnet-4-5"])
        XCTAssertEqual(d.models(in: "code").map(\.id), ["rules"])
        XCTAssertEqual(d.problems, [], "no hosted model in Acme's restricted zone")
        XCTAssertEqual(d.text, try String(contentsOfFile: Self.reference + "/models.yaml", encoding: .utf8), "models.yaml round-trips byte for byte")
        let g = d.graph()
        XCTAssertEqual(g.frames.filter { $0.kind == .zone }.map(\.id), ["zone:public", "zone:confidential", "zone:restricted"])
        XCTAssertEqual(g.frames.filter { $0.id.hasPrefix("lane:") && $0.id != "lane:gateway" }.count, 4)
        XCTAssertNotNil(g.wire("sees:rules>restricted"))
        XCTAssertNil(g.wire("sees:claude-sonnet-4-5>restricted"))
        XCTAssertEqual(g.block("model:claude-sonnet-4-5")?.sub, "gateway · @20250929 · cost medium")
        XCTAssertNotNil(d.inUse["claude-sonnet-4-5"], "a recipe or agent names it")
    }

    func testAHostedModelCantEnterTheRestrictedZone() throws {
        let p = try acmeCopy()
        var d = ModelCatalogueDesign.load(project: p, readOnly: false)
        XCTAssertThrowsError(try d.allow("claude-sonnet-4-5", "restricted")) { e in
            XCTAssertEqual(e.localizedDescription, "C2 refuses: claude-sonnet-4-5 is hosted (closed, served by gateway); restricted data never leaves the boundary, so it can't enter the restricted zone")
        }
        // An open-weight model on the team's own server may.
        try d.allow("qwen3-1.7b-class", "restricted")
        XCTAssertTrue(d.model("qwen3-1.7b-class")!.sees("restricted"))
        // Serving it through a hosted API afterwards is refused for the same reason.
        XCTAssertThrowsError(try d.setServing("qwen3-1.7b-class", "gateway")) { XCTAssertTrue($0.localizedDescription.hasPrefix("C2 refuses: qwen3-1.7b-class is hosted")) }
        try d.setCostTier("qwen3-1.7b-class", "low")
        XCTAssertThrowsError(try d.setCostTier("qwen3-1.7b-class", "premium"))
        XCTAssertEqual(try d.save(project: p), ["models.yaml"])
        XCTAssertTrue(SystemProjectChecks.checkManifest(p).ok)
        // CheckModelRegistry (C2, C11) reads the same file.
        let reg = CheckModelRegistry(json: SystemProjectChecks.read(p, "models.yaml"))
        XCTAssertEqual(reg.entry("qwen3-1.7b-class")?.dataClasses, ["public", "restricted"])
        // A file edited by hand to let a hosted model in is a problem, and the catalogue refuses to save it.
        var raw = try XCTUnwrap(SystemProjectChecks.read(p, "models.yaml"))
        var ms = raw["models"]!.array
        ms[0] = ms[0].setting(["data_classes": .array([.string("confidential"), .string("public"), .string("restricted")])])
        raw = raw.setting(["models": .array(ms)])
        try BuildPlaceFiles.write(raw, project: p, rel: "models.yaml")
        let bad = ModelCatalogueDesign.load(project: p, readOnly: false)
        XCTAssertEqual(bad.problems.first?.hasPrefix("C2 refuses: claude-haiku-4-5 is hosted"), true)
        XCTAssertThrowsError(try bad.save(project: p))
        // The reference refuses everything.
        var ref = ModelCatalogueDesign.load(project: Self.reference)
        XCTAssertThrowsError(try ref.allow("rules", "public")) { XCTAssertTrue($0.localizedDescription.contains("read-only")) }
    }

    func testTheFallbackLadderNeverWidensWhereDataGoesAndTheBreakerOpens() throws {
        let p = try acmeCopy()
        var d = ModelCatalogueDesign.load(project: p, readOnly: false)
        try d.addRung("claude-haiku-4-5", to: "claude-sonnet-4-5")
        XCTAssertEqual(d.breaker, CircuitBreaker(), "the first ladder brings the default breaker: 3 failures in 60 s, retry after 120 s")
        // Kimi sees public only: it can't catch calls that carry confidential data.
        XCTAssertThrowsError(try d.addRung("moonshot/kimi-k3", to: "claude-sonnet-4-5")) {
            XCTAssertEqual($0.localizedDescription, "moonshot/kimi-k3 can't catch claude-haiku-4-5's calls: claude-haiku-4-5 sees confidential data, which moonshot/kimi-k3 may not see; a fallback never widens where data goes (C2)")
        }
        try d.addRung("ed-minilm-l6-3way", to: "claude-sonnet-4-5")
        XCTAssertEqual(d.ladder(for: "claude-sonnet-4-5")?.all, ["claude-sonnet-4-5", "claude-haiku-4-5", "ed-minilm-l6-3way"])
        XCTAssertThrowsError(try d.disallow("claude-haiku-4-5", "confidential")) { XCTAssertTrue($0.localizedDescription.contains("can't catch")) }
        XCTAssertThrowsError(try d.removeModel("claude-haiku-4-5")) { XCTAssertTrue($0.localizedDescription.contains("plays a part")) }
        XCTAssertThrowsError(try d.setBreaker(CircuitBreaker(opensAfter: 0)))
        try d.save(project: p)
        let back = ModelCatalogueDesign.load(project: p)
        XCTAssertEqual(back.ladders, d.ladders)
        XCTAssertEqual(back.breaker, d.breaker)
        XCTAssertEqual(CheckModelRegistry(json: SystemProjectChecks.read(p, "models.yaml")).models.count, 6, "H3's registry reads the file as before")
        XCTAssertEqual(CrossPlaceChecks.run(project: p).problems.filter { $0.check == "X9" }.map(\.message), [], "models.yaml with a gateway matches its schema")
        let g = back.graph()
        XCTAssertEqual(g.wire("ladder:claude-sonnet-4-5")?.from.block, ModelCatalogueDesign.breakerBlock)
        XCTAssertEqual(g.wire("falls:claude-sonnet-4-5:0")?.properties["chip"]?.string, "falls back · 2nd")
        XCTAssertEqual(g.wire("falls:claude-sonnet-4-5:1")?.to.block, "model:ed-minilm-l6-3way")

        // The breaker, replayed: Sonnet rate-limits three times in a minute, opens, and Haiku takes the calls until the
        // retry; then one call tries Sonnet again.
        var gw = GatewayBreaker(ladder: back.ladder(for: "claude-sonnet-4-5")!, breaker: back.breaker!)
        let limited = ["claude-sonnet-4-5": "rate_limit"]
        let served = gw.run([.init(at: 0, outcome: limited), .init(at: 10, outcome: limited), .init(at: 20, outcome: limited),
                             .init(at: 30), .init(at: 100), .init(at: 141)])
        XCTAssertEqual(served.map(\.model), ["claude-haiku-4-5", "claude-haiku-4-5", "claude-haiku-4-5", "claude-haiku-4-5", "claude-haiku-4-5", "claude-sonnet-4-5"])
        XCTAssertEqual(served[2].failed, ["claude-sonnet-4-5"])
        XCTAssertEqual(served[3].skipped, ["claude-sonnet-4-5"], "open: skipped without a call")
        XCTAssertEqual(served[4].skipped, ["claude-sonnet-4-5"])
        XCTAssertEqual(served[5].skipped, [], "after 120 s the breaker lets one call through")
        // Everything down: the last rung, then nobody (the case goes to a person).
        var all = GatewayBreaker(ladder: back.ladder(for: "claude-sonnet-4-5")!, breaker: back.breaker!)
        let none = all.call(.init(at: 0, outcome: ["claude-sonnet-4-5": "timeout", "claude-haiku-4-5": "server_error", "ed-minilm-l6-3way": "timeout"]))
        XCTAssertNil(none.model)
        XCTAssertEqual(none.failed.count, 3)
    }
}
