import Foundation

// LAB-2680 · Clean copy: a command copied off a terminal screen runs when pasted. Foundation only, so
// ios/Tests/clean_command_tests.swift can test it on the Mac (`bash ios/Tests/run.sh`), no simulator.

enum CleanCommand {
    /// Margins agents draw in front of output (Claude's ⏺ ⎿ │, box sides) and a shell prompt.
    private static let margin = try! NSRegularExpression(pattern: #"^\s*(?:[⏺⎿│┃║▌▎•●◦·>]\s*)+"#)
    private static let prompt = try! NSRegularExpression(pattern: #"^\s*(?:\$|%|❯|➜|!)\s+"#)   // ONR-31: Claude's "! cmd"
    private static let boxOnly = try! NSRegularExpression(pattern: #"^[\s─━═╭╮╰╯┌┐└┘├┤┬┴┼│┃║]+$"#)

    /// Text picked off a terminal → a command that runs when pasted.
    /// - joins lines a too-narrow screen broke (a line that doesn't end in `\`, isn't inside a heredoc, and whose next
    ///   line is indented like a continuation of the same command) only when asked: real line breaks are kept;
    /// - drops margins, box borders, a leading prompt and the common indentation;
    /// - straightens quotes, NBSP → space, drops control characters.
    static func clean(_ raw: String) -> String {
        var s = raw.replacingOccurrences(of: "\r\n", with: "\n")
        s = s.replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{2018}", with: "'").replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{201C}", with: "\"").replacingOccurrences(of: "\u{201D}", with: "\"")
            .replacingOccurrences(of: "\u{2013}", with: "-").replacingOccurrences(of: "\u{2014}", with: "--")
        s = String(s.unicodeScalars.filter { $0 == "\n" || $0 == "\t" || !CharacterSet.controlCharacters.contains($0) })
        var lines = s.components(separatedBy: "\n").filter { line in
            let r = NSRange(line.startIndex..., in: line)
            return boxOnly.firstMatch(in: line, range: r) == nil || line.trimmingCharacters(in: .whitespaces).isEmpty
        }
        lines = lines.map { line in
            var l = line
            l = margin.stringByReplacingMatches(in: l, range: NSRange(l.startIndex..., in: l), withTemplate: "")
            l = prompt.stringByReplacingMatches(in: l, range: NSRange(l.startIndex..., in: l), withTemplate: "")
            // a box's right side: "… │"
            if let r = l.range(of: #"\s+[│┃║]\s*$"#, options: .regularExpression) { l.removeSubrange(r) }
            return l.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        }
        while lines.first?.isEmpty == true { lines.removeFirst() }
        while lines.last?.isEmpty == true { lines.removeLast() }
        let indent = lines.filter { !$0.isEmpty }.map { $0.prefix { $0 == " " }.count }.min() ?? 0
        if indent > 0 { lines = lines.map { $0.count >= indent ? String($0.dropFirst(indent)) : $0 } }
        return lines.joined(separator: "\n")
    }

    /// One command that a narrow screen hard-wrapped (no `\`, no heredoc): joined into one line.
    static func joinWrapped(_ s: String) -> String {
        let lines = s.components(separatedBy: "\n")
        guard lines.count > 1, !s.contains("<<"), !lines.dropLast().contains(where: { $0.hasSuffix("\\") }) else { return s }
        return lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static let starters: Set<String> = [
        "git", "cd", "npm", "npx", "pnpm", "yarn", "node", "python", "python3", "pip", "pip3", "bash", "sh", "zsh",
        "curl", "brew", "xcodebuild", "xcodegen", "swift", "ls", "cat", "open", "ssh", "scp", "docker", "kubectl",
        "helm", "make", "sed", "grep", "rg", "find", "tailscale", "sudo", "chmod", "mkdir", "cp", "mv", "rm", "tail",
        "head", "launchctl", "defaults", "export", "source", "go", "cargo", "uv", "gh", "claude", "codex", "kimi",
    ]

    /// Commands visible in a screen's text: `$ …` lines, Claude's `Bash(…)` tool lines, and lines that start with a
    /// well-known command. Newest last, no duplicates.
    /// ONR-31: a path an agent's narrow screen broke after a "/" ("! bash ~/Projects/" + "  _common/x.sh") is one line.
    static func joinBrokenPaths(_ lines: [String]) -> [String] {
        var out: [String] = []
        for l in lines {
            let t = l.trimmingCharacters(in: .whitespaces)
            if let last = out.last, last.hasSuffix("/"), !t.isEmpty, !t.contains(" ") || t.first != "/" {
                let head = t.prefix { !$0.isWhitespace }
                out[out.count - 1] = last + head + (head.count < t.count ? "\n" + t.dropFirst(head.count).trimmingCharacters(in: .whitespaces) : "")
                if let nl = out[out.count - 1].firstIndex(of: "\n") {   // keep the rest of the line as its own line
                    let rest = String(out[out.count - 1][out[out.count - 1].index(after: nl)...])
                    out[out.count - 1] = String(out[out.count - 1][..<nl])
                    out.append(rest)
                }
            } else {
                out.append(l)
            }
        }
        return out
    }

    /// ONR-31: a command inside prose: "Please run ! bash ~/x.sh." or "run `python3 y.py --dry-run` to check".
    private static let inlineBang = try! NSRegularExpression(pattern: #"(?:^|\s)!\s?([a-z][\w.-]*\s+\S.*?)(?:[.,;:]?(?:\s{2,}|\s+(?=[A-Z])|$))"#)
    private static let backticks = try! NSRegularExpression(pattern: #"`([^`\n]{3,})`"#)

    static func inline(_ line: String) -> String? {
        let r = NSRange(line.startIndex..., in: line)
        if let m = inlineBang.firstMatch(in: line, range: r), let g = Range(m.range(at: 1), in: line) {
            let c = String(line[g]).trimmingCharacters(in: .whitespaces)
            if let first = c.split(separator: " ").first, starters.contains(String(first)) {
                return c.replacingOccurrences(of: #"[.,;:]+$"#, with: "", options: .regularExpression)
            }
        }
        for m in backticks.matches(in: line, range: r) {
            guard let g = Range(m.range(at: 1), in: line) else { continue }
            let c = String(line[g]).trimmingCharacters(in: .whitespaces)
            if let first = c.split(separator: " ").first, starters.contains(String(first)), c.contains(" ") { return c }
        }
        return nil
    }

    static func detect(in text: String) -> [String] {
        var out: [String] = []
        for raw in joinBrokenPaths(text.components(separatedBy: "\n")) {
            var line = raw
            line = margin.stringByReplacingMatches(in: line, range: NSRange(line.startIndex..., in: line), withTemplate: "")
            var cmd: String?
            if let c = inline(line) {
                cmd = c
            } else if let r = line.range(of: #"Bash\((.+)\)\s*$"#, options: .regularExpression) {
                cmd = String(line[r].dropFirst(5).dropLast())
            } else if let r = line.range(of: #"^\s*(?:\$|❯)\s+"#, options: .regularExpression) {
                cmd = String(line[r.upperBound...])
            } else {
                let t = line.trimmingCharacters(in: .whitespaces)
                if let first = t.split(separator: " ").first, starters.contains(String(first)), t.count > first.count + 1,
                   !t.hasSuffix(".") || t.contains("&&") {
                    cmd = t
                }
            }
            if let c = cmd?.trimmingCharacters(in: .whitespaces), c.count >= 3 {
                out.removeAll { $0 == c }
                out.append(c)
            }
        }
        return Array(out.suffix(12))
    }

    static func isRisky(_ c: String) -> Bool {
        c.range(of: #"(^|[\s;&|])(sudo|rm\s+-[a-z]*r[a-z]*f|rm\s+-[a-z]*f[a-z]*r|git\s+push|git\s+reset\s+--hard|mkfs|dd\s+if=)"#,
                options: .regularExpression) != nil
    }
}

