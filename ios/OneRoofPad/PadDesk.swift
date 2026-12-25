import Foundation

// LAB-ONEROOF-IPAD v2 · the helper's desk routes (bridge 0.11.0, bridge/desk.py): Home, the Inbox's loop items and
// Decided, Projects (Linear through the Mac's key) and an issue's state. An older helper answers 404: the page says
// which helper it needs instead of failing.

struct HomeBrief: Codable, Hashable, Identifiable {
    let id: String
    let name: String?
    let label: String?
    let caption: String?
    let seat: String?
    let status: String?
    let workstream: String?
    let isShell: Bool?
    var title: String { name ?? label ?? id }
}

struct HomeStory: Codable, Hashable {
    let kind: String
    let title: String
    let detail: String
    let place: String
}

struct HomeLoops: Codable, Hashable {
    struct Failed: Codable, Hashable { let loop: String; let started: String; let summary: String }
    let total: Int
    let failed: Int
    let ok: Int
    let spend: Double
    let failedLoops: [Failed]
    let ledger: Bool
}

struct HomeMac: Codable, Hashable {
    let memoryFreePercent: Int?
    let swapUsedMB: Int?
    let swapTotalMB: Int?
    let diskFreeGB: Double?
    let diskTotalGB: Double?
}

struct HomeCounts: Codable, Hashable {
    let needsYou: Int
    let working: Int
    let live: Int
    let terminals: Int
    let finished: Int
}

struct HomePage: Codable, Hashable {
    let generated: Int
    let lead: HomeStory
    let stories: [HomeStory]
    let counts: HomeCounts
    let needsYou: [HomeBrief]
    let working: [HomeBrief]
    let finished: [HomeBrief]
    let loops: HomeLoops
    let mac: HomeMac
    // ONR-94 · optional on older helpers
    var seats: [DeskSeat]?
    var flash: DeskDigest?
}

struct LoopItem: Codable, Hashable, Identifiable {
    let id: Int
    let loop: String
    let kind: String
    let link: String?
    let title: String
    let created: String?
    let detail: String?
    let status: String?
    let by: String?
    let at: String?
}

struct LoopItems: Codable {
    let items: [LoopItem]
    let ledger: Bool
    var alerts: [DeskAlert]? // ONR-94
    var sessions: [DeskDecision]?
}

struct RoadIssue: Codable, Hashable, Identifiable {
    let key: String
    let title: String
    let url: String?
    let priority: Int?
    let status: String?
    let statusType: String?
    let labels: [String]?
    let assignee: String?
    var id: String { key }
}

struct RoadMilestone: Codable, Hashable, Identifiable {
    let id: String?
    let name: String
    let progress: Int?
    let target: String?
    let issues: [RoadIssue]
    var stableId: String { id ?? "none" }
}

struct RoadProject: Codable, Hashable, Identifiable {
    let id: String
    let code: String
    let name: String
    let url: String?
    let status: String?
    let statusType: String?
    let health: String?
    let progress: Int
    let target: String?
    let updated: String?
    let lead: String?
    let teams: [String]
    var milestones: [RoadMilestone]?
    /// The part after "CODE · ".
    var title: String { name.components(separatedBy: " · ").dropFirst().joined(separator: " · ").nilIfEmpty ?? name }
}

struct RoadTeam: Codable, Hashable, Identifiable {
    let key: String
    let name: String
    let projects: [RoadProject]
    var workspace: String?  // ONR-97
    var workspaceName: String?
    var id: String { selection(key) }
}

struct Roadmap: Codable { let teams: [RoadTeam]; let linear: Bool?; let message: String? }
struct IssueStates: Codable { let key: String; let states: [String] }
struct IssueStateChange: Codable { let key: String; let status: String }

extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }

/// What the iPad says when the Mac's helper is older than the route it needs.
enum DeskError {
    static let helperNeeded = "0.11.0"
    static func explain(_ error: Error) -> String {
        let m = error.localizedDescription
        if m.contains("404") || m.lowercased().contains("not found") {
            return "This needs One Roof's helper \(helperNeeded) on your Mac (bridge/install.sh). The Mac has an older one."
        }
        return m
    }
}

extension BridgeClient {
    func home() async throws -> HomePage { try await request("GET", "/api/home") }
    func loopItems() async throws -> LoopItems { try await request("GET", "/api/inbox/loops") }
    func decided(days: Int = 7) async throws -> LoopItems { try await request("GET", "/api/decided?days=\(days)") }
    func roadmap(team: String? = nil) async throws -> Roadmap {
        try await request("GET", "/api/roadmap" + (team.map { "?team=\($0)" } ?? ""))
    }
    func project(_ code: String, workspace: String = "primary") async throws -> RoadProject {
        try await request("GET", "/api/roadmap/\(code.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? code)?workspace=\(workspace)")
    }
    func states(_ key: String, workspace: String = "primary") async throws -> IssueStates { try await request("GET", "/api/issues/\(key)/states?workspace=\(workspace)") }
    func setState(_ key: String, _ state: String, workspace: String = "primary") async throws -> IssueStateChange {
        try await request("POST", "/api/issues/\(key)/state?workspace=\(workspace)", body: ["state": state])
    }
}
