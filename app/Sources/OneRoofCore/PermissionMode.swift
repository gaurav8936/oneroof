import Foundation

/// LAB-1600: how much an agent may do without asking, set once per agent in Settings › Permissions and used by every
/// new session (default Auto, owner 2026-10-29: "auto by default and manual only if I need to").
///
/// Each mode maps to the agent CLI's own flags, checked against each CLI's `--help` (10-29):
/// - Claude Code: `--permission-mode manual | plan | auto` (auto = the classifier-gated mode).
/// - Codex: `--ask-for-approval on-request` · `--sandbox read-only --ask-for-approval on-request` · `--approve-for-me`
///   (approval requests reviewed for you inside the workspace-write sandbox). Codex has no plan mode: "Read only".
/// - Kimi: no flag (asks) · `--plan` · `--yolo` (Ask When Needed: routine edits and commands run, risky ones still ask).
/// - Gemini: `--approval-mode default | plan | yolo`.
/// - Antigravity: no flag (asks) · `--mode plan` · `--mode auto`.
/// LAB-1935 (owner 10-31, "auto was not sufficient"): Full = the CLI's own never-ask flag, checked against `--help`
/// 10-31: Claude `--dangerously-skip-permissions` · Codex `--dangerously-bypass-approvals-and-sandbox` · Kimi `--auto`
/// (Never Ask) · Gemini `--approval-mode yolo` (its Auto already never asks) · Antigravity `--dangerously-skip-permissions`.
/// LAB-2169 (owner 11-01, public release): a NEW profile starts every agent in Manual. A profile from before 2.0.3 keeps
/// what it had (Auto, Antigravity Full), written into it once (`AppSettings.permissionDefaultsVersion` 2). Each mode's
/// flags can be replaced per agent in Settings.
/// Loops and objective steps keep their own auto behaviour (`AgentKind.autoApproveArgs`).
public enum PermissionMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case manual, plan, auto, full

    public var id: String { rawValue }

    /// The mode every agent of a new profile starts in until the user picks another (LAB-2169: Manual).
    public static let defaultMode: PermissionMode = .manual

    /// The mode `agent` starts in until the user picks another.
    public static func defaultMode(for agent: AgentKind) -> PermissionMode { defaultMode }

    /// The defaults before 2.0.3 (LAB-1600 Auto, LAB-1935 Antigravity Full): written into an older profile once, so the
    /// owner's sessions keep starting the way they did.
    public static func previousDefault(for agent: AgentKind) -> PermissionMode { agent == .agy ? .full : .auto }

    /// Short name shown on sessions and in pickers.
    public var label: String {
        switch self {
        case .manual: return "Manual"
        case .plan: return "Plan"
        case .auto: return "Auto"
        case .full: return "Full"
        }
    }

    /// The agent's own name for the mode, where it differs (Codex has no plan mode, only a read-only sandbox).
    public func label(for agent: AgentKind) -> String {
        if agent == .codex, self == .plan { return "Read only" }
        return label
    }

    /// One plain line on what the mode does for that agent.
    public func meaning(for agent: AgentKind) -> String {
        switch (self, agent) {
        case (.manual, _): return "Asks you before each edit or command."
        case (.plan, .codex): return "Reads and suggests; asks before anything that writes."
        case (.plan, _): return "Plans first and changes nothing until you approve the plan."
        case (.auto, .claude): return "Works on its own; a safety check stops risky actions."
        case (.auto, .codex): return "Works on its own in the workspace sandbox; approvals are reviewed for you."
        case (.auto, .kimi): return "Routine edits and commands run; risky actions still ask."
        case (.auto, .gemini): return "Approves every tool on its own."
        case (.auto, .agy): return "Works on its own in the CLI's auto mode."
        case (.auto, .opencode), (.auto, .goose): return "A lead requires the guarded launcher; unattended approval is unavailable here. As a companion or helper, OpenCode runs inside One Roof's fence (ONR-131)."
        case (.auto, .shell): return ""
        case (.plan, .hermes), (.auto, .hermes), (.full, .hermes): return "Every action with consequences is a card in the Inbox; this setting does not change that."
        case (.full, .codex): return "Never asks and runs without the sandbox. Every edit and command goes ahead."
        case (.full, .opencode), (.full, .goose): return "A lead requires the guarded launcher; unattended approval is unavailable here. As a companion or helper, OpenCode runs inside One Roof's fence (ONR-131)."
        case (.full, .shell): return ""
        case (.full, _): return "Never asks. Every edit and command goes ahead without a prompt."
        }
    }

    /// The CLI flags that start `agent` in this mode. Empty = the CLI's own default (it asks).
    public func args(for agent: AgentKind) -> [String] {
        switch (agent, self) {
        case (.claude, .manual), (.claude, .plan), (.claude, .auto): return ["--permission-mode", rawValue]
        case (.codex, .manual): return ["--ask-for-approval", "on-request"]
        case (.codex, .plan): return ["--sandbox", "read-only", "--ask-for-approval", "on-request"]
        case (.codex, .auto): return ["--approve-for-me"]
        case (.kimi, .manual): return []
        case (.kimi, .plan): return ["--plan"]
        case (.kimi, .auto): return ["--yolo"]
        case (.gemini, .manual): return ["--approval-mode", "default"]
        case (.gemini, .plan): return ["--approval-mode", "plan"]
        case (.gemini, .auto): return ["--approval-mode", "yolo"]
        case (.agy, .manual): return []
        case (.agy, .plan): return ["--mode", "plan"]
        case (.agy, .auto): return ["--mode", "auto"]
        case (.claude, .full), (.agy, .full): return ["--dangerously-skip-permissions"]
        case (.codex, .full): return ["--dangerously-bypass-approvals-and-sandbox"]
        case (.kimi, .full): return ["--auto"]
        case (.gemini, .full): return ["--approval-mode", "yolo"]
        case (.opencode, _), (.goose, _): return [] // supervised launcher owns approval mode (ONR-131: a companion's or helper's fence is OpenCodeRun.swift)
        case (.hermes, _): return [] // One Roof's ACP host owns approvals: every consequence is a card
        case (.shell, _): return []
        }
    }

    /// ONR-112: agents whose Auto keeps a safety check or a sandbox, so "No waiting" may start them in Auto when the
    /// owner left them on Manual.
    public static func noWaitingRaisesManual(_ agent: AgentKind) -> Bool {
        switch agent {
        case .claude, .codex, .agy: return true
        default: return false
        }
    }

    /// Flags (bare or `--flag=value`) that already set how `agent` asks for permission. When a session's own arguments
    /// carry one, the chosen mode adds nothing: the explicit arguments win and no flag is doubled.
    public static func modeFlags(for agent: AgentKind) -> [String] {
        switch agent {
        case .claude: return ["--permission-mode", "--dangerously-skip-permissions"]
        case .codex: return ["-a", "--ask-for-approval", "-s", "--sandbox", "--approve-for-me", "--full-auto",
                             "--dangerously-bypass-approvals-and-sandbox", "--yolo"]
        case .kimi: return ["-y", "--yolo", "--auto", "--plan"]
        case .gemini: return ["--approval-mode", "-y", "--yolo"]
        case .agy: return ["--mode", "--dangerously-skip-permissions"]
        case .opencode, .goose, .hermes: return []
        case .shell: return []
        }
    }

    /// Whether `args` already choose a permission mode for `agent`.
    public static func hasExplicit(_ args: [String], agent: AgentKind) -> Bool {
        let flags = modeFlags(for: agent)
        return args.contains { a in flags.contains { a == $0 || a.hasPrefix($0 + "=") } }
    }

    /// The mode `args` start `agent` in, when they match one of the modes exactly; nil otherwise.
    public static func detect(_ args: [String], agent: AgentKind) -> PermissionMode? {
        guard agent.isAgent else { return nil }
        let joined = args.map { $0.replacingOccurrences(of: "=", with: " ") }.joined(separator: " ")
        // Most specific first: Codex's read-only line contains its manual line. Auto before Full: Gemini's are the same.
        for m in [PermissionMode.plan, .auto, .full, .manual] {
            let flags = m.args(for: agent)
            if flags.isEmpty { continue }
            let needle = flags.joined(separator: " ")
            if (" " + joined + " ").contains(" " + needle + " ") { return m }
        }
        if agent == .claude, (" " + joined + " ").contains(" --permission-mode default ") { return .manual }
        return nil
    }

    /// The arguments a session launches with: the chosen mode's flags after its own arguments, unless those already
    /// set a mode (or there is no mode: rows made before LAB-1600 launch exactly as before).
    /// LAB-1935: `flags`, when given, replace the mode's own flags (the owner's edit in Settings › Permissions).
    public static func launchArgs(_ args: [String], mode: PermissionMode?, agent: AgentKind, flags: [String]? = nil) -> [String] {
        guard agent.isAgent, let mode, !hasExplicit(args, agent: agent) else { return args }
        return args + (flags ?? mode.args(for: agent))
    }
}

/// What a session shows for its permission mode (LAB-1600): the mode its arguments set, else the mode it was given,
/// else "Custom" when its arguments set a mode of their own; nil for terminals and older rows with neither.
public enum PermissionBadge {
    public static func label(for s: Session) -> String? {
        guard s.agent.isAgent else { return nil }
        if let m = PermissionMode.detect(s.agentArgs, agent: s.agent) { return m.label(for: s.agent) }
        if PermissionMode.hasExplicit(s.agentArgs, agent: s.agent) { return "Custom" }
        return s.permissionMode?.label(for: s.agent)
    }
}
