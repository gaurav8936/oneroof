import Foundation

// LAB-3019 · Ship › Targets. A target is where a package is deployed: a generic kind One Roof knows (`gitops-argo`:
// package → PR in the app repo → merge → ship command → health) plus an adapter config that lives with the system it
// deploys to. `roof ship` (app/Resources/ship/ship.py) is the contract: it registers targets, builds packages, deploys,
// rolls back and reads health, and keeps its state in ~/.config/oneroof/ship/. This file only reads that state, so the
// Ship › Targets view shows each target's version, health and last rollout. The app never deploys by itself.

public struct ShipTargetRollout: Equatable, Sendable, Identifiable {
    public var id: String
    public var kind: String          // deploy · rollback · move · redeploy
    public var at: String
    public var status: String        // healthy · unhealthy · ship-failed · rollback-failed
    public var version: String?
    public var hash: String?
    public var revision: String?
    public var pr: String?

    public var line: String {
        var s = "\(kind) \(version ?? "—") → \(status)"
        if let r = revision { s += " · \(r.prefix(7))" }
        if let p = pr { s += " · PR #\(p)" }
        return s
    }
}

public struct ShipTargetRow: Equatable, Sendable, Identifiable {
    public var id: String
    public var kind: String
    public var title: String
    public var serves: [String]
    public var config: String
    public var version: String?
    public var hash: String?
    public var healthy: Bool?
    public var healthDetail: String?
    public var healthReadAt: String?
    public var revision: String?
    public var playbooks: [String]
    public var rollouts: [ShipTargetRollout]

    public var lastRollout: ShipTargetRollout? { rollouts.first }
    public var healthWord: String { healthy == nil ? "not read" : healthy! ? "healthy" : "not healthy" }
}

public enum ShipTargets {
    public static let kinds: [String: String] = [
        "gitops-argo": "Kubernetes + Argo CD through GitOps: package → PR in the app repo → merge → ship command → health",
    ]

    /// `ONEROOF_SHIP_HOME`, else `$XDG_CONFIG_HOME/oneroof/ship`, else `~/.config/oneroof/ship` (as `roof ship`).
    public static func home(env: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let h = env["ONEROOF_SHIP_HOME"], !h.isEmpty { return h }
        let base = env["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? (NSHomeDirectory() as NSString).appendingPathComponent(".config")
        return ((base as NSString).appendingPathComponent("oneroof") as NSString).appendingPathComponent("ship")
    }

    static func json(_ path: String) -> JSONValue? {
        guard let d = FileManager.default.contents(atPath: path) else { return nil }
        return try? JSONValue(data: d)
    }

    /// Every registered target with its last health reading and its rollouts, newest first.
    public static func load(home: String = home()) -> [ShipTargetRow] {
        let reg = json((home as NSString).appendingPathComponent("targets.json"))
        let targets = reg?["targets"]?.object ?? [:]
        return targets.keys.sorted().map { id in
            let e = targets[id] ?? .null
            let st = json(((home as NSString).appendingPathComponent("state") as NSString).appendingPathComponent("\(id).json"))
            let h = st?["health"]
            let rollouts = (st?["rollouts"]?.array ?? []).reversed().map { r in
                ShipTargetRollout(id: r["id"]?.string ?? "?", kind: r["kind"]?.string ?? "deploy", at: r["at"]?.string ?? "",
                                  status: r["status"]?.string ?? "?", version: r["package"]?["version"]?.string,
                                  hash: r["package"]?["hash"]?.string, revision: r["revision"]?.string, pr: r["pr"]?.string)
            }
            return ShipTargetRow(id: id, kind: e["kind"]?.string ?? "?", title: e["title"]?.string ?? id,
                                 serves: e["serves"]?.array.compactMap(\.string) ?? [], config: e["config"]?.string ?? "",
                                 version: h?["package"]?["version"]?.string, hash: h?["package"]?["hash"]?.string,
                                 healthy: h?["healthy"]?.bool, healthDetail: h?["detail"]?.string, healthReadAt: h?["read_at"]?.string,
                                 revision: h?["revision"]?.string, playbooks: h?["playbooks"]?.array.compactMap(\.string) ?? [],
                                 rollouts: Array(rollouts))
        }
    }

    /// The targets that serve a project (by its id or folder name).
    public static func serving(_ project: String, in rows: [ShipTargetRow]) -> [ShipTargetRow] {
        rows.filter { $0.serves.contains(project) }
    }
}
