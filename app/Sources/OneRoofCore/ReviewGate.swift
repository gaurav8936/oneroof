import Foundation

/// ONR-152 (owner 2026-12-17: "it kicked off the reviewers, but there was no exchange back and forth"). A review round
/// started only when the lead's status was Ready (`.done`), and a reviewer counted as finished only at Ready too. Ready
/// turns into Idle as soon as the owner looks at the session, so watching the lead (or a reviewer) stopped the loop for
/// good. Both checks now take "at rest": Ready or Idle. Working and Needs you never count.
public enum ReviewGate {
    public static func atRest(_ status: SessionStatus) -> Bool { status == .done || status == .idle }
}
