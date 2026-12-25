import Foundation

/// ONR-62 · A session's reviewers and helpers end when their parent ends, however it ended.
///
/// ONR-47 cascaded only from the Mac's own Close / Remove / Delete buttons. A parent that ended any other way (the
/// agent's `/exit`, the iPhone's power button, a close through the bridge, a crash) left its review and helper
/// sessions running, and with their parent gone they showed indented under whatever row sat above them (ONR-55).
/// This rule is path-independent: every minute, an agent session whose parent's agent has been gone for `grace`
/// is closed.
///
/// ONR-117: what an agent started with `roof session run` (a helper, a dev server) ends with it too.
///
/// "Gone" is not "idle": a parent that is idle or finished its turn still has a live agent, so a reviewer still
/// working after its coder went quiet is left alone (the ONR-47 quiet rule).
public enum ParentEndedSweep {
    public struct Row: Equatable, Sendable {
        public var id: String
        public var parentId: String?
        /// The row is an agent session (reviewers, helpers). Plain terminals are the owner's shells and never swept.
        public var isAgent: Bool
        /// The row's agent process is running now.
        public var agentLive: Bool
        /// The row still holds a runtime session (live agent, or a shell left after the agent ended).
        public var hasRuntime: Bool
        /// ONR-117: a plain session an agent started (`roof session run`, the delegate door), adopted under its parent
        /// (LAB-2920). It belongs to its parent's crew and ends with it; terminals the owner opens never are.
        public var startedByAgent: Bool
        public init(id: String, parentId: String?, isAgent: Bool, agentLive: Bool, hasRuntime: Bool, startedByAgent: Bool = false) {
            self.id = id; self.parentId = parentId; self.isAgent = isAgent; self.agentLive = agentLive; self.hasRuntime = hasRuntime
            self.startedByAgent = startedByAgent
        }
    }

    /// One minute: long enough that an agent restarting in place (`claude --resume`) or a poll that misses a beat is
    /// never read as an ending.
    public static let grace: TimeInterval = 60

    /// Update `endedSince` (parent id → when its agent was first seen gone) from this poll, and return the child ids
    /// to close now, nearest first. A parent whose agent is live again is forgotten. A parent missing from `rows`
    /// (removed or deleted forever) counts as ended.
    public static func due(rows: [Row], endedSince: inout [String: Date], now: Date) -> [String] {
        let byId = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let parents = Set(rows.compactMap(\.parentId))
        // Forget parents that came back or are no longer anyone's parent.
        for (p, _) in endedSince where byId[p]?.agentLive == true || !parents.contains(p) { endedSince[p] = nil }
        var out: [String] = []
        for p in parents.sorted() {
            if byId[p]?.agentLive == true { continue }
            // A plain terminal never has an agent; what it started lives on its own terms (LAB-2920 adoption).
            if let parent = byId[p], !parent.isAgent { endedSince[p] = nil; continue }
            let since = endedSince[p] ?? now
            endedSince[p] = since
            guard now.timeIntervalSince(since) >= grace else { continue }
            let tree = SessionTree.descendants(of: p, parents: rows.map { ($0.id, $0.parentId) })
            for c in tree {
                guard let r = byId[c], r.isAgent || r.startedByAgent, r.hasRuntime, !out.contains(c) else { continue }
                out.append(c)
            }
        }
        return out
    }

    /// Review R1 #5 · the parents whose agent has been gone for `grace`: their own review loops stop with their
    /// reviewers (otherwise the loop later reports "reviewer finished without its verdict" on a session that ended).
    public static func endedPastGrace(endedSince: [String: Date], now: Date) -> [String] {
        endedSince.filter { now.timeIntervalSince($0.value) >= grace }.map(\.key).sorted()
    }
}
