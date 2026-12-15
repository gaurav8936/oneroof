import Foundation

/// ONR-65 · What an adversarial review covers: every git repo the session changed, wherever it started.
///
/// The loop used to diff one folder: the live work path (empty under roofd for most sessions) or else the folder
/// the session started in. Sessions start at ~/Projects, which is not a repo, so no review ever began and nothing
/// said so. A session is the unit: its start folder when that is a repo, the repo it is working in, the last repo it
/// was in, and the repo of every file it wrote (linked worktrees anywhere count as their own checkout).
public enum ReviewTargets {
    /// Ordered, unique repo roots. `repoRoot` maps a path to its repo (nil outside one); injected for tests.
    public static func repos(startFolder: String?, workRepo: String?, lastRepo: String?, writtenFiles: [String],
                             repoRoot: (String) -> String?) -> [String] {
        var out: [String] = []
        func add(_ r: String?) {
            guard let r, !r.isEmpty else { return }
            let s = (r as NSString).standardizingPath
            if !out.contains(s) { out.append(s) }
        }
        if let s = startFolder { add(repoRoot(s)) }
        if let w = workRepo { add(repoRoot(w)) }
        if let l = lastRepo { add(repoRoot(l)) }
        for f in writtenFiles { add(repoRoot(f)) }
        return out
    }

    /// One repo's state before this session's work. `fingerprint` nil: the repo was found after the session had
    /// already written to it, so everything changed since `head` (the commit it was on when the session launched)
    /// is this session's to review.
    public struct Baseline: Codable, Equatable, Sendable {
        public var head: String?
        public var fingerprint: String?
        public init(head: String?, fingerprint: String?) { self.head = head; self.fingerprint = fingerprint }
    }

    /// One repo's current state, as the git inspection reports it.
    public struct Snapshot: Equatable, Sendable {
        public var repo: String
        public var hasChanges: Bool
        public var fingerprint: String
        public var summary: String
        public init(repo: String, hasChanges: Bool, fingerprint: String, summary: String) {
            self.repo = repo; self.hasChanges = hasChanges; self.fingerprint = fingerprint; self.summary = summary
        }
    }

    /// The repos with work to review: changed, and not still exactly as they were at the baseline.
    public static func changed(_ snaps: [Snapshot], baselines: [String: Baseline]) -> [Snapshot] {
        snaps.filter { s in
            guard s.hasChanges, !s.fingerprint.isEmpty else { return false }
            if let b = baselines[s.repo]?.fingerprint, b == s.fingerprint { return false }
            return true
        }
    }

    /// One fingerprint over every changed repo (order-independent), and one summary that names each repo.
    public static func combined(_ changed: [Snapshot]) -> (fingerprint: String, summary: String) {
        let sorted = changed.sorted { $0.repo < $1.repo }
        let fp = sorted.map { "\($0.repo)=\($0.fingerprint)" }.joined(separator: "|")
        if sorted.count == 1 { return (fp, sorted[0].summary) }
        let summary = sorted.map { "### Repo \($0.repo)\n\n\($0.summary)" }.joined(separator: "\n\n")
        return (fp, "This session changed \(sorted.count) repositories. Review every one.\n\n" + summary)
    }
}
