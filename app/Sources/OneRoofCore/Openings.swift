import Foundation

/// When a pending opening message may be sent: the agent has been ready and idle for its settle time, it is not
/// already being sent, and no retry wait is running. Never into a busy, blocked or still-starting agent.
public struct OpeningGate: Sendable {
    public private(set) var idleSince: [RuntimeID: Date] = [:]

    public init() {}

    /// Some CLIs report ready before they accept input (Kimi connects its MCP servers first and drops what is
    /// typed meanwhile), so each agent gets its own settle time.
    public static func settle(_ a: AgentKind) -> TimeInterval {
        switch a { case .kimi: return 10; case .agy, .gemini: return 6; default: return 2 }
    }

    /// Track how long each live agent has been ready and idle.
    public mutating func observe(_ items: [BoardItem], now: Date) {
        for item in items {
            guard let agent = item.liveAgent else { continue }
            if item.status == .idle && item.ready {
                if idleSince[agent] == nil { idleSince[agent] = now }
            } else {
                idleSince[agent] = nil
            }
        }
    }

    /// Start the settle wait again (a resend after a message that did not land).
    public mutating func restart(_ agent: RuntimeID, at date: Date) { idleSince[agent] = date }

    public func due(_ items: [BoardItem], now: Date, sending: Set<String>, retryAfter: [String: Date]) -> [BoardItem] {
        items.filter { item in
            guard item.session.agent.isAgent, item.session.openingPending, !sending.contains(item.id),
                  let agent = item.liveAgent, let since = idleSince[agent],
                  now.timeIntervalSince(since) >= Self.settle(item.session.agent) else { return false }
            if let next = retryAfter[item.id], now < next { return false }
            return true
        }
    }
}

/// ONR-19 step A · How roofd types a message into an agent so it lands and submits by itself.
/// Field test (13 Dec): Codex printed "Updating Codex via npm install…" and went quiet, so it counted as ready and the
/// review prompt was typed into nothing; and an Enter 0.15 s after a 3 KB burst was taken as a new line, not a submit.
public enum AgentTyping {
    /// The agent has drawn its input box. Codex: its `›` prompt line or its `? for shortcuts` footer. Other agents keep
    /// their existing rules (true here).
    public static func inputVisible(_ screen: String, agent: AgentKind) -> Bool {
        guard agent == .codex else { return true }
        let tail = StatusEngine.bottomLines(screen, 12)
        return tail.contains("? for shortcuts")
            || tail.split(separator: "\n").contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("› ") }
    }

    /// The bytes to type: Codex gets one bracketed paste (any `ESC[201~` inside is removed so it can't end the paste
    /// early); other agents get the text as before.
    public static func payload(_ text: String, agent: AgentKind) -> [UInt8] {
        guard agent == .codex else { return Array(text.utf8) }
        let clean = text.replacingOccurrences(of: "\u{1B}[201~", with: "").replacingOccurrences(of: "\u{1B}[200~", with: "")
        return Array(("\u{1B}[200~" + clean + "\u{1B}[201~").utf8)
    }

    /// How long to wait before Enter: long enough for the CLI to take in the whole text (0.5 s, plus 0.25 s per KB,
    /// at most 3 s).
    public static func enterDelay(bytes: Int) -> TimeInterval {
        min(3, 0.5 + Double(bytes) / 4096)
    }

    /// The typed text is still sitting in the input box (it arrived but Enter did not submit it), so a retry presses
    /// Enter only. False when the CLI dropped it (Kimi while its MCP servers connect): then the text is typed again.
    public static func textStillInInput(_ screen: String, text: String) -> Bool {
        let tail = StatusEngine.bottomLines(screen, 40)
        if tail.contains("[Pasted Content") { return true }
        let probe = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.count >= 12 }.map { String($0.prefix(40)) }
        return probe.map { tail.contains($0) } ?? false
    }
}
