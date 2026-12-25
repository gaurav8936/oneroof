import Foundation

// ONR-131 (owner 2026-12-17: "mix and match any model from any source, open source or closed") · companions and helpers
// may be any coding model: the subscription agents, and open-weight models run through OpenCode on a hosted provider
// (Fireworks, Together AI, OpenRouter). The models offered are New Session's Open-Weight list (`HostedModel.verified`).
//
// A lead on OpenCode still goes through the supervised hosted launcher (HostedConnections.swift). A companion or helper
// on OpenCode runs OpenCode directly, inside two fences:
//   1. OpenCode's own permission config (inline, the highest-precedence config source, so a repository's opencode.json
//      cannot loosen it), on a One Roof agent "oneroof": web tools off, its own subagents off; a companion's shell is
//      limited to read-only commands;
//   2. a macOS write fence (sandbox-exec): writes only in the role's folders (companion: its scratch + verdict folders;
//      helper: its worktree), OpenCode's private home and temp. Reads are not limited; the network stays on (OpenCode
//      needs it to reach the model).
// The provider key is read from the saved connection's key file by the launch shell and handed to OpenCode in its
// environment: never in argv, never in the session record (only the file's path is).

/// Open-weight models as companions and helpers name them: OpenCode's "provider/model" form.
public enum OpenWeightModels {
    /// OpenCode's provider id for a hosted provider.
    public static func openCodeProvider(_ p: HostedProvider) -> String {
        switch p { case .fireworks: return "fireworks-ai"; case .together: return "togetherai"; case .openrouter: return "openrouter" }
    }

    /// The variable OpenCode reads the provider's key from.
    public static func keyVariable(_ p: HostedProvider) -> String {
        switch p { case .fireworks: return "FIREWORKS_API_KEY"; case .together: return "TOGETHER_API_KEY"; case .openrouter: return "OPENROUTER_API_KEY" }
    }

    /// "fireworks-ai/accounts/fireworks/models/glm-5p3-flash" (what `opencode -m` takes).
    public static func spec(_ m: HostedModel) -> String { openCodeProvider(m.provider) + "/" + m.id }

    /// The models offered: New Session's Open-Weight list (verified, not left out), cheapest input first within a provider.
    public static var offered: [HostedModel] {
        HostedModel.verified.filter { HostedModel.notOffered[$0.id] == nil }
    }

    /// The verified model a spec names (nil: not one One Roof offers).
    public static func route(_ spec: String?) -> HostedModel? {
        guard let s = spec?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        return offered.first { self.spec($0) == s }
    }

    /// The model a companion or helper on OpenCode gets when none was picked: Fireworks' first verified model.
    public static var defaultSpec: String {
        (offered.first { $0.provider == .fireworks } ?? offered.first).map(spec) ?? ""
    }

    /// "GLM-5.3-Flash · Fireworks" for a spec; the spec itself when it is not offered.
    public static func label(_ spec: String?) -> String {
        guard let m = route(spec) else { return spec ?? "OpenCode" }
        return "\(m.displayName) · \(m.provider.displayName)"
    }
}

/// ONR-131 · one choice in a companion or helper picker: an agent, and for OpenCode the open-weight model.
public struct CrewPick: Hashable, Identifiable, Sendable {
    public var agent: AgentKind
    public var model: String?
    public init(agent: AgentKind, model: String? = nil) { self.agent = agent; self.model = model }
    public var id: String { agent.rawValue + "|" + (model ?? "") }
    public var title: String { agent == .opencode ? OpenWeightModels.label(model) : agent.displayName }
}

public struct CrewPickGroup: Equatable, Sendable {
    public var title: String
    public var picks: [CrewPick]
}

public enum CrewPicker {
    public static let subscriptions = "Subscriptions"
    public static let openWeight = "Open-weight"

    /// The picker's groups: "Subscriptions" (the switched-on subscription agents) and "Open-weight" (each offered model
    /// on OpenCode). Operators (Hermes), terminals and Goose are never offered (Goose has no fenced headless run yet).
    /// `excluded`: agents that may not be picked here (the lead's own, ones already checking each change).
    public static func groups(enabled: [AgentKind], excluded: Set<AgentKind> = [],
                              models: [HostedModel] = OpenWeightModels.offered, fencedCompanion: Bool = false) -> [CrewPickGroup] {
        // Claude review 2026-12-17 #4: under "No waiting" a companion must be an agent One Roof can fence (never Kimi).
        let canFence: (AgentKind) -> Bool = { a in
            !fencedCompanion || RoleProfile.companion(agent: a, leadTree: "/", scratch: "/", verdictFolder: "/").unavailable == nil
        }
        let subs = enabled.filter { $0.isCodingAgent && !$0.isHosted && !excluded.contains($0) && canFence($0) }.map { CrewPick(agent: $0) }
        let open = excluded.contains(.opencode) ? [] : models.map { CrewPick(agent: .opencode, model: OpenWeightModels.spec($0)) }
        return [CrewPickGroup(title: subscriptions, picks: subs), CrewPickGroup(title: openWeight, picks: open)].filter { !$0.picks.isEmpty }
    }
}

/// Where OpenCode and the provider keys are on this Mac (references only: paths, never key values).
public struct OpenCodeSetup: Codable, Equatable, Sendable {
    /// The pinned OpenCode executable (Settings › Seats & accounts › hosted runtime), else "opencode" on PATH.
    public var binary: String
    /// `HostedProvider.rawValue` → the saved connection's key file.
    public var keyFiles: [String: String]

    public init(binary: String = "opencode", keyFiles: [String: String] = [:]) {
        self.binary = binary; self.keyFiles = keyFiles
    }

    /// From Settings: the hosted runtime's OpenCode and the first saved connection's key file per provider.
    public static func from(connections: [HostedConnection], runtime: HostedRuntimeConfiguration?) -> OpenCodeSetup {
        var keys: [String: String] = [:]
        for c in connections where keys[c.provider.rawValue] == nil && !c.keyFile.isEmpty {
            keys[c.provider.rawValue] = Workspace.expand(c.keyFile)
        }
        let bin = runtime?.nativeExecutables["opencode"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? "opencode"
        return OpenCodeSetup(binary: bin, keyFiles: keys)
    }

    public func keyFile(for p: HostedProvider) -> String? { keyFiles[p.rawValue].flatMap { $0.isEmpty ? nil : $0 } }
}

/// A companion's direct OpenCode run, as the session record keeps it.
public struct OpenCodeRun: Codable, Equatable, Sendable {
    public var role: AgentRole
    public var model: String
    public var setup: OpenCodeSetup
    /// The tree it reads (the lead's); nil for a helper (its worktree is its work folder).
    public var readTree: String?
    /// The folders it may write besides OpenCode's private home and temp.
    public var writable: [String]

    public init(role: AgentRole, model: String, setup: OpenCodeSetup, readTree: String?, writable: [String]) {
        self.role = role; self.model = model; self.setup = setup; self.readTree = readTree; self.writable = writable
    }
}

public struct OpenCodeRefusal: Error, Equatable, CustomStringConvertible {
    public let description: String
    public init(_ d: String) { description = d }
}

public enum OpenCodeLauncher {
    /// The One Roof agent OpenCode runs as (its permission rules are the fence).
    public static let agentName = "oneroof"
    public static let sandbox = "/usr/bin/sandbox-exec"
    public static let shell = "/bin/sh"

    /// OpenCode's private homes and shared download cache (writable inside the fence).
    public static var homeBase: String { NSHomeDirectory() + "/Library/Application Support/One Roof/opencode" }

    /// Read-only shell commands a companion may run (the same list as a fenced Claude companion).
    /// Claude review 2026-12-17 #3: without `find`, whose `-exec`/`-delete` run or remove anything (OpenCode's pattern
    /// cannot tell); `rg --files` and `ls` cover listing.
    public static var readOnlyBash: [String] {
        RoleProfile.claudeReadOnlyBash.map { String($0.dropFirst("Bash(".count).dropLast()) }.filter { !$0.hasPrefix("find") }
    }

    // MARK: Config

    /// OpenCode's inline config for the role: the same permission rules at the top level and on the "oneroof" agent, so
    /// neither a repository's opencode.json nor an agent of its own can loosen them. Keys are written in this order (in
    /// OpenCode the last matching pattern wins: "*" first, the allowed commands after).
    public static func config(role: AgentRole) -> String {
        var p: [(String, JSON)] = [
            ("read", .s("allow")), ("glob", .s("allow")), ("grep", .s("allow")), ("list", .s("allow")), ("lsp", .s("allow")),
            ("todoread", .s("allow")), ("todowrite", .s("allow")), ("edit", .s("allow")),
        ]
        switch role {
        case .companion:
            // Reads the lead's tree (outside its scratch folder); the write fence keeps edits to its own folders.
            var bash: [(String, JSON)] = [("*", JSON.s("deny"))]
            for c in readOnlyBash { bash.append((c, JSON.s("allow"))) }
            p.append(("bash", JSON.o(bash)))
            p.append(("external_directory", .s("allow")))
        case .helper, .lead:
            // Claude review 2026-12-17 #3: a helper works in its worktree; it never pushes or reaches out over the
            // network itself (last matching pattern wins: "*" first, the refusals after).
            var bash: [(String, JSON)] = [("*", JSON.s("allow"))]
            for c in helperDeniedBash { bash.append((c, JSON.s("deny"))) }
            p.append(("bash", JSON.o(bash)))
            p.append(("external_directory", .s("deny")))
        }
        p += [("webfetch", .s("deny")), ("websearch", .s("deny")), ("codesearch", .s("deny")), ("task", .s("deny")),
              ("doom_loop", .s("deny"))]
        let perm = JSON.o(p)
        let agent = JSON.o([("mode", .s("primary")),
                            ("description", .s(role == .companion ? "One Roof companion: reads the change, writes only its own folders"
                                                                  : "One Roof helper: works only in its worktree")),
                            ("permission", perm)])
        return JSON.o([("$schema", .s("https://opencode.ai/config.json")), ("autoupdate", .b(false)), ("share", .s("disabled")),
                       ("permission", perm), ("agent", .o([(agentName, agent)]))]).render()
    }

    /// Shell commands a helper may never run (Claude review 2026-12-17 #3).
    public static let helperDeniedBash = ["git push*", "curl *", "wget *", "ssh *", "scp *", "sftp *", "rsync *", "nc *"]

    /// The macOS fence: everything is allowed except writing outside the `W<n>` folders, temp and devices, and
    /// (Claude review 2026-12-17 #3) reading the `R<n>` folders that hold credentials.
    public static func sandboxProfile(writableCount n: Int, protectedCount r: Int = 0) -> String {
        let mine = (0..<n).map { "(subpath (param \"W\($0)\"))" }.joined(separator: " ")
        let secret = (0..<r).map { "(subpath (param \"R\($0)\"))" }.joined(separator: " ")
        return """
        (version 1)
        (allow default)
        (deny file-write*)
        (allow file-write* \(mine) (subpath "/private/var/folders") (subpath "/private/tmp") (regex #"^/dev/"))
        """ + (r > 0 ? "\n(deny file-read* \(secret))" : "")
    }

    /// Folders an OpenCode crew member may not read: credentials and One Roof's private runtime (keys, connections,
    /// Evals keys), plus each saved key file's folder. A folder that holds one of the run's own folders is left out.
    public static func protectedReads(setup: OpenCodeSetup, fence: [String], home: String = NSHomeDirectory()) -> [String] {
        let support = home + "/Library/Application Support/One Roof"
        var out = [home + "/.ssh", home + "/.aws", home + "/.gnupg", home + "/.config/gh", home + "/Library/Keychains",
                   support + "/HostedRuntime/private", support + "/evals"]
        out += setup.keyFiles.values.filter { !$0.isEmpty }.map { ($0 as NSString).deletingLastPathComponent }
        var seen: [String] = []
        for p in out.map(realPath) where !seen.contains(p) && p.count > 1
            && !fence.contains(where: { $0 == p || $0.hasPrefix(p + "/") }) { seen.append(p) }
        return seen
    }

    /// The launch shell: reads the key file into the provider's variable, points OpenCode at its private home and inline
    /// config, then becomes OpenCode. $1 key file ("" = none) · $2 key variable · $3 config · $4 home · $5 cache.
    /// Claude review 2026-12-17 #3: this shell runs OUTSIDE the fence (it reads the key file, which the fence then hides),
    /// and becomes the fenced OpenCode: the rest of the arguments start with sandbox-exec.
    static let script = """
    if [ -n "$1" ]; then k=$(cat -- "$1") || { echo "One Roof: the provider key file cannot be read" >&2; exit 78; }; export "$2=$k"; fi
    mkdir -p "$4/config" "$4/data" "$4/state" "$5" || exit 73
    export OPENCODE_CONFIG_CONTENT="$3" XDG_CONFIG_HOME="$4/config" XDG_DATA_HOME="$4/data" XDG_STATE_HOME="$4/state" XDG_CACHE_HOME="$5"
    shift 5
    exec "$@"
    """

    /// A path with every existing part's links resolved (sandbox rules match real paths: /tmp is /private/tmp).
    static func realPath(_ p: String) -> String {
        let std = (Workspace.expand(p) as NSString).standardizingPath
        if FileManager.default.fileExists(atPath: std) { return URL(fileURLWithPath: std).resolvingSymlinksInPath().path }
        let parent = (std as NSString).deletingLastPathComponent
        guard parent != std, !parent.isEmpty else { return std }
        return (realPath(parent) as NSString).appendingPathComponent((std as NSString).lastPathComponent)
    }

    /// The full argv of one fenced OpenCode run.
    /// - `home`: this run's private OpenCode home (under `homeBase`, or any folder the caller gives).
    /// - `task`: a helper's task (`opencode run`); nil = the interactive TUI (a companion, which gets its prompts typed in).
    public static func argv(role: AgentRole, model spec: String, setup: OpenCodeSetup, workFolder: String,
                            writable: [String], home: String, cache: String? = nil, task: String?) -> Result<[String], OpenCodeRefusal> {
        guard let route = OpenWeightModels.route(spec) else {
            return .failure(OpenCodeRefusal("\(spec.isEmpty ? "No model" : spec) is not one of One Roof's verified open-weight models (New Session › Open-Weight)."))
        }
        guard setup.binary == "opencode" || setup.binary.hasPrefix("/") else {
            return .failure(OpenCodeRefusal("OpenCode's executable must be an absolute path (Settings › Seats & accounts)."))
        }
        let work = realPath(workFolder), cacheDir = realPath(cache ?? homeBase + "/cache"), homeDir = realPath(home)
        var fence: [String] = []
        for f in [work] + writable.filter({ !$0.isEmpty }).map({ realPath($0) }) + [homeDir, cacheDir] where !fence.contains(f) {
            fence.append(f)
        }
        let secret = protectedReads(setup: setup, fence: fence)
        var out: [String] = [shell, "-c", script, "oneroof-opencode"]
        out += [setup.keyFile(for: route.provider) ?? "", OpenWeightModels.keyVariable(route.provider), config(role: role), homeDir, cacheDir]
        out.append(sandbox)
        for (i, f) in fence.enumerated() { out += ["-D", "W\(i)=\(f)"] }
        for (i, f) in secret.enumerated() { out += ["-D", "R\(i)=\(f)"] }
        out += ["-p", sandboxProfile(writableCount: fence.count, protectedCount: secret.count)]
        if let task {
            out += [setup.binary, "run", "--dir", work, "--agent", agentName, "-m", spec, task]
        } else {
            out += [setup.binary, "--agent", agentName, "-m", spec, work]
        }
        return .success(out)
    }

    /// A companion's run from its session record (rebuilt at every launch).
    public static func argv(_ run: OpenCodeRun, workFolder: String, home: String) -> Result<[String], OpenCodeRefusal> {
        argv(role: run.role, model: run.model, setup: run.setup, workFolder: workFolder,
             writable: run.writable, home: home, task: nil)
    }

    /// Why an OpenCode run of `spec` cannot start with this setup (nil: it can): an unknown model, or no key for its
    /// provider (neither a saved connection nor the provider's variable in `env`).
    public static func problem(model spec: String, setup: OpenCodeSetup, env: [String: String] = [:]) -> String? {
        guard let r = OpenWeightModels.route(spec) else {
            return "\(spec) is not one of One Roof's verified open-weight models (New Session › Open-Weight)."
        }
        if setup.keyFile(for: r.provider) == nil, (env[OpenWeightModels.keyVariable(r.provider)] ?? "").isEmpty {
            return "No \(r.provider.displayName) key: add a \(r.provider.displayName) connection in Settings › Seats & accounts."
        }
        return nil
    }
}

/// A tiny ordered JSON writer (OpenCode's permission patterns depend on key order).
indirect enum JSON {
    case s(String), b(Bool), o([(String, JSON)])

    func render() -> String {
        switch self {
        case .s(let v): return Self.quote(v)
        case .b(let v): return v ? "true" : "false"
        case .o(let pairs): return "{" + pairs.map { Self.quote($0.0) + ":" + $0.1.render() }.joined(separator: ",") + "}"
        }
    }

    static func quote(_ v: String) -> String {
        var out = "\""
        for u in v.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if u.value < 0x20 { out += String(format: "\\u%04x", u.value) } else { out.unicodeScalars.append(u) }
            }
        }
        return out + "\""
    }
}
