import Foundation

// Foundation-only logic behind Polish.swift, tested on the Mac by Tests/run.sh.

// LAB-2782 · Comment on a diff line
/// The new-file line number of each diff line (nil for removed lines and headers), from the `@@ -a,b +c,d @@` hunks.
enum DiffLines {
    static func numbers(_ lines: [String]) -> [Int?] {
        var next: Int?
        return lines.map { l in
            if l.hasPrefix("@@") {
                if let r = l.range(of: #"\+(\d+)"#, options: .regularExpression), let n = Int(l[r].dropFirst()) { next = n }
                return nil
            }
            guard let n = next, !l.hasPrefix("+++"), !l.hasPrefix("---") else { return nil }
            if l.hasPrefix("-") { return nil }
            next = n + 1
            return n
        }
    }

    static func prompt(path: String, line: Int?, code: String, note: String) -> String {
        let at = line.map { "\(path):\($0)" } ?? path
        let snippet = code.trimmingCharacters(in: .whitespaces)
        return "In \(at) (`\(snippet.prefix(120))`): \(note)"
    }
}

/// LAB-2783 · what read-aloud says.
enum SpeakText {
    /// Prose only: fenced code becomes "code block", inline backticks and markdown marks are dropped.
    static func clean(_ text: String) -> String {
        var out: [String] = []
        var inFence = false
        for line in text.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                if !inFence { out.append("(code block)") }
                inFence.toggle()
                continue
            }
            if !inFence { out.append(line) }
        }
        return out.joined(separator: "\n")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "#", with: "")
    }

}
