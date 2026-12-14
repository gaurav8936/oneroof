import Foundation

/// Additional Linear workspace configuration stored beside the primary key (`~/.config/oneroof/linear-workspaces.json`).
/// Never bundled with the app; each workspace keeps its own API key file (mode 0600) or points to an existing key file.
public struct LinearWorkspaceConfig: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var keyPath: String
    public var enabled: Bool

    public init(id: String = UUID().uuidString.lowercased(), name: String, keyPath: String, enabled: Bool = true) {
        self.id = id
        self.name = name
        self.keyPath = keyPath
        self.enabled = enabled
    }
}

/// Persistence and key helpers for additional Linear workspaces.
public enum LinearWorkspaceStore {
    public static let primaryId = "primary"

    public static var configPath: String { NSHomeDirectory() + "/.config/oneroof/linear-workspaces.json" }
    public static var keysDir: String { NSHomeDirectory() + "/.config/oneroof/linear-workspaces" }

    /// Load configured additional workspaces; returns empty array if none are configured or unreadable.
    public static func load(path: String = configPath) -> [LinearWorkspaceConfig] {
        guard let data = FileManager.default.contents(atPath: path),
              let list = try? JSONDecoder().decode([LinearWorkspaceConfig].self, from: data) else {
            return []
        }
        return list
    }

    /// Persist additional workspace configs (folder 0700, file 0600).
    public static func save(_ list: [LinearWorkspaceConfig], to path: String = configPath) throws {
        let fm = FileManager.default
        let dir = (path as NSString).deletingLastPathComponent
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try enc.encode(list)
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
    }

    /// Save a raw API key for workspace `id` into `<dir>/<sanitized-id>.key` with mode 0600 and return the path.
    public static func saveKey(_ key: String, id: String, dir: String = keysDir) throws -> String {
        let safeId = id.lowercased().map { ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") ? $0 : "-" }
        let stem = String(safeId).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let file = dir + "/" + (stem.isEmpty ? UUID().uuidString.lowercased() : stem) + ".key"
        try LinearClient.saveKey(key, to: file)
        return file
    }

    /// Remove a managed key file if it resides inside `dir`. External user key files are never deleted.
    public static func removeKeyIfManaged(_ keyPath: String, dir: String = keysDir) {
        let expanded = (keyPath as NSString).expandingTildeInPath
        let stdKey = (expanded as NSString).standardizingPath
        let stdDir = ((dir as NSString).expandingTildeInPath as NSString).standardizingPath
        let prefix = stdDir.hasSuffix("/") ? stdDir : stdDir + "/"
        if stdKey.hasPrefix(prefix) {
            try? FileManager.default.removeItem(atPath: stdKey)
        }
    }

    /// Read a Linear API key from `path` (supports `~` expansion, bare single-line keys, or `KEY=lin_api_...` files).
    public static func readKey(from path: String) -> String? {
        let expanded = (path as NSString).expandingTildeInPath
        guard let raw = try? String(contentsOfFile: expanded, encoding: .utf8) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("\n") && !trimmed.contains(" ") && !trimmed.contains("=") {
            return trimmed
        }
        // Extract a `lin_api_...` token from multi-line or key=value env/txt files.
        for line in trimmed.split(whereSeparator: \.isNewline) {
            let s = line.trimmingCharacters(in: .whitespaces)
            if s.isEmpty || s.hasPrefix("#") { continue }
            for token in s.replacingOccurrences(of: "=", with: " ").split(whereSeparator: \.isWhitespace) {
                let cleaned = String(token).trimmingCharacters(in: CharacterSet(charactersIn: "\"'`;,"))
                if cleaned.hasPrefix("lin_api_") { return cleaned }
            }
        }
        // Fallback: first non-comment, non-empty line.
        for line in trimmed.split(whereSeparator: \.isNewline) {
            let s = line.trimmingCharacters(in: .whitespaces)
            if !s.isEmpty && !s.hasPrefix("#") { return s }
        }
        return nil
    }
}

/// Aggregated result from fetching workstreams and teams across one or more Linear workspaces.
public struct LinearFetchResult: Equatable, Sendable {
    public var workstreams: [LinearWorkstream]
    public var teams: [LinearTeamRef]
    public var workspaceNames: [String: String]
    public var errors: [String]

    public init(workstreams: [LinearWorkstream] = [], teams: [LinearTeamRef] = [],
                workspaceNames: [String: String] = [:], errors: [String] = []) {
        self.workstreams = workstreams
        self.teams = teams
        self.workspaceNames = workspaceNames
        self.errors = errors
    }
}

/// Multi-workspace coordinator over `[LinearClient]` (primary + additional connected workspaces).
public enum LinearHub {
    /// Build enabled clients for additional configured workspaces.
    public static func clients(from configs: [LinearWorkspaceConfig], mapping: LinearMapping) -> [String: LinearClient] {
        var out: [String: LinearClient] = [:]
        for cfg in configs where cfg.enabled {
            let key = LinearWorkspaceStore.readKey(from: cfg.keyPath)
            let c = LinearClient(key: key, mapping: mapping, workspaceId: cfg.id, workspaceName: cfg.name)
            if c.hasKey { out[cfg.id] = c }
        }
        return out
    }

    /// Fetch workstreams and teams across all provided connected clients in parallel, tolerating partial failures.
    /// When only one client is provided and fails, `errors` contains its error and `workstreams` is empty.
    public static func fetchAll(clients: [LinearClient]) -> LinearFetchResult {
        let active = clients.filter(\.hasKey)
        guard !active.isEmpty else { return LinearFetchResult() }

        let lock = NSLock()
        let group = DispatchGroup()
        var allWorkstreams: [LinearWorkstream] = []
        var allTeams: [LinearTeamRef] = []
        var names: [String: String] = [:]
        var errors: [String] = []

        for client in active {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                defer { group.leave() }
                let wsId = client.workspaceId
                var wsName = client.workspaceName
                if wsName.isEmpty, let org = try? client.organizationName(), !org.isEmpty {
                    wsName = org
                }
                do {
                    var ws = try client.workstreams()
                    var teams = (try? client.teams()) ?? []
                    for i in ws.indices {
                        ws[i].workspaceId = wsId
                        ws[i].workspaceName = wsName
                    }
                    for i in teams.indices {
                        teams[i].workspaceId = wsId
                        teams[i].workspaceName = wsName
                    }
                    lock.lock()
                    allWorkstreams.append(contentsOf: ws)
                    allTeams.append(contentsOf: teams)
                    if !wsName.isEmpty { names[wsId] = wsName }
                    lock.unlock()
                } catch {
                    let label = wsName.isEmpty ? wsId : wsName
                    lock.lock()
                    errors.append(active.count > 1 ? "\(label): \(error)" : "\(error)")
                    if !wsName.isEmpty { names[wsId] = wsName }
                    lock.unlock()
                }
            }
        }
        group.wait()

        var seenWs = Set<String>()
        let dedupedWs = allWorkstreams.filter { seenWs.insert($0.id).inserted }.sorted { $0.name < $1.name }

        var seenTeams = Set<String>()
        let dedupedTeams = allTeams.filter {
            let k = $0.id.isEmpty ? "\($0.workspaceId)::\($0.key)" : $0.id
            return seenTeams.insert(k).inserted
        }.sorted {
            if $0.workspaceName != $1.workspaceName {
                if $0.workspaceId == LinearWorkspaceStore.primaryId { return true }
                if $1.workspaceId == LinearWorkspaceStore.primaryId { return false }
                return $0.workspaceName.localizedCaseInsensitiveCompare($1.workspaceName) == .orderedAscending
            }
            return $0.key < $1.key
        }

        return LinearFetchResult(workstreams: dedupedWs, teams: dedupedTeams, workspaceNames: names, errors: errors)
    }
}
