import Foundation

/// LAB-1584 · the answer to a catalog row's Resume, shown on the row.
public enum CatalogNote: Equatable, Sendable {
    case starting(Date)
    case failed(String)
}

/// ONR-80 (review R1 #3) · what each catalog row's Resume is waiting for. Rows resume independently: an answer
/// (success or failure) goes to the row it belongs to by session id; an error raised while a row's Resume call is
/// running (synchronously) belongs to that row; any other error touches no row.
public struct CatalogResumeTracker: Equatable, Sendable {
    public private(set) var notes: [String: CatalogNote] = [:]
    public private(set) var pending: Set<String> = []
    /// The row whose Resume call is running right now (synchronous part only).
    public private(set) var resuming: String?

    public init() {}

    /// A Resume was pressed: `waits` is false for a row that only comes forward (Open).
    public mutating func begin(_ id: String, waits: Bool, at now: Date = Date()) {
        if waits { notes[id] = .starting(now); pending.insert(id) } else { notes[id] = nil; pending.remove(id) }
        resuming = id
    }

    /// The synchronous part of the Resume call returned.
    public mutating func endCall() { resuming = nil }

    /// An app-wide error: it lands on the row only while that row's Resume call is running.
    public mutating func error(_ message: String) {
        guard let id = resuming else { return }
        notes[id] = .failed(message); pending.remove(id)
    }

    /// A launch or resume for `id` finished: a waiting row shows its own failure, or clears. Rows not waiting are untouched.
    public mutating func finished(_ id: String, error: String?) {
        guard pending.contains(id) else { return }
        pending.remove(id)
        notes[id] = error.map { .failed($0) }
    }

    public mutating func clear(_ id: String) { notes[id] = nil; pending.remove(id) }
}
