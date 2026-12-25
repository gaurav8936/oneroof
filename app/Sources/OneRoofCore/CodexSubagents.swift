import Foundation

// ONR-186 · a Codex lead's own subagents. Codex writes every agent it starts (its multi-agent tools, and its automatic
// "guardian" reviewer) to its own rollout, `<codex home>/sessions/YYYY/MM/DD/rollout-*.jsonl`, whose first line
// (`session_meta`) names the lead's thread in `parent_thread_id` and says `source: {"subagent": …}`. So, like Claude's
// `subagents/agent-<id>.jsonl`, the children of a Codex session are exact, each with its own transcript for the session
// panel (ONR-182). Before this, a Codex lead showed no subagents at all: the inferred-pane path was never called.
public enum CodexSubagents {
    /// One rollout's first line, as far as subagents care.
    public struct Meta: Equatable, Sendable {
        public var id: String
        public var parent: String?
        /// "guardian", "explorer", … (from `source.subagent`), nil for a top-level thread.
        public var role: String?
        public var started: Date
        public var cwd: String
        public var path: String
    }

    /// A rollout file's `session_meta` (its first line can be ~30 KB of instructions: read up to its newline).
    public static func readMeta(_ path: String) -> Meta? {
        AgentResume.firstLine(path).flatMap { meta(firstLine: $0, path: path) }
    }

    /// The `session_meta` line of a rollout; nil when it is not one.
    public static func meta(firstLine line: String, path: String) -> Meta? {
        guard let d = line.data(using: .utf8), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              j["type"] as? String == "session_meta", let p = j["payload"] as? [String: Any],
              let id = (p["id"] as? String) ?? (p["session_id"] as? String),
              let ts = p["timestamp"] as? String, let at = ClaudeTranscript.date(ts) ?? ISO8601DateFormatter().date(from: ts) else { return nil }
        var role: String?
        if let src = p["source"] as? [String: Any], let sub = src["subagent"] {
            role = roleName(sub)
        }
        return Meta(id: id, parent: (p["parent_thread_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }, role: role,
                    started: at, cwd: p["cwd"] as? String ?? "", path: path)
    }

    /// `{"other": "guardian"}` → "guardian"; `"explorer"` → "explorer"; `{"thread_spawn": {"agent_role": "worker"}}` → "worker".
    static func roleName(_ v: Any) -> String {
        if let s = v as? String { return s }
        if let o = v as? [String: Any] {
            for k in ["agent_role", "role", "name", "other", "agent_type"] { if let s = o[k] as? String, !s.isEmpty { return s } }
            for (k, inner) in o.sorted(by: { $0.key < $1.key }) {
                let r = roleName(inner)
                return r == "subagent" ? k : r
            }
        }
        return "subagent"
    }

    /// The rollout folders for the days from `from` to `to` (local calendar, at most 7 days).
    public static func dayFolders(home: String, from: Date, to: Date) -> [String] {
        var out: [String] = []
        var d = from.addingTimeInterval(-86_400)
        let end = to.addingTimeInterval(86_400)
        while d <= end, out.count < 9 {
            let c = Calendar(identifier: .gregorian).dateComponents(in: .current, from: d)
            out.append(home + "/sessions/" + String(format: "%04d/%02d/%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0))
            d = d.addingTimeInterval(86_400)
        }
        return out
    }

    /// The children of `lead` among `metas`, as subagents of One Roof session `sessionId`, with what each file's tail says.
    /// `tail(path)` returns the end of a rollout; `modified(path)` when it last changed.
    public static func subagents(lead: String, metas: [Meta], sessionId: String, now: Date,
                                 tail: (String) -> String, modified: (String) -> Date?) -> [Subagent] {
        // Children, and their children (a subagent may start its own), depth-first by start.
        var byParent: [String: [Meta]] = [:]
        for m in metas { if let p = m.parent { byParent[p, default: []].append(m) } }
        var out: [Subagent] = []
        func walk(_ parent: String, depth: Int, owner: String?) {
            for m in (byParent[parent] ?? []).sorted(by: { $0.started < $1.started }) where depth <= 4 {
                out.append(subagent(m, owner: owner, depth: depth, sessionId: sessionId, now: now, tail: tail(m.path), modified: modified(m.path)))
                walk(m.id, depth: depth + 1, owner: m.id)
            }
        }
        walk(lead, depth: 1, owner: nil)
        return out
    }

    static func subagent(_ m: Meta, owner: String?, depth: Int, sessionId: String, now: Date, tail: String, modified: Date?) -> Subagent {
        let s = summary(tail)
        var ended = s.completedAt
        if ended == nil, let mod = modified {
            let quiet = now.timeIntervalSince(mod)
            if quiet >= ClaudeTranscript.staleDone || (s.lastWasAgentWords && quiet >= ClaudeTranscript.quietDone) { ended = mod }
        }
        let name = (m.role.map { $0 == "guardian" ? "Guardian (Codex's automatic reviewer)" : "Codex " + $0 } ?? "Codex subagent")
        return Subagent(id: "codex:" + m.id, parentId: owner.map { "codex:" + $0 }, sessionId: sessionId, name: name,
                        model: s.model ?? "", asked: s.asked ?? "", tokens: s.tokens, started: m.started, ended: ended,
                        status: ended == nil ? .running : .done, depth: depth, lastText: s.lastText, transcript: m.path)
    }

    struct Summary { var model: String?; var asked: String?; var tokens = 0; var lastText: String?; var completedAt: Date?; var lastWasAgentWords = false }

    /// What a rollout's lines say: its model, the first real request, tokens, its latest words and whether it completed.
    static func summary(_ text: String) -> Summary {
        var s = Summary()
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let j = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
                  let p = j["payload"] as? [String: Any] else { continue }
            let at = (j["timestamp"] as? String).flatMap(ClaudeTranscript.date)
            switch (j["type"] as? String, p["type"] as? String) {
            case ("turn_context", _):
                if let m = p["model"] as? String { s.model = m }
            case ("event_msg", "thread_settings_applied"):
                if let m = (p["thread_settings"] as? [String: Any])?["model"] as? String { s.model = m }
            case ("event_msg", "token_count"):
                if let t = ((p["info"] as? [String: Any])?["total_token_usage"] as? [String: Any])?["total_tokens"] as? Int { s.tokens = t }
            case ("event_msg", "task_complete"):
                s.completedAt = at
                if let m = p["last_agent_message"] as? String, !m.isEmpty { s.lastText = m }
            case ("event_msg", "task_started"):
                s.completedAt = nil
            case ("response_item", "message"):
                let role = p["role"] as? String
                let text = SubagentStream.codexText(p["content"])
                if role == "user", s.asked == nil, SubagentStream.isRequest(text) { s.asked = text }
                if role == "assistant", !text.isEmpty { s.lastText = text; s.lastWasAgentWords = true }
            case ("response_item", let t?) where t.hasSuffix("call"):
                s.lastWasAgentWords = false
            default: break
            }
        }
        return s
    }
}
