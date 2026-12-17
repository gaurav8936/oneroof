import XCTest
@testable import OneRoofCore

/// LAB-1600: one permission mode per agent, set once in Settings, Auto by default, mapped to each CLI's real flags.
final class PermissionModeTests: XCTestCase {
    func test_LAB1600_claudeFlags() {
        XCTAssertEqual(PermissionMode.manual.args(for: .claude), ["--permission-mode", "manual"])
        XCTAssertEqual(PermissionMode.plan.args(for: .claude), ["--permission-mode", "plan"])
        XCTAssertEqual(PermissionMode.auto.args(for: .claude), ["--permission-mode", "auto"])
    }

    func test_LAB1600_codexFlags() {
        XCTAssertEqual(PermissionMode.manual.args(for: .codex), ["--ask-for-approval", "on-request"])
        XCTAssertEqual(PermissionMode.plan.args(for: .codex), ["--sandbox", "read-only", "--ask-for-approval", "on-request"])
        XCTAssertEqual(PermissionMode.auto.args(for: .codex), ["--approve-for-me"])
        XCTAssertEqual(PermissionMode.plan.label(for: .codex), "Read only")
    }

    func test_LAB1600_kimiGeminiAntigravityFlags() {
        XCTAssertEqual(PermissionMode.manual.args(for: .kimi), [])
        XCTAssertEqual(PermissionMode.plan.args(for: .kimi), ["--plan"])
        XCTAssertEqual(PermissionMode.auto.args(for: .kimi), ["--yolo"])
        XCTAssertEqual(PermissionMode.manual.args(for: .gemini), ["--approval-mode", "default"])
        XCTAssertEqual(PermissionMode.plan.args(for: .gemini), ["--approval-mode", "plan"])
        XCTAssertEqual(PermissionMode.auto.args(for: .gemini), ["--approval-mode", "yolo"])
        XCTAssertEqual(PermissionMode.manual.args(for: .agy), [])
        XCTAssertEqual(PermissionMode.plan.args(for: .agy), ["--mode", "plan"])
        XCTAssertEqual(PermissionMode.auto.args(for: .agy), ["--mode", "auto"])
        for m in PermissionMode.allCases { XCTAssertEqual(m.args(for: .shell), []) }
    }

    func test_LAB2169_newProfilesStartInManualOlderProfilesKeepAutoAndFull() throws {
        let s = AppSettings()   // a new profile (public 2.0.3)
        for a in AgentKind.allCases where a.isAgent { XCTAssertEqual(s.permissionMode(for: a), .manual, a.rawValue) }
        // Settings saved before 2.0.3 with no mode stored keep the old defaults (LAB-1600 Auto, LAB-1935 Antigravity Full)…
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        for a in AgentKind.allCases where a.isAgent {
            XCTAssertEqual(old.permissionMode(for: a), a.isHosted ? .manual : (a == .agy ? .full : .auto), a.rawValue)
        }
        // …written into the profile, so they survive the next save and load.
        let again = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(old))
        XCTAssertEqual(again.permissionMode(for: .claude), .auto)
        XCTAssertEqual(again.permissionDefaultsVersion, 2)
        // A new profile saved and loaded stays Manual (the migration does not run on it).
        let fresh = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(fresh.permissionMode(for: .claude), .manual)
        // The owner's real path: a profile saved at version 1 with some modes chosen keeps them; only the rest are filled.
        let v1 = try JSONDecoder().decode(AppSettings.self, from: Data(
            #"{"permissionDefaultsVersion":1,"permissionModes":{"codex":"manual","agy":"auto"}}"#.utf8))
        XCTAssertEqual(v1.permissionMode(for: .codex), .manual)
        XCTAssertEqual(v1.permissionMode(for: .agy), .auto)
        for a in [AgentKind.claude, .gemini, .kimi] { XCTAssertEqual(v1.permissionMode(for: a), .auto, a.rawValue) }
        for a in AgentKind.allCases where a.isHosted { XCTAssertEqual(v1.permissionMode(for: a), .manual, a.rawValue) }
        XCTAssertNil(v1.permissionModes[AgentKind.shell.rawValue])
        XCTAssertEqual(v1.permissionDefaultsVersion, 2)
    }

    func test_LAB1600_choiceRoundTripsThroughSettings() throws {
        var s = AppSettings()
        s.permissionModes["codex"] = .manual
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.permissionMode(for: .codex), .manual)
        XCTAssertEqual(back.permissionMode(for: .claude), .manual)   // LAB-2169: a new profile's default
    }

    func test_LAB1600_sessionLaunchesWithItsMode() {
        var s = Session(name: "x", agent: .claude, repoPath: "/tmp", model: "opus")
        s.permissionMode = .auto
        XCTAssertEqual(s.launchArgs, ["--model", "opus", "--permission-mode", "auto"])
        s.agent = .gemini
        XCTAssertEqual(s.launchArgs, ["--model", "opus", "--approval-mode", "yolo"])
    }

    func test_LAB1600_explicitArgsAreNotDoubled() {
        var s = Session(name: "x", agent: .claude, repoPath: "/tmp", agentArgs: ["--permission-mode", "plan"])
        s.permissionMode = .auto
        XCTAssertEqual(s.launchArgs, ["--permission-mode", "plan"])
        s.agentArgs = ["--permission-mode=acceptEdits"]
        XCTAssertEqual(s.launchArgs, ["--permission-mode=acceptEdits"])
        s.agentArgs = ["--dangerously-skip-permissions"]
        XCTAssertEqual(s.launchArgs, ["--dangerously-skip-permissions"])
        XCTAssertTrue(PermissionMode.hasExplicit(["-a", "never"], agent: .codex))
        XCTAssertTrue(PermissionMode.hasExplicit(["--yolo"], agent: .kimi))
        XCTAssertTrue(PermissionMode.hasExplicit(["--approval-mode=auto_edit"], agent: .gemini))
        XCTAssertTrue(PermissionMode.hasExplicit(["--mode", "accept-edits"], agent: .agy))
        XCTAssertFalse(PermissionMode.hasExplicit(["--resume", "abc"], agent: .claude))
        // Unrelated arguments stay and the mode follows them; a resume keeps the mode.
        s.agentArgs = ClaudeResume.args(["--verbose"], sessionId: "abc")
        XCTAssertEqual(s.launchArgs, ["--verbose", "--resume", "abc", "--permission-mode", "auto"])
    }

    func test_LAB1600_olderRowsLaunchUnchanged() throws {
        let json = #"{"id":"1","name":"old","agent":"claude","repoPath":"/tmp","agentArgs":["--resume","r"]}"#
        let s = try JSONDecoder().decode(Session.self, from: Data(json.utf8))
        XCTAssertNil(s.permissionMode)
        XCTAssertEqual(s.launchArgs, ["--resume", "r"])
        XCTAssertNil(PermissionBadge.label(for: s))
    }

    func test_LAB1600_sessionRoundTripsItsMode() throws {
        var s = Session(name: "x", agent: .kimi, repoPath: "/tmp")
        s.permissionMode = .plan
        let back = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.permissionMode, .plan)
        XCTAssertEqual(back.launchArgs, ["--plan"])
    }

    func test_LAB1600_badgeShowsTheModeInUse() {
        var s = Session(name: "x", agent: .codex, repoPath: "/tmp")
        s.permissionMode = .auto
        XCTAssertEqual(PermissionBadge.label(for: s), "Auto")
        s.agentArgs = ["--sandbox", "read-only", "--ask-for-approval", "on-request"]
        XCTAssertEqual(PermissionBadge.label(for: s), "Read only")
        s.agentArgs = ["-a", "never"]
        XCTAssertEqual(PermissionBadge.label(for: s), "Custom")
        var c = Session(name: "y", agent: .claude, repoPath: "/tmp", agentArgs: ["--permission-mode", "plan"])
        XCTAssertEqual(PermissionBadge.label(for: c), "Plan")
        c.agent = .shell
        XCTAssertNil(PermissionBadge.label(for: c))
    }

    func test_LAB1600_detectMatchesEachMode() {
        for a in AgentKind.allCases where a.isAgent {
            for m in PermissionMode.allCases where !m.args(for: a).isEmpty {
                // LAB-1935: Gemini's Full is its Auto flag (yolo), so it reads as Auto.
                let expected: PermissionMode = (a == .gemini && m == .full) ? .auto : m
                XCTAssertEqual(PermissionMode.detect(m.args(for: a), agent: a), expected, "\(a.rawValue) \(m.rawValue)")
                XCTAssertTrue(PermissionMode.hasExplicit(m.args(for: a), agent: a), "\(a.rawValue) \(m.rawValue)")
            }
        }
    }

    // LAB-1935 (owner 10-31): Full = each CLI's real never-ask flag (checked against --help 10-31).
    func test_LAB1935_fullFlagsPerAgent() {
        XCTAssertEqual(PermissionMode.full.args(for: .claude), ["--dangerously-skip-permissions"])
        XCTAssertEqual(PermissionMode.full.args(for: .codex), ["--dangerously-bypass-approvals-and-sandbox"])
        XCTAssertEqual(PermissionMode.full.args(for: .kimi), ["--auto"])
        XCTAssertEqual(PermissionMode.full.args(for: .gemini), ["--approval-mode", "yolo"])
        XCTAssertEqual(PermissionMode.full.args(for: .agy), ["--dangerously-skip-permissions"])
        XCTAssertEqual(PermissionMode.full.args(for: .opencode), [])
        XCTAssertEqual(PermissionMode.full.label, "Full")
        // Every Full flag is one the app recognises as setting a mode, so a session's own copy is never doubled.
        // A kind whose process owns the terminal (hosted, Hermes) has no CLI flags: its host owns approvals.
        for a in AgentKind.allCases where a.isAgent && !a.ownsTerminal {
            XCTAssertTrue(PermissionMode.hasExplicit(PermissionMode.full.args(for: a), agent: a), a.rawValue)
        }
        XCTAssertEqual(PermissionMode.detect(["--dangerously-skip-permissions"], agent: .agy), .full)
        XCTAssertEqual(PermissionMode.detect(["--auto"], agent: .kimi), .full)
        XCTAssertEqual(PermissionMode.detect(["--approval-mode", "yolo"], agent: .gemini), .auto)
    }

    func test_LAB1935_antigravityInFullLaunchesWithoutPrompts() throws {
        // LAB-2169: only a profile from before 2.0.3 starts Antigravity in Full by default.
        let s = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(s.permissionMode(for: .agy), .full)
        var row = Session(name: "x", agent: .agy, repoPath: "/tmp")
        row.permissionMode = s.permissionMode(for: .agy)
        XCTAssertEqual(row.launchArgs, ["--dangerously-skip-permissions"])
    }

    func test_LAB1935_savedAutoForAntigravityMovesToFullOnceThenStaysTheOwnersChoice() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"permissionModes":{"agy":"auto","claude":"manual"}}"#.utf8))
        XCTAssertEqual(old.permissionMode(for: .agy), .full)
        XCTAssertEqual(old.permissionMode(for: .claude), .manual)
        var s = old
        s.permissionModes["agy"] = .auto                      // the owner switches it back
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.permissionMode(for: .agy), .auto)  // and it stays
        let plan = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"permissionModes":{"agy":"plan"}}"#.utf8))
        XCTAssertEqual(plan.permissionMode(for: .agy), .plan)  // a deliberate non-Auto choice is kept
    }

    func test_LAB1935_ownersFlagsReplaceTheModesFlagsAndRoundTrip() throws {
        var s = AppSettings()
        XCTAssertNil(s.permissionFlags(for: .agy, mode: .full))
        s.permissionFlags["agy.full"] = "--dangerously-skip-permissions --mode accept-edits"
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.permissionFlags(for: .agy, mode: .full), ["--dangerously-skip-permissions", "--mode", "accept-edits"])
        XCTAssertEqual(back.effectiveFlags(for: .agy, mode: .auto), ["--mode", "auto"])
        var row = Session(name: "x", agent: .agy, repoPath: "/tmp")
        row.permissionMode = .full
        row.permissionFlags = back.permissionFlags(for: .agy, mode: .full)
        XCTAssertEqual(row.launchArgs, ["--dangerously-skip-permissions", "--mode", "accept-edits"])
        let saved = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(row))
        XCTAssertEqual(saved.launchArgs, row.launchArgs)
        s.permissionFlags["agy.full"] = "   "
        XCTAssertNil(s.permissionFlags(for: .agy, mode: .full))   // blank = standard flags
    }
    /// ONR-112: "No waiting" starts a lead left on Manual in Auto (Claude, Codex, Antigravity); every other choice,
    /// and every agent with no fenced Auto, keeps its mode; off, nothing changes.
    func test_ONR112_noWaitingStartsManualLeadsInAuto() {
        var s = AppSettings()
        XCTAssertEqual(s.permissionMode(for: .claude), .manual)          // a new profile
        XCTAssertEqual(s.launchPermissionMode(for: .claude), .manual)    // off: unchanged
        s.noWaitingTrustAndFences = true
        for a in [AgentKind.claude, .codex, .agy] { XCTAssertEqual(s.launchPermissionMode(for: a), .auto, a.rawValue) }
        for a in [AgentKind.kimi, .gemini] { XCTAssertEqual(s.launchPermissionMode(for: a), .manual, a.rawValue) }
        XCTAssertEqual(s.permissionMode(for: .claude), .manual)          // the saved choice itself is not rewritten
        s.permissionModes[AgentKind.claude.rawValue] = .plan
        s.permissionModes[AgentKind.codex.rawValue] = .full
        XCTAssertEqual(s.launchPermissionMode(for: .claude), .plan)
        XCTAssertEqual(s.launchPermissionMode(for: .codex), .full)
        XCTAssertEqual(PermissionMode.auto.args(for: .claude), ["--permission-mode", "auto"])
    }
    /// ONR-112 review R1 #1: a saved Auto override (Codex's sandbox bypass) is never used by an implicit promotion;
    /// the promoted session launches with Auto's standard, guarded flags. Picking Auto on purpose still uses it.
    func test_ONR112_R1_promotionUsesStandardAutoFlags_notTheSavedOverride() {
        var s = AppSettings()
        s.permissionFlags["codex.auto"] = "--dangerously-bypass-approvals-and-sandbox"
        s.permissionModes[AgentKind.codex.rawValue] = .manual
        s.noWaitingTrustAndFences = true
        let launch = s.launchPermission(for: .codex)
        XCTAssertEqual(launch.mode, .auto)
        XCTAssertNil(launch.flags)
        var row = Session(name: "x", agent: .codex, repoPath: "/tmp")
        row.permissionMode = launch.mode; row.permissionFlags = launch.flags
        XCTAssertEqual(row.launchArgs.suffix(1), ["--approve-for-me"])
        XCTAssertFalse(row.launchArgs.contains("--dangerously-bypass-approvals-and-sandbox"))
        // explicit Auto: the owner's override applies (unchanged behaviour)
        s.permissionModes[AgentKind.codex.rawValue] = .auto
        XCTAssertEqual(s.launchPermission(for: .codex).flags, ["--dangerously-bypass-approvals-and-sandbox"])
        // switch off, Manual saved with its own override: that override still applies
        s.permissionModes[AgentKind.codex.rawValue] = .manual
        s.noWaitingTrustAndFences = false
        s.permissionFlags["codex.manual"] = "--ask-for-approval untrusted"
        XCTAssertEqual(s.launchPermission(for: .codex).mode, .manual)
        XCTAssertEqual(s.launchPermission(for: .codex).flags, ["--ask-for-approval", "untrusted"])
    }

    /// ONR-112 review R1 #2/#3: previews (Work plan, iPad plan) and QA testers use the same resolver as launch, so a
    /// Claude saved as Manual shows and launches Auto with the switch on, Manual with it off.
    func test_ONR112_R1_previewAndQATesterMatchLaunch_switchOnAndOff() {
        var s = AppSettings()
        s.permissionModes[AgentKind.claude.rawValue] = .manual
        for on in [true, false] {
            s.noWaitingTrustAndFences = on
            let launch = s.launchPermission(for: .claude)
            XCTAssertEqual(s.launchPermissionMode(for: .claude).label(for: .claude), launch.mode.label(for: .claude))
            var tester = Session(name: "QA: x", agent: .claude, repoPath: "/tmp")
            tester.permissionMode = launch.mode; tester.permissionFlags = launch.flags
            XCTAssertEqual(Array(tester.launchArgs.suffix(2)), ["--permission-mode", on ? "auto" : "manual"])
        }
    }
}
