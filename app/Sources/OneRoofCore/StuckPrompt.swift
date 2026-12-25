import Foundation

// ONR-108 · the stuck-prompt watchdog (always on, whatever the setting). A session One Roof launched that shows a
// "trust this folder?" or a permission prompt for more than 20 seconds becomes ONE Inbox card naming the session and
// what it waits for; a companion that waits is marked "waiting for you" on its lead's Crew tab. It only reports: it
// never answers the prompt (app rules §9).

public enum StuckPrompt {
    public enum Kind: String, Codable, Sendable { case trust, permission }

    /// What a session waits on, read off its screen.
    public struct Seen: Equatable, Sendable {
        public var kind: Kind
        /// The prompt's own question ("Do you trust the contents of this directory?").
        public var question: String
        public init(kind: Kind, question: String) { self.kind = kind; self.question = question }
    }

    /// A session that has waited long enough to report.
    public struct Report: Equatable, Sendable {
        public var sessionId: String
        public var kind: Kind
        public var question: String
        public var since: Date
        public init(sessionId: String, kind: Kind, question: String, since: Date) {
            self.sessionId = sessionId; self.kind = kind; self.question = question; self.since = since
        }
    }

    public static let threshold: TimeInterval = 20

    /// Pattern prefix of the Inbox card the watchdog files (a Decision, so the Inbox draws it as it draws any ask).
    public static let decisionPrefix = "stuck:"

    /// The trust questions of the tools One Roof starts (texts read from each CLI on this Mac, 2026-12-17):
    /// Claude "Is this a project you created or one you trust?" / "Do you trust the files in this folder?" ·
    /// Codex "Do you trust the contents of this directory?" · Gemini "Do you trust this folder?" ·
    /// Antigravity "Trust this folder?" / "Do you trust the contents of this project?" · Kimi "Trust this project?".
    static let trustPattern = try! NSRegularExpression(
        pattern: #"(do you trust (the (files|contents) (in|of) )?(this|the) (folder|directory|project|workspace))|(trust this (folder|project|workspace|directory)\?)|(is this a project you created or one you trust)|(allow codex to work in this folder)"#,
        options: [.caseInsensitive])

    /// The trust question at the bottom of a screen, or nil. Only the last 25 non-empty lines count: a prompt that
    /// scrolled away was answered.
    public static func trustQuestion(_ text: String) -> String? {
        let lines = TerminalText.lines(text).map { TerminalText.unboxed($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        for l in lines.suffix(25).reversed() {
            let ns = l as NSString
            if trustPattern.firstMatch(in: l, range: NSRange(location: 0, length: ns.length)) != nil {
                // "Yes, I trust this folder" is an option: the question is the line with a "?" above it, else the option.
                return l.hasPrefix("Yes") || l.hasPrefix("❯") || l.first?.isNumber == true
                    ? (lines.suffix(25).last { $0.contains("?") } ?? l) : l
            }
        }
        return nil
    }

    /// What `text` shows the session waiting on: a trust prompt first, then any permission prompt One Roof reads.
    public static func read(_ text: String, agent: AgentKind) -> Seen? {
        if let q = trustQuestion(text) { return Seen(kind: .trust, question: String(q.prefix(200))) }
        if let m = DecisionMatcher.match(text, agent: agent) { return Seen(kind: .permission, question: String(m.question.prefix(200))) }
        return nil
    }

    /// The card's question: "<session> waits for you: <what>".
    public static func headline(name: String, _ r: Report) -> String {
        let what = r.kind == .trust ? "asks whether to trust its folder" : "waits on a permission prompt"
        return "\(name) \(what): \(r.question)"
    }

    /// The Inbox card for a report (an ask with no options: open the session to answer it there).
    public static func decision(_ r: Report, name: String, agent: AgentKind, repo: String, now: Date) -> Decision {
        let why = r.kind == .trust
            ? "\(agent.displayName) stopped on its \"trust this folder?\" question and has waited \(Int(now.timeIntervalSince(r.since))) s. One Roof does not answer it for you: open the session and answer there, or turn on Settings › Agents › No waiting: trust and fences."
            : "\(agent.displayName) has waited \(Int(now.timeIntervalSince(r.since))) s on a permission prompt. Open the session and answer there."
        return Decision(sessionId: r.sessionId, agent: agent, kind: .other, why: why, touches: "Nothing runs until you answer in the session.",
                        risk: .low, ifNo: "The session keeps waiting.", pattern: decisionPrefix + headline(name: name, r),
                        repo: Workspace.repoLabel(for: repo), askedAt: now)
    }
}

public extension Decision {
    /// ONR-108: a card the stuck-prompt watchdog filed (it shows while the session waits, whatever its status says).
    var isStuck: Bool { pattern.hasPrefix(StuckPrompt.decisionPrefix) }
}

/// Per-session timers of the watchdog: when a prompt was first seen, and which sessions were already reported.
public struct StuckPromptWatch: Sendable {
    private var first: [String: (seen: StuckPrompt.Seen, at: Date)] = [:]
    private var reported: Set<String> = []
    public let threshold: TimeInterval

    public init(threshold: TimeInterval = StuckPrompt.threshold) { self.threshold = threshold }

    public enum Change: Equatable, Sendable {
        /// Waited past the threshold: file one card.
        case report(StuckPrompt.Report)
        /// The prompt went away after it was reported: close the card.
        case cleared(String)
    }

    /// Feed what a session shows now (nil: no prompt). Returns a change at most once per wait.
    public mutating func observe(sessionId: String, seen: StuckPrompt.Seen?, now: Date) -> Change? {
        guard let seen else {
            first[sessionId] = nil
            return reported.remove(sessionId) != nil ? .cleared(sessionId) : nil
        }
        if first[sessionId]?.seen.kind != seen.kind { first[sessionId] = (seen, now) }
        guard let f = first[sessionId], !reported.contains(sessionId), now.timeIntervalSince(f.at) > threshold else { return nil }
        reported.insert(sessionId)
        return .report(StuckPrompt.Report(sessionId: sessionId, kind: seen.kind, question: seen.question, since: f.at))
    }

    /// A session that left (closed, exited): forget it. Returns `.cleared` when it had been reported.
    public mutating func forget(_ sessionId: String) -> Change? {
        first[sessionId] = nil
        return reported.remove(sessionId) != nil ? .cleared(sessionId) : nil
    }

    public func isReported(_ sessionId: String) -> Bool { reported.contains(sessionId) }
    public var watched: [String] { Array(first.keys) }
}
