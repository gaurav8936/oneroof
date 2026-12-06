import Foundation

// LAB-2619 · LAB-2523 · V2 F5 · Intake Build: the input gate strip (design reference V2 § 11.2, D37, D65; screen 01-2).
// The built-in checks run as a chain, in order, before any model. Built-ins can be reordered or set to *note* (or
// *hold for a person*, or *block*), never removed (D37). A custom check is a rule you write, never inline code (D65):
//
//   rule      look at (the request text, the first page of each attachment, both, the sender, attachment names),
//             pass when a regular expression matches
//   field     pass when a field (channel, sender, sender domain, attachment kind) is one of the values
//   command   an executable on the plug-in slot contract (one JSON request on stdin, `{"pass": bool, "detail": …}` on
//             stdout), accepted only when every fixture gives its expected answer
//
// and on fail: block, note or hold for a person, optionally scoped to one intent. The strip is `intake/input_gate.yaml`
// (D69 JSON): `checks` in order, each with `on_fail` when it is not the check's own behaviour; custom checks carry
// `custom: true`. The emulator's gate runs every built-in; the strip's order and modes are applied to its answer
// (`filter`), so a replay shows what a new order or mode changes.

public enum GateMode: String, CaseIterable, Sendable, Codable {
    case block, note, hold
    public var title: String { switch self { case .block: return "Block"; case .note: return "Note"; case .hold: return "Hold for a person" } }
}

/// What a custom rule looks at.
public enum GateLookAt: String, CaseIterable, Sendable, Codable {
    case text, firstPage = "first_page", textAndFirstPage = "text_and_first_page", sender, attachmentNames = "attachment_names"
    public var title: String {
        switch self {
        case .text: return "subject and body"
        case .firstPage: return "first page"
        case .textAndFirstPage: return "subject and first page"
        case .sender: return "sender"
        case .attachmentNames: return "attachment names"
        }
    }
}

public struct GateFixture: Equatable, Sendable, Codable {
    public var text: String
    public var expect: Bool
    public init(text: String, expect: Bool) { self.text = text; self.expect = expect }
}

public struct GateCheck: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable {
        case builtIn
        case rule(lookAt: GateLookAt, pattern: String)
        case field(String, values: [String])
        case command([String], fixtures: [GateFixture])
    }
    public var id: String
    public var kind: Kind
    /// nil = the check's own behaviour (a fail blocks, a warning holds, personal data notes).
    public var mode: GateMode?
    /// The file entry's other keys (`runs`, `limit`, `detail` …), kept on save.
    public var properties: [String: JSONValue]
    /// A custom check only applies when this intent is present.
    public var intent: String?
    public var label: String?

    public init(id: String, kind: Kind, mode: GateMode? = nil, properties: [String: JSONValue] = [:], intent: String? = nil, label: String? = nil) {
        self.id = id; self.kind = kind; self.mode = mode; self.properties = properties; self.intent = intent; self.label = label
    }

    public var isBuiltIn: Bool { kind == .builtIn }

    /// The mode it acts with when it finds something (status fail or warn).
    public func acts(on status: String) -> GateMode {
        if let mode { return mode }
        if !isBuiltIn { return .block }
        if id == "personal_data" { return .note }
        return status == "fail" ? .block : .hold
    }

    public var title: String {
        if let label { return label }
        return id.replacingOccurrences(of: "_", with: " ")
    }

    /// The line under the name ("≤ 25 MB · block", "patterns · fence").
    public var sub: String {
        let m = mode?.rawValue ?? (isBuiltIn ? (id == "personal_data" ? "note" : "block / hold") : "block")
        switch kind {
        case .builtIn:
            if let b = properties["limit_bytes"]?.double { return "≤ \(Int(b / 1_048_576)) MB · \(m)" }
            if let p = properties["limit_pages"]?.double { return "≤ \(Int(p)) pages · \(m)" }
            return "\(properties["limit"]?.string ?? "built in") · \(m)"
        case .rule(let l, _): return "yours · \(l.title) · \(m)"
        case .field(let f, _): return "yours · \(f) · \(m)"
        case .command: return "yours · command · \(m)"
        }
    }

    /// An estimated cost per request in milliseconds (cheap, certain checks first; § 11.2 "why order matters"). Not a
    /// measurement: the replay labels it as an estimate.
    public var estimatedMs: Double {
        switch kind {
        case .builtIn: return GateCheck.costs[id] ?? 1
        case .rule, .field: return 0.5
        case .command: return 20
        }
    }

    static let costs: [String: Double] = [
        "size": 0.1, "file_type": 0.2, "encoding": 0.3, "integrity": 0.8, "encryption": 0.4, "active_content": 0.9, "source": 0.2,
        "rate": 0.2, "duplicate": 0.5, "text_vs_scan": 2, "document_type": 1.5, "prompt_injection": 3, "injection": 3,
        "hidden_text": 4, "personal_data": 2, "page_limit": 0.6, "language": 1.2, "attachments": 0.8,
    ]
}

/// What a check refused, in its words.
public struct GateRefusal: Error, Equatable, Sendable, LocalizedError {
    public var message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

public struct InputGateStrip: Sendable, Equatable {
    public static let file = "intake/input_gate.yaml"
    public private(set) var checks: [GateCheck]
    /// The file as read (its other keys: `decision`, `injection_patterns` …).
    public private(set) var other: [String: JSONValue]
    /// The check a drag left a ghost for ("drop here · was step 9").
    public private(set) var lastMoved: (id: String, from: Int)?

    public static func == (a: InputGateStrip, b: InputGateStrip) -> Bool { a.checks == b.checks && a.other == b.other }

    public init(json: JSONValue?) {
        var cs: [GateCheck] = []
        for c in json?["checks"]?.array ?? [] {
            guard let id = c["id"]?.string else { continue }
            var props = c.object
            for k in ["id", "on_fail", "custom", "look_at", "pattern", "field", "in", "command", "fixtures", "intent", "label"] { props[k] = nil }
            let kind: GateCheck.Kind
            if c["custom"]?.bool == true {
                switch c["runs"]?.string {
                case "field": kind = .field(c["field"]?.string ?? "channel", values: c["in"]?.strings ?? [])
                case "command":
                    kind = .command(c["command"]?.strings ?? [], fixtures: (c["fixtures"]?.array ?? []).map {
                        GateFixture(text: $0["text"]?.string ?? "", expect: $0["expect"]?.string == "pass" || $0["expect"]?.bool == true)
                    })
                default: kind = .rule(lookAt: GateLookAt(rawValue: c["look_at"]?.string ?? "") ?? .text, pattern: c["pattern"]?.string ?? "")
                }
                props["runs"] = nil
            } else { kind = .builtIn }
            cs.append(GateCheck(id: id, kind: kind, mode: c["on_fail"]?.string.flatMap(GateMode.init(rawValue:)), properties: props,
                                intent: c["intent"]?.string, label: c["label"]?.string))
        }
        checks = cs
        var o = json?.object ?? [:]
        o["checks"] = nil
        other = o
    }

    public var builtInCount: Int { checks.filter(\.isBuiltIn).count }
    public var customCount: Int { checks.count - builtInCount }
    public var summaryLine: String { "\(builtInCount) built-in checks · \(customCount) of yours · runs before any model" }

    public func index(_ id: String) -> Int? { checks.firstIndex { $0.id == id } }

    // MARK: Edits

    /// Move a check to a new place in the chain (built-ins and yours alike).
    public mutating func move(_ id: String, to index: Int) {
        guard let from = self.index(id) else { return }
        let c = checks.remove(at: from)
        checks.insert(c, at: min(max(0, index), checks.count))
        lastMoved = (id, from)
    }

    public mutating func setMode(_ id: String, _ mode: GateMode?) {
        guard let i = index(id) else { return }
        checks[i].mode = mode
    }

    /// D37: a built-in check is never removed.
    public mutating func remove(_ id: String) throws {
        guard let i = index(id) else { return }
        if checks[i].isBuiltIn { throw GateRefusal("\(checks[i].title) is built in: it can be moved or set to note, never removed (D37)") }
        checks.remove(at: i)
    }

    /// Add a custom check (after the last built-in when no index is given). A rule's pattern must compile; a command
    /// must name an executable and pass every fixture, with at least one that passes and one that fails (D65).
    public mutating func add(_ c: GateCheck, at index: Int? = nil, runner: GateCommandRunner = .shared) throws {
        if c.isBuiltIn { throw GateRefusal("only your own checks can be added; the twelve built-ins are always there") }
        guard !c.id.isEmpty, self.index(c.id) == nil else { throw GateRefusal("a check called \(c.id) is already in the strip") }
        try Self.validate(c, runner: runner)
        let at = index ?? ((checks.lastIndex(where: \.isBuiltIn) ?? (checks.count - 1)) + 1)
        checks.insert(c, at: min(max(0, at), checks.count))
    }

    /// Change a custom check's rule (the inspector's fields), re-validated.
    public mutating func update(_ c: GateCheck, runner: GateCommandRunner = .shared) throws {
        guard let i = index(c.id) else { return }
        if checks[i].isBuiltIn && c.kind != .builtIn { throw GateRefusal("a built-in check's rule is fixed; set it to note, or add one of yours") }
        try Self.validate(c, runner: runner)
        checks[i] = c
    }

    public static func validate(_ c: GateCheck, runner: GateCommandRunner = .shared) throws {
        switch c.kind {
        case .builtIn: return
        case .rule(_, let p):
            guard !p.isEmpty else { throw GateRefusal("write the pattern a request must match") }
            do { _ = try NSRegularExpression(pattern: p, options: [.caseInsensitive]) }
            catch { throw GateRefusal("the pattern does not compile: \(p)") }
        case .field(let f, let vs):
            guard GateFieldRule.fields.contains(f) else { throw GateRefusal("a field rule looks at one of \(GateFieldRule.fields.joined(separator: ", "))") }
            guard !vs.isEmpty else { throw GateRefusal("name at least one value for \(f)") }
        case .command(let cmd, let fixtures):
            guard let exe = cmd.first, !exe.isEmpty else { throw GateRefusal("a command check names an executable; inline code is not allowed (D65)") }
            guard fixtures.contains(where: \.expect), fixtures.contains(where: { !$0.expect }) else {
                throw GateRefusal("a command check needs fixtures: at least one request that passes and one that fails (D65)")
            }
            for f in fixtures {
                let r = runner.run(cmd, request: .object(["text": .string(f.text)]))
                guard let got = r.pass else { throw GateRefusal("\(exe) did not answer on the slot contract: \(r.detail)") }
                if got != f.expect {
                    throw GateRefusal("fixture \"\(f.text.prefix(40))\" should \(f.expect ? "pass" : "fail") but \(got ? "passed" : "failed"): the check is not added")
                }
            }
        }
    }

    // MARK: The file

    public var json: JSONValue {
        var o = other
        o["checks"] = .array(checks.map { c in
            var e = c.properties
            e["id"] = .string(c.id)
            if let m = c.mode { e["on_fail"] = .string(m.rawValue) }
            if let i = c.intent { e["intent"] = .string(i) }
            if let l = c.label { e["label"] = .string(l) }
            switch c.kind {
            case .builtIn: break
            case .rule(let l, let p):
                e["custom"] = true; e["runs"] = "rule"; e["look_at"] = .string(l.rawValue); e["pattern"] = .string(p)
            case .field(let f, let vs):
                e["custom"] = true; e["runs"] = "field"; e["field"] = .string(f); e["in"] = .array(vs.map { .string($0) })
            case .command(let cmd, let fx):
                e["custom"] = true; e["runs"] = "command"; e["command"] = .array(cmd.map { .string($0) })
                e["fixtures"] = .array(fx.map { .object(["text": .string($0.text), "expect": .string($0.expect ? "pass" : "fail")]) })
            }
            return .object(e)
        })
        return .object(o)
    }

    /// Is the strip what the runtime runs anyway (no modes, no checks of yours)? Order alone changes no outcome.
    public var isNative: Bool { checks.allSatisfy { $0.isBuiltIn && $0.mode == nil } }

    // MARK: Applying the strip to the gate's answer

    /// The emulator's check names that are a strip check under another name.
    static let aliases = ["size_bytes": "size", "pii": "personal_data", "type": "file_type", "injection": "prompt_injection"]

    /// One finding: the strip check it belongs to, what the gate said, and where.
    public struct Finding: Equatable, Sendable {
        public var check: String
        public var status: String
        public var detail: String
        public var acts: GateMode
    }

    /// Rewrites the gate's answer with this strip's order and modes, and runs the custom checks. `scores`: the
    /// recogniser's scores for the request (a scoped check runs only when its intent is present).
    public func apply(_ safety: JSONValue, request: JSONValue, present: Set<String>, runner: GateCommandRunner = .shared) -> JSONValue {
        let byId = Dictionary(checks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func strip(_ name: String) -> GateCheck? { byId[name] ?? byId[Self.aliases[name] ?? ""] }
        func act(_ name: String, _ status: String) -> GateMode? {
            guard status == "fail" || status == "warn" else { return nil }
            return strip(name)?.acts(on: status) ?? (status == "fail" ? .block : (name == "pii" ? .note : .hold))
        }
        func statusFor(_ m: GateMode?, _ original: String) -> String {
            switch m { case .block?: return "fail"; case .hold?: return "warn"; case .note?: return "note"; case nil: return original }
        }
        var checksOut: [JSONValue] = []
        var docs = safety["documents"]?.array ?? []
        for (n, d) in docs.enumerated() {
            var sub = d["checks"]?.array ?? []
            var reject: [String] = [], review: [String] = []
            for (k, c) in sub.enumerated() {
                let name = c["check"]?.string ?? "", st = c["status"]?.string ?? "pass"
                let m = act(name, st)
                sub[k] = c.setting(["status": .string(statusFor(m, st))])
                if m == .block { reject.append("\(name): \(c["detail"]?.string ?? "")") } else if m == .hold { review.append("\(name): \(c["detail"]?.string ?? "")") }
            }
            let decision = !reject.isEmpty ? "reject" : !review.isEmpty ? "review" : "accept"
            docs[n] = d.setting(["checks": .array(sub), "decision": .string(decision), "reasons": .array((reject + review).map { .string($0) })])
        }
        let docByLine = Dictionary(docs.compactMap { d in d["filename"]?.string.map { ("document:\($0)", d) } }, uniquingKeysWith: { a, _ in a })
        for c in safety["checks"]?.array ?? [] {
            let name = c["name"]?.string ?? "", st = c["status"]?.string ?? "pass"
            if let d = docByLine[name] {
                let s = ["reject": "fail", "review": "warn"][d["decision"]?.string ?? ""] ?? "pass"
                let reasons = d["reasons"]?.strings ?? []
                checksOut.append(c.setting(["status": .string(s), "detail": .string(reasons.isEmpty ? "accepted" : reasons.joined(separator: "; "))]))
            } else {
                checksOut.append(c.setting(["status": .string(statusFor(act(name, st), st))]))
            }
        }
        // Your checks, in the strip's order, each on what it looks at.
        for c in checks where !c.isBuiltIn {
            if let i = c.intent, !present.contains(i) { continue }
            let r = GateCustomEval.run(c, request: request, safety: safety, runner: runner)
            let m = r.pass ? nil : c.acts(on: "fail")
            checksOut.append(.object(["name": .string(c.id), "status": .string(r.pass ? "pass" : statusFor(m, "fail")), "detail": .string(r.detail), "custom": true]))
        }
        let statuses = checksOut.map { ($0["name"]?.string ?? "", $0["status"]?.string ?? "") }
        let decision = statuses.contains { $0.1 == "fail" } ? "reject" : statuses.contains { $0.1 == "warn" && $0.0 != "pii" } ? "review" : "accept"
        return safety.setting(["checks": .array(checksOut), "documents": .array(docs), "decision": .string(decision), "strip": .bool(true)])
    }

    /// What each check found on a gate answer, in strip order (for the inspector's "on the 12 samples").
    public func findings(_ safety: JSONValue) -> [Finding] {
        var out: [Finding] = []
        let byId = Dictionary(checks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func add(_ name: String, _ st: String, _ detail: String) {
            guard st == "fail" || st == "warn" || st == "note" else { return }
            let id = byId[name] != nil ? name : (Self.aliases[name] ?? name)
            let acts: GateMode = st == "note" ? .note : (byId[id]?.acts(on: st) ?? (st == "fail" ? .block : id == "personal_data" ? .note : .hold))
            out.append(Finding(check: id, status: st, detail: detail, acts: acts))
        }
        for d in safety["documents"]?.array ?? [] { for c in d["checks"]?.array ?? [] { add(c["check"]?.string ?? "", c["status"]?.string ?? "", c["detail"]?.string ?? "") } }
        for c in safety["checks"]?.array ?? [] where !(c["name"]?.string ?? "").hasPrefix("document:") {
            add(c["name"]?.string ?? "", c["status"]?.string ?? "", c["detail"]?.string ?? "")
        }
        let order = Dictionary(checks.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        return out.sorted { (order[$0.check] ?? .max) < (order[$1.check] ?? .max) }
    }

    /// The estimated milliseconds a request costs: checks run in order until the first one that blocks.
    public func estimatedMs(_ safety: JSONValue) -> Double {
        let blockers = Set(findings(safety).filter { $0.acts == .block }.map(\.check))
        var ms = 0.0
        for c in checks {
            ms += c.estimatedMs
            if blockers.contains(c.id) { break }
        }
        return ms
    }
}

// MARK: - Custom checks

public enum GateFieldRule {
    public static let fields = ["channel", "sender", "sender_domain", "attachment_kind"]
}

enum GateCustomEval {
    /// pass = the rule matched (§ 11.2 "pass when it matches").
    static func run(_ c: GateCheck, request: JSONValue, safety: JSONValue, runner: GateCommandRunner) -> (pass: Bool, detail: String) {
        let atts = request["attachments"]?.array ?? []
        switch c.kind {
        case .builtIn: return (true, "built in")
        case .rule(let lookAt, let pattern):
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return (false, "pattern does not compile") }
            let text = request["text"]?.string ?? ""
            let firstPage = atts.compactMap { firstPageText($0) }.joined(separator: "\n")
            let subject: String
            switch lookAt {
            case .text: subject = text
            case .firstPage: subject = firstPage
            case .textAndFirstPage: subject = text + "\n" + firstPage
            case .sender: subject = request["sender"]?.string ?? ""
            case .attachmentNames: subject = atts.compactMap { $0["filename"]?.string ?? $0["path"]?.string ?? $0["ref"]?.string }.joined(separator: "\n")
            }
            let hit = re.firstMatch(in: subject, range: NSRange(subject.startIndex..., in: subject)) != nil
            return (hit, hit ? "matched in the \(lookAt.title)" : "no match in the \(lookAt.title)")
        case .field(let f, let values):
            let v: [String]
            switch f {
            case "channel": v = [request["channel"]?.string ?? ""]
            case "sender": v = [request["sender"]?.string ?? ""]
            case "sender_domain": v = [(request["sender"]?.string ?? "").split(separator: "@").last.map(String.init) ?? ""]
            default: v = atts.compactMap { $0["kind"]?.string }
            }
            let hit = v.contains { x in values.contains { $0.lowercased() == x.lowercased() } }
            return (hit, hit ? "\(f) is one of \(values.joined(separator: ", "))" : "\(f) \(v.joined(separator: ", ")) is not one of \(values.joined(separator: ", "))")
        case .command(let cmd, _):
            let r = runner.run(cmd, request: .object(["text": request["text"] ?? "", "sender": request["sender"] ?? .null,
                                                     "channel": request["channel"] ?? .null,
                                                     "attachments": .array(atts.map { $0.removing("content_b64") })]))
            return (r.pass ?? false, r.detail)
        }
    }

    /// The first ~2,000 characters of an attachment's text (a PDF's text layer), when its bytes came with the request.
    static func firstPageText(_ a: JSONValue) -> String? {
        guard let b64 = a["content_b64"]?.string, let raw = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) else { return nil }
        let isPDF = raw.starts(with: Data("%PDF-".utf8))
        let text = isPDF ? InputGate.pdfText(InputGate.pdfContent(raw)) : (String(data: raw, encoding: .utf8) ?? "")
        return String(text.prefix(2000))
    }
}

/// Runs a command check on the plug-in slot contract: one JSON request on stdin, one JSON answer on stdout
/// (`{"pass": true|false, "detail": "…"}`), within a timeout. No shell: the command is an argument list.
public struct GateCommandRunner: Sendable {
    public static let shared = GateCommandRunner()
    public var timeout: TimeInterval = 5
    public init(timeout: TimeInterval = 5) { self.timeout = timeout }

    public func run(_ cmd: [String], request: JSONValue) -> (pass: Bool?, detail: String) {
        guard let exe = cmd.first else { return (nil, "no executable") }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = Array(cmd.dropFirst())
        let inPipe = Pipe(), outPipe = Pipe()
        p.standardInput = inPipe; p.standardOutput = outPipe; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return (nil, "\(exe) cannot run: \(error.localizedDescription)") }
        inPipe.fileHandleForWriting.write(Data(request.text.utf8))
        try? inPipe.fileHandleForWriting.close()
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline { usleep(5_000) }
        if p.isRunning { p.terminate(); return (nil, "\(exe) took longer than \(Int(timeout)) s") }
        let out = outPipe.fileHandleForReading.readDataToEndOfFile()
        guard let v = try? JSONValue(data: out), let pass = v["pass"]?.bool else {
            return (nil, "\(exe) answered \(String(decoding: out.prefix(80), as: UTF8.self)) (expected {\"pass\": true|false})")
        }
        return (pass, v["detail"]?.string ?? (pass ? "passed" : "failed"))
    }
}
