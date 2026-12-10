import Foundation

// LAB-2526 · V2 F8 · New system › Create project (design reference V2 § 11.1, D43). Writes a complete system folder from
// the six answers: 2.0.16's E8 draft first (`NewSystem.draft`: the reference copied, its own words in system.yaml,
// golden sets emptied, conformance removed), then the V2 layer over it:
//
//   intake/     the contract trimmed to the archetype's intents, the locks from answer 5 (a lock intent and a
//               restriction per "never", a data-class rule for data that must not leave), routed intents pointing at
//               the new recipes
//   recipes/    one recipe per answer pattern, built from F3's recipe types (`RecipeTypes.file`, format 3)
//   agents/     only the agents the recipes and Intake use (each keeps its § 9 agent type)
//   team.yaml   the people named in answer 3 (and the reviewers register rebuilt from it, which the engine reads)
//   models.yaml only the models those agents run, each with its versions; the package pins them
//   package/manifest.yaml  a skeleton: name, version, pins, the exams the agents sit
//   trials/     the cast from the team, and the first trial set from answer 6: one draft (ghost) scenario per stand-in
//               sample, drafted by Rehearse on the emulator from the archetype's recordings (never a real model)
//   new-system.json  the answers, the archetype and every block's reason, so the project remembers where it came from

public struct NewSystemCreated: Equatable, Sendable {
    public var path: String
    public var recipes: [String]
    public var agents: [String]
    /// `trials/scenarios/<id>.yaml` of each draft.
    public var drafts: [String]
    public var team: [String]
    public var models: [String]
}

public extension NewSystem {
    /// The file that records how the project was made (answers, archetype, reasons).
    static let recordFile = "new-system.json"

    /// Create project (§ 11.1): write the system folder for `answers` at `dst` from the reference at `reference`.
    @discardableResult
    static func create(_ answers: SixAnswers, reference: String, to dst: String) throws -> NewSystemCreated {
        let plan = NewSystemPlan(answers)
        guard plan.problems.isEmpty else { throw StudioError(status: 0, message: plan.problems.joined(separator: "; ")) }
        // Scenario titles of the reference, read before its trials are replaced (the drafts' titles name them).
        let refTitles = referenceTitles(reference)

        // 1. 2.0.16's E8 draft: copy, the customer's words, the floor restriction, emptied golden sets.
        let e8 = NewSystemAnswers(name: answers.name, customer: answers.customer.isEmpty ? answers.name : answers.customer,
                                  arrives: answers.comesIn, channels: plan.channels, archetypes: Set(plan.archetypes.map(\.e8)),
                                  never: [], dataClass: "confidential", reviewers: plan.people)
        let p = try draft(e8, reference: reference, to: dst)
        var w = ProjectWriter(root: p)
        // LAB-3004: an archetype whose stand-ins live outside the reference (archetype 4, from examples/proposal-desk)
        // brings its agents, recordings, tools, data, exam and intake entries now; the steps below trim them like any other.
        var packUseCases: [[String: Any]] = []
        for a in plan.archetypes {
            guard let src = standInSource(a, reference: reference) else {
                if a.standInSource != nil { throw StudioError(status: 0, message: "\(a.title) needs its stand-ins in examples/\(a.standInSource!), which is missing") }
                continue
            }
            packUseCases += try overlayStandIns(&w, archetype: a, from: src)
        }

        // 2. Recipes from F3's types, one per answer pattern.
        try w.clear("recipes")
        var recipeIds: [String] = []
        for a in plan.archetypes {
            guard let type = RecipeTypes.named(a.recipeType) else { continue }
            var data = try RecipeTypes.file(type, id: a.recipeId, name: a.title)
            // LAB-2740: answer 4 becomes a real write block after the sign-off (it was a `system.yaml` note only).
            if let label = plan.writeLabel { data = try withWriteBlock(data, label: label, where: plan.writeWhere) }
            try w.writeData("recipes/\(a.recipeId).yaml", data)
            recipeIds.append(a.recipeId)
        }
        let recipeFor = Dictionary(uniqueKeysWithValues: plan.archetypes.map { ($0.referenceRecipe, $0.recipeId) })

        // 3. The contract: the archetype's intents, the restricted floor, out of scope, and a lock per "never".
        let routed = Set(plan.archetypes.flatMap(\.intents))
        let floorIntents: Set<String> = ["vendor_bank_change", "payment_request", "out_of_scope"]
        let restrictionLocks = plan.locks.filter { $0.kind == .restriction }
        let lockUseCase = "locks"
        func lockIntentId(_ l: NewSystemLock) -> String { "lock_" + l.slug.replacingOccurrences(of: "-", with: "_") }
        func lockIntent(_ l: NewSystemLock, full: Bool) -> [String: Any] {
            let words = keyPhrase(l.says)
            var i: [String: Any] = ["id": lockIntentId(l), "use_case": lockUseCase, "title": "Never: \(l.says)",
                                    "description": "From New system, answer 5: \(l.says). A request that matches always goes to a person.",
                                    "risk": "high", "restricted": true, "decision": "person",
                                    "keywords": lockKeywords(l.says),
                                    "examples": [l.says, "Please go ahead: \(l.says.lowercased()).", "Can you \(words) for us today?"]]
            if full { i["restriction"] = "never-" + l.slug; i["recipe"] = NSNull() }
            return i
        }
        let primaryRecipe = plan.primary.recipeId
        // LAB-2815: the routed use cases the project keeps get ids from the answers (the system's name), never the
        // reference's (`regulatory_dockets` on a renewals desk). The floor ones (restricted, out of scope) keep theirs.
        // The reference's own list (the draft already dropped some from use_cases.json, never from the contract).
        let refUseCases = (((SystemProjectChecks.read(reference, "intake/use_cases.json")?["use_cases"]?.any as? [[String: Any]])
                           ?? (w.obj("intake/use_cases.json")["use_cases"] as? [[String: Any]])) ?? []) + packUseCases
        let keptIntentsAll = routed.union(floorIntents).union(restrictionLocks.map(lockIntentId))
        let routedUC = refUseCases.filter { u in
            u["recipe"] is String && (u["restricted"] as? Bool) != true && (u["id"] as? String) != "out_of_scope"
                && ((u["intents"] as? [String]) ?? []).contains(where: keptIntentsAll.contains)
        }
        let useCaseRename = Self.useCaseIds(routedUC, answers: answers, taken: Set(refUseCases.compactMap { $0["id"] as? String }).union([lockUseCase]))
        let droppedUC = Set(refUseCases.compactMap { u -> String? in
            guard let id = u["id"] as? String, u["recipe"] is String, (u["restricted"] as? Bool) != true, useCaseRename[id] == nil else { return nil }
            return id
        })
        func trimUseCases(_ list: [[String: Any]], intents keep: Set<String>) -> [[String: Any]] {
            var out = list.compactMap { u -> [String: Any]? in
                var v = u
                let ids = (u["intents"] as? [String]) ?? []
                let id = u["id"] as? String ?? ""
                let mine = ids.filter(keep.contains)
                if !ids.isEmpty && mine.isEmpty && id != "out_of_scope" { return nil }
                // LAB-2815: a file with no intents per use case (the contract) drops the reference's routed use cases
                // the project does not keep, and renames the ones it does.
                if droppedUC.contains(id) { return nil }
                if let new = useCaseRename[id] {
                    v["id"] = new
                    v["title"] = routedUC.count > 1 ? "\(answers.name) · \(Self.archetypeFor(u, plan: plan)?.title ?? id)" : answers.name
                }
                if u["intents"] != nil { v["intents"] = mine }
                if let r = u["recipe"] as? String {
                    // The use case routes to the first of its kept intents' recipes.
                    v["recipe"] = recipeFor[r] ?? plan.archetypes.first { a in a.intents.contains(where: mine.contains) }?.recipeId ?? primaryRecipe
                }
                if (u["restricted"] as? Bool) != true, v["recipe"] != nil, v["id"] as? String != "out_of_scope" {
                    v["description"] = useCaseWords(answers)
                }
                v["channels"] = plan.channels
                return v
            }
            if !restrictionLocks.isEmpty {
                var lock: [String: Any] = ["id": lockUseCase, "title": "Never (answer 5)", "restricted": true, "channels": plan.channels,
                                           "description": "Locks from New system: requests that match go to a person, never to a recipe."]
                if list.first?["intents"] != nil { lock["intents"] = restrictionLocks.map(lockIntentId); lock["lead"] = false; lock["labs"] = [String]() }
                out.append(lock)
            }
            return out
        }
        func trimIntents(_ list: [[String: Any]], full: Bool) -> [[String: Any]] {
            var out = list.filter { i in
                let id = i["id"] as? String ?? ""
                return routed.contains(id) || floorIntents.contains(id)
            }.map { i -> [String: Any] in
                var v = i
                if let r = i["recipe"] as? String { v["recipe"] = recipeFor[r] ?? primaryRecipe }
                if let u = i["use_case"] as? String, let new = useCaseRename[u] { v["use_case"] = new }   // LAB-2815
                return v
            }
            out += restrictionLocks.map { lockIntent($0, full: full) }
            return out
        }
        let keptIntents = routed.union(floorIntents).union(restrictionLocks.map(lockIntentId))
        var uc = w.obj("intake/use_cases.json")
        uc["use_cases"] = trimUseCases((uc["use_cases"] as? [[String: Any]]) ?? [], intents: keptIntents)
        try w.write("intake/use_cases.json", uc)
        var ints = w.obj("intake/intents.json")
        ints["intents"] = trimIntents((ints["intents"] as? [[String: Any]]) ?? [], full: true)
        try w.write("intake/intents.json", ints)
        var contract = w.obj("intake/contract.json")
        contract["system"] = answers.name
        contract["use_cases"] = trimUseCases((contract["use_cases"] as? [[String: Any]]) ?? [], intents: keptIntents)
        contract["intents"] = trimIntents((contract["intents"] as? [[String: Any]]) ?? [], full: false)
        try w.write("intake/contract.json", contract)
        // The runtime's intent rules: the kept intents' own, plus each lock's phrase.
        var rules = w.obj("intake/rules.json")
        var r = ((rules["rules"] as? [String: Any]) ?? [:]).filter { keptIntents.contains($0.key) }
        for l in restrictionLocks { r[lockIntentId(l)] = [[lockPattern(keyPhrase(l.says)), 0.9]] }   // LAB-2737: inflections and gaps
        rules["rules"] = r
        if let d = rules["doc_type_intent"] as? [String: String] { rules["doc_type_intent"] = d.filter { keptIntents.contains($0.value) } }
        try w.write("intake/rules.json", rules)

        // Restrictions: the floor, the reference's floor locks on the intents it keeps, and one per "never".
        var res = w.obj("intake/restrictions.yaml")
        let refRes = SystemProjectChecks.read(reference, "intake/restrictions.yaml")?["restrictions"]?.array ?? []
        var list: [[String: Any]] = refRes.compactMap { v in
            guard let o = v.any as? [String: Any] else { return nil }
            let named = (o["intents"] as? [String]) ?? []
            return named.isEmpty || named.allSatisfy(keptIntents.contains) ? o : nil
        }
        for l in plan.locks {
            if l.kind == .restriction {
                list.append(["id": "never-" + l.slug, "says": l.says, "intents": [lockIntentId(l)], "decision": "person",
                             "reason": "the owner's answer to \"what must never happen?\" (New system, answer 5): a person handles it"])
            } else {
                list.append(["id": "never-" + l.slug, "says": l.says, "intents": [String](), "decision": "person",
                             "reason": "data-class rule (New system, answer 5): restricted inputs are read by code only; hosted models are refused on them (controls: allowed_models.restricted)"])
            }
        }
        res["restrictions"] = list
        try w.write("intake/restrictions.yaml", res)

        // Controls: the reference's data class per kept use case (the stand-ins' own), the locks restricted, hosted
        // models refused on restricted data.
        var ctl = w.obj("intake/controls.defaults.yaml")
        let refCtl = SystemProjectChecks.read(reference, "intake/controls.defaults.yaml")
        let keptUC = Set(((uc["use_cases"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String })
        var classes: [String: String] = [:]
        let oldUC = Dictionary(useCaseRename.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
        for id in keptUC { classes[id] = refCtl?["data_classes"]?[oldUC[id] ?? id]?.string ?? (id == lockUseCase ? "restricted" : "confidential") }
        ctl["data_classes"] = classes
        var switches: [String: Bool] = [:]
        for id in keptUC { switches[id] = refCtl?["use_cases"]?[oldUC[id] ?? id]?.bool ?? true }
        ctl["use_cases"] = switches
        var allowed = (ctl["allowed_models"] as? [String: [String]]) ?? [:]
        if plan.locks.contains(where: { $0.kind == .dataClass }) { allowed["restricted"] = ["rules"] }
        ctl["allowed_models"] = allowed
        try w.write("intake/controls.defaults.yaml", ctl)
        let customerControls = "intake/controls.yaml"
        if w.exists(customerControls) {
            var cc = w.obj(customerControls)
            func renamed(_ m: [String: Any]) -> [String: Any] {
                Dictionary(m.map { (useCaseRename[$0.key] ?? $0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
            }
            if let on = cc["use_cases"] as? [String: Any] { cc["use_cases"] = renamed(on).filter { keptUC.contains($0.key) } }
            if let dc = cc["data_classes"] as? [String: Any] { cc["data_classes"] = renamed(dc).filter { keptUC.contains($0.key) } }
            try w.write(customerControls, cc)
        }

        // 4. Agents: the ones the recipes play and the intent recogniser.
        var agents = Set<String>(["intent-refiner"])
        for id in recipeIds {
            for (_, role) in (w.json("recipes/\(id).yaml")?["roles"]?.object ?? [:]) { if let a = role["agent"]?.string { agents.insert(a) } }
        }
        for f in w.list("agents") where f.hasSuffix(".yaml") {
            let id = (f as NSString).deletingPathExtension
            if !agents.contains(id) { try w.remove("agents/" + f) }
        }
        let keptAgents = w.list("agents").filter { $0.hasSuffix(".yaml") }.map { ($0 as NSString).deletingPathExtension }.sorted()

        // Recordings and eval sets only for the agents kept; train jobs only for kept models.
        var exams = Set<String>()
        var modelIds = Set<String>(["rules"])
        for a in keptAgents {
            let v = w.json("agents/\(a).yaml")
            if let e = v?["exam"]?.string { exams.insert(e) }
            if let m = v?["model"]?.string { modelIds.insert(m) }
        }
        for id in recipeIds {
            for (_, role) in (w.json("recipes/\(id).yaml")?["roles"]?.object ?? [:]) { if let m = role["model"]?.string { modelIds.insert(m.components(separatedBy: "@")[0]) } }
        }
        for f in w.list("data/recordings") where f.hasSuffix(".jsonl") {
            if !keptAgents.contains((f as NSString).deletingPathExtension) { try w.remove("data/recordings/" + f) }
        }
        for f in w.list("evals/sets") {
            let id = (f as NSString).deletingPathExtension
            if !exams.contains(id) {
                try w.remove("evals/sets/" + f)
                try? w.remove("evals/items/\(id).jsonl")
            }
        }
        for f in w.list("train/jobs") {
            let v = w.json("train/jobs/" + f)
            let names = [v?["agent"]?.string, v?["model"]?.string, v?["base"]?.string, (f as NSString).deletingPathExtension.components(separatedBy: "-").first].compactMap { $0 }
            if !names.contains(where: { keptAgents.contains($0) || modelIds.contains($0) }) { try w.remove("train/jobs/" + f) }
        }
        if w.exists("train/datasets.yaml") {
            var ds = w.obj("train/datasets.yaml")
            let sets = ((ds["datasets"] as? [[String: Any]]) ?? []).filter { d in ((d["files"] as? [String]) ?? []).allSatisfy(w.exists) }
            ds["datasets"] = sets
            if let h = ds["history"] as? [[String: Any]] { ds["history"] = h.filter { keptAgents.contains(($0["model"] as? String) ?? "") } }
            try w.write("train/datasets.yaml", ds)
        }
        if w.list("train/jobs").isEmpty, (w.obj("train/datasets.yaml")["datasets"] as? [Any])?.isEmpty ?? true { try? w.remove("train") }

        // LAB-2737: stand-in data outside the archetype goes: samples whose intents the contract no longer keeps, and the
        // dockets or documents no kept recipe, exam or sample reads. The register stays (the reviewers live in it).
        try pruneStandIns(&w, plan: plan, keptIntents: keptIntents, exams: exams)
        // LAB-2815: the stand-in requests and the customer profile name the use cases by their new ids too.
        var rel = w.list("data/requests").filter { $0.hasSuffix(".json") }.map { "data/requests/" + $0 }
        if w.exists("data/register/profile.json") { rel.append("data/register/profile.json") }
        for f in rel {
            let o = w.obj(f)
            let r = Self.renameUseCases(o, rename: useCaseRename, drop: droppedUC)
            if !NSDictionary(dictionary: o).isEqual(to: r as? [String: Any] ?? [:]) { try w.write(f, r) }
        }

        // 5. models.yaml: only the models named, each with its versions (the package pins the first).
        var models = w.obj("models.yaml")
        let keptModels = ((models["models"] as? [[String: Any]]) ?? []).filter { modelIds.contains(($0["id"] as? String) ?? "") }
        models["models"] = keptModels
        try w.write("models.yaml", models)
        var pins: [String: String] = [:]
        for m in keptModels { if let id = m["id"] as? String, let v = (m["versions"] as? [String])?.first { pins[id] = v } }

        // 6. The team from answer 3, and the reviewers register the engine reads rebuilt from it.
        // LAB-2814: the owner covers the project's own categories and document types, so the router gives them the
        // cases and only escalations reach the root.
        let ownCategories = (((w.obj("intake/use_cases.json")["use_cases"] as? [[String: Any]]) ?? []).compactMap { u -> String? in
            (u["restricted"] as? Bool) == true || u["recipe"] == nil || u["recipe"] is NSNull ? nil : u["id"] as? String
        } + ((w.obj("data/register/obligations.json")["obligations"] as? [[String: Any]]) ?? []).compactMap { $0["category"] as? String })
        let ownDocTypes = w.list("data/documents").filter { d in
            var dir: ObjCBool = false
            return d != "unknown" && FileManager.default.fileExists(atPath: w.path("data/documents/" + d), isDirectory: &dir) && dir.boolValue
        }
        var seenCategory = Set<String>()
        let team = teamRegistry(plan, name: answers.name, categories: ownCategories.filter { seenCategory.insert($0).inserted }, docTypes: ownDocTypes)
        try w.write(TeamRegistry.file, teamJSON(team, plan: plan))
        var reg = w.obj("data/register/reviewers.json")
        reg["reviewers"] = team.reviewersRegister.map(\.any)
        reg["note"] = "Rebuilt by New system from team.yaml (the people named in answer 3). The engine routes to the first reviewer whose covers hold the case, then the '*' root."
        try w.write("data/register/reviewers.json", reg)

        // 7. The package skeleton.
        var pkg = w.obj("package/manifest.yaml")
        let refPkg = pkg
        pkg = ["name": SystemProjectChecks.slug(answers.name), "version": "0.1.0", "customer": e8.customer, "models": pins,
               "evals": ((refPkg["evals"] as? [String: Any]) ?? [:]).filter { exams.contains($0.key) },
               "images": refPkg["images"] ?? [String: String](), "env": refPkg["env"] ?? [String](),
               "install": refPkg["install"] ?? ["command": "./install.sh"]]
        try w.write("package/manifest.yaml", pkg)

        // 8. system.yaml: what it is for, what gets written, where it came from.
        var sys = w.obj("system.yaml")
        sys["archetypes"] = plan.archetypes.map(\.rawValue)
        sys["purpose"] = [answers.decide, answers.comesIn].first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map { "Decide: \($0)" }
            ?? "Drafted by New system: describe what the system is for."
        sys["data_classes"] = Array(Set(classes.values).union(["synthetic"])).sorted()
        sys["drafted_by"] = "New system (six questions, V2 F8)"
        if let label = plan.writeLabel {
            // LAB-2740: the note now names the write block each recipe carries.
            sys["writes"] = [["what": answers.written, "label": label, "where": plan.writeWhere ?? "", "through": "outbox", "after": "sign-off", "idempotency_key": "case id",
                              "blocks": recipeIds.map { "\($0)#\(writeBlockId(label))" }]]
        }
        try w.write("system.yaml", sys)

        // 9. Trials: the cast from the team; the reference's stories go.
        try? w.remove(TrialsLayout.folder)
        try w.writeText("trials/cast.yaml", castYAML(team))
        var drafts: [String] = []
        if answers.answered(6) {
            drafts = try draftTrials(plan, project: p, recipes: recipeIds, titles: refTitles)
        }

        // 10. The record of how it was made.
        let record: [String: Any] = [
            "format": 1, "made_by": "New system (V2 F8, LAB-2526)", "answers": try JSONSerialization.jsonObject(with: JSONEncoder().encode(answers)),
            "archetypes": plan.archetypes.map(\.rawValue), "archetype_guessed": plan.archetypeGuessed, "recipes": recipeIds,
            "blocks": plan.blocks.map { b -> [String: Any] in
                var o: [String: Any] = ["id": b.id, "label": b.label, "why": b.why, "ghost": b.ghost]
                if let a = b.answer { o["answer"] = a }
                if let t = b.agentType { o["agent_type"] = t }
                if let a = b.agent { o["agent"] = a }
                return o
            },
            "ghosts": plan.ghosts.map(\.id), "drafts": drafts,
        ]
        try w.write(recordFile, record)
        // LAB-2737: the manifest matches the folder as made (pruned files leave, rewritten ones get their new hash, new
        // ones are listed).
        try refreshManifest(w)
        return NewSystemCreated(path: p, recipes: recipeIds, agents: keptAgents, drafts: drafts, team: team.people.map(\.id), models: keptModels.compactMap { $0["id"] as? String })
    }

    // MARK: Rehearse from the New system page (LAB-2737)

    /// Rehearses the answers before (or after) Create project: the system is written to a scratch folder (or `project`
    /// when it was already created), then one stand-in sample is rehearsed on the emulator, as the Factory's Rehearse
    /// does. `sample` = a scenario or sample id; nil = the first chip of the first recipe. Nothing hosted is called.
    static func rehearse(_ answers: SixAnswers, reference: String, project: String? = nil, recipe: String? = nil,
                         sample: String? = nil) throws -> (project: String, rehearsal: Rehearsal) {
        let root: String
        if let project { root = project } else {
            var a = answers
            if a.name.trimmingCharacters(in: .whitespaces).isEmpty { a.name = "Rehearsal" }
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oneroof-new-system-rehearse-\(UUID().uuidString)").path
            root = try create(a, reference: reference, to: dir).path
        }
        let recipes = (try? FileManager.default.contentsOfDirectory(atPath: (root as NSString).appendingPathComponent("recipes")))?
            .filter { $0.hasSuffix(".yaml") }.map { ($0 as NSString).deletingPathExtension } ?? []
        let plan = NewSystemPlan(answers)
        guard let rid = recipe ?? plan.archetypes.map(\.recipeId).first(where: recipes.contains) ?? recipes.sorted().first else {
            throw StudioError(status: 0, message: "the new system has no recipe to rehearse")
        }
        let session = try RehearseSession.open(projectRoot: root, recipe: rid)
        guard session.blockers.isEmpty else { throw StudioError(status: 0, message: "Rehearse is off: " + session.blockers.joined(separator: "; ")) }
        // The first stand-in that reaches this recipe: a draft trial, else a sample routed to it, else any sample.
        let routed = plan.archetypes.first { $0.recipeId == rid }?.intents ?? []
        let key = sample ?? session.scenarios.first { s in (s.traces?.intents ?? []).contains(where: routed.contains) }?.id ?? session.scenarios.first?.id
        guard let key else { throw StudioError(status: 0, message: "no stand-in sample reaches \(rid): answer 6 drafts the first trials") }
        return (root, try session.rehearse(key))
    }

    // MARK: Stand-ins outside the reference (LAB-3004)

    /// Where an archetype's stand-ins live when the reference has none: `examples/<id>` beside the reference's folder
    /// (`<repo>/references/acme-2015` → `<repo>/examples/<id>`; in the app `Resources/references/acme-2015` →
    /// `Resources/examples/<id>`, copied by bundle.sh). nil = the archetype uses the reference, or the folder is missing.
    public static func standInSource(_ a: NewSystemArchetype, reference: String) -> String? {
        guard let id = a.standInSource else { return nil }
        let base = ((reference as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        let p = (base as NSString).appendingPathComponent("examples/\(id)")
        return FileManager.default.fileExists(atPath: (p as NSString).appendingPathComponent("system.yaml")) ? p : nil
    }

    /// The data files archetype 4's tools read (playbooks, price list, brand template) and its request set.
    internal static let playbookData = ["data/playbooks", "data/price-list.yaml", "data/brand", "data/requests.jsonl"]

    /// Copies an archetype's stand-ins from `src` into the new project: the agents its recipe type names (and their
    /// recordings and exams), the tools and data they read, the samples routed to its intents (their expected recipe
    /// renamed to the new recipe), the models those agents run, and its intents, use cases and rules in Intake. Returns
    /// the use cases it added (create renames them from the system's name, as it does the reference's).
    internal static func overlayStandIns(_ w: inout ProjectWriter, archetype a: NewSystemArchetype, from src: String) throws -> [[String: Any]] {
        let s = ProjectWriter(root: src)
        let fm = FileManager.default
        func copy(_ rel: String) throws {
            guard s.exists(rel) else { return }
            if w.exists(rel) { try w.remove(rel) }
            try fm.createDirectory(atPath: (w.path(rel) as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try fm.copyItem(atPath: s.path(rel), toPath: w.path(rel))
        }
        let agents: [String]
        switch a {
        case .playbookToHTML: agents = Array(Set(RecipeTypes.playbookAgents.values)).sorted()
        default: agents = []
        }
        var exams = Set<String>(), models = Set<String>()
        for id in agents {
            try copy("agents/\(id).yaml")
            try copy("data/recordings/\(id).jsonl")
            if let e = s.json("agents/\(id).yaml")?["exam"]?.string { exams.insert(e) }
            if let m = s.json("agents/\(id).yaml")?["model"]?.string { models.insert(m) }
        }
        for e in exams.sorted() { try copy("evals/sets/\(e).yaml"); try copy("evals/items/\(e).jsonl") }
        try copy("evals/rubric.yaml")
        // The source's own agent types (what its blocks take and give), when the new project has none yet.
        if !w.exists("types.yaml") { try copy("types.yaml") }
        for f in s.list("tools") where !f.hasPrefix("rekey") { try copy("tools/" + f) }
        for d in playbookData { try copy(d) }

        // Samples routed to the archetype's intents; their expected recipe is the new one.
        let mine = Set(a.intents)
        for f in s.list("data/requests") where f.hasSuffix(".json") {
            var o = s.obj("data/requests/" + f)
            let intents = ((o["expected"] as? [String: Any])?["intents_present"] as? [String]) ?? []
            guard !intents.isEmpty, intents.allSatisfy(mine.contains) else { continue }
            if var ex = o["expected"] as? [String: Any], ex["recipe"] as? String == a.referenceRecipe { ex["recipe"] = a.recipeId; o["expected"] = ex }
            try w.write("data/requests/" + f, o)
        }

        // The models its agents run, when the reference's registry lacks them.
        var reg = w.obj("models.yaml")
        var list = (reg["models"] as? [[String: Any]]) ?? []
        let have = Set(list.compactMap { $0["id"] as? String })
        list += ((s.obj("models.yaml")["models"] as? [[String: Any]]) ?? []).filter { m in
            guard let id = m["id"] as? String else { return false }
            return models.contains(id) && !have.contains(id)
        }
        reg["models"] = list
        try w.write("models.yaml", reg)

        // Intake: its intents, the use cases that route them, and their rules (the contract and the runtime's lists).
        func merged(_ file: String, _ key: String, keep: ([String: Any]) -> Bool) throws -> [[String: Any]] {
            var o = w.obj(file)
            let add = ((s.obj(file)[key] as? [[String: Any]]) ?? []).filter(keep)
            let ids = Set(add.compactMap { $0["id"] as? String })
            o[key] = ((o[key] as? [[String: Any]]) ?? []).filter { !ids.contains(($0["id"] as? String) ?? "") } + add
            try w.write(file, o)
            return add
        }
        let routesMine: ([String: Any]) -> Bool = { u in
            (u["restricted"] as? Bool) != true && (((u["intents"] as? [String]) ?? []).contains(where: mine.contains) || (u["recipe"] as? String) == a.referenceRecipe)
        }
        _ = try merged("intake/intents.json", "intents") { mine.contains(($0["id"] as? String) ?? "") }
        _ = try merged("intake/contract.json", "intents") { mine.contains(($0["id"] as? String) ?? "") }
        let added = try merged("intake/use_cases.json", "use_cases", keep: routesMine)
        _ = try merged("intake/contract.json", "use_cases", keep: routesMine)
        var rules = w.obj("intake/rules.json")
        var r = (rules["rules"] as? [String: Any]) ?? [:]
        for (k, v) in (s.obj("intake/rules.json")["rules"] as? [String: Any]) ?? [:] where mine.contains(k) { r[k] = v }
        rules["rules"] = r
        try w.write("intake/rules.json", rules)
        return added
    }

    // MARK: Pieces

    /// `tracker task` → `tracker_task`: the write block's id.
    static func writeBlockId(_ label: String) -> String {
        let id = label.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "_" }.reduce(into: "") { $0.append($1) }.split(separator: "_").joined(separator: "_")
        return id.isEmpty ? "write" : id
    }

    /// LAB-2740: a recipe file with answer 4 as a write block after the sign-off: the review gate's approval (and a
    /// correction, when it went the same way) goes to the write, which goes on to where the approval went before. Its
    /// key is the case id, so a retry never writes twice; the system is a stand-in until a connector is wired.
    static func withWriteBlock(_ data: Data, label: String, where place: String?) throws -> Data {
        guard var o = try JSONSerialization.jsonObject(with: data) as? [String: Any], var gates = o["gates"] as? [[String: Any]],
              let gi = gates.firstIndex(where: { (($0["answers"] as? [String]) ?? []).contains("approve") }) else { return data }
        let id = writeBlockId(label)
        let gate = gates[gi]["id"] as? String ?? "review"
        let then = gates[gi]["on_approve"] as? String ?? "finish"
        if then == id { return data }
        gates[gi]["on_approve"] = id
        if (gates[gi]["on_correct"] as? String) == then { gates[gi]["on_correct"] = id }   // approved with corrections writes too
        o["gates"] = gates
        var ts = (o["transitions"] as? [[String: Any]]) ?? []
        ts.append(["id": "\(id)>\(then)", "from": id, "to": then])
        o["transitions"] = ts
        let system = SystemProjectChecks.slug(place ?? label)
        var ws = (o["writes"] as? [[String: Any]]) ?? []
        ws.append(["id": id, "system": system.isEmpty ? "records" : system, "key": "{case.id}:\(id)", "after": "\(gate).approve",
                   "fields": ["case": "case.id"], "says": "New system, answer 4: \(label), through the outbox, after the sign-off"])
        o["writes"] = ws
        let json = try JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])
        let codec = RecipeCodec()
        return try codec.file(from: codec.graph(from: json), preserving: nil)
    }

    /// LAB-2737: drops the reference's stand-in data a new project does not use. A sample stays when the contract keeps
    /// every intent it expects; dockets stay when a kept recipe, exam or sample reads them (documents likewise).
    internal static func pruneStandIns(_ w: inout ProjectWriter, plan: NewSystemPlan, keptIntents: Set<String>, exams: Set<String>) throws {
        var needsDockets = plan.archetypes.contains(.ruleChange) || exams.contains("dockets")
        var needsDocuments = plan.archetypes.contains(.documents) || exams.contains("documents")
        for f in w.list("data/requests") where f.hasSuffix(".json") {
            let v = w.json("data/requests/" + f)
            let intents = v?["expected"]?["intents_present"]?.array.compactMap(\.string) ?? []
            guard intents.allSatisfy(keptIntents.contains) else { try w.remove("data/requests/" + f); continue }
            for a in v?["attachments"]?.array ?? [] {
                if a["kind"]?.string == "docket_pair" { needsDockets = true }
                if a["kind"]?.string == "document" { needsDocuments = true }
            }
        }
        if !needsDockets && w.exists("data/dockets") { try w.remove("data/dockets") }
        if !needsDocuments && w.exists("data/documents") { try w.remove("data/documents") }
    }

    /// LAB-2737: `data/MANIFEST.yaml` refreshed for every file in the new project (dot folders aside).
    internal static func refreshManifest(_ w: ProjectWriter) throws {
        guard ProjectManifest.exists(w.root) else { return }
        var paths = Set((w.json(ProjectManifest.file)?["files"]?.array ?? []).compactMap { $0["path"]?.string })
        let base = URL(fileURLWithPath: w.root).standardizedFileURL.path
        if let e = FileManager.default.enumerator(atPath: base) {
            for case let rel as String in e {
                if rel.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { continue }
                var dir: ObjCBool = false
                if FileManager.default.fileExists(atPath: base + "/" + rel, isDirectory: &dir), !dir.boolValue, rel != ProjectManifest.file { paths.insert(rel) }
            }
        }
        try ProjectManifest.refresh(project: w.root, paths: paths.sorted(),
                                    fallback: { ProjectManifest.Entry(path: $0, dataClass: "synthetic", source: "written by New system (V2 F8)", licence: "same as One Roof") })
    }

    /// LAB-2815 · New ids for the reference's routed use cases the project keeps: the system's name as an id
    /// (`Renewals desk` → `renewals_desk`), with the archetype after it when there is more than one
    /// (`renewals_desk_documents`). Never an id already taken (the floor's `restricted_finance`, `out_of_scope`, `locks`).
    static func useCaseIds(_ kept: [[String: Any]], answers: SixAnswers, taken: Set<String>) -> [String: String] {
        var base = SystemProjectChecks.slug(answers.name).replacingOccurrences(of: "-", with: "_")
        if base.isEmpty { base = "requests" }
        var out: [String: String] = [:], used = taken.subtracting(kept.compactMap { $0["id"] as? String })
        for u in kept {
            guard let id = u["id"] as? String else { continue }
            var new = base
            if kept.count > 1 {
                let suffix: String
                switch archetypeFor(u, plan: nil) {
                case .ruleChange?: suffix = "rule_changes"
                case .documents?: suffix = "documents"
                case .lookup?: suffix = "lookups"
                case .playbookToHTML?: suffix = "proposals"
                case nil: suffix = id
                }
                new += "_" + suffix
            }
            while used.contains(new) { new += "_cases" }
            used.insert(new)
            out[id] = new
        }
        return out
    }

    /// The archetype whose reference recipe a reference use case routes to.
    static func archetypeFor(_ u: [String: Any], plan: NewSystemPlan?) -> NewSystemArchetype? {
        guard let r = u["recipe"] as? String else { return nil }
        return NewSystemArchetype.allCases.first { $0.referenceRecipe == r }
    }

    /// LAB-2815 · A file with every `use_case: <old>` renamed, and every `use_cases: [ids]` list renamed and without the
    /// reference's routed use cases the project dropped.
    static func renameUseCases(_ v: Any, rename: [String: String], drop: Set<String>) -> Any {
        if let o = v as? [String: Any] {
            var out: [String: Any] = [:]
            for (k, x) in o {
                if k == "use_case", let s = x as? String { out[k] = rename[s] ?? s }
                else if k == "use_cases", let list = x as? [String] { out[k] = list.filter { !drop.contains($0) }.map { rename[$0] ?? $0 } }
                else { out[k] = renameUseCases(x, rename: rename, drop: drop) }
            }
            return out
        }
        if let a = v as? [Any] { return a.map { renameUseCases($0, rename: rename, drop: drop) } }
        return v
    }

    /// The words a use case gets from answers 1 and 2.
    static func useCaseWords(_ a: SixAnswers) -> String {
        var parts: [String] = []
        if a.answered(1) { parts.append("What comes in: \(a.comesIn.trimmingCharacters(in: .whitespacesAndNewlines)).") }
        if a.answered(2) { parts.append("What has to be decided: \(a.decide.trimmingCharacters(in: .whitespacesAndNewlines)).") }
        if a.answered(3) { parts.append("Signed off by: \(a.signsOff.trimmingCharacters(in: .whitespacesAndNewlines)).") }
        return parts.isEmpty ? "Drafted by New system." : parts.joined(separator: " ")
    }

    /// The two or three words a lock is recognised by ("Legal advice sent without a lawyer" → "legal advice").
    /// LAB-2737: a "never" that is a verb and a filler ("approve anything") keeps the verb and takes its object when one
    /// follows the filler ("pay anyone over $10k" → "pay over 10k", "write to the ERP" → "write erp"); filler words (anything, ever, please …) never end a phrase.
    static func keyPhrase(_ s: String) -> String {
        let words = s.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
        var out: [String] = []
        for w in words {
            if lockFiller.contains(w) { continue }
            if lockStop.contains(w) { if !out.isEmpty && !(out.count == 1 && lockVerbs.contains(out[0])) { break } else { continue } }
            out.append(w)
            if out.count == 3 { break }
        }
        return out.isEmpty ? s.lowercased() : out.joined(separator: " ")
    }

    static let lockStop: Set<String> = ["a", "an", "the", "to", "of", "on", "in", "for", "with", "without", "sent", "send", "be",
                                        "is", "are", "never", "no", "not", "our", "we", "us", "by", "from", "and", "or", "it", "its", "their", "them"]
    /// Words that say nothing about what is forbidden; skipped, never a phrase's end.
    static let lockFiller: Set<String> = ["any", "anything", "anyone", "anybody", "something", "everything", "ever", "please", "just", "all", "this", "that"]
    /// Verbs a "never" often starts with: on their own they say only the act, so the object after them is kept.
    static let lockVerbs: Set<String> = ["approve", "pay", "move", "change", "delete", "share", "sign", "write", "make", "give", "issue", "update",
                                         "close", "open", "release", "publish", "post", "transfer", "email", "commit", "merge", "deploy", "refund", "cancel"]

    /// LAB-2737: the runtime rule for a lock's phrase: each word matches its inflections (`move` → moves, moved, moving)
    /// and up to two words may sit between them ("move the money"), so a phrase is caught as people write it.
    static func lockPattern(_ phrase: String) -> String {
        let ws = phrase.split(separator: " ").map { w -> String in
            var stem = String(w)
            for suffix in ["ing", "ed", "es", "s", "e"] where stem.count >= suffix.count + 3 && stem.hasSuffix(suffix) { stem = String(stem.dropLast(suffix.count)); break }
            return NSRegularExpression.escapedPattern(for: stem) + "\\w*"
        }
        return "\\b" + ws.joined(separator: "\\W+(?:\\w+\\W+){0,2}?") + "\\b"
    }

    /// The lock intent's keywords: the phrase, the whole answer, and the phrase's object alone when it starts with a verb.
    static func lockKeywords(_ says: String) -> [String] {
        let p = keyPhrase(says)
        var ks = [p, says.lowercased()]
        let parts = p.split(separator: " ").map(String.init)
        if parts.count > 1, lockVerbs.contains(parts[0]) { ks.append(parts.dropFirst().joined(separator: " ") + " " + parts[0]) }
        return Array(Set(ks)).sorted()
    }

    /// team.yaml from answer 3. One person: they own every case and are the root of the register. More than one
    /// (LAB-2814): the engine sends every escalation to the root, so the root must be the top of the chain, never the
    /// first-named owner (an owner's escalation came back to them). The root is the most senior title named (chief, VP,
    /// director, controller …), else the last person named; the others keep their order as the chain below it: the
    /// first of them owns the cases (covering the project's categories and document types, so the router gives them
    /// their cases), each escalates to the next, the last to the root, and the root to nobody. Nobody named → one
    /// "Owning reviewer" to rename.
    static func teamRegistry(_ plan: NewSystemPlan, name: String, categories: [String] = [], docTypes: [String] = []) -> TeamRegistry {
        let names = plan.people.isEmpty ? ["Owning reviewer"] : plan.people
        var used = Set<String>()
        let ids = names.map { n -> String in
            var id = "rev-" + SystemProjectChecks.slug(n), k = 2
            while used.contains(id) { id = "rev-" + SystemProjectChecks.slug(n) + "-\(k)"; k += 1 }
            used.insert(id); return id
        }
        let systemReasons = ["unknown_type", "intake_hold", "intake_reject", "dead_letter", "stall_alert", "out_of_scope"]
        let caseReasons = ["below_floor", "rung_failed", "totals_mismatch", "po_missing", "po_mismatch", "duplicate", "vendor_bank_change",
                           "superseded_by_amendment", "liability_cap", "opinion_not_unqualified"]
        let says = "Signs off every case before anything is written (New system, answer 3\(plan.signOffWhen.map { ": \($0)" } ?? ""))."
        let queue = names.map { SystemProjectChecks.slug($0) }
        guard ids.count > 1 else {
            let p = TeamPerson(id: ids[0], name: names[0], role: "owning-reviewer", queue: queue[0], escalatesTo: nil,
                               covers: ["categories": ["*"], "doc_types": ["*"], "reasons": systemReasons + caseReasons])
            let card = RoleCard(id: "owning-reviewer", name: "Owning reviewer", aliases: ["the owning reviewer", "owning reviewer", "Root reviewer"],
                                says: says, people: [ids[0]], registerRole: "root_router")
            return TeamRegistry(team: SystemProjectChecks.slug(name), roles: [card], people: [p])
        }
        let root = names.indices.max { (seniority(names[$0]), $0) < (seniority(names[$1]), $1) }!
        let chain = names.indices.filter { $0 != root }
        let owner = chain[0]
        var people: [TeamPerson] = []
        for i in names.indices {
            if i == root {
                people.append(TeamPerson(id: ids[i], name: names[i], role: "root-reviewer", queue: queue[i], escalatesTo: nil,
                                         covers: ["categories": ["*"], "doc_types": ["*"], "reasons": systemReasons]))
                continue
            }
            let k = chain.firstIndex(of: i)!
            let up = k + 1 < chain.count ? ids[chain[k + 1]] : ids[root]
            people.append(TeamPerson(id: ids[i], name: names[i], role: i == owner ? "owning-reviewer" : "escalation", queue: queue[i], escalatesTo: up,
                                     covers: i == owner ? ["categories": categories, "doc_types": docTypes, "reasons": caseReasons]
                                                        : ["categories": [], "doc_types": [], "reasons": []]))
        }
        var roles = [RoleCard(id: "owning-reviewer", name: "Owning reviewer", aliases: ["the owning reviewer", "owning reviewer"], says: says,
                              people: [ids[owner]], registerRole: docTypes.isEmpty ? "obligation_owner" : "field_owner")]
        if chain.count > 1 {
            roles.append(RoleCard(id: "escalation", name: "Escalation reviewer", says: "Takes what the owning reviewer escalates, on the way up to the root reviewer.",
                                  people: chain.dropFirst().map { ids[$0] }, registerRole: "escalation"))
        }
        roles.append(RoleCard(id: "root-reviewer", name: "Root reviewer", aliases: ["Root reviewer", "the root reviewer"],
                              says: "The top of the chain (New system, answer 3): takes every escalation and what no one else covers.",
                              people: [ids[root]], registerRole: "root_router"))
        return TeamRegistry(team: SystemProjectChecks.slug(name), roles: roles, people: people)
    }

    /// How senior a title reads (higher = more senior; 0 = it does not say). LAB-2814 picks the root by it.
    static func seniority(_ title: String) -> Int {
        let t = NewSystemPlan.norm(title)
        let tiers: [(Int, [String])] = [
            (5, ["chief", "ceo", "cfo", "coo", "cro", "cto", "cio", "ciso", "president", "founder", "managing partner", "board"]),
            (4, ["general counsel", "vp", "vice president", "svp", "evp", "partner", "head"]),
            (3, ["director", "controller", "comptroller", "treasurer"]),
            (2, ["manager", "principal"]),
            (1, ["lead", "supervisor", "senior"]),
        ]
        return tiers.first { $0.1.contains { NewSystemPlan.has(t, $0) } }?.0 ?? 0
    }

    static func teamJSON(_ t: TeamRegistry, plan: NewSystemPlan) -> [String: Any] {
        [
            "team": t.team, "format": TeamRegistry.formatVersion,
            "note": plan.people.isEmpty ? "Nobody was named in New system's answer 3: rename the owning reviewer to the person who signs off."
                                        : "From New system, answer 3: the people who sign off. The engine reads data/register/reviewers.json, rebuilt from this file.",
            "roles": t.roles.map { r -> [String: Any] in
                var o: [String: Any] = ["id": r.id, "name": r.name, "aliases": r.aliases, "people": r.people]
                if let s = r.says { o["says"] = s }
                if let g = r.registerRole { o["register_role"] = g }
                return o
            },
            "people": t.people.map { p -> [String: Any] in
                ["id": p.id, "name": p.name, "role": p.role ?? "", "queue": p.queue ?? "", "escalates_to": p.escalatesTo ?? NSNull(), "covers": p.covers]
            },
        ]
    }

    static func castYAML(_ t: TeamRegistry) -> String {
        var s = """
        # Written by New system (V2 F8) from team.yaml: how each person answers by default when a trial has no `people:`
        # of its own. Every id is a person on the team; nobody is invented.
        people:

        """
        for p in t.people { s += "  - {who: \(p.id), default: approve}\n" }
        return s
    }

    /// The reference's scenario titles by sample (`r01` → "A rule change, end to end: …").
    static func referenceTitles(_ reference: String) -> [String: String] {
        guard let p = try? SystemProject.load(reference) else { return [:] }
        var out: [String: String] = [:]
        for s in ScenarioCodec.load(p).scenarios where s.extends == nil {
            if case .sample(let id, _)? = s.request, out[id] == nil, let t = s.title { out[id] = t }
        }
        return out
    }

    /// The first trial set (answer 6): one draft per stand-in sample whose intents the new contract keeps, drafted by
    /// Rehearse from what the emulator did with the archetype's recordings (F4's "Make this a scenario"), marked ghost.
    /// `skipExisting` (LAB-2755, drafting again from Trials): a draft whose file is already there is left as it is.
    static func draftTrials(_ plan: NewSystemPlan, project p: String, recipes: [String], titles: [String: String], skipExisting: Bool = false) throws -> [String] {
        let project = try SystemProject.load(p)
        let kept = Set(SystemProjectChecks.read(p, "intake/intents.json")?["intents"]?.array.compactMap { $0["id"]?.string } ?? [])
        var samples: [(id: String, intents: [String])] = []
        for f in (try? FileManager.default.contentsOfDirectory(atPath: (p as NSString).appendingPathComponent("data/requests")))?.sorted() ?? [] where f.hasSuffix(".json") {
            let id = (f as NSString).deletingPathExtension
            let ex = SystemProjectChecks.read(p, "data/requests/" + f)?["expected"]
            let intents = ex?["intents_present"]?.array.compactMap(\.string) ?? []
            guard !intents.isEmpty, intents.allSatisfy(kept.contains) else { continue }
            samples.append((id, intents))
        }
        var sessions: [String: RehearseSession] = [:]
        var written: [String] = [], taken = Set<String>()
        for s in samples {
            let recipe = plan.archetypes.first { a in s.intents.contains(where: a.intents.contains) }?.recipeId ?? recipes[0]
            if sessions[recipe] == nil { sessions[recipe] = try RehearseSession.open(projectRoot: project.root, recipe: recipe) }
            guard let session = sessions[recipe] else { continue }
            let id = "draft-\(s.id)"
            if skipExisting, FileManager.default.fileExists(atPath: (p as NSString).appendingPathComponent("\(TrialsLayout.scenariosFolder)/\(id).yaml")) { taken.insert(id); continue }
            let probe = Scenario(id: id, title: nil, request: .sample(s.id, overrides: [:]), safeOn: [.emulator])
            let r = Rehearse.rehearse(probe, session: session)
            guard r.refused.isEmpty else { throw StudioError(status: 0, message: "Rehearse refused \(recipe): " + r.refused.joined(separator: "; ")) }
            var d = Rehearse.draft(from: r, scenario: probe, existing: taken).scenario
            d.id = id
            d.title = "Stand-in \(s.id): " + (titles[s.id] ?? "a sample of the archetype")
            d.tags = ["draft", "new-system"]
            d.traces = Traces(useCase: nil, intents: s.intents, source: ScenarioSource(kind: "new-system", ref: "answer 6 · data/requests/\(s.id).json"))
            taken.insert(id)
            let header = """
            # Drafted by New system (V2 F8) from answer 6, \(NewSystemPlan.quote(plan.answers.knows)), on \(recipe), stand-in sample \(s.id).
            # A draft (ghost) trial: `roof trials run` skips it until you delete the `ghost: true` line. Its expectations are
            # what the archetype's stand-in recordings did on the emulator; swap in one of your own known-right cases and
            # loosen them before you accept it.

            """
            let rel = "\(TrialsLayout.scenariosFolder)/\(id).yaml"
            let path = (p as NSString).appendingPathComponent(rel)
            try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try Data((header + ScenarioCodec.yaml(d)).utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
            written.append(rel)
        }
        return written
    }
}

/// Small file helper for Create project: JSON-syntax `.yaml` / `.json` read and written in place (sorted keys, two-space
/// pretty print, as the E8 draft writes them).
struct ProjectWriter {
    let root: String
    func path(_ rel: String) -> String { (root as NSString).appendingPathComponent(rel) }
    func exists(_ rel: String) -> Bool { FileManager.default.fileExists(atPath: path(rel)) }
    func list(_ rel: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: path(rel))) ?? []).filter { !$0.hasPrefix(".") }.sorted() }
    func json(_ rel: String) -> JSONValue? { SystemProjectChecks.read(root, rel) }
    func obj(_ rel: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path(rel))))) as? [String: Any] ?? [:]
    }
    mutating func write(_ rel: String, _ obj: Any) throws {
        let d = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try writeData(rel, d + Data("\n".utf8))
    }
    mutating func writeData(_ rel: String, _ d: Data) throws {
        try FileManager.default.createDirectory(atPath: (path(rel) as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try d.write(to: URL(fileURLWithPath: path(rel)), options: .atomic)
    }
    mutating func writeText(_ rel: String, _ s: String) throws { try writeData(rel, Data(s.utf8)) }
    mutating func remove(_ rel: String) throws { try FileManager.default.removeItem(atPath: path(rel)) }
    mutating func clear(_ rel: String) throws { for f in list(rel) { try remove(rel + "/" + f) } }
}
