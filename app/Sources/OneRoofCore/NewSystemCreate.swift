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

        // 2. Recipes from F3's types, one per answer pattern.
        try w.clear("recipes")
        var recipeIds: [String] = []
        for a in plan.archetypes {
            guard let type = RecipeTypes.named(a.recipeType) else { continue }
            let data = try RecipeTypes.file(type, id: a.recipeId, name: a.title)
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
                                    "keywords": Array(Set([words, l.says.lowercased()])).sorted(),
                                    "examples": [l.says, "Please go ahead: \(l.says.lowercased())."]]
            if full { i["restriction"] = "never-" + l.slug; i["recipe"] = NSNull() }
            return i
        }
        let primaryRecipe = plan.primary.recipeId
        func trimUseCases(_ list: [[String: Any]], intents keep: Set<String>) -> [[String: Any]] {
            var out = list.compactMap { u -> [String: Any]? in
                var v = u
                let ids = (u["intents"] as? [String]) ?? []
                let id = u["id"] as? String ?? ""
                let mine = ids.filter(keep.contains)
                if !ids.isEmpty && mine.isEmpty && id != "out_of_scope" { return nil }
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
        for l in restrictionLocks { r[lockIntentId(l)] = [["\\b" + NSRegularExpression.escapedPattern(for: keyPhrase(l.says)) + "\\b", 0.9]] }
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
        for id in keptUC { classes[id] = refCtl?["data_classes"]?[id]?.string ?? (id == lockUseCase ? "restricted" : "confidential") }
        ctl["data_classes"] = classes
        var switches: [String: Bool] = [:]
        for id in keptUC { switches[id] = refCtl?["use_cases"]?[id]?.bool ?? true }
        ctl["use_cases"] = switches
        var allowed = (ctl["allowed_models"] as? [String: [String]]) ?? [:]
        if plan.locks.contains(where: { $0.kind == .dataClass }) { allowed["restricted"] = ["rules"] }
        ctl["allowed_models"] = allowed
        try w.write("intake/controls.defaults.yaml", ctl)
        let customerControls = "intake/controls.yaml"
        if w.exists(customerControls) {
            var cc = w.obj(customerControls)
            if let on = cc["use_cases"] as? [String: Any] { cc["use_cases"] = on.filter { keptUC.contains($0.key) } }
            if let dc = cc["data_classes"] as? [String: Any] { cc["data_classes"] = dc.filter { keptUC.contains($0.key) } }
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

        // 5. models.yaml: only the models named, each with its versions (the package pins the first).
        var models = w.obj("models.yaml")
        let keptModels = ((models["models"] as? [[String: Any]]) ?? []).filter { modelIds.contains(($0["id"] as? String) ?? "") }
        models["models"] = keptModels
        try w.write("models.yaml", models)
        var pins: [String: String] = [:]
        for m in keptModels { if let id = m["id"] as? String, let v = (m["versions"] as? [String])?.first { pins[id] = v } }

        // 6. The team from answer 3, and the reviewers register the engine reads rebuilt from it.
        let team = teamRegistry(plan, name: answers.name)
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
            sys["writes"] = [["what": answers.written, "label": label, "where": plan.writeWhere ?? "", "through": "outbox", "after": "sign-off", "idempotency_key": "case id"]]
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
        return NewSystemCreated(path: p, recipes: recipeIds, agents: keptAgents, drafts: drafts, team: team.people.map(\.id), models: keptModels.compactMap { $0["id"] as? String })
    }

    // MARK: Pieces

    /// The words a use case gets from answers 1 and 2.
    static func useCaseWords(_ a: SixAnswers) -> String {
        var parts: [String] = []
        if a.answered(1) { parts.append("What comes in: \(a.comesIn.trimmingCharacters(in: .whitespacesAndNewlines)).") }
        if a.answered(2) { parts.append("What has to be decided: \(a.decide.trimmingCharacters(in: .whitespacesAndNewlines)).") }
        if a.answered(3) { parts.append("Signed off by: \(a.signsOff.trimmingCharacters(in: .whitespacesAndNewlines)).") }
        return parts.isEmpty ? "Drafted by New system." : parts.joined(separator: " ")
    }

    /// The two or three words a lock is recognised by ("Legal advice sent without a lawyer" → "legal advice").
    static func keyPhrase(_ s: String) -> String {
        let stop: Set<String> = ["a", "an", "the", "to", "of", "on", "in", "for", "with", "without", "any", "anything", "sent", "send", "be",
                                 "is", "are", "never", "no", "not", "our", "we", "us", "by", "from", "and", "or"]
        let words = s.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
        var out: [String] = []
        for w in words {
            if stop.contains(w) { if !out.isEmpty { break } else { continue } }
            out.append(w)
            if out.count == 3 { break }
        }
        return out.isEmpty ? s.lowercased() : out.joined(separator: " ")
    }

    /// team.yaml from answer 3: the first person named owns every case (the root of the register); the others are
    /// escalation. Nobody named → one "Owning reviewer" to rename.
    static func teamRegistry(_ plan: NewSystemPlan, name: String) -> TeamRegistry {
        let names = plan.people.isEmpty ? ["Owning reviewer"] : plan.people
        var used = Set<String>()
        let ids = names.map { n -> String in
            var id = "rev-" + SystemProjectChecks.slug(n), k = 2
            while used.contains(id) { id = "rev-" + SystemProjectChecks.slug(n) + "-\(k)"; k += 1 }
            used.insert(id); return id
        }
        let allReasons = ["unknown_type", "intake_hold", "intake_reject", "dead_letter", "stall_alert", "out_of_scope", "below_floor", "rung_failed",
                          "totals_mismatch", "po_missing", "po_mismatch", "duplicate", "vendor_bank_change", "superseded_by_amendment", "liability_cap",
                          "opinion_not_unqualified"]
        var people: [TeamPerson] = []
        for (i, n) in names.enumerated() {
            let root = i == 0
            people.append(TeamPerson(id: ids[i], name: n, role: root ? "owning-reviewer" : "escalation", queue: SystemProjectChecks.slug(n),
                                     escalatesTo: root ? (ids.count > 1 ? ids[1] : nil) : nil,
                                     covers: root ? ["categories": ["*"], "doc_types": ["*"], "reasons": allReasons] : ["categories": [], "doc_types": [], "reasons": []]))
        }
        var roles = [RoleCard(id: "owning-reviewer", name: "Owning reviewer", aliases: ["the owning reviewer", "owning reviewer", "Root reviewer"],
                              says: "Signs off every case before anything is written (New system, answer 3\(plan.signOffWhen.map { ": \($0)" } ?? "")).",
                              people: [ids[0]], registerRole: "root_router")]
        if ids.count > 1 {
            roles.append(RoleCard(id: "escalation", name: "Escalation reviewer", says: "Takes what the owning reviewer escalates.",
                                  people: Array(ids.dropFirst()), registerRole: "escalation"))
        }
        return TeamRegistry(team: SystemProjectChecks.slug(name), roles: roles, people: people)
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
