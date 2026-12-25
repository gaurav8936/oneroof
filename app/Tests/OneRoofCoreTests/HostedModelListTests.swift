import XCTest
@testable import OneRoofCore

/// LAB-1930 · the verified open-weight coding model list per provider and how a session picks from it.
final class HostedModelListTests: XCTestCase {
    func connection(_ p: HostedProvider = .together) -> HostedConnection {
        var c = HostedConnection(name: "fixture", provider: p, model: p.testedModel, keyFile: "/private/key-reference.txt")
        c.priceChecked = HostedConnection.today(); c.inputPerMillion = 0.15; c.outputPerMillion = 0.5
        c.sessionBudgetUSD = 1; c.sharedBudgetUSD = 10
        return c
    }

    func testEveryProviderOffersVerifiedModelsWithDatedPositivePrices() {
        for p in HostedProvider.allCases {
            XCTAssertFalse(p.verifiedModels.isEmpty, "\(p) has no verified model")
            XCTAssertEqual(p.testedModel, p.verifiedModels.first?.id)
            XCTAssertEqual(Set(p.verifiedModels.map(\.id)).count, p.verifiedModels.count, "duplicate ids for \(p)")
            for m in p.verifiedModels {
                XCTAssertEqual(m.provider, p)
                XCTAssertTrue(m.id.contains("/") && !m.id.contains(" "), m.id)
                XCTAssertTrue(m.inputPerMillion > 0 && m.outputPerMillion > 0, m.id)
                XCTAssertNotNil(DateFormatter.iso.date(from: m.verified), m.verified)
                XCTAssertTrue(m.priceSource.hasPrefix("https://"), m.priceSource)
                XCTAssertFalse(m.displayName.isEmpty)
            }
        }
    }

    func testChoosingAVerifiedModelKeepsKeyCeilingsAndSharedLedgerButTakesItsPrices() throws {
        let c = connection()
        XCTAssertEqual(c.choosing(model: c.model), c, "the connection's own model is the connection itself")
        guard let other = HostedProvider.together.verifiedModels.first(where: { $0.id != c.model }) else { return }
        let chosen = try XCTUnwrap(c.choosing(model: other.id))
        XCTAssertEqual(chosen.model, other.id)
        XCTAssertEqual(chosen.inputPerMillion, other.inputPerMillion)
        XCTAssertEqual(chosen.outputPerMillion, other.outputPerMillion)
        XCTAssertEqual(chosen.priceSource, other.priceSource)
        XCTAssertEqual(chosen.id, c.id, "same connection id = same shared ledger")
        XCTAssertEqual(chosen.keyFile, c.keyFile)
        XCTAssertEqual(chosen.sessionBudgetUSD, 1); XCTAssertEqual(chosen.sharedBudgetUSD, 10)
        XCTAssertEqual(chosen.priceChecked, c.priceChecked)
        XCTAssertTrue(chosen.configurationErrors().isEmpty)
        XCTAssertEqual(c.sessionModels.first, c.model)
        XCTAssertTrue(c.sessionModels.contains(other.id))
    }

    func testUnknownOrOtherProvidersModelsAreRefused() {
        let c = connection()
        XCTAssertNil(c.choosing(model: nil))
        XCTAssertNil(c.choosing(model: ""))
        XCTAssertNil(c.choosing(model: "acme/closed-model"))
        if let fw = HostedProvider.fireworks.verifiedModels.first { XCTAssertNil(c.choosing(model: fw.id)) }
        XCTAssertNil([c].resolved(id: "missing", model: c.model))
        XCTAssertEqual([c].resolved(id: c.id, model: c.model), c)
    }

    func testLaunchPlanUsesTheChosenModelAndItsPrices() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let runtime = HostedRuntimeConfiguration(pythonExecutable: "/usr/bin/python3", kitDirectory: root.path,
            nativeExecutables: ["opencode": "/pinned/opencode"], storageDirectory: root.appendingPathComponent("private").path)
        guard let other = HostedProvider.together.verifiedModels.first(where: { $0.id != connection().model }) else { return }
        let c = try XCTUnwrap(connection().choosing(model: other.id))
        let plan = try HostedPreparation.plan(connection: c, runtime: runtime, agent: .opencode,
            repo: root.appendingPathComponent("repo").path, sharedDocs: root.appendingPathComponent("shared").path)
        XCTAssertEqual(plan.profile["model"] as? String, other.id)
        XCTAssertEqual(plan.profile["input_per_million"] as? Double, other.inputPerMillion)
        XCTAssertTrue((plan.profile["shared_ledger"] as? String ?? "").contains("/connections/" + c.id + "/"))
    }

    /// The help page's table and the app's list are the same rows (docs/help/hosted-agents.md § Verified models).
    func testHelpPageTableMatchesTheVerifiedList() throws {
        let doc = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../docs/help/hosted-agents.md")
        let text = try String(contentsOf: doc.standardizedFileURL, encoding: .utf8)
        var rows = Set<String>()
        for line in text.split(separator: "\n") where line.hasPrefix("| ") && line.contains("`") {
            let cells = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard cells.count >= 6, let p = HostedProvider.allCases.first(where: { $0.displayName == cells[1] }) else { continue }
            rows.insert("\(p.rawValue) \(cells[2].replacingOccurrences(of: "`", with: "")) \(cells[3]) \(cells[4]) \(cells[5])")
        }
        let expected = Set(HostedModel.verified.map {
            "\($0.provider.rawValue) \($0.id) \(Self.usd($0.inputPerMillion)) \(Self.usd($0.outputPerMillion)) \($0.verified)" })
        XCTAssertEqual(rows, expected)
    }

    /// ONR-79 · Fireworks offers the cost/perf lab's open-weight models that passed the coding check on OpenCode and
    /// Goose (2026-12-16), keeps today's gpt-oss-120b, and leaves out what failed or has no open weights.
    func test_ONR79_fireworksCarriesTheCodingCheckedLabModels() {
        let fw = Set(HostedProvider.fireworks.verifiedModels.map { $0.id.replacingOccurrences(of: "accounts/fireworks/models/", with: "") })
        let passed: Set = ["glm-5p3-flash", "glm-5p3", "kimi-k3", "deepseek-v4p1-flash", "minimax-m3", "minimax-m3p1-flash",
                           "inkling-2-small", "nemotron-lightning-3p5-30b-a3b", "hy4-flash", "muse-spark-open"]
        XCTAssertTrue(passed.isSubset(of: fw), "missing: \(passed.subtracting(fw))")
        XCTAssertTrue(fw.contains("gpt-oss-120b"), "today's cards are kept")
        for out in ["inkling-2-mini", "qwen4-max"] { XCTAssertFalse(fw.contains(out), out) }
        XCTAssertFalse(HostedModel.verified.contains { $0.id == "mistralai/devstral-2512" }, "OpenRouter no longer serves it")
        for m in HostedProvider.fireworks.verifiedModels where passed.contains(m.id.replacingOccurrences(of: "accounts/fireworks/models/", with: "")) {
            XCTAssertEqual(m.verified, "2026-12-16", m.id)
        }
        // Each model keeps one name across providers, so its card shows every route.
        let names = Dictionary(grouping: HostedModel.verified, by: \.id).mapValues { $0.map(\.displayName) }
        XCTAssertEqual(names["accounts/fireworks/models/deepseek-v4p1-flash"], ["DeepSeek V4.1 Flash"])
        XCTAssertEqual(Set(HostedModel.verified.filter { $0.displayName == "GLM-5.3-Flash" }.map(\.provider)), Set(HostedProvider.allCases))
    }

    /// ONR-79 review R1 #1 · an adopted connection follows the catalogue (old prices, retired own model); one the owner
    /// made keeps its own numbers.
    func test_ONR79_R1_adoptedConnectionsFollowTheCatalogue() {
        var adopted = HostedConnection(id: HostedKeyAdoption.stableId(.openrouter), name: "OpenRouter · Evals key", provider: .openrouter,
                                       model: "z-ai/glm-5.3-flash", keyFile: "/k/or.txt")
        adopted.inputPerMillion = 0.0163; adopted.outputPerMillion = 0.1479; adopted.sessionBudgetUSD = 2
        let r = HostedKeyAdoption.refreshed(adopted)
        let glm = HostedProvider.openrouter.verifiedModel("z-ai/glm-5.3-flash")!
        XCTAssertEqual(r.inputPerMillion, glm.inputPerMillion); XCTAssertEqual(r.outputPerMillion, glm.outputPerMillion)
        XCTAssertEqual(r.id, adopted.id); XCTAssertEqual(r.keyFile, "/k/or.txt"); XCTAssertEqual(r.sessionBudgetUSD, 2)
        XCTAssertTrue(r.configurationErrors().isEmpty, "\(r.configurationErrors())")
        adopted.model = "mistralai/devstral-2512"
        XCTAssertNotNil(HostedProvider.openrouter.verifiedModel(HostedKeyAdoption.refreshed(adopted).model), "a retired own model moves on")
        var mine = adopted; mine.id = UUID().uuidString; mine.model = "z-ai/glm-5.3-flash"
        XCTAssertEqual(HostedKeyAdoption.refreshed(mine), mine, "the owner's own connection is never rewritten")
        XCTAssertEqual(HostedKeyAdoption.adopt(saved: [mine], evalsKeyFiles: [:]), [mine])
        // R2 #3: an adopted connection the owner saved in Settings keeps the owner's model and prices.
        var edited = adopted; edited.model = "acme/custom-coder"; edited.inputPerMillion = 9; edited.ownerEdited = true
        XCTAssertEqual(HostedKeyAdoption.refreshed(edited), edited)
        let old = try? JSONDecoder().decode(HostedConnection.self, from: JSONEncoder().encode(adopted))
        XCTAssertNil(old?.ownerEdited, "connections saved before decode unchanged")
        // R3: saved before ownerEdited existed — an edit (own price date, custom model, renamed) is kept.
        var legacyDated = adopted; legacyDated.model = "z-ai/glm-5.3-flash"; legacyDated.priceChecked = "2026-12-01"
        XCTAssertEqual(HostedKeyAdoption.refreshed(legacyDated), legacyDated)
        var legacyCustom = adopted; legacyCustom.model = "acme/custom-coder"
        XCTAssertEqual(HostedKeyAdoption.refreshed(legacyCustom), legacyCustom)
        var legacyRenamed = adopted; legacyRenamed.model = "z-ai/glm-5.3-flash"; legacyRenamed.name = "My OpenRouter"
        XCTAssertEqual(HostedKeyAdoption.refreshed(legacyRenamed), legacyRenamed)
    }

    /// ONR-79 review R1 #2 · a model left out is never offered again, and a saved session on one is told why.
    func test_ONR79_R1_notOfferedModelsAreNotOfferedAndSayWhy() throws {
        var c = HostedConnection(name: "mine", provider: .openrouter, model: "mistralai/devstral-2512", keyFile: "/k")
        c.priceChecked = HostedConnection.today()
        XCTAssertFalse(c.sessionModels.contains("mistralai/devstral-2512"))
        XCTAssertNotNil(c.sessionModels.first, "New Session preselects the first model still offered (R2 #2)")
        XCTAssertTrue(HostedModel.unavailableReason("mistralai/devstral-2512").contains("OpenRouter no longer serves it"))
        XCTAssertTrue(HostedModel.unavailableReason("acme/x").contains("verified models"))
        // The help page's "left out" list and this one name the same models.
        let doc = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../docs/help/hosted-agents.md")
        let text = try String(contentsOf: doc.standardizedFileURL, encoding: .utf8)
        let block = text.components(separatedBy: "<!-- NOT-OFFERED-BEGIN -->")[1].components(separatedBy: "<!-- NOT-OFFERED-END -->")[0]
        let ids = Set(block.split(separator: "\n").compactMap { l -> String? in
            let parts = l.split(separator: "`"); return parts.count >= 2 ? String(parts[1]) : nil })
        XCTAssertEqual(ids, Set(HostedModel.notOffered.keys))
    }

    static func usd(_ v: Double) -> String { "$" + String(format: "%g", v) }
}

private extension DateFormatter {
    static let iso: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f }()
}
