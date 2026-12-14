import XCTest
@testable import OneRoofCore

/// Multi-Linear-workspace support: store, key parsing, parallel aggregation across workspaces,
/// partial-failure tolerance, and ProjectList grouping/filtering without team-key collisions.
final class LinearMultiWorkspaceTests: XCTestCase {

    private func tempDir() throws -> String {
        let dir = NSTemporaryDirectory() + "oneroof-linear-ws-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return dir
    }

    func testWorkspaceStoreSaveLoadAndManagedKeyCleanup() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }

        let keysDir = dir + "/keys"
        let cfgPath = dir + "/linear-workspaces.json"

        let savedKeyPath = try LinearWorkspaceStore.saveKey("lin_api_example_token_123", id: "Work Org", dir: keysDir)
        XCTAssertTrue(FileManager.default.fileExists(atPath: savedKeyPath))
        XCTAssertEqual(LinearWorkspaceStore.readKey(from: savedKeyPath), "lin_api_example_token_123")

        let perms = try FileManager.default.attributesOfItem(atPath: savedKeyPath)[.posixPermissions] as? Int
        XCTAssertEqual(perms, 0o600)

        let extKeyPath = dir + "/external.txt"
        try "export LINEAR_API_KEY=\"lin_api_external_456\"\n".write(toFile: extKeyPath, atomically: true, encoding: .utf8)
        XCTAssertEqual(LinearWorkspaceStore.readKey(from: extKeyPath), "lin_api_external_456")

        let configs = [
            LinearWorkspaceConfig(id: "ws-1", name: "Work", keyPath: savedKeyPath, enabled: true),
            LinearWorkspaceConfig(id: "ws-2", name: "External", keyPath: extKeyPath, enabled: false),
        ]
        try LinearWorkspaceStore.save(configs, to: cfgPath)
        let loaded = LinearWorkspaceStore.load(path: cfgPath)
        XCTAssertEqual(loaded, configs)

        // Removing managed key deletes it; external key file is untouched.
        LinearWorkspaceStore.removeKeyIfManaged(savedKeyPath, dir: keysDir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: savedKeyPath))
        LinearWorkspaceStore.removeKeyIfManaged(extKeyPath, dir: keysDir)
        XCTAssertTrue(FileManager.default.fileExists(atPath: extKeyPath))
    }

    private func fakeClient(id: String, name: String, org: String,
                            teams: [(String, String, String)],
                            projects: [(String, String, String, String)],
                            fail: Bool = false) -> LinearClient {
        let c = LinearClient(key: "fake-\(id)", workspaceId: id, workspaceName: name)
        c.transport = { req in
            if fail { return (500, Data("upstream error".utf8)) }
            let body = (try? JSONSerialization.jsonObject(with: req.httpBody ?? Data())) as? [String: Any] ?? [:]
            let q = body["query"] as? String ?? ""
            let data: [String: Any]
            if q.contains("organization { name }") {
                data = ["organization": ["name": org]]
            } else if q.contains("projects(") {
                let nodes: [[String: Any]] = projects.map { p in
                    ["id": p.0, "name": p.1, "state": p.3, "status": ["name": "In Progress", "type": p.3],
                     "url": "https://linear.app/\(id)/project/\(p.0)",
                     "teams": ["nodes": [["key": p.2]]],
                     "projectMilestones": ["nodes": []],
                     "toCheck": ["nodes": []]]
                }
                data = ["projects": ["pageInfo": ["hasNextPage": false], "nodes": nodes]]
            } else if q.contains("teams(") {
                let nodes: [[String: Any]] = teams.map { ["id": $0.0, "key": $0.1, "name": $0.2] }
                data = ["teams": ["nodes": nodes]]
            } else {
                data = [:]
            }
            return (200, try JSONSerialization.data(withJSONObject: ["data": data]))
        }
        return c
    }

    func testHubFetchesAndTagsMultipleWorkspaces() {
        let primary = fakeClient(
            id: LinearWorkspaceStore.primaryId, name: "", org: "Personal",
            teams: [("t1", "ENG", "Core"), ("t2", "LAB", "Labs")],
            projects: [("p1", "ENG-APP · Personal app", "ENG", "started")]
        )
        let secondary = fakeClient(
            id: "ws-work", name: "Acme Work", org: "Acme Work",
            teams: [("t3", "ENG", "Platform"), ("t4", "SAL", "Sales")],
            projects: [("p2", "ENG-API · Work API", "ENG", "started"),
                       ("p3", "SAL-Q4 · Enterprise deals", "SAL", "planned")]
        )

        let res = LinearHub.fetchAll(clients: [primary, secondary])
        XCTAssertTrue(res.errors.isEmpty)
        XCTAssertEqual(res.workstreams.count, 3)
        XCTAssertEqual(res.teams.count, 4)
        XCTAssertEqual(res.workspaceNames[LinearWorkspaceStore.primaryId], "Personal")
        XCTAssertEqual(res.workspaceNames["ws-work"], "Acme Work")

        let p1 = res.workstreams.first { $0.id == "p1" }
        let p2 = res.workstreams.first { $0.id == "p2" }
        XCTAssertEqual(p1?.workspaceId, LinearWorkspaceStore.primaryId)
        XCTAssertEqual(p1?.workspaceName, "Personal")
        XCTAssertEqual(p2?.workspaceId, "ws-work")
        XCTAssertEqual(p2?.workspaceName, "Acme Work")
    }

    func testHubPartialFailureKeepsHealthyWorkspaceData() {
        let ok = fakeClient(
            id: LinearWorkspaceStore.primaryId, name: "Personal", org: "Personal",
            teams: [("t1", "LAB", "Labs")],
            projects: [("p1", "LAB-1 · Healthy", "LAB", "started")]
        )
        let broken = fakeClient(
            id: "ws-broken", name: "Broken", org: "Broken",
            teams: [], projects: [], fail: true
        )

        let res = LinearHub.fetchAll(clients: [ok, broken])
        XCTAssertEqual(res.workstreams.count, 1)
        XCTAssertEqual(res.workstreams.first?.id, "p1")
        XCTAssertEqual(res.errors.count, 1)
        XCTAssertTrue(res.errors[0].contains("Broken"))
    }

    func testProjectListSeparatesDuplicateTeamKeysAcrossWorkspacesAndFilters() {
        let t1 = LinearTeamRef(id: "t1", key: "ENG", name: "Core", workspaceId: LinearWorkspaceStore.primaryId, workspaceName: "Personal")
        let t2 = LinearTeamRef(id: "t2", key: "ENG", name: "Platform", workspaceId: "ws-work", workspaceName: "Acme Work")
        let p1 = LinearWorkstream(id: "p1", name: "ENG-1 · Personal", state: "started", url: "", team: "ENG", milestones: [],
                                  workspaceId: LinearWorkspaceStore.primaryId, workspaceName: "Personal")
        let p2 = LinearWorkstream(id: "p2", name: "ENG-2 · Work", state: "started", url: "", team: "ENG", milestones: [],
                                  workspaceId: "ws-work", workspaceName: "Acme Work")

        // All workspaces: both ENG teams appear as distinct groups; folding primary ENG does not fold work ENG.
        let all = ProjectList.groups(projects: [p1, p2], teams: [t1, t2], statuses: [.active], query: "", folded: ["ENG"])
        XCTAssertEqual(all.groups.count, 2)
        XCTAssertEqual(all.groups[0].workspaceId, LinearWorkspaceStore.primaryId)
        XCTAssertEqual(all.groups[0].name, "Core")
        XCTAssertTrue(all.groups[0].folded)
        XCTAssertEqual(all.groups[1].workspaceId, "ws-work")
        XCTAssertEqual(all.groups[1].name, "Platform")
        XCTAssertFalse(all.groups[1].folded)
        XCTAssertEqual(all.groups[1].foldKey, "ws-work::ENG")

        // Filtered to secondary workspace only:
        let workOnly = ProjectList.groups(projects: [p1, p2], teams: [t1, t2], statuses: [.active], query: "", folded: [], workspaceId: "ws-work")
        XCTAssertEqual(workOnly.groups.count, 1)
        XCTAssertEqual(workOnly.groups[0].projects.map(\.id), ["p2"])

        // Workspace counts:
        let wsCounts = ProjectList.workspaceCounts([p1, p2], query: "")
        XCTAssertEqual(wsCounts.count, 2)
        XCTAssertEqual(wsCounts[0].id, LinearWorkspaceStore.primaryId)
        XCTAssertEqual(wsCounts[0].count, 1)
        XCTAssertEqual(wsCounts[1].id, "ws-work")
        XCTAssertEqual(wsCounts[1].count, 1)
    }

    func testHiddenTeamsSupportsWorkspaceScopedKeys() {
        var m = LinearMapping.standard
        m.setTeam("ws-work::ENG", shown: false)
        let p1 = LinearWorkstream(id: "p1", name: "ENG-1 · Personal", state: "started", url: "", team: "ENG", milestones: [],
                                  workspaceId: LinearWorkspaceStore.primaryId, workspaceName: "Personal")
        let p2 = LinearWorkstream(id: "p2", name: "ENG-2 · Work", state: "started", url: "", team: "ENG", milestones: [],
                                  workspaceId: "ws-work", workspaceName: "Acme Work")
        let visible = m.visible([p1, p2])
        XCTAssertEqual(visible.map(\.id), ["p1"])
    }
}
