import XCTest
@testable import OneRoofCore

/// LAB-1931 · OpenCode and Goose start at ~/Projects like every other agent. New session no longer refuses the
/// workspace root; preparing a launch there keeps the runtime and credential inside it off limits through the kit's
/// guard (protected_read / protected_write) instead of refusing; a specific repository holding them is still refused.
final class HostedWorkspaceRootTests: XCTestCase {
    private func connection(key: String) -> HostedConnection {
        var c = HostedConnection(name: "fixture", provider: .together, model: "zai-org/GLM-5.3-Flash", keyFile: key)
        c.priceChecked = HostedConnection.today(); c.inputPerMillion = 0.15; c.outputPerMillion = 0.5
        return c
    }

    private func tempRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ws-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("app"), withIntermediateDirectories: true)
        return root
    }

    /// ONR-78 review R1 #1 · the chosen key lives OUTSIDE the workspace; two credential folders sharing the owner's
    /// key-folder name sit in two repositories. Both are denied (by path and by name), an ordinary project file is not.
    func test_ONR78_R1_externalKey_otherCredentialFoldersStayDenied() throws {
        let ws = try tempRoot(); defer { try? FileManager.default.removeItem(at: ws) }
        let external = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "/keys/provider.key").path
        let evalsKey = ws.appendingPathComponent("_common/creds/openai.txt").path
        let g = HostedPreparation.credentialFolderGuard(keyFiles: [external, evalsKey], root: HostedPreparation.fullPath(ws.path),
                                                        workspace: ws.path)
        XCTAssertEqual(g.paths, [HostedPreparation.fullPath(ws.appendingPathComponent("_common/creds").path)])
        XCTAssertEqual(g.patterns, ["**/creds/**"], "an external key adds no pattern; the workspace key folder does")
        let denied = { (path: String) in g.patterns.contains { fnmatch($0, path, 0) == 0 || fnmatch(String($0.dropFirst(3)), path, 0) == 0 } }
        XCTAssertTrue(denied(ws.appendingPathComponent("_common/creds/openai.txt").path))
        XCTAssertTrue(denied(ws.appendingPathComponent("hypothesys/app/creds/db.txt").path), "a second folder of that name")
        XCTAssertFalse(denied(ws.appendingPathComponent("labs/oneroof/app/Sources/main.swift").path))

        // A name that would cover the session's own root, the workspace, the home folder or "/" gives nothing.
        let inRoot = HostedPreparation.credentialFolderGuard(keyFiles: [ws.appendingPathComponent("labs/x.key").path],
                                                             root: HostedPreparation.fullPath(ws.appendingPathComponent("labs/oneroof").path), workspace: ws.path)
        XCTAssertEqual(inRoot.patterns, [], "\"labs\" holds the session's root: no pattern")
        XCTAssertEqual(inRoot.paths, [], "a folder containing the root is never protected_read")
        XCTAssertEqual(HostedPreparation.credentialFolderGuard(keyFiles: [NSHomeDirectory() + "/k.txt", "/k.txt", ws.path + "/k.txt"],
                                                               root: ws.path, workspace: ws.path).patterns, [])
    }

    func test_LAB1931_newSessionAcceptsTheWorkspaceRoot() {
        let c = connection(key: "/private/key-reference.txt")
        XCTAssertNil(HostedSheetRules.blockedReason(hasRuntime: true, connection: c, startSupported: true, repo: Workspace.projectsRoot),
                     "~/Projects is a valid start for a hosted session")
        XCTAssertNil(HostedSheetRules.blockedReason(hasRuntime: true, connection: c, startSupported: true, repo: Workspace.projectsRoot + "/labs/oneroof"))
        XCTAssertNotNil(HostedSheetRules.blockedReason(hasRuntime: false, connection: c, startSupported: true, repo: Workspace.projectsRoot))
        XCTAssertNotNil(HostedSheetRules.blockedReason(hasRuntime: true, connection: nil, startSupported: true, repo: Workspace.projectsRoot))
        XCTAssertNotNil(HostedSheetRules.blockedReason(hasRuntime: true, connection: c, startSupported: false, repo: Workspace.projectsRoot))
    }

    func test_LAB1931_planAtTheWorkspaceRootProtectsRuntimeAndCredentialInsideIt() throws {
        let ws = try tempRoot(); defer { try? FileManager.default.removeItem(at: ws) }
        let kit = ws.appendingPathComponent("labs/kit").path, key = ws.appendingPathComponent("_common/keys/provider.key").path
        let native = ws.appendingPathComponent("bin/goose").path, storage = ws.appendingPathComponent(".private").path
        let runtime = HostedRuntimeConfiguration(pythonExecutable: "/usr/bin/python3", kitDirectory: kit,
                                                 nativeExecutables: ["goose": native], storageDirectory: storage)
        let p = try HostedPreparation.plan(connection: connection(key: key), runtime: runtime, agent: .goose, repo: ws.path,
                                           sharedDocs: "/tmp/shared-docs", workspace: ws.path)
        let cwd = p.arguments.firstIndex(of: "--cwd").map { p.arguments[$0 + 1] }
        XCTAssertEqual(cwd, HostedPreparation.fullPath(ws.path), "the session starts at the workspace root")
        let perms = try XCTUnwrap((p.kitConfig["permissions"] as? [String: Any]))
        let read = try XCTUnwrap(perms["protected_read"] as? [String]), write = try XCTUnwrap(perms["protected_write"] as? [String])
        XCTAssertTrue(read.contains(HostedPreparation.fullPath(key)), "no tool reads the credential")
        XCTAssertTrue(read.contains(HostedPreparation.fullPath(ws.appendingPathComponent("_common/keys").path)),
                      "ONR-78: nor the folder that holds it (other providers' keys)")
        XCTAssertFalse(read.contains(HostedPreparation.fullPath(ws.path)), "never the whole workspace")
        let deny = try XCTUnwrap(perms["deny"] as? [[String: String]])
        XCTAssertEqual(deny.map { $0["pattern"] }, ["**/keys/**"], "the key folder's name is denied in every repository")
        XCTAssertTrue(read.contains(HostedPreparation.fullPath(storage)), "nor the private launch files")
        XCTAssertTrue(write.contains(HostedPreparation.fullPath(kit)) && write.contains(HostedPreparation.fullPath(native)), "no tool edits the runtime")
        XCTAssertEqual((p.kitConfig["workspace"] as? [String: Any])?["root"] as? String, HostedPreparation.fullPath(ws.path))

        // The stored launch is accepted at relaunch from the same root.
        let launch = HostedPreparedLaunch(connectionID: p.connectionID, agent: .goose, provider: .together, model: p.model,
            executable: p.executable, arguments: p.arguments, environment: p.environment, homeDirectory: p.homeDirectory,
            profilePath: p.profilePath, recordPath: p.recordPath, preparedAt: Date(), nativeVersion: "1.57.0", profileSHA256: "x")
        XCTAssertTrue(launch.matches(repo: ws.path, workspace: ws.path))
        XCTAssertFalse(launch.matches(repo: ws.appendingPathComponent("app").path, workspace: ws.path), "another root never matches")
    }

    func test_LAB1931_aSpecificRepoHoldingTheRuntimeIsStillRefused() throws {
        let ws = try tempRoot(); defer { try? FileManager.default.removeItem(at: ws) }
        let repo = ws.appendingPathComponent("app")
        let runtime = HostedRuntimeConfiguration(pythonExecutable: "/usr/bin/python3", kitDirectory: repo.appendingPathComponent("kit").path,
                                                 nativeExecutables: ["goose": "/pinned/goose"], storageDirectory: "/tmp/hosted-private")
        XCTAssertThrowsError(try HostedPreparation.plan(connection: connection(key: "/private/key"), runtime: runtime, agent: .goose,
                                                        repo: repo.path, sharedDocs: "/tmp/shared-docs", workspace: ws.path))
        // Outside the root: nothing is write-protected; ONR-82 review R1 #1: the chosen key and One Roof's pasted-keys
        // folder are read-protected wherever they are.
        let outside = HostedRuntimeConfiguration(pythonExecutable: "/usr/bin/python3", kitDirectory: "/opt/kit",
                                                 nativeExecutables: ["goose": "/pinned/goose"], storageDirectory: "/tmp/hosted-private")
        let p = try HostedPreparation.plan(connection: connection(key: "/private/key"), runtime: outside, agent: .goose,
                                           repo: ws.path, sharedDocs: "/tmp/shared-docs", workspace: ws.path)
        let perms = p.kitConfig["permissions"] as? [String: Any]
        let read = perms?["protected_read"] as? [String] ?? []
        XCTAssertTrue(read.contains(HostedPreparation.fullPath("/private/key")))
        XCTAssertTrue(read.contains(HostedPreparation.fullPath(HostedKeyStore.folder)))
        XCTAssertFalse(read.contains(HostedPreparation.fullPath("/tmp/hosted-private")), "not the agent's own storage")
        XCTAssertNil(perms?["protected_write"])
    }

    /// One Roof review R3 #1 · only an external key, no Evals entries: a kit checked out in the workspace still keeps its
    /// credentials-folder rule (the bundled kit's copy is renamed), so every folder of that name stays unreadable.
    func test_R3_workspaceKitRulesApplyWhateverKeysAreConfigured() throws {
        let ws = try tempRoot(); defer { try? FileManager.default.removeItem(at: ws) }
        let perms = ws.appendingPathComponent("labs/my-kit/kit/permissions")
        try FileManager.default.createDirectory(at: perms, withIntermediateDirectories: true)
        try Data("""
        deny:
          - {action: read, pattern: "**/.env*", why: environment files hold keys}
          - {action: read, pattern: "**/vault_folder/**", why: this kit's convention for the credentials folder}
          - {action: shell, pattern: "git push --force*", why: rewrites shared history}
        """.utf8).write(to: perms.appendingPathComponent("common.yaml"))
        let rules = HostedPreparation.workspaceKitDenyRules(workspace: ws.path)
        XCTAssertEqual(rules.map { $0["pattern"] ?? "" }, ["**/.env*", "**/vault_folder/**"], "read/edit rules only")
        let runtime = HostedRuntimeConfiguration(pythonExecutable: "/usr/bin/python3", kitDirectory: "/opt/kit",
                                                 nativeExecutables: ["goose": "/pinned/goose"], storageDirectory: "/tmp/hosted-private")
        let p = try HostedPreparation.plan(connection: connection(key: "/private/external.key"), runtime: runtime, agent: .goose,
                                           repo: ws.path, sharedDocs: "/tmp/shared-docs", workspace: ws.path)
        let deny = ((p.kitConfig["permissions"] as? [String: Any])?["deny"] as? [[String: String]]) ?? []
        XCTAssertTrue(deny.contains { $0["pattern"] == "**/vault_folder/**" && $0["action"] == "read" })
        let denied = { (path: String) in deny.contains { fnmatch($0["pattern"]!, path, 0) == 0 || fnmatch(String($0["pattern"]!.dropFirst(3)), path, 0) == 0 } }
        XCTAssertTrue(denied(ws.appendingPathComponent("_common/vault_folder/old.txt").path))
        XCTAssertTrue(denied(ws.appendingPathComponent("app/sub/vault_folder/a/b.txt").path), "a second, nested folder of that name")
        XCTAssertFalse(denied(ws.appendingPathComponent("app/Sources/main.swift").path))
        // No kit in the workspace: nothing is added.
        let bare = try tempRoot(); defer { try? FileManager.default.removeItem(at: bare) }
        XCTAssertEqual(HostedPreparation.workspaceKitDenyRules(workspace: bare.path).count, 0)
    }

    /// Review R4: only the kit's `deny:` entries become denies; folders a `**/<name>/**` rule names are also protected by
    /// path, because the kit's shell check enforces paths (protected_read).
    func test_R4_onlyDenySectionAndNamedFoldersProtectedByPath() throws {
        let ws = try tempRoot(); defer { try? FileManager.default.removeItem(at: ws) }
        let perms = ws.appendingPathComponent("labs/my-kit/kit/permissions")
        try FileManager.default.createDirectory(at: perms, withIntermediateDirectories: true)
        try Data("""
        allow:
          - {action: read, pattern: "src/**", why: sources}
        ask:
          - {action: edit, pattern: "docs/**", why: docs}
        deny:
          - {action: read, pattern: "**/private_x/**", why: private}
        """.utf8).write(to: perms.appendingPathComponent("standard.yaml"))
        XCTAssertEqual(HostedPreparation.workspaceKitDenyRules(workspace: ws.path).map { $0["pattern"] ?? "" }, ["**/private_x/**"])
        let a = ws.appendingPathComponent("_common/private_x"), b = ws.appendingPathComponent("apps/web/private_x")
        for d in [a, b, ws.appendingPathComponent("node_modules/x/private_x")] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        let found = HostedPreparation.foldersNamed(by: ["**/private_x/**", "src/**"], in: ws.path)
        XCTAssertEqual(found, [HostedPreparation.fullPath(a.path), HostedPreparation.fullPath(b.path)].sorted(), "dependency folders are skipped")
        let runtime = HostedRuntimeConfiguration(pythonExecutable: "/usr/bin/python3", kitDirectory: "/opt/kit",
                                                 nativeExecutables: ["goose": "/pinned/goose"], storageDirectory: "/tmp/hosted-private")
        let plan = try HostedPreparation.plan(connection: connection(key: "/private/external.key"), runtime: runtime, agent: .goose,
                                              repo: ws.path, sharedDocs: "/tmp/shared-docs", workspace: ws.path)
        let read = ((plan.kitConfig["permissions"] as? [String: Any])?["protected_read"] as? [String]) ?? []
        XCTAssertTrue(read.contains(HostedPreparation.fullPath(a.path)) && read.contains(HostedPreparation.fullPath(b.path)))
    }
}
