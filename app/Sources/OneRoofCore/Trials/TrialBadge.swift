import Foundation

// LAB-2713 · Trials T3d · The header badge in every place (design 08_trials § 4; reconciliation § 3): next to "Running
// on", `Trials 12/12 · 40 s ago`.
//   green  every scenario of the latest stored run passed
//   amber  `· 1 changed`: no failure, an outcome differs from its baseline
//   red    a scenario failed (a Save-as-live check that held counts: it is the newest run)
//   grey   `stale`: project files changed since that run and nothing re-runs on save
// LAB-2567 · Trials T3c: with the on-save runner on (the app's default), changed files never turn it grey: it keeps the
// last run's colour and says `· checking` until the on-save run lands (debounce plus the run, about a second or two).
// An on-save run re-runs only the crossing stories, so its file carries the other stories' last results (`onSave.carried`)
// and the cross-place checks' errors (`onSave.checks`); the badge counts all of them, so `Trials 15/15` stays the whole
// picture, and an X1–X12 error turns it red.
// It links to the run. It is cheap by construction: it **reads** the newest stored run and never runs anything. A read
// lists the run folder; the run file is parsed only when the newest number changes, and staleness looks at file dates
// first and hashes only the files newer than the run (compared with the run's own stamps, so a file saved right after a
// passing Save-as-live check is not stale).
// LAB-2768: the app's reader watches the project folder (FSEvents, `FolderWatch`): while nothing changes, a read only
// dates the run folder, about 0.01 ms instead of about 2 ms (every file `lstat`ed), and does the full read once a minute.

public struct TrialBadge: Equatable, Sendable {
    public enum Tone: String, Sendable { case green, amber, red, grey, none }
    public var tone: Tone
    /// `Trials 12/12 · 40 s ago`, `Trials 13/13 · 1 changed`, `Trials 11/13 · 2 failed`, `Trials 13/13 · stale`, `Trials · no run yet`.
    public var text: String
    /// The run it links to.
    public var run: Int?
    /// The tooltip: what the run was, and what to do.
    public var help: String
    /// Files changed since the run (stale), newest first.
    public var changedFiles: [String] = []

    public static let none = TrialBadge(tone: .none, text: "Trials · no run yet", run: nil, help: "No stored trial run for this project yet: Run all in Trials stores one.")
}

public final class TrialBadgeReader {
    public let root: String
    public let base: String
    var key: String?
    var cached: (number: Int, summary: StoredRunSummary, files: [String: String], onSave: OnSaveFacts?)?
    /// How long the last read took, in milliseconds (the badge's idle cost is measured from it).
    public private(set) var lastReadMs: Double = 0

    /// LAB-2768: the project folder watched with FSEvents (nil = not watched: every read checks the files). A watched
    /// read with no event since the last one, and no new run, only `stat`s the run folder.
    let watcher: FolderWatch?
    /// The changed files the last full read found, and the run folder's date then.
    var lastChanged: [String]?
    var runFolderDate: Double?
    /// Reads answered from the watch since the last full read; every `rescanEvery`th read scans anyway (a safety net
    /// should FSEvents ever miss an event: at the 2 s poll, once a minute).
    var readsSinceScan = 0
    public var rescanEvery = 30
    /// How many reads did the full work (tests read it).
    public private(set) var fullReads = 0

    /// `watch: true` (the app) watches the project folder with FSEvents so an idle read costs a stat or two; the default
    /// checks the files on every read (what tests that write and read at once need).
    public init(root: String, base: String = RunStore.defaultBase, watch: Bool = false) {
        self.root = root; self.base = base
        watcher = watch ? FolderWatch(root: root, skipped: Self.skipped) : nil
    }

    /// True when this reader watches its folder (FSEvents started).
    public var isWatching: Bool { watcher != nil }

    static let skipped: Set<String> = [".git", ".DS_Store", ".worktrees", ".build", "emulator-state", ".oneroof"]

    /// The run store key without loading the whole project: the system id from `system.yaml` plus the root's hash.
    static func storeKey(_ root: String) -> String? {
        for n in ["system.yaml", "system.yml", "system.json"] {
            let path = (root as NSString).appendingPathComponent(n)
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            let v = (try? ProjectYAML.parse(text)) ?? .null
            let id = v["id"]?.string ?? (root as NSString).lastPathComponent
            let p = SystemProject(root: root, system: .object(["id": .string(id)]), files: [:])
            return RunStore.key(for: p)
        }
        return nil
    }

    public func read(now: Date = Date(), onSave: Bool = false) -> TrialBadge {
        let t0 = Date()
        defer { lastReadMs = Date().timeIntervalSince(t0) * 1000 }
        if key == nil { key = Self.storeKey(root) }
        guard let key else { return .none }
        let store = RunStore(base: base, key: key)
        // LAB-2768: nothing moved under the root (no FSEvents event) and the run folder kept its date: the last answer
        // stands, with its age brought up to now.
        let folderDate = Self.mtime(store.folder)
        if let w = watcher {
            let dirty = w.take()
            if !dirty, let c = cached, let changed = lastChanged, folderDate != nil, folderDate == runFolderDate, readsSinceScan + 1 < rescanEvery {
                readsSinceScan += 1
                return Self.badge(c.summary, changed: changed, now: now, onSave: onSave, facts: c.onSave)
            }
        }
        fullReads += 1
        readsSinceScan = 0
        runFolderDate = folderDate
        guard let newest = store.numbers().last else { cached = nil; lastChanged = nil; return .none }
        if cached?.number != newest {
            guard let d = FileManager.default.contents(atPath: store.path(newest)),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return .none }
            let st = o["stamps"] as? [String: Any]
            let s = StoredRunSummary(number: o["number"] as? Int ?? newest, at: o["at"] as? String ?? "", trigger: o["trigger"] as? String ?? "",
                                     set: o["set"] as? String ?? "all", passed: o["passed"] as? Int ?? 0, failed: o["failed"] as? Int ?? 0,
                                     changed: o["changed"] as? Int ?? 0, skipped: o["skipped"] as? Int ?? 0, total: o["total"] as? Int ?? 0,
                                     commit: st?["commit"] as? String, unsaved: (st?["unsaved"] as? [Any])?.count ?? 0, seconds: o["seconds"] as? Double ?? 0)
            let facts = (o["onSave"] as? [String: Any]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }.flatMap { try? JSONDecoder().decode(OnSaveFacts.self, from: $0) }
            cached = (newest, s, st?["files"] as? [String: String] ?? [:], facts)
        }
        guard let c = cached else { return .none }
        let changed = changedSince(c.summary.date, files: c.files)
        lastChanged = changed
        return Self.badge(c.summary, changed: changed, now: now, onSave: onSave, facts: c.onSave)
    }

    /// The project's files and folders, listed once and listed again only when a folder's date moves (a file added,
    /// removed or replaced by an atomic save changes its folder's date). Each read then `lstat`s the cached paths:
    /// no enumerator, no URL objects (the enumerator alone cost about 7 ms a read on Acme in a debug build).
    var listing: (files: [(rel: String, abs: String)], dirs: [(abs: String, mtime: Double)], names: Set<String>)?
    /// The run whose missing files were last worked out (they change only with the listing or the run).
    var gone: (run: Int, generation: Int, files: [String])?
    var generation = 0

    static func mtime(_ path: String) -> Double? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        return Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9
    }

    func relist() -> (files: [(rel: String, abs: String)], dirs: [(abs: String, mtime: Double)], names: Set<String>) {
        var files: [(rel: String, abs: String)] = [], dirs: [(abs: String, mtime: Double)] = [(root, Self.mtime(root) ?? 0)]
        let fm = FileManager.default
        // Trials T3g (LAB-2716): native Swift paths (`root + "/" + rel`), not NSString-bridged ones, so each read's
        // `lstat` gets its C string without a conversion; Acme's 237 files cost about a third less a read.
        let prefix = root.hasSuffix("/") ? root : root + "/"
        func walk(_ rel: String) {
            let abs = rel.isEmpty ? root : (root as NSString).appendingPathComponent(rel)
            for name in (try? fm.contentsOfDirectory(atPath: abs)) ?? [] where !Self.skipped.contains(name) {
                let r = rel.isEmpty ? name : rel + "/" + name
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: (abs as NSString).appendingPathComponent(name), isDirectory: &isDir) else { continue }
                var full = prefix + r
                full.makeContiguousUTF8()
                if isDir.boolValue { dirs.append((full, Self.mtime(full) ?? 0)); walk(r) } else { files.append((r, full)) }
            }
        }
        walk("")
        return (files, dirs, Set(files.map(\.rel)))
    }

    /// Files whose content differs from the run's stamps, looking only at files dated after the run.
    func changedSince(_ date: Date?, files runFiles: [String: String]) -> [String] {
        guard let date else { return [] }
        let since = date.timeIntervalSince1970
        if let l = listing, l.dirs.allSatisfy({ Self.mtime($0.abs) == $0.mtime }) {
            // unchanged folders: the cached list stands
        } else { listing = relist(); generation += 1 }
        guard let l = listing else { return [] }
        var out: [(String, Double)] = []
        for (rel, abs) in l.files {
            guard let m = Self.mtime(abs), m > since else { continue }
            guard let d = FileManager.default.contents(atPath: abs), runFiles[rel] != sha256Hex(d) else { continue }
            out.append((rel, m))
        }
        // A file the run had that is gone counts too (only when the run recorded file hashes); worked out again only
        // when the listing or the run changes.
        let runKey = cached?.number ?? -1
        if gone?.run != runKey || gone?.generation != generation {
            let missing = runFiles.keys.filter { rel in !l.names.contains(rel) && !rel.split(separator: "/").contains(where: { Self.skipped.contains(String($0)) }) }.sorted()
            gone = (runKey, generation, missing)
        }
        for rel in gone?.files ?? [] { out.append((rel, since)) }
        return out.sorted { $0.1 > $1.1 }.map(\.0)
    }

    /// The badge for a run summary and the files changed since it.
    public static func badge(_ s0: StoredRunSummary, changed: [String], now: Date = Date(), onSave: Bool = false, facts: OnSaveFacts? = nil) -> TrialBadge {
        var s = s0
        var what = "run #\(s.number) · \(s.set) · \(s.trigger)"
        var checkErrors = 0
        if let f = facts {
            // An on-save run: the stories it re-ran plus the others' last results, and the cross-place checks.
            s.passed += f.carried.passed; s.failed += f.carried.failed; s.changed += f.carried.changed; s.total += f.carried.total
            checkErrors = f.checks.errors
            what += " (\(s0.total) crossing re-ran, \(f.carried.total) carried from earlier runs; X1–X12: \(f.checks.errors) error\(f.checks.errors == 1 ? "" : "s"))"
        }
        let age = RunStore.age(s.date, now: now)
        if !changed.isEmpty {
            if onSave {
                var b = badge(s0, changed: [], now: now, facts: facts)
                b.text = "Trials \(s.score) · checking"
                b.help = "\(changed.count) file\(changed.count == 1 ? "" : "s") changed (\(changed.prefix(3).joined(separator: ", "))): the crossing stories re-run on save. Last: " + b.help
                b.changedFiles = changed
                return b
            }
            return TrialBadge(tone: .grey, text: "Trials \(s.score) · stale", run: s.number,
                              help: "\(what), \(age). Since then \(changed.count) file\(changed.count == 1 ? "" : "s") changed (\(changed.prefix(3).joined(separator: ", "))) and nothing re-ran: run the trials again.",
                              changedFiles: changed)
        }
        if checkErrors > 0 && s.failed == 0 {
            let lines = facts?.checks.lines.prefix(2).joined(separator: "; ") ?? ""
            return TrialBadge(tone: .red, text: "Trials \(s.score) · \(checkErrors) check\(checkErrors == 1 ? "" : "s") failed", run: s.number,
                              help: "\(what), \(age): a cross-place check found an error (\(lines)). Open the run, or Trials › Overview.")
        }
        if s.failed > 0 {
            return TrialBadge(tone: .red, text: "Trials \(s.score) · \(s.failed) failed", run: s.number,
                              help: "\(what), \(age): \(s.failed) failed. Open the run to replay the failure.")
        }
        if s.changed > 0 {
            return TrialBadge(tone: .amber, text: "Trials \(s.score) · \(s.changed) changed", run: s.number,
                              help: "\(what), \(age): every probe held, \(s.changed) outcome\(s.changed == 1 ? "" : "s") differ from the baseline. Accept the differences (signed) or look at the change.")
        }
        return TrialBadge(tone: .green, text: "Trials \(s.score) · \(age)", run: s.number, help: "\(what): every scenario passed.")
    }
}
