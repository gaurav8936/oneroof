import Foundation

// LAB-2618 · LAB-2620 · LAB-2523 · V2 F5 · Intake Build: the contract board (design reference V2 § 11.2, D36; screen
// 01-1). The request flows through the input gate and the intent recogniser; each use case is a lane; each intent is
// a card in its lane whose wire goes to a recipe, a person or a refusal; a restriction lock (an intent that must never
// be routed) is wired to a person or a refusal with an "always" chip. The board is a view of the project's intake
// files, never a second source of truth (D23):
//
//   intake/use_cases.json        lanes (title, recipe, restricted)
//   intake/intents.json          cards: keywords, examples, decision, recipe, and (new in F5) `threshold`,
//                                `near_misses`, `negatives` and `who`; the runtime reads this file
//   intake/contract.json         the contract designer's copy of the same intents (kept in step when it has them)
//   intake/restrictions.yaml     lock reasons
//   intake/controls.defaults.yaml + intake/controls.yaml   the floors (stop marks) and the use-case switches
//
// Every edit is proposed on a copy of the files and checked before it is taken: C3 (a restricted intent is never
// wired to a recipe) and C16 (customer floors only tighten) refuse any change that adds an error, with the check's
// own sentence. Nothing is written until `save`.

/// Where an intent card's wire goes.
public enum IntakeTarget: Equatable, Sendable, Hashable {
    case recipe(String)
    /// A person decides (an optional role card or person from `team.yaml`).
    case person(String?)
    case refuse

    public var decision: String {
        switch self { case .recipe: return "route"; case .person: return "person"; case .refuse: return "refuse" }
    }
    public var label: String {
        switch self {
        case .recipe(let r): return r
        case .person(let w): return w.map { "\($0) decides" } ?? "a person decides"
        case .refuse: return "refused with the reason"
        }
    }
}

/// The three drop lanes for an intent's examples (§ 11.2: yes / near-miss / no).
public enum ExampleLane: String, CaseIterable, Sendable, Codable {
    case yes, nearMiss = "near_miss", no
    public var title: String { switch self { case .yes: return "Yes"; case .nearMiss: return "Near miss"; case .no: return "No" } }
    /// The key in `intents.json`.
    public var key: String { switch self { case .yes: return "examples"; case .nearMiss: return "near_misses"; case .no: return "negatives" } }
}

public struct IntakeLane: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var recipe: String?
    public var restricted: Bool
    /// The use-case switch (controls `use_cases.<id>`; default on).
    public var enabled: Bool
    /// Routable lanes have a switch; restricted lanes are always on (a lock never routes).
    public var switchable: Bool { !restricted }
    public var dataClass: String?
    public var cards: [String]
}

public struct IntakeCard: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var description: String
    public var useCase: String
    /// A lock card: an intent a restriction or the contract never lets a recipe take.
    public var isLock: Bool
    public var target: IntakeTarget
    public var keywords: [String]
    public var examples: [ExampleLane: [String]]
    /// The confidence dial: the score this intent needs to take its wire (nil = the project's threshold).
    public var threshold: Double?
    public var risk: String
    /// The restriction that locks it, in its own words ("never change payment details").
    public var lockSays: String?
    public var lockReason: String?

    public var exampleCounts: String {
        "\(examples[.yes]?.count ?? 0) yes · \(examples[.nearMiss]?.count ?? 0) near-miss · \(examples[.no]?.count ?? 0) no"
    }
}

/// LAB-2735: one numeric control as it applies (the customer's value, else the default) and its ceiling (the default).
public struct IntakeControlValue: Equatable, Sendable, Identifiable {
    public var key: String
    public var value: Double
    public var ceiling: Double?
    public var id: String { key }
}

/// What the board refused, in the check's words.
public struct IntakeRefusal: Error, Equatable, Sendable, LocalizedError {
    public var check: String
    public var message: String
    public init(check: String, message: String) { self.check = check; self.message = message }
    public var errorDescription: String? { "\(check) refuses: \(message)" }
}

public struct IntakeBoard: Sendable {
    public static let useCasesFile = "intake/use_cases.json"
    public static let intentsFile = "intake/intents.json"
    public static let contractFile = "intake/contract.json"
    public static let restrictionsFile = "intake/restrictions.yaml"

    /// The project as last saved (or opened) and the files as edited.
    public private(set) var project: SystemProject
    public private(set) var files: [String: JSONValue]
    /// Files an edit touched since the last save.
    public private(set) var dirty: Set<String> = []

    public init(project: SystemProject) {
        self.project = project
        files = project.files
    }

    public static func load(_ root: String, readOnly: Bool = false) throws -> IntakeBoard {
        IntakeBoard(project: try SystemProject.load(root, readOnly: readOnly))
    }

    /// The project with the edited files (what the checks and the replay read).
    public var edited: SystemProject {
        var p = project
        p.files = files
        return p
    }

    // MARK: Reading

    var intentsJSON: JSONValue { files[Self.intentsFile] ?? .object(["intents": .array([])]) }
    var intentList: [JSONValue] { intentsJSON["intents"]?.array ?? [] }
    var useCaseList: [JSONValue] { files[Self.useCasesFile]?["use_cases"]?.array ?? [] }
    var restrictionList: [JSONValue] { (files[Self.restrictionsFile] ?? project.restrictions)["restrictions"]?.array ?? [] }
    var controls: ControlsModel? {
        let d = files[ControlsModel.defaultsFile] ?? files["intake/controls.defaults.json"]
        return d.map { ControlsModel(defaults: $0, customer: files[ControlsModel.customerFile]) }
    }

    /// The project's own threshold (controls, else intents.json, else 0.85).
    public var threshold: Double { controls?.value("intent_threshold")?.double ?? intentsJSON["threshold"]?.double ?? 0.85 }
    /// Restricted intents count from this lower score.
    public var restrictedThreshold: Double { min(threshold, controls?.value("restricted_threshold")?.double ?? intentsJSON["restricted_threshold"]?.double ?? 0.6) }

    /// The stop marks on the confidence dial (C16): a routable intent may not route below the floor the controls set;
    /// a lock may not count from higher than the restricted threshold (lower catches more).
    public func dialRange(_ card: IntakeCard) -> ClosedRange<Double> {
        card.isLock ? 0.3...restrictedThreshold : threshold...0.99
    }
    /// The floor's own value for the dial's stop mark.
    public func floor(_ card: IntakeCard) -> Double { card.isLock ? restrictedThreshold : threshold }

    /// Intents a restriction names (id → the restriction).
    var restrictedBy: [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        for r in restrictionList { for i in r["intents"]?.strings ?? [] { out[i] = r } }
        return out
    }

    public var cards: [IntakeCard] {
        let locks = restrictedBy
        let ucs = Dictionary(useCaseList.compactMap { u in u["id"]?.string.map { ($0, u) } }, uniquingKeysWith: { a, _ in a })
        return intentList.compactMap { i in
            guard let id = i["id"]?.string else { return nil }
            let uc = i["use_case"]?.string ?? ""
            let decision = Self.decision(i)
            let lock = decision != "route" || locks[id] != nil || ucs[uc]?["restricted"]?.bool == true
            let target: IntakeTarget
            switch decision {
            case "person": target = .person(i["who"]?.string)
            case "refuse": target = .refuse
            default: target = .recipe(i["recipe"]?.string ?? ucs[uc]?["recipe"]?.string ?? "")
            }
            var ex: [ExampleLane: [String]] = [:]
            for l in ExampleLane.allCases { ex[l] = i[l.key]?.strings ?? [] }
            return IntakeCard(id: id, title: i["title"]?.string ?? id, description: i["description"]?.string ?? "", useCase: uc, isLock: lock,
                              target: target, keywords: i["keywords"]?.strings ?? [], examples: ex, threshold: i["threshold"]?.double,
                              risk: i["risk"]?.string ?? "medium", lockSays: locks[id]?["says"]?.string, lockReason: locks[id]?["reason"]?.string)
        }
    }

    public func card(_ id: String) -> IntakeCard? { cards.first { $0.id == id } }

    /// route · person · refuse, as the emulator's decider reads it.
    static func decision(_ i: JSONValue) -> String {
        if let d = i["decision"]?.string, ["route", "person", "refuse"].contains(d) { return d }
        guard i["restricted"]?.bool == true else { return "route" }
        return i["restriction"]?.string ?? (i["id"]?.string == "out_of_scope" ? "refuse" : "person")
    }

    public var lanes: [IntakeLane] {
        let cs = cards
        let c = controls
        var out: [IntakeLane] = useCaseList.compactMap { u in
            guard let id = u["id"]?.string else { return nil }
            return IntakeLane(id: id, title: u["title"]?.string ?? id, recipe: u["recipe"]?.string, restricted: u["restricted"]?.bool ?? false,
                              enabled: c?.value("use_cases")?[id]?.bool ?? u["enabled"]?.bool ?? true,
                              dataClass: c?.dataClass(useCase: id) ?? u["data_class"]?.string,
                              cards: cs.filter { $0.useCase == id }.map(\.id))
        }
        // Intents whose use case is not in use_cases.json still show, in a lane of their own.
        let known = Set(out.map(\.id))
        for uc in Array(Set(cs.map(\.useCase).filter { !known.contains($0) })).sorted() {
            out.append(IntakeLane(id: uc, title: uc, recipe: nil, restricted: false, enabled: true, dataClass: nil, cards: cs.filter { $0.useCase == uc }.map(\.id)))
        }
        return out
    }

    /// Recipes a card can be wired to (the project's recipe files).
    public var recipes: [String] { project.recipes.compactMap { $0["id"]?.string }.sorted() }
    /// People and role cards a person target can name.
    public var people: [String] { (TeamRegistry.load(project: project.root)?.roles.map(\.name) ?? []) }

    public var summaryLine: String {
        let cs = cards
        return "v\(project.version) · \(cs.filter { !$0.isLock }.count) intents · \(cs.filter(\.isLock).count) restriction\(cs.filter(\.isLock).count == 1 ? "" : "s") · \(lanes.count) use cases"
    }

    // MARK: Checks (C3, C16) on the proposed files

    /// The intake and controls checks' errors on a set of files.
    public static func intakeProblems(_ files: [String: JSONValue], team: TeamRegistry?) -> [CanvasProblem] {
        let intake = IntakeModel(useCases: files[useCasesFile], contract: files[contractFile], restrictions: files[restrictionsFile],
                                 intentsFile: files[intentsFile])
        let controls = (files[ControlsModel.defaultsFile]).map { ControlsModel(defaults: $0, customer: files[ControlsModel.customerFile]) }
        let ctx = CheckContext(place: .design, team: team, intake: intake, controls: controls)
        let checks: [any CanvasCheck] = [C3RestrictedIntentNeverWiredToARecipe(), C16CustomerFloorsOnlyTighten()]
        return checks.flatMap { $0.runProject(ctx) }.filter { $0.severity == CanvasProblem.Severity.error }
    }

    public var problems: [CanvasProblem] { Self.intakeProblems(files, team: TeamRegistry.load(project: project.root)) }

    /// Take `next` only if it adds no C3 or C16 error; the first new error is the refusal.
    /// `stricter`: the change only sends work to a person or a refusal; it is never refused (a stricter route is always
    /// safe), and any problem it leaves (C3: a person intent in a routed use case) shows in the run bar.
    mutating func propose(_ next: [String: JSONValue], touching: Set<String>, stricter: Bool = false) throws {
        if stricter { files = next; dirty.formUnion(touching); return }
        let team = TeamRegistry.load(project: project.root)
        let before = Set(Self.intakeProblems(files, team: team).map(\.id))
        if let bad = Self.intakeProblems(next, team: team).first(where: { !before.contains($0.id) }) {
            throw IntakeRefusal(check: bad.check, message: bad.message)
        }
        files = next
        dirty.formUnion(touching)
    }

    /// The intents in both intent files changed the same way (contract.json only when it has the intent).
    func withIntent(_ id: String, _ f: (JSONValue) -> JSONValue) -> ([String: JSONValue], Set<String>) {
        var next = files
        var touched: Set<String> = [Self.intentsFile]
        next[Self.intentsFile] = intentsJSON.setting(["intents": .array(ProjectEdits.updating(intentList, id: id, f))])
        if let c = files[Self.contractFile], c["intents"]?.array.contains(where: { $0["id"]?.string == id }) == true {
            next[Self.contractFile] = c.setting(["intents": .array(ProjectEdits.updating(c["intents"]?.array ?? [], id: id, f))])
            touched.insert(Self.contractFile)
        }
        return (next, touched)
    }

    // MARK: Edits

    /// Wire a card to a recipe, a person or a refusal. A lock wired to a recipe is refused (C3).
    public mutating func route(_ id: String, to target: IntakeTarget) throws {
        guard card(id) != nil else { return }
        let (next, touched) = withIntent(id) { i in
            var o = i.setting(["decision": .string(target.decision)])
            switch target {
            case .recipe(let r): o = o.setting(["recipe": .string(r)]).removing("who")
            case .person(let w): o = o.removing("recipe"); o = w.map { o.setting(["who": .string($0)]) } ?? o.removing("who")
            case .refuse: o = o.removing("recipe").removing("who")
            }
            if i["restriction"] != nil { o = o.setting(["restriction": target.decision == "route" ? .null : .string(target.decision)]) }
            if i["restricted"] != nil { o = o.setting(["restricted": .bool(target.decision != "route")]) }
            return o
        }
        try propose(next, touching: touched, stricter: target.decision != "route")
    }

    /// Set the confidence dial. Below the floor (or a lock above its ceiling) is refused (C16).
    public mutating func setThreshold(_ id: String, _ value: Double) throws {
        guard let c = card(id) else { return }
        let v = (value * 100).rounded() / 100
        let (next, touched) = withIntent(id) { i in
            abs(v - floor(c)) < 1e-9 && i["threshold"] == nil ? i : i.setting(["threshold": .number(v)])
        }
        // The intents file is not a controls file: say it in C16's terms here, then run the checks too.
        if !dialRange(c).contains(v) {
            throw IntakeRefusal(check: "C16", message: c.isLock
                ? "\(id) is a lock: it must count from \(Self.fmt(restrictedThreshold)) or lower (lower catches more); controls only tighten"
                : "\(id) cannot route below the customer's floor of \(Self.fmt(threshold)) (asked \(Self.fmt(v))); controls only tighten")
        }
        try propose(next, touching: touched)
    }

    /// Turn a use case on or off (the customer's `intake/controls.yaml`). Turning on one the defaults keep off is
    /// refused (C16).
    public mutating func setUseCase(_ id: String, on: Bool) throws {
        guard let lane = lanes.first(where: { $0.id == id }), lane.switchable else {
            throw IntakeRefusal(check: "C3", message: "\(id) is restricted: a lock never routes, so it has no switch")
        }
        // On = the customer's own key goes and the default applies; a use case the defaults keep off stays off (C16).
        if on, controls?.defaults["use_cases"]?[id]?.bool == false {
            throw IntakeRefusal(check: "C16", message: "the defaults keep \(id) off; the customer's controls only tighten them")
        }
        var next = files
        let cust = files[ControlsModel.customerFile] ?? .object(["note": "The customer's controls: they only tighten the defaults."])
        var ucs = cust["use_cases"]?.object ?? [:]
        ucs[id] = on ? nil : .bool(false)
        next[ControlsModel.customerFile] = cust.setting(["use_cases": .object(ucs)])
        try propose(next, touching: [ControlsModel.customerFile])
    }

    /// Move an example between the three lanes (or reorder inside one).
    public mutating func moveExample(_ id: String, _ text: String, to lane: ExampleLane, at index: Int? = nil) throws {
        guard let c = card(id) else { return }
        var ex = c.examples
        for l in ExampleLane.allCases { ex[l]?.removeAll { $0 == text } }
        var dest = ex[lane] ?? []
        dest.insert(text, at: min(max(0, index ?? dest.count), dest.count))
        ex[lane] = dest
        let (next, touched) = withIntent(id) { i in Self.writing(ex, into: i) }
        try propose(next, touching: touched)
    }

    public mutating func addExample(_ id: String, _ text: String, lane: ExampleLane) throws {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        try moveExample(id, t, to: lane)
    }

    public mutating func removeExample(_ id: String, _ text: String) throws {
        guard var ex = card(id)?.examples else { return }
        for l in ExampleLane.allCases { ex[l]?.removeAll { $0 == text } }
        let (next, touched) = withIntent(id) { i in Self.writing(ex, into: i) }
        try propose(next, touching: touched)
    }

    static func writing(_ ex: [ExampleLane: [String]], into i: JSONValue) -> JSONValue {
        var o = i
        for l in ExampleLane.allCases {
            let xs = ex[l] ?? []
            // The near-miss and no lanes are new keys: written only when they hold something.
            if l != .yes && xs.isEmpty { o = o.removing(l.key) } else { o = o.setting([l.key: .array(xs.map { .string($0) })]) }
        }
        return o
    }

    public mutating func setKeywords(_ id: String, _ keywords: [String]) throws {
        let ks = keywords.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        var seen = Set<String>()
        let unique = ks.filter { seen.insert($0).inserted }
        let (next, touched) = withIntent(id) { $0.setting(["keywords": .array(unique.map { .string($0) })]) }
        try propose(next, touching: touched)
    }

    // MARK: Per-field data classes (LAB-2802)

    /// An intent's `fields:` as the board holds them (field → class, "" when no class is given).
    public func fields(ofIntent id: String) -> [String: String] {
        DataFields.read(intentList.first { $0["id"]?.string == id }?["fields"])
    }

    /// Sets one field of an intent's request (`fields:`) at a class ("" or nil: carried, no class), or removes it.
    /// Staged like every board edit and written by Save; an unknown class is refused with the classes it may be.
    public mutating func setField(intent id: String, _ field: String, class cls: String?, remove: Bool = false) throws {
        let name = field.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { throw IntakeRefusal(check: "C2", message: "a field needs a name") }
        let c = cls?.trimmingCharacters(in: .whitespaces) ?? ""
        guard c.isEmpty || DataFields.classes.contains(c) else {
            throw IntakeRefusal(check: "C2", message: "field \(name) has class \(c), which is not one of \(DataFields.classes.joined(separator: ", "))")
        }
        guard intentList.contains(where: { $0["id"]?.string == id }) else { throw IntakeRefusal(check: "C2", message: "no intent \(id)") }
        let (next, touched) = withIntent(id) { i in
            var o = i["fields"]?.object ?? [:]
            if remove { o[name] = nil } else { o[name] = c.isEmpty ? .null : .string(c) }
            return o.isEmpty ? i.removing("fields") : i.setting(["fields": .object(o)])
        }
        try propose(next, touching: touched)
    }

    // MARK: Lanes, new cards and the controls in place (LAB-2735)

    /// The use cases in both files with `f` applied (contract.json only when it lists use cases).
    func withUseCases(_ next: inout [String: JSONValue], _ touched: inout Set<String>, _ f: ([JSONValue]) -> [JSONValue]) {
        for file in [Self.useCasesFile, Self.contractFile] {
            guard let v = next[file] ?? files[file], let list = v["use_cases"]?.array else { continue }
            next[file] = v.setting(["use_cases": .array(f(list))])
            touched.insert(file)
        }
    }

    /// A use case's `intents` list without `id`, or with it appended (only where the file keeps such a list).
    static func listing(_ list: [JSONValue], intent id: String, in lane: String?) -> [JSONValue] {
        list.map { u in
            guard let ids = u["intents"]?.strings else { return u }
            var xs = ids.filter { $0 != id }
            if u["id"]?.string == lane { xs.append(id) }
            return xs == ids ? u : u.setting(["intents": .array(xs.map { .string($0) })])
        }
    }

    /// Move a card to another lane (its use case). Into a restricted lane, a card that routed to a recipe becomes a lock
    /// a person decides (stricter, never refused). Into a routable lane, a card that followed its old lane's recipe
    /// follows the new lane's; a lock stays a lock (moving never loosens a route: re-route it on its own, and C3 checks it).
    public mutating func moveIntent(_ id: String, toLane lane: String) throws {
        guard let c = card(id) else { throw IntakeRefusal(check: "board", message: "no intent \(id) on the board") }
        guard let dest = lanes.first(where: { $0.id == lane }) else { throw IntakeRefusal(check: "board", message: "no use case \(lane) on the board") }
        guard c.useCase != lane else { return }
        let oldRecipe = lanes.first { $0.id == c.useCase }?.recipe
        var target = c.target
        if dest.restricted, case .recipe = target { target = .person(nil) }
        if !dest.restricted, case .recipe(let r) = target, r.isEmpty || r == oldRecipe, let nr = dest.recipe, !nr.isEmpty { target = .recipe(nr) }
        var (next, touched) = withIntent(id) { i in
            var o = i.setting(["use_case": .string(lane), "decision": .string(target.decision)])
            switch target {
            case .recipe(let r): o = o.setting(["recipe": .string(r)])
            case .person, .refuse: o = o.removing("recipe")
            }
            if i["restricted"] != nil { o = o.setting(["restricted": .bool(target.decision != "route")]) }
            if i["restriction"] != nil, target.decision != "route" { o = o.setting(["restriction": .string(target.decision)]) }
            return o
        }
        withUseCases(&next, &touched) { Self.listing($0, intent: id, in: lane) }
        try propose(next, touching: touched, stricter: dest.restricted)
    }

    /// A new use case (a lane). A routable lane names the recipe its cards route to; a restricted lane has none.
    public mutating func addUseCase(id raw: String, title: String, recipe: String?, restricted: Bool) throws {
        let id = Self.slugId(raw)
        guard !id.isEmpty else { throw IntakeRefusal(check: "board", message: "a use case needs an id") }
        guard !lanes.contains(where: { $0.id == id }) else { throw IntakeRefusal(check: "board", message: "the use case \(id) is already on the board") }
        let r = restricted ? nil : recipe?.trimmingCharacters(in: .whitespaces)
        if !restricted && (r ?? "").isEmpty { throw IntakeRefusal(check: "board", message: "a routable use case names the recipe its cards route to (or make it restricted)") }
        if let r, !recipes.isEmpty, !recipes.contains(r) { throw IntakeRefusal(check: "board", message: "\(r) is not a recipe of this project (\(recipes.joined(separator: ", ")))") }
        var next = files
        var touched: Set<String> = []
        let name = title.trimmingCharacters(in: .whitespaces).isEmpty ? id : title.trimmingCharacters(in: .whitespaces)
        for file in [Self.useCasesFile, Self.contractFile] {
            guard let v = files[file] ?? (file == Self.useCasesFile ? .object(["use_cases": .array([])]) : nil), v["use_cases"] != nil || file == Self.useCasesFile else { continue }
            let list = v["use_cases"]?.array ?? []
            var o: [String: JSONValue] = ["id": .string(id), "title": .string(name), "description": .string("Added on the contract board."),
                                          "restricted": .bool(restricted)]
            if let r { o["recipe"] = .string(r) }
            if list.contains(where: { $0["intents"] != nil }) || (file == Self.useCasesFile && list.isEmpty) { o["intents"] = .array([]) }
            if let ch = list.first?["channels"] { o["channels"] = ch }
            next[file] = v.setting(["use_cases": .array(list + [.object(o)])])
            touched.insert(file)
        }
        try propose(next, touching: touched)
    }

    /// A new intent card in `lane`: it routes to the lane's recipe, or (a restricted lane) is a lock a person decides.
    /// The id is a snake-case slug; keywords are what the runtime's scorer matches.
    public mutating func addIntent(id raw: String, title: String, lane: String, keywords: [String] = [], description: String = "") throws {
        let id = Self.slugId(raw)
        guard !id.isEmpty else { throw IntakeRefusal(check: "board", message: "an intent needs an id") }
        guard card(id) == nil else { throw IntakeRefusal(check: "board", message: "the intent \(id) is already on the board") }
        guard let dest = lanes.first(where: { $0.id == lane }) else { throw IntakeRefusal(check: "board", message: "no use case \(lane) on the board") }
        let ks = keywords.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        let target: IntakeTarget = dest.restricted || (dest.recipe ?? "").isEmpty ? .person(nil) : .recipe(dest.recipe!)
        let name = title.trimmingCharacters(in: .whitespaces).isEmpty ? id.replacingOccurrences(of: "_", with: " ").capitalized : title.trimmingCharacters(in: .whitespaces)
        var o: [String: JSONValue] = ["id": .string(id), "use_case": .string(lane), "title": .string(name),
                                      "description": .string(description.isEmpty ? "Added on the contract board." : description),
                                      "risk": .string(dest.restricted ? "high" : "medium"), "restricted": .bool(target.decision != "route"),
                                      "decision": .string(target.decision), "keywords": .array(ks.map { .string($0) }), "examples": .array([])]
        if case .recipe(let r) = target { o["recipe"] = .string(r) }
        var next = files
        var touched: Set<String> = [Self.intentsFile]
        next[Self.intentsFile] = intentsJSON.setting(["intents": .array(intentList + [.object(o)])])
        if let c = files[Self.contractFile], let list = c["intents"]?.array {
            next[Self.contractFile] = c.setting(["intents": .array(list + [.object(o.filter { $0.key != "restricted" })])])
            touched.insert(Self.contractFile)
        }
        withUseCases(&next, &touched) { Self.listing($0, intent: id, in: lane) }
        try propose(next, touching: touched, stricter: target.decision != "route")
    }

    /// `Vendor payments` → `vendor_payments`.
    public static func slugId(_ s: String) -> String {
        s.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "_" }.reduce(into: "") { $0.append($1) }
            .split(separator: "_").joined(separator: "_")
    }

    /// The customer's controls with one value laid over them: the default's own value removes the key (so the default
    /// applies), anything else is written. C16 refuses a value that loosens the default.
    mutating func setCustomer(_ path: [String], _ value: JSONValue, default def: JSONValue?, what: String) throws {
        var next = files
        let cust = files[ControlsModel.customerFile] ?? .object(["note": "The customer's controls: they only tighten the defaults."])
        guard let section = path.first, path.count == 2 else { return }
        var o = cust[section]?.object ?? [:]
        o[path[1]] = value == def ? nil : value
        next[ControlsModel.customerFile] = o.isEmpty ? cust.removing(section) : cust.setting([section: .object(o)])
        try propose(next, touching: [ControlsModel.customerFile])
    }

    /// An approval limit (`approval_limits.<key>`, e.g. `invoice_usd`), in the customer's controls. Higher than the
    /// default is refused (C16: limits only tighten).
    public mutating func setApprovalLimit(_ key: String, _ value: Double) throws {
        guard value >= 0 else { throw IntakeRefusal(check: "C16", message: "an approval limit is 0 or more") }
        try setCustomer(["approval_limits", key], .number(value), default: controls?.defaults["approval_limits"]?[key], what: key)
    }

    /// A budget (`budgets.daily_usd` or `budgets.per_case_usd`). Higher than the default is refused (C16).
    public mutating func setBudget(_ key: String, _ value: Double) throws {
        guard value > 0 else { throw IntakeRefusal(check: "C16", message: "a budget is more than 0") }
        try setCustomer(["budgets", key], .number((value * 100).rounded() / 100), default: controls?.defaults["budgets"]?[key], what: key)
    }

    /// A use case's data class (`data_classes.<use case>`). Lower than the default is refused (C16: a class only goes up).
    public mutating func setDataClass(useCase: String, _ cls: String) throws {
        guard Self.dataClasses.contains(cls) else { throw IntakeRefusal(check: "C16", message: "a data class is one of \(Self.dataClasses.joined(separator: ", "))") }
        let before = files, beforeDirty = dirty
        try setCustomer(["data_classes", useCase], .string(cls), default: controls?.defaults["data_classes"]?[useCase], what: useCase)
        // LAB-2799: checked right here against the recipes the lane routes to (C2). A raise that lets a model see a class
        // it may not is refused in C2's words, and nothing changes: pick a model that may see it in the Factory first.
        let was = Set(laneC2Problems(useCase, files: before).map(\.id))
        if let bad = laneC2Problems(useCase, files: files).first(where: { !was.contains($0.id) }) {
            files = before; dirty = beforeDirty
            throw IntakeRefusal(check: "C2", message: "\(useCase) cannot carry \(cls) data yet: \(bad.message). Give that step a model that may see \(cls) data in the Factory first")
        }
    }

    /// LAB-2799 · X1 on the board: a routable lane whose recipe serves another use case gets the one-click fix "Add
    /// <lane> to <recipe>'s use cases" (the recipe's `use_cases`, so the lane it already serves keeps working). The fix
    /// edits the recipe file in place (`ProjectFixes.apply`), the Factory's file, so it is applied at once, not staged.
    public func recipeUseCaseFix(_ lane: String) -> Fix? {
        guard let l = lanes.first(where: { $0.id == lane }), !l.restricted, let rid = l.recipe, !rid.isEmpty else { return nil }
        for rel in ProjectCheck.recipeFiles(project.root) {
            guard let v = SystemProjectChecks.read(project.root, "recipes/\((rel as NSString).lastPathComponent)") else { continue }
            let r = CrossPlaceFacts.Recipe(file: "recipes/\((rel as NSString).lastPathComponent)", id: v["recipe"]?.string ?? v["id"]?.string ?? "", json: v)
            guard r.id == rid, r.useCase != nil, !r.serves(lane) else { continue }
            return X1RoutedIntentNamesARecipe.addUseCase(lane, to: r)
        }
        return nil
    }

    /// The recipes a lane routes to: its own recipe and its cards' (LAB-2799).
    public func routedRecipes(_ lane: String) -> [String] {
        var out: [String] = []
        if let r = lanes.first(where: { $0.id == lane })?.recipe, !r.isEmpty { out.append(r) }
        for c in cards where c.useCase == lane { if case .recipe(let r) = c.target, !out.contains(r) { out.append(r) } }
        return out
    }

    /// C2 on every recipe the lane routes to, with the lane's class (as `files` set it) flowing in: each recipe is
    /// checked at the stricter of its own class and the lane's. Recipe name prefixed to each message.
    public func laneC2Problems(_ lane: String, files fs: [String: JSONValue]) -> [CanvasProblem] {
        let root = project.root
        var ctx = CheckContext.load(project: root, place: .design)
        if let d = fs[ControlsModel.defaultsFile] { ctx.controls = ControlsModel(defaults: d, customer: fs[ControlsModel.customerFile]) }
        guard let laneClass = ctx.controls?.dataClass(useCase: lane) else { return [] }
        let wanted = Set(routedRecipes(lane))
        var out: [CanvasProblem] = []
        for rel in ProjectCheck.recipeFiles(root) {
            guard var g = try? ProjectCheck.graph(root, rel) else { continue }
            let rid = g.settings["recipe"]?.string ?? g.settings["id"]?.string ?? ""
            guard wanted.contains(rid) else { continue }
            let own = GraphFacts(g).dataClass(ctx)
            g.settings["data_class"] = .string(DataFields.stricter(own, laneClass))
            out += C2RestrictedDataNeverReachesAHostedModel().run(g, ctx).filter { $0.severity == .error }.map {
                CanvasProblem(check: "C2", at: $0.at, message: "\(rid): \($0.message)", fixes: $0.fixes, key: "\(rid):\($0.id)")
            }
        }
        return out
    }

    public static let dataClasses = ["public", "internal", "confidential", "restricted"]

    /// The controls a lane's inspector edits in place: the approval limits and budgets as they apply, and the lane's class.
    public var approvalLimits: [IntakeControlValue] {
        let d = controls?.defaults["approval_limits"]?.object ?? [:]
        return d.keys.sorted().compactMap { k in
            guard case .number(let cap)? = d[k] else { return nil }
            return IntakeControlValue(key: k, value: controls?.value("approval_limits")?[k]?.double ?? cap, ceiling: cap)
        }
    }
    public var budgets: [IntakeControlValue] {
        let d = controls?.defaults["budgets"]?.object ?? [:]
        return d.keys.sorted().compactMap { k in
            guard let cap = d[k]?.double else { return nil }
            return IntakeControlValue(key: k, value: controls?.value("budgets")?[k]?.double ?? cap, ceiling: cap)
        }
    }

    // MARK: Examples, scored live (LAB-2620)

    public struct ScoredExample: Equatable, Sendable, Identifiable {
        public var id: String { lane.rawValue + ":" + text }
        public var text: String
        public var lane: ExampleLane
        /// This intent's score, and the top intent and its score.
        public var score: Double
        public var top: String?
        public var topScore: Double
        /// Where the example would land on this board: this card's wire, another card, or a person (nothing confident).
        public var landsHere: Bool
        /// Does the lane agree with where it lands? yes → lands here; near miss → not here (a person or a neighbour);
        /// no → this intent does not reach its threshold.
        public var agrees: Bool
        public var says: String
    }

    /// The scorer the runtime uses (keyword and pattern rules), on the edited intents.
    var scorer: IntentScorer { IntentScorer(project: edited) }

    /// The threshold an intent needs to count (its dial, else the project's; a lock counts from the restricted one).
    public func needed(_ c: IntakeCard) -> Double { c.threshold ?? (c.isLock ? restrictedThreshold : threshold) }

    public func scoredExamples(_ id: String) -> [ScoredExample] {
        guard let c = card(id) else { return [] }
        let s = scorer
        let byId = Dictionary(cards.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return ExampleLane.allCases.flatMap { lane in
            (c.examples[lane] ?? []).map { text in
                let scores = s.score(text: text, attachments: []).scores
                let mine = scores.first { $0.0 == id }?.1 ?? 0
                let present = scores.filter { sc in byId[sc.0].map { sc.1 >= needed($0) - 1e-9 } ?? false }
                let top = scores.first
                let here = mine >= needed(c) - 1e-9 && (present.first?.0 == id || present.contains { $0.0 == id })
                let agrees: Bool
                let says: String
                switch lane {
                case .yes:
                    agrees = here
                    says = here ? "lands here (\(Self.fmt(mine)) ≥ \(Self.fmt(needed(c))))"
                        : present.first.map { "goes to \($0.0) instead (\(Self.fmt($0.1)))" } ?? "no intent is confident: a person reads it (\(Self.fmt(mine)))"
                case .nearMiss:
                    agrees = !here
                    says = here ? "lands here, but it is a near miss (\(Self.fmt(mine)))"
                        : present.first.map { "goes to \($0.0) (\(Self.fmt($0.1)))" } ?? "goes to a person (\(Self.fmt(mine)) < \(Self.fmt(needed(c))))"
                case .no:
                    agrees = mine < needed(c) - 1e-9
                    says = agrees ? "kept out (\(Self.fmt(mine)))" : "reaches \(id) (\(Self.fmt(mine))): add a keyword elsewhere or move it"
                }
                return ScoredExample(text: text, lane: lane, score: mine, top: top?.0, topScore: top?.1 ?? 0, landsHere: here, agrees: agrees, says: says)
            }
        }
    }

    /// "18 of 18 yes-examples land here; 3 near-misses go to a person".
    public func examplesVerdict(_ id: String) -> (agree: Bool, headline: String, detail: String) {
        let s = scoredExamples(id)
        let yes = s.filter { $0.lane == .yes }, near = s.filter { $0.lane == .nearMiss }, no = s.filter { $0.lane == .no }
        let ok = s.allSatisfy(\.agrees)
        var parts = ["\(yes.filter(\.agrees).count) of \(yes.count) yes-examples land here"]
        if !near.isEmpty { parts.append("\(near.filter(\.agrees).count) of \(near.count) near-misses go elsewhere") }
        if !no.isEmpty { parts.append("\(no.filter(\.agrees).count) of \(no.count) no-examples are kept out") }
        return (ok, ok ? "Examples agree with the wiring" : "\(s.filter { !$0.agrees }.count) example\(s.filter { !$0.agrees }.count == 1 ? "" : "s") disagree with the wiring",
                parts.joined(separator: "; "))
    }

    // MARK: Saving

    /// Trials T3e: the bytes `save()` would write, file by file (nothing written), for the Save-as-live hold and drafts.
    public func pendingChanges() throws -> [String: Data?] {
        var out: [String: Data?] = [:]
        for f in dirty { if let v = files[f], let t = try ProjectEdits.text(project: project.root, rel: f, value: v) { out[f] = Data(t.utf8) } }
        return out
    }

    /// LAB-2763 · Trials T3c: a saved draft of one intake file (`.oneroof/drafts/intake/…`) taken as an unsaved edit. A
    /// draft equal to the file as saved changes nothing; returns whether it did.
    @discardableResult
    public mutating func adoptDraft(_ rel: String, _ value: JSONValue) -> Bool {
        guard rel.hasPrefix("intake/"), files[rel] != value else { return false }
        files[rel] = value
        dirty.insert(rel)
        return true
    }

    /// Write the touched files into the project (order and formatting kept); the reference is refused.
    @discardableResult
    public mutating func save() throws -> [String] {
        let written = try ProjectEdits.save(Dictionary(uniqueKeysWithValues: dirty.compactMap { f in files[f].map { (f, $0) } }),
                                            project: project.root, readOnly: project.readOnly)
        project.files = files
        dirty = []
        return written
    }

    static func fmt(_ v: Double) -> String { String(format: "%.2f", v) }
}
