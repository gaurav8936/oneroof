import Foundation

// ONR-187 · a Gemini or Kimi lead's own subagents, like Codex's (ONR-186) and Claude's: each agent writes its subagents to
// their own records, so the children of a session are exact, each with its own transcript for the session panel.
//
//   Gemini CLI  ~/.gemini/tmp/<project>/chats/session-<time>-<id8>.jsonl          the lead (header kind "main")
//               ~/.gemini/tmp/<project>/chats/<lead session id>/<sub id>.jsonl    each subagent (header kind "subagent")
//   Kimi Code   <session dir>/agents/main/wire.jsonl                             the lead
//               <session dir>/agents/agent-<n>/wire.jsonl                        each subagent

// MARK: - Gemini

public enum GeminiSubagents {
    /// The project folder Gemini keeps for `cwd`: the one under `~/.gemini/tmp` whose `.project_root` names it.
    public static func projectDir(for cwd: String, tmp: String = NSHomeDirectory() + "/.gemini/tmp") -> String? {
        let want = (cwd as NSString).standardizingPath
        for d in (try? FileManager.default.contentsOfDirectory(atPath: tmp)) ?? [] {
            let root = tmp + "/" + d + "/.project_root"
            if let s = try? String(contentsOfFile: root, encoding: .utf8),
               (s.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).standardizingPath == want { return tmp + "/" + d }
        }
        return nil
    }

    /// The header (first line) of a Gemini chat: session id, start, kind.
    public static func header(_ line: String) -> (id: String, started: Date, kind: String)? {
        guard let d = line.data(using: .utf8), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let id = j["sessionId"] as? String, let ts = j["startTime"] as? String, let at = ClaudeTranscript.date(ts) else { return nil }
        return (id, at, j["kind"] as? String ?? "main")
    }

    /// The lead's session: the main chat in `chats` that started closest after (or within 2 minutes before) `launchedAt`.
    public static func leadSession(chats: String, launchedAt: Date) -> String? {
        var best: (String, TimeInterval)?
        for f in (try? FileManager.default.contentsOfDirectory(atPath: chats)) ?? [] where f.hasPrefix("session-") && f.hasSuffix(".jsonl") {
            guard let line = AgentResume.firstLine(chats + "/" + f), let h = header(line), h.kind != "subagent" else { continue }
            let gap = h.started.timeIntervalSince(launchedAt)
            guard gap > -120 else { continue }
            if best == nil || abs(gap) < best!.1 { best = (h.id, abs(gap)) }
        }
        return best?.0
    }

    /// The subagents in `chats/<lead>/`.
    public static func subagents(chats: String, lead: String, sessionId: String, now: Date,
                                 read: (String) -> String, modified: (String) -> Date?) -> [Subagent] {
        let dir = chats + "/" + lead
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".jsonl") }
        return files.compactMap { f -> Subagent? in
            let path = dir + "/" + f
            let text = read(path)
            guard let first = text.split(separator: "\n", maxSplits: 1).first, let h = header(String(first)) else { return nil }
            let msgs = messages(text)
            var asked: String?, model: String?, last: String?, tokens = 0, pending = false
            for m in msgs {
                let t = m["type"] as? String
                let body = SubagentStream.geminiText(m["content"])
                if t == "user", asked == nil, SubagentStream.isRequest(body) { asked = body }
                if t == "gemini" {
                    if let mm = m["model"] as? String { model = mm }
                    if !body.isEmpty { last = body }
                    tokens += ((m["tokens"] as? [String: Any])?["total"] as? Int) ?? 0
                    pending = ((m["toolCalls"] as? [[String: Any]]) ?? []).contains { ($0["status"] as? String).map { !["success", "error", "cancelled"].contains($0) } ?? false }
                }
            }
            var ended: Date?
            if let mod = modified(path) {
                let quiet = now.timeIntervalSince(mod)
                let wordsLast = (msgs.last?["type"] as? String) == "gemini" && !pending
                if quiet >= ClaudeTranscript.staleDone || (wordsLast && quiet >= ClaudeTranscript.quietDone) { ended = mod }
            }
            return Subagent(id: "gemini:" + h.id, sessionId: sessionId, name: "Gemini subagent", model: model ?? "", asked: asked ?? "",
                            tokens: tokens, started: h.started, ended: ended, status: ended == nil ? .running : .done,
                            lastText: last, transcript: path)
        }.sorted { $0.started < $1.started }
    }

    /// A chat's messages in order, each id once with its latest version (Gemini rewrites a message as it grows).
    public static func messages(_ text: String) -> [[String: Any]] {
        var order: [String] = []
        var byId: [String: [String: Any]] = [:]
        func take(_ m: [String: Any]) {
            guard let id = m["id"] as? String else { return }
            if byId[id] == nil { order.append(id) }
            byId[id] = m
        }
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let j = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] else { continue }
            if let set = j["$set"] as? [String: Any], let ms = set["messages"] as? [[String: Any]] { ms.forEach(take) }
            else if j["type"] is String, j["id"] is String { take(j) }
        }
        return order.compactMap { byId[$0] }
    }
}

// MARK: - Kimi

public enum KimiSubagents {
    /// The lead's session folder, from the account's `session_index.jsonl`.
    public static func sessionDir(index: String, sessionId: String) -> String? {
        guard let text = try? String(contentsOfFile: index, encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n") {
            guard let j = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  j["sessionId"] as? String == sessionId else { continue }
            return j["sessionDir"] as? String
        }
        return nil
    }

    /// The subagents in `<session dir>/agents/` (every folder but `main`).
    public static func subagents(sessionDir: String, sessionId: String, now: Date,
                                 read: (String) -> String, modified: (String) -> Date?) -> [Subagent] {
        let agents = sessionDir + "/agents"
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: agents)) ?? []).filter { $0 != "main" }
        return names.compactMap { n -> Subagent? in
            let path = agents + "/" + n + "/wire.jsonl"
            guard FileManager.default.fileExists(atPath: path) else { return nil }
            var started: Date?, ended: Date?, role: String?, model: String?, asked: String?, last: String?, tokens = 0
            for raw in read(path).split(separator: "\n", omittingEmptySubsequences: true) {
                guard let j = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] else { continue }
                let at = (j["time"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
                switch j["type"] as? String {
                case "metadata": started = started ?? (j["created_at"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
                case "profile.bind": role = j["profileName"] as? String; model = j["modelAlias"] as? String
                case "turn.prompt": if asked == nil { asked = SubagentStream.kimiText(j["input"]) }; ended = nil
                case "usage.record":
                    if let u = j["usage"] as? [String: Any] { tokens += ["inputOther", "output", "inputCacheCreation"].reduce(0) { $0 + ((u[$1] as? Int) ?? 0) } }
                case "context.append_loop_event":
                    if let e = j["event"] as? [String: Any], e["type"] as? String == "content.part",
                       let p = e["part"] as? [String: Any], p["type"] as? String == "text", let t = p["text"] as? String, !t.isEmpty { last = t }
                case "turn.ended", "prompt.completed": ended = at ?? ended
                default: break
                }
            }
            if ended == nil, let mod = modified(path), now.timeIntervalSince(mod) >= ClaudeTranscript.staleDone { ended = mod }
            guard let start = started ?? modified(path) else { return nil }
            return Subagent(id: "kimi:" + n, sessionId: sessionId, name: role.map { "Kimi " + $0 } ?? "Kimi subagent",
                            model: model ?? "", asked: asked ?? "", tokens: tokens, started: start, ended: ended,
                            status: ended == nil ? .running : .done, lastText: last, transcript: path)
        }.sorted { $0.started < $1.started }
    }
}
