import XCTest
@testable import OneRoofCore

/// ONR-82 · a missing key or sign-in is recognised, said in words, and can be provided in place.
final class MissingAccessTests: XCTestCase {
    private let home = "/Users/x"

    private func state(_ a: AgentKind, _ n: Int, files: [String: String] = [:], dirs: [String: [String]] = [:]) -> SignInState {
        SignInCheck.state(a, n, home: home,
                          fileExists: { files[$0] != nil || dirs[$0] != nil },
                          read: { files[$0].map { Data($0.utf8) } },
                          list: { dirs[$0] })
    }

    func test_ONR82_signIn_eachAgentsOwnFile() {
        XCTAssertEqual(state(.claude, 1, files: ["/Users/x/.claude.json": #"{"oauthAccount":{"emailAddress":"a@b"}}"#]), .signedIn)
        XCTAssertEqual(state(.claude, 1, files: ["/Users/x/.claude.json": #"{"numStartups":3}"#]), .signedOut, "no account in the file")
        XCTAssertEqual(state(.claude, 2, files: ["/Users/x/.claude-2/.claude.json": #"{"oauthAccount":{"x":1}}"#]), .signedIn)
        XCTAssertEqual(state(.claude, 2), .signedOut, "second seat never signed in")
        XCTAssertEqual(state(.claude, 1, files: ["/Users/x/.claude.json": "not json"]), .unknown, "unreadable: claim nothing")
        // Review R1 #7: a file is not a sign-in; what it holds is.
        XCTAssertEqual(state(.codex, 1, files: ["/Users/x/.codex/auth.json": #"{"tokens":{"id_token":"t"},"OPENAI_API_KEY":null}"#]), .signedIn)
        XCTAssertEqual(state(.codex, 1, files: ["/Users/x/.codex/auth.json": #"{"OPENAI_API_KEY":"sk-x"}"#]), .signedIn)
        XCTAssertEqual(state(.codex, 1, files: ["/Users/x/.codex/auth.json": "{}"]), .signedOut, "an empty auth file")
        XCTAssertEqual(state(.codex, 2), .signedOut)
        XCTAssertEqual(state(.gemini, 1, files: ["/Users/x/.gemini/google_accounts.json": #"{"active":"a@b","old":[]}"#]), .signedIn)
        XCTAssertEqual(state(.gemini, 1, files: ["/Users/x/.gemini/google_accounts.json": #"{"active":null,"old":["a@b"]}"#]), .unknown,
                       "Gemini may use an API key: never claimed signed out")
        XCTAssertEqual(state(.gemini, 2), .unknown)
        let kimiDir = ["/Users/x/.kimi-code": [String](), "/Users/x/.kimi-code/credentials": ["kimi-code.json", "kimi-code-env-1.json"]]
        XCTAssertEqual(state(.kimi, 1, files: ["/Users/x/.kimi-code/credentials/kimi-code.json": #"{"access_token":"","refresh_token":""}"#,
                                               "/Users/x/.kimi-code/credentials/kimi-code-env-1.json": #"{"access_token":"a","refresh_token":"r"}"#],
                             dirs: kimiDir), .signedIn, "one environment's file holds the token")
        XCTAssertEqual(state(.kimi, 1, files: ["/Users/x/.kimi-code/credentials/kimi-code.json": #"{"access_token":""}"#],
                             dirs: ["/Users/x/.kimi-code": [], "/Users/x/.kimi-code/credentials": ["kimi-code.json"]]), .signedOut)
        XCTAssertEqual(state(.kimi, 2), .signedOut)
        for a in [AgentKind.agy, .opencode, .goose, .shell] { XCTAssertEqual(state(a, 1), .unknown, "\(a): nothing to read") }
    }

    func test_ONR82_signInCommand_isTheAccountsOwn() {
        XCTAssertEqual(AgentAccounts.signInCommand(AgentAccount(agent: .codex, number: 2), home: home), "CODEX_HOME=~/.codex-2 codex login")
        XCTAssertEqual(AgentAccounts.signInCommand(AgentAccount(agent: .codex, number: 1), home: home), "codex login")
    }

    private func route() -> HostedModel { HostedProvider.fireworks.verifiedModels[0] }

    private func conn(key: String) -> HostedConnection {
        let m = route()
        var c = HostedConnection(name: "fw", provider: .fireworks, model: m.id, keyFile: key)
        c.inputPerMillion = m.inputPerMillion; c.outputPerMillion = m.outputPerMillion
        return c
    }

    func test_ONR82_hostedAccess_tellsAMissingKeyApart() {
        let r = route()
        XCTAssertEqual(HostedRoutePicker.access(r, in: [], keyReadable: { _ in true }), .noConnection(.fireworks))
        XCTAssertEqual(HostedRoutePicker.access(r, in: [conn(key: "/k/fw.txt")], keyReadable: { _ in false }),
                       .keyMissing(.fireworks, keyFile: "/k/fw.txt"))
        XCTAssertEqual(HostedRoutePicker.access(r, in: [conn(key: "/k/fw.txt")], keyReadable: { _ in true }), .ready)
        XCTAssertTrue(HostedAccess.noConnection(.fireworks).keyIsMissing)
        XCTAssertTrue(HostedAccess.keyMissing(.fireworks, keyFile: "/k").message?.contains("Fireworks key missing") == true)
        var bad = conn(key: "/k/fw.txt"); bad.maxOutputTokens = 0   // ONR-200: limits are no longer checked; any other setup error
        if case .blocked = HostedRoutePicker.access(r, in: [bad], keyReadable: { _ in true }) {} else { XCTFail("other problems keep their words") }
        // One connection without its key and one with: the route uses the one that works.
        XCTAssertEqual(HostedRoutePicker.access(r, in: [conn(key: "/gone"), conn(key: "/k/ok")], keyReadable: { $0 == "/k/ok" }), .ready)
    }

    func test_ONR82_keyStore_savesOwnerOnlyAndTheConnectionUsesIt() throws {
        let storage = FileManager.default.temporaryDirectory.appendingPathComponent("private-" + UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: storage) }
        XCTAssertThrowsError(try HostedKeyStore.save("   ", provider: .fireworks, storage: storage))
        XCTAssertThrowsError(try HostedKeyStore.save("two words here", provider: .fireworks, storage: storage))
        let path = try HostedKeyStore.save("  fw_test_0123456789\n", provider: .fireworks, storage: storage)
        XCTAssertEqual(path, storage + "/fireworks.key")
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "fw_test_0123456789\n")
        let mode = (try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(mode, 0o600)
        let dirMode = (try FileManager.default.attributesOfItem(atPath: storage)[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(dirMode, 0o700)
        XCTAssertTrue(HostedRoutePicker.keyReadable(path))
        _ = try HostedKeyStore.save("fw_second_key_0000", provider: .fireworks, storage: storage)
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "fw_second_key_0000\n", "a new key replaces the old")

        // No connection: one is made on the cheapest verified model, following the catalogue.
        let made = HostedKeyStore.connections([], provider: .fireworks, keyFile: path)
        XCTAssertEqual(made.all.count, 1); XCTAssertEqual(made.all[0].keyFile, path); XCTAssertEqual(made.all[0].ownerEdited, false)
        XCTAssertTrue(made.all[0].configurationErrors().isEmpty, "\(made.all[0].configurationErrors())")
        XCTAssertEqual(HostedRoutePicker.access(route(), in: made.all, keyReadable: { $0 == path }), .ready, "the route can start right after")
        // A connection whose key went missing: it now points at the new key; nothing else changes.
        let old = conn(key: "/gone/fw.txt")
        let fixed = HostedKeyStore.connections([old], provider: .fireworks, keyFile: path, preferred: old.id)
        XCTAssertEqual(fixed.id, old.id); XCTAssertEqual(fixed.all[0].keyFile, path); XCTAssertEqual(fixed.all[0].model, old.model)
    }

    // MARK: review R1

    func test_ONR82_R1_2_keyReadable_needsARealNonBlankFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("keys-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let good = dir.appendingPathComponent("good.key"), blank = dir.appendingPathComponent("blank.key")
        try Data("fw_key_123\n".utf8).write(to: good); try Data("  \n\t".utf8).write(to: blank)
        let link = dir.appendingPathComponent("link.key"), dangling = dir.appendingPathComponent("dangling.key")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: good)
        try FileManager.default.createSymbolicLink(at: dangling, withDestinationURL: dir.appendingPathComponent("nope"))
        XCTAssertTrue(HostedRoutePicker.keyReadable(good.path))
        XCTAssertTrue(HostedRoutePicker.keyReadable(link.path), "a link to a real key")
        XCTAssertFalse(HostedRoutePicker.keyReadable(blank.path), "whitespace only")
        XCTAssertFalse(HostedRoutePicker.keyReadable(dangling.path), "a dangling link")
        XCTAssertFalse(HostedRoutePicker.keyReadable(dir.path), "a folder")
        XCTAssertFalse(HostedRoutePicker.keyReadable(dir.appendingPathComponent("missing").path))
    }

    func test_ONR82_R1_3_5_theConnectionUsedIsOneThatCanStart() {
        let r = route()
        let gone = conn(key: "/gone"), ok = conn(key: "/k/ok")
        let readable = { (p: String) in p == "/k/ok" }
        XCTAssertEqual(HostedRoutePicker.usableConnection(for: r, in: [gone, ok], keyReadable: readable)?.id, ok.id,
                       "the sheet picks the connection whose key is there")
        XCTAssertEqual(HostedRoutePicker.access(r, connection: gone, keyReadable: readable), .keyMissing(.fireworks, keyFile: "/gone"),
                       "the exact selected connection is what Start checks")
        XCTAssertEqual(HostedRoutePicker.access(r, connection: nil, keyReadable: readable), .noConnection(.fireworks))
        // The family default is the cheapest route that can really start, not the cheapest with a missing key.
        let fam = HostedModel.verified.filter { $0.displayName == "GLM-5.3-Flash" }
        let fw = fam.first { $0.provider == .fireworks }!
        var together = HostedConnection(name: "t", provider: .together, model: fam.first { $0.provider == .together }!.id, keyFile: "/gone-t")
        together.inputPerMillion = 0.15; together.outputPerMillion = 0.5
        var fwConn = conn(key: "/k/ok"); fwConn.model = fw.id; fwConn.inputPerMillion = fw.inputPerMillion; fwConn.outputPerMillion = fw.outputPerMillion
        XCTAssertEqual(HostedRoutePicker.bestUsable(fam, in: [together, fwConn], keyReadable: readable)?.provider, .fireworks)
    }

    func test_ONR82_R1_4_routesAreProviderAndModel() {
        let shared = HostedModel.verified.filter { $0.id == "openai/gpt-oss-120b" }
        XCTAssertGreaterThan(shared.count, 1, "Together and OpenRouter share the id")
        XCTAssertEqual(Set(shared.map(\.routeKey)).count, shared.count)
        XCTAssertEqual(Set(HostedModel.verified.map(\.routeKey)).count, HostedModel.verified.count, "every route is unique")
    }

    // MARK: review R2

    func test_ONR82_R2_2_specialFilesAreNotKeys() throws {
        XCTAssertFalse(HostedRoutePicker.keyReadable("/dev/zero"))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fifo-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fifo = dir.appendingPathComponent("k.key").path
        XCTAssertEqual(mkfifo(fifo, 0o600), 0)
        XCTAssertFalse(HostedRoutePicker.keyReadable(fifo), "a FIFO is never opened (it would block)")
    }

    func test_ONR82_R2_5_codexNeedsARealToken() {
        XCTAssertEqual(state(.codex, 1, files: ["/Users/x/.codex/auth.json": #"{"tokens":{"access_token":"","refresh_token":""}}"#]), .signedOut)
        XCTAssertEqual(state(.codex, 1, files: ["/Users/x/.codex/auth.json": #"{"tokens":{"refresh_token":"r"}}"#]), .signedIn)
    }

    func test_ONR82_R2_1_everyKnownKeyIsProtectedWherever() throws {
        let ws = FileManager.default.temporaryDirectory.appendingPathComponent("ws-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: ws, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: ws) }
        let runtime = HostedRuntimeConfiguration(pythonExecutable: "/usr/bin/python3", kitDirectory: "/opt/kit",
                                                 nativeExecutables: ["goose": "/pinned/goose"], storageDirectory: "/tmp/hosted-private")
        let m = HostedProvider.fireworks.verifiedModels[0]
        var c = HostedConnection(name: "fw", provider: .fireworks, model: m.id, keyFile: "/private/fw.key")
        c.inputPerMillion = m.inputPerMillion; c.outputPerMillion = m.outputPerMillion
        let p = try HostedPreparation.plan(connection: c, runtime: runtime, agent: .goose, repo: ws.path, sharedDocs: "/shared/docs",
                                           workspace: ws.path, otherKeyFiles: ["/shared/docs/old/together.key"])
        let read = (p.kitConfig["permissions"] as? [String: Any])?["protected_read"] as? [String] ?? []
        XCTAssertTrue(read.contains(HostedPreparation.fullPath("/shared/docs/old/together.key")),
                      "another provider's key under a read root (shared docs) stays protected")
    }

    // MARK: review R3

    func test_ONR82_R3_credentialsMustBeRealStrings_andUnreadableIsUnknown() {
        XCTAssertEqual(state(.codex, 1, files: ["/Users/x/.codex/auth.json": #"{"tokens":{"access_token":"\n"}}"#]), .signedOut)
        XCTAssertEqual(state(.codex, 1, files: ["/Users/x/.codex/auth.json": #"{"tokens":{"access_token":[null]}}"#]), .signedOut)
        let home = ["/Users/x/.kimi-code": [String]()]
        XCTAssertEqual(state(.kimi, 1, dirs: home), .unknown, "credentials folder can't be listed")
        XCTAssertEqual(state(.kimi, 1, files: ["/Users/x/.kimi-code/credentials/kimi-code.json": "not json"],
                             dirs: home.merging(["/Users/x/.kimi-code/credentials": ["kimi-code.json"]]) { a, _ in a }), .unknown)
    }

    /// Owner 2026-12-17: Fireworks is primary. A model on Fireworks and OpenRouter defaults to Fireworks when it can
    /// start, even when OpenRouter is cheaper; OpenRouter only when Fireworks cannot.
    func test_fireworksFirst_openRouterFallback() {
        let fam = HostedModel.verified.filter { $0.displayName == "DeepSeek V4.1 Flash" }
        guard let fw = fam.first(where: { $0.provider == .fireworks }), let orr = fam.first(where: { $0.provider == .openrouter }) else {
            return XCTFail("DeepSeek V4.1 Flash needs a Fireworks and an OpenRouter route for this test")
        }
        let readable: (String) -> Bool = { $0 != "/gone" }
        var fwConn = conn(key: "/k/fw"); fwConn.model = fw.id; fwConn.inputPerMillion = fw.inputPerMillion; fwConn.outputPerMillion = fw.outputPerMillion
        var orConn = HostedConnection(name: "o", provider: .openrouter, model: orr.id, keyFile: "/k/or")
        orConn.inputPerMillion = orr.inputPerMillion; orConn.outputPerMillion = orr.outputPerMillion
        XCTAssertLessThanOrEqual(orr.inputPerMillion, fw.inputPerMillion, "OpenRouter is the cheaper route, so price alone would pick it")
        XCTAssertEqual(HostedRoutePicker.bestUsable(fam, in: [orConn, fwConn], keyReadable: readable)?.provider, .fireworks)
        fwConn.keyFile = "/gone"
        XCTAssertEqual(HostedRoutePicker.bestUsable(fam, in: [orConn, fwConn], keyReadable: readable)?.provider, .openrouter)
        XCTAssertLessThan(HostedProvider.fireworks.preference, HostedProvider.openrouter.preference)
        XCTAssertLessThan(HostedProvider.openrouter.preference, HostedProvider.together.preference)
    }
}
