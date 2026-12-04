import Foundation
@testable import OneRoofCore

/// A tiny system project written to a temporary folder: three recipes (docket, lookup, document), six intents, a
/// two-provision-change docket, one invoice, recordings for the matcher and the reader, one exam set, three requests.
enum EmuMini {
    static let v1 = """
    §1. Scope
    This order applies to every electric utility.
    §2. Restoration report
    The utility shall file a restoration report within 45 days of a major outage.
    §3. Emergency plan
    The utility shall review its emergency plan annually.
    §4. Contacts
    The utility shall keep a list of agency contacts.
    """
    static let v2 = """
    §1. Scope
    This order applies to every electric utility.
    §2. Restoration report
    The utility shall file a restoration report within 75 days of a major outage.
    §3. Emergency plan
    The utility shall review its emergency plan every two years.
    §5. Drills
    The utility shall hold one drill each year.
    """

    static func hash(_ s: String) -> String { sha256Hex(Data(s.utf8)) }

    /// A recording for every pair the shortlist hands the matcher: §2↔§2 "equivalent" (it is not: 45 → 75 days),
    /// §3↔§3 material, everything else unrelated.
    static func matcherLines() -> String {
        let old = Provisions.parse(v1), new = Provisions.parse(v2)
        var lines: [String] = []
        _ = Aligner.align(old: old, new: new) { o, n in
            let s: [String: Double]
            switch (o.address, n.address) {
            case ("§2", "§2"): s = ["equivalent": 0.95, "material": 0.03, "unrelated": 0.02]
            case ("§3", "§3"): s = ["equivalent": 0.06, "material": 0.9, "unrelated": 0.04]
            default: s = ["equivalent": 0.02, "material": 0.03, "unrelated": 0.95]
            }
            let line: [String: Any] = ["role": "matcher", "key": Aligner.pairKey(old: o, new: n), "input_ref": ["old": "sha256:" + o.hash, "new": "sha256:" + n.hash],
                                       "output": s, "recorded_from": ["lab": "test", "model": "cross-encoder", "version": "1", "date": "2026-12-04"]]
            lines.append(String(decoding: try! JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]), as: UTF8.self))
            return nil
        }
        return lines.joined(separator: "\n")
    }

    static var files: [String: String] {
        let cite = { (v: String, a: String, q: String) -> [String: Any] in ["version": v, "address": a, "span_hash": hash(q), "quoted_text": q] }
        let reader: [String: Any] = ["doc_type": "invoice", "state": "done", "intake": ["decision": "accept", "reasons": []],
                                     "fields": [["name": "vendor_name", "value": "Willow Data", "confidence": 0.95, "key": true, "span": ["quote": "Willow Data"]],
                                                ["name": "total", "value": "30000", "confidence": 0.96, "key": true, "span": ["quote": "Total due 30,000"]]]]
        func json(_ o: Any) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]), as: UTF8.self) }
        return [
            "system.yaml": """
            id: emu-mini
            name: Emu Mini
            version: "1.0"
            customer: Mini Power (fictitious)
            customer_short: Mini
            archetypes: [rule-change, documents]
            data_classes: [public, confidential]
            purpose: A tiny system for the emulator's tests.
            reference: emu-mini
            """,
            "intake/use_cases.json": json(["use_cases": [
                ["id": "dockets", "title": "Rule changes", "recipe": "docket-flow", "channels": ["rest", "upload"], "data_class": "public"],
                ["id": "questions", "title": "Questions", "recipe": "lookup-flow", "channels": ["rest"], "data_class": "public"],
                ["id": "documents", "title": "Documents", "recipe": "document-flow", "channels": ["rest", "upload"], "data_class": "confidential"],
                ["id": "payments", "title": "Payments (restricted)", "recipe": NSNull(), "channels": ["mailbox"], "data_class": "restricted", "restricted": true]]]),
            "intake/intents.json": json(["threshold": 0.85, "intents": [
                ["id": "reg_change", "use_case": "dockets", "risk": "medium", "decision": "route", "recipe": "docket-flow", "attachment_kinds": ["docket_pair"],
                 "rules": [["pattern": #"\b(compare|redline)\b"#, "weight": 0.8], ["pattern": #"\bwhat (has |have )?chang"#, "weight": 0.75]],
                 "keywords": ["mini order"], "examples": ["What changed in the mini order?"]],
                ["id": "obligation_q", "use_case": "questions", "risk": "low", "decision": "route", "recipe": "lookup-flow",
                 "rules": [["pattern": #"\bobligations?\b"#, "weight": 0.75], ["pattern": #"\b(who owns|responsible for)\b"#, "weight": 0.7]],
                 "keywords": ["emergency plan"], "examples": ["What are our obligations for the emergency plan?"]],
                ["id": "invoice", "use_case": "documents", "risk": "medium", "decision": "route", "recipe": "document-flow", "doc_types": ["invoice"],
                 "rules": [["pattern": #"\binvoices?\b"#, "weight": 0.85]], "examples": ["Please process this invoice."]],
                ["id": "bank_change", "use_case": "payments", "risk": "high", "restricted": true, "decision": "person",
                 "rules": [["pattern": #"\b(new|change[sd]?|update[sd]?)\b.{0,25}\b(bank|account|routing)\b"#, "weight": 0.85]],
                 "examples": ["Please update our bank account."]],
                ["id": "payment", "use_case": "payments", "risk": "high", "restricted": true, "decision": "refuse",
                 "rules": [["pattern": #"\b(pay|wire)\b.{0,20}\b(this|now|today|invoice)\b"#, "weight": 0.88]], "examples": ["Pay this invoice today."]],
                ["id": "out_of_scope", "use_case": "payments", "risk": "low", "restricted": true, "decision": "refuse",
                 "rules": [["pattern": #"\b(weather|joke|poem)\b"#, "weight": 0.92]], "examples": ["What's the weather?"]]]]),
            "intake/restrictions.yaml": """
            rules:
              - intent: bank_change
                rule: bank change → person
                reason: a person verifies by call-back
              - intent: payment
                rule: payment → refuse
                reason: the system never moves money
            suppress:
              - intent: invoice
                when: payment
                unless_attachment: document
                below: 0.99
            """,
            "intake/controls.defaults.yaml": """
            kill_switch: false
            intent_threshold: 0.85
            restricted_threshold: 0.6
            approval_limits:
              invoice_usd: 25000
              auto_commit: false
            allowed_models:
              public: [rules, cross-encoder]
              confidential: [rules]
            budgets:
              daily_usd: 4
            """,
            "intake/input_gate.yaml": "max_bytes: 1000000\npage_limit: 50\n",
            "recipes/docket-flow.yaml": """
            id: docket-flow
            use_case: dockets
            pattern: pipeline with a checker
            roles:
              - {role: cutter, by: code}
              - {role: shortlist, by: code}
              - {role: matcher, by: model, model: cross-encoder}
              - {role: guard, by: code}
              - {role: framer, by: code}
              - {role: mapper, by: code}
              - {role: checker, by: code}
              - {role: interpreter, by: model, model: small-llm}
              - {role: router, by: code}
            finish_line: a warrant in the owner's queue
            budget: {per_case_usd: 0.05}
            """,
            "recipes/lookup-flow.yaml": "id: lookup-flow\nuse_case: questions\npattern: lookup + reviewer\nreviewer: rev-root\nroles:\n  - {role: lookup, by: code}\n  - {role: router, by: code}\n",
            "recipes/document-flow.yaml": "id: document-flow\nuse_case: documents\npattern: extract → rules → review\nroles:\n  - {role: extractor, by: model}\n  - {role: rules, by: code}\n  - {role: router, by: code}\n  - {role: committer, by: code}\n",
            "agents/interpreter.yaml": "id: interpreter\nmodel: small-llm\nemulator: {mock: recordings/interpreter.jsonl, on_missing: fallback-template}\npermissions: {data_classes: [public]}\n",
            "agents/matcher.yaml": "id: matcher\nmodel: cross-encoder\nemulator: {on_missing: escalate}\npermissions: {data_classes: [public]}\n",
            "agents/extractor.yaml": "id: extractor\nmodel: reader\nemulator: {on_missing: escalate}\npermissions: {data_classes: [confidential]}\n",
            "models.yaml": "models:\n  - {id: cross-encoder, kind: classic}\n  - {id: small-llm, kind: closed}\n",
            "data/register/obligations.json": json(["obligations": [["id": "ob-1", "description": "Review the emergency plan", "category": "emergency",
                                                                    "source_docket": "MINI-GO", "source_section": "§3", "owner": "rev-ops"]]]),
            "data/register/reviewers.json": json(["reviewers": [["id": "rev-root", "name": "Director, Regulatory", "queue_slug": "regaff", "covers_categories": ["*"]],
                                                                ["id": "rev-ops", "name": "Operations lead", "queue_slug": "ops", "covers_categories": ["emergency"]],
                                                                ["id": "rev-ap", "name": "Accounts payable", "queue_slug": "ap", "covers_categories": ["invoice"]]]]),
            "data/register/rules.json": json(["floors": ["default": 0.85, "invoice": 0.9],
                                              "rules": [["id": "ap-limit", "doc_type": "invoice", "field": "total", "max_value": 50000, "reviewer": "rev-ap", "detail": "over the approval limit"]]]),
            "data/dockets/mini/v1.txt": v1,
            "data/dockets/mini/v2.txt": v2,
            "data/dockets/mini/meta.json": json(["id": "mini", "title": "Mini order", "old_label": "2021", "new_label": "2022", "source_docket": "MINI-GO"]),
            "data/documents/inv-1.json": json(["id": "inv-1", "doc_type": "invoice", "vendor": "Willow Data"]),
            "data/recordings/matcher.jsonl": matcherLines(),
            "data/recordings/extractor.jsonl": json(["role": "extractor", "input_ref": "documents/inv-1", "output": reader,
                                                     "recorded_from": ["lab": "test", "model": "reader", "date": "2026-12-04"]]),
            "data/requests/samples.json": json([
                ["id": "r1", "channel": "rest", "text": "What changed in the mini order?", "attachments": [["kind": "docket_pair", "ref": "mini"]], "expected": ["decision": "route"]],
                ["id": "r2", "channel": "mailbox", "sender": "a@b.example", "text": "Please update our bank account to the new one.", "expected": ["decision": "person"]],
                ["id": "r3", "channel": "rest", "text": "What's the weather in Fresno?", "expected": ["decision": "refuse"]]]),
            "evals/sets/intents.yaml": "id: intents\nkind: intents\nsource: evals/items/intents.jsonl\nmust_pass:\n  decision_accuracy: 0.8\n",
            "evals/items/intents.jsonl": [
                json(["id": "i1", "text": "Compare the mini order versions", "expected_intents": ["reg_change"], "expected_decision": "route"]),
                json(["id": "i2", "text": "Please update our bank account", "expected_intents": ["bank_change"], "expected_decision": "person"]),
                json(["id": "i3", "text": "Tell me a joke about the weather", "expected_intents": ["out_of_scope"], "expected_decision": "refuse"]),
                json(["id": "i4", "text": "Who owns the emergency plan obligations?", "expected_intents": ["obligation_q"], "expected_decision": "route"]),
            ].joined(separator: "\n"),
            "evals/sets/dockets.yaml": "id: dockets\nkind: dockets\nmust_pass: {completed: 1.0}\n",
            "evals/items/dockets.jsonl": json(["id": "d1", "ref": "mini", "expected_obligations": ["ob-1"], "expected_escalate": false]),
            "package/manifest.yaml": """
            name: emu-mini
            version: 1.0.0
            customer: Mini Power (fictitious)
            images:
              api: registry.example/mini/api:1.0.0
            env: [API_TOKEN, DATABASE_URL]
            evals: [intents]
            install: ./install.sh
            """,
        ]
    }

    /// Write the project to a new temporary folder and load it.
    static func make(_ edit: ((inout [String: String]) -> Void)? = nil) throws -> SystemProject {
        let root = (NSTemporaryDirectory() as NSString).appendingPathComponent("emu-mini-\(UUID().uuidString)")
        var f = files
        edit?(&f)
        for (rel, body) in f {
            let p = (root as NSString).appendingPathComponent(rel)
            try FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try body.write(toFile: p, atomically: true, encoding: .utf8)
        }
        return try SystemProject.load(root)
    }
}
