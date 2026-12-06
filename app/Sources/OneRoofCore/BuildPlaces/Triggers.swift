import Foundation

// LAB-2637 · V2 F9 batch 2 (build plan item 59; gap analysis W8, § 2 #5) · Trigger blocks: the "starts" palette section.
// A trigger is what starts a recipe, Train's pipeline, an exam run or a nightly package: an intake request, a Linear
// label, a schedule (a clock block with a cron dial and a sentence, "weekdays at 07:00"), a webhook, a file dropped in a
// folder, a record threshold ("when 50 new verdicts" → Train) and an exam that failed. Each trigger wires into what it
// starts. They live in `triggers.yaml` (new, additive; absent = only the intake requests every recipe already takes).
//
// On the emulator a trigger is fired, never polled from outside: a schedule's due time is computed from its cron
// (`CronSchedule.next(after:)`) against a clock the caller passes, and firing it sends its request through the
// emulator's own intake and runs the case (`TriggerRunner.fire`). A Linear trigger reads the issues it is handed (no
// call to Linear); a webhook takes the payload it is handed. Nothing calls an outside system.

/// A five-field cron (minute hour day-of-month month day-of-week), with `*`, lists, ranges and `*/n` steps.
public struct CronSchedule: Equatable, Sendable {
    public var expression: String
    public var minutes: Set<Int>
    public var hours: Set<Int>
    public var days: Set<Int>
    public var months: Set<Int>
    public var weekdays: Set<Int>
    let dayStar: Bool
    let weekdayStar: Bool

    public struct Invalid: Error, LocalizedError, Equatable { public var message: String; public var errorDescription: String? { message } }

    public init(_ expression: String) throws {
        let f = expression.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard f.count == 5 else { throw Invalid(message: "a schedule is five fields: minute hour day month weekday (\"0 7 * * 1-5\")") }
        self.expression = f.joined(separator: " ")
        minutes = try Self.field(f[0], 0...59, "minute")
        hours = try Self.field(f[1], 0...23, "hour")
        days = try Self.field(f[2], 1...31, "day")
        months = try Self.field(f[3], 1...12, "month")
        var wd = try Self.field(f[4].replacingOccurrences(of: "7", with: "0"), 0...6, "weekday")
        if wd.isEmpty { wd = Set(0...6) }
        weekdays = wd
        dayStar = f[2] == "*"; weekdayStar = f[4] == "*"
    }

    static func field(_ s: String, _ r: ClosedRange<Int>, _ name: String) throws -> Set<Int> {
        var out = Set<Int>()
        for part in s.split(separator: ",") {
            var step = 1, body = Substring(part)
            if let slash = part.firstIndex(of: "/") {
                guard let n = Int(part[part.index(after: slash)...]), n > 0 else { throw Invalid(message: "the \(name) step in \(s) is not a number") }
                step = n; body = part[..<slash]
            }
            var lo = r.lowerBound, hi = r.upperBound
            if body != "*" {
                let ends = body.split(separator: "-")
                guard let a = Int(ends[0]), ends.count <= 2 else { throw Invalid(message: "the \(name) field \(s) is not a number, range or list") }
                lo = a; hi = ends.count == 2 ? (Int(ends[1]) ?? -1) : (part.contains("/") ? r.upperBound : a)
            }
            guard r.contains(lo), r.contains(hi), lo <= hi else { throw Invalid(message: "the \(name) field \(s) is outside \(r.lowerBound)–\(r.upperBound)") }
            out.formUnion(stride(from: lo, through: hi, by: step))
        }
        return out
    }

    func matches(_ c: DateComponents) -> Bool {
        guard let mi = c.minute, let h = c.hour, let d = c.day, let mo = c.month, let wd = c.weekday else { return false }
        let w = wd - 1   // Calendar: Sunday = 1
        let dayOK: Bool
        // Cron: when both day fields are restricted, either may match.
        if !dayStar && !weekdayStar { dayOK = days.contains(d) || weekdays.contains(w) } else { dayOK = days.contains(d) && weekdays.contains(w) }
        return minutes.contains(mi) && hours.contains(h) && months.contains(mo) && dayOK
    }

    /// The first minute strictly after `date` the schedule fires, in `timeZone` (nil when none within a year).
    public func next(after date: Date, timeZone: TimeZone = TimeZone(identifier: "UTC")!) -> Date? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        guard var t = cal.date(bySetting: .second, value: 0, of: date) else { return nil }
        if t <= date { t = t.addingTimeInterval(60) }
        // Whole days that cannot match are skipped; within a day, minute by minute through the matching hours.
        for _ in 0..<(366 * 24 * 60) {
            let c = cal.dateComponents([.minute, .hour, .day, .month, .weekday], from: t)
            if matches(c) { return t }
            if let h = c.hour, !hours.contains(h) {
                t = cal.date(bySettingHour: h, minute: 0, second: 0, of: t)!.addingTimeInterval(3600)
                continue
            }
            t = t.addingTimeInterval(60)
        }
        return nil
    }

    /// Every time it fires in `(from, to]`.
    public func fires(from: Date, to: Date, timeZone: TimeZone = TimeZone(identifier: "UTC")!) -> [Date] {
        var out: [Date] = [], t = from
        while let n = next(after: t, timeZone: timeZone), n <= to { out.append(n); t = n; if out.count > 10_000 { break } }
        return out
    }

    /// The sentence a person reads ("weekdays at 07:00", "every 15 minutes", "Mondays at 09:30").
    public var sentence: String {
        let f = expression.split(separator: " ").map(String.init)
        let time: String? = minutes.count == 1 && hours.count == 1 ? String(format: "%02d:%02d", hours.first!, minutes.first!) : nil
        if f[0].hasPrefix("*/"), f[1] == "*", f[2] == "*", f[3] == "*", f[4] == "*" { return "every \(f[0].dropFirst(2)) minutes" }
        if f[0] == "0", f[1] == "*", f[2] == "*", f[3] == "*", f[4] == "*" { return "every hour" }
        guard let at = time, f[3] == "*" else { return "cron \(expression)" }
        if f[2] == "*" {
            if weekdays == Set(1...5) { return "weekdays at \(at)" }
            if weekdays == Set(0...6) { return "every day at \(at)" }
            if weekdays == [0, 6] { return "weekends at \(at)" }
            let names = ["Sundays", "Mondays", "Tuesdays", "Wednesdays", "Thursdays", "Fridays", "Saturdays"]
            return weekdays.sorted().map { names[$0] }.joined(separator: ", ") + " at \(at)"
        }
        if weekdayStar, days.count == 1 { return "on day \(days.first!) of every month at \(at)" }
        return "cron \(expression)"
    }
}

public struct Trigger: Equatable, Sendable, Identifiable {
    public enum Kind: String, CaseIterable, Sendable {
        case request, linear, schedule, webhook, folder, recordThreshold = "record_threshold", examFailed = "exam_failed"
        /// LAB-2797 · a drift watch (Evals › Watch) crossed its bar.
        case watchDrifted = "watch_drifted"
        public var title: String {
            switch self {
            case .request: return "Intake request"; case .linear: return "Linear label"; case .schedule: return "Schedule"; case .webhook: return "Webhook"
            case .folder: return "File in a folder"; case .recordThreshold: return "Record threshold"; case .examFailed: return "Exam failed"
            case .watchDrifted: return "Watch drifted"
            }
        }
        public var sub: String {
            switch self {
            case .request: return "a request through intake"
            case .linear: return "an issue gets a label"
            case .schedule: return "a clock with a cron dial"
            case .webhook: return "a call to a path"
            case .folder: return "a file dropped in a folder"
            case .recordThreshold: return "when n new verdicts"
            case .examFailed: return "an exam run fails its bar"
            case .watchDrifted: return "a drift watch crosses its bar"
            }
        }
    }

    public var id: String
    public var kind: Kind
    /// What it starts: `recipe:<id>`, `pipeline:train`, `exam:<set>` or `package:nightly`.
    public var starts: String
    /// schedule: cron; record_threshold: count; webhook: path; folder: path; linear: label; exam_failed: set; request: channel.
    public var settings: [String: JSONValue]
    /// A sample (`data/requests/<id>.json`) a schedule, webhook or folder trigger sends through intake.
    public var request: String?
    public var timeZone: String?
    /// Drawn from the recipes (every recipe takes intake requests), not written unless edited.
    public var implied: Bool

    public init(id: String, kind: Kind, starts: String, settings: [String: JSONValue] = [:], request: String? = nil, timeZone: String? = nil, implied: Bool = false) {
        self.id = id; self.kind = kind; self.starts = starts; self.settings = settings; self.request = request; self.timeZone = timeZone; self.implied = implied
    }

    public var cron: CronSchedule? { settings["cron"]?.string.flatMap { try? CronSchedule($0) } }
    public var zone: TimeZone { timeZone.flatMap(TimeZone.init(identifier:)) ?? TimeZone(identifier: "UTC")! }

    /// The sentence on its wire ("weekdays at 07:00", "when 50 new verdicts", "label needs-action").
    public var sentence: String {
        switch kind {
        case .request: return "a request \(settings["channel"]?.string.map { "by \($0)" } ?? "through intake")"
        case .linear: return "label \(settings["label"]?.string ?? "?")"
        case .schedule: return cron?.sentence ?? "cron \(settings["cron"]?.string ?? "?")"
        case .webhook: return "POST \(settings["path"]?.string ?? "?")"
        case .folder: return "file in \(settings["path"]?.string ?? "?")"
        case .recordThreshold: return "when \(Int(settings["count"]?.double ?? 0)) new \(settings["of"]?.string ?? "verdicts")"
        case .examFailed: return "\(settings["set"]?.string ?? "an exam") fails its bar"
        case .watchDrifted: return (settings["watch"]?.string).map { $0 == "any" ? "any watch drifts" : "\($0) drifts" } ?? "a watch drifts"
        }
    }
}

/// What a trigger did when fired.
public struct TriggerFire: Equatable, Sendable {
    public var trigger: String
    public var at: String
    public var starts: String
    /// started · refused · routed elsewhere · queued
    public var outcome: String
    public var caseId: String?
    public var recipe: String?
    public var state: String?
    public var detail: String
}

/// The world a trigger looks at when the caller asks what is due (all handed in: nothing is polled from outside).
public struct TriggerInputs: Equatable, Sendable {
    public var now: Date
    /// When each trigger last fired (by id).
    public var lastFired: [String: Date]
    /// New verdicts in the record since the last Train run.
    public var newVerdicts: Int
    /// Exam sets whose latest run failed a bar.
    public var failedExams: [String]
    /// Issues handed in (`id`, `labels`); a Linear trigger fires once per issue that carries its label.
    public var issues: [JSONValue]
    /// Files present in each watched folder (project-relative path → file names).
    public var folders: [String: [String]]
    /// Paths that received a call since the last check.
    public var webhookCalls: [String]
    /// LAB-2797 · drift watches whose latest reading crossed their bar.
    public var driftedWatches: [String]
    public init(now: Date, lastFired: [String: Date] = [:], newVerdicts: Int = 0, failedExams: [String] = [], issues: [JSONValue] = [],
                folders: [String: [String]] = [:], webhookCalls: [String] = [], driftedWatches: [String] = []) {
        self.now = now; self.lastFired = lastFired; self.newVerdicts = newVerdicts; self.failedExams = failedExams; self.issues = issues
        self.folders = folders; self.webhookCalls = webhookCalls; self.driftedWatches = driftedWatches
    }
}

public struct TriggerDesign: Equatable, Sendable {
    public static let file = "triggers.yaml"
    public static let formatVersion = 1

    public var triggers: [Trigger]
    public var recipes: [String]
    public var examSets: [String]
    public var samples: [String]
    public var readOnly: Bool
    public var projectName: String

    public struct Refusal: Error, LocalizedError, Equatable { public var message: String; public var errorDescription: String? { message } }

    public init(triggers: [Trigger], recipes: [String], examSets: [String] = [], samples: [String] = [], readOnly: Bool = false, projectName: String = "") {
        self.triggers = triggers; self.recipes = recipes; self.examSets = examSets; self.samples = samples; self.readOnly = readOnly; self.projectName = projectName
    }

    // MARK: Reading

    public static func parse(_ v: JSONValue) -> [Trigger] {
        (v["triggers"]?.array ?? []).compactMap { t in
            guard let id = t["id"]?.string, let k = t["kind"]?.string.flatMap(Trigger.Kind.init(rawValue:)), let s = t["starts"]?.string else { return nil }
            var settings: [String: JSONValue] = [:]
            for (key, val) in t.object where !["id", "kind", "starts", "request", "time_zone"].contains(key) { settings[key] = val }
            return Trigger(id: id, kind: k, starts: s, settings: settings, request: t["request"]?.string, timeZone: t["time_zone"]?.string)
        }
    }

    public static func load(project: String, readOnly: Bool? = nil) -> TriggerDesign {
        let sys = SystemProjectChecks.read(project, "system.yaml")
        let fm = FileManager.default
        func ids(_ dir: String, _ key: String) -> [String] {
            let d = (project as NSString).appendingPathComponent(dir)
            return ((try? fm.contentsOfDirectory(atPath: d)) ?? []).filter { $0.hasSuffix(".yaml") || $0.hasSuffix(".json") }.sorted().map { f in
                SystemProjectChecks.read(project, "\(dir)/\(f)")?[key]?.string ?? (f as NSString).deletingPathExtension
            }
        }
        let recipeIds = ((try? fm.contentsOfDirectory(atPath: (project as NSString).appendingPathComponent("recipes"))) ?? []).filter { $0.hasSuffix(".yaml") }.sorted().map { f -> String in
            let v = SystemProjectChecks.read(project, "recipes/\(f)")
            return v?["recipe"]?.string ?? v?["id"]?.string ?? (f as NSString).deletingPathExtension
        }
        var ts = SystemProjectChecks.read(project, file).map(parse) ?? []
        // Every recipe already takes intake requests: drawn, not written, unless the file names its own.
        for r in recipeIds where !ts.contains(where: { $0.kind == .request && $0.starts == "recipe:\(r)" }) {
            ts.insert(Trigger(id: "request-\(r)", kind: .request, starts: "recipe:\(r)", implied: true), at: ts.filter(\.implied).count)
        }
        let samples = ((try? fm.contentsOfDirectory(atPath: (project as NSString).appendingPathComponent("data/requests"))) ?? []).filter { $0.hasSuffix(".json") }
            .map { ($0 as NSString).deletingPathExtension }.sorted()
        return TriggerDesign(triggers: ts, recipes: recipeIds, examSets: ids("evals/sets", "id"), samples: samples,
                             readOnly: readOnly ?? (sys?["read_only"]?.bool ?? false), projectName: sys?["name"]?.string ?? (project as NSString).lastPathComponent)
    }

    public func trigger(_ id: String) -> Trigger? { triggers.first { $0.id == id } }

    /// The things a trigger can start, as `starts` values.
    public var targets: [String] { recipes.map { "recipe:\($0)" } + ["pipeline:train"] + examSets.map { "exam:\($0)" } + ["package:nightly"] }

    public static func targetTitle(_ s: String) -> String {
        if s.hasPrefix("recipe:") { return String(s.dropFirst(7)) }
        if s == "pipeline:train" { return "Train · pipeline" }
        if s.hasPrefix("exam:") { return "exam · \(s.dropFirst(5))" }
        if s == "package:nightly" { return "Ship · nightly package" }
        return s
    }

    // MARK: Problems and refusals

    /// Why a trigger does not hold together (nil = it does).
    public func refusal(_ t: Trigger) -> String? {
        if !targets.contains(t.starts) { return "\(t.id) starts \(t.starts), which is not a recipe, Train's pipeline, an exam or the nightly package" }
        switch t.kind {
        case .request, .linear, .schedule, .webhook, .folder:
            if !t.starts.hasPrefix("recipe:") && t.kind != .schedule { return "a \(t.kind.title.lowercased()) starts a recipe (it sends a request)" }
        case .recordThreshold:
            if t.starts != "pipeline:train" { return "a record threshold starts Train's pipeline" }
        case .examFailed:
            if t.starts.hasPrefix("exam:") { return "an exam that failed starts a recipe or Train's pipeline, not another exam" }
        case .watchDrifted:
            if t.starts == "package:nightly" { return "a drifted watch starts Train's pipeline, an exam or a recipe, never a package" }
        }
        switch t.kind {
        case .schedule:
            guard let c = t.settings["cron"]?.string else { return "\(t.id) has no schedule" }
            do { _ = try CronSchedule(c) } catch { return "\(t.id): \((error as? LocalizedError)?.errorDescription ?? "\(error)")" }
            if t.timeZone != nil && TimeZone(identifier: t.timeZone!) == nil { return "\(t.id): \(t.timeZone!) is not a time zone" }
            if t.starts.hasPrefix("recipe:") && t.request == nil && t.settings["text"]?.string == nil { return "\(t.id) starts a recipe but sends no request: pick a sample" }
        case .webhook:
            guard let p = t.settings["path"]?.string, p.hasPrefix("/"), p.count > 1 else { return "\(t.id)'s webhook path starts with / (\"/hooks/dockets\")" }
        case .folder:
            guard let p = t.settings["path"]?.string, !p.isEmpty, !p.hasPrefix("/"), !p.contains("..") else { return "\(t.id) watches a folder inside the project (\"inbox/dockets\")" }
        case .linear:
            guard let l = t.settings["label"]?.string, !l.isEmpty else { return "\(t.id) needs the Linear label it starts on" }
        case .recordThreshold:
            guard let n = t.settings["count"]?.double, n >= 1 else { return "\(t.id) fires after 1 new verdict or more" }
        case .examFailed:
            guard let s = t.settings["set"]?.string, examSets.contains(s) else { return "\(t.id) names an exam set the project does not have" }
        case .watchDrifted:
            guard let w = t.settings["watch"]?.string, !w.isEmpty else { return "\(t.id) names the watch it starts on (or any)" }
            if t.starts.hasPrefix("recipe:") && t.request == nil && t.settings["text"]?.string == nil { return "\(t.id) starts a recipe but sends no request: pick a sample" }
        case .request: break
        }
        if let r = t.request, !samples.contains(r) { return "\(t.id) sends \(r), which is not a sample in data/requests/" }
        return nil
    }

    public var problems: [String] {
        var out = triggers.compactMap(refusal)
        let ids = triggers.map(\.id)
        for d in Set(ids) where ids.filter({ $0 == d }).count > 1 { out.append("two triggers are called \(d)") }
        return out
    }

    // MARK: Editing

    func guardWritable() throws {
        if readOnly { throw Refusal(message: "\(projectName) is read-only: copy it to a project of your own to add triggers") }
    }

    /// A trigger from the palette, with sensible settings for its kind (a schedule: weekdays at 07:00 with the first
    /// sample; a record threshold: 50 new verdicts → Train; an exam failed: the first set → the first recipe).
    @discardableResult
    public mutating func add(_ kind: Trigger.Kind, starts: String? = nil) throws -> String {
        try guardWritable()
        let firstRecipe = recipes.first.map { "recipe:\($0)" } ?? "pipeline:train"
        var t = Trigger(id: "", kind: kind, starts: starts ?? firstRecipe)
        switch kind {
        case .request: t.settings["channel"] = "rest"
        case .linear: t.settings["label"] = "needs-action"
        case .schedule: t.settings["cron"] = "0 7 * * 1-5"; t.request = samples.first
        case .webhook: t.settings["path"] = .string("/hooks/\(recipes.first ?? "start")"); t.request = samples.first
        case .folder: t.settings["path"] = "inbox"; t.request = samples.first
        case .recordThreshold: t.settings["count"] = 50; t.settings["of"] = "verdicts"; t.starts = starts ?? "pipeline:train"
        case .examFailed: t.settings["set"] = examSets.first.map { .string($0) } ?? .null
        case .watchDrifted: t.settings["watch"] = "any"; t.starts = starts ?? "pipeline:train"
        }
        let base = kind.rawValue.replacingOccurrences(of: "_", with: "-")
        var id = base, n = 2
        while trigger(id) != nil { id = "\(base)-\(n)"; n += 1 }
        t.id = id
        if let why = refusal(t) { throw Refusal(message: why) }
        triggers.append(t)
        return id
    }

    func idx(_ id: String) throws -> Int {
        guard let i = triggers.firstIndex(where: { $0.id == id }) else { throw Refusal(message: "no trigger \(id)") }
        return i
    }

    /// Changes a trigger; refused (and nothing changed) when the result does not hold together.
    public mutating func update(_ id: String, _ change: (inout Trigger) -> Void) throws {
        try guardWritable()
        let i = try idx(id)
        var t = triggers[i]
        change(&t)
        t.implied = false
        if let why = refusal(t) { throw Refusal(message: why) }
        triggers[i] = t
    }

    public mutating func setCron(_ id: String, _ cron: String) throws {
        try update(id) { $0.settings["cron"] = .string(cron) }
    }

    public mutating func rewire(_ id: String, to target: String) throws { try update(id) { $0.starts = target } }

    public mutating func remove(_ id: String) throws {
        try guardWritable()
        let i = try idx(id)
        if triggers[i].implied { throw Refusal(message: "every recipe takes intake requests: switch the use case off on the Contract board instead") }
        triggers.remove(at: i)
    }

    // MARK: Due

    /// The triggers due given what the caller hands in: a schedule whose next fire after its last (or after an hour
    /// before `now`, the first time) is at or before `now`; a threshold reached; a failed exam; a labelled issue; a file
    /// in a folder; a call to a webhook path. Requests are not "due": intake takes them as they come.
    public func due(_ i: TriggerInputs) -> [(trigger: Trigger, why: String)] {
        var out: [(Trigger, String)] = []
        for t in triggers where refusal(t) == nil {
            switch t.kind {
            case .schedule:
                guard let c = t.cron else { continue }
                let since = i.lastFired[t.id] ?? i.now.addingTimeInterval(-3600)
                if let n = c.next(after: since, timeZone: t.zone), n <= i.now { out.append((t, "\(c.sentence): due at \(ISO8601DateFormatter().string(from: n))")) }
            case .recordThreshold:
                let n = Int(t.settings["count"]?.double ?? 0)
                if i.newVerdicts >= n { out.append((t, "\(i.newVerdicts) new verdicts ≥ \(n)")) }
            case .examFailed:
                if let s = t.settings["set"]?.string, i.failedExams.contains(s) { out.append((t, "\(s) failed its bar")) }
            case .linear:
                let label = t.settings["label"]?.string ?? ""
                let hit = i.issues.filter { ($0["labels"]?.array.compactMap(\.string) ?? []).contains(label) }
                if !hit.isEmpty { out.append((t, "\(hit.count) issue\(hit.count == 1 ? "" : "s") labelled \(label)")) }
            case .folder:
                let p = t.settings["path"]?.string ?? ""
                if let fs = i.folders[p], !fs.isEmpty { out.append((t, "\(fs.count) file\(fs.count == 1 ? "" : "s") in \(p)")) }
            case .webhook:
                if let p = t.settings["path"]?.string, i.webhookCalls.contains(p) { out.append((t, "POST \(p)")) }
            case .watchDrifted:
                let w = t.settings["watch"]?.string ?? ""
                let hit = w == "any" ? i.driftedWatches : i.driftedWatches.filter { $0 == w }
                if !hit.isEmpty { out.append((t, "\(hit.joined(separator: ", ")) drifted past its bar")) }
            case .request: break
            }
        }
        return out
    }

    // MARK: The file

    public var doc: DocFile {
        let ts: [DocNode] = triggers.filter { !$0.implied }.map { t in
            var es = [DocEntry("id", .string(t.id)), DocEntry("kind", .string(t.kind.rawValue)), DocEntry("starts", .string(t.starts))]
            for k in t.settings.keys.sorted() { es.append(DocEntry(k, DocNode.from(t.settings[k]!))) }
            if let r = t.request { es.append(DocEntry("request", .string(r))) }
            if let z = t.timeZone { es.append(DocEntry("time_zone", .string(z))) }
            return .map(es)
        }
        return DocFile(root: .map([DocEntry("format", .scalar(.number(Double(Self.formatVersion)))), DocEntry("triggers", .list(ts))]), syntax: .json(indent: 2))
    }

    public var text: String { doc.text }

    @discardableResult
    public func save(project: String) throws -> [String] {
        try guardWritable()
        if let p = problems.first { throw Refusal(message: "triggers.yaml would not hold together: \(p)") }
        let url = URL(fileURLWithPath: project).appendingPathComponent(Self.file)
        let disk = try? String(contentsOf: url, encoding: .utf8)
        if disk == nil && !triggers.contains(where: { !$0.implied }) { return [] }
        guard disk != text else { return [] }
        try Data(text.utf8).write(to: url, options: .atomic)
        try ProjectManifest.refresh(project: project, paths: [Self.file],
                                    added: [Self.file: .init(path: Self.file, dataClass: "synthetic", source: "written in One Roof's trigger palette", licence: "same as One Roof")])
        return [Self.file]
    }

    // MARK: The canvas

    public static func triggerBlock(_ id: String) -> BlockID { "trigger:\(id)" }
    public static func targetBlock(_ s: String) -> BlockID { "starts:\(s)" }

    /// Triggers in a STARTS lane on the left, each wired (chip: its sentence) to what it starts on the right.
    public func graph() -> Graph {
        var blocks: [Block] = [], wires: [GraphWire] = [], frames: [GraphFrame] = []
        for t in triggers {
            let kind: BlockKind = t.kind == .schedule ? .gate : t.kind == .request ? .data : t.kind == .recordThreshold || t.kind == .examFailed ? .small : .code
            blocks.append(Block(id: Self.triggerBlock(t.id), kind: kind, typeRef: TypeRef(.data, t.id, outputs: ["starts"], outputDecls: ["starts": PortDecl(.any)]),
                                label: t.kind == .request ? "intake request" : t.id,
                                sub: "\(t.kind.title.lowercased())\(t.implied ? " · every recipe takes it" : "")\(t.request.map { " · sends \($0)" } ?? "")"))
        }
        frames.append(GraphFrame(id: "lane:starts", kind: .lane, members: triggers.map { Self.triggerBlock($0.id) }, properties: ["title": "STARTS · TRIGGERS"]))
        let used = Set(triggers.map(\.starts))
        let shown = targets.filter { used.contains($0) || $0.hasPrefix("recipe:") || $0 == "pipeline:train" }
        for s in shown {
            let kind: BlockKind = s.hasPrefix("recipe:") ? .agent : s == "pipeline:train" ? .small : s.hasPrefix("exam:") ? .gate : .data
            blocks.append(Block(id: Self.targetBlock(s), kind: kind, typeRef: TypeRef(.data, s, inputs: ["start"], inputDecls: ["start": PortDecl(.any)]),
                                label: Self.targetTitle(s), sub: s.hasPrefix("recipe:") ? "recipe · request port" : s == "pipeline:train" ? "first block: record export" : "starts on its own"))
        }
        frames.append(GraphFrame(id: "lane:targets", kind: .lane, members: shown.map(Self.targetBlock), properties: ["title": "WHAT THEY START"]))
        for t in triggers where shown.contains(t.starts) {
            wires.append(GraphWire(id: "starts:\(t.id)", from: PortRef(Self.triggerBlock(t.id), "starts"), to: PortRef(Self.targetBlock(t.starts), "start"),
                                   properties: ["chip": .string(t.sentence)]))
        }
        return Graph(blocks: blocks, wires: wires, frames: frames, settings: ["triggers": .string(projectName)])
    }

    public func layout() -> GraphLayout {
        var pos: [BlockID: GraphPoint] = [:]
        for (i, t) in triggers.enumerated() { pos[Self.triggerBlock(t.id)] = GraphPoint(x: 0, y: Double(i) * 92) }
        let used = Set(triggers.map(\.starts))
        let shown = targets.filter { used.contains($0) || $0.hasPrefix("recipe:") || $0 == "pipeline:train" }
        for (i, s) in shown.enumerated() { pos[Self.targetBlock(s)] = GraphPoint(x: 460, y: Double(i) * 110) }
        return GraphLayout(positions: pos)
    }
}

/// Fires a trigger on the emulator: its request goes through the emulator's own intake (sender `trigger:<id>`), and when
/// it is routed to the recipe the trigger starts, the case is run. A trigger whose request routes elsewhere is not run
/// (the person sees where it went). Train, exam and package targets are queued, never run here.
public enum TriggerRunner {
    public static func body(for t: Trigger, project: SystemProject) -> JSONValue? {
        var body: JSONValue
        if let r = t.request, let sample = project.requests.first(where: { $0["id"]?.string == r }) {
            body = sample
            if case .object(var o) = body { o["expected"] = nil; o["teaches"] = nil; o["id"] = nil; body = .object(o) }
        } else if let text = t.settings["text"]?.string {
            body = .object(["text": .string(text)])
        } else { return nil }
        let channel = t.kind == .webhook ? "webhook" : t.kind == .folder ? (body["attachments"]?.array.isEmpty == false ? "upload" : "rest") : (body["channel"]?.string ?? "rest")
        return body.setting(["channel": .string(channel), "sender": .string("trigger:\(t.id)")])
    }

    public static func fire(_ t: Trigger, engine: EmulatorEngine, project: SystemProject, at now: Date = Date()) -> TriggerFire {
        let at = ISO8601DateFormatter().string(from: now)
        guard t.starts.hasPrefix("recipe:") else {
            return TriggerFire(trigger: t.id, at: at, starts: t.starts, outcome: "queued", caseId: nil, recipe: nil, state: nil,
                               detail: "\(TriggerDesign.targetTitle(t.starts)) is started by its own place; the emulator only runs recipes")
        }
        let want = String(t.starts.dropFirst(7))
        guard let body = body(for: t, project: project) else {
            return TriggerFire(trigger: t.id, at: at, starts: t.starts, outcome: "refused", caseId: nil, recipe: nil, state: nil, detail: "\(t.id) sends no request")
        }
        let r = engine.call("POST", "/intake", body)
        guard let cid = r["case_id"]?.string else {
            return TriggerFire(trigger: t.id, at: at, starts: t.starts, outcome: "refused", caseId: nil, recipe: nil, state: nil,
                               detail: r["error"]?.string ?? r["decision"]?.string ?? "intake took no case")
        }
        let c = engine.call("GET", "/cases/\(cid)")
        let routed = c["recipe"]?.string
        guard routed == want else {
            return TriggerFire(trigger: t.id, at: at, starts: t.starts, outcome: "routed elsewhere", caseId: cid, recipe: routed, state: c["state"]?.string,
                               detail: "intake routed it to \(routed ?? "no recipe") (\(c["state"]?.string ?? "?")), not \(want): the case was not run")
        }
        let run = engine.call("POST", "/cases/\(cid)/run")
        let state = run["state"]?.string ?? engine.call("GET", "/cases/\(cid)")["state"]?.string
        return TriggerFire(trigger: t.id, at: at, starts: t.starts, outcome: "started", caseId: cid, recipe: routed, state: state,
                           detail: "\(t.sentence): \(want) ran to \(state ?? "?")")
    }
}
