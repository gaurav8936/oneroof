import Foundation

/// LAB-2956 · the process-drift detector: work that broke a house rule in the last 24 h, found by deterministic rules
/// over the day's facts (docs folders, commits and the files they touched, each repo's push remote, release tags and
/// changelogs, the files each session touched). Each finding names the rule, the agent and session when they can be
/// told, the files, and a suggested fix. The rules live in a small JSON file (`<flashback>/rules.json`, written with the
/// defaults on first use, yours to edit); the defaults hold no names or remotes of anyone's: the remote rule stays off
/// until you list your allowed remotes.
public enum FlashbackDrift {

    // MARK: Rules file

    public struct Rules: Codable, Equatable, Sendable {
        public var version = 1
        /// The folder names a docs tree may hold at its top (the 13-folder vocabulary, plus what lives under them).
        public var docsVocabulary: [String] = ["architecture", "decisions", "strategy", "standards", "runbooks", "cheatsheets", "projects",
                                               "references", "templates", "gotchas", "next-session-handoff", "reports", "archive",
                                               "help", "img", "images", "assets"]
        /// Folder names never allowed anywhere inside a docs tree (e.g. ad-hoc notes folders an agent made up).
        public var forbiddenDocsFolders: [String] = ["research_notes", "research-notes", "notes", "misc", "tmp", "scratch", "_critical", "_read-first"]
        /// Where docs trees are, relative to the projects folder: `*` matches one path part. A repo named `*-docs` is a
        /// docs tree at its root; a code repo's is its `docs/`.
        public var docsRoots: [String] = ["_common/docs", "*/*-docs", "*/*/docs"]
        /// Commit subjects must match this (`<KEY> · [<code>] subject`)…
        public var commitSubject = #"^[A-Z]{2,5}-[0-9]+ · \["#
        /// …unless they match one of these (merges, reverts, CI bots).
        public var commitExempt: [String] = ["^Merge ", "^Revert ", "via Woodpecker$", "^Initial commit", "^\\[skip ci\\]"]
        /// Folders (relative to the projects folder) whose repos follow another team's commit convention: the subject rule
        /// is not applied there.
        public var commitSubjectSkip: [String] = []
        /// Allowed push remotes per folder: the longest matching `pathPrefix` (relative to the projects folder, "" = all)
        /// wins; its `allow` patterns are regular expressions over the push URL. Empty = the rule is off.
        public var remotes: [RemoteRule] = []
        /// Commits that add these paths break a rule (regex over the repo-relative path, with the rule's id).
        public var forbiddenPaths: [PathRule] = [
            PathRule(id: "scratchpad-committed", pattern: "(^|/)scratchpad/", text: "Committed a file from scratchpad/",
                     fix: "Untrack it (git rm --cached) only with the owner's yes; scratchpad/ stays local."),
            PathRule(id: "actions-workflow-added", pattern: "^\\.github/workflows/", text: "Added a GitHub Actions workflow",
                     fix: "Remove it: builds run on the workspace's CI, Actions stay off."),
        ]
        /// A repo with a CHANGELOG.md that tags a release must have the version as a heading in it.
        public var releaseNeedsChangelog = true
        public init() {}

        enum CodingKeys: String, CodingKey {
            case version, docsVocabulary, forbiddenDocsFolders, docsRoots, commitSubject, commitExempt, commitSubjectSkip, remotes, forbiddenPaths, releaseNeedsChangelog
        }

        /// A rules file from an older version (a key missing) keeps the default for that key.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let d = Rules()
            version = try c.decodeIfPresent(Int.self, forKey: .version) ?? d.version
            docsVocabulary = try c.decodeIfPresent([String].self, forKey: .docsVocabulary) ?? d.docsVocabulary
            forbiddenDocsFolders = try c.decodeIfPresent([String].self, forKey: .forbiddenDocsFolders) ?? d.forbiddenDocsFolders
            docsRoots = try c.decodeIfPresent([String].self, forKey: .docsRoots) ?? d.docsRoots
            commitSubject = try c.decodeIfPresent(String.self, forKey: .commitSubject) ?? d.commitSubject
            commitExempt = try c.decodeIfPresent([String].self, forKey: .commitExempt) ?? d.commitExempt
            commitSubjectSkip = try c.decodeIfPresent([String].self, forKey: .commitSubjectSkip) ?? d.commitSubjectSkip
            remotes = try c.decodeIfPresent([RemoteRule].self, forKey: .remotes) ?? d.remotes
            forbiddenPaths = try c.decodeIfPresent([PathRule].self, forKey: .forbiddenPaths) ?? d.forbiddenPaths
            releaseNeedsChangelog = try c.decodeIfPresent(Bool.self, forKey: .releaseNeedsChangelog) ?? d.releaseNeedsChangelog
        }
    }

    public struct RemoteRule: Codable, Equatable, Sendable {
        public var pathPrefix: String
        public var allow: [String]
        public init(pathPrefix: String, allow: [String]) { self.pathPrefix = pathPrefix; self.allow = allow }
    }

    public struct PathRule: Codable, Equatable, Sendable {
        public var id: String
        public var pattern: String
        public var text: String
        public var fix: String
        public init(id: String, pattern: String, text: String, fix: String) { self.id = id; self.pattern = pattern; self.text = text; self.fix = fix }
    }

    public static func rulesPath(root: String = Flashback.root) -> String { root + "/rules.json" }

    /// The rules file, written with the defaults when missing (so it is there to edit).
    public static func loadRules(root: String = Flashback.root) -> Rules {
        let p = rulesPath(root: root)
        if let d = FileManager.default.contents(atPath: p), let r = try? JSONDecoder().decode(Rules.self, from: d) { return r }
        if !FileManager.default.fileExists(atPath: p) {
            try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
            let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try? e.encode(Rules()).write(to: URL(fileURLWithPath: p), options: .atomic)
        }
        return Rules()
    }

    // MARK: Facts the rules read

    /// A folder inside a docs tree that changed in the window.
    public struct DocsFolder: Equatable, Sendable {
        public var path: String          // absolute
        public var docsRoot: String      // absolute
        public var changed: Date
        public init(path: String, docsRoot: String, changed: Date) { self.path = path; self.docsRoot = docsRoot; self.changed = changed }
    }

    public struct RepoRemote: Equatable, Sendable {
        public var repo: String          // label
        public var path: String          // absolute
        public var relPath: String       // relative to the projects folder
        public var pushURL: String
        public init(repo: String, path: String, relPath: String, pushURL: String) { self.repo = repo; self.path = path; self.relPath = relPath; self.pushURL = pushURL }
    }

    public struct Release: Equatable, Sendable {
        public var tag: Flashback.TagFact
        public var changelog: String?    // the CHANGELOG.md text at the time of the check; nil = the repo has none
        public init(tag: Flashback.TagFact, changelog: String?) { self.tag = tag; self.changelog = changelog }
    }

    public struct Facts: Sendable {
        public var docsFolders: [DocsFolder] = []
        public var commits: [Flashback.CommitFact] = []
        public var remotes: [RepoRemote] = []
        public var releases: [Release] = []
        public var sessions: [Flashback.SessionFact] = []
        public init() {}
    }

    public struct Finding: Codable, Equatable, Sendable {
        public var rule: String
        public var subject: String       // what the finding is about (a path, a sha, a tag): unique per rule
        public var text: String
        public var fix: String
        public var agent: String?
        public var session: String?
        public var repo: String?
        public var at: Date?
        public var sources: [Flashback.Source]
        public init(rule: String, subject: String, text: String, fix: String, agent: String? = nil, session: String? = nil,
                    repo: String? = nil, at: Date? = nil, sources: [Flashback.Source]) {
            self.rule = rule; self.subject = subject; self.text = text; self.fix = fix; self.agent = agent; self.session = session
            self.repo = repo; self.at = at; self.sources = sources
        }
    }

    // MARK: Detecting

    public static func detect(_ f: Facts, rules: Rules, projectsRoot: String) -> [Finding] {
        var out: [Finding] = []
        out += docsFindings(f, rules: rules, projectsRoot: projectsRoot)
        out += commitFindings(f, rules: rules)
        out += remoteFindings(f, rules: rules)
        if rules.releaseNeedsChangelog { out += changelogFindings(f) }
        var seen = Set<String>()
        return out.filter { seen.insert($0.rule + "|" + $0.subject).inserted }
    }

    /// The session that touched a path (inside it, or the path itself), newest first: who made a folder.
    static func toucher(_ path: String, in sessions: [Flashback.SessionFact]) -> Flashback.SessionFact? {
        sessions.sorted { $0.end > $1.end }.first { s in s.filesTouched.contains { $0 == path || $0.hasPrefix(path + "/") } }
    }

    static func docsFindings(_ f: Facts, rules: Rules, projectsRoot: String) -> [Finding] {
        let vocab = Set(rules.docsVocabulary.map { $0.lowercased() })
        let forbidden = Set(rules.forbiddenDocsFolders.map { $0.lowercased() })
        var out: [Finding] = []
        for d in f.docsFolders {
            guard d.path.hasPrefix(d.docsRoot + "/") else { continue }
            let rel = String(d.path.dropFirst(d.docsRoot.count + 1))
            let parts = rel.split(separator: "/").map(String.init)
            guard let top = parts.first else { continue }
            let relToProjects = d.path.hasPrefix(projectsRoot + "/") ? String(d.path.dropFirst(projectsRoot.count + 1)) : d.path
            let who = toucher(d.path, in: f.sessions)
            var src: [Flashback.Source] = [Flashback.Source(.file, ref: relToProjects, label: relToProjects, path: d.path)]
            if let who { src.append(Flashback.sessionSource(who)) }
            let by = who.map { " by \($0.agent.capitalized)" } ?? ""
            if let bad = parts.first(where: { forbidden.contains($0.lowercased()) }) {
                let at = parts.firstIndex(of: bad)!
                let folder = ([d.docsRoot] + parts.prefix(at + 1)).joined(separator: "/")
                let shown = folder.hasPrefix(projectsRoot + "/") ? String(folder.dropFirst(projectsRoot.count + 1)) : folder
                out.append(Finding(rule: "docs-folder-forbidden", subject: shown,
                                   text: "\(shown)/ is a folder docs never use" + by,
                                   fix: "Move its files into a vocabulary folder (reports/, references/ …) and delete the folder; add a hook if it recurs.",
                                   agent: who?.agent, session: who?.id, at: d.changed,
                                   sources: [Flashback.Source(.file, ref: shown, label: shown, path: folder)] + src.dropFirst()))
            } else if !vocab.contains(top.lowercased()), !top.hasPrefix("_"), !top.hasPrefix(".") {
                let folder = d.docsRoot + "/" + top
                let shown = folder.hasPrefix(projectsRoot + "/") ? String(folder.dropFirst(projectsRoot.count + 1)) : folder
                out.append(Finding(rule: "docs-folder-outside-vocabulary", subject: shown,
                                   text: "\(shown)/ is outside the docs vocabulary" + by,
                                   fix: "Move it under the type folder it belongs to (architecture, decisions, standards, runbooks, reports …).",
                                   agent: who?.agent, session: who?.id, at: d.changed,
                                   sources: [Flashback.Source(.file, ref: shown, label: shown, path: folder)] + src.dropFirst()))
            }
        }
        return out
    }

    static func commitFindings(_ f: Facts, rules: Rules) -> [Finding] {
        let subject = try? NSRegularExpression(pattern: rules.commitSubject)
        let exempt = rules.commitExempt.compactMap { try? NSRegularExpression(pattern: $0) }
        let paths = rules.forbiddenPaths.compactMap { r in (try? NSRegularExpression(pattern: r.pattern)).map { (r, $0) } }
        func matches(_ re: NSRegularExpression, _ s: String) -> Bool { re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }
        var out: [Finding] = []
        for c in f.commits {
            let src = Flashback.commitSource(c)
            let skipped = rules.commitSubjectSkip.contains { p in !p.isEmpty && (c.repo == p || c.repo.hasPrefix(p + "/")) }
            if let subject, !skipped, !matches(subject, c.subject), !exempt.contains(where: { matches($0, c.subject) }) {
                out.append(Finding(rule: "commit-without-key", subject: c.repo + "@" + c.sha,
                                   text: "\(c.repo) \(c.sha) has no \"KEY · [code]\" subject: \(Flashback.oneLine(c.subject, 80))",
                                   fix: "Name the Linear issue in the subject; the commit-msg hook should have caught it.",
                                   repo: c.repo, at: c.at, sources: [src]))
            }
            for file in c.files {
                // "A path", "M path", "R100 old new": the status letter, then the path (the new one on a rename).
                let bits = file.split(separator: "\t").map(String.init)
                let status = bits.first ?? ""
                guard status.hasPrefix("A") || status.hasPrefix("R") || status.hasPrefix("C") || bits.count == 1 else { continue }
                let path = bits.last ?? file
                for (r, re) in paths where matches(re, path) {
                    out.append(Finding(rule: r.id, subject: c.repo + "@" + c.sha + ":" + path, text: "\(r.text): \(c.repo) \(path) (\(c.sha))",
                                       fix: r.fix, repo: c.repo, at: c.at, sources: [src]))
                }
            }
        }
        return out
    }

    static func remoteFindings(_ f: Facts, rules: Rules) -> [Finding] {
        guard !rules.remotes.isEmpty else { return [] }
        var out: [Finding] = []
        let active = Set(f.commits.map(\.repo))
        for r in f.remotes where active.contains(r.repo) && !r.pushURL.isEmpty {
            let rule = rules.remotes.filter { $0.pathPrefix.isEmpty || r.relPath == $0.pathPrefix || r.relPath.hasPrefix($0.pathPrefix + "/") }
                .max { $0.pathPrefix.count < $1.pathPrefix.count }
            guard let rule, !rule.allow.isEmpty else { continue }
            let ok = rule.allow.contains { p in r.pushURL.range(of: p, options: .regularExpression) != nil }
            if !ok {
                out.append(Finding(rule: "push-remote-not-allowed", subject: r.repo,
                                   text: "\(r.repo) pushes to a remote outside policy: \(r.pushURL)",
                                   fix: "Point origin at an allowed remote (Settings › Flashback rules lists them), or add this one if it is right.",
                                   repo: r.repo, sources: [Flashback.Source(.file, ref: r.relPath, label: r.repo, path: r.path)]))
            }
        }
        return out
    }

    static func changelogFindings(_ f: Facts) -> [Finding] {
        f.releases.compactMap { rel in
            guard rel.tag.isRelease, let log = rel.changelog else { return nil }
            let v = rel.tag.name.hasPrefix("v") ? String(rel.tag.name.dropFirst()) : rel.tag.name
            let heading = log.split(separator: "\n").contains { l in
                l.hasPrefix("#") && l.range(of: "(^|[^0-9.])v?" + NSRegularExpression.escapedPattern(for: v) + "([^0-9.]|$)", options: .regularExpression) != nil
            }
            if heading { return nil }
            return Finding(rule: "release-without-changelog", subject: rel.tag.repo + "@" + rel.tag.name,
                           text: "\(rel.tag.repo) \(rel.tag.name) was tagged with no CHANGELOG entry",
                           fix: "Add a \"## \(v)\" section to CHANGELOG.md with the release's lines.",
                           repo: rel.tag.repo, at: rel.tag.at,
                           sources: [Flashback.Source(.tag, ref: rel.tag.repo + "@" + rel.tag.name, label: rel.tag.name, path: rel.tag.repoPath)])
        }
    }

    // MARK: Docs roots on disk

    /// Expand `rules.docsRoots` under the projects folder into existing folders.
    public static func docsRoots(_ rules: Rules, projectsRoot: String, fm: FileManager = .default) -> [String] {
        var out: [String] = []
        for pattern in rules.docsRoots {
            var level = [projectsRoot]
            for part in pattern.split(separator: "/").map(String.init) {
                var next: [String] = []
                for dir in level {
                    if part.contains("*") {
                        let re = "^" + NSRegularExpression.escapedPattern(for: part).replacingOccurrences(of: "\\*", with: "[^/]*") + "$"
                        for n in ((try? fm.contentsOfDirectory(atPath: dir)) ?? []) where !n.hasPrefix(".") && n.range(of: re, options: .regularExpression) != nil {
                            var isDir: ObjCBool = false
                            let p = dir + "/" + n
                            if fm.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue { next.append(p) }
                        }
                    } else {
                        var isDir: ObjCBool = false
                        let p = dir + "/" + part
                        if fm.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue { next.append(p) }
                    }
                }
                level = next
            }
            out += level
        }
        return Array(Set(out)).sorted()
    }

    /// Folders inside the docs roots that changed since `since` (by their own or a direct file's modification time),
    /// at most `depth` levels down.
    public static func changedDocsFolders(roots: [String], since: Date, depth: Int = 3, fm: FileManager = .default) -> [DocsFolder] {
        var out: [DocsFolder] = []
        func mtime(_ p: String) -> Date? { (try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date }
        func walk(_ dir: String, root: String, level: Int) {
            guard level <= depth, let names = try? fm.contentsOfDirectory(atPath: dir) else { return }
            for n in names where !n.hasPrefix(".") {
                let p = dir + "/" + n
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue else { continue }
                if let m = mtime(p), m >= since { out.append(DocsFolder(path: p, docsRoot: root, changed: m)) }
                walk(p, root: root, level: level + 1)
            }
        }
        for r in roots { walk(r, root: r, level: 1) }
        return out
    }
}
