import CryptoKit
import Foundation

// ONR-108 · "No waiting: trust and fences". Before One Roof launches an agent into a folder it chose (a session folder,
// a worktree, a companion's scratch folder), it writes that folder into the tool's OWN trust list, so the tool never
// stops on "trust this folder?". Only when Settings › Agents › "No waiting: trust and fences" is on, and only for the
// folders One Roof launches into (owner 2026-12-17: never the main repos as a blanket rule).
//
// Each writer is idempotent and keeps everything else in the file. Formats, checked on this Mac on 2026-12-17:
//   Claude       <home>/.claude.json (first account) or $CLAUDE_CONFIG_DIR/.claude.json:
//                projects["<path>"].hasTrustDialogAccepted = true
//   Codex        $CODEX_HOME/config.toml (~/.codex):  [projects."<path>"] / trust_level = "trusted"
//   Gemini CLI   <GEMINI_CLI_HOME or ~>/.gemini/trustedFolders.json: { "<path, lower-cased on macOS>": "TRUST_FOLDER" }
//                (the CLI lower-cases paths on darwin and treats sub-folders of a trusted folder as trusted)
//   Antigravity  ~/.gemini/antigravity-cli/settings.json: "trustedWorkspaces": [ "<path>", … ]
//                (the scope named trustedFolders.json; the agy CLI on this Mac keeps its own list here)
//   Kimi Code    $KIMI_CODE_HOME/workspace-trust/wd_<slug>_<sha256(path)[0..12]>: {"root":"<path>","trustedAt":<ms>}
//                (key rule read from the kimi binary: slug = basename lower-cased, [^a-z0-9._-]+ → "-", ≤ 40 chars)
// A file that does not exist yet (an account never started) is left alone: the tool creates it on first run.

public enum AgentTrust {
    public enum Outcome: Equatable, Sendable {
        /// The folder was added; the file written.
        case added(file: String)
        /// The folder was already trusted; nothing written.
        case alreadyTrusted(file: String)
        /// Nothing written, on purpose (no trust list for this tool, a file that does not exist yet, a folder the owner
        /// marked untrusted, a path the format cannot hold safely).
        case skipped(String)
        /// Reading or writing failed.
        case failed(String)

        public var isTrusted: Bool {
            switch self { case .added, .alreadyTrusted: return true; default: return false }
        }
    }

    /// The account's home folder for `agent` (as `AgentAccounts.folder`): from the session's account id.
    public static func accountHome(agent: AgentKind, account: String?, home: String = NSHomeDirectory()) -> String {
        AgentAccounts.folder(agent, AgentAccounts.number(account, agent: agent), home: home)
    }

    /// The account's home folder from an environment (a delegated helper inherits its lead's): the account variable when
    /// it is set and not empty, else the first account's folder.
    public static func accountHome(agent: AgentKind, env: [String: String], home: String = NSHomeDirectory()) -> String {
        if let v = AgentAccounts.variable(agent), let dir = env[v], !dir.isEmpty { return dir }
        return AgentAccounts.folder(agent, 1, home: home)
    }

    /// The trust file `register` writes for `agent` (nil: the tool has none One Roof knows).
    public static func trustFile(agent: AgentKind, accountHome: String, home: String = NSHomeDirectory()) -> String? {
        switch agent {
        case .claude:
            // The first account (no CLAUDE_CONFIG_DIR) keeps its state in ~/.claude.json, beside ~/.claude.
            let first = AgentAccounts.folder(.claude, 1, home: home)
            return standard(accountHome) == standard(first) ? home + "/.claude.json" : accountHome + "/.claude.json"
        case .codex: return accountHome + "/config.toml"
        case .gemini: return accountHome + "/.gemini/trustedFolders.json"
        case .agy: return accountHome + "/antigravity-cli/settings.json"
        case .kimi: return accountHome + "/workspace-trust"
        case .opencode, .goose, .hermes, .shell: return nil
        }
    }

    /// Write `folder` into `agent`'s own trust list for the account whose home is `accountHome`.
    @discardableResult
    public static func register(folder: String, agent: AgentKind, accountHome: String, home: String = NSHomeDirectory(),
                                now: Date = Date()) -> Outcome {
        let path = standard(folder)
        guard path.hasPrefix("/"), path.count > 1 else { return .skipped("not an absolute folder: \(folder)") }
        guard let file = trustFile(agent: agent, accountHome: accountHome, home: home) else {
            return .skipped("\(agent.displayName) has no trust list One Roof knows")
        }
        switch agent {
        case .claude: return claude(path, file: file)
        case .codex: return codex(path, file: file)
        case .gemini: return gemini(path, file: file)
        case .agy: return antigravity(path, file: file)
        case .kimi: return kimi(path, dir: file, now: now)
        default: return .skipped("\(agent.displayName) has no trust list One Roof knows")
        }
    }

    /// Convenience: the account from a session's account id.
    @discardableResult
    public static func register(folder: String, agent: AgentKind, account: String?, home: String = NSHomeDirectory()) -> Outcome {
        register(folder: folder, agent: agent, accountHome: accountHome(agent: agent, account: account, home: home), home: home)
    }

    // MARK: Claude

    static func claude(_ path: String, file: String) -> Outcome {
        guard let data = FileManager.default.contents(atPath: file) else { return .skipped("no \(file) yet (Claude makes it on first run)") }
        guard var root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .failed("\(file) is not a JSON object") }
        var projects = root["projects"] as? [String: Any] ?? [:]
        var entry = projects[path] as? [String: Any] ?? [:]
        if entry["hasTrustDialogAccepted"] as? Bool == true { return .alreadyTrusted(file: file) }
        entry["hasTrustDialogAccepted"] = true
        projects[path] = entry
        root["projects"] = projects
        guard let out = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes]) else {
            return .failed("could not encode \(file)")
        }
        // Claude rewrites this file itself while it runs: write only if it did not change since it was read.
        return writeIfUnchanged(file, read: data, new: out)
    }

    // MARK: Codex (TOML, edited as text: no TOML library)

    static func codex(_ path: String, file: String) -> Outcome {
        guard !path.contains("\""), !path.contains("\\"), !path.contains("\n") else {
            return .skipped("the folder's name cannot be written as a TOML key safely")
        }
        let header = "[projects.\"\(path)\"]"
        let fm = FileManager.default
        let original = fm.contents(atPath: file)
        guard original != nil || fm.fileExists(atPath: (file as NSString).deletingLastPathComponent) else {
            return .skipped("no Codex home at \((file as NSString).deletingLastPathComponent)")
        }
        let text = original.map { String(decoding: $0, as: UTF8.self) } ?? ""
        var lines = text.components(separatedBy: "\n")
        let trimmed = lines.map { $0.trimmingCharacters(in: .whitespaces) }
        // A `projects = { … }` inline table or dotted `projects."…".trust_level` keys: leave the file to Codex.
        if trimmed.contains(where: { $0.hasPrefix("projects =") || $0.hasPrefix("projects=") || $0.hasPrefix("projects.\"") }) {
            return .skipped("\(file) keeps its projects in a form One Roof does not edit")
        }
        if let h = trimmed.firstIndex(of: header) {
            var end = h + 1
            while end < trimmed.count, !trimmed[end].hasPrefix("[") { end += 1 }
            if let t = (h + 1 ..< end).first(where: { trimmed[$0].hasPrefix("trust_level") }) {
                let value = trimmed[t].split(separator: "=", maxSplits: 1).last.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) } ?? ""
                return value == "trusted" ? .alreadyTrusted(file: file) : .skipped("\(path) is marked \(value) in \(file); left as you set it")
            }
            lines.insert("trust_level = \"trusted\"", at: h + 1)
        } else {
            var tail = text
            if !tail.isEmpty, !tail.hasSuffix("\n") { tail += "\n" }
            if !tail.isEmpty, !tail.hasSuffix("\n\n") { tail += "\n" }
            tail += header + "\ntrust_level = \"trusted\"\n"
            return writeIfUnchanged(file, read: original, new: Data(tail.utf8))
        }
        return writeIfUnchanged(file, read: original, new: Data(lines.joined(separator: "\n").utf8))
    }

    // MARK: Gemini CLI

    static func gemini(_ path: String, file: String) -> Outcome {
        let fm = FileManager.default
        let original = fm.contents(atPath: file)
        guard original != nil || fm.fileExists(atPath: (file as NSString).deletingLastPathComponent) else {
            return .skipped("no Gemini folder at \((file as NSString).deletingLastPathComponent)")
        }
        var rules: [String: Any] = [:]
        if let d = original, !d.isEmpty {
            guard let r = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return .failed("\(file) is not a JSON object") }
            rules = r
        }
        let key = geminiKey(path)
        if let existing = rules.first(where: { geminiKey($0.key) == key })?.value as? String {
            if existing == "TRUST_FOLDER" { return .alreadyTrusted(file: file) }
            if existing == "DO_NOT_TRUST" { return .skipped("\(path) is marked DO_NOT_TRUST in \(file); left as you set it") }
        }
        rules[key] = "TRUST_FOLDER"
        guard let out = try? JSONSerialization.data(withJSONObject: rules, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else {
            return .failed("could not encode \(file)")
        }
        return writeIfUnchanged(file, read: original, new: out)
    }

    /// Gemini CLI compares paths lower-cased on macOS (its `normalizePath`), and stores them so.
    static func geminiKey(_ path: String) -> String { standard(path).lowercased() }

    // MARK: Antigravity

    static func antigravity(_ path: String, file: String) -> Outcome {
        guard let data = FileManager.default.contents(atPath: file) else { return .skipped("no \(file) yet (Antigravity makes it on first run)") }
        guard var root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .failed("\(file) is not a JSON object") }
        var list = root["trustedWorkspaces"] as? [String] ?? []
        if list.contains(where: { standard($0) == path }) { return .alreadyTrusted(file: file) }
        list.append(path)
        root["trustedWorkspaces"] = list
        guard let out = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes]) else {
            return .failed("could not encode \(file)")
        }
        return writeIfUnchanged(file, read: data, new: out)
    }

    // MARK: Kimi Code

    static func kimi(_ path: String, dir: String, now: Date) -> Outcome {
        let fm = FileManager.default
        guard fm.fileExists(atPath: (dir as NSString).deletingLastPathComponent) else {
            return .skipped("no Kimi home at \((dir as NSString).deletingLastPathComponent)")
        }
        // Kimi also finds a record by its "root" when the file name differs: look before writing a second one.
        if let names = try? fm.contentsOfDirectory(atPath: dir) {
            for n in names where n.hasPrefix("wd_") {
                if let d = fm.contents(atPath: dir + "/" + n), let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                   let root = j["root"] as? String, standard(root) == path {
                    return .alreadyTrusted(file: dir + "/" + n)
                }
            }
        }
        do { try fm.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
        catch { return .failed("could not make \(dir): \(error.localizedDescription)") }
        let file = dir + "/" + kimiKey(path)
        let record: [String: Any] = ["root": path, "trustedAt": Int64((now.timeIntervalSince1970 * 1000).rounded())]
        guard let out = try? JSONSerialization.data(withJSONObject: record, options: [.withoutEscapingSlashes]) else { return .failed("could not encode the record") }
        guard fm.createFile(atPath: file, contents: out, attributes: [.posixPermissions: 0o600]) else { return .failed("could not write \(file)") }
        return .added(file: file)
    }

    /// Kimi's `encodeWorkDirKey`: "wd_" + slug of the last path part + "_" + the first 12 hex of sha256(path).
    public static func kimiKey(_ path: String) -> String {
        let normalized = path.replacingOccurrences(of: "\\", with: "/").replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        let base = normalized.split(separator: "/").last.map(String.init) ?? normalized
        var slug = base.lowercased().replacingOccurrences(of: "[^a-z0-9._-]+", with: "-", options: .regularExpression)
        slug = slug.replacingOccurrences(of: "^-+|-+$", with: "", options: .regularExpression)
        slug = String(slug.prefix(40)).replacingOccurrences(of: "^-+|-+$", with: "", options: .regularExpression)
        if slug.isEmpty || slug == "." || slug == ".." { slug = "workspace" }
        let hash = SHA256.hash(data: Data(normalized.utf8)).map { String(format: "%02x", $0) }.joined().prefix(12)
        return "wd_\(slug)_\(hash)"
    }

    // MARK: Helpers

    /// An absolute path without a trailing slash, `~` expanded, `.`/`..` resolved (symlinks are not followed: the tools
    /// key on the path they were started in).
    public static func standard(_ path: String) -> String {
        let p = (path as NSString).expandingTildeInPath
        let s = (p as NSString).standardizingPath
        return s.count > 1 && s.hasSuffix("/") ? String(s.dropLast()) : s
    }

    /// Write `new` atomically, keeping the file's permissions, unless the file changed since `read` was taken.
    static func writeIfUnchanged(_ file: String, read: Data?, new: Data) -> Outcome {
        let fm = FileManager.default
        if fm.contents(atPath: file) != read { return .failed("\(file) changed while One Roof was writing it; try again") }
        let perms = (try? fm.attributesOfItem(atPath: file))?[.posixPermissions] as? NSNumber
        do {
            try new.write(to: URL(fileURLWithPath: file), options: .atomic)
            try fm.setAttributes([.posixPermissions: perms ?? NSNumber(value: 0o600)], ofItemAtPath: file)
        } catch {
            return .failed("could not write \(file): \(error.localizedDescription)")
        }
        return .added(file: file)
    }
}
