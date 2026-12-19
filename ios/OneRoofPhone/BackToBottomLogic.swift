// ONR-212 · Back to bottom judged from the agent's own screen, not from a count of the phone's wheel steps.
// Foundation only, so `bash ios/Tests/run.sh` tests it on the Mac.
import Foundation

enum BackToBottom {
    /// Where an agent's own "jump to bottom" line sits on its screen (0-based row and column, in characters).
    struct Marker: Equatable {
        let row: Int
        let col: Int
        let length: Int
        var center: Int { col + length / 2 }
    }

    /// Claude Code draws "Jump to bottom (click) ↓" just above its input box while its view is scrolled back.
    static let phrase = "Jump to bottom"
    /// The line lives at the foot of the screen; text higher up (a conversation that quotes it) is not the line.
    static let footRows = 10

    /// The agent's jump-to-bottom line, if the screen shows one in its last `footRows` rows.
    static func marker(in rows: [String]) -> Marker? {
        guard !rows.isEmpty else { return nil }
        for r in stride(from: rows.count - 1, through: max(0, rows.count - footRows), by: -1) {
            let line = rows[r]
            // Review R1 #2: every occurrence on the row; the line is drawn over scrolled-back text, which may itself
            // name the phrase to the left of the real one
            var cursor = line.startIndex
            while let range = line.range(of: phrase, range: cursor..<line.endIndex) {
                cursor = range.upperBound
                let tail = line[range.upperBound...]
                // the real line says how (click) and where (↓); a sentence that merely names it does not
                guard tail.hasPrefix(" (click)") || tail.prefix(12).contains("↓") else { continue }
                let col = line.distance(from: line.startIndex, to: range.lowerBound)
                var length = phrase.count
                if let arrow = tail.prefix(12).firstIndex(of: "↓") {
                    length = line.distance(from: range.lowerBound, to: arrow) + 1
                } else if tail.hasPrefix(" (click)") {
                    length += " (click)".count
                }
                return Marker(row: r, col: col, length: length)
            }
        }
        return nil
    }

    /// Review R1 #3: a screen row with exactly one Character per terminal column (a wide character's second cell, an
    /// empty or unreadable cell become a space), so a found column is the terminal's column.
    static func row(cells: [Character?]) -> String {
        String(cells.map { c -> Character in
            guard let c, c != "\u{0}" else { return " " }
            return c
        })
    }

    /// Review R1 #1: when the agent's line goes away the agent is at its newest line: any downward scroll still
    /// queued stops there (an agent without mouse reporting would otherwise get hundreds of Down-arrow keys).
    static func pendingAfter(markerWas: Bool, markerIs: Bool, pending: Double) -> Double {
        markerWas && !markerIs && pending < 0 ? 0 : pending
    }

    /// A tap on the line (one cell of slack either side) counts as a tap on it.
    static func hit(_ m: Marker, row: Int, col: Int) -> Bool {
        row == m.row && col >= m.col - 1 && col <= m.col + m.length
    }

    /// Away from the newest line: the agent says so, or (an agent that draws no such line) the phone took it back.
    static func away(alternate: Bool, scrolledBack: Int, marker: Marker?, phoneAway: Bool) -> Bool {
        alternate ? (marker != nil || scrolledBack > 0) : phoneAway
    }

    /// The phone's step count after a fresh look at the screen: when the agent's line goes away, the agent is at its
    /// newest line whatever the count says (it drifts: the Mac scrolled, a reattach, dropped steps).
    static func stepsAfter(markerWas: Bool, markerIs: Bool, scrolledBack: Int) -> Int {
        markerWas && !markerIs ? 0 : scrolledBack
    }
}
