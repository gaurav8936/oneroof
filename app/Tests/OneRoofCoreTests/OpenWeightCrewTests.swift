import XCTest
@testable import OneRoofCore

/// ONR-131 (owner 2026-12-17: "mix and match any model from any source, open source or closed") · companions and helpers
/// may be any coding model: the subscription agents and open-weight models on OpenCode. Hermes is an Operator, never a
/// companion or helper. OpenCode companions and helpers run fenced (OpenCode's permission config + a macOS write fence).
final class OpenWeightCrewTests: XCTestCase {
    private var shipped: String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/agent-routing/companions.json")
            .standardized.path
    }
    private var spec: String { OpenWeightModels.defaultSpec }

    // MARK: Operators and coding agents

    func test_ONR131_hermesIsAnOperatorNotACodingAgent() {
        XCTAssertTrue(AgentKind.hermes.isOperator)
        XCTAssertFalse(AgentKind.hermes.isCodingAgent)
        XCTAssertEqual(AgentKind.operators, [.hermes])
        for a in [AgentKind.claude, .codex, .kimi, .gemini, .agy, .opencode, .goose] {
            XCTAssertTrue(a.isCodingAgent, a.rawValue); XCTAssertFalse(a.isOperator, a.rawValue)
        }
        XCTAssertFalse(AgentKind.shell.isCodingAgent)
        XCTAssertTrue(CrewSetup.unavailable(.hermes)!.contains("Operator"))
        XCTAssertNotNil(CrewSetup.unavailable(.shell))
        XCTAssertTrue(CrewSetup.unavailable(.goose)!.contains("OpenCode"), "Goose is refused with a reason that names the way out")
        XCTAssertNil(CrewSetup.unavailable(.opencode))
    }

    // MARK: Crew (item 1)

    func test_ONR131_activeAndEachChangeTakeOpenCodeNeverHermes() {
        let roles = CompanionRoles.load(path: shipped)
        let crew = CrewSetup(companions: [Companion(role: "reviewer", agent: .opencode, model: spec),
                                          Companion(role: "verifier", agent: .hermes),
                                          Companion(role: "reviewer", agent: .codex)])
        XCTAssertEqual(crew.eachChange(roles: roles).map(\.agent), [.opencode, .codex])
        XCTAssertEqual(crew.active(lead: .claude, enabled: { _ in true }, roles: roles).map(\.agent), [.opencode, .codex])
        XCTAssertEqual(crew.active(lead: .claude, enabled: { _ in true }, roles: roles).first?.model, spec, "the companion keeps its model")
        XCTAssertEqual(crew.active(lead: .opencode, enabled: { _ in true }, roles: roles).map(\.agent), [.codex],
                       "never on the lead's own agent: an open-weight lead gets no OpenCode companion")
    }

    func test_ONR131_crewTabNamesAnOpenWeightCompanionByItsModelAndSaysWhyHermesDoesNotRun() {
        let roles = CompanionRoles.load(path: shipped)
        var o = SessionOrchestration(adversarialReviewEnabled: true, reviewerAgent: .codex)
        o.crew = CrewSetup(companions: [Companion(role: "reviewer", agent: .opencode, model: spec), Companion(role: "verifier", agent: .hermes)])
        let s = CrewSummary.of(o, roles: roles, delegated: 0)
        XCTAssertEqual(s.companions[0].now, "waiting for the next change")
        XCTAssertTrue(s.companions[1].now.hasPrefix("not run: Hermes is an Operator"), s.companions[1].now)
        let fenced = CrewSummary.of(o, roles: roles, delegated: 0, fenced: true)
        XCTAssertEqual(fenced.companions[0].fence, "read-only · scratch", "an OpenCode companion has a real fence")
        let m = OpenWeightModels.route(spec)!
        XCTAssertEqual(o.crew!.summary(roles: roles), "Reviewer · \(m.displayName) · \(m.provider.displayName) + Verifier · Hermes")
        XCTAssertEqual(CrewPresetPlan.line([Companion(role: "reviewer", agent: .opencode, model: spec)], roles: roles),
                       "Reviewer · \(m.displayName) · \(m.provider.displayName)")
    }

    // MARK: Old records still decode

    func test_ONR131_crewsAndSessionsSavedBeforeStillDecode() throws {
        let old = #"{"companions":[{"id":"c","role":"reviewer","agent":"codex"}],"roundsPerChange":2,"subagents":{"mode":"managed","cap":2,"allowed":["codex","claude"],"auto":false}}"#
        let c = try JSONDecoder().decode(CrewSetup.self, from: Data(old.utf8))
        XCTAssertNil(c.subagents.models); XCTAssertNil(c.subagents.openCode)
        XCTAssertEqual(c.subagents.allowed, [.codex, .claude])
        XCTAssertNil(c.subagents.model(for: .codex))
        XCTAssertEqual(c.subagents.model(for: .opencode), spec, "an OpenCode helper with no saved model gets the default")
        // The new fields round-trip.
        var n = c
        n.subagents = SubagentPolicy(mode: .managed, cap: 2, allowed: [.opencode], models: ["opencode": spec],
                                     openCode: OpenCodeSetup(binary: "/opt/oc/opencode", keyFiles: ["fireworks": "/keys/fw"]))
        n.companions = [Companion(id: "o", role: "reviewer", agent: .opencode, model: spec)]
        XCTAssertEqual(try JSONDecoder().decode(CrewSetup.self, from: JSONEncoder().encode(n)), n)
        // A session saved before has no OpenCode run; one with it round-trips.
        let s = Session(name: "x", agent: .codex, repoPath: "/p")
        var dict = try JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as! [String: Any]
        dict.removeValue(forKey: "openCodeRun")
        XCTAssertNil(try JSONDecoder().decode(Session.self, from: JSONSerialization.data(withJSONObject: dict)).openCodeRun)
        var r = Session(name: "r", agent: .opencode, repoPath: "/p")
        r.openCodeRun = RoleProfile.openCodeCompanion(model: nil, setup: OpenCodeSetup(), leadTree: "/lead", scratch: "/s", verdictRoot: "/v")
        XCTAssertEqual(try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(r)).openCodeRun, r.openCodeRun)
    }

    // MARK: Pickers (item 2)

    func test_ONR131_pickersGroupSubscriptionsThenOpenWeightAndNeverOfferOperators() {
        let g = CrewPicker.groups(enabled: [.claude, .codex, .hermes, .opencode, .goose, .shell], excluded: [.claude])
        XCTAssertEqual(g.map(\.title), ["Subscriptions", "Open-weight"])
        XCTAssertEqual(g[0].picks.map(\.agent), [.codex], "Hermes, Goose, terminals and OpenCode are not subscription picks")
        XCTAssertEqual(g[1].picks.count, OpenWeightModels.offered.count)
        XCTAssertTrue(g[1].picks.allSatisfy { $0.agent == .opencode && OpenWeightModels.route($0.model) != nil })
        XCTAssertEqual(Set(g[1].picks.map(\.id)).count, g[1].picks.count, "Together and OpenRouter share a model id: picks stay distinct")
        XCTAssertEqual(CrewPicker.groups(enabled: [.codex], excluded: [.opencode]).map(\.title), ["Subscriptions"],
                       "OpenCode already checking (or leading): no open-weight group")
        XCTAssertEqual(CrewPick(agent: .opencode, model: spec).title, OpenWeightModels.label(spec))
        XCTAssertEqual(CrewPick(agent: .kimi).title, "Kimi")
    }

    func test_ONR131_openWeightModelsAreNewSessionsOpenWeightList() {
        XCTAssertFalse(OpenWeightModels.offered.isEmpty)
        XCTAssertTrue(OpenWeightModels.offered.allSatisfy { HostedModel.notOffered[$0.id] == nil })
        XCTAssertTrue(spec.hasPrefix("fireworks-ai/accounts/fireworks/models/"), spec)
        XCTAssertEqual(OpenWeightModels.route(spec)?.provider, .fireworks)
        XCTAssertNil(OpenWeightModels.route("fireworks-ai/accounts/fireworks/models/inkling-2-mini"), "a model left out is not offered")
        XCTAssertNil(OpenWeightModels.route("anthropic/claude"))
        XCTAssertEqual(OpenWeightModels.openCodeProvider(.together), "togetherai")
        XCTAssertEqual(OpenWeightModels.keyVariable(.openrouter), "OPENROUTER_API_KEY")
    }

    // MARK: Delegation (item 3)

    func test_ONR131_delegationCommandRunsOpenCodeFencedToItsWorktree() throws {
        let setup = OpenCodeSetup(binary: "/opt/oc/opencode", keyFiles: ["fireworks": "/keys/fw.key"])
        let argv = try XCTUnwrap(Delegation.command(agent: .opencode, model: nil, task: "fix it", cwd: "/w/tree", openCode: setup, home: "/h/1"))
        // Claude review #3: the key is read outside the fence, which then starts sandbox-exec around OpenCode.
        XCTAssertEqual(argv.first, OpenCodeLauncher.shell)
        XCTAssertTrue(argv.contains("/usr/bin/sandbox-exec"))
        XCTAssertLessThan(argv.firstIndex(of: "/keys/fw.key")!, argv.firstIndex(of: "/usr/bin/sandbox-exec")!)
        XCTAssertTrue(argv.contains { $0.hasPrefix("R") && $0.hasSuffix("=/keys") }, "the key file's folder is read-protected inside the fence")
        XCTAssertTrue(argv.contains { $0.hasSuffix("/.ssh") && $0.hasPrefix("R") }, "~/.ssh is read-protected")
        XCTAssertEqual(Array(argv.suffix(9)), ["/opt/oc/opencode", "run", "--dir", "/w/tree", "--agent", "oneroof", "-m", spec, "fix it"])
        XCTAssertTrue(argv.contains("W0=/w/tree"), "the worktree is the first writable folder")
        XCTAssertTrue(argv.contains("W1=/h/1"), "then the helper's private OpenCode home")
        XCTAssertFalse(argv.contains { $0.hasPrefix("W") && $0.contains("/keys") }, "the key folder is never writable")
        let sh = try XCTUnwrap(argv.firstIndex(of: "/bin/sh"))
        XCTAssertEqual(argv[sh + 3], "oneroof-opencode")
        XCTAssertEqual(argv[sh + 4], "/keys/fw.key", "the key file's path, never its value")
        XCTAssertEqual(argv[sh + 5], "FIREWORKS_API_KEY")
        // A model the lead names; an unknown model gives no command.
        let together = OpenWeightModels.offered.first { $0.provider == .together }!
        let t = try XCTUnwrap(Delegation.command(agent: .opencode, model: OpenWeightModels.spec(together), task: "x", cwd: "/w", openCode: setup, home: "/h"))
        XCTAssertTrue(t.contains("TOGETHER_API_KEY")); XCTAssertEqual(t[t.firstIndex(of: "/bin/sh")! + 4], "", "no Together key saved: none passed")
        XCTAssertNil(Delegation.command(agent: .opencode, model: "made-up/model", task: "x"))
        XCTAssertNil(Delegation.command(agent: .goose, model: nil, task: "x"))
        XCTAssertNil(Delegation.command(agent: .hermes, model: nil, task: "x"))
        XCTAssertEqual(Delegation.command(agent: .codex, model: nil, task: "t"), ["codex", "exec", "--sandbox", "workspace-write", "t"], "unchanged")
    }

    func test_ONR131_theDoorAllowsOpenCodeRefusesHermesAndGooseWithAReason() {
        let p = SubagentPolicy(mode: .managed, cap: 3, allowed: [.opencode, .codex, .hermes, .goose])
        XCTAssertNil(Delegation.refusal(policy: p, agent: .opencode, started: 0))
        XCTAssertNil(Delegation.refusal(policy: p, agent: .opencode, started: 0, fenced: true), "OpenCode has a helper fence")
        XCTAssertTrue(Delegation.refusal(policy: p, agent: .hermes, started: 0)!.contains("Operator"))
        XCTAssertTrue(Delegation.refusal(policy: p, agent: .goose, started: 0)!.contains("Goose cannot be a companion or a helper yet"))
        XCTAssertTrue(Delegation.brief(SubagentPolicy(mode: .managed, cap: 1, allowed: [.opencode])).contains { $0.contains("opencode:\(spec)") })
        XCTAssertFalse(Delegation.brief(SubagentPolicy(mode: .managed, cap: 1, allowed: [.codex])).contains { $0.contains("Open-weight") })
    }

    func test_ONR131_anOpenWeightRunNeedsAVerifiedModelAndAKey() {
        let none = OpenCodeSetup()
        XCTAssertTrue(OpenCodeLauncher.problem(model: "x/y", setup: none)!.contains("verified open-weight"))
        XCTAssertTrue(OpenCodeLauncher.problem(model: spec, setup: none)!.contains("No Fireworks key"))
        XCTAssertNil(OpenCodeLauncher.problem(model: spec, setup: OpenCodeSetup(keyFiles: ["fireworks": "/k"])))
        XCTAssertNil(OpenCodeLauncher.problem(model: spec, setup: none, env: ["FIREWORKS_API_KEY": "set"]), "a key in the environment is enough")
        let c = HostedConnection(name: "fw", provider: .fireworks, model: "accounts/fireworks/models/glm-5p3-flash", keyFile: "~/keys/fw")
        let s = OpenCodeSetup.from(connections: [c], runtime: HostedRuntimeConfiguration(pythonExecutable: "/p", kitDirectory: "/k",
                                   nativeExecutables: ["opencode": "/rt/bin/opencode"], storageDirectory: "/s"))
        XCTAssertEqual(s.binary, "/rt/bin/opencode")
        XCTAssertEqual(s.keyFile(for: .fireworks), Workspace.expand("~/keys/fw"))
        XCTAssertNil(s.keyFile(for: .together))
        XCTAssertEqual(OpenCodeSetup.from(connections: [], runtime: nil).binary, "opencode")
    }

    // MARK: Fences (item 4)

    func test_ONR131_openCodeHasACompanionAndAHelperFence() {
        XCTAssertNil(RoleProfile.companion(agent: .opencode, leadTree: "/l", scratch: "/s", verdictFolder: "/v").unavailable)
        XCTAssertNil(RoleProfile.helper(agent: .opencode).unavailable)
        XCTAssertTrue(RoleProfile.companion(agent: .hermes, leadTree: "/l", scratch: "/s", verdictFolder: "/v").unavailable!.contains("Operator"))
        XCTAssertTrue(RoleProfile.companion(agent: .goose, leadTree: "/l", scratch: "/s", verdictFolder: "/v").unavailable!.contains("Goose"))
        XCTAssertTrue(RoleProfile.helper(agent: .goose).unavailable!.contains("Goose"))
        XCTAssertTrue(RoleProfile.helper(agent: .hermes).unavailable!.contains("Operator"))
        let run = RoleProfile.openCodeCompanion(model: " ", setup: OpenCodeSetup(), leadTree: "/lead", scratch: "/s/c1", verdictRoot: "/s")
        XCTAssertEqual(run.model, spec, "no model picked: the default open-weight model")
        XCTAssertEqual(run.readTree, "/lead"); XCTAssertEqual(run.writable, ["/s/c1", "/s"]); XCTAssertEqual(run.role, .companion)
    }

    func test_ONR131_openCodePermissionConfigIsReadOnlyForACompanionWorktreeOnlyForAHelper() throws {
        func perm(_ role: AgentRole) throws -> (top: [String: Any], agent: [String: Any], raw: String) {
            let raw = OpenCodeLauncher.config(role: role)
            let o = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
            let top = try XCTUnwrap(o["permission"] as? [String: Any])
            let agent = try XCTUnwrap(((o["agent"] as? [String: Any])?["oneroof"] as? [String: Any])?["permission"] as? [String: Any])
            return (top, agent, raw)
        }
        let c = try perm(.companion)
        XCTAssertEqual(NSDictionary(dictionary: c.top), NSDictionary(dictionary: c.agent), "the oneroof agent carries the same rules")
        let bash = try XCTUnwrap(c.top["bash"] as? [String: String])
        XCTAssertEqual(bash["*"], "deny"); XCTAssertEqual(bash["git diff*"], "allow"); XCTAssertNil(bash["rm *"])
        XCTAssertLessThan(c.raw.range(of: "\"*\":\"deny\"")!.lowerBound, c.raw.range(of: "\"git diff*\":\"allow\"")!.lowerBound,
                          "\"*\" comes first: in OpenCode the last matching pattern wins")
        for k in ["webfetch", "websearch", "task"] { XCTAssertEqual(c.top[k] as? String, "deny", k) }
        XCTAssertEqual(c.top["external_directory"] as? String, "allow", "it reads the lead's tree; the write fence stops edits there")
        let h = try perm(.helper)
        let hb = try XCTUnwrap(h.top["bash"] as? [String: Any], "a helper's shell: everything except pushing and network tools")
        XCTAssertEqual(hb["*"] as? String, "allow")
        for c in ["git push*", "curl *", "wget *", "ssh *"] { XCTAssertEqual(hb[c] as? String, "deny", c) }
        XCTAssertFalse(OpenCodeLauncher.readOnlyBash.contains { $0.hasPrefix("find") }, "a companion has no find (-exec)")
        XCTAssertEqual(h.top["external_directory"] as? String, "deny", "a helper stays in its worktree")
        XCTAssertEqual(h.top["task"] as? String, "deny", "no helpers of its own: the cap holds")
        XCTAssertTrue(JSON.quote("a\"b\\c\nd").hasPrefix("\"a\\\"b\\\\c\\nd"))
    }

    func test_ONR131_companionLaunchPlanRunsOpenCodeInItsScratchFolderNotTheHostedLauncher() throws {
        let scratch = Workspace.projectsRoot + "/labs/oneroof/scratchpad/review-loops/s1/companions/c1"
        var s = Session(name: "Reviewer · OpenCode: S", agent: .opencode, repoPath: Workspace.projectsRoot + "/labs/oneroof",
                        openingMessage: "Wait for the first change")
        s.workFolder = scratch
        s.openCodeRun = RoleProfile.openCodeCompanion(model: spec, setup: OpenCodeSetup(binary: "/rt/opencode"),
                                                      leadTree: s.repoPath, scratch: scratch, verdictRoot: Workspace.projectsRoot + "/labs/oneroof/scratchpad/review-loops/s1")
        guard case .success(let spec0) = LaunchPlan.spec(s, stored: [s], deliverOpening: true) else { return XCTFail("refused") }
        XCTAssertEqual(spec0.executableOverride, OpenCodeLauncher.shell)   // Claude review #3: key read outside the fence
        XCTAssertTrue(spec0.args.contains("/usr/bin/sandbox-exec"))
        XCTAssertEqual(Array(spec0.args.suffix(6)), ["/rt/opencode", "--agent", "oneroof", "-m", spec, OpenCodeLauncher.realPath(scratch)],
                       "the TUI, so each round's prompt is typed into the same companion")
        XCTAssertEqual(spec0.cwd, scratch)
        XCTAssertEqual(spec0.opening, "Wait for the first change")
        XCTAssertTrue(spec0.args.contains { $0.hasPrefix("W") && $0.hasSuffix("/.opencode-home") }, "its OpenCode home is in its fence")
        // Without a run it is a hosted session as before (and needs its guarded launch).
        s.openCodeRun = nil
        guard case .failure(.hostedSetupRequired) = LaunchPlan.spec(s, stored: [s]) else { return XCTFail("a lead still needs the hosted launcher") }
        // A model One Roof does not offer is refused, not run.
        s.openCodeRun = OpenCodeRun(role: .companion, model: "x/y", setup: OpenCodeSetup(), readTree: nil, writable: [])
        guard case .failure(.openCode(let why)) = LaunchPlan.spec(s, stored: [s]) else { return XCTFail() }
        XCTAssertTrue(why.contains("verified open-weight"))
    }

    /// The real fence, end to end: the launch shell and macOS write fence run a stand-in for OpenCode that reports what it
    /// got and tries to write inside and outside its fence.
    func test_ONR131_theFenceLetsOpenCodeWriteOnlyItsFoldersAndHandsItTheKeyByEnvironment() throws {
        guard FileManager.default.isExecutableFile(atPath: OpenCodeLauncher.sandbox) else { throw XCTSkip("no sandbox-exec on this machine") }
        let fm = FileManager.default
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("onr131-" + UUID().uuidString)
        // Outside temp (temp is writable inside the fence): the package's own build folder.
        let outside = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../.build/onr131-outside-" + UUID().uuidString).standardized
        defer { try? fm.removeItem(at: tmp); try? fm.removeItem(at: outside) }
        let work = tmp.appendingPathComponent("worktree"), home = tmp.appendingPathComponent("home"), cache = tmp.appendingPathComponent("cache")
        for d in [work, home, cache, outside] { try fm.createDirectory(at: d, withIntermediateDirectories: true) }
        let key = tmp.appendingPathComponent("fw.key")
        try Data("sk-test-123\n".utf8).write(to: key)
        let fake = tmp.appendingPathComponent("opencode")
        try Data("""
        #!/bin/sh
        # opencode run --dir <worktree> …: report into the worktree
        out="$3"
        {
          echo "key=$FIREWORKS_API_KEY"
          echo "xdg=$XDG_CONFIG_HOME"
          case "$OPENCODE_CONFIG_CONTENT" in *'"oneroof"'*) echo "config=yes";; *) echo "config=no";; esac
          if echo inside > "$out/inside.txt" 2>/dev/null; then echo "inside=ok"; else echo "inside=refused"; fi
          if echo outside > "\(outside.path)/outside.txt" 2>/dev/null; then echo "outside=WRITTEN"; else echo "outside=refused"; fi
        } > "$out/report.txt"
        """.utf8).write(to: fake)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        let setup = OpenCodeSetup(binary: fake.path, keyFiles: ["fireworks": key.path])
        let argv = try OpenCodeLauncher.argv(role: .helper, model: spec, setup: setup, workFolder: work.path, writable: [],
                                             home: home.path, cache: cache.path, task: "do it").get()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: argv[0]); p.arguments = Array(argv.dropFirst())
        let err = Pipe(); p.standardError = err
        try p.run(); p.waitUntilExit()
        let stderr = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        if p.terminationStatus != 0, stderr.contains("sandbox_apply") { throw XCTSkip("already inside a sandbox: \(stderr)") }
        XCTAssertEqual(p.terminationStatus, 0, stderr)
        let report = try String(contentsOf: work.appendingPathComponent("report.txt"), encoding: .utf8)
        XCTAssertTrue(report.contains("key=sk-test-123\n"), report)
        XCTAssertTrue(report.contains("xdg=\(OpenCodeLauncher.realPath(home.path))/config"), report)
        XCTAssertTrue(report.contains("config=yes"), report)
        XCTAssertTrue(report.contains("inside=ok"), report)
        XCTAssertTrue(report.contains("outside=refused"), "the macOS fence stops writes outside the worktree: \(report)")
        XCTAssertFalse(fm.fileExists(atPath: outside.appendingPathComponent("outside.txt").path))
        XCTAssertFalse(argv.contains("sk-test-123"), "the key value never appears in argv")
    }
}
