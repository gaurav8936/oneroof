import Foundation

// LAB-1971 · the automatic interim brief for agents with no session-start hook (OpenCode, Goose). Claude, Codex, Gemini
// and Kimi get it from the kit's session-orientation hook; for these two One Roof asks the kit at launch
// (`python3 -m ae.handoff interim --if-active`, facts only, ≤3 s) and puts the brief before the opening message.
// The kit prints nothing when no other session or long job is active, and then the opening message is unchanged.
public enum InterimBrief {
    /// Agents whose CLI has no session-start hook, so the brief rides in the opening message.
    public static func needsOpeningBrief(_ agent: AgentKind) -> Bool { agent.isHosted }

    /// ONR-140 (2026-12-17): an open-weight lead's whole context is 32k tokens and the full brief took 81% of it. The
    /// brief is cut to whole lines within this many characters (about 1k tokens), with a line saying how to see the rest.
    public static let maxChars = 4000

    public static func capped(_ brief: String, maxChars: Int = InterimBrief.maxChars) -> String {
        let b = brief.trimmingCharacters(in: .whitespacesAndNewlines)
        guard b.count > maxChars else { return b }
        let lines = b.components(separatedBy: "\n")
        var kept: [String] = [], used = 0
        for l in lines {
            if used + l.count + 1 > maxChars - 160 { break }
            kept.append(l); used += l.count + 1
        }
        let cut = lines.count - kept.count
        return kept.joined(separator: "\n") + "\n[brief cut: \(cut) more line\(cut == 1 ? "" : "s") to fit a small context; run `python3 -m ae.handoff interim` for all of it]"
    }

    /// The opening message with the brief in front; the opening alone when the brief is empty.
    public static func opening(brief: String, opening: String?) -> String? {
        let b = capped(brief)
        let o = (opening ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if b.isEmpty { return opening }
        if o.isEmpty { return b + "\n\nRead the brief above, then wait for the owner's first instruction." }
        return b + "\n\n---\n\n" + (opening ?? "")
    }

    public typealias Runner = (_ exe: String, _ args: [String], _ cwd: String, _ env: [String: String]) -> (Int32, String)

    /// Ask the kit for the brief. Empty on any failure: a missing kit or a slow machine must never stop a launch.
    public static func fetch(runtime: HostedRuntimeConfiguration, cwd: String, run: Runner? = nil) -> String {
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: runtime.pythonExecutable),
              fm.fileExists(atPath: runtime.kitDirectory + "/ae/handoff.py") else { return "" }
        let runner: Runner = run ?? { exe, args, cwd, env in Foundations.run(exe, args, cwd: cwd, timeout: 6, environment: env) }
        var env = ProcessInfo.processInfo.environment
        env["PYTHONPATH"] = runtime.kitDirectory
        env["PYTHONDONTWRITEBYTECODE"] = "1"   // One Roof review R3 #3: the kit may be inside the signed app
        let r = runner(runtime.pythonExecutable, ["-m", "ae.handoff", "interim", "--if-active", "--budget", "3"], cwd, env)
        return r.0 == 0 ? r.1 : ""
    }
}

/// ONR-138 (2026-12-17): a hosted (open-weight) run that the provider refused, or that hit its budget, used to sit at its
/// prompt showing "Idle". The kit writes `<record>.status.json` the moment it stops; this turns it into the line the row
/// shows ("Lead stopped: the provider refused the request (HTTP 401)").
public enum HostedStop {
    public static func path(record: String) -> String { record + ".status.json" }

    public static func message(_ data: Data?) -> String? {
        guard let data, let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], o["stopped"] as? Bool == true
        else { return nil }
        if let code = o["http"] as? Int {
            let why: String
            switch code {
            case 401, 403: why = "the provider refused the key"
            case 404: why = "the provider does not serve this model"
            case 429: why = "the provider's rate or credit limit was hit"
            case 500...599: why = "the provider failed"
            default: why = "the provider refused the request"
            }
            return "Stopped: \(why) (HTTP \(code))"
        }
        if let r = o["reason"] as? String, !r.isEmpty { return "Stopped: \(r)" }
        return "Stopped after a provider or budget error"
    }
}
