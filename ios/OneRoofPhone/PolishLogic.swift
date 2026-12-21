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

// LAB-2841 · the terminal size follows whoever types (owner's option A). With helper 0.10.1+ the phone is told the
// session's size and shows it at that size, fitted to its width; only its typing makes the session take the phone's
// own size. Foundation-only so Tests/run.sh checks it on the Mac.
enum TerminalFit {
    /// The smallest text the fit goes to; below it the terminal pans sideways.
    static let minFont = 6.0

    /// The largest text size ≤ `maxFont` (not under `minFont`) at which `cols` cells fit `width`, in quarter points.
    /// `cellWidth(size)` is one cell's width at that text size (pixel-snapped, so not linear).
    static func font(cols: Int, width: Double, maxFont: Double, minFont: Double = minFont,
                     cellWidth: (Double) -> Double) -> Double {
        guard cols > 0, width > 0, maxFont > minFont else { return maxFont }
        func fits(_ f: Double) -> Bool { Double(cols) * cellWidth(f) <= width }
        if fits(maxFont) { return maxFont }
        var f = max(minFont, (maxFont * width / (Double(cols) * cellWidth(maxFont)) * 4).rounded(.down) / 4)
        while f > minFont, !fits(f) { f = max(minFont, f - 0.25) }
        while f + 0.25 <= maxFont, fits(f + 0.25) { f += 0.25 }
        return f
    }

    /// The phone's own cols × rows in `width` × `height` with cells of `cellW` × `cellH` (what SwiftTerm would make).
    static func natural(width: Double, height: Double, cellW: Double, cellH: Double) -> (cols: Int, rows: Int) {
        (max(1, Int(width / max(cellW, 1))), max(1, Int(height / max(cellH, 1))))
    }

    /// The terminal view's size for cols × rows cells: half a cell over, so the view's own Int(size / cell) gives
    /// exactly cols × rows.
    static func frame(cols: Int, rows: Int, cellW: Double, cellH: Double) -> (width: Double, height: Double) {
        ((Double(cols) + 0.5) * cellW, (Double(rows) + 0.5) * cellH)
    }

    /// The helper's `{"type":"size","cols","rows","yours"}` (0.10.1+), or nil for anything else.
    static func size(_ j: [String: Any]) -> (cols: Int, rows: Int, yours: Bool)? {
        guard j["type"] as? String == "size", let c = j["cols"] as? Int, let r = j["rows"] as? Int,
              (1..<1000).contains(c), (1..<1000).contains(r) else { return nil }
        return (c, r, j["yours"] as? Bool ?? false)
    }
}

/// ONR-216 · decides when the phone takes a wide session's size so text stays readable without fighting the Mac.
/// - On every open/reconnect: once the socket is live (`ready`) and receives a wide, unowned size (`fittedFont < 0.85 * userFont`),
///   takes the size once (never burned while disconnected or before `welcome`).
/// - While connected, if the Mac takes the size back (`yours == false`), stays passive while idle (respects LAB-2841).
/// - If the person actively scrolls on the phone while the session is shrunk (and this session previously honoured
///   ownership, so read-only mirrors like tmux are never spammed), takes the size once to restore readable text.
struct TerminalSizeTake: Equatable {
    private(set) var ready = false
    private(set) var holdsSize = false
    private(set) var tookOnConnection = false
    private(set) var everTook = false
    private(set) var everHeld = false
    private(set) var tookOnScroll = false

    mutating func connectionOpened() {
        ready = false
        holdsSize = false
        tookOnConnection = false
        tookOnScroll = false
    }

    mutating func disconnected() {
        ready = false
        holdsSize = false
    }

    mutating func markReady() {
        ready = true
    }

    mutating func sizeUpdated(yours: Bool) {
        holdsSize = yours
        if yours {
            everHeld = true
            tookOnScroll = false
        }
    }

    mutating func shouldTakeOnLayout(started: Bool, hasSocket: Bool, fittedFont: Double, userFont: Double) -> Bool {
        guard started, hasSocket, ready, !holdsSize, !tookOnConnection, fittedFont < userFont * 0.85 else { return false }
        tookOnConnection = true
        everTook = true
        return true
    }

    mutating func shouldTakeOnScroll(started: Bool, hasSocket: Bool, fittedFont: Double, userFont: Double) -> Bool {
        guard started, hasSocket, ready, !holdsSize, everHeld, !tookOnScroll, fittedFont < userFont * 0.85 else { return false }
        tookOnScroll = true
        everTook = true
        return true
    }
}
