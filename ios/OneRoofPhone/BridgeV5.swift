import Foundation

// Bridge 0.5.0 (LAB-ONEROOF-IPHONE): alerts, questions, changes, search, context, preview, the conversation map and
// image attach. Every call is optional on the phone: an older bridge answers 404 and the feature stays hidden.

struct Question: Codable, Equatable {
    struct Choice: Codable, Equatable, Hashable {
        let label: String
        let text: String?
        let key: String?
        let safe: Bool?
    }
    let text: String
    let choices: [Choice]
    /// LAB-2778 (helper 0.8.0+): the question involves a risky command (rm -rf, push --force, sudo, curl | sh …).
    var risky: Bool?
    /// ONR-16/20 (helper 0.19+): a typed card from roofd's ask queue (Files · Shell · Send · Spend · Account); 0.20.0 adds
    /// its title, why and detail (ONR-73 G-04).
    var card: Card?
    struct Card: Codable, Equatable {
        let kind: String
        var seq: Int?
        var source: String?
        var title: String?
        var why: String?
        var detail: String?
    }

    /// The Mac's flag, or the phone's own check of the question text for an older helper.
    var isRisky: Bool { risky ?? CleanCommand.isRisky(text) }

    static func isNo(_ c: Choice) -> Bool {
        let l = c.label.lowercased()
        return c.key == "escape" || l.hasPrefix("no") || l.contains("deny")
    }

    /// Face ID first: any answer the Mac marks unsafe, and any yes to a risky question.
    func needsFaceID(_ c: Choice) -> Bool { c.safe == false || (isRisky && !Self.isNo(c)) }
}

struct Changes: Codable {
    struct File: Codable, Hashable, Identifiable {
        let path: String
        let status: String
        let added: Int?
        let removed: Int?
        var id: String { path }
    }
    let repo: String?
    let branch: String?
    let files: [File]
}

struct FileDiff: Codable {
    let path: String
    let diff: String
    let binary: Bool?
    let truncated: Bool?
}

struct SearchHit: Codable, Hashable {
    let `where`: String
    let snippet: String
}

struct Ticket: Codable, Hashable, Identifiable {
    let key: String
    let title: String
    let status: String?
    let project: String?
    let url: String?
    var workspace: String?  // ONR-97
    var workspaceName: String?
    var id: String { (workspace ?? "primary") + "|" + key }
    var displayKey: String { key + (workspaceName.map { " (\($0))" } ?? "") }
}

struct SessionContext: Codable {
    let workstream: String?
    let tickets: [Ticket]
}

struct Port: Codable, Hashable, Identifiable {
    let port: Int
    let command: String?
    var id: Int { port }
}

struct Timeline: Codable, Equatable {
    struct Step: Codable, Equatable, Hashable, Identifiable {
        let id: String
        let kind: String
        let title: String
        let at: Double?
        let ok: Bool?
    }
    struct Milestone: Codable, Equatable, Hashable, Identifiable {
        let id: String
        let kind: String
        let title: String
        let at: Double?
        let seconds: Double?
        var steps: [Step]
    }
    let agent: String?
    let started: Double?
    let elapsed: Double?
    let turns: Int?
    let steps: Int?
    var milestones: [Milestone]
}

struct StepDetail: Codable, Identifiable {
    let id: String
    let kind: String
    let title: String
    let at: Double?
    let text: String
}

struct PushState: Codable {
    let enabled: Bool
    let reason: String?
    let devices: Int?
    /// LAB-2807 (helper 0.9.0+): "mac" (signed by the Mac's own key) or "relay" (sealed, through the alert server).
    var via: String?
}

struct Attached: Codable {
    let path: String
    let bytes: Int?
}

extension BridgeClient {
    private struct OKv5: Codable { let ok: Bool? }
    private struct SearchList: Decodable {
        struct Row: Decodable { let hit: SearchHit? }
        let results: [RemoteSession]
        let hits: [SearchHit?]
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: K.self)
            results = try c.decode([RemoteSession].self, forKey: .results)
            hits = (try? c.decode([Row].self, forKey: .results).map(\.hit)) ?? []
        }
        enum K: String, CodingKey { case results }
    }
    private struct IssueList: Codable { let issues: [Ticket] }
    private struct PreviewURL: Codable { let url: String }

    func register(device token: String, sandbox: Bool, liveActivityToken: String? = nil, needsYou: Bool, finished: Bool, files: Bool = true) async throws {
        var body: [String: Any] = ["token": token, "env": sandbox ? "sandbox" : "production", "name": "iPhone",
                                   "kinds": ["needsYou": needsYou, "finished": finished, "file": files]]
        if let liveActivityToken { body["liveActivityToken"] = liveActivityToken }
        let _: OKv5 = try await request("POST", "/api/devices", body: body)
    }
    func pushState() async throws -> PushState { try await request("GET", "/api/push") }

    func question(_ id: String) async throws -> Question { try await request("GET", "/api/sessions/\(id)/question") }
    func answer(_ id: String, _ c: Question.Choice) async throws { try await send(id, text: c.text ?? "", key: c.key, answer: true) }

    func changes(_ id: String) async throws -> Changes { try await request("GET", "/api/sessions/\(id)/changes") }
    func diff(_ id: String, path: String) async throws -> FileDiff {
        let q = path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(["&", "=", "+"])) ?? path
        return try await request("GET", "/api/sessions/\(id)/changes/file?path=\(q)")
    }

    func search(_ q: String) async throws -> [(RemoteSession, SearchHit?)] {
        let e = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(["&", "=", "+"])) ?? q
        let l: SearchList = try await request("GET", "/api/search?q=\(e)")
        return l.results.enumerated().map { ($0.element, $0.offset < l.hits.count ? l.hits[$0.offset] : nil) }
    }

    func context(_ id: String) async throws -> SessionContext { try await request("GET", "/api/sessions/\(id)/context") }
    func issues(project: String?, query: String) async throws -> [Ticket] {
        var items = [URLQueryItem(name: "q", value: query)]
        if let project, !project.isEmpty { items.append(URLQueryItem(name: "project", value: project)) }
        var c = URLComponents()
        c.queryItems = items
        return try await (request("GET", "/api/issues?\(c.percentEncodedQuery ?? "")") as IssueList).issues
    }
    func start(seat: String?, agent: String, cwd: String, prompt: String, label: String, issue: String?, workspace: String? = nil, modelName: String = "") async throws -> RemoteSession {
        var body: [String: Any] = ["agent": agent, "cwd": cwd, "prompt": prompt, "label": label]
        if let seat { body["seat"] = seat }
        if let issue { body["issue"] = issue }
        if let workspace { body["workspace"] = workspace }
        if !modelName.isEmpty { body["model"] = modelName }
        return try await request("POST", "/api/sessions", body: body)
    }

    func ports(_ id: String) async throws -> [Port] { try await request("GET", "/api/sessions/\(id)/ports") }
    func preview(port: Int) async throws -> URL? {
        let p: PreviewURL = try await request("POST", "/api/preview", body: ["port": port])
        return URL(string: p.url)
    }

    func timeline(_ id: String, since: String? = nil) async throws -> Timeline {
        try await request("GET", "/api/sessions/\(id)/timeline" + (since.map { "?since=\($0)" } ?? ""))
    }
    func step(_ id: String, _ step: String) async throws -> StepDetail {
        try await request("GET", "/api/sessions/\(id)/timeline/steps/\(step)")
    }

    /// Sends one image to the Mac (LAB-2682). The bridge saves it with the Mac app's pasted images and, with `type`,
    /// types its path into the session (no Enter).
    func attach(_ id: String, data: Data, mime: String, type: Bool) async throws -> Attached {
        try await request("POST", "/api/sessions/\(id)/attach" + (type ? "?type=1" : ""), data: data, contentType: mime)
    }
}
