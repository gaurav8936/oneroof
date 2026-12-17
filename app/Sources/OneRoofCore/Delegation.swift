import Foundation

// ONR-86 · Crew step B: managed delegation. When a session's Crew says subagents are "managed", the lead hands work
// to other agents through ONE door, `roof session delegate`, which:
//   - refuses an agent the Crew does not allow, and any helper past the cap (counted over the session's life);
//   - starts the agent headless on the task as a child session (it shows under the lead in Sessions);
//   - returns its id, so the lead waits for it (`roof session wait <id> --for-exit`) and reads its report (`capture`).
// The agent's own built-in subagent tool is switched off where its CLI allows it (Claude: --disallowedTools), so the
// cap is the only way helpers start; elsewhere the opening message says so and the Crew tab flags strays.

public enum Delegation {
    /// The headless command that runs `task` on `agent` (nil: that agent cannot be a subagent).
    public static func command(agent: AgentKind, model: String?, task: String) -> [String]? {
        let m = model?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        switch agent {
        case .claude: return ["claude", "-p", task, "--permission-mode", "acceptEdits"] + (m.map { ["--model", $0] } ?? [])
        case .codex: return ["codex", "exec", "--sandbox", "workspace-write"] + (m.map { ["-m", $0] } ?? []) + [task]
        case .kimi: return ["kimi", "--yolo"] + (m.map { ["-m", $0] } ?? []) + ["-p", task]
        case .gemini: return ["gemini", "--approval-mode", "auto_edit"] + (m.map { ["-m", $0] } ?? []) + ["-p", task]
        case .agy: return ["agy", "--mode", "accept-edits"] + (m.map { ["--model", $0] } ?? []) + ["-p", task]
        default: return nil
        }
    }

    /// Why this helper may not start (nil: it may). `started`: helpers this session already started through the door.
    /// ONR-108: `fenced` = "No waiting: trust and fences" is on: a helper that cannot be fenced to its worktree is refused.
    public static func refusal(policy: SubagentPolicy?, agent: AgentKind, started: Int, fenced: Bool = false) -> String? {
        guard let p = policy, p.mode == .managed else {
            return "This session's subagents are not managed by One Roof (Crew › Subagents is Off): use your own helpers."
        }
        guard command(agent: agent, model: nil, task: "") != nil else { return "\(agent.displayName) cannot run as a subagent." }
        if !p.allowed.isEmpty, !p.allowed.contains(agent) {
            return "\(agent.displayName) is not one of this session's allowed helpers (\(p.allowed.map(\.displayName).joined(separator: ", ")))."
        }
        if fenced, let why = RoleProfile.helper(agent: agent).unavailable { return why }
        if started >= p.cap { return "This session may start at most \(p.cap) helper\(p.cap == 1 ? "" : "s"); \(started) already started." }
        return nil
    }

    /// The lead's own built-in subagent tool, switched off when delegation is managed (only Claude's CLI can).
    public static func builtInOff(_ agent: AgentKind) -> [String] {
        agent == .claude ? ["--disallowedTools", "Task", "Agent"] : []
    }

    /// The stored session a runtime id (`ONEROOF_SESSION`, e.g. "roof-bac90163") belongs to.
    public static func session(runtime id: String, in sessions: [Session]) -> Session? {
        sessions.first { Session.runtimeName(for: $0.id) == id || $0.runtimeId == id || $0.id == id }
    }

    /// ONR-108: set in a lead's environment when "No waiting: trust and fences" was on at its launch; the delegate door
    /// then fences helpers and registers trust for their folder.
    public static let noWaitingEnv = "ONEROOF_NO_WAITING"

    /// The label a delegated helper gets (how the door counts them): "delegate-<agent>-<n>".
    public static func label(agent: AgentKind, n: Int) -> String { "delegate-\(agent.rawValue)-\(n)" }
    public static func isDelegated(label: String) -> Bool { label.hasPrefix("delegate-") }

    /// What the lead's opening message says when delegation is managed.
    public static func brief(_ p: SubagentPolicy) -> [String] {
        guard p.mode == .managed else { return [] }
        let allowed = p.allowed.isEmpty ? "any coding agent" : p.allowed.map(\.rawValue).joined(separator: ", ")
        return [
            "Subagents (managed by One Roof): you may start at most \(p.cap) helper\(p.cap == 1 ? "" : "s"), from: \(allowed).",
            "- Start one only with: roof session delegate --agent <agent>[:model] [--cwd <worktree>] -- \"<the task, self-contained>\"",
            "- It prints the helper's id. Then: roof session wait <id> --for-exit; roof session capture <id> to read its report.",
            "- Give each helper its own worktree when it edits files; merge its diff yourself. Your built-in subagent tool is off for this session.",
        ]
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
