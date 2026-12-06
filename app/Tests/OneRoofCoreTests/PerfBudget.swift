import XCTest
import Foundation

/// LAB-2768 · Timing budgets that stay honest on a shared, loaded Mac. A budget is asserted as before on a quiet
/// machine. When the machine is loaded (1-minute load average ≥ 0.5 per core, other lanes building) an overshoot of up
/// to 3× the budget is not failed: it is printed and appended to `app/build/test-artifacts/perf-notes.txt` with the
/// load, so the number is never hidden. Beyond 3× it fails regardless (a real regression does not hide behind load).
/// `ONEROOF_STRICT_PERF=1` asserts every budget, loaded or not.
enum PerfBudget {
    static let loadedPerCore = 0.5
    static let tolerance = 3.0

    /// The 1-minute load average divided by the core count.
    static var load: Double {
        var l = [Double](repeating: 0, count: 3)
        guard getloadavg(&l, 3) > 0 else { return 0 }
        return l[0] / Double(max(1, ProcessInfo.processInfo.activeProcessorCount))
    }
    static var strict: Bool { ProcessInfo.processInfo.environment["ONEROOF_STRICT_PERF"] == "1" }

    /// The median of `n` measurements (robust to one descheduled sample).
    static func median(_ n: Int, _ measure: () -> Double) -> Double {
        let xs = (0..<max(1, n)).map { _ in measure() }.sorted()
        return xs[xs.count / 2]
    }

    static var notes: URL {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let dir = app.appendingPathComponent("build/test-artifacts")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("perf-notes.txt")
    }

    /// Asserts `value ≤ budget`, or records it when the machine is loaded and it is within the tolerance.
    static func check(_ value: Double, le budget: Double, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        guard value > budget else { return }
        let l = load
        let msg = String(format: "%@: %.4g over its budget %.4g (load %.2f per core)", what, value, budget, l)
        if !strict, l >= loadedPerCore, value <= budget * tolerance {
            let note = "PERF NOTE (LAB-2768, not asserted: machine loaded) \(msg)\n"
            print(note)
            if let h = try? FileHandle(forWritingTo: notes) { h.seekToEndOfFile(); h.write(Data(note.utf8)); try? h.close() }
            else { try? note.write(to: notes, atomically: true, encoding: .utf8) }
            return
        }
        XCTFail(msg, file: file, line: line)
    }
}
