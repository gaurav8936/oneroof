import Foundation

/// LAB-2955 · the `flashback-nightly` loop: a One Roof loop (roofd runs it, Mine in Loops) whose check runs
/// `oneroof-flashback digest` at 05:00 and passes when the digest is written. No agent round: the check is the work,
/// so a run is "Done: the check already passed" or a failure with the tool's words. The app registers it once
/// (`ensure`), and points its check at the bundled tool again if the app moved; your edits to anything else stay.
public enum FlashbackLoop {
    public static let id = "flashback-nightly"
    public static let hour = 5, minute = 0

    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    public static func check(tool: String) -> String { quote(tool) + " digest" }

    public static func definition(tool: String, repoPath: String, now: Date = Date()) -> Loop {
        var l = Loop(id: id, name: id, title: "Flashback nightly digest", origin: .mine,
                     goal: "Each morning Home's Flashback shows the last 24 h on this Mac (did, shipped, learned, drift), from a digest written at 05:00 under its cost cap.",
                     check: check(tool: tool), repoPath: repoPath, agent: .claude,
                     roundPrompt: "",
                     trigger: .at(hour: hour, minute: minute),
                     limits: LoopLimits(maxRounds: 1, maxDuration: 15 * 60, sameFailureStop: 2),
                     pinned: false, state: .waiting, createdAt: now, checkTimeout: 600)
        l.kind = "reporter"
        l.act = "none"
        l.tags = ["flashback", "mac"]
        return l
    }

    /// The registered loop's check names another tool path (the app moved or was rebuilt elsewhere).
    public static func needsUpdate(_ l: Loop, tool: String) -> Bool { l.check != check(tool: tool) }

    /// Register the loop in `store` (once), or re-point its check at `tool`. Returns what it did, in plain words.
    @discardableResult
    public static func ensure(store: LoopStore, tool: String, repoPath: String) throws -> String {
        if let cur = store.load(id) {
            guard needsUpdate(cur, tool: tool) else { return "registered" }
            _ = try store.update(id) { $0.check = check(tool: tool) }
            return "check re-pointed at \(tool)"
        }
        try store.save(definition(tool: tool, repoPath: repoPath))
        return "registered (nightly 05:00)"
    }
}
