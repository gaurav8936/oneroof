import XCTest
@testable import OneRoofCore

/// ONR-108 · the trust registry, always against a temporary home folder (never the real one).
final class AgentTrustTests: XCTestCase {
    private var home: String!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        // A temporary home inside the checkout's git-ignored scratchpad/ (agents never write outside ~/Projects).
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().path
        home = repo + "/scratchpad/onr108-test-homes/" + UUID().uuidString
        try fm.createDirectory(atPath: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? fm.removeItem(atPath: home) }

    private func write(_ rel: String, _ text: String) throws {
        let p = home + "/" + rel
        try fm.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try text.write(toFile: p, atomically: true, encoding: .utf8)
    }
    private func json(_ rel: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: home + "/" + rel))) as? [String: Any])
    }
    private func text(_ rel: String) throws -> String { try String(contentsOfFile: home + "/" + rel, encoding: .utf8) }

    // MARK: Setting

    func test_setting_offByDefault_andOldSettingsLoad() throws {
        XCTAssertFalse(AppSettings().noWaitingTrustAndFences)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"dockBadge":false}"#.utf8))
        XCTAssertFalse(old.noWaitingTrustAndFences)
        var on = AppSettings(); on.noWaitingTrustAndFences = true
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on))
        XCTAssertTrue(back.noWaitingTrustAndFences)
    }

    // MARK: Claude

    func test_claude_firstAccount_writesHomeClaudeJson_keepsEverythingElse() throws {
        try write(".claude.json", #"{"numStartups": 3, "projects": {"/a": {"hasTrustDialogAccepted": true, "lastCost": 1.5}}, "oauth": {"x": "y"}}"#)
        let folder = home + "/Projects/wt/one"
        let r = AgentTrust.register(folder: folder, agent: .claude, account: nil, home: home)
        XCTAssertEqual(r, .added(file: home + "/.claude.json"))
        let j = try json(".claude.json")
        XCTAssertEqual(j["numStartups"] as? Int, 3)
        XCTAssertEqual((j["oauth"] as? [String: String])?["x"], "y")
        let projects = try XCTUnwrap(j["projects"] as? [String: [String: Any]])
        XCTAssertEqual(projects["/a"]?["lastCost"] as? Double, 1.5)
        XCTAssertEqual(projects[folder]?["hasTrustDialogAccepted"] as? Bool, true)
        // Idempotent.
        XCTAssertEqual(AgentTrust.register(folder: folder + "/", agent: .claude, account: nil, home: home), .alreadyTrusted(file: home + "/.claude.json"))
    }

    func test_claude_existingEntry_keepsItsFields() throws {
        try write(".claude.json", #"{"projects": {"/p": {"allowedTools": ["Bash"], "hasTrustDialogAccepted": false}}}"#)
        XCTAssertTrue(AgentTrust.register(folder: "/p", agent: .claude, account: nil, home: home).isTrusted)
        let p = try XCTUnwrap((try json(".claude.json"))["projects"] as? [String: [String: Any]])["/p"]
        XCTAssertEqual(p?["allowedTools"] as? [String], ["Bash"])
        XCTAssertEqual(p?["hasTrustDialogAccepted"] as? Bool, true)
    }

    func test_claude_secondAccount_writesItsConfigDir() throws {
        try write(".claude-2/.claude.json", #"{"projects": {}}"#)
        try write(".claude.json", #"{"projects": {}}"#)
        XCTAssertEqual(AgentTrust.register(folder: "/x/y", agent: .claude, account: "Claude2", home: home), .added(file: home + "/.claude-2/.claude.json"))
        XCTAssertNotNil((try json(".claude-2/.claude.json")["projects"] as? [String: Any])?["/x/y"])
        XCTAssertNil((try json(".claude.json")["projects"] as? [String: Any])?["/x/y"], "the other account is untouched")
    }

    func test_claude_missingFile_isLeftAlone() {
        if case .skipped = AgentTrust.register(folder: "/x", agent: .claude, account: nil, home: home) {} else { XCTFail() }
        XCTAssertFalse(fm.fileExists(atPath: home + "/.claude.json"))
    }

    func test_accountHome_fromEnvironment() {
        XCTAssertEqual(AgentTrust.accountHome(agent: .claude, env: ["CLAUDE_CONFIG_DIR": "/h/.claude-3"], home: "/h"), "/h/.claude-3")
        XCTAssertEqual(AgentTrust.accountHome(agent: .claude, env: ["CLAUDE_CONFIG_DIR": ""], home: "/h"), "/h/.claude")
        XCTAssertEqual(AgentTrust.accountHome(agent: .codex, env: [:], home: "/h"), "/h/.codex")
        XCTAssertEqual(AgentTrust.trustFile(agent: .claude, accountHome: "/h/.claude", home: "/h"), "/h/.claude.json")
    }

    // MARK: Codex

    func test_codex_appendsProjectTable_keepsTheRest() throws {
        let before = "model = \"gpt-5\"\n\n[projects.\"/old\"]\ntrust_level = \"trusted\"\n\n[mcp_servers.x]\ncommand = \"y\"\n"
        try write(".codex/config.toml", before)
        XCTAssertEqual(AgentTrust.register(folder: "/new/wt", agent: .codex, account: nil, home: home), .added(file: home + "/.codex/config.toml"))
        let after = try text(".codex/config.toml")
        XCTAssertTrue(after.hasPrefix(before), "nothing before is changed")
        XCTAssertTrue(after.hasSuffix("[projects.\"/new/wt\"]\ntrust_level = \"trusted\"\n"))
        XCTAssertEqual(AgentTrust.register(folder: "/new/wt", agent: .codex, account: nil, home: home), .alreadyTrusted(file: home + "/.codex/config.toml"))
        XCTAssertEqual(try text(".codex/config.toml"), after, "idempotent")
    }

    func test_codex_headerWithoutTrust_getsTrustLine_untrustedIsKept() throws {
        try write(".codex/config.toml", "[projects.\"/a\"]\nnote = 1\n\n[projects.\"/b\"]\ntrust_level = \"untrusted\"\n")
        XCTAssertTrue(AgentTrust.register(folder: "/a", agent: .codex, account: nil, home: home).isTrusted)
        XCTAssertEqual(try text(".codex/config.toml"), "[projects.\"/a\"]\ntrust_level = \"trusted\"\nnote = 1\n\n[projects.\"/b\"]\ntrust_level = \"untrusted\"\n")
        if case .skipped = AgentTrust.register(folder: "/b", agent: .codex, account: nil, home: home) {} else { XCTFail("the owner's untrusted stays") }
    }

    func test_codex_noFileYet_createsOne_secondAccount() throws {
        try fm.createDirectory(atPath: home + "/.codex-2", withIntermediateDirectories: true)
        XCTAssertTrue(AgentTrust.register(folder: "/w", agent: .codex, account: "Codex2", home: home).isTrusted)
        XCTAssertEqual(try text(".codex-2/config.toml"), "[projects.\"/w\"]\ntrust_level = \"trusted\"\n")
    }

    func test_codex_unsafePath_andInlineTable_areSkipped() throws {
        try write(".codex/config.toml", "projects = { \"/a\" = { trust_level = \"trusted\" } }\n")
        if case .skipped = AgentTrust.register(folder: "/b", agent: .codex, account: nil, home: home) {} else { XCTFail() }
        if case .skipped = AgentTrust.register(folder: "/b\"x", agent: .codex, account: nil, home: home) {} else { XCTFail() }
        XCTAssertEqual(try text(".codex/config.toml"), "projects = { \"/a\" = { trust_level = \"trusted\" } }\n")
    }

    // MARK: Gemini / Antigravity

    func test_gemini_addsLowercasedTrustFolder_keepsRules() throws {
        try write(".gemini/trustedFolders.json", #"{"/volumes/disk/space": "TRUST_PARENT", "/no": "DO_NOT_TRUST"}"#)
        XCTAssertTrue(AgentTrust.register(folder: "/Volumes/Disk/Space/WT", agent: .gemini, account: nil, home: home).isTrusted)
        let j = try json(".gemini/trustedFolders.json")
        XCTAssertEqual(j["/volumes/disk/space"] as? String, "TRUST_PARENT")
        XCTAssertEqual(j["/volumes/disk/space/wt"] as? String, "TRUST_FOLDER")
        XCTAssertEqual(AgentTrust.register(folder: "/Volumes/Disk/Space/WT", agent: .gemini, account: nil, home: home),
                       .alreadyTrusted(file: home + "/.gemini/trustedFolders.json"))
        if case .skipped = AgentTrust.register(folder: "/no", agent: .gemini, account: nil, home: home) {} else { XCTFail("DO_NOT_TRUST stays") }
    }

    func test_antigravity_appendsTrustedWorkspaces_keepsSettings() throws {
        try write(".gemini/antigravity-cli/settings.json", #"{"toolPermission": "always-proceed", "trustedWorkspaces": ["/a"], "permissions": {"deny": ["command(sudo)"]}}"#)
        XCTAssertEqual(AgentTrust.register(folder: "/b", agent: .agy, account: nil, home: home), .added(file: home + "/.gemini/antigravity-cli/settings.json"))
        let j = try json(".gemini/antigravity-cli/settings.json")
        XCTAssertEqual(j["trustedWorkspaces"] as? [String], ["/a", "/b"])
        XCTAssertEqual(j["toolPermission"] as? String, "always-proceed")
        XCTAssertEqual((j["permissions"] as? [String: [String]])?["deny"], ["command(sudo)"])
        XCTAssertEqual(AgentTrust.register(folder: "/b", agent: .agy, account: nil, home: home), .alreadyTrusted(file: home + "/.gemini/antigravity-cli/settings.json"))
    }

    // MARK: Kimi

    func test_kimiKey_matchesRecordsSeenOnThisMac() {
        // The rule Kimi uses for its file names (checked 2026-12-17 against names Kimi wrote): the folder's last part,
        // slugged, then the first 12 hex of SHA-256 of the full path. Neutral paths, so no home folder is in the repo.
        XCTAssertEqual(AgentTrust.kimiKey("/Volumes/disk/ws/_common"), "wd__common_e37ad5d083df")
        XCTAssertEqual(AgentTrust.kimiKey("/Volumes/disk/ws"), "wd_ws_9f1da4638b7a")
        XCTAssertEqual(AgentTrust.kimiKey("/Volumes/disk/ws/labs/oneroof/"), "wd_oneroof_00d4a2bcd6ab")
        XCTAssertTrue(AgentTrust.kimiKey("/x/My Folder!!").hasPrefix("wd_my-folder_"))
    }

    func test_kimi_writesRecord_idempotent_findsExistingByRoot() throws {
        try fm.createDirectory(atPath: home + "/.kimi-code/workspace-trust", withIntermediateDirectories: true)
        try write(".kimi-code/workspace-trust/wd_other-name_000000000000", #"{"root":"/seen","trustedAt":1}"#)
        if case .alreadyTrusted = AgentTrust.register(folder: "/seen", agent: .kimi, account: nil, home: home) {} else { XCTFail() }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let r = AgentTrust.register(folder: "/p/wt-a", agent: .kimi, accountHome: home + "/.kimi-code", home: home, now: now)
        let file = home + "/.kimi-code/workspace-trust/" + AgentTrust.kimiKey("/p/wt-a")
        XCTAssertEqual(r, .added(file: file))
        let j = try json(".kimi-code/workspace-trust/" + AgentTrust.kimiKey("/p/wt-a"))
        XCTAssertEqual(j["root"] as? String, "/p/wt-a")
        XCTAssertEqual((j["trustedAt"] as? NSNumber)?.int64Value, 1_800_000_000_000)
        XCTAssertEqual((try fm.attributesOfItem(atPath: file)[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        if case .alreadyTrusted = AgentTrust.register(folder: "/p/wt-a", agent: .kimi, account: nil, home: home) {} else { XCTFail() }
    }

    func test_kimi_noHome_isLeftAlone() {
        if case .skipped = AgentTrust.register(folder: "/p", agent: .kimi, account: nil, home: home) {} else { XCTFail() }
    }

    // MARK: Others

    func test_toolsWithoutTrustList_andRelativePaths_areSkipped() {
        for a in [AgentKind.opencode, .goose, .hermes, .shell] {
            if case .skipped = AgentTrust.register(folder: "/p", agent: a, account: nil, home: home) {} else { XCTFail("\(a)") }
        }
        if case .skipped = AgentTrust.register(folder: "relative/p", agent: .codex, account: nil, home: home) {} else { XCTFail() }
    }
}
