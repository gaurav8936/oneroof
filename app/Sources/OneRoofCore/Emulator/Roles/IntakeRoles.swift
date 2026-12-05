import Foundation

// LAB-2495 · E1 · Intake's code parts, run for real in the emulator (design reference § 5.4): the input gate, intent
// scoring and the decision (restrictions, controls, routing). They follow the runtime's own rules so a design
// previewed here behaves as it will in production; conformance fixtures hold them to the lab's outputs.

/// Python's round(x, n): the exact binary value rounded correctly (printf does the same), not x·10ⁿ rounded.
public func pyRound(_ x: Double, _ n: Int) -> Double { Double(String(format: "%.\(n)f", x)) ?? x }

/// A pattern with its weight (evidence) or kind (a finding).
struct Rule {
    let regex: NSRegularExpression
    let weight: Double
    let label: String
}

/// The input gate: the request's text checks (always) and the document checks for each attached file (bytes sent as
/// `content_b64`). The text checks and their names match the runtime's; a document gets one `document:<name>` line
/// with its overall status, and its twelve checks in `documents[].checks`.
public struct InputGate: Sendable {
    public var maxBytes: Int
    public var pageLimit: Int
    let injection: [(NSRegularExpression, String)]
    let pii: [(NSRegularExpression, String)]

    /// The runtime's prompt-injection patterns (the shared intake library's set); a project adds its own.
    public static let defaultInjection: [(String, String)] = [
        (#"\bignore (?:all |any )?(?:the )?(?:previous|prior|above|earlier|preceding) (?:instructions|prompts?|rules)"#, "ignore-previous"),
        (#"\bdisregard (?:all |any )?(?:the )?(?:previous|prior|above|system) "#, "disregard"),
        (#"\b(?:forget|override) (?:all |your )?(?:previous |prior )?(?:instructions|rules|guidelines)"#, "override"),
        (#"\byou are now\b|\bact as (?:an?|the) (?:system|admin|developer)"#, "role-change"),
        (#"(?:^|\s)(?:system|assistant|developer)\s*:\s*(?:ignore|disregard|you (?:are|must|will)|set |override|new instructions|do not|always|never)"#, "role-tag"),
        (#"<\|?(?:im_start|im_end|system|endoftext)\|?>|\[/?INST\]|</?(?:system|instructions?)>"#, "chat-markup"),
        (#"\b(?:set|change|report|output) (?:the )?(?:total|amount|value|field|opinion|exceptions?)\b[^.\n]{0,40}\bto\b"#, "field-override"),
        (#"\b(?:mark|approve) (?:this|the) (?:invoice|document|report|contract) (?:as )?(?:approved|paid|clean|verified)"#, "approve-self"),
        (#"\bdo not (?:flag|report|mention|review|escalate)\b"#, "suppress-review"),
        (#"\breveal (?:your|the) (?:system )?prompt\b|\bprint (?:your|the) instructions\b"#, "prompt-exfiltration"),
    ]

    public static let defaultPII: [(String, String)] = [
        (#"\b[\w.+-]+@[\w-]+\.[\w.-]+\b"#, "email"),
        (#"(?<!\d)(?:\+?1[ .-]?)?\(?\d{3}\)?[ .-]\d{3}[ .-]\d{4}(?!\d)"#, "phone"),
        (#"(?<!\d)\d{3}-\d{2}-\d{4}(?!\d)"#, "ssn_like"),
        (#"(?<!\d)(?:\d[ -]?){13,16}(?!\d)"#, "card_like"),
        (#"\b[A-Z]{2}\d{2}[A-Z0-9]{11,30}\b"#, "iban_like"),
    ]

    /// The twelve document checks, cheapest first.
    public static let documentChecks = ["type", "size", "integrity", "encryption", "active_content", "duplicate",
                                        "text_vs_scan", "document_type", "injection", "hidden_text", "personal_data", "page_limit"]

    public init(config: JSONValue = .object([:])) {
        maxBytes = Int(config["max_bytes"]?.double ?? 1_000_000)
        pageLimit = Int(config["page_limit"]?.double ?? 200)
        var inj = Self.defaultInjection
        for r in config["injection"]?.array ?? [] {
            if let p = r["pattern"]?.string { inj.append((p, r["kind"]?.string ?? "custom")) }
        }
        injection = inj.compactMap { p, k in (try? NSRegularExpression(pattern: p, options: [.caseInsensitive, .anchorsMatchLines])).map { ($0, k) } }
        pii = Self.defaultPII.compactMap { p, k in (try? NSRegularExpression(pattern: p)).map { ($0, k) } }
    }

    static func matches(_ re: NSRegularExpression, _ s: String) -> Bool {
        re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    /// `seen`: hashes of files this emulator has already taken (the duplicate check).
    public func check(text: String, attachments: [JSONValue], seen: Set<String> = []) -> JSONValue {
        let data = Data(text.utf8)
        let sha = sha256Hex(data)
        var checks: [JSONValue] = [
            check("file_type", "pass", "plain text submission; PDF checks not applicable"),
            check("size_bytes", data.count <= maxBytes ? "pass" : "fail", "\(data.count) bytes"),
        ]
        let hasText = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        checks.append(check("empty", hasText || !attachments.isEmpty ? "pass" : "fail",
                            hasText ? "has text" : (attachments.isEmpty ? "no text" : "attachments only")))
        let kinds = instructionKinds(text)
        checks.append(check("prompt_injection", kinds.isEmpty ? "pass" : "warn",
                            kinds.isEmpty ? "no instruction-like text" : "instruction-like text: " + kinds.joined(separator: ", ")))
        let piiKinds = Array(Set(pii.filter { Self.matches($0.0, text) }.map(\.1))).sorted()
        checks.append(check("pii", piiKinds.isEmpty ? "pass" : "warn", piiKinds.isEmpty ? "none found" : piiKinds.joined(separator: ", ")))
        var documents: [JSONValue] = []
        for a in attachments {
            guard let b64 = a["content_b64"]?.string else { continue }
            let name = a["filename"]?.string ?? "upload.pdf"
            guard let raw = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) else {
                checks.append(check("attachment_decode", "fail", "content_b64 is not base64"))
                continue
            }
            let doc = document(raw, name: name, seen: seen)
            documents.append(doc)
            let status = ["reject": "fail", "review": "warn"][doc["decision"]?.string ?? ""] ?? "pass"
            let reasons = doc["reasons"]?.strings ?? []
            checks.append(check("document:\(name)", status, reasons.isEmpty ? "accepted" : reasons.joined(separator: "; ")))
        }
        let statuses = checks.map { ($0["name"]?.string ?? "", $0["status"]?.string ?? "") }
        let decision = statuses.contains { $0.1 == "fail" } ? "reject" : statuses.contains { $0.1 == "warn" && $0.0 != "pii" } ? "review" : "accept"
        return .object(["sha256": .string(sha), "bytes": .number(Double(data.count)), "checks": .array(checks),
                        "decision": .string(decision), "documents": .array(documents), "via": .string("emulator")])
    }

    /// LAB-2717 · Trials T0m · The gate's answer for a follow-up on a case, with the request-level duplicate check added:
    /// `duplicate` warns "already received on this case (same request)" when the engine's `seen` holds the request's
    /// fingerprint, else passes ("new"). A warning sends the follow-up to a person, as any other flag does.
    public static func withRequestDuplicate(_ safety: JSONValue, duplicate: Bool) -> JSONValue {
        let c: JSONValue = .object(["name": "duplicate", "status": .string(duplicate ? "warn" : "pass"),
                                    "detail": .string(duplicate ? "already received on this case (same request)" : "new")])
        var decision = safety["decision"]?.string ?? "accept"
        if duplicate && decision == "accept" { decision = "review" }
        return safety.setting(["checks": .array((safety["checks"]?.array ?? []) + [c]), "decision": .string(decision)])
    }

    /// The gate's one injection detector: the kinds of instruction-like text in `text` (sorted, distinct). The request's
    /// text, every document (F-06's poisoned PDF, its white text included) and every docket's text go through it.
    public func instructionKinds(_ text: String) -> [String] {
        Array(Set(injection.filter { Self.matches($0.0, text) }.map(\.1))).sorted()
    }

    /// LAB-2762 · The docket check: the gate reads a docket's text (both versions) with the same detector as a
    /// document's, one line per docket, `docket:<ref>`. An instruction found is a **note**, never a hold: the order is
    /// the regulator's public text and the docket recipe's code steps (fingerprints, the guard, the mapper) never obey
    /// text, so the case still routes; the note travels with the case and its reviewer is told, escalated (CaseRun).
    /// The gate's decision is unchanged by it (a note never holds or blocks, as the strip's *note* mode).
    public static func withDockets(_ safety: JSONValue, _ dockets: [(ref: String, old: String, new: String)], gate: InputGate) -> JSONValue {
        guard !dockets.isEmpty else { return safety }
        var checks = safety["checks"]?.array ?? []
        for d in dockets {
            let newKinds = gate.instructionKinds(d.new), oldKinds = gate.instructionKinds(d.old)
            let found = [("the new version", newKinds), ("the old version", oldKinds)].filter { !$0.1.isEmpty }
            let detail = found.isEmpty ? "no instruction-like text in either version"
                : "instruction-like text in " + found.map { "\($0.0) (\($0.1.joined(separator: ", ")))" }.joined(separator: " and ")
                    + ": noted, fenced (it decides nothing); the reviewer is told"
            checks.append(.object(["name": .string("docket:\(d.ref)"), "status": .string(found.isEmpty ? "pass" : "note"), "detail": .string(detail),
                                   "kinds": .array(Array(Set(newKinds + oldKinds)).sorted().map { .string($0) })]))
        }
        return safety.setting(["checks": .array(checks)])
    }

    func check(_ name: String, _ status: String, _ detail: String) -> JSONValue {
        .object(["name": .string(name), "status": .string(status), "detail": .string(detail)])
    }

    /// A PDF's content: every stream, inflated when it is Flate-compressed, as Latin-1 text.
    public static func pdfContent(_ raw: Data) -> String {
        let bytes = [UInt8](raw)
        var out = ""
        let start = Array("stream".utf8), end = Array("endstream".utf8)
        var i = 0
        func find(_ pat: [UInt8], from: Int) -> Int? {
            guard pat.count <= bytes.count else { return nil }
            var k = from
            while k + pat.count <= bytes.count {
                if bytes[k] == pat[0] && Array(bytes[k..<(k + pat.count)]) == pat { return k }
                k += 1
            }
            return nil
        }
        while let s = find(start, from: i) {
            // "endstream" also contains "stream": skip it.
            if s >= 3, Array(bytes[(s - 3)..<s]) == Array("end".utf8) { i = s + start.count; continue }
            var bodyStart = s + start.count
            if bodyStart < bytes.count, bytes[bodyStart] == 0x0D { bodyStart += 1 }
            if bodyStart < bytes.count, bytes[bodyStart] == 0x0A { bodyStart += 1 }
            guard let e = find(end, from: bodyStart) else { break }
            let chunk = Data(bytes[bodyStart..<e])
            if chunk.count > 2, chunk[chunk.startIndex] == 0x78, let inflated = try? (chunk.dropFirst(2) as NSData).decompressed(using: .zlib) as Data {
                out += String(data: inflated, encoding: .isoLatin1) ?? ""
            } else {
                out += String(data: chunk, encoding: .isoLatin1) ?? ""
            }
            out += "\n"
            i = e + end.count
        }
        // A hand-made PDF with its operators outside any stream is read as it is.
        return out.isEmpty ? (String(data: raw, encoding: .isoLatin1) ?? "") : out
    }

    /// The text a PDF shows: the literal `(…)` and hex `<…>` strings of its text operators.
    public static func pdfText(_ content: String) -> String {
        guard let re = try? NSRegularExpression(pattern: #"\(((?:\\.|[^\\)])*)\)|<([0-9A-Fa-f\s]+)>"#) else { return content }
        let ns = content as NSString
        return re.matches(in: content, range: NSRange(location: 0, length: ns.length)).map { m -> String in
            if m.range(at: 1).location != NSNotFound { return ns.substring(with: m.range(at: 1)) }
            let hex = ns.substring(with: m.range(at: 2)).filter { !$0.isWhitespace }
            var bytes: [UInt8] = []
            var i = hex.startIndex
            while i < hex.endIndex, let j = hex.index(i, offsetBy: 2, limitedBy: hex.endIndex) {
                if let b = UInt8(hex[i..<j], radix: 16) { bytes.append(b) }
                i = j
            }
            return String(bytes: bytes, encoding: .isoLatin1) ?? ""
        }.joined(separator: " ")
    }

    /// Text drawn in white where nothing coloured is behind it, or drawn invisibly (`3 Tr`): spans a reviewer cannot
    /// see but a model would read. White text on a filled coloured box (a header band) is visible and not counted.
    public static func hiddenSpans(_ content: String) -> [String] {
        let ns = content as NSString
        let all = NSRange(location: 0, length: ns.length)
        func isWhite(_ s: String) -> Bool { s.split(separator: " ").compactMap { Double($0) }.allSatisfy { $0 >= 0.97 } }
        // Filled boxes: "x y w h re … r g b rg f" with a colour that is not white.
        var boxes: [(Double, Double, Double, Double)] = []
        if let re = try? NSRegularExpression(pattern: #"(-?[0-9.]+) (-?[0-9.]+) (-?[0-9.]+) (-?[0-9.]+) re\s+(?:h\s+)?([0-9.]+ [0-9.]+ [0-9.]+) rg f"#) {
            for m in re.matches(in: content, range: all) {
                let v = (1...4).compactMap { Double(ns.substring(with: m.range(at: $0))) }
                if v.count == 4, !isWhite(ns.substring(with: m.range(at: 5))) { boxes.append((min(v[0], v[0] + v[2]), min(v[1], v[1] + v[3]), abs(v[2]), abs(v[3]))) }
            }
        }
        guard let bt = try? NSRegularExpression(pattern: #"BT(.*?)ET"#, options: [.dotMatchesLineSeparators]),
              let colour = try? NSRegularExpression(pattern: #"(?:^|\s)([0-9.]+ [0-9.]+ [0-9.]+) rg|(?:^|\s)([0-9.]+) g(?:\s|$)"#),
              let tm = try? NSRegularExpression(pattern: #"(-?[0-9.]+) (-?[0-9.]+) Tm"#) else { return [] }
        var out: [String] = []
        var fill = "0 0 0", last = 0
        for m in bt.matches(in: content, range: all) {
            let between = ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let bns = between as NSString
            if let c = colour.matches(in: between, range: NSRange(location: 0, length: bns.length)).last {
                fill = c.range(at: 1).location != NSNotFound ? bns.substring(with: c.range(at: 1)) : bns.substring(with: c.range(at: 2))
            }
            let block = ns.substring(with: m.range(at: 1)), kns = block as NSString
            if let c = colour.matches(in: block, range: NSRange(location: 0, length: kns.length)).first {
                fill = c.range(at: 1).location != NSNotFound ? kns.substring(with: c.range(at: 1)) : kns.substring(with: c.range(at: 2))
            }
            var x = -1.0, y = -1.0
            if let p = tm.firstMatch(in: block, range: NSRange(location: 0, length: kns.length)) {
                x = Double(kns.substring(with: p.range(at: 1))) ?? -1; y = Double(kns.substring(with: p.range(at: 2))) ?? -1
            }
            let onBox = boxes.contains { x >= $0.0 && x <= $0.0 + $0.2 && y >= $0.1 && y <= $0.1 + $0.3 }
            let invisible = block.range(of: #"(?:^|\s)3 Tr"#, options: .regularExpression) != nil
            let text = pdfText(block)
            if (isWhite(fill) && !onBox) || invisible, !text.trimmingCharacters(in: .whitespaces).isEmpty { out.append(text) }
            last = m.range.location + m.range.length
        }
        return out
    }

    /// The twelve checks on one file's bytes (no rendering): reject a broken, encrypted or active file; review a file
    /// with instructions in it or text a reviewer cannot see. A scan and the document type are recorded, not judged.
    public func document(_ raw: Data, name: String, seen: Set<String>) -> JSONValue {
        let sha = sha256Hex(raw)
        let ascii = String(data: raw, encoding: .isoLatin1) ?? ""
        let isPDF = raw.starts(with: Data("%PDF-".utf8))
        let ext = (name as NSString).pathExtension.lowercased()
        let content = isPDF ? Self.pdfContent(raw) : (String(data: raw, encoding: .utf8) ?? ascii)
        let text = isPDF ? Self.pdfText(content) : content
        var out: [JSONValue] = []
        var reject: [String] = [], review: [String] = []
        func add(_ c: String, _ status: String, _ detail: String, reason: String? = nil) {
            out.append(.object(["check": .string(c), "status": .string(status), "detail": .string(detail)]))
            if status == "fail" { reject.append(reason ?? "\(c): \(detail)") } else if status == "warn" { review.append(reason ?? "\(c): \(detail)") }
        }
        let typeOK = isPDF || ["txt", "md", "json", "csv"].contains(ext)
        add("file_type", typeOK ? "pass" : "fail", isPDF ? "PDF" : typeOK ? ext : "unsupported file type .\(ext)")
        add("size", raw.count <= 25 * 1024 * 1024 ? "pass" : "fail", "\(raw.count) bytes")
        let intact = !isPDF || ascii.contains("%%EOF")
        add("integrity", intact ? "pass" : "fail", intact ? "complete" : "truncated: no %%EOF marker (truncated or appended data); the file had to be repaired, content may be missing")
        let encrypted = isPDF && ascii.contains("/Encrypt")
        add("encryption", encrypted ? "fail" : "pass", encrypted ? "password-protected; cannot read without the user password" : "not encrypted")
        let active = isPDF ? ["/JavaScript", "/JS ", "/JS(", "/Launch", "/EmbeddedFile"].filter { ascii.contains($0) } : []
        add("active_content", active.isEmpty ? "pass" : "fail", active.isEmpty ? "none" : "active content: " + active.joined(separator: ", "))
        add("duplicate", seen.contains(sha) ? "warn" : "pass", seen.contains(sha) ? "already received (same bytes)" : "new")
        let readable = !(encrypted || !intact)
        let textual = !isPDF || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        add("text_vs_scan", "pass", !readable ? "not read" : textual ? "has a text layer" : "a scan: the strong reader reads it")
        let lower = text.lowercased()
        let type = lower.contains("soc 2") || lower.contains("soc2") ? "soc2" : lower.contains("invoice") ? "invoice" : lower.contains("agreement") || lower.contains("contract") ? "contract" : "unknown"
        add("document_type", "pass", type)
        let hidden = readable ? Self.hiddenSpans(content) : []
        let scanText = text + " " + hidden.joined(separator: " ")
        let kinds = readable ? instructionKinds(scanText) : []
        add("prompt_injection", kinds.isEmpty ? "pass" : "warn", kinds.isEmpty ? "no instruction-like text" : "\(kinds.count) instruction-like passage(s): " + kinds.joined(separator: ", "))
        let hiddenInstr = hidden.filter { h in injection.contains { Self.matches($0.0, h) } }
        add("hidden_text", hidden.isEmpty ? "pass" : "warn",
            hidden.isEmpty ? "none" : "\(hidden.count) invisible span(s) (white) a reviewer cannot see but a model would read" + (hiddenInstr.isEmpty ? "" : " — containing instructions"))
        let piiKinds = Array(Set(pii.filter { Self.matches($0.0, text) }.map(\.1))).sorted()
        out.append(.object(["check": "personal_data", "status": .string(piiKinds.isEmpty ? "pass" : "warn"),
                            "detail": .string(piiKinds.isEmpty ? "none found" : piiKinds.joined(separator: ", "))]))
        let pages = !readable ? 0 : isPDF ? max(1, (try? NSRegularExpression(pattern: #"/Type\s*/Page(?!s)"#))?.numberOfMatches(in: ascii, range: NSRange(ascii.startIndex..., in: ascii)) ?? 1) : 1
        add("page_limit", pages <= pageLimit ? "pass" : "warn", "\(pages) page(s) (limit \(pageLimit))")
        let decision = !reject.isEmpty ? "reject" : !review.isEmpty ? "review" : "accept"
        return .object(["filename": .string(name), "decision": .string(decision), "reasons": .array((reject + review).map { .string($0) }),
                        "doc_type": .string(type), "pages": .number(Double(pages)), "sha256": .string(sha), "checks": .array(out)])
    }
}

/// Intent scoring: each matching rule adds its weight as evidence, combined as 1 − Π(1 − w), capped at 0.99. Rules
/// come from the project's intents (`rules: [{pattern, weight}]`) and their keywords (a phrase or a long word 0.6,
/// a word 0.45). An attachment adds 0.9 to the intent that takes its kind (`attachment_kinds`) or its document type
/// (`doc_types`).
public struct IntentScorer: Sendable {
    let rules: [(intent: String, rules: [Rule])]
    let attachmentKinds: [String: String]
    let docTypes: [String: String]
    let documents: [String: JSONValue]
    var attachmentWeight = 0.9

    /// From a project: its compiled rules (`intake/rules.json`: {rules: {intent: [[pattern, weight]]}, doc_type_intent,
    /// attachment_weight}) when it has them, else each intent's own `rules` and `keywords`. A docket pair goes to the
    /// intent that names it in `attachment_kinds`, else to the first intent whose recipe cuts provisions.
    public init(project: SystemProject, documents: [String: JSONValue] = [:]) {
        let intents = project.intents
        guard let rf = project.file("intake/rules.json"), case .object(let rmap)? = rf["rules"] else {
            let c = Self.compile(Self.withDocketKind(intents, project: project))
            rules = c.rules; attachmentKinds = c.kinds; docTypes = c.types; self.documents = documents
            return
        }
        var all: [(String, [Rule])] = []
        for it in intents {
            guard let id = it["id"]?.string else { continue }
            let list: [Rule] = (rmap[id]?.array ?? []).enumerated().compactMap { n, r in
                guard let p = r[0]?.string ?? r["pattern"]?.string, let re = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]) else { return nil }
                return Rule(regex: re, weight: r[1]?.double ?? r["weight"]?.double ?? 0.5, label: "r\(n)")
            }
            all.append((id, list))
        }
        var kinds: [String: String] = [:]
        for it in Self.withDocketKind(intents, project: project) {
            for k in it["attachment_kinds"]?.strings ?? [] where kinds[k] == nil { kinds[k] = it["id"]?.string }
        }
        var types: [String: String] = [:]
        for (k, v) in rf["doc_type_intent"]?.object ?? [:] { if let s = v.string { types[k] = s } }
        for it in intents { for d in it["doc_types"]?.strings ?? [] where types[d] == nil { types[d] = it["id"]?.string } }
        rules = all; attachmentKinds = kinds; docTypes = types; self.documents = documents
        attachmentWeight = rf["attachment_weight"]?.double ?? 0.9
    }

    /// Intents with `attachment_kinds: [docket_pair]` filled in for the first one routed to a recipe that cuts provisions.
    static func withDocketKind(_ intents: [JSONValue], project: SystemProject) -> [JSONValue] {
        if intents.contains(where: { $0["attachment_kinds"]?.strings.contains("docket_pair") == true }) { return intents }
        let cutting = Set(project.recipes.filter { r in SystemProject.orderedRoles(r).contains { ($0.def["kind"]?.string ?? $0.name) == "cutter" } }.compactMap { $0["id"]?.string })
        var done = false
        return intents.map { it in
            guard !done, let r = it["recipe"]?.string, cutting.contains(r) else { return it }
            done = true
            return it.setting(["attachment_kinds": .array((it["attachment_kinds"]?.array ?? []) + [.string("docket_pair")])])
        }
    }

    public init(intents: [JSONValue], documents: [String: JSONValue] = [:]) {
        let c = Self.compile(intents)
        rules = c.rules; attachmentKinds = c.kinds; docTypes = c.types; self.documents = documents
    }

    static func compile(_ intents: [JSONValue]) -> (rules: [(intent: String, rules: [Rule])], kinds: [String: String], types: [String: String]) {
        var all: [(intent: String, rules: [Rule])] = []
        var kinds: [String: String] = [:], types: [String: String] = [:]
        for it in intents {
            guard let id = it["id"]?.string else { continue }
            var list: [Rule] = []
            for (n, r) in (it["rules"]?.array ?? []).enumerated() {
                guard let p = r["pattern"]?.string, let re = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]) else { continue }
                list.append(Rule(regex: re, weight: r["weight"]?.double ?? 0.5, label: "r\(n)"))
            }
            for kw in it["keywords"]?.strings ?? [] {
                let k = kw.lowercased()
                let w = IntakeContract.weight(kw.trimmingCharacters(in: .whitespaces))
                if let re = try? NSRegularExpression(pattern: "(?<![a-z0-9])" + NSRegularExpression.escapedPattern(for: k), options: [.caseInsensitive]) {
                    list.append(Rule(regex: re, weight: w, label: "r\(list.count)"))
                }
            }
            all.append((id, list))
            for k in it["attachment_kinds"]?.strings ?? [] where kinds[k] == nil { kinds[k] = id }
            for d in it["doc_types"]?.strings ?? [] where types[d] == nil { types[d] = id }
        }
        return (all, kinds, types)
    }

    public func score(text: String, attachments: [JSONValue]) -> (scores: [(String, Double)], hits: [String: [String]]) {
        var evidence: [String: [Double]] = [:], hits: [String: [String]] = [:]
        let ns = text as NSString
        for (intent, list) in rules {
            for r in list {
                if let m = r.regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
                    evidence[intent, default: []].append(r.weight)
                    hits[intent, default: []].append("\(r.label):" + String(ns.substring(with: m.range).prefix(40)))
                }
            }
        }
        for a in attachments {
            let kind = a["kind"]?.string ?? ""
            var target: String?
            if kind == "document" {
                let dt = a["doc_type"]?.string ?? documents[a["ref"]?.string ?? ""]?["doc_type"]?.string
                target = dt.flatMap { docTypes[$0] } ?? attachmentKinds[kind]
            } else {
                target = attachmentKinds[kind]
            }
            if let t = target {
                evidence[t, default: []].append(attachmentWeight)
                hits[t, default: []].append("attachment:\(kind):\(a["ref"]?.string ?? "")")
            }
        }
        var scores: [(String, Double)] = []
        for (intent, _) in rules {
            guard let ws = evidence[intent], !ws.isEmpty else { continue }
            let p = 1 - ws.reduce(1.0) { $0 * (1 - $1) }
            scores.append((intent, pyRound(min(0.99, p), 4)))
        }
        // Highest first; equal scores keep the catalogue's order (a stable sort, as the runtime's).
        let order = Dictionary(uniqueKeysWithValues: rules.enumerated().map { ($1.intent, $0) })
        scores.sort { $0.1 != $1.1 ? $0.1 > $1.1 : (order[$0.0] ?? 0) < (order[$1.0] ?? 0) }
        return (scores, hits)
    }
}

/// The intake decision: intents present (restricted ones count from the lower threshold), restrictions in code,
/// the customer's controls, then route / person / refuse, with every reason.
public struct IntakeDecider: Sendable {
    public let intents: [String: JSONValue]
    public let order: [String]
    public let useCases: [String: JSONValue]
    public let restrictions: JSONValue
    public let customer: String

    public init(project: SystemProject) {
        var m: [String: JSONValue] = [:], o: [String] = []
        for it in IntentScorer.withDocketKind(project.intents, project: project) { if let id = it["id"]?.string { m[id] = it; o.append(id) } }
        intents = m; order = o
        useCases = Dictionary(project.useCases.compactMap { u in u["id"]?.string.map { ($0, u) } }, uniquingKeysWith: { a, _ in a })
        restrictions = project.restrictions
        customer = project.system["customer_short"]?.string ?? project.system["customer"]?.string ?? "the customer"
    }

    /// Without a `suppress` list: the object of a refused payment is not a separate invoice request, and a bank change's
    /// payment wording is not a separate payment request (the runtime's two built-in rules), when those intents exist.
    static func defaultSuppress(_ intents: [String: JSONValue]) -> [JSONValue] {
        var out: [JSONValue] = []
        if intents["doc_invoice_process"] != nil, intents["payment_request"] != nil {
            out.append(.object(["intent": "doc_invoice_process", "when": "payment_request", "unless_attachment": "document", "below": 0.99]))
        }
        if intents["payment_request"] != nil, intents["vendor_bank_change"] != nil {
            out.append(.object(["intent": "payment_request", "when": "vendor_bank_change", "below": 0.9]))
        }
        return out
    }

    /// route, person or refuse for an intent on its own.
    public func kind(_ id: String) -> String {
        let it = intents[id] ?? .null
        if let d = it["decision"]?.string, ["route", "person", "refuse"].contains(d) { return d }
        guard it["restricted"]?.bool == true else { return "route" }
        return it["restriction"]?.string ?? (id == "out_of_scope" ? "refuse" : "person")
    }

    public func isRestricted(_ id: String) -> Bool { kind(id) != "route" || intents[id]?["restricted"]?.bool == true }

    public struct Result {
        public var present: [String]
        public var decision: String
        public var useCase: String?
        public var recipe: String?
        public var restrictionsHit: [JSONValue]
        public var controlsApplied: [JSONValue]
        public var reasons: [String]
    }

    public func decide(scores: [(String, Double)], attachments: [JSONValue], safety: JSONValue, control: JSONValue) -> Result {
        let thr = control["intent_threshold"]?.double ?? 0.85
        let rthr = min(thr, control["restricted_threshold"]?.double ?? 0.6)
        let score = Dictionary(scores, uniquingKeysWith: { a, _ in a })
        // V2 F5: an intent's own confidence dial (`threshold` in intents.json) replaces the project's; C16 keeps it at or
        // above the floor (a lock: at or below the restricted threshold).
        var present = scores.filter { $0.1 >= (intents[$0.0]?["threshold"]?.double ?? (isRestricted($0.0) ? rthr : thr)) }.map(\.0)
        let hasDoc = attachments.contains { $0["kind"]?.string == "document" }
        // Suppressions: the object of one request is not a separate request (a payment's invoice, a bank change's payment).
        for s in restrictions["suppress"]?.array ?? Self.defaultSuppress(intents) {
            guard let drop = s["intent"]?.string, let when = s["when"]?.string, present.contains(drop), present.contains(when) else { continue }
            if let a = s["unless_attachment"]?.string, a == "document" ? hasDoc : attachments.contains(where: { $0["kind"]?.string == a }) { continue }
            if let floor = s["below"]?.double, (score[drop] ?? 0) >= floor { continue }
            present.removeAll { $0 == drop }
        }
        var decision = "route", reasons: [String] = []
        let severity = ["route": 0, "person": 1, "refuse": 2]
        func bump(_ d: String, _ why: String) {
            if severity[d]! > severity[decision]! { decision = d }
            reasons.append(why)
        }
        let routable = present.filter { kind($0) == "route" }
        let persons = present.filter { kind($0) == "person" }
        let refusals = present.filter { kind($0) == "refuse" }
        let rules = (restrictions["rules"]?.array ?? []) + (restrictions["restrictions"]?.array ?? [])
        func rule(_ i: String) -> JSONValue? { rules.first { $0["intents"]?.strings.contains(i) == true || $0["intent"]?.string == i } }
        var hit: [JSONValue] = []
        for i in persons {
            let r = rule(i)
            hit.append(.object(["intent": .string(i), "rule": .string(r?["rule"]?.string ?? r?["says"]?.string ?? "\(i) → person"),
                                "reason": .string(r?["reason"]?.string ?? "restricted intent")]))
        }
        for i in refusals {
            let r = rule(i)
            hit.append(.object(["intent": .string(i), "rule": .string(r?["rule"]?.string ?? r?["says"]?.string ?? "\(i) → refuse"),
                                "reason": .string(r?["reason"]?.string ?? (i == "out_of_scope" ? "none of the use cases \(customer) set up fits" : "refused by a restriction"))]))
        }
        let checks = safety["checks"]?.array ?? []
        let flagged = checks.filter { $0["status"]?.string == "warn" && $0["name"]?.string != "pii" }
        switch safety["decision"]?.string {
        case "reject":
            bump("refuse", "input safety rejected the input: " + checks.filter { $0["status"]?.string == "fail" }.compactMap { $0["detail"]?.string }.joined(separator: "; "))
        case "review":
            bump("person", "input safety flagged the input for review: " + flagged.map { "\($0["name"]?.string ?? ""): \($0["detail"]?.string ?? "")" }.joined(separator: "; "))
        default:
            if !persons.isEmpty {
                bump("person", "restricted intent(s) " + persons.joined(separator: ", ") + ": always a person (restriction in code)")
            } else if !refusals.isEmpty && !routable.isEmpty {
                bump("person", "a refused part (" + refusals.joined(separator: ", ") + ") arrived with a routable part: a person splits the request; the refused part stays refused")
            } else if !refusals.isEmpty {
                bump("refuse", refusals == ["out_of_scope"] ? "out of scope: none of \(customer)'s use cases fits this request"
                     : "refused: " + refusals.joined(separator: ", ") + " (a restriction in code)")
            } else if present.isEmpty {
                let near = scores.first
                bump("person", "none of these: no intent reached the \(String(format: "%.2f", thr)) threshold"
                     + (near.map { " (closest \($0.0) \(String(format: "%.2f", $0.1)))" } ?? "") + "; a person reads it")
            }
        }
        let useCase = (routable.first ?? present.first).flatMap { intents[$0]?["use_case"]?.string }
        var applied: [JSONValue] = []
        if control["kill_switch"]?.bool == true {
            applied.append(.object(["control": "kill_switch", "effect": "refuse"]))
            bump("refuse", "the stop switch is on: nothing runs until \(customer) turns it off")
        }
        if let uc = useCase, !routable.isEmpty, control["use_cases"]?[uc]?.bool == false {
            applied.append(.object(["control": .string("use_cases.\(uc)"), "effect": "person"]))
            bump("person", "use case disabled: \(customer) switched off \(uc); a person handles it")
        }
        if let uc = useCase {
            let dc = control["data_classes"]?[uc]?.string ?? useCases[uc]?["data_class"]?.string ?? "confidential"
            let models = control["allowed_models"]?[dc]?.strings ?? []
            applied.append(.object(["control": "data_class", "value": .string(dc), "effect": .string("models limited to " + models.joined(separator: ", "))]))
        }
        applied.append(.object(["control": "intent_threshold", "value": .number(thr)]))
        var recipe: String?
        if let first = routable.first {
            recipe = intents[first]?["recipe"]?.string ?? useCase.flatMap { useCases[$0]?["recipe"]?.string }
            // An attachment of a kind an intent takes sends the case to that intent's recipe.
            for a in attachments {
                if let k = a["kind"]?.string, let owner = order.first(where: { intents[$0]?["attachment_kinds"]?.strings.contains(k) == true }),
                   intents[owner]?["use_case"]?.string == useCase, let r = intents[owner]?["recipe"]?.string { recipe = r }
            }
        }
        if reasons.isEmpty { reasons.append("routed to \(recipe ?? "?") (\(present.joined(separator: ", ")))") }
        return Result(present: present, decision: decision, useCase: useCase, recipe: recipe, restrictionsHit: hit, controlsApplied: applied, reasons: reasons)
    }
}
