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
        let r = HostedKeyAdoption.defaultRuntime(appSupport: "/AS", kit: "/kit", isExecutable: { all.contains($0) })
        XCTAssertEqual(r?.nativeExecutables, ["opencode": base + "/bin/opencode"])
        XCTAssertEqual(r?.storageDirectory, base + "/private")
        XCTAssertNil(HostedKeyAdoption.defaultRuntime(appSupport: "/AS", kit: "/kit", isExecutable: { $0.hasSuffix("opencode") }),
                     "no python, no runtime")
    }
}
