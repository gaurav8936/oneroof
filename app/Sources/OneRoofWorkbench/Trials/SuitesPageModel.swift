import Foundation
import OneRoofCore

// LAB-2712 · Trials T3b · The Suites page's model (design 08_trials § 5.5; handoff screen 05_suites): the trial sets as
// columns of scenario cards, each card with its last result; drag a card between columns and `trials/suites.yaml` is
// written at once (`TrialSuites.move` then `save`, formatting kept); the trigger → set → hold graph is built from the
// same file, so it always matches it.

@Observable
public final class SuitesPageModel {
    public struct Card: Equatable, Identifiable, Sendable {
        public var id: ScenarioID
        public var code: String?
        public var title: String?
        /// pass, fail, changed, skipped, or nil (never run).
        public var result: String?
        public var label: String { code ?? String(id.prefix(while: { $0 != "-" })) }
    }

    /// One edge of the trigger → set → hold graph.
    public struct Edge: Equatable, Hashable, Sendable {
        public var from: String
        public var to: String
        public var label: String?
    }

    public let projectRoot: String
    public private(set) var project: SystemProject?
    public private(set) var suites: TrialSuites?
    public private(set) var file: String?
    public private(set) var scenarios: [Scenario] = []
    public private(set) var members: [String: [ScenarioID]] = [:]
    public private(set) var results: [ScenarioID: String] = [:]
    /// set id → the newest stored run of that set (score, age).
    public private(set) var setRuns: [String: StoredRunSummary] = [:]
    public private(set) var acceptedWithoutAFix = 0
    public var selected: String?
    public var message: String?
    public private(set) var problems: [String] = []
    /// Columns the person opened past the first cards.
    public var expanded: Set<String> = []

    @ObservationIgnored var folders: [ScenarioID: String] = [:]
    @ObservationIgnored let base: String
    @ObservationIgnored let now: () -> Date
    @ObservationIgnored public var onRun: ((String) -> Void)?

    public init(projectRoot: String, base: String = RunStore.defaultBase, now: @escaping () -> Date = Date.init) {
        self.projectRoot = projectRoot; self.base = base; self.now = now
    }

    public func load() {
        do {
            let p = try SystemProject.load(projectRoot)
            project = p
            file = TrialSuites.fileName(p)
            do { suites = try TrialSuites.load(p) } catch {
                suites = nil
                message = "\(file ?? TrialSuites.file) does not read: \((error as? LocalizedError)?.errorDescription ?? "\(error)")"
            }
            scenarios = ScenarioCodec.load(p).scenarios
            folders = TrialSuites.storyFolders(p)
            members = suites?.allMembers(scenarios: scenarios, folders: folders) ?? [:]
            problems = (suites?.unknownNames(scenarios: scenarios) ?? []).map { "set \($0.set) \($0.key) names \($0.name), which is not there" }
            if selected == nil || suites?.set(selected!) == nil { selected = suites?.sets.first(where: { $0.trigger == .touchedSave })?.id ?? suites?.sets.first?.id }
            readResults(p)
            acceptedWithoutAFix = SignedAccept.history(p).count
        } catch {
            message = "No system project at \(projectRoot): " + ((error as? LocalizedError)?.errorDescription ?? "\(error)")
        }
    }

    /// Each scenario's newest result and each set's newest run, from the stored runs (newest first, bounded).
    func readResults(_ p: SystemProject) {
        let store = RunStore(project: p, base: base)
        var res: [ScenarioID: String] = [:], sets: [String: StoredRunSummary] = [:]
        let rows = store.list(limit: 30)
        for row in rows where sets[row.set] == nil { sets[row.set] = row }
        for row in rows {
            if res.count == scenarios.count { break }
            guard let d = FileManager.default.contents(atPath: store.path(row.number)),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let list = o["scenarios"] as? [[String: Any]] else { continue }
            for s in list { if let id = s["id"] as? String, res[id] == nil { res[id] = s["result"] as? String } }
        }
        results = res
        setRuns = sets
    }

    public var sets: [TrialSet] { suites?.sets ?? [] }
    public var selectedSet: TrialSet? { selected.flatMap { suites?.set($0) } }
    public var totalScenarios: Int { scenarios.count }

    public func cards(_ set: String) -> [Card] {
        let byId = Dictionary(scenarios.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return (members[set] ?? []).map { id in
            Card(id: id, code: byId[id]?.extra["code"]?.string, title: byId[id]?.title, result: results[id])
        }
    }

    /// "12/12": the set's members that passed in their newest result.
    public func score(_ set: String) -> String {
        let ids = members[set] ?? []
        let passed = ids.filter { results[$0] == "pass" }.count
        return "\(passed)/\(ids.count)"
    }

    public func hasFailure(_ set: String) -> Bool { (members[set] ?? []).contains { results[$0] == "fail" } }

    // MARK: Editing

    /// Drop payload: "<scenario id>|<from set>" (from may be empty: a copy).
    public static func payload(_ id: ScenarioID, from: String?) -> String { "\(id)|\(from ?? "")" }

    /// A card dropped on a column.
    @discardableResult
    public func drop(_ payload: String, on set: String) -> Bool {
        let parts = payload.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard let id = parts.first, !id.isEmpty else { return false }
        let from = parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil
        return move(id, from: from, to: set)
    }

    /// Moves (or, with `from` nil, adds) a scenario and writes the file.
    @discardableResult
    public func move(_ id: ScenarioID, from: String?, to: String) -> Bool {
        guard var s = suites, let p = project else { return false }
        guard s.move(id, from: from, to: to, scenarios: scenarios, folders: folders) else { message = "\(id) is already in \(s.set(to)?.name ?? to)"; return false }
        return write(s, p, "Moved \(id)" + (from.map { " from \(s.set($0)?.name ?? $0)" } ?? "") + " to \(s.set(to)?.name ?? to)")
    }

    @discardableResult
    public func remove(_ id: ScenarioID, from set: String) -> Bool {
        guard var s = suites, let p = project, s.remove(id, from: set, scenarios: scenarios, folders: folders) else { return false }
        return write(s, p, "Took \(id) out of \(s.set(set)?.name ?? set)")
    }

    @discardableResult
    public func addSet(title: String = "New set") -> String? {
        guard let p = project else { return nil }
        var s = suites ?? TrialSuites()
        let id = s.addSet(title: title)
        selected = id
        return write(s, p, "Added the set \(title)") ? id : nil
    }

    func write(_ s: TrialSuites, _ p: SystemProject, _ what: String) -> Bool {
        do {
            let written = try s.save(project: p.root, file: file.flatMap { TrialsLayout.of(p) == .legacy ? nil : $0 }, readOnly: p.readOnly)
            message = what + (written.isEmpty ? "" : " · saved " + written.joined(separator: ", "))
            load()
            return true
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            return false
        }
    }

    // MARK: The trigger → set → hold graph

    /// Trigger blocks in the order they first appear, then sets, then holds (Save as live, Promote, header badge).
    public var triggerNodes: [TrialSet.Trigger] {
        var out: [TrialSet.Trigger] = []
        for s in sets where !out.contains(s.trigger) { out.append(s.trigger) }
        return out
    }
    public var holdNodes: [TrialSet.Hold] { TrialSet.Hold.allCases.filter { h in sets.contains { $0.holds.contains(h) } } }

    /// trigger → set ("trigger:every_save" → "set:smoke"), set → hold with "must pass" on Save as live and Promote.
    public var edges: [Edge] {
        var out: [Edge] = []
        for s in sets {
            out.append(Edge(from: "trigger:\(s.trigger.rawValue)", to: "set:\(s.id)", label: nil))
            for h in s.holds {
                out.append(Edge(from: "set:\(s.id)", to: "hold:\(h.rawValue)", label: h == .badge ? nil : "must pass"))
            }
        }
        return out
    }

    /// The footer line: "4 suites · next: Faults tonight 02:00 · Ship gate waits for Promote".
    public var footer: String {
        var parts: [String] = []
        for s in sets {
            switch s.trigger {
            case .nightly: parts.append("\(s.name) tonight \(s.at ?? TrialSuites.nightlyDefault)")
            case .beforeShip: parts.append("\(s.name) waits for Promote")
            default: break
            }
        }
        return parts.isEmpty ? "" : "next: " + parts.joined(separator: " · ")
    }

    /// "a part it touches is saved" / "41 s" for the inspector.
    public func typicalTime(_ set: String) -> String {
        guard let r = setRuns[set] else { return "not run yet" }
        return r.seconds < 1 ? String(format: "%.2f s", r.seconds) : String(format: "%.0f s", r.seconds)
    }
}
