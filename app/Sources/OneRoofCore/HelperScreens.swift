import Foundation

// ONR-185 · the last screen of every managed helper (a subagent started with `roof session delegate`, any agent: Codex,
// Antigravity, Kimi, Claude …), kept on disk while it runs. A helper's session goes away when it finishes, and then its
// row had nothing of its own to show and opened the lead. With this, a finished helper's row shows its own last screen in
// the session panel, like a running one shows its live terminal (owner 2026-12-18: subagents work like companions).
public enum HelperScreens {
    /// Fixed, beside the delegation ledger.
    public static var defaultDir: String { NSHomeDirectory() + "/Library/Application Support/One Roof/helper-screens" }
    /// How often a running helper's screen is copied.
    public static let interval: TimeInterval = 5
    /// Screens older than this are removed when a new one is written.
    public static let keepFor: TimeInterval = 30 * 24 * 3600

    public static func path(_ helperId: String, dir: String = defaultDir) -> String {
        dir + "/" + helperId.replacingOccurrences(of: "/", with: "_") + ".txt"
    }

    /// Writes the screen when it changed; true when it wrote.
    @discardableResult
    public static func save(_ text: String, for helperId: String, dir: String = defaultDir) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !helperId.isEmpty else { return false }
        let p = path(helperId, dir: dir)
        if let old = try? String(contentsOfFile: p, encoding: .utf8), old == t { return false }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return (try? t.write(toFile: p, atomically: true, encoding: .utf8)) != nil
    }

    public static func load(_ helperId: String, dir: String = defaultDir) -> String? {
        try? String(contentsOfFile: path(helperId, dir: dir), encoding: .utf8)
    }

    /// The first of `ids` that has a saved screen (a helper is known by its session id or its runtime id).
    public static func existing(_ ids: [String?], dir: String = defaultDir) -> String? {
        ids.compactMap { $0 }.first { FileManager.default.fileExists(atPath: path($0, dir: dir)) }
    }

    /// Removes screens not written for `keepFor`.
    public static func prune(dir: String = defaultDir, now: Date = Date()) {
        let fm = FileManager.default
        for n in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where n.hasSuffix(".txt") {
            let p = dir + "/" + n
            if let m = (try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date, now.timeIntervalSince(m) > keepFor {
                try? fm.removeItem(atPath: p)
            }
        }
    }
}
