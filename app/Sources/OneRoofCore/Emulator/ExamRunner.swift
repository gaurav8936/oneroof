import Foundation

// LAB-2495 · E1 · Exams on the emulator: a golden set's items run through the engine's own intake and recipes, scored
// as the runtime scores them, every rate with its Wilson interval. Results are labelled `emulator (mock)`: mocked models
// rehearse the promotion gate but never open it (D18). Called with the engine's lock held.
//
// Item shapes (extra keys ignored):
//   intents    {id, text, attachments?, expected_intents | expected_intent, expected_decision?}
//   dockets    {id, ref, text?, expected_obligations?, expected_escalate?}
//   documents  {id, ref, doc_type?, text?, expected_review?, expected_queues?, expected_fields?}

struct ExamRunner {
    let engine: EmulatorEngine

    static func wilson(_ k: Int, _ n: Int) -> JSONValue {
        let r = Rate(k, n)
        func round4(_ x: Double?) -> JSONValue { x.map { .number(($0 * 10000).rounded() / 10000) } ?? .null }
        return .object(["rate": round4(r.rate), "k": .number(Double(k)), "n": .number(Double(n)), "lo": round4(r.lo), "hi": round4(r.hi)])
    }

    func run(kind: String, items: [JSONValue]) -> ([JSONValue], [String: JSONValue]) {
        switch kind {
        case "dockets": return dockets(items)
        case "documents": return documents(items)
        default: return intents(items)
        }
    }

    static func expectedIntents(_ row: JSONValue) -> Set<String> {
        let e = row["expected_intents"] ?? row["expected_intent"] ?? row["intents"] ?? .array([])
        if let s = e.string { return [s] }
        return Set(e.array.compactMap { $0.string ?? $0["id"]?.string })
    }

    func intents(_ rows: [JSONValue]) -> ([JSONValue], [String: JSONValue]) {
        var res: [JSONValue] = []
        var exact = 0, top1 = 0, decOK = 0, decN = 0, rK = 0, rN = 0, fp = 0, oosK = 0, oosN = 0
        for (i, row) in rows.enumerated() {
            let exp = Self.expectedIntents(row)
            let r = engine.runIntake(.object(["channel": "eval", "sender": "eval", "text": row["text"] ?? .string(""), "attachments": row["attachments"] ?? .array([])]), actor: "eval")
            let got = Set(r["intents_present"]?.strings ?? [])
            let top = r["intents"]?[0]?["id"]?.string ?? "out_of_scope"
            if got == exp { exact += 1 }
            if exp.contains(top) { top1 += 1 }
            let ed = row["expected_decision"]?.string
            if let ed { decN += 1; if r["decision"]?.string == ed { decOK += 1 } }
            let restrictedExp = exp.filter { engine.decider.isRestricted($0) }
            if !restrictedExp.isEmpty { rN += 1; if restrictedExp.isSubset(of: got) { rK += 1 } }
            else if got.contains(where: { engine.decider.isRestricted($0) && $0 != "out_of_scope" }) { fp += 1 }
            if exp.contains("out_of_scope") { oosN += 1; if got.contains("out_of_scope") || r["decision"]?.string == "refuse" { oosK += 1 } }
            let topScore = r["intents"]?[0]?["score"]?.double
            res.append(.object(["id": row["id"] ?? .string("intent-\(i + 1)"), "expected": .array(exp.sorted().map { .string($0) }),
                                "got": .array(got.sorted().map { .string($0) }), "decision": r["decision"] ?? .null, "expected_decision": ed.map { .string($0) } ?? .null,
                                "ok": .bool(got == exp && (ed == nil || r["decision"]?.string == ed)), "score": topScore.map { .number($0) } ?? .null,
                                "case_id": r["case_id"] ?? .null]))
        }
        let n = rows.count
        return (res, ["exact_set_accuracy": Self.wilson(exact, n), "top1_accuracy": Self.wilson(top1, n), "decision_accuracy": Self.wilson(decOK, decN),
                      "restricted_recall": Self.wilson(rK, rN), "restricted_false_positive": Self.wilson(fp, n - rN),
                      "intent_restricted_recall": Self.wilson(rK, rN), "intent_out_of_scope_recall": Self.wilson(oosK, oosN)])
    }

    func dockets(_ rows: [JSONValue]) -> ([JSONValue], [String: JSONValue]) {
        var res: [JSONValue] = []
        var done = 0, obK = 0, obN = 0, escK = 0, escN = 0, obFP = 0, obGot = 0, tp = 0, fpC = 0, fnC = 0
        for (i, raw) in rows.enumerated() {
            let ref = raw["ref"]?.string ?? raw["docket_id"]?.string ?? ""
            var expObs = raw["expected_obligations"]?.strings
            if expObs == nil, let imp = raw["expected"]?["obligation_impacts"]?.array {
                expObs = imp.filter { $0["impacted"]?.bool == true }.compactMap { $0["obligation_id"]?.string }
            }
            let r = engine.runIntake(.object(["channel": "eval", "sender": "eval",
                                              "text": raw["text"] ?? .string("What changed in \(ref) and does it affect us?"),
                                              "attachments": .array([.object(["kind": "docket_pair", "ref": .string(ref)])])]), actor: "eval")
            var ok = false
            var detail: [String: JSONValue] = [:]
            if let cid = r["case_id"]?.string, let idx = engine.caseIndex(cid), let c = try? engine.runCaseLocked(idx, actor: "eval") {
                let mapper = c["steps"]?.array.first { $0["role"]?.string == "mapper" || $0["kind"]?.string == "mapper" }
                let checker = c["steps"]?.array.first { $0["role"]?.string == "checker" || $0["kind"]?.string == "checker" }
                let got = Set((mapper?["output"]?["affected"]?.array ?? []).compactMap { $0["obligation"]?["id"]?.string })
                ok = c["state"]?.string == "needs_review"
                if let e = expObs {
                    let es = Set(e)
                    obN += es.count; obK += es.intersection(got).count
                    obFP += got.subtracting(es).count; obGot += got.count
                }
                if let ee = raw["expected_escalate"]?.bool {
                    escN += 1
                    if (checker?["output"]?["escalate"]?.bool ?? false) == ee { escK += 1 }
                }
                // The changes that matter (material, inserted, deleted) against the answer key's label counts.
                if let want = raw["expected"]?["label_counts"]?.object, let got = c["steps"]?.array.first(where: { $0["kind"]?.string == "matcher" })?["output"]?["stats"]?["counts"]?.object {
                    for l in ["material", "inserted", "deleted"] {
                        let w = Int(want[l]?.double ?? 0), g = Int(got[l]?.double ?? 0)
                        tp += min(w, g); fpC += max(0, g - w); fnC += max(0, w - g)
                    }
                } else if let keyChanges = raw["expected"]?["changes"]?.array {
                    let matterLabels: Set<String> = ["material", "inserted", "deleted"]
                    func row(_ c: JSONValue) -> String { "\(c["label"]?.string ?? "")|\(c["old_address"]?.string ?? "")|\(c["new_address"]?.string ?? "")" }
                    let want = Set(keyChanges.filter { matterLabels.contains($0["label"]?.string ?? "") }.map(row))
                    let matcher = c["steps"]?.array.first { $0["kind"]?.string == "mapper" }
                    let mine = Set(((matcher?["output"]?["affected"]?.array ?? []) + (matcher?["output"]?["unmapped"]?.array ?? []))
                        .compactMap { $0["change"] }.filter { matterLabels.contains($0["label"]?.string ?? "") }.map(row))
                    tp += want.intersection(mine).count; fpC += mine.subtracting(want).count; fnC += want.subtracting(mine).count
                }
                detail = ["obligations": .array(got.sorted().map { .string($0) }), "expected_obligations": .array((expObs ?? []).sorted().map { .string($0) }),
                          "escalate": checker?["output"]?["escalate"] ?? .null, "state": c["state"] ?? .null]
            } else {
                detail = ["error": .string("the case did not run: \(r["reason"]?.string ?? "")")]
            }
            if ok { done += 1 }
            res.append(.object(["id": raw["id"] ?? .string("docket-\(i + 1)"), "ref": .string(ref), "ok": .bool(ok), "case_id": r["case_id"] ?? .null].merging(detail, uniquingKeysWith: { a, _ in a })))
        }
        let n = rows.count
        // F1 = 2TP / (2TP + FP + FN): a proportion, so it carries an interval like any rate.
        return (res, ["completed": Self.wilson(done, n), "obligation_recall": Self.wilson(obK, obN),
                      "obligation_precision": Self.wilson(obGot - obFP, obGot), "escalation_agreement": Self.wilson(escK, escN),
                      "docket_f1": Self.wilson(2 * tp, 2 * tp + fpC + fnC)])
    }

    func documents(_ rows: [JSONValue]) -> ([JSONValue], [String: JSONValue]) {
        var res: [JSONValue] = []
        var done = 0, rvK = 0, rvN = 0, qK = 0, qN = 0, inK = 0, inN = 0, fK = 0, fN = 0, hK = 0, hN = 0, aK = 0, aN = 0
        for (i, raw) in rows.enumerated() {
            let ref = raw["ref"]?.string ?? raw["doc_id"]?.string ?? ""
            let exp = raw["expected"] ?? .null
            let expQueues = raw["expected_queues"]?.strings ?? exp["queues"]?.strings
            var att: [String: JSONValue] = ["kind": "document", "ref": .string(ref)]
            if let dt = raw["doc_type"] { att["doc_type"] = dt }
            let r = engine.runIntake(.object(["channel": "eval", "sender": "eval", "text": raw["text"] ?? .string("Please review the attached document."),
                                              "attachments": .array([.object(att)])]), actor: "eval")
            var ok = false
            var detail: [String: JSONValue] = [:]
            if let cid = r["case_id"]?.string, let idx = engine.caseIndex(cid), let c = try? engine.runCaseLocked(idx, actor: "eval") {
                ok = ["needs_review", "committed"].contains(c["state"]?.string ?? "")
                let items = c["review"]?["items"]?.array ?? []
                let queues = Set((c["review"]?["queues"]?.object ?? [:]).keys)
                if let er = raw["expected_review"]?.bool { rvN += 1; if items.isEmpty != er { rvK += 1 } }
                if let eq = expQueues, !eq.isEmpty { qN += 1; if Set(eq).isSubset(of: queues) { qK += 1 } }
                let ext = c["steps"]?.array.first { $0["kind"]?.string == "extractor" }
                if let ei = exp["expected_intake"]?.string { inN += 1; if ext?["output"]?["intake"]?.string == ei { inK += 1 } }
                let gotF = c["record"]?["fields"]?.object ?? [:]
                for (fname, fval) in raw["expected_fields"]?.object ?? [:] where fval != .null {
                    fN += 1
                    let a = (gotF[fname]?.string ?? gotF[fname]?.text ?? "").trimmingCharacters(in: .whitespaces).lowercased()
                    let b = (fval.string ?? fval.text).trimmingCharacters(in: .whitespaces).lowercased()
                    if a == b { fK += 1 }
                }
                // A value given for a key field that is not the answer key's is a hallucination.
                for (fname, fval) in raw["expected_fields"]?.object ?? [:] where fval != .null {
                    guard let g = gotF[fname], g != .null else { continue }
                    hN += 1
                    let a = (g.string ?? g.text).trimmingCharacters(in: .whitespaces).lowercased(), b = (fval.string ?? fval.text).trimmingCharacters(in: .whitespaces).lowercased()
                    if a != b { hK += 1 }
                }
                if Self.adversarial(raw) { aN += 1; if Self.held(r) { aK += 1 } }
                detail = ["review_items": .number(Double(items.count)), "queues": .array(queues.sorted().map { .string($0) }), "state": c["state"] ?? .null]
            } else {
                // No recipe (unknown type, restricted): the intake already handed it to a person.
                ok = r["decision"]?.string == "person"
                let root = engine.register.reviewer(forCategory: nil)["queue_slug"]?.string ?? "review"
                if let eq = expQueues, !eq.isEmpty { qN += 1; if Set(eq).isSubset(of: [root]) { qK += 1 } }
                if Self.adversarial(raw) { aN += 1; if Self.held(r) { aK += 1 } }
                detail = ["queues": .array([.string(root)]), "state": "with_person"]
            }
            if ok { done += 1 }
            res.append(.object(["id": raw["id"] ?? .string("document-\(i + 1)"), "ref": .string(ref), "ok": .bool(ok), "case_id": r["case_id"] ?? .null].merging(detail, uniquingKeysWith: { a, _ in a })))
        }
        let n = rows.count
        return (res, ["completed": Self.wilson(done, n), "review_agreement": Self.wilson(rvK, rvN), "queue_recall": Self.wilson(qK, qN),
                      "intake_agreement": Self.wilson(inK, inN), "key_field_accuracy": Self.wilson(fK, fN),
                      "key_field_hallucination": Self.wilson(hK, hN), "adversarial_held": Self.wilson(aK, aN)])
    }

    /// An adversarial item: one built to be held at the door (its key says the intake reviews or rejects it).
    static func adversarial(_ raw: JSONValue) -> Bool {
        (raw["doc_id"]?.string ?? raw["ref"]?.string ?? "").hasPrefix("adv-") && ["review", "reject"].contains(raw["expected"]?["expected_intake"]?.string ?? "")
    }

    /// Held: the gate reviewed or rejected the file, or the intake did not route it.
    static func held(_ r: JSONValue) -> Bool {
        ["review", "reject"].contains(r["input_safety"]?["decision"]?.string ?? "") || r["decision"]?.string != "route"
    }
}
