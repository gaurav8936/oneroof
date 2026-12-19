import Foundation

// ONR-108 · role fences (scope docs/projects/onr-scope/README.md §3). Used only when Settings › Agents › "No waiting:
// trust and fences" is on; off, every launch keeps today's flags.
//
//   lead       its session folder / worktree, as today (only trust is added)
//   helper     its own worktree (the delegate door's --cwd); the lead merges its work
//   companion  reads the lead's change, writes only its own scratch folder (and the round's verdict folder);
//              starts IN the scratch folder, so every tool's "workspace" is the scratch folder, not the lead's tree;
//              no network for its commands where the tool can switch it off (owner decision 1)
// A tool with no way to fence a role may not fill it (owner decision 3: Kimi is a companion only behind a macOS
// fence, which this phase does not ship).

public enum AgentRole: String, Codable, CaseIterable, Sendable {
    case lead, helper, companion
}

/// How one agent in one role is started when the setting is on.
public struct RoleFence: Equatable, Sendable {
    public var role: AgentRole
    public var agent: AgentKind
    /// Flags that put the agent in its fence (they also set its permission mode: no prompts).
    public var args: [String]
    /// Where the agent process starts (nil: where it would start anyway).
    public var workFolder: String?
    /// Folders the fence lets it write (besides its work folder), for the record and the row's label.
    public var writable: [String]
    /// Why this agent cannot fill this role while the setting is on (nil: it can).
    public var unavailable: String?

    public init(role: AgentRole, agent: AgentKind, args: [String], workFolder: String?, writable: [String], unavailable: String?) {
        self.role = role; self.agent = agent; self.args = args; self.workFolder = workFolder; self.writable = writable
        self.unavailable = unavailable
    }

    /// The short label on the agent's row and in the Crew tab.
    public var label: String { RoleProfile.label(role) }
}

public enum RoleProfile {
    /// "read-only · scratch", "own worktree", "session folder".
    public static func label(_ role: AgentRole) -> String {
        switch role {
        case .lead: return "session folder"
        case .helper: return "own worktree"
        case .companion: return "read-only · scratch"
        }
    }

    /// The scratch folder of one companion: `<session data>/companions/<companion id>/`.
    public static func scratchFolder(sessionData: String, companionId: String) -> String {
        let safe = companionId.replacingOccurrences(of: "[^A-Za-z0-9._-]+", with: "-", options: .regularExpression)
        return (sessionData as NSString).appendingPathComponent("companions/\(safe.isEmpty ? "companion" : safe)")
    }

    public static let kimiCompanionReason = "Kimi has no read-only mode. With \"No waiting: trust and fences\" on it may be a companion only inside a macOS fence, which One Roof does not have yet."
    public static let kimiHelperReason = "Kimi's never-ask mode (--yolo) is not fenced to a worktree. With \"No waiting: trust and fences\" on it may not be a helper until One Roof has a macOS fence for it."

    /// The companion fence: read the lead's tree (`leadTree`), write only `scratch` and `verdictFolder`.
    public static func companion(agent: AgentKind, leadTree: String, scratch: String, verdictFolder: String) -> RoleFence {
        let writable = [scratch, verdictFolder].filter { !$0.isEmpty }
        var f = RoleFence(role: .companion, agent: agent, args: [], workFolder: scratch, writable: writable, unavailable: nil)
        switch agent {
        case .claude:
            // dontAsk: anything not allowed below is refused without a prompt. Reads anywhere; writes and edits only in
            // the scratch and verdict folders; read-only shell commands; no web tools, no notebook edits.
            var allowed = ["Read", "Glob", "Grep", "LS"]
            // Claude 2.1.332: Edit(path) rules cover every file-editing tool (Write too); Write(path) rules are ignored.
            for w in writable { allowed += ["Edit(/\(w)/**)"] }
            allowed += claudeReadOnlyBash
            f.args = ["--permission-mode", "dontAsk"] + writable.flatMap { ["--add-dir", $0] } + ["--add-dir", leadTree]
                + ["--allowedTools"] + allowed + ["--disallowedTools", "NotebookEdit", "WebFetch", "WebSearch"]
        case .codex:
            // workspace-write with the scratch folder as the workspace: the lead's tree is readable, not writable;
            // the sandbox keeps the network off by default; never asks.
            f.args = ["--cd", scratch, "--sandbox", "workspace-write", "--ask-for-approval", "never"]
                + (verdictFolder.isEmpty ? [] : ["--add-dir", verdictFolder])
        case .gemini:
            // The macOS seatbelt sandbox (default profile): writes only in the project folder (= scratch), temp and
            // included folders; plan-free yolo so it never asks.
            f.args = ["--approval-mode", "yolo", "--sandbox"] + (verdictFolder.isEmpty ? [] : ["--include-directories", verdictFolder])
        case .agy:
            // ONR-199: Antigravity's deny beats --add-dir, so a deny on a lead tree that CONTAINS the scratch or verdict
            // folder (a session started in ~/Projects) refused every verdict. Deny the lead tree's other entries instead.
            let rules = agyWriteDenies(leadTree: leadTree, writable: writable).map { "\"write_file(\($0))\"" }
            let settings = "{\"permissions\":{\"deny\":[\(rules.joined(separator: ","))]}}"
            f.args = ["--dangerously-skip-permissions", "--sandbox"] + writable.flatMap { ["--add-dir", $0] } + ["--settings", settings]
        case .kimi:
            f.unavailable = kimiCompanionReason
        case .opencode:
            // ONR-131: always fenced, setting on or off: OpenCode's own permission config (read-only shell, web off) and a
            // macOS write fence on the scratch and verdict folders. The argv comes from `OpenCodeLauncher` (the session's
            // `openCodeRun`), not from flags.
            break
        case .goose, .hermes, .shell:
            f.unavailable = CrewSetup.unavailable(agent) ?? "\(agent.displayName) cannot be a fenced companion."
        }
        return f
    }

    /// ONR-199 · the paths an Antigravity companion's `write_file` is denied. The lead tree itself when no writable folder
    /// sits inside it; otherwise every entry of the lead tree except the path down to each writable folder (each
    /// level's other entries), so the scratch and verdict folders stay writable and the rest of the tree does not.
    /// Its `--sandbox` shell is held to the `--add-dir` folders on its own. `list` returns a folder's entry names.
    public static func agyWriteDenies(leadTree: String, writable: [String],
                                      list: (String) -> [String] = { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }) -> [String] {
        func norm(_ p: String) -> String { p.count > 1 && p.hasSuffix("/") ? String(p.dropLast()) : p }
        let root = norm(leadTree)
        guard !root.isEmpty else { return [] }
        let inside = writable.map(norm).filter { $0 == root || $0.hasPrefix(root + "/") }
        if inside.isEmpty { return [root] }
        if inside.contains(root) { return [] }   // the lead tree is itself writable: nothing to deny inside it
        var denies: [String] = []
        var folders: Set<String> = [root]          // folders on the way down to a writable folder
        for w in inside {
            var p = w
            while p != root { p = (p as NSString).deletingLastPathComponent; folders.insert(p) }
        }
        let keep = Set(inside)
        for folder in folders.sorted() {
            for name in list(folder).sorted() {
                let child = folder + "/" + name
                if folders.contains(child) || keep.contains(child) { continue }
                if keep.contains(where: { child.hasPrefix($0 + "/") }) { continue }
                denies.append(child)
            }
        }
        return denies
    }

    /// ONR-131 · an OpenCode companion's run: read `leadTree`, write only `scratch` and `verdictRoot` (the session's
    /// review folder, which holds every round's verdict folder, so a companion kept across rounds can still answer).
    public static func openCodeCompanion(model: String?, setup: OpenCodeSetup, leadTree: String, scratch: String,
                                         verdictRoot: String) -> OpenCodeRun {
        let m = (model ?? "").trimmingCharacters(in: .whitespaces)
        return OpenCodeRun(role: .companion, model: m.isEmpty ? OpenWeightModels.defaultSpec : m, setup: setup,
                           readTree: leadTree, writable: [scratch, verdictRoot].filter { !$0.isEmpty })
    }

    /// The lines a fenced companion's prompt starts with: where it is, what it may read and write.
    public static func companionBrief(leadTree: String, scratch: String) -> String {
        """
        Your fence (One Roof, "No waiting: trust and fences"): you are a read-only companion.
        - The change you check is in \(leadTree). Read it there (absolute paths, `git -C \(leadTree) diff`); never edit it.
        - You started in your own scratch folder, \(scratch). Notes, test scripts and anything else you write go there, and your verdict goes to the exact path below.
        - Commands that would write outside those folders, or use the network, are refused without a prompt: do not retry them.
        """
    }

    /// Read-only shell commands a Claude companion may run without asking (everything else is refused, not asked).
    /// ONR-171 · a companion whose write fence names one round's folder (`…/round-3`) as its only verdict folder.
    public static func roundOnlyFence(args: [String], writable: [String]) -> Bool {
        (args + writable).contains { $0.range(of: #"/review-loops/[^/]+/round-\d+/?$"#, options: .regularExpression) != nil }
    }

    /// ONR-171 · an Antigravity companion started before ONR-199 whose `write_file` deny covers one of its own `--add-dir`
    /// folders (e.g. `deny write_file(~/Projects)` with the verdict folder inside it): Antigravity's deny beats
    /// `--add-dir`, so every verdict it writes is refused. Seen 2026-12-19 on a reviewer reused across rounds.
    public static func agyDenyBlocksOwnFolders(args: [String]) -> Bool {
        var dirs: [String] = [], denies: [String] = []
        var i = 0
        while i < args.count {
            if args[i] == "--add-dir", i + 1 < args.count { dirs.append(args[i + 1]); i += 2; continue }
            if args[i] == "--settings", i + 1 < args.count,
               let data = args[i + 1].data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let rules = (json["permissions"] as? [String: Any])?["deny"] as? [String] {
                for r in rules where r.hasPrefix("write_file(") && r.hasSuffix(")") {
                    denies.append(String(r.dropFirst("write_file(".count).dropLast()))
                }
                i += 2; continue
            }
            i += 1
        }
        func norm(_ p: String) -> String { p.count > 1 && p.hasSuffix("/") ? String(p.dropLast()) : p }
        return denies.map(norm).contains { d in dirs.map(norm).contains { $0 == d || $0.hasPrefix(d + "/") } }
    }

    /// ONR-171 · the companion's fence cannot let it write a verdict in a later round.
    public static func cannotWriteLaterVerdicts(agent: AgentKind, args: [String], writable: [String]) -> Bool {
        roundOnlyFence(args: args, writable: writable) || (agent == .agy && agyDenyBlocksOwnFolders(args: args))
    }

    public static let claudeReadOnlyBash: [String] = [
        "Bash(git diff*)", "Bash(git log*)", "Bash(git show*)", "Bash(git status*)", "Bash(git blame*)",
        "Bash(git -C * diff*)", "Bash(git -C * log*)", "Bash(git -C * show*)", "Bash(git -C * status*)",
        "Bash(ls*)", "Bash(cat *)", "Bash(head *)", "Bash(tail *)", "Bash(wc *)", "Bash(rg *)", "Bash(grep *)", "Bash(find *)",
    ]

    /// The helper fence: the delegate door's command, fenced to its worktree (`cwd`), or why it cannot be a helper.
    public static func helper(agent: AgentKind) -> RoleFence {
        var f = RoleFence(role: .helper, agent: agent, args: [], workFolder: nil, writable: [], unavailable: nil)
        if agent == .kimi { f.unavailable = kimiHelperReason }
        else if let why = CrewSetup.unavailable(agent) { f.unavailable = why }
        else if Delegation.command(agent: agent, model: nil, task: "") == nil { f.unavailable = "\(agent.displayName) cannot run as a subagent." }
        // ONR-131: an OpenCode helper is always fenced to its worktree (OpenCode's permission config: no edits outside it,
        // web off; and a macOS write fence on the worktree), whether the setting is on or off.
        return f
    }

    /// The lead: today's flags; only trust is added.
    public static func lead(agent: AgentKind) -> RoleFence {
        RoleFence(role: .lead, agent: agent, args: [], workFolder: nil, writable: [], unavailable: nil)
    }

    /// The fence label for a session's row when the setting is on (nil: a terminal, or the setting is off). Sessions
    /// with no recorded role are leads, except review companions and delegated helpers (by their tags and label).
    public static func rowLabel(for s: Session, on: Bool) -> String? {
        guard on, s.agent.isAgent else { return nil }
        if let r = s.fenceRole { return label(r) }
        if s.parentSessionId != nil, s.tags.contains("review") { return label(.companion) }
        if Delegation.isDelegated(label: s.name) { return label(.helper) }
        return label(.lead)
    }
}
