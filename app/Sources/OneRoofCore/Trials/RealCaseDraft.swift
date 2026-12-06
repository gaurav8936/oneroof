import Foundation

// LAB-2572 · Trials T7 (old H7e) · A failed real case becomes a scenario (design 08_trials § 5.7, D57; provisional
// decision 1 in 20261204_04_questions.md: one explicit click). A real run's request is a customer's words, so before it
// may sit in the project as a scenario:
//   1. its data class must be one the project may hold (`system.yaml` `data_classes`; the case's class is the class of
//      the use case it ran under, `controls.defaults.yaml` `data_classes`). Otherwise it is refused and nothing is
//      written: a restricted or confidential case never lands in a public project.
//   2. its text and sender are redacted with the input gate's personal-data detector (`InputGate.defaultPII`: email,
//      phone, SSN-like, card-like, IBAN-like, plus the IBAN written in groups of four), each match replaced by
//      `[redacted:<kind>]`.
// The draft is a ghost (`ghost: true`, tags `draft` and `real-failure`, `traces.source: {kind: real_failure, ref}`)
// that keeps the scenario's own expectations, so it fails until the system is fixed. Nothing is written until the
// person confirms (`write(…, confirmed: true)`, the one click).

public struct RealCaseDraftError: Error, LocalizedError, Equatable {
    public var message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

public enum PIIRedactor {
    /// The input gate's patterns, plus an IBAN written in groups (`DE89 3704 0044 0532 0130 00`), which the gate's
    /// one-token IBAN pattern does not see. Longest kinds first, so an IBAN is not half-taken as a card number.
    static let patterns: [(NSRegularExpression, String)] = {
        let spaced = (#"\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){2,7}(?: ?[A-Z0-9]{1,4})?\b"#, "iban_like")
        let all = [spaced] + InputGate.defaultPII.filter { $0.1 == "iban_like" } + InputGate.defaultPII.filter { $0.1 != "iban_like" }
        return all.compactMap { p, k in (try? NSRegularExpression(pattern: p)).map { ($0, k) } }
    }()

    /// The text with every personal-data match replaced, and the kinds found (sorted, unique).
    public static func redact(_ text: String) -> (text: String, kinds: [String]) {
        var out = text
        var kinds = Set<String>()
        for (re, kind) in patterns {
            let ns = out as NSString
            let ms = re.matches(in: out, range: NSRange(location: 0, length: ns.length))
            guard !ms.isEmpty else { continue }
            kinds.insert(kind)
            for m in ms.reversed() { out = (out as NSString).replacingCharacters(in: m.range, with: "[redacted:\(kind)]") }
        }
        return (out, kinds.sorted())
    }
}

public struct RealCaseDraft: Equatable, Sendable {
    public var draft: ScenarioDraft
    /// The personal-data kinds that were masked.
    public var redacted: [String]
    /// The case's data class and the classes the project may hold.
    public var dataClass: String
    public var allowed: [String]

    /// The class of a case: its use case's class in the controls (`data_classes`), else the intake's `data_class`.
    public static func dataClass(_ e: StoredEvidence, project: SystemProject) -> String? {
        let uc = e.intake["use_case"]?.string ?? e.caseValue["use_case"]?.string ?? e.caseValue["intake"]?["use_case"]?.string
        let controls = project.files["intake/controls.defaults.yaml"] ?? project.files["intake/controls.defaults.json"]
        if let uc, let c = controls?["data_classes"]?[uc]?.string { return c }
        return e.intake["data_class"]?.string ?? e.caseValue["intake"]?["data_class"]?.string
    }

    /// Drafts (never writes) a ghost scenario from scenario `id` of stored real run `run`. Refuses an all-mock run, a
    /// scenario that passed, a case with no request text, and a data class the project may not hold.
    public static func draft(run: StoredRun, scenario id: ScenarioID, project: SystemProject) throws -> RealCaseDraft {
        guard run.mode != "mock" else { throw RealCaseDraftError("run #\(run.number) is all-mock: only a failed real (or mixed) case becomes a scenario this way") }
        guard let s = run.scenario(id) else { throw RealCaseDraftError("run #\(run.number) has no scenario \(id)") }
        guard s.result != "pass" else { throw RealCaseDraftError("\(id) passed in run #\(run.number): only a failed real case becomes a scenario") }
        guard let e = s.evidence else { throw RealCaseDraftError("\(id) in run #\(run.number) has no case to draft from (\(s.result))") }
        let allowed = project.system["data_classes"]?.array.compactMap(\.string) ?? []
        guard let cls = dataClass(e, project: project) else {
            throw RealCaseDraftError("refused: the case's data class is not known, so it may not sit in \(project.name); nothing was written")
        }
        guard allowed.contains(cls) else {
            throw RealCaseDraftError("refused: the case is \(cls) data, and \(project.name) may hold \(allowed.isEmpty ? "no declared class" : allowed.joined(separator: ", ")) only; nothing was written")
        }
        guard let text = e.caseValue["text"]?.string, !text.isEmpty else { throw RealCaseDraftError("\(id) in run #\(run.number) has no request text to draft from") }
        let t = PIIRedactor.redact(text)
        let sender = e.caseValue["sender"]?.string.map(PIIRedactor.redact)
        var request: [String: JSONValue] = ["text": .string(t.text)]
        if let c = e.caseValue["channel"]?.string { request["channel"] = .string(c) }
        if let snd = sender { request["sender"] = .string(snd.text) }
        let original = ScenarioCodec.load(project).scenarios.first { $0.id == id }
        let existing = Set(ScenarioCodec.load(project).scenarios.map(\.id))
        var newId = "\(id)-real-\(run.number)", n = 2
        while existing.contains(newId) { newId = "\(id)-real-\(run.number)-\(n)"; n += 1 }
        var d = Scenario(id: newId)
        d.title = "From a failed real case: \(original?.title ?? id) (run #\(run.number))"
        d.tags = ["draft", "real-failure"]
        d.traces = Traces(useCase: original?.traces?.useCase ?? e.intake["use_case"]?.string, intents: original?.traces?.intents,
                          source: ScenarioSource(kind: "real_failure", ref: "run #\(run.number) · \(id)"), issue: original?.traces?.issue)
        d.request = .inline(.object(request))
        // Trials T0m: a multi-request story's follow-ups are not copied (the draft is the one failed request); its
        // follow_up probes are dropped with them, and the header says so.
        let followUps = original?.followUps.count ?? 0
        if followUps > 0 { d.probes = d.probes?.filter { !$0.text.contains("follow_up") } }
        if followUps > 0 { d.expect.outcome?.extra["follow_ups"] = nil }
        d.expect = original?.expect ?? Expectation()
        d.probes = original?.probes
        d.modes = [.mock, .real]
        d.safeOn = [.emulator]
        d.extra["ghost"] = true
        let kinds = Array(Set(t.kinds + (sender?.kinds ?? []))).sorted()
        let header = """
        # Drafted from a failed real case: \(id) in run #\(run.number) (\(run.mode) mode, Trials T7, old H7e).
        # Redacted with the input gate's personal-data detector: \(kinds.isEmpty ? "nothing found" : kinds.joined(separator: ", ")).
        # Data class \(cls), allowed in \(project.name). A ghost: the suite skips it until you delete the `ghost: true` line.\(followUps > 0 ? "\n# The story's \(followUps) follow-up request(s) and their follow_up probes were not copied: add them by hand if they matter." : "")

        """
        let draft = ScenarioDraft(scenario: d, file: "trials/scenarios/\(newId).yaml", yaml: header + ScenarioCodec.yaml(d))
        return RealCaseDraft(draft: draft, redacted: kinds, dataClass: cls, allowed: allowed)
    }

    /// Writes the draft: only with `confirmed` (the person's one explicit click), never into a read-only project.
    @discardableResult
    public func write(project: SystemProject, confirmed: Bool) throws -> String {
        guard confirmed else { throw RealCaseDraftError("not written: turning a real case into a scenario takes one explicit click (confirm)") }
        if project.readOnly || project.system["read_only"]?.bool == true {
            throw RealCaseDraftError("\(project.name) is read-only (a reference): copy the draft into your own project instead")
        }
        let path = (project.root as NSString).appendingPathComponent(draft.file)
        if FileManager.default.fileExists(atPath: path) { throw RealCaseDraftError("\(draft.file) already exists") }
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(draft.yaml.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
        return path
    }
}
