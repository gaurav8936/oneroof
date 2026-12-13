import Foundation

/// Facts about the workspace layout: <projects>/<domain>/<repo>, the shared folder, workstream ids, account homes.
/// The projects folder is a setting (Settings › Foundations): the app calls `configure(root:shared:)` at launch and
/// whenever the settings change, so every call site reads the folder in use.
public enum Workspace {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var configuredRoot: String?
    nonisolated(unsafe) private static var configuredShared: String?

    /// The projects folder in use (see `resolveProjects`). Before `configure` runs: ~/Projects if it exists, else home.
    public static var projectsRoot: String {
        lock.lock(); defer { lock.unlock() }
        return configuredRoot ?? defaultProjectsRoot()
    }

    /// The shared rules-and-docs folder in use (see `resolveShared`). It may not exist; callers check.
    public static var sharedRoot: String {
        lock.lock(); let r = configuredRoot, s = configuredShared; lock.unlock()
        return s ?? resolveShared(setting: "", projects: r ?? defaultProjectsRoot(), environment: [:])
    }

    /// Point every call site at a projects folder (and, optionally, a shared folder).
    public static func configure(root: String, shared: String? = nil) {
        lock.lock(); defer { lock.unlock() }
        configuredRoot = (expand(root) as NSString).standardizingPath
        configuredShared = shared.map { (expand($0) as NSString).standardizingPath }
    }

    /// ~/Projects when that folder exists, else the home folder.
    public static func defaultProjectsRoot(home: String = NSHomeDirectory()) -> String {
        let p = (home as NSString).appendingPathComponent("Projects")
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: p, isDirectory: &dir) && dir.boolValue ? p : home
    }

    /// `ONEROOF_PROJECTS` wins, then the Settings value, then `defaultProjectsRoot`. "" in Settings means the default.
    public static func resolveProjects(setting: String, environment: [String: String] = ProcessInfo.processInfo.environment,
                                       home: String = NSHomeDirectory()) -> String {
        if let e = environment["ONEROOF_PROJECTS"], !e.isEmpty { return (expand(e) as NSString).standardizingPath }
        if !setting.isEmpty { return (expand(setting) as NSString).standardizingPath }
        return defaultProjectsRoot(home: home)
    }

    /// `ONEROOF_SHARED` wins, then the Settings value, then `<projects>/_common`.
    public static func resolveShared(setting: String, projects: String,
                                     environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let e = environment["ONEROOF_SHARED"], !e.isEmpty { return (expand(e) as NSString).standardizingPath }
        if !setting.isEmpty { return (expand(setting) as NSString).standardizingPath }
        return (projects as NSString).appendingPathComponent("_common")
    }

    /// LAB-2167: true when `path` is the home folder itself. One Roof never lists it as a projects folder: walking it
    /// opens Desktop, Documents and Downloads, and macOS asks the person for each.
    public static func isHome(_ path: String, home: String = NSHomeDirectory()) -> Bool {
        !path.isEmpty && (path as NSString).standardizingPath == (home as NSString).standardizingPath
    }

    /// LAB-2167: the projects folder as people read it ("~/Projects", "~/code").
    public static var projectsLabel: String { (projectsRoot as NSString).abbreviatingWithTildeInPath }

    /// True when `path` is an existing folder.
    public static func folderExists(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return !path.isEmpty && FileManager.default.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
    }

    /// One Roof's own data folder (~/Library/Application Support/One Roof).
    public static var appSupport: String {
        (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.path
            ?? NSHomeDirectory() + "/Library/Application Support") + "/One Roof"
    }

    public static func expand(_ p: String) -> String { (p as NSString).expandingTildeInPath }

    /// True when `path` is the projects folder or inside it (agents start only here).
    public static func isInsideProjects(_ path: String, root: String = projectsRoot) -> Bool {
        let p = (path as NSString).standardizingPath
        let r = (root as NSString).standardizingPath
        return p == r || p.hasPrefix(r + "/")
    }

    /// "domain/repo" for a path under the projects folder, "domain" for a domain folder, the folder itself (with ~)
    /// for the root, or the last path component for anything else.
    public static func isProjectsRoot(_ path: String, root: String = projectsRoot) -> Bool {
        (path as NSString).standardizingPath == (root as NSString).standardizingPath
    }

    /// How the workspace root is named where a repo would be: it is not a repo.
    public static let rootLabel = "workspace root"

    /// The git repo a file or folder belongs to: the nearest folder with a `.git` (a worktree's `.git` file counts),
    /// inside the workspace and below its root. Nil at the root itself or outside a repo. Cached.
    public static func repoRoot(for path: String, root: String = projectsRoot) -> String? {
        let r = (root as NSString).standardizingPath
        var p = (path as NSString).standardizingPath
        guard isInsideProjects(p, root: r), p != r else { return nil }
        repoCacheLock.lock()
        if let hit = repoCache[p] { repoCacheLock.unlock(); return hit.isEmpty ? nil : hit }
        repoCacheLock.unlock()
        let start = p
        var found: String?
        while p.count > r.count {
            // Worktrees under <repo>/.worktrees/<unit> count as their repo.
            if (p as NSString).deletingLastPathComponent.hasSuffix("/.worktrees") {
                found = ((p as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
                break
            }
            if FileManager.default.fileExists(atPath: p + "/.git") { found = p; break }
            p = (p as NSString).deletingLastPathComponent
        }
        repoCacheLock.lock(); repoCache[start] = found ?? ""; repoCacheLock.unlock()
        return found
    }
    nonisolated(unsafe) private static var repoCache: [String: String] = [:]
    private static let repoCacheLock = NSLock()

    /// The top-level folder under the workspace a path sits in ("product-a", "labs", "shared").
    public static func domainLabel(_ path: String) -> String {
        let p = (path as NSString).standardizingPath, r = (projectsRoot as NSString).standardizingPath
        guard isInsideProjects(p, root: r), p != r else { return (p as NSString).lastPathComponent }
        return String(p.dropFirst(r.count + 1).split(separator: "/").first ?? "")
    }

    public static func repoLabel(for path: String, root: String = projectsRoot) -> String {
        let p = (path as NSString).standardizingPath
        let r = (root as NSString).standardizingPath
        guard isInsideProjects(p, root: r) else { return (p as NSString).lastPathComponent }
        if p == r { return (r as NSString).abbreviatingWithTildeInPath }
        let rel = String(p.dropFirst(r.count + 1))
        let parts = rel.split(separator: "/").map(String.init)
        // Worktrees live at <repo>/.worktrees/<unit>/: label them as the repo.
        let cut = parts.firstIndex(of: ".worktrees") ?? parts.count
        let useful = Array(parts.prefix(min(cut, 2)))
        return useful.joined(separator: "/")
    }

    private static let wsRegex = try! NSRegularExpression(
        pattern: #"\bWS-[A-Z]{2,6}(?:-[A-Z0-9]{2,8})?-\d{2,4}\b"#, options: [.caseInsensitive])

    // Linear project codes (owner 10-20, LAB-236): TEAM-TOPIC or TEAM-TOPIC-NN, the topic starting with a letter so an
    // issue key (TEAM-123) never reads as a project. Bare in text they must be upper case; as a commit tag
    // ("[team-topic]") any case.
    private static let codeRegex = try! NSRegularExpression(pattern: #"\b[A-Z][A-Z0-9]{1,5}-[A-Z][A-Z0-9]{1,15}(?:-\d{2,4})?\b"#)
    private static let tagRegex = try! NSRegularExpression(
        pattern: #"\[([a-z][a-z0-9]{1,5}-[a-z][a-z0-9]{1,15}(?:-[a-z0-9]{1,15})*)\]"#, options: [.caseInsensitive])

    /// The first project id in `text`, upper-cased: a workstream id (WS-<CODE>-<TOPIC>-<NN> or WS-<CODE>-<NN>), a
    /// commit tag ("[lab-roofd]") or a bare project code ("ZIB-KNOW-03").
    public static func workstream(in text: String) -> String? {
        let range = NSRange(text.startIndex..., in: text)
        if let m = wsRegex.firstMatch(in: text, range: range), let r = Range(m.range, in: text) { return String(text[r]).uppercased() }
        if let m = tagRegex.firstMatch(in: text, range: range), let r = Range(m.range(at: 1), in: text) { return String(text[r]).uppercased() }
        if let m = codeRegex.firstMatch(in: text, range: range), let r = Range(m.range, in: text) { return String(text[r]) }
        return nil
    }

    /// The newest handoff in `dir` written for this session (LAB-250): its file name names one of the session's ticket keys
    /// or its project code ("…_lab-roofd-…", "…lab-247…"). Nil when none does — never some other project's handoff.
    public static func handoff(in dir: String, project: String?, ticket: String?) -> String? {
        handoffMatch(in: dir, project: project, tickets: [ticket].compactMap { $0 })?.path
    }

    /// The handoff and the id its name matched (shown on the button). Every issue of a session on several counts.
    /// Whole id only, on both sides and at every place it appears: "lab-24" is not "lab-247" nor "xlab-24", and
    /// "lab-247_lab-24_…" still names lab-24.
    /// LAB-510: with `since` (the session's launch), only a handoff written during the session counts: the one it left
    /// when it ended, not an older one about the same project that it started from.
    public static func handoffMatch(in dir: String, project: String?, tickets: [String], since: Date? = nil) -> (path: String, key: String)? {
        let keys = (tickets + [project].compactMap { $0 }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !keys.isEmpty else { return nil }
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
            .filter { f in since.map { writtenSince(dir + "/" + f, $0) } ?? true }
        func names(_ f: String, _ k: String) -> Bool {
            let pattern = "(?<![a-z0-9])" + NSRegularExpression.escapedPattern(for: k.lowercased()) + "(?![a-z0-9])"
            return f.lowercased().range(of: pattern, options: .regularExpression) != nil
        }
        for f in files.reversed() {
            if let k = keys.first(where: { names(f, $0) }) { return (dir + "/" + f, k) }
        }
        return nil
    }

    /// Modified at or after `date` (a minute's slack for clocks and coarse timestamps).
    public static func writtenSince(_ path: String, _ date: Date) -> Bool {
        guard let m = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date else { return false }
        return m >= date.addingTimeInterval(-60)
    }

    /// A Linear project's code: the part of "CODE · title" before the dot when it is one id, else any id in the name.
    /// LAB-519: a version segment may carry dots and keeps its case ("LAB-ONEROOF-v0.50"); the rest is upper case.
    public static func projectCode(name: String) -> String? {
        if let r = name.range(of: " · ") {
            let head = String(name[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            if head.range(of: #"^[A-Za-z][A-Za-z0-9]{1,5}(?:-[A-Za-z0-9](?:[A-Za-z0-9.]{0,14}[A-Za-z0-9])?)+$"#, options: .regularExpression) != nil {
                return head.split(separator: "-").map { seg in
                    seg.range(of: #"^[vV]\d"#, options: .regularExpression) != nil ? "v" + seg.dropFirst() : seg.uppercased()
                }.joined(separator: "-")
            }
        }
        return workstream(in: name)
    }

    /// The commit tag for a project code (LAB-519): lower case, dots dropped. "LAB-ONEROOF-v0.50" → "lab-oneroof-v050",
    /// the form the workspace uses in `KEY · [lab-oneroof-v050] …` and worktree names.
    public static func commitTag(_ code: String) -> String {
        code.lowercased().replacingOccurrences(of: ".", with: "")
    }

    /// Repos under the projects folder (two levels: domain/repo that contain .git), for the "new session" picker.
    public static func listRepos(root: String = projectsRoot) -> [String] {
        let fm = FileManager.default
        var out: [String] = []
        guard !isHome(root) else { return [] }   // LAB-2167
        guard let domains = try? fm.contentsOfDirectory(atPath: root) else { return [] }
        for d in domains.sorted() where !d.hasPrefix(".") {
            let dp = (root as NSString).appendingPathComponent(d)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dp, isDirectory: &isDir), isDir.boolValue else { continue }
            if fm.fileExists(atPath: (dp as NSString).appendingPathComponent(".git")) { out.append(dp) }
            guard let repos = try? fm.contentsOfDirectory(atPath: dp) else { continue }
            for r in repos.sorted() where !r.hasPrefix(".") && !r.hasPrefix("_") {
                let rp = (dp as NSString).appendingPathComponent(r)
                if fm.fileExists(atPath: (rp as NSString).appendingPathComponent(".git")) { out.append(rp) }
            }
        }
        return out
    }
}

/// Turns an agent process's environment into an account label.
public enum AccountResolver {
    /// Known Claude homes → labels: ~/.claude is "Claude1", ~/.claude-2 (a second account) "Claude2", ~/.claude-N
    /// (LAB-1999) "ClaudeN"; any other folder is named by its last path part.
    public static func claudeLabel(configDir: String?, home: String = NSHomeDirectory()) -> String {
        guard let dir = configDir, !dir.isEmpty else { return "Claude1" }
        let d = (dir as NSString).standardizingPath
        let h = (home as NSString).standardizingPath
        if d == h + "/.claude" { return "Claude1" }
        return numbered(d, agent: .claude, home: h) ?? (d as NSString).lastPathComponent
    }

    /// "ClaudeN" / "CodexN" / "GeminiN" / "KimiN" when `dir` is the folder One Roof gives account N (N ≥ 2).
    static func numbered(_ dir: String, agent: AgentKind, home: String) -> String? {
        let d = (dir as NSString).standardizingPath
        let first = AgentAccounts.folder(agent, 2, home: home).dropLast(1)   // "~/.codex-" (account 2's folder minus "2")
        guard d.hasPrefix(first), let n = Int(d.dropFirst(first.count)), n >= 2 else { return nil }
        return AgentAccounts.id(agent, n)
    }

    /// The account label for `agent`, given its environment. Nil when there is nothing to say.
    public static func label(agent: AgentKind, env: [String: String], home: String = NSHomeDirectory()) -> String? {
        let h = (home as NSString).standardizingPath
        switch agent {
        case .claude:
            return claudeLabel(configDir: env["CLAUDE_CONFIG_DIR"], home: home)
        case .codex:
            guard let c = env["CODEX_HOME"], !c.isEmpty else { return "Codex" }
            if (c as NSString).standardizingPath == h + "/.codex" { return "Codex" }
            return numbered(c, agent: .codex, home: h) ?? (c as NSString).lastPathComponent
        case .gemini:
            guard let g = env["GEMINI_CLI_HOME"], !g.isEmpty else { return nil }
            return numbered(g, agent: .gemini, home: h)
        case .kimi:
            guard let k = env["KIMI_CODE_HOME"], !k.isEmpty else { return nil }
            return numbered(k, agent: .kimi, home: h)
        case .agy, .opencode, .goose, .hermes, .shell:
            return nil
        }
    }

    /// Environment to launch `agent` on the account `label` (the inverse of `label`). The folder follows from the
    /// account number (LAB-1999), so roofd's scheduler and loops launch the same way without the app's settings.
    /// A first account sets nothing: an EMPTY CLAUDE_CONFIG_DIR is not "unset" — Claude then uses the current folder as
    /// its config folder (gotcha 20261017). Sessions must therefore not inherit account variables from One Roof;
    /// roofd and RoofdRuntime strip them before starting a session.
    public static func launchEnv(agent: AgentKind, account: String?, home: String = NSHomeDirectory()) -> [String: String] {
        AgentAccounts.env(agent, AgentAccounts.number(account, agent: agent), home: home)
    }

    /// Account variables removed from a session's environment unless the launch sets them. The CLIs read
    /// GEMINI_CLI_HOME and KIMI_CODE_HOME (LAB-1999 fix); GEMINI_HOME and KIMI_HOME are older names, kept (harmless).
    public static let accountVariables = ["CLAUDE_CONFIG_DIR", "CODEX_HOME", "GEMINI_CLI_HOME", "KIMI_CODE_HOME", "KIMI_HOME", "GEMINI_HOME"]

    /// The Claude accounts in One Roof: "Claude1" (~/.claude) always, "Claude2" when ~/.claude-2 exists, and any the
    /// owner added in Settings › Seats & accounts (LAB-1999).
    public static func claudeAccounts(home: String = NSHomeDirectory()) -> [String] {
        AgentAccounts.accounts(for: .claude, home: home).map(\.id)
    }

    /// The account choices offered for an agent in the "new session" sheet and Settings › Agents: Claude's always;
    /// another agent's once it has more than one account.
    public static func choices(for agent: AgentKind, home: String = NSHomeDirectory()) -> [String] {
        let ids = AgentAccounts.accounts(for: agent, home: home).map(\.id)
        if agent == .claude { return ids }
        return ids.count > 1 ? ids : []
    }

    /// True when `command` is found in the usual install folders or on the login shell's PATH.
    public static func installed(_ command: String, home: String = NSHomeDirectory()) -> Bool {
        let fm = FileManager.default
        for dir in ["/opt/homebrew/bin", "/usr/local/bin", home + "/.local/bin", home + "/.npm-global/bin", home + "/bin"]
        where fm.isExecutableFile(atPath: dir + "/" + command) { return true }
        guard command.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return false }
        return Foundations.run("/bin/zsh", ["-lc", "command -v \(command)"], timeout: 5).0 == 0
    }

    /// The signed-in email in a Claude config file (`~/.claude.json`, `~/.claude-2/.claude.json`), if any.
    public static func claudeEmail(_ file: String) -> String? {
        // Demo mode (screenshots for the public help) never shows a real account.
        if ProcessInfo.processInfo.environment["ONEROOF_SELFTEST_DEMO"] == "1" {
            return FileManager.default.fileExists(atPath: file) ? "you@example.com" : nil
        }
        guard let d = FileManager.default.contents(atPath: file),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let acct = j["oauthAccount"] as? [String: Any] else { return nil }
        return acct["emailAddress"] as? String
    }

    /// The config file holding a Claude account's sign-in.
    public static func claudeConfigFile(_ account: String, home: String = NSHomeDirectory()) -> String {
        let n = AgentAccounts.number(account, agent: .claude)
        return n == 1 ? home + "/.claude.json" : AgentAccounts.folder(.claude, n, home: home) + "/.claude.json"
    }
}
