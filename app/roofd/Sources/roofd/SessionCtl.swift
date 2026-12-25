import Darwin
import Foundation
import OneRoofCore

/// LAB-2920 · `roof session …` (= `roofd ctl …`): agents drive One Roof sessions, after Rex's `rex` CLI. An agent in a
/// One Roof session can start a side session (a dev server, a test watcher), wait until it is ready, read its screen,
/// type into it and end it, with no person in between.
///
/// Who may write: from outside One Roof (the owner's own Terminal) anything. From inside a session (`ONEROOF_SESSION`
/// set) only that session and the sessions it started, directly or through its children (`ONEROOF_PARENT`, set by
/// `run`). Typing into or closing any other session is refused (exit 5), never done quietly. Reading is always allowed.
enum SessionCtl {
    enum Code: Int32 { case ok = 0, failed = 1, usage = 2, notFound = 3, unreachable = 4, denied = 5, timeout = 124 }

    struct Failure: Error {
        let code: Code
        let message: String
    }

    static let usage = """
    usage: roof session <command> [--json]
      ls                                    sessions: id, label, agent, status, folder, parent
      info <s>                              one session, everything roofd knows
      capture <s> [--lines N]               its screen (the bottom N lines; default all of it)
      send <s> <text> [--submit]            type into it (this session or one it started)
      run [--label L] [--cwd D] -- <argv>   start a session as a child of this one; prints its id
      delegate --agent A[:model] [--cwd D] -- <task>   start a helper agent on a task (managed Crew; checks its cap)
      kill <s>                              end it (this session or one it started)
      wait <s> --for-text RE | --for-port | --for-idle | --for-exit [--timeout SEC]   (default 300 s)
      api list | describe <name> | call <method> [JSON | @file | -]   roofd describes itself (`roof api`)
      events [--session S] [--kind K] [--since SEC] [--count N] [--timeout SEC]   follow what happens (`roof events`)
    <s> is an id, a label, or "self". Exit codes: 0 ok · 1 failed · 2 usage · 3 not found or ambiguous ·
    4 roofd not reachable · 5 not yours to change · 124 timed out
    """

    // MARK: Entry

    static func main(_ raw: [String]) -> Never {
        // Inside a session, the session's own roofd (its folder may differ from the default in tests).
        if ProcessInfo.processInfo.environment["ROOFD_DIR"] == nil,
           let control = ProcessInfo.processInfo.environment["ONEROOF_ROOFD"], !control.isEmpty {
            setenv("ROOFD_DIR", (control as NSString).deletingLastPathComponent, 1)
        }
        let json = raw.contains("--json")
        let args = raw.filter { $0 != "--json" }
        do {
            let out = try run(args, json: json)
            if !out.isEmpty { print(out) }
            exit(Code.ok.rawValue)
        } catch let f as Failure {
            if json { emit(["error": f.message, "code": Int(f.code.rawValue)], json: true) }
            else { FileHandle.standardError.write(Data("roof session: \(f.message)\n".utf8)) }
            exit(f.code.rawValue)
        } catch {
            FileHandle.standardError.write(Data("roof session: \(error)\n".utf8))
            exit(Code.failed.rawValue)
        }
    }

    static func run(_ args: [String], json: Bool) throws -> String {
        guard let verb = args.first else { throw Failure(code: .usage, message: "\n" + usage) }
        let rest = Array(args.dropFirst())
        switch verb {
        case "ls", "list": return try ls(json: json)
        case "info":
            let id = try resolve(try one(rest, "info <s>"))
            return emit(try call("info", ["id": id]), json: true)
        case "capture", "read":
            let id = try resolve(try one(rest, "capture <s> [--lines N]"))
            let lines = Int(value(rest, "--lines") ?? "") ?? 0
            let text = try call("read", ["id": id, "lines": lines])["text"] as? String ?? ""
            return json ? emit(["id": id, "text": text], json: true) : text
        case "send", "input":
            guard rest.count >= 2 else { throw Failure(code: .usage, message: "send <s> <text> [--submit]") }
            let id = try resolve(rest[0])
            try mayChange(id)
            _ = try call("input", ["id": id, "text": rest[1], "submit": rest.contains("--submit")])
            return json ? emit(["id": id, "sent": true], json: true) : ""
        case "run", "new":
            return try start(rest, json: json)
        case "delegate":
            return try delegate(rest, json: json)
        case "kill", "close":
            let id = try resolve(try one(rest, "kill <s>"))
            try mayChange(id)
            _ = try call("close", ["id": id])
            return json ? emit(["id": id, "closed": true], json: true) : ""
        case "wait":
            return try wait(rest, json: json)
        case "api":
            return try api(rest, json: json)
        case "events":
            return try events(rest, json: json)
        case "help", "-h", "--help":
            return usage
        default:
            throw Failure(code: .usage, message: "unknown command \(verb)\n" + usage)
        }
    }

    // MARK: Commands

    static func ls(json: Bool) throws -> String {
        let sessions = try list()
        let rows: [[String: Any]] = sessions.map { s in
            var r: [String: Any] = ["id": s["id"] ?? "", "label": s["label"] ?? "", "status": s["status"] ?? "unknown",
                                    "folder": s["cwd"] ?? ""]
            if let a = s["agent"] as? String { r["agent"] = a }
            if let p = s["parent"] as? String { r["parent"] = p }
            if let p = s["program"] { r["program"] = p }
            if s["exited"] != nil { r["exited"] = true }
            return r
        }
        if json { return emit(["sessions": rows], json: true) }
        return rows.map { r -> String in
            let cols: [String] = [r["id"] as? String ?? "", r["label"] as? String ?? "", r["agent"] as? String ?? "shell",
                                  r["status"] as? String ?? "", (r["parent"] as? String).map { "parent " + $0 } ?? ""]
            return cols.joined(separator: "\t")
        }.joined(separator: "\n")
    }

    /// ONR-86 · the one door for helpers when the caller's Crew manages its subagents: allowed agent, under the cap.
    static func delegate(_ rest: [String], json: Bool) throws -> String {
        guard let dash = rest.firstIndex(of: "--"), dash + 1 < rest.count,
              let spec = value(Array(rest[..<dash]), "--agent") else {
            throw Failure(code: .usage, message: "delegate --agent A[:model] [--cwd D] -- <task>")
        }
        let opts = Array(rest[..<dash]), task = rest[(dash + 1)...].joined(separator: " ")
        guard let caller = ProcessInfo.processInfo.environment["ONEROOF_SESSION"], !caller.isEmpty else {
            throw Failure(code: .denied, message: "delegate runs from inside a One Roof session")
        }
        // Review R7: "", ":" and ":codex" are usage errors, never a guess.
        guard let (agent, model) = Delegation.parseAgent(spec) else {
            throw Failure(code: .usage, message: "--agent takes an agent name, optionally :model (e.g. codex or claude:haiku)")
        }
        // Review R7/R8: the real folder, inside the workspace (links followed, relative paths from here); the helper is
        // given exactly this path.
        guard let cwd = Delegation.resolvedFolder(value(opts, "--cwd") ?? FileManager.default.currentDirectoryPath) else {
            throw Failure(code: .denied, message: "a helper works only in an existing folder inside the workspace (\(Workspace.projectsRoot))")
        }
        let stored = (try? SessionStore())?.all() ?? []
        guard let lead = Delegation.session(runtime: caller, in: stored) else {
            throw Failure(code: .notFound, message: "this session (\(caller)) is not in One Roof's records")
        }
        // ONR-131: an open-weight helper (OpenCode) runs the model the lead names, else the crew's; where OpenCode and the
        // provider key are comes from the crew (saved from Settings), since roofd cannot read the app's settings.
        let crewPolicy = lead.orchestration?.crew?.subagents
        let helperModel = model ?? crewPolicy?.model(for: agent)
        let openCode = crewPolicy?.openCode ?? OpenCodeSetup()
        if agent == .opencode, let why = OpenCodeLauncher.problem(model: helperModel ?? "", setup: openCode,
                                                                  env: ProcessInfo.processInfo.environment) {
            throw Failure(code: .denied, message: why)
        }
        guard Delegation.command(agent: agent, model: helperModel, task: task) != nil else {
            // ONR-131: Operators (Hermes) and Goose say why.
            throw Failure(code: .usage, message: CrewSetup.unavailable(agent) ?? "\(agent.displayName) cannot run as a subagent")
        }
        // ONR-108: the lead was launched with "No waiting: trust and fences" on: fence the helper, trust its folder.
        let fenced = ProcessInfo.processInfo.environment[Delegation.noWaitingEnv] == "1"
        // Review R7: the slot is taken on disk under a lock before anything starts; review R8: with the id the helper
        // will get, so a launch whose answer is lost is checked against roofd before its slot is ever given back.
        let ledger = DelegationLedger()
        let taken = Set(try list().compactMap { $0["id"] as? String })
        let intendedId: (Int) -> String = { n in freshId(base: "\(caller)-\(Delegation.label(agent: agent, n: n))", taken: taken) }
        let n: Int
        do {
            switch try ledger.reserve(lead: lead.id, agent: agent, policy: lead.orchestration?.crew?.subagents, fenced: fenced,
                                      runtime: intendedId, task: task, model: helperModel) {
            case .failure(let why): throw Failure(code: .denied, message: why.description)
            case .success(let slot): n = slot
            }
        } catch let u as DelegationLedger.Unreadable {
            throw Failure(code: .denied, message: u.description)
        }
        let id = ledger.intended(lead: lead.id, n: n) ?? intendedId(n)
        guard let argv = Delegation.command(agent: agent, model: helperModel, task: task, cwd: cwd, openCode: openCode,
                                            home: Delegation.openCodeHome(helper: id)) else {
            try? ledger.release(lead: lead.id, n: n)
            throw Failure(code: .usage, message: "\(agent.displayName) cannot run as a subagent")
        }
        if fenced {
            AgentTrust.register(folder: cwd, agent: agent, accountHome: AgentTrust.accountHome(agent: agent, env: ProcessInfo.processInfo.environment))
        }
        do {
            _ = try start(["--id", id, "--label", Delegation.label(agent: agent, n: n), "--cwd", cwd, "--"] + argv, json: false)
            try? ledger.confirm(lead: lead.id, n: n, runtime: id)
            return json ? emit(["id": id, "helper": n], json: true) : id
        } catch {
            // Review R8/R11: started after all (the reply was lost)? Then the slot stays taken. It is given back only
            // when the helper certainly never started; when that is not known, it stays counted (on disk, so a restart
            // keeps it) and the error says so.
            let preSpawn: Bool = {
                guard let f = error as? Failure else { return false }
                return f.code == .unreachable || f.message.contains("bad id")
            }()
            var outcome = Delegation.AfterFailedStart.unknown
            for attempt in 0..<6 {   // a holder that is still starting gets a few seconds to show up
                let listed = (try? list())?.compactMap { $0["id"] as? String }
                outcome = Delegation.afterFailedStart(id: id, preSpawn: preSpawn, listed: listed,
                                                      socketExists: FileManager.default.fileExists(atPath: Paths.session(id)))
                if outcome == .started || preSpawn || attempt == 5 { break }
                usleep(500_000)
            }
            switch outcome {
            case .started:
                try? ledger.confirm(lead: lead.id, n: n, runtime: id)
                return json ? emit(["id": id, "helper": n], json: true) : id
            case .neverStarted:
                try? ledger.release(lead: lead.id, n: n)
                throw error
            case .unknown:
                throw Failure(code: .failed, message: "\(error) · helper \(id) may have started; its slot stays counted (check `roof session list`)")
            }
        }
    }

    static func start(_ rest: [String], json: Bool) throws -> String {
        guard let dash = rest.firstIndex(of: "--"), dash + 1 < rest.count else {
            throw Failure(code: .usage, message: "run [--label L] [--cwd D] [--kind hermes] -- <argv>")
        }
        let opts = Array(rest[..<dash]), argv = Array(rest[(dash + 1)...])
        let env0 = ProcessInfo.processInfo.environment
        let caller = env0["ONEROOF_SESSION"]
        let label = value(opts, "--label") ?? (argv.first.map { ($0 as NSString).lastPathComponent } ?? "run")
        let cwd = value(opts, "--cwd") ?? FileManager.default.currentDirectoryPath
        let taken = Set(try list().compactMap { $0["id"] as? String })
        let id = try value(opts, "--id").map { v -> String in
            guard Paths.validId(v) else { throw Failure(code: .usage, message: "bad id \(v)") }
            guard !taken.contains(v) else { throw Failure(code: .failed, message: "\(v) is already a session") }
            return v
        } ?? freshId(base: [caller, label].compactMap { $0 }.joined(separator: "-"), taken: taken)
        // The child's environment: this one, without this session's markers; roofd's holder sets its own.
        var env = env0.filter { !$0.key.hasPrefix("ONEROOF_") }
        if let caller { env["ONEROOF_PARENT"] = caller }
        // ONR-151: the lead's thread, the turn it starts in, its own run and its parent's run (LangSmith naming).
        for (k, v) in TraceEnv.child(parentEnv: env0, childId: id, turns: { TraceTurns.load(thread: $0) }) { env[k] = v }
        if env["TERM"] == nil || env["TERM"] == "dumb" { env["TERM"] = "xterm-256color" }
        var params: [String: Any] = ["id": id, "label": label, "cwd": cwd, "argv": argv, "env": env, "cols": 120, "rows": 40]
        // ONR-HERMES-POC: `--kind hermes` starts a session whose own process owns the terminal (`roof hermes`).
        if let k = value(opts, "--kind") {
            guard let kind = AgentKind(rawValue: k), kind.ownsTerminal else { throw Failure(code: .usage, message: "--kind takes hermes") }
            params["kind"] = kind.rawValue
        }
        let info = try call("create", params)
        return json ? emit(info, json: true) : id
    }

    static func wait(_ rest: [String], json: Bool) throws -> String {
        guard let target = rest.first, !target.hasPrefix("--") else {
            throw Failure(code: .usage, message: "wait <s> --for-text RE | --for-port | --for-idle | --for-exit [--timeout SEC]")
        }
        let id = try resolve(target)
        let timeout = Double(value(rest, "--timeout") ?? "") ?? 300
        let deadline = Date().addingTimeInterval(timeout)
        let re = try value(rest, "--for-text").map { p -> NSRegularExpression in
            do { return try NSRegularExpression(pattern: p) } catch { throw Failure(code: .usage, message: "bad pattern \(p)") }
        }
        let forPort = rest.contains("--for-port"), forIdle = rest.contains("--for-idle"), forExit = rest.contains("--for-exit")
        guard [re != nil, forPort, forIdle, forExit].filter({ $0 }).count == 1 else {
            throw Failure(code: .usage, message: "wait: give exactly one of --for-text, --for-port, --for-idle, --for-exit")
        }
        while true {
            let info: [String: Any]
            do { info = try call("info", ["id": id]) } catch let f as Failure where f.code == .notFound {
                if forExit { return json ? emit(["id": id, "exited": true], json: true) : "exited" }
                throw f
            }
            if let re {
                let text = try call("read", ["id": id, "lines": 200])["text"] as? String ?? ""
                let ns = text as NSString
                if let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
                    let hit = ns.substring(with: m.range)
                    return json ? emit(["id": id, "match": hit], json: true) : hit
                }
            } else if forPort {
                if let pid = info["pid"] as? Int, pid > 0, let port = listeningPorts(under: Int32(pid)).first {
                    return json ? emit(["id": id, "port": port, "url": "http://localhost:\(port)"], json: true) : "\(port)"
                }
            } else if forIdle {
                if idle(info) { return json ? emit(["id": id, "status": info["status"] ?? "idle"], json: true) : "idle" }
            } else if forExit {
                if info["exited"] != nil {
                    let code = info["code"] as? Int
                    return json ? emit(["id": id, "exited": true, "code": code as Any], json: true) : "exited \(code.map(String.init) ?? "")"
                }
            }
            if info["exited"] != nil && !forExit {
                throw Failure(code: .failed, message: "\(id) exited before that happened")
            }
            guard Date() < deadline else { throw Failure(code: .timeout, message: "timed out after \(Int(timeout)) s") }
            usleep(250_000)
        }
    }

    /// Idle: an agent (or a reporting program) says idle or done; a plain shell has had no output for 2 s.
    static func idle(_ info: [String: Any]) -> Bool {
        let status = info["status"] as? String ?? "unknown"
        if info["agent"] != nil || info["program"] != nil {
            return (info["ready"] as? Bool ?? false || info["program"] != nil) && (status == "idle" || status == "done")
        }
        guard let active = info["active"] as? Double else { return false }
        return Date().timeIntervalSince1970 - active >= 2
    }

    // MARK: events (LAB-2923)

    /// Follow `events.jsonl` (from now, or `--since` seconds back), filtered by session and kind prefix. Ends after
    /// `--count` matching events or `--timeout` seconds (124 if a count was asked for and not reached).
    static func events(_ rest: [String], json: Bool) throws -> String {
        let session = value(rest, "--session").map { s in (try? resolve(s)) ?? s }
        let kind = value(rest, "--kind")
        let count = Int(value(rest, "--count") ?? "")
        let timeout = Double(value(rest, "--timeout") ?? "")
        let since = Double(value(rest, "--since") ?? "")
        let start = Date()
        let path = Events.path
        if !FileManager.default.fileExists(atPath: path) {
            FileManager.default.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        var offset: UInt64 = 0
        if since == nil, let a = try? FileManager.default.attributesOfItem(atPath: path), let n = a[.size] as? Int { offset = UInt64(n) }
        let after = since.map { start.timeIntervalSince1970 - $0 } ?? 0
        var seen = 0, lastTouch = Date.distantPast, partial = Data()
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        while true {
            if Date().timeIntervalSince(lastTouch) >= 5 {
                lastTouch = Date()
                FileManager.default.createFile(atPath: Events.watchPath, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            if let h = FileHandle(forReadingAtPath: path) {
                let size = h.seekToEndOfFile()
                if size < offset { offset = 0; partial = Data() }     // trimmed: start over on the new file
                h.seek(toFileOffset: offset)
                let d = h.readDataToEndOfFile()
                try? h.close()
                offset += UInt64(d.count)
                partial.append(d)
                while let nl = partial.firstIndex(of: 0x0A) {
                    let line = partial.subdata(in: partial.startIndex..<nl)
                    partial = partial.subdata(in: partial.index(after: nl)..<partial.endIndex)
                    guard let o = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                          (o["at"] as? Double ?? 0) >= after else { continue }
                    if let session, o["session"] as? String != session { continue }
                    if let kind, !((o["kind"] as? String ?? "").hasPrefix(kind)) { continue }
                    if json {
                        FileHandle.standardOutput.write(line + Data([0x0A]))
                    } else {
                        let at = Date(timeIntervalSince1970: o["at"] as? Double ?? 0)
                        let rest = o.filter { !["at", "kind", "session"].contains($0.key) }
                            .sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
                        print("\(df.string(from: at))  \(o["session"] ?? "")  \(o["kind"] ?? "")  \(rest)")
                        fflush(stdout)
                    }
                    seen += 1
                    if let count, seen >= count { return "" }
                }
            }
            if let timeout, Date().timeIntervalSince(start) >= timeout {
                if count != nil { throw Failure(code: .timeout, message: "timed out after \(Int(timeout)) s (\(seen) event\(seen == 1 ? "" : "s"))") }
                return ""
            }
            usleep(200_000)
        }
    }

    // MARK: api (LAB-2925)

    static func api(_ rest: [String], json: Bool) throws -> String {
        switch rest.first {
        case "list", nil:
            if json { return emit(["methods": ApiSchemas.all.map { ["name": $0.name, "kind": $0.kind, "summary": $0.summary] }], json: true) }
            return ApiSchemas.all.map { "\($0.name)\t\($0.kind)\t\($0.summary)" }.joined(separator: "\n")
        case "describe":
            guard rest.count > 1, let e = ApiSchemas.entry(rest[1]) else {
                throw Failure(code: .notFound, message: "no method \(rest.count > 1 ? rest[1] : "") (roof api list)")
            }
            return emit(ApiSchemas.json(e), json: true)
        case "call":
            guard rest.count > 1, let e = ApiSchemas.entry(rest[1]), e.kind == "method" else {
                throw Failure(code: .usage, message: "call <method> [JSON | @file | -]: a roofd.sock method (roof api list)")
            }
            var params: [String: Any] = [:]
            if rest.count > 2 {
                let raw: Data
                switch rest[2] {
                case "-": raw = FileHandle.standardInput.readDataToEndOfFile()
                case let f where f.hasPrefix("@"):
                    guard let d = FileManager.default.contents(atPath: String(f.dropFirst())) else { throw Failure(code: .usage, message: "cannot read \(f)") }
                    raw = d
                default: raw = Data(rest[2].utf8)
                }
                guard let o = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] else {
                    throw Failure(code: .usage, message: "params must be a JSON object")
                }
                params = o
            }
            if e.writes, ProcessInfo.processInfo.environment["ONEROOF_SESSION"].map({ !$0.isEmpty }) == true {
                // Inside a session: writes only to its own tree; the app's own methods never.
                if ["upgrade", "scheduler", "issueDone", "openDone"].contains(e.name) {
                    throw Failure(code: .denied, message: "\(e.name) is One Roof's own; not callable from a session")
                }
                if let target = params["id"] as? String, e.name != "create" { try mayChange(target) }
            }
            return emit(try call(e.name, params), json: true)
        default:
            throw Failure(code: .usage, message: "api list | describe <name> | call <method> [JSON | @file | -]")
        }
    }

    // MARK: Who may change what

    /// Outside One Roof: yes. Inside: the session itself, or one it started (following `parent` up to 8 steps).
    static func mayChange(_ target: String) throws {
        guard let caller = ProcessInfo.processInfo.environment["ONEROOF_SESSION"], !caller.isEmpty else { return }
        var id: String? = target
        for _ in 0..<8 {
            guard let current = id else { break }
            if current == caller { return }
            id = (try? call("info", ["id": current]))?["parent"] as? String
        }
        throw Failure(code: .denied, message: "\(target) is not this session's and was not started by it; ask the owner to do it")
    }

    // MARK: Helpers

    static func call(_ method: String, _ params: [String: Any] = [:]) throws -> [String: Any] {
        do {
            return try Sock.request(Paths.control, ["method": method, "params": params], timeout: 10)
        } catch let e as RoofdError {
            let m = e.description
            if m.contains("roofd not running") { throw Failure(code: .unreachable, message: m) }
            if m.contains("session not running") || m.contains("bad id") { throw Failure(code: .notFound, message: m) }
            throw Failure(code: .failed, message: m)
        }
    }

    static func list() throws -> [[String: Any]] { try call("list")["sessions"] as? [[String: Any]] ?? [] }

    /// An id, a label (when only one session has it), or "self".
    static func resolve(_ s: String) throws -> String {
        if s == "self" || s == "." {
            guard let me = ProcessInfo.processInfo.environment["ONEROOF_SESSION"], !me.isEmpty else {
                throw Failure(code: .usage, message: "self: not inside a One Roof session")
            }
            return me
        }
        let all = try list()
        if all.contains(where: { $0["id"] as? String == s }) { return s }
        let byLabel = all.filter { $0["label"] as? String == s }.compactMap { $0["id"] as? String }
        if byLabel.count == 1 { return byLabel[0] }
        if byLabel.count > 1 { throw Failure(code: .notFound, message: "\(s) names \(byLabel.count) sessions: \(byLabel.joined(separator: ", "))") }
        throw Failure(code: .notFound, message: "no session \(s)")
    }

    static func freshId(base: String, taken: Set<String>) -> String {
        var b = String(base.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "-" }.prefix(34))
        if b.isEmpty { b = "run" }
        if !taken.contains(b) { return b }
        for n in 2...999 where !taken.contains("\(b)-\(n)") { return "\(b)-\(n)" }
        return b + "-" + String(UUID().uuidString.prefix(4))
    }

    static func one(_ rest: [String], _ usage: String) throws -> String {
        guard let s = rest.first, !s.hasPrefix("--") else { throw Failure(code: .usage, message: usage) }
        return s
    }

    static func value(_ args: [String], _ flag: String) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    @discardableResult
    static func emit(_ o: Any, json: Bool) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let s = String(data: d, encoding: .utf8) else { return "" }
        return s
    }

    /// TCP ports a process or any of its descendants listens on (lsof), lowest first.
    static func listeningPorts(under root: Int32) -> [Int] {
        var pids: Set<Int32> = [root]
        if let out = shell("/bin/ps", ["-axo", "pid=,ppid="]) {
            var children: [Int32: [Int32]] = [:]
            for line in out.split(separator: "\n") {
                let f = line.split(separator: " ").compactMap { Int32($0) }
                if f.count == 2 { children[f[1], default: []].append(f[0]) }
            }
            var queue = [root]
            while let p = queue.popLast() { for c in children[p] ?? [] where !pids.contains(c) { pids.insert(c); queue.append(c) } }
        }
        guard let out = shell("/usr/sbin/lsof", ["-nP", "-a", "-iTCP", "-sTCP:LISTEN", "-p", pids.map(String.init).joined(separator: ",")])
        else { return [] }
        var ports = Set<Int>()
        for line in out.split(separator: "\n") {
            guard let r = line.range(of: #":(\d+) \(LISTEN\)"#, options: .regularExpression) else { continue }
            let digits = line[r].dropFirst().prefix { $0.isNumber }
            if let p = Int(digits) { ports.insert(p) }
        }
        return ports.sorted()
    }

    static func shell(_ path: String, _ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let d = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: d, encoding: .utf8)
    }
}
