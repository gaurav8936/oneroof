import SwiftUI
import Observation
import OneRoofCore

// LAB-2718 · LAB-2720 · Trials T4b/T4d · the Impact page's state (design 08_trials § 5.11, screen 11_impact). The
// change comes from the Build place that holds it (its run-bar panel hands it over: `ImpactHandOffs`), else from what
// git sees as changed since the last commit. Everything shown is one `ImpactPreview`; the sweep is one `ImpactSweep`.

/// A pending change a Build place hands to the Impact page: which place, the files as they would be saved, and how to
/// take it back.
public struct ImpactHandOff {
    public var projectRoot: String
    /// Factory, Intake, Agents, Evals, Train, Ship.
    public var place: String
    public var pending: [String: JSONValue]
    public var at: Date
    /// The person's team id, when the app knows it.
    public var who: String?
    /// Discards the edit in its place (the place's undo to saved).
    public var revert: (() -> Void)?
    public init(projectRoot: String, place: String, pending: [String: JSONValue], at: Date = Date(), who: String? = nil, revert: (() -> Void)? = nil) {
        self.projectRoot = projectRoot; self.place = place; self.pending = pending; self.at = at; self.who = who; self.revert = revert
    }
}

/// The newest pending change per project (the panels write it, the Impact page reads it). Main-actor use only.
public enum ImpactHandOffs {
    nonisolated(unsafe) static var latest: [String: ImpactHandOff] = [:]
    public static func set(_ h: ImpactHandOff) { latest[key(h.projectRoot)] = h }
    public static func clear(_ root: String, place: String) { if latest[key(root)]?.place == place { latest[key(root)] = nil } }
    public static func get(_ root: String) -> ImpactHandOff? { latest[key(root)] }
    static func key(_ root: String) -> String { URL(fileURLWithPath: root).standardizedFileURL.resolvingSymlinksInPath().path }
    /// The app opens the Trials place on its Impact tab (the panels' "See the impact").
    nonisolated(unsafe) public static var openImpact: ((String) -> Void)?
}

@Observable
public final class ImpactPageModel {
    public enum Source: Equatable {
        case handed(place: String, at: Date, who: String?)
        case uncommitted
        case none
    }

    public let projectRoot: String
    public private(set) var project: SystemProject?
    public private(set) var preview: ImpactPreview?
    public private(set) var sweep: ImpactSweep?
    public private(set) var source: Source = .none
    public private(set) var pending: [String: JSONValue] = [:]
    public private(set) var working = false
    public private(set) var sweeping = false
    /// A value tried instead of the handed one ("Try 0.74 instead"), nil = as handed.
    public private(set) var tried: Double?
    public var message: String?
    /// The person who signs "Save and accept" (a team.yaml id; T3f signs it, until then a hook).
    public var signer: String?
    /// Trials T3f: the team.yaml ids that may sign (the host fills it; the page shows SIGN AS).
    public var signers: [(id: String, what: String)] = []
    /// The host opens the reference read-only: Save is refused with the reason.
    public var readOnly = false
    /// Save and accept, signed (T3f, when it lands); nil → the default: write the files, accept the changed baselines.
    @ObservationIgnored public var onSaveAndAccept: ((ImpactPreview, [String: JSONValue], String?) throws -> String)?
    @ObservationIgnored var revertHook: (() -> Void)?
    @ObservationIgnored let storeBase: String
    @ObservationIgnored var handed: [String: JSONValue] = [:]
    @ObservationIgnored var generation = 0
    @ObservationIgnored let now: () -> Date

    public init(projectRoot: String, storeBase: String = RunStore.defaultBase, now: @escaping () -> Date = Date.init) {
        self.projectRoot = projectRoot; self.storeBase = storeBase; self.now = now
    }

    var base: ImpactBase { if case .handed = source { return .saved }; return .head }

    // MARK: Loading

    /// Reads the project and the change (handed, else uncommitted), and works out the preview. `sync` for tests and
    /// snapshots; the app works it out off the main actor.
    public func load(handOff: ImpactHandOff? = nil, sync: Bool = false) {
        do { project = try SystemProject.load(projectRoot) } catch {
            message = "No system project at \(projectRoot): \((error as? LocalizedError)?.errorDescription ?? "\(error)")"; return
        }
        if let h = handOff ?? ImpactHandOffs.get(projectRoot), !h.pending.isEmpty {
            source = .handed(place: h.place, at: h.at, who: h.who)
            handed = h.pending; pending = h.pending; revertHook = h.revert
        } else if let changed = ImpactSnapshot.gitChanged(projectRoot), !changed.isEmpty {
            source = .uncommitted; handed = [:]; pending = [:]; revertHook = nil
        } else {
            source = .none; handed = [:]; pending = [:]; revertHook = nil
        }
        tried = nil; sweep = nil
        refresh(sync: sync)
    }

    public func refresh(sync: Bool = false) {
        guard let p = project else { return }
        generation += 1
        let gen = generation, pending = self.pending, base = self.base, store = RunStore(project: p, base: storeBase)
        working = true
        let work = { () -> ImpactPreview? in
            ImpactPlanner(store: store).preview(saved: p, pending: pending, since: base, cancelled: { [weak self] in self.map { $0.generation != gen } ?? true })
        }
        if sync { finish(work(), gen); return }
        DispatchQueue.global(qos: .userInitiated).async { let r = work(); DispatchQueue.main.async { self.finish(r, gen) } }
    }

    func finish(_ r: ImpactPreview?, _ gen: Int) {
        guard gen == generation else { return }
        working = false
        if let r { preview = r }
    }

    // MARK: What the page shows

    /// "You changed one thing in Intake. Here is what it did to the whole system."
    public var title: String {
        guard let r = preview, !r.diff.isEmpty else { return "Nothing has changed since the last save. Here is where a change would show." }
        let parts = r.diff.reaching.isEmpty ? r.diff.parts : r.diff.reaching
        let places = Array(Set(parts.map(\.place))).sorted()
        let n = parts.count
        let what = n == 1 ? "one thing" : "\(n) things"
        return "You changed \(what) in \(places.count == 1 ? places[0] : places.dropLast().joined(separator: ", ") + " and " + places.last!). Here is what it did to the whole system."
    }

    public var subtitle: String {
        switch source {
        case .handed: return "Shown before you save, in the place you made the change, and here in full."
        case .uncommitted: return "Saved but not committed: everything since the last commit, re-run all-mock."
        case .none: return "Make a change in a Build place: its run bar shows the impact before you save, and this page shows it in full."
        }
    }

    /// "you · 12:41 · not saved".
    public var changeFoot: String {
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        switch source {
        case .handed(let place, let at, let who): return "\(who ?? "you") · \(f.string(from: at)) · not saved · from \(place)"
        case .uncommitted: return "saved · not committed"
        case .none: return "no change pending"
        }
    }

    /// The first numeric part, when the change is a number (what "Try … instead" and the sweep work on).
    public var numeric: (part: ImpactPart, before: Double, after: Double)? {
        guard let r = preview else { return nil }
        for p in r.diff.reaching where p.kind == .contract {
            if let b = p.before.flatMap(Double.init), let a = p.after.flatMap(Double.init) { return (p, b, a) }
        }
        return nil
    }

    /// The control the sweep moves: the numeric part's key when it is a control, else the intent threshold.
    public var sweepKey: String {
        if let n = numeric, n.part.file.hasPrefix("intake/controls.defaults") { return n.part.name }
        // LAB-2759: one intent's own dial (`intents[reg_change_assess].threshold`) sweeps that dial.
        if let n = numeric, n.part.file == "intake/intents.json", n.part.name.hasPrefix("intents["), n.part.name.hasSuffix("].threshold") {
            return "intents." + n.part.name.dropFirst("intents[".count).dropLast("].threshold".count) + ".threshold"
        }
        return "intent_threshold"
    }

    /// The value "Try … instead" offers: the sweep's best value when it beats the change, else halfway back.
    public var suggestion: Double? {
        guard let n = numeric else { return nil }
        if let s = sweep, let best = s.best, best.value != (tried ?? n.after), best.value != n.before { return best.value }
        let mid = ((n.before + n.after) / 2 * 100).rounded() / 100
        return mid == (tried ?? n.after) || mid == n.before ? nil : mid
    }

    /// Changed scenarios can be accepted; worse ones need a fix (or Accept new behaviour on the Runs page).
    public var acceptable: [ImpactRow] { preview?.rows.filter { $0.verdict == .changed || $0.verdict == .better } ?? [] }

    public var saveTitle: String {
        let n = acceptable.count
        return n == 0 ? "Save the change" : "Save and accept \(n) difference\(n == 1 ? "" : "s")"
    }

    public var saveRefusal: String? {
        guard let p = project else { return "no project" }
        if readOnly || p.readOnly || p.system["read_only"]?.bool == true { return "The reference project is read-only: make a copy to save." }
        if case .none = source { return "There is no change to save." }
        if (preview?.count(.worse) ?? 0) > 0 { return "\(preview!.count(.worse)) scenario(s) got worse: fix them first, or accept the new behaviour on the Runs page (signed)." }
        return nil
    }

    // MARK: Actions

    /// Revert: the place discards its edit (only a handed change can be reverted from here).
    public var canRevert: Bool { revertHook != nil }
    public func revert() {
        guard let h = revertHook else { message = "Revert it in the place you changed it, or with git: this page never rewrites saved files."; return }
        h()
        ImpactHandOffs.clear(projectRoot, place: { if case .handed(let p, _, _) = source { return p }; return "" }())
        message = "Reverted in its place."
        load()
    }

    /// Try another value of the numeric part (it is not saved; the place still holds the handed one).
    public func tryValue(_ v: Double, sync: Bool = false) {
        guard let n = numeric, let p = project else { return }
        let path = n.part.name.split(separator: ".").map(String.init)
        guard path.count == 1 || !n.part.name.contains("[") else { message = "Try works on plain settings only"; return }
        var file = handed[n.part.file] ?? pending[n.part.file] ?? p.files[n.part.file] ?? .object([:])
        file = Self.set(file, path, .number(v))
        pending = handed.merging([n.part.file: file]) { _, b in b }
        tried = v
        refresh(sync: sync)
    }

    static func set(_ v: JSONValue, _ path: [String], _ x: JSONValue) -> JSONValue {
        guard let k = path.first else { return x }
        var o = v.object
        o[k] = set(o[k] ?? .object([:]), Array(path.dropFirst()), x)
        return .object(o)
    }

    /// The sweep: the Regression set at six neighbouring values of the control, each a stored run.
    public func runSweep(sync: Bool = false) {
        guard let p = project else { return }
        let key = sweepKey
        let current = (try? ImpactSweep.setting(key, project: p))?.current ?? 0.85
        let values = ImpactSweep.neighbours(of: numeric?.after ?? current)
        let store = RunStore(project: p, base: storeBase)
        sweeping = true
        let work = { () -> Result<ImpactSweep, Error> in Result { try ImpactSweep.run(project: p, key: key, values: values, store: store) } }
        let done = { (r: Result<ImpactSweep, Error>) in
            self.sweeping = false
            switch r {
            case .success(let s): self.sweep = s
            case .failure(let e): self.message = (e as? LocalizedError)?.errorDescription ?? "\(e)"
            }
        }
        if sync { done(work()); return }
        DispatchQueue.global(qos: .userInitiated).async { let r = work(); DispatchQueue.main.async { done(r) } }
    }

    /// Save and accept: the files as previewed are written, and each changed scenario's baseline is accepted with the
    /// signer's id (T3f's signed acceptance replaces the default through `onSaveAndAccept`).
    public func saveAndAccept() {
        guard let p = project, let r = preview else { return }
        if let why = saveRefusal { message = why; return }
        do {
            if let hook = onSaveAndAccept {
                message = try hook(r, pending, signer)
            } else {
                var written: [String] = []
                if !pending.isEmpty { written = try ProjectEdits.save(pending, project: p.root, readOnly: p.readOnly) }
                let saved = try SystemProject.load(p.root)
                var accepted: [String] = []
                for row in acceptable {
                    guard let o = row.after.outcome else { continue }
                    let note = "impact: \(r.diff.headline) (\(row.verdict.rawValue))"
                    if try Baselines.write(saved, row.id, outcome: o, note: note, by: signer ?? "roof trials impact (unsigned until T3f)", at: now()) { accepted.append(row.id) }
                }
                message = "Saved " + (written.isEmpty ? "nothing new" : written.joined(separator: ", ")) + " · accepted \(accepted.count) difference(s)"
                    + (signer == nil ? " (unsigned: signing arrives with T3f)" : " signed by \(signer!)")
            }
            ImpactHandOffs.clear(projectRoot, place: { if case .handed(let pl, _, _) = source { return pl }; return "" }())
            load()
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
    }
}
