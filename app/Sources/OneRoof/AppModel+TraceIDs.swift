import Foundation
import OneRoofCore

/// ONR-151 · IDs at every level (LangSmith naming): turns per session, the env every launch carries, the popover data.
extension AppModel {
    private static var turnsByThread: [String: TraceTurns] = [:]

    func traceTurns(thread: String) -> TraceTurns {
        if let t = Self.turnsByThread[thread] { return t }
        let t = TraceTurns.load(thread: thread)
        Self.turnsByThread[thread] = t
        return t
    }

    /// The session at the top of `item`'s tree (a companion's or helper's lead; a lead itself).
    func traceRoot(_ item: BoardItem) -> BoardItem {
        var cur = item, seen = Set<String>()
        while let p = cur.session.parentSessionId, !seen.contains(p), let up = self.item(p) { seen.insert(cur.id); cur = up }
        return cur
    }

    /// Every 3 s with the heartbeat: each live lead's status opens and closes its turns.
    func tickTraceTurns(now: Date = Date()) {
        for item in items where item.session.parentSessionId == nil && item.session.agent.isAgent && item.liveAgent != nil {
            let thread = TraceIDs.threadId(session: item.id)
            var t = traceTurns(thread: thread)
            if t.observe(item.status, at: now) {
                Self.turnsByThread[thread] = t
                t.save()
            }
        }
    }

    /// The trace variables for a session One Roof launches: a lead gets its thread; a child (companion) also gets its
    /// run, the turn it starts in and its parent's run (the lead's run in that turn).
    func traceEnv(for s: Session) -> [String: String] {
        guard let lead = s.parentSessionId.flatMap({ self.item($0) }).map(traceRoot) else {
            return [TraceIDs.threadEnv: TraceIDs.threadId(session: s.id)]
        }
        let thread = TraceIDs.threadId(session: lead.id)
        var env = [TraceIDs.threadEnv: thread, TraceIDs.runEnv: TraceIDs.runId(thread: thread, member: s.id)]
        if let turn = traceTurns(thread: thread).current {
            env[TraceIDs.traceEnv] = turn.traceId
            env[TraceIDs.parentRunEnv] = turn.traceId
        }
        return env
    }

    var traceProject: String {
        TraceIDs.project(version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
    }

    func traceInfo(lead item: BoardItem) -> TraceInfo {
        if item.session.parentSessionId != nil { return traceInfo(child: item) }
        return TraceInfo.lead(sessionId: item.id, name: item.session.name, agent: item.session.agent.displayName,
                              model: item.session.model, runtime: item.session.runtimeId ?? item.liveAgent,
                              agentSessionId: item.session.conversationId,
                              turns: traceTurns(thread: TraceIDs.threadId(session: item.id)), project: traceProject)
    }

    /// A child session shown as its own row (a companion or helper selected in the list).
    func traceInfo(child item: BoardItem) -> TraceInfo {
        let lead = traceRoot(item)
        let role = SessionAgentGroups.kind(ofChild: item).map(Self.roleWord) ?? "child"
        let parent = item.session.parentSessionId.flatMap { $0 == lead.id ? nil : self.item($0) }
        return TraceInfo.member(leadSessionId: lead.id, member: item.id, title: "\(item.session.name) · \(role)", role: role,
                                agent: item.session.agent.displayName, model: item.session.model,
                                runtime: item.session.runtimeId ?? item.liveAgent, agentSessionId: item.session.conversationId,
                                startedAt: item.session.launchedAt, parentMember: parent.map { ($0.id, $0.session.launchedAt) },
                                turns: traceTurns(thread: TraceIDs.threadId(session: lead.id)), project: traceProject)
    }

    /// A row of a lead's crew tree.
    func traceInfo(lead: BoardItem, member m: SessionAgentMember, group: SessionAgentGroupKind) -> TraceInfo {
        let role = Self.roleWord(group)
        let turns = traceTurns(thread: TraceIDs.threadId(session: lead.id))
        switch m.target {
        case .session(let id):
            if let c = item(id) { return traceInfo(child: c) }
            return TraceInfo.member(leadSessionId: lead.id, member: id, title: "\(m.title) · \(role)", role: role,
                                    agent: m.agent?.displayName, model: nil, runtime: id, agentSessionId: nil,
                                    startedAt: m.startedAt, turns: turns, project: traceProject)
        case .subagent(_, let sid):
            return TraceInfo.member(leadSessionId: lead.id, member: "auto:" + sid, title: "\(m.title) · subagent (the agent's own)",
                                    role: "subagent", agent: lead.session.agent.displayName, model: nil, runtime: nil,
                                    agentSessionId: sid, startedAt: m.startedAt, turns: turns, project: traceProject)
        case .lead, .finishedHelper:   // ONR-185: a finished helper keeps the IDs it had as a managed row
            let member = m.id.hasPrefix("managed:") ? String(m.id.dropFirst("managed:".count)) : m.id
            return TraceInfo.member(leadSessionId: lead.id, member: member, title: "\(m.title) · \(role)", role: role,
                                    agent: m.agent?.displayName, model: nil, runtime: member.hasPrefix("roof-") ? member : nil,
                                    agentSessionId: nil, startedAt: m.startedAt, turns: turns, project: traceProject)
        }
    }

    static func roleWord(_ g: SessionAgentGroupKind) -> String {
        switch g {
        case .companions: return "companion"
        case .subagents: return "subagent"
        case .helpers: return "helper"
        case .background: return "background"
        }
    }
}
