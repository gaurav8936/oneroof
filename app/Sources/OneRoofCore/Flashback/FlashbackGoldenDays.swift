import Foundation

/// LAB-2959 · the golden days: three fixed, synthetic days (made-up repos, issues and sessions; nothing from anyone's
/// real data) with the facts each digest must state. `oneroof-flashback golden` and the XCTests run them through the
/// same drift detector and builder the nightly run uses; any prompt, rule or builder change re-runs them.
public enum FlashbackGoldenDays {
    public struct Day: Sendable {
        public var name: String
        public var inputs: Flashback.Inputs
        public var facts: FlashbackDrift.Facts
        public var rules: FlashbackDrift.Rules
        public var expect: FlashbackGolden.Expectation
    }

    public static let projectsRoot = "/golden/Projects"
    static let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    static func at(_ day: Int, _ h: Int, _ m: Int = 0) -> Date { utc.date(from: DateComponents(year: 2030, month: 3, day: day, hour: h, minute: m))! }

    /// Run one day: drift from its facts, then the digest; the check's report.
    public static func run(_ d: Day) -> (Flashback.Digest, FlashbackGolden.Report) {
        var i = d.inputs
        i.drift = FlashbackDrift.detect(d.facts, rules: d.rules, projectsRoot: projectsRoot)
        let digest = Flashback.build(i, generatedAt: i.windowEnd)
        return (digest, FlashbackGolden.check(digest, inputs: i, expect: d.expect))
    }

    public static var all: [Day] { [releaseDay, quietDay, sloppyDay] }

    /// A release ships, an agent invents a notes folder inside the docs, and a resource watch fails.
    public static var releaseDay: Day {
        var i = Flashback.Inputs(windowStart: at(9, 5), windowEnd: at(10, 5))
        i.calendar = utc
        let kimiSession = Flashback.SessionFact(id: "kimi:session_0001", agent: "kimi", account: ".kimi-code", model: "kimi-k2",
                                                start: at(9, 14), end: at(9, 15, 40), repo: "_common", cwd: projectsRoot + "/_common",
                                                ask: "Research how other teams keep design notes", tokens: 120_000,
                                                filesTouched: [projectsRoot + "/_common/docs/reports/research_notes/design-notes.md"])
        let claudeSession = Flashback.SessionFact(id: "claude:0000aaaa-1111", agent: "claude", account: ".claude", model: "claude-model",
                                                  start: at(9, 10), end: at(9, 16), repo: "acme/widgets", cwd: projectsRoot + "/acme/widgets",
                                                  ask: "Cut release 3.4.0", tickets: ["ACM-101"], tokens: 800_000, costUSD: 2.5)
        i.sessions = [kimiSession, claudeSession]
        i.commits = [
            Flashback.CommitFact(sha: "a1b2c3d", repo: "acme/widgets", subject: "ACM-101 · [acme-rel] Release 3.4.0", at: at(9, 15), files: ["M\tCHANGELOG.md"]),
            Flashback.CommitFact(sha: "b2c3d4e", repo: "acme/widgets", subject: "ACM-99 · [acme-rel] Faster widget list", at: at(9, 12), files: ["M\tSources/List.swift"]),
            Flashback.CommitFact(sha: "c3d4e5f", repo: "acme/widgets", subject: "Merge pull request #12 from acme/develop", at: at(9, 16)),
        ]
        i.tags = [Flashback.TagFact(name: "v3.4.0", repo: "acme/widgets", at: at(9, 15, 30)),
                  Flashback.TagFact(name: "wt-done/acme/lane", repo: "acme/widgets", at: at(9, 15, 31))]
        i.loopRuns = [Flashback.LoopRunFact(id: "run-0001", loop: "mac-resource-watch", title: "Mac resource watch", result: "fail",
                                            summary: "swap over 80% for 20 min", at: at(10, 2)),
                      Flashback.LoopRunFact(id: "run-0002", loop: "docs-drift", title: "Docs drift", result: "pass", summary: "", at: at(10, 1))]
        i.handoffs = [Flashback.HandoffFact(path: "/golden/handoffs/2030-03-09_1620_acm-release-3-4-0-shipped_NEXT-owner-qa-the-widget-list.txt",
                                            at: at(9, 16, 20), did: "Acm release 3 4 0 shipped", next: ["Owner qa the widget list"])]
        var f = FlashbackDrift.Facts()
        f.docsFolders = [FlashbackDrift.DocsFolder(path: projectsRoot + "/_common/docs/reports/research_notes", docsRoot: projectsRoot + "/_common/docs", changed: at(9, 15)),
                         FlashbackDrift.DocsFolder(path: projectsRoot + "/_common/docs/gotchas", docsRoot: projectsRoot + "/_common/docs", changed: at(9, 15))]
        f.commits = i.commits
        f.sessions = i.sessions
        f.releases = [FlashbackDrift.Release(tag: i.tags[0], changelog: "# Changelog\n\n## 3.4.0\n- Faster widget list\n")]
        return Day(name: "release-day", inputs: i, facts: f, rules: FlashbackDrift.Rules(), expect: FlashbackGolden.Expectation(
            name: "release-day",
            facts: [.init(.shipped, "v3.4.0"), .init(.shipped, "promoted acme/widgets to main"), .init(.drift, "research_notes"),
                    .init(.drift, "kimi"), .init(.loopsLearned, "Mac resource watch fail"), .init(.did, "acme/widgets: 1 session"),
                    .init(.inFlight, "Owner qa the widget list"), .init(.questions, "Owner qa")],
            forbidden: [.init(.drift, "commit-without-key"), .init(.drift, "changelog"), .init(.shipped, "wt-done")]))
    }

    /// Nothing happens but one loop run that goes fine: the digest must not make anything up.
    public static var quietDay: Day {
        var i = Flashback.Inputs(windowStart: at(14, 5), windowEnd: at(15, 5))
        i.calendar = utc
        i.loopRuns = [Flashback.LoopRunFact(id: "run-0100", loop: "docs-drift", title: "Docs drift", result: "pass", summary: "", at: at(15, 1))]
        return Day(name: "quiet-day", inputs: i, facts: FlashbackDrift.Facts(), rules: FlashbackDrift.Rules(), expect: FlashbackGolden.Expectation(
            name: "quiet-day", facts: [.init(.loopsLearned, "1 loop run went fine")],
            forbidden: [.init(.shipped, "released"), .init(.drift, "outside"), .init(.did, "session")]))
    }

    /// Every other house rule broken once: a commit with no key, an Actions workflow, a scratchpad file committed, a
    /// release tagged without its CHANGELOG entry, and a push remote outside policy.
    public static var sloppyDay: Day {
        var i = Flashback.Inputs(windowStart: at(20, 5), windowEnd: at(21, 5))
        i.calendar = utc
        i.commits = [
            Flashback.CommitFact(sha: "d4e5f60", repo: "acme/gadgets", repoPath: projectsRoot + "/acme/gadgets", subject: "fix stuff", at: at(20, 11),
                                 files: ["A\t.github/workflows/ci.yml"]),
            Flashback.CommitFact(sha: "e5f6071", repo: "acme/gadgets", repoPath: projectsRoot + "/acme/gadgets", subject: "ACM-7 · [acme-gad] Notes",
                                 at: at(20, 12), files: ["A\tscratchpad/plan.md", "M\tREADME.md"]),
            Flashback.CommitFact(sha: "f607182", repo: "acme/gadgets", repoPath: projectsRoot + "/acme/gadgets", subject: "publish 1a2b3c via Woodpecker", at: at(20, 13)),
        ]
        i.tags = [Flashback.TagFact(name: "v1.2.0", repo: "acme/gadgets", repoPath: projectsRoot + "/acme/gadgets", at: at(20, 14))]
        var f = FlashbackDrift.Facts()
        f.commits = i.commits
        f.releases = [FlashbackDrift.Release(tag: i.tags[0], changelog: "# Changelog\n\n## 1.1.0\n- First cut\n")]
        f.remotes = [FlashbackDrift.RepoRemote(repo: "acme/gadgets", path: projectsRoot + "/acme/gadgets", relPath: "acme/gadgets",
                                               pushURL: "git@github.com:someone-else/gadgets.git")]
        var rules = FlashbackDrift.Rules()
        rules.remotes = [FlashbackDrift.RemoteRule(pathPrefix: "", allow: ["github\\.com[:/]acme-org/"])]
        return Day(name: "sloppy-day", inputs: i, facts: f, rules: rules, expect: FlashbackGolden.Expectation(
            name: "sloppy-day",
            facts: [.init(.drift, "commit-without-key"), .init(.drift, "fix stuff"), .init(.drift, "actions-workflow-added"),
                    .init(.drift, "scratchpad-committed"), .init(.drift, "release-without-changelog"), .init(.drift, "push-remote-not-allowed"),
                    .init(.shipped, "v1.2.0")],
            forbidden: [.init(.drift, "Woodpecker"), .init(.drift, "docs-folder")]))
    }
}
