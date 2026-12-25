import Foundation

/// ONR-65 · What an adversarial review covers: every git repo the session changed, wherever it started.
///
/// The loop used to diff one folder: the live work path (empty under roofd for most sessions) or else the folder
/// the session started in. Sessions start at ~/Projects, which is not a repo, so no review ever began and nothing
/// said so. A session is the unit: its start folder when that is a repo, the repo it is working in, the last repo it
/// was in, and the repo of every file it wrote (linked worktrees anywhere count as their own checkout).
public enum ReviewTargets {
    /// Ordered, unique repo roots. `repoRoot` maps a path to its repo (nil outside one); injected for tests.
    /// ONR-116 (validation 2026-12-17) · the git worktree a folder sits in (the folder holding a `.git` FILE, walking up),
    /// or nil. A session started inside a worktree commits there; `Workspace.repoRoot` maps it to its main checkout
    /// (right for grouping), so the review adds the worktree itself.
    /// ONR-161 · the main checkout of `worktree` (`<repo>/.worktrees/<unit>` → `<repo>`) leaves `targets` unless one of
    /// `writtenFiles` is inside it (outside the worktree).
    public static func dropMainCheckout(_ targets: [String], worktree: String, writtenFiles: [String]) -> [String] {
        let wt = (worktree as NSString).standardizingPath
        let parent = (wt as NSString).deletingLastPathComponent
        guard parent.hasSuffix("/.worktrees") else { return targets }
        let main = (parent as NSString).deletingLastPathComponent
        // Review R3 (Codex): a file in another worktree of the same repo (<repo>/.worktrees/B) is not a main-checkout write.
        let wroteInMain = writtenFiles.contains {
            let f = ($0 as NSString).standardizingPath
            return f.hasPrefix(main + "/") && !f.hasPrefix(main + "/.worktrees/")
        }
        return wroteInMain ? targets : targets.filter { ($0 as NSString).standardizingPath != main }
    }

    public static func worktreeRoot(of path: String, fm: FileManager = .default) -> String? {
        var p = (path as NSString).standardizingPath
        while p.count > 1 {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: p + "/.git", isDirectory: &isDir) { return isDir.boolValue ? nil : p }
            p = (p as NSString).deletingLastPathComponent
        }
        return nil
    }

    /// ONR-116 · every git repo in the workspace (a folder holding a `.git` folder), at most `depth` levels below
    /// `root`, never inside `.worktrees`, `node_modules`, build or hidden folders. The review looks in them for this
    /// session's own commits, so work done with `git -C` or absolute paths, outside the start folder, is reviewed too.
    public static func workspaceRepos(root: String, depth: Int = 3, fm: FileManager = .default) -> [String] {
        var out: [String] = []
        func walk(_ dir: String, _ level: Int) {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: dir + "/.git", isDirectory: &isDir), isDir.boolValue { out.append(dir); return }
            guard level < depth, let kids = try? fm.contentsOfDirectory(atPath: dir) else { return }
            for k in kids.sorted() where !k.hasPrefix(".") && !["node_modules", "build", "DerivedData", "Vendor", "scratchpad"].contains(k) {
                let p = (dir as NSString).appendingPathComponent(k)
                if fm.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue { walk(p, level + 1) }
            }
        }
        walk((root as NSString).standardizingPath, 0)
        return out
    }

    /// ONR-116 · a repo's git activity since `since`: its HEAD log, or any linked worktree's, changed after it.
    public static func touched(repo: String, since: Date, fm: FileManager = .default) -> Bool {
        func newer(_ p: String) -> Bool {
            ((try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date).map { $0 >= since } ?? false
        }
        if newer(repo + "/.git/logs/HEAD") { return true }
        let wts = repo + "/.git/worktrees"
        return ((try? fm.contentsOfDirectory(atPath: wts)) ?? []).contains { newer(wts + "/" + $0 + "/logs/HEAD") }
    }

    /// ONR-116 · the Crew header's line while the companions have no repo to check yet.
    public static let waitingNote = "Companions are waiting: this session has not worked in a git repo One Roof can see yet. Work in a repo (or commit with the session's project code) and the review starts."

    /// ONR-115 · the companions to start on standby: the wanted agents that have no live review session yet.
    public static func standbyMissing(wanted: [AgentKind], liveReviewers: [AgentKind]) -> [AgentKind] {
        var seen = Set<AgentKind>(), out: [AgentKind] = []
        for a in wanted where !liveReviewers.contains(a) && seen.insert(a).inserted { out.append(a) }
        return out
    }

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
        /// ONR-83 review R3 #5 · files already deleted (and not by this session) when the baseline was taken; never
        /// its work, even if a later edit next to them updates their folder's date.
        public var deletedBefore: [String]?
        public init(head: String?, fingerprint: String?, deletedBefore: [String]? = nil) {
            self.head = head; self.fingerprint = fingerprint; self.deletedBefore = deletedBefore
        }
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

    /// ONR-83 · the linked worktrees in `git worktree list --porcelain` output (the main checkout, listed first, and
    /// `main` itself are left out). A session that commits in `<repo>/.worktrees/<unit>` is reviewed there.
    public static func linkedWorktrees(porcelain: String, main: String) -> [String] {
        let m = (main as NSString).standardizingPath
        var out: [String] = [], first = true
        for line in porcelain.split(separator: "\n", omittingEmptySubsequences: true) where line.hasPrefix("worktree ") {
            let path = (String(line.dropFirst("worktree ".count)) as NSString).standardizingPath
            defer { first = false }
            if first || path == m { continue }
            out.append(path)
        }
        return out
    }

    /// ONR-83 review R2 #5 · when `rel` (relative to `repo`) last changed: its own modification date, or for a deleted
    /// file the date of its nearest folder that still exists (deleting a file updates its folder's date). Nil only
    /// when nothing up to the repo root exists.
    public static func evidenceDate(_ rel: String, in repo: String, modified: (String) -> Date?) -> Date? {
        var p = (repo as NSString).appendingPathComponent(rel)
        let root = (repo as NSString).standardizingPath
        if let d = modified(p) { return d }
        while (p as NSString).length > (root as NSString).length {
            p = (p as NSString).deletingLastPathComponent
            if let d = modified(p) { return d }
        }
        return nil
    }

    /// ONR-83 · the changed paths that are this session's: changed at or after `since` (its launch). A file that was
    /// already lying around (untracked notes, another session's edits) is not the session's work. A path with no
    /// modification date (deleted) counts. No `since`: every path counts, as before.
    public static func sessionPaths(_ entries: [(path: String, modified: Date?)], since: Date?) -> [String] {
        guard let since else { return entries.map(\.path) }
        return entries.filter { e in e.modified.map { $0 >= since.addingTimeInterval(-1) } ?? true }.map(\.path)
    }

    /// ONR-210 · how far a repo is the session's own, which decides whose uncommitted files in it count.
    public enum Ownership: Equatable, Sendable {
        /// The linked worktree the session started in: nobody else writes there, every change since launch is its.
        case worktree
        /// The repo the session started in (a shared checkout): the files it wrote; every change since launch only
        /// when One Roof saw it write none there (an agent whose edits One Roof cannot read).
        case start
        /// Any other repo it reaches (wrote a file in, committed in): only the files it wrote.
        case other
    }

    public static func ownership(of repo: String, startFolder: String?, worktreeRoot: (String) -> String?,
                                 repoRoot: (String) -> String?) -> Ownership {
        let r = (repo as NSString).standardizingPath
        guard let s = startFolder, !s.isEmpty else { return .other }
        if let wt = worktreeRoot(s) { return (wt as NSString).standardizingPath == r ? .worktree : .other }
        // Review R1 #2: a start folder inside `<repo>/.worktrees/<unit>` whose worktree was removed (merged, cleaned up)
        // never makes the main checkout the session's own: that is where other sessions' edits are.
        if ((s as NSString).standardizingPath + "/").contains("/.worktrees/") { return .other }
        if let root = repoRoot(s), (root as NSString).standardizingPath == r { return .start }
        return .other
    }

    /// ONR-210 · the changed paths (relative to `repo`) that are this session's own uncommitted work. Files another
    /// process writes (a daily security scan's reports, another session's edits in a shared checkout) are not, so they
    /// never start a round, and when that other session commits them the session's diff does not change either.
    /// `written` holds absolute paths (the files One Roof saw the session write).
    public static func ownPaths(_ paths: [String], repo: String, written: [String], ownership: Ownership) -> [String] {
        if ownership == .worktree { return paths }
        let root = (repo as NSString).standardizingPath + "/"
        let mine = Set(written.compactMap { w -> String? in
            let p = (w as NSString).standardizingPath
            // Review R1 #1: a file in a linked worktree (`<repo>/.worktrees/<unit>/…`) is not a write in the checkout.
            return p.hasPrefix(root) && !p.hasPrefix(root + ".worktrees/") ? String(p.dropFirst(root.count)) : nil
        })
        if ownership == .start && mine.isEmpty { return paths }
        return paths.filter { mine.contains($0) }
    }

    /// ONR-210 · what the review needs to tell a session's own uncommitted files from everyone else's.
    public struct SessionWork: Equatable, Sendable {
        public var startFolder: String?
        public var written: [String]
        public init(startFolder: String?, written: [String]) { self.startFolder = startFolder; self.written = written }
        /// Everything counts (tests, and callers from before ONR-210).
        public static let everything = SessionWork(startFolder: nil, written: [], all: true)
        private var all = false
        private init(startFolder: String?, written: [String], all: Bool) {
            self.startFolder = startFolder; self.written = written; self.all = all
        }
        public func paths(_ paths: [String], in repo: String) -> [String] {
            if all { return paths }
            let o = ReviewTargets.ownership(of: repo, startFolder: startFolder,
                                            worktreeRoot: { ReviewTargets.worktreeRoot(of: $0) },
                                            repoRoot: { Workspace.repoRoot(for: $0) })
            return ReviewTargets.ownPaths(paths, repo: repo, written: written, ownership: o)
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

/// ONR-115 · a companion started with its lead, before there is anything to check (owner 2026-12-17: "the companion
/// team should get created along with the main session"). It waits; the first round's prompt goes into this session.
public enum CompanionStandby {
    public static func brief(roleTitle: String, leadName: String, leadAgent: String, repo: String) -> String {
        """
        You are the \(roleTitle) for the One Roof session "\(leadName)" (\(leadAgent)), which works in \(repo).
        One Roof will send you each change to check, with its round number and the file to write your verdict to.
        Until then, wait: read nothing, run nothing, change nothing. Reply only: Ready.
        """
    }
}
