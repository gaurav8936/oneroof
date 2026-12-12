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

// LAB-3096 · the Atlas admin: an http-upload target on Veylan Atlas with `space:` caches the person's workspaces (each
// with its deployment targets and what they run) and the lab-template catalog in its state (`atlas`); the view picks a
// workspace → a target (or a new one) → a template and runs `roof ship atlas deploy …`.

/// A deployment target inside an Atlas workspace: one lab.
public struct AtlasTargetRow: Equatable, Sendable, Identifiable {
    public var name: String
    public var title: String
    public var templateId: String?
    public var templateTitle: String?
    public var version: String?
    public var revision: String?
    public var id: String { name }
    /// "Sales proposals 1.0.0 · v-0123456789ab", or "nothing deployed".
    public var running: String {
        guard version != nil || revision != nil else { return "nothing deployed" }
        return [templateTitle ?? (templateId == nil ? "custom" : templateId!), version, revision].compactMap { $0 }.joined(separator: " · ")
    }
}

/// An Atlas workspace ("Labs", "Dev", "Prod") and its targets.
public struct AtlasSpaceRow: Equatable, Sendable, Identifiable {
    public var name: String
    public var title: String
    public var targets: [AtlasTargetRow]
    public var id: String { name }
}

/// A lab template in the catalog.
public struct AtlasTemplateRow: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var version: String?
}

/// What `roof ship atlas` last read for a target.
public struct AtlasView: Equatable, Sendable {
    public var spaces: [AtlasSpaceRow]
    public var templates: [AtlasTemplateRow]
    public var admin: Bool
    public var error: String?
    public var readAt: String?
    public init(spaces: [AtlasSpaceRow] = [], templates: [AtlasTemplateRow] = [], admin: Bool = false, error: String? = nil, readAt: String? = nil) {
        self.spaces = spaces; self.templates = templates; self.admin = admin; self.error = error; self.readAt = readAt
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
    /// LAB-3096 · the Atlas admin: the default workspace (`space:`) and what `roof ship atlas` last read.
    public var space: String? = nil
    public var atlas: AtlasView? = nil

    public var lastRollout: ShipTargetRollout? { rollouts.first }
    public var healthWord: String { healthy == nil ? "not read" : healthy! ? "healthy" : "not healthy" }
}

public enum ShipTargets {
    public static let kinds: [String: String] = [
        "gitops-argo": "Kubernetes + Argo CD through GitOps: package → PR in the app repo → merge → ship command → health",
        "http-upload": "A workspace server over HTTP: package → upload to a named workspace → health (no PR, no image build)",
        "engine-direct": "A routing-lab engine reached directly (e.g. on this Mac): package → install into an engine workspace → health",
    ]

    /// The `atlas` object in a target's state (LAB-3096), or nil when `roof ship atlas` never read it.
    public static func atlas(_ v: JSONValue?) -> AtlasView? {
        guard let v, v.object != nil else { return nil }
        let spaces = (v["workspaces"]?.array ?? []).compactMap { w -> AtlasSpaceRow? in
            guard let name = w["name"]?.string else { return nil }
            let targets = (w["targets"]?.array ?? []).compactMap { t -> AtlasTargetRow? in
                guard let tn = t["name"]?.string else { return nil }
                let cur = t["current"]
                return AtlasTargetRow(name: tn, title: t["title"]?.string ?? tn, templateId: t["template"]?["id"]?.string,
                                      templateTitle: t["template"]?["title"]?.string, version: cur?["package"]?["version"]?.string,
                                      revision: cur?["revision"]?.string)
            }
            return AtlasSpaceRow(name: name, title: w["title"]?.string ?? name, targets: targets)
        }
        let templates = (v["templates"]?.array ?? []).compactMap { t -> AtlasTemplateRow? in
            guard let id = t["id"]?.string else { return nil }
            return AtlasTemplateRow(id: id, title: t["title"]?.string ?? id, version: t["version"]?.string)
        }
        return AtlasView(spaces: spaces, templates: templates, admin: v["admin"]?.bool ?? false,
                         error: v["error"]?.string, readAt: v["read_at"]?.string)
    }

    /// A shell word, quoted only when it needs to be.
    public static func shq(_ s: String) -> String {
        s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_./@".contains($0)) } && !s.isEmpty
            ? s : "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// `roof ship atlas deploy …`: a lab template into a target in a workspace (`create` makes the target first).
    public static func atlasDeployCommand(target: String, space: String, to: String, template: String,
                                          create: Bool = false, title: String? = nil) -> String {
        var c = "roof ship atlas deploy --target \(shq(target)) --space \(shq(space)) --to \(shq(to)) --template \(shq(template))"
        if create { c += " --create" }
        if let title, !title.isEmpty { c += " --title \(shq(title))" }
        return c
    }

    /// Any other `roof ship atlas` command for a target (list, create-workspace <title>, run …).
    public static func atlasCommand(target: String, _ args: [String]) -> String {
        (["roof ship atlas"] + args.map(shq) + ["--target", shq(target)]).joined(separator: " ")
    }

    /// A target name from a title, as Atlas derives one ("Sales East" → "sales-east"); nil when nothing is left.
    public static func slug(_ s: String) -> String? {
        var out = ""; var dash = false
        for ch in s.lowercased() {
            if ch.isASCII && (ch.isLetter || ch.isNumber) { out.append(ch); dash = false }
            else if !dash && !out.isEmpty { out.append("-"); dash = true }
        }
        while out.hasSuffix("-") { out.removeLast() }
        let r = String(out.prefix(39))
        return r.count >= 2 ? r : nil
    }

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
                                 workspaces: workspaces(st?["workspaces"]), workspacesError: st?["workspaces_error"]?.string,
                                 space: e["space"]?.string, atlas: atlas(st?["atlas"]))
        }
    }

    /// The targets that serve a project (by its id or folder name).
    public static func serving(_ project: String, in rows: [ShipTargetRow]) -> [ShipTargetRow] {
        rows.filter { $0.serves.contains(project) }
    }
}
