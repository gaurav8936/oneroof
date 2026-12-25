import Darwin
import Foundation

/// Sessions on roofd, One Roof's own session manager (LAB-ROOFD, T14). Talks to the daemon's control socket
/// (newline-delimited JSON, one request per connection); a terminal surface shows a session by running
/// `roofd attach <id>`. Agent and status come from roofd's status engine (LAB-14).
public final class RoofdRuntime: SessionRuntime, @unchecked Sendable {
    public let kind = RuntimeKind.roofd
    public var expectedProtocol: Int? { 1 }

    public let roofdPath: String
    public let dir: String
    /// Ghostty's resources (terminfo, shell integration) inside the app bundle, when present.
    let ghosttyResources: String?
    let terminfo: String?

    public init(roofdPath: String? = nil, dir: String? = nil, resources: URL? = Bundle.main.resourceURL) {
        self.roofdPath = roofdPath ?? RoofdRuntime.findRoofd()
        self.dir = dir ?? ProcessInfo.processInfo.environment["ROOFD_DIR"]
            ?? (NSHomeDirectory() as NSString).appendingPathComponent("Library/Application Support/One Roof/roofd")
        let g = resources?.appendingPathComponent("ghostty").path
        ghosttyResources = g.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }
        let t = resources?.appendingPathComponent("terminfo").path
        terminfo = t.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }
    }

    /// ONEROOF_ROOFD, else next to the app's own binary (Contents/MacOS/roofd), else on PATH.
    public static func findRoofd() -> String {
        if let p = ProcessInfo.processInfo.environment["ONEROOF_ROOFD"], FileManager.default.isExecutableFile(atPath: p) { return p }
        if let exe = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("roofd").path,
           FileManager.default.isExecutableFile(atPath: exe) { return exe }
        return "roofd"
    }

    // MARK: Transport

    @discardableResult
    func call(_ method: String, _ params: [String: Any] = [:], timeout: Int = 10) throws -> [String: Any] {
        let path = dir + "/roofd.sock"
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw RuntimeError.failed("socket() failed") }
        defer { Darwin.close(fd) }
        var tv = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { throw RuntimeError.failed("roofd socket path too long") }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (i, b) in bytes.enumerated() { raw[i] = b }
            raw[bytes.count] = 0
        }
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard rc == 0 else { throw RuntimeError.failed("roofd is not running") }
        var data = try JSONSerialization.data(withJSONObject: ["method": method, "params": params])
        data.append(0x0A)
        let ok = data.withUnsafeBytes { raw -> Bool in
            var off = 0
            while off < raw.count {
                let n = write(fd, raw.baseAddress!.advanced(by: off), raw.count - off)
                if n <= 0 { return false }
                off += n
            }
            return true
        }
        guard ok else { throw RuntimeError.failed("roofd write failed") }
        var reply = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n <= 0 { break }
            reply.append(chunk, count: n)
            if chunk[n - 1] == 0x0A { break }
        }
        guard let obj = (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any] else {
            throw RuntimeError.failed("roofd reply not understood (\(method))")
        }
        if let e = obj["error"] as? String { throw RuntimeError.failed("roofd: \(e)") }
        return obj
    }

    // MARK: Lifecycle

    /// One Roof starts roofd itself, so "not answering" is only red if it cannot be started (the foundations check
    /// can run before the app's own start has finished).
    public func health() -> RuntimeHealth {
        if (try? call("hello", timeout: 2)) == nil { try? ensureRunning() }
        guard let r = try? call("hello", timeout: 2) else {
            return RuntimeHealth(level: .fail, detail: "roofd not running (\(dir))", fix: "\(roofdPath) daemon")
        }
        let proto = r["proto"] as? Int ?? 0
        let v = "running · \(r["version"] as? String ?? "?") · protocol \(proto) · \(r["sessions"] as? Int ?? 0) sessions"
        return RuntimeHealth(level: proto == 1 ? .ok : .warn, detail: v)
    }

    /// launchd runs the daemon (SMAppService registered and enabled): the app never starts it, launchd restarts it.
    public var managedByLaunchd = false

    /// The build of the roofd binary this app ships (its modification time), to spot an older running daemon.
    public var bundledBuild: Double? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: roofdPath)
        return (attrs?[.modificationDate] as? Date).map { $0.timeIntervalSince1970.rounded() }
    }

    /// Make sure the right roofd answers: start it if nothing does, and replace an older daemon after an app update
    /// (it exits; launchd or the app starts the new binary). Sessions live in their holders and keep running (Q8).
    public func ensureRunning() throws {
        if let hello = try? call("hello", timeout: 2) {
            // The background item is on but the app started this daemon (before launchd had it): hand over to
            // launchd's copy, which is waiting for the lock. Sessions live in their holders and do not notice.
            if managedByLaunchd, hello["launchd"] as? Bool == false {
                _ = try? call("upgrade", timeout: 2)
                for _ in 0..<40 {
                    usleep(100_000)
                    if let h = try? call("hello", timeout: 1), h["launchd"] as? Bool == true { return }
                }
                try startDaemon()   // launchd did not take over: keep a daemon running regardless
                return
            }
            guard let want = bundledBuild, let have = hello["build"] as? Double, have < want else { return }
            _ = try? call("upgrade", timeout: 2)
            usleep(400_000)
            if !managedByLaunchd { try startDaemon() }
            for _ in 0..<60 {
                if let h = try? call("hello", timeout: 1), (h["build"] as? Double ?? 0) >= want { return }
                usleep(100_000)
            }
            // launchd did not bring the new binary up (e.g. it refused a changed signature): never leave the sessions
            // without a daemon; the next check hands over to launchd once it can run it.
            try startDaemon()
        }
        if managedByLaunchd {
            for _ in 0..<40 {
                if (try? call("hello", timeout: 1)) != nil { return }
                usleep(100_000)
            }
            // launchd did not bring it up (the background item may be off in Login Items): start it ourselves.
        }
        try startDaemon()
    }

    /// Start `roofd daemon` detached (own session, account variables stripped) and wait until it answers.
    func startDaemon() throws {
        if (try? call("hello", timeout: 1)) != nil { return }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        var all = sigset_t(), none = sigset_t()
        sigfillset(&all); sigemptyset(&none)
        posix_spawnattr_setsigdefault(&attr, &all)    // children start with default signal handling
        posix_spawnattr_setsigmask(&attr, &none)
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        for fd: Int32 in [0, 1, 2] { posix_spawn_file_actions_addopen(&actions, fd, "/dev/null", fd == 0 ? O_RDONLY : O_WRONLY, 0) }
        var env = HostedPreparation.safeEnvironment([:])
        for k in AccountResolver.accountVariables { env.removeValue(forKey: k) }   // never leak an account into sessions
        for k in env.keys where RoofdRuntime.appTestVariable(k) { env.removeValue(forKey: k) }
        env["ROOFD_DIR"] = dir
        env.removeValue(forKey: "XPC_SERVICE_NAME")       // only launchd's copy carries the job label
        let args: [String] = [roofdPath, "daemon"]
        var argv: [UnsafeMutablePointer<CChar>?] = args.map { s -> UnsafeMutablePointer<CChar>? in strdup(s) }
        argv.append(nil)
        var envp: [UnsafeMutablePointer<CChar>?] = env.map { s -> UnsafeMutablePointer<CChar>? in strdup("\(s.key)=\(s.value)") }
        envp.append(nil)
        defer { (argv + envp).forEach { free($0) } }
        var pid: pid_t = 0
        let rc = posix_spawn(&pid, roofdPath, &actions, &attr, argv, envp)
        guard rc == 0 else { throw RuntimeError.failed("could not start roofd at \(roofdPath): \(String(cString: strerror(rc)))") }
        for _ in 0..<40 {
            if (try? call("hello", timeout: 1)) != nil { return }
            usleep(50_000)
        }
        throw RuntimeError.failed("roofd did not start")
    }

    // MARK: Snapshot

    public func snapshot() throws -> RuntimeSnapshot {
        let r = try call("list")
        let list = r["sessions"] as? [[String: Any]] ?? []
        var sessions: [RuntimeSessionState] = []
        for s in list { if let st = Self.sessionState(s) { sessions.append(st) } }
        return RuntimeSnapshot(version: r["version"] as? String ?? "roofd", protocolVersion: r["proto"] as? Int ?? 1,
                               sessions: sessions.filter(\.isAgent) + sessions.filter { !$0.isAgent })
    }

    /// One entry of roofd's `list` as a session state; nil for an exited session.
    static func sessionState(_ s: [String: Any]) -> RuntimeSessionState? {
        guard let id = s["id"] as? String, s["exited"] == nil else { return nil }
        let title = (s["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let cwd = (s["pwd"] as? String).flatMap { RoofdRuntime.pathFromOSC7($0) } ?? s["cwd"] as? String
        let active = (s["active"] as? Double).map { Date(timeIntervalSince1970: $0) }
        let pid = (s["pid"] as? Int).flatMap { $0 > 0 ? Int32($0) : nil }
        let warning = s["memoryWarning"] as? Bool ?? false
        let requests = (s["issues"] as? [[String: Any]] ?? []).compactMap(IssueRequest.init(json:))
        // roofd's status engine (LAB-14) names the foreground agent and its status; no agent = a plain shell.
        if let agent = s["agent"] as? String {
            var st = RuntimeSessionState(
                id: id, isAgent: true, agentName: agent, status: RuntimeStatus(s["status"] as? String),
                ready: s["ready"] as? Bool ?? false, title: title, cwd: cwd, pane: id, seq: s["seq"] as? Int,
                workPath: (s["work"] as? String).flatMap { $0.isEmpty ? nil : $0 }, activeAt: active, pid: pid, memoryWarning: warning,
                issueRequests: requests)
            st.question = (s["question"] as? String).flatMap { $0.isEmpty ? nil : $0 }   // LAB-1606
            st.attached = s["attached"] as? Bool ?? false   // LAB-2311
            st.label = (s["label"] as? String).flatMap { $0.isEmpty ? nil : $0 }   // LAB-2443
            st.program = (s["program"] as? [String: Any]).flatMap(ProgramStatusRecord.init(json:))   // LAB-2922
            st.parent = (s["parent"] as? String).flatMap { $0.isEmpty ? nil : $0 }   // LAB-2920
            st.openRequests = (s["open"] as? [[String: Any]] ?? []).compactMap(OpenRequest.init(json:))   // LAB-2926
            st.asks = (s["asks"] as? [[String: Any]] ?? []).compactMap(AskRequest.init(json:))   // ONR-16 / ONR-20
            return st
        } else {
            // LAB-2922: a plain shell has no status, unless the program in it reports one (OSC 7501: a build, a deploy).
            let program = (s["program"] as? [String: Any]).flatMap(ProgramStatusRecord.init(json:))
            var st = RuntimeSessionState(
                id: id, isAgent: false, status: program == nil ? .unknown : RuntimeStatus(s["status"] as? String), ready: true, title: title, cwd: cwd, pane: id,
                seq: s["seq"] as? Int, workPath: cwd, activeAt: active, pid: pid, memoryWarning: warning,
                issueRequests: requests)
            st.attached = s["attached"] as? Bool ?? false   // LAB-2311
            st.label = (s["label"] as? String).flatMap { $0.isEmpty ? nil : $0 }   // LAB-2443
            st.program = program
            st.parent = (s["parent"] as? String).flatMap { $0.isEmpty ? nil : $0 }   // LAB-2920
            st.openRequests = (s["open"] as? [[String: Any]] ?? []).compactMap(OpenRequest.init(json:))   // LAB-2926
            st.asks = (s["asks"] as? [[String: Any]] ?? []).compactMap(AskRequest.init(json:))   // ONR-16 / ONR-20
            return st
        }
    }

    /// The daemon's pid, from `hello` (Resources, LAB-493); nil when it does not answer.
    public func daemonPid() -> Int32? {
        (try? call("hello", timeout: 2))?["pid"].flatMap { $0 as? Int }.map { Int32($0) }
    }

    static func processName(_ pid: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &buf, UInt32(buf.count)) > 0 else { return nil }
        return String(cString: buf)
    }

    static func pathFromOSC7(_ s: String) -> String? {
        guard s.hasPrefix("file://"), let u = URL(string: s) else { return s.hasPrefix("/") ? s : nil }
        return u.path.isEmpty ? nil : u.path
    }

    // MARK: Start

    /// The environment a session starts with: the app's own minus account variables, plus Ghostty's terminal type and
    /// shell integration (prompt marks, cwd, title), plus the launch's own variables (account, etc.).
    static func inheritedAgentMarker(_ k: String) -> Bool {
        k == "CLAUDECODE" || k == "CLAUDE_PID" || k == "CLAUDE_EFFORT" || k.hasPrefix("CLAUDE_CODE_") || k == "CODEX_SANDBOX" || k.hasPrefix("CODEX_THREAD") || k == "AI_AGENT"
    }

    /// LAB-255: a self-test run's own variables (ONEROOF_SELFTEST_*, ONEROOF_STORE, ONEROOF_BUNDLE_OUT) reached the
    /// sessions it started: an agent there that opened One Roof got a self-test app on a scratch store that quit.
    /// LAB-529: what each session's holder sets for its own session. One Roof opened from a terminal inside a session
    /// carries that session's values; passed on, they came first and won, so agents called that session's (older) roofd.
    static let holderVariables = ["ONEROOF_SESSION", "ONEROOF_ROOFD", "ONEROOF_ROOFD_BIN"]

    static func appTestVariable(_ k: String) -> Bool {
        k.hasPrefix("ONEROOF_SELFTEST_") || k == "ONEROOF_STORE" || k == "ONEROOF_BUNDLE_OUT"
    }

    /// LAB-224: agents' tool calls run without the login shell's setup, so `python3` can be the python.org build whose
    /// certificate file is missing until its "Install Certificates" step runs: HTTPS then fails with
    /// CERTIFICATE_VERIFY_FAILED. With no SSL_CERT_FILE of the owner's own, point it at the macOS bundle.
    static func addCertificateDefault(_ env: inout [String: String], bundle: String = "/etc/ssl/cert.pem") {
        guard env["SSL_CERT_FILE"] == nil, FileManager.default.fileExists(atPath: bundle) else { return }
        env["SSL_CERT_FILE"] = bundle
    }

    /// LAB-1550: Claude Code draws either "classic" (into the terminal's history, reprinting the whole conversation on
    /// every width change: copies pile up and tables break) or "fullscreen" (its own screen, redrawn cleanly at any width).
    /// It picks per launch from its own settings and rollouts; One Roof asks for fullscreen every time.
    static func addRendererDefault(_ env: inout [String: String], agent: AgentKind) {
        guard agent == .claude, env["CLAUDE_CODE_NO_FLICKER"] == nil else { return }
        env["CLAUDE_CODE_NO_FLICKER"] = "1"
    }

    func environment(_ spec: LaunchSpec) -> [String: String] {
        var env = spec.agent.isHosted ? HostedPreparation.safeEnvironment([:]) : ProcessInfo.processInfo.environment
        for k in AccountResolver.accountVariables { env.removeValue(forKey: k) }
        for k in ["GHOSTTY_BIN_DIR", "TERM_PROGRAM", "TERM_PROGRAM_VERSION", "TERM_SESSION_ID", "ROOFD_DIR"] + RoofdRuntime.holderVariables {
            env.removeValue(forKey: k)
        }
        // Markers of an agent session the app itself was started from (One Roof opened from a terminal inside Claude
        // Code): a session must start fresh, not as that agent's child (Claude turned transcript saving off).
        for k in env.keys where RoofdRuntime.inheritedAgentMarker(k) || RoofdRuntime.appTestVariable(k) { env.removeValue(forKey: k) }
        RoofdRuntime.addCertificateDefault(&env)
        env["COLORTERM"] = "truecolor"
        if let terminfo {
            env["TERM"] = "xterm-ghostty"
            env["TERMINFO"] = terminfo
        } else {
            env["TERM"] = "xterm-256color"
        }
        if let res = ghosttyResources {
            env["GHOSTTY_RESOURCES_DIR"] = res
            env["GHOSTTY_SHELL_FEATURES"] = "cursor:blink,path,title"
            // zsh: Ghostty's own injection (ZDOTDIR trick), restoring the owner's ZDOTDIR inside.
            if let z = env["ZDOTDIR"] { env["GHOSTTY_ZSH_ZDOTDIR"] = z }
            env["ZDOTDIR"] = res + "/shell-integration/zsh"
        }
        RoofdRuntime.addRendererDefault(&env, agent: spec.agent)
        for (k, v) in spec.env where !spec.agent.isHosted || k == "PYTHONPATH" { env[k] = v }
        return env
    }

    /// Q2: an agent starts through the owner's login shell and leaves a shell behind when it exits.
    func argv(_ spec: LaunchSpec) -> [String] {
        if spec.agent.isHosted { return [spec.executableOverride ?? "/usr/bin/false"] + spec.args }
        let shell = "/bin/zsh"
        guard spec.agent.isAgent else { return [shell, "-l", "-i"] }
        let cmd = ([spec.agent.cliName] + spec.args).map(RoofdRuntime.shellQuote).joined(separator: " ")
        return [shell, "-l", "-i", "-c", "\(cmd); exec \(shell) -l -i"]
    }

    static func shellQuote(_ s: String) -> String {
        if !s.isEmpty, s.allSatisfy({ $0.isLetter || $0.isNumber || "-_./=:@%+,".contains($0) }) { return s }
        return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public func start(_ spec: LaunchSpec) throws -> RuntimeSessionRef {
        try ensureRunning()
        let live = (try? call("list")["sessions"] as? [[String: Any]]) ?? []
        let plan = RoofdRuntime.launchPlan(spec, list: live)
        if plan.adopt { return RuntimeSessionRef(id: spec.id, adopted: true) }
        // LAB-2311: a relaunch closes the row's old session first (its holder and `exec zsh` were orphaned before).
        if let old = plan.close { _ = try? call("close", ["id": old]) }
        let name = plan.name
        var params: [String: Any] = ["id": name, "label": spec.label, "cwd": spec.cwd, "env": environment(spec),
                                     "argv": argv(spec), "cols": 120, "rows": 40, "kind": spec.agent.rawValue]
        if let opening = spec.opening { params["opening"] = opening }
        _ = try call("create", params)
        if let cmd = spec.command {
            DispatchQueue.global().asyncAfter(deadline: .now() + 1.2) { [weak self] in
                _ = try? self?.call("input", ["id": name, "text": cmd, "submit": true])
            }
        }
        return RuntimeSessionRef(id: name)
    }

    /// What a launch does, from roofd's `list`: link an earlier launch's agent (`adopt`), close the session it replaces
    /// (LAB-2311, a relaunch), and the name it takes (`id`, else `id-2`, `-3` … while a name is taken, an exited holder
    /// still winding down included: roofd's `create` would return that one).
    static func launchPlan(_ spec: LaunchSpec, list: [[String: Any]]) -> (adopt: Bool, close: RuntimeID?, name: RuntimeID) {
        let alive = Set(list.compactMap { s -> String? in s["exited"] == nil ? s["id"] as? String : nil })
        let all = Set(list.compactMap { $0["id"] as? String })
        // An earlier launch that reported an error but started: link it instead of starting a second.
        if spec.adoptOrphan, alive.contains(spec.id), !spec.claimed.contains(spec.id) { return (true, nil, spec.id) }
        let close = spec.replaces.flatMap { all.contains($0) && !spec.claimed.contains($0) ? $0 : nil }
        var name = spec.id
        var n = 1
        while all.contains(name) { n += 1; name = "\(spec.id)-\(n)" }
        return (false, close, name)
    }

    // MARK: Session I/O (pane = session id)

    public func close(_ id: RuntimeID, group: String?) throws { try call("close", ["id": id]) }

    /// Answer an agent's issue request (LAB-518): roofd drops it from the session's list and the waiting
    /// `roofd issue` prints the result.
    /// LAB-2926: the app showed a `roof-open` address; `roof-open` stops waiting.
    /// ONR-16 / ONR-20: the owner's answer to a card (allow_once or deny); `by` is where it was answered.
    public func askDone(_ id: RuntimeID, seq: Int, allow: Bool, by: String = "mac") throws {
        try call("askDone", ["id": id, "seq": seq, "answer": allow ? "allow_once" : "deny", "by": by])
    }

    public func openDone(_ id: RuntimeID, seq: Int) throws {
        try call("openDone", ["id": id, "seq": seq])
    }

    public func issueDone(_ id: RuntimeID, seq: Int, error: String?) throws {
        try call("issueDone", ["id": id, "seq": seq, "error": error ?? ""])
    }

    /// Type the text, then press Enter separately, so a TUI sees a submit and not a newline inside a paste.
    /// ONR-19: Codex gets one bracketed paste, and Enter waits until the CLI has taken in the text (longer for long text).
    public func submit(_ id: RuntimeID, text: String) throws {
        let agent = ((try? call("info", ["id": id]))?["agent"] as? String).flatMap(AgentKind.init(rawValue:))
        let bytes = agent.map { AgentTyping.payload(text, agent: $0) } ?? Array(text.utf8)
        try call("input", ["id": id, "bytes_b64": Data(bytes).base64EncodedString()])
        usleep(useconds_t(AgentTyping.enterDelay(bytes: bytes.count) * 1_000_000))
        // ONR-149 review R3 #4: the text is in; only Enter failed. Say so, so a retry presses Enter, not pastes again.
        do { try call("input", ["id": id, "text": "\r"]) } catch { throw SubmitEnterNotSent(underlying: "\(error)") }
    }

    public func type(pane: String, text: String) throws { try call("input", ["id": pane, "text": text]) }

    public func keys(pane: String, _ keys: [RuntimeKey]) throws {
        let text = keys.map { k -> String in
            switch k { case .escape: return "\u{1b}"; case .enter: return "\r"; case .ctrlC: return "\u{03}" }
        }.joined()
        try call("input", ["id": pane, "text": text])
    }

    public func read(pane: String, lines: Int) throws -> String {
        try call("read", ["id": pane, "lines": lines])["text"] as? String ?? ""
    }

    public func processes(pane: String) throws -> RuntimeProcesses {
        let info = try call("info", ["id": pane])
        let shell = (info["pid"] as? Int).map { Int32($0) }
        guard let pg = info["pgid"] as? Int, pg > 0 else { return RuntimeProcesses(shellPid: shell) }
        var pids = [Int32](repeating: 0, count: 256)
        let n = proc_listpgrppids(pid_t(pg), &pids, Int32(pids.count * MemoryLayout<Int32>.size))
        let fg = pids.prefix(max(0, Int(n))).filter { $0 > 0 }.map { pid in
            RuntimeProcesses.Proc(pid: pid, name: RoofdRuntime.processName(pid), argv: ProcessProbe.args(pid: pid)?.argv ?? [])
        }
        return RuntimeProcesses(shellPid: shell, foreground: fg)
    }

    /// Settings › Allow scheduled runs: roofd fires Tonight / Nightly from the store, with the app open or closed.
    public func configureScheduler(enabled: Bool, store: String, projects: String, shared: String?) {
        var p: [String: Any] = ["enabled": enabled, "store": store, "projects": projects]
        if let shared { p["shared"] = shared }
        _ = try? call("scheduler", p, timeout: 3)
    }

    public func markSeen(_ id: RuntimeID) { _ = try? call("seen", ["id": id], timeout: 2) }

    public func attachCommand(_ id: RuntimeID) -> String {
        "env ROOFD_DIR=\(RoofdRuntime.shellQuote(dir)) \(RoofdRuntime.shellQuote(roofdPath)) attach \(id)"
    }
}
