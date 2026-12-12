import Foundation

// LAB-3019 · Ship › Targets. A target is where a package is deployed: a generic kind One Roof knows (`gitops-argo`:
// package → PR in the app repo → merge → ship command → health) plus an adapter config that lives with the system it
// deploys to. `roof ship` (app/Resources/ship/ship.py) is the contract: it registers targets, builds packages, deploys,
// rolls back and reads health, and keeps its state in ~/.config/oneroof/ship/. This file only reads that state, so the
// Ship › Targets view shows each target's version, health and last rollout. The app never deploys by itself.
// LAB-3082: kind `http-upload` publishes to a named workspace on a workspace server; `roof ship` caches the server's
// workspaces in the target's state (`workspaces`, best effort), and this file decodes them.

/// One workspace on an http-upload target's server, as `roof ship` last read it (GET /workspaces).
public struct ShipTargetWorkspace: Equatable, Sendable, Identifiable {
    public var name: String
    public var createdAt: String?
    public var revision: String?
    public var packageId: String?
    public var version: String?
    public var hash: String?
    public var versions: Int

    public var id: String { name }
    /// "1.1.0 · sha256:0123456789ab · rev2", or "empty" when nothing runs there yet.
    public var running: String {
        guard version != nil || revision != nil else { return "empty" }
        var s = version ?? "—"
        if let h = hash { s += " · \(h.prefix(19))" }
        if let r = revision { s += " · \(r)" }
        return s
    }
}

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
    /// LAB-3082 · http-upload: the default workspace, the server's workspaces and why they could not be read.
    public var workspace: String? = nil
    public var workspaces: [ShipTargetWorkspace] = []
    public var workspacesError: String? = nil

    public var lastRollout: ShipTargetRollout? { rollouts.first }
    public var healthWord: String { healthy == nil ? "not read" : healthy! ? "healthy" : "not healthy" }
}

public enum ShipTargets {
    public static let kinds: [String: String] = [
        "gitops-argo": "Kubernetes + Argo CD through GitOps: package → PR in the app repo → merge → ship command → health",
        "http-upload": "A workspace server over HTTP: package → upload to a named workspace → health (no PR, no image build)",
    ]

    /// The `workspaces` array (`roof ship targets --json`, or the target's state): GET /workspaces' shape.
    public static func workspaces(_ v: JSONValue?) -> [ShipTargetWorkspace] {
        (v?.array ?? []).compactMap { w in
            guard let name = w["name"]?.string else { return nil }
            let cur = w["current"]
            return ShipTargetWorkspace(name: name, createdAt: w["created_at"]?.string, revision: cur?["revision"]?.string,
                                       packageId: cur?["package"]?["id"]?.string, version: cur?["package"]?["version"]?.string,
                                       hash: cur?["package"]?["hash"]?.string, versions: Int(w["versions"]?.double ?? 0))
        }
    }

    /// The command that publishes a project to a target (and, for http-upload, a workspace), quoted for a shell.
    public static func deployCommand(project: String, target: String, workspace: String? = nil) -> String {
        func q(_ s: String) -> String { s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_./@".contains($0)) } ? s : "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        var c = "roof ship deploy \(q(project)) --target \(q(target))"
        if let w = workspace { c += " --workspace \(q(w))" }
        return c
    }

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
                                 rollouts: Array(rollouts),
                                 workspace: e["workspace"]?.string ?? h?["workspace"]?.string,
                                 workspaces: workspaces(st?["workspaces"]), workspacesError: st?["workspaces_error"]?.string)
        }
    }

    /// The targets that serve a project (by its id or folder name).
    public static func serving(_ project: String, in rows: [ShipTargetRow]) -> [ShipTargetRow] {
        rows.filter { $0.serves.contains(project) }
    }
}
