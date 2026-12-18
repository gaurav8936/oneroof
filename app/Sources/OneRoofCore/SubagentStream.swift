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
        for raw in jsonl.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
                  let message = obj["message"] as? [String: Any], let role = message["role"] as? String else { continue }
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
