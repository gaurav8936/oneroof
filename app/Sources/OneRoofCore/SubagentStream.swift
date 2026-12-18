import Foundation

// ONR-182 · a subagent's own stream, for the session panel. Selecting a subagent row shows this where the lead's
// terminal is, the way selecting a companion shows the companion's terminal (owner 2026-12-18: like a companion, no new
// panel). Claude writes each subagent to `<session>/subagents/agent-<id>.jsonl`; this turns its lines into what a
// terminal would have shown: what it was asked, each tool call and a few lines of its result, its own words, its hand-back.

public struct SubagentStreamLine: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        /// What it was asked (its first message), or a later message sent to it.
        case asked
        /// Its own words.
        case said
        /// A tool call: "Bash(ls -la)".
        case tool
        /// The first lines of a tool's result.
        case result
        /// A tool result marked as an error.
        case error
        /// The report it handed back to the lead.
        case handback
    }
    public var id: Int
    public var kind: Kind
    public var text: String
    public var at: Date?
    public init(id: Int, kind: Kind, text: String, at: Date? = nil) {
        self.id = id; self.kind = kind; self.text = text; self.at = at
    }
}

public enum SubagentStream {
    /// Result lines shown under a tool call before "… n more lines".
    public static let resultLines = 6
    /// Longest tool summary on its one line.
    public static let toolWidth = 160

    /// The stream for one transcript (whole file or a tail; a partial first line is skipped).
    public static func lines(jsonl: String) -> [SubagentStreamLine] {
        var out: [SubagentStreamLine] = []
        func add(_ kind: SubagentStreamLine.Kind, _ text: String, _ at: Date?) {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return }
            out.append(SubagentStreamLine(id: out.count, kind: kind, text: t, at: at))
        }
        // ONR-187: a Gemini chat (header line with sessionId + kind): its messages, each id once at its latest version.
        if let first = jsonl.split(separator: "\n", maxSplits: 1).first, GeminiSubagents.header(String(first)) != nil {
            for m in GeminiSubagents.messages(jsonl) { geminiMessage(m, add: add) }
            return out
        }
        for raw in jsonl.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] else { continue }
            // ONR-187: a Kimi wire line (`agentId` + `type`).
            if obj["agentId"] != nil, obj["message"] == nil || obj["type"] as? String == "context.append_message" {
                kimiLine(obj, add: add)
                continue
            }
            // ONR-186: a Codex rollout line (`type` + `payload`).
            if let payload = obj["payload"] as? [String: Any], obj["message"] == nil {
                codexLine(obj["type"] as? String, payload, at: (obj["timestamp"] as? String).flatMap(ClaudeTranscript.date), add: add)
                continue
            }
            guard let message = obj["message"] as? [String: Any], let role = message["role"] as? String else { continue }
            let at = (obj["timestamp"] as? String).flatMap(ClaudeTranscript.date)
            if let text = message["content"] as? String {
                add(role == "assistant" ? .said : .asked, text, at)
                continue
            }
            for block in message["content"] as? [[String: Any]] ?? [] {
                switch block["type"] as? String {
                case "text":
                    add(role == "assistant" ? .said : .asked, block["text"] as? String ?? "", at)
                case "tool_use":
                    let name = block["name"] as? String ?? "tool"
                    let input = block["input"] as? [String: Any] ?? [:]
                    if ClaudeTranscript.handbackTools.contains(name) {
                        add(.handback, (input["message"] ?? input["report"]) as? String ?? "", at)
                    } else {
                        add(.tool, toolLine(name: name, input: input), at)
                    }
                case "tool_result":
                    let body = resultText(block["content"])
                    let isError = block["is_error"] as? Bool == true
                    add(isError ? .error : .result, clip(body), at)
                default:
                    break   // thinking and images are not shown
                }
            }
        }
        return out
    }

    // MARK: Gemini (ONR-187)

    static func geminiMessage(_ m: [String: Any], add: (SubagentStreamLine.Kind, String, Date?) -> Void) {
        let at = (m["timestamp"] as? String).flatMap(ClaudeTranscript.date)
        let text = geminiText(m["content"])
        switch m["type"] as? String {
        case "user": if isRequest(text) { add(.asked, text, at) }
        case "gemini":
            add(.said, text, at)
            for c in m["toolCalls"] as? [[String: Any]] ?? [] {
                add(.tool, toolLine(name: c["name"] as? String ?? "tool", input: c["args"] as? [String: Any] ?? [:]), at)
                let result = geminiText(c["resultDisplay"] ?? c["result"])
                if !result.isEmpty { add(c["status"] as? String == "error" ? .error : .result, clip(result), at) }
            }
        case "error": add(.error, text, at)
        default: break   // info, warnings, thoughts
        }
    }

    /// Gemini content: a string, `[{text}]`, or parts with functionResponse output.
    public static func geminiText(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let o = v as? [String: Any] { return (o["text"] ?? o["output"]).flatMap { $0 as? String } ?? "" }
        return (v as? [Any] ?? []).map { geminiText($0) }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    // MARK: Kimi (ONR-187)

    static func kimiLine(_ j: [String: Any], add: (SubagentStreamLine.Kind, String, Date?) -> Void) {
        let at = (j["time"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
        switch j["type"] as? String {
        case "turn.prompt": add(.asked, kimiText(j["input"]), at)
        case "context.append_loop_event":
            guard let e = j["event"] as? [String: Any] else { return }
            switch e["type"] as? String {
            case "content.part":
                if let p = e["part"] as? [String: Any], p["type"] as? String == "text" { add(.said, p["text"] as? String ?? "", at) }
            case "tool.call":
                add(.tool, toolLine(name: e["name"] as? String ?? "tool", input: e["args"] as? [String: Any] ?? [:]), at)
            case "tool.result":
                let r = e["result"] as? [String: Any] ?? [:]
                let text = (r["output"] as? String) ?? (r["error"] as? String) ?? geminiText(r["content"])
                add(r["isError"] as? Bool == true || r["error"] != nil ? .error : .result, clip(text), at)
            default: break   // thinking, steps
            }
        case "prompt.completed", "turn.ended": break
        default: break
        }
    }

    /// Kimi input/content parts: `[{type: text, text}]` or a string.
    public static func kimiText(_ v: Any?) -> String {
        if let s = v as? String { return s }
        return (v as? [[String: Any]] ?? []).compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
    }

    // MARK: Codex (ONR-186)

    /// One Codex rollout line: its own words, what it was asked (not the instructions Codex prepends), each tool call and
    /// the first lines of its output, and the final message when its task completes. Reasoning and settings are not shown.
    static func codexLine(_ type: String?, _ p: [String: Any], at: Date?, add: (SubagentStreamLine.Kind, String, Date?) -> Void) {
        switch (type, p["type"] as? String) {
        case ("response_item", "message"):
            let text = codexText(p["content"])
            switch p["role"] as? String {
            case "assistant": add(.said, text, at)
            case "user": if isRequest(text) { add(.asked, text, at) }
            default: break   // developer instructions
            }
        case ("response_item", let t?) where t == "function_call" || t == "custom_tool_call" || t == "local_shell_call":
            add(.tool, codexToolLine(p), at)
        case ("response_item", let t?) where t.hasSuffix("_call_output"):
            let out = codexOutput(p["output"])
            add(out.error ? .error : .result, clip(out.text), at)
        case ("event_msg", "task_complete"):
            if let m = p["last_agent_message"] as? String { add(.handback, m, at) }
        default:
            break
        }
    }

    /// The text of a Codex message's content parts.
    public static func codexText(_ content: Any?) -> String {
        if let s = content as? String { return s }
        return (content as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
    }

    /// A user message that is a request, not the context Codex prepends (AGENTS.md, environment, permissions).
    public static func isRequest(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        return !(t.hasPrefix("<") || t.hasPrefix("# AGENTS.md") || t.hasPrefix("<environment_context>"))
    }

    static func codexToolLine(_ p: [String: Any]) -> String {
        let name = p["name"] as? String ?? (p["type"] as? String == "local_shell_call" ? "shell" : "tool")
        var input: [String: Any] = [:]
        if let a = p["arguments"] as? String, let d = a.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { input = o }
        else if let a = p["arguments"] as? [String: Any] { input = a }
        if let cmd = input["command"] as? [String] { input["command"] = cmd.joined(separator: " ") }
        if let action = p["action"] as? [String: Any], let cmd = action["command"] as? [String] { input["command"] = cmd.joined(separator: " ") }
        if input.isEmpty, let raw = p["input"] as? String { input["command"] = raw }
        return toolLine(name: name, input: input)
    }

    static func codexOutput(_ v: Any?) -> (text: String, error: Bool) {
        if let s = v as? String {
            if let d = s.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                let code = (o["metadata"] as? [String: Any])?["exit_code"] as? Int
                return ((o["output"] as? String) ?? s, (code ?? 0) != 0)
            }
            return (s, false)
        }
        return (codexText(v), false)
    }

    /// "Bash(git status)", "Read(path/to/file.swift)", "Edit(file.swift)", "Grep(pattern)".
    public static func toolLine(name: String, input: [String: Any]) -> String {
        let keys = ["command", "file_path", "notebook_path", "pattern", "path", "url", "query", "description", "prompt", "skill"]
        let arg = keys.lazy.compactMap { input[$0] as? String }.first { !$0.isEmpty } ?? ""
        let one = arg.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
        let short = one.count > toolWidth ? String(one.prefix(toolWidth - 1)) + "…" : one
        return short.isEmpty ? name : "\(name)(\(short))"
    }

    /// The first `resultLines` lines, then "… n more lines".
    public static func clip(_ text: String) -> String {
        let all = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard all.count > resultLines else { return text }
        return all.prefix(resultLines).joined(separator: "\n") + "\n… \(all.count - resultLines) more lines"
    }

    static func resultText(_ content: Any?) -> String {
        if let s = content as? String { return s }
        let parts = (content as? [[String: Any]] ?? []).compactMap { p -> String? in
            switch p["type"] as? String {
            case "text": return p["text"] as? String
            case "image": return "[image]"
            default: return nil
            }
        }
        return parts.joined(separator: "\n")
    }
}
