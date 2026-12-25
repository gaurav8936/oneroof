// ONR-155 · the iPhone's Crew choice (CrewLogic.swift): presets as the Mac works them out, the request body, problems.
import Foundation
var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FAIL", what) } }

let roles = [CrewRole.reviewer, CrewRole(id: "verifier", title: "Verifier", about: nil, trigger: "eachChange"),
             CrewRole(id: "plan-reviewer", title: "Plan reviewer", about: nil, trigger: "plan")]
let on = ["claude", "codex", "gemini", "agy", "kimi"]

// Solo: nothing to the Mac unless helpers are Manual.
var c = CrewChoice()
check(!c.viaMac, "solo + model subagents starts through the helper")
c.manual = true
check(c.viaMac, "manual helpers need the Mac")
check(c.line(lead: "claude", on: on, roles: roles) == "Nobody checks the work · up to 3 helpers", "solo line: \(c.line(lead: "claude", on: on, roles: roles))")

// Reviewed with Auto: the Mac picks; the line says Auto.
c = CrewChoice(); c.pick(.reviewed)
check(c.viaMac, "reviewed goes through the Mac")
check(c.line(lead: "claude", on: on, roles: roles) == "Reviewer · Auto · asks you after 3 rounds · subagents: the model's own", "reviewed line")

// Reviewed + verified with Codex reviewing: the verifier is Kimi (the Mac's verifier order), never the lead.
c = CrewChoice(); c.pick(.verified); c.reviewer = "codex"
check(c.companionsFor(lead: "claude", on: on).map(\.agent) == ["codex", "kimi"], "verified companions")
check(c.companionsFor(lead: "kimi", on: on).map(\.agent) == ["codex", "agy"], "verifier skips the lead")
check(c.line(lead: "claude", on: on, roles: roles).hasPrefix("Reviewer · Codex · Verifier · Kimi"), "verified line")

// Two reviewers: the second one is the next free agent in the Mac's order.
c.two = true
check(c.companionsFor(lead: "claude", on: on).map(\.agent) == ["codex", "agy", "kimi"], "two reviewers + verifier")

// Team turns Manual helpers on (cap 3) and sends the helper agents picked.
c = CrewChoice(); c.pick(.team); c.helpers = ["kimi", "codex"]
check(c.manual && c.cap == 3, "team = manual, 3")
let tb = c.body(agent: "claude", folder: "~/Projects/x", name: "n", prompt: "p", issue: "ONR-153")
check(tb["crew"] as? String == "team" && tb["subagents"] as? Int == 3 && tb["helpers"] as? String == "codex,kimi", "team body \(tb)")
check(tb["issue"] as? String == "ONR-153" && tb["review"] as? Bool == true, "issue + review in body")
check(tb["companions"] == nil, "no companions for a preset")

// A reviewer that became the lead goes back to Auto in the body.
c = CrewChoice(); c.pick(.reviewed); c.reviewer = "claude"
check(c.body(agent: "claude", folder: "", name: "", prompt: "", issue: nil)["reviewer"] as? String == "auto", "lead never reviews itself")
check(c.problem(lead: "claude", roles: roles) != nil, "reviewer == lead is a problem")

// Custom: starts from the preset (Auto resolved), then companions are sent in order as role:agent.
c = CrewChoice(); c.pick(.verified)
c.beginCustom(lead: "claude", on: on)
check(c.preset == .custom && c.companions.map(\.agent) == ["codex", "kimi"], "custom from verified: \(c.companions.map(\.agent))")
c.companions.append(CrewPick(role: "plan-reviewer", agent: "codex"))
check(c.problem(lead: "claude", roles: roles) == nil, "a plan role may share an agent that checks each change")
check(c.body(agent: "claude", folder: "", name: "", prompt: "", issue: nil)["companions"] as? String == "reviewer:codex,verifier:kimi,plan-reviewer:codex", "custom body")
check(c.nextAgent(role: roles[1], lead: "claude", on: on, roles: roles) == "agy", "next free each-change agent")
check(c.nextAgent(role: roles[2], lead: "claude", on: on, roles: roles) == "codex", "a plan role can reuse codex")
c.companions.append(CrewPick(role: "verifier", agent: "kimi"))
check(c.problem(lead: "claude", roles: roles) != nil, "kimi twice on each change")
c.companions = [CrewPick(role: "reviewer", agent: "claude")]
check(c.problem(lead: "claude", roles: roles) != nil, "custom companion on the lead")
c.companions = []
check(c.problem(lead: "claude", roles: roles) != nil, "custom with nobody")

// Only switched-on agents are offered.
check(CrewAgents.on(seats: ["claude", "shell", "kimi", "goose"]) == ["claude", "kimi"], "coding agents only")

// ONR-157 · agent groups in the list.
check(AgentGroupKind.of(reviewer: true, name: "Review R1") == .companions, "reviewer row is a companion")
check(AgentGroupKind.of(reviewer: nil, name: "delegate-tests") == .helpers, "delegate row is a helper")
check(AgentGroupKind.of(reviewer: false, name: "Explore") == .subagents, "other child is a subagent")
check(AgentGroupKind.summary([.helpers: 2, .companions: 1]) == "1 companion · 2 helpers", "summary order + plural")
check(AgentGroupKind.summary([.subagents: 1]) == "1 subagent", "one subagent")

// Review R1 (Codex #1): Team → Model never leaves Team saved (the Mac would give it 3 managed helpers).
c = CrewChoice(); c.pick(.team); c.manual = false
check(c.preset == .reviewed, "team → model becomes reviewed")
let mb = c.body(agent: "claude", folder: "", name: "", prompt: "", issue: nil)
check(mb["crew"] as? String == "reviewed" && mb["subagents"] as? Int == 0 && mb["helpers"] == nil, "model body: \(mb)")

// Review R1 (Codex #3): Auto + Two reviewers → two distinct non-lead reviewers after Edit crew, no problem.
for lead in ["claude", "codex", "kimi"] {
    for p in [CrewPreset.reviewed, .verified, .team] {
        var x = CrewChoice(); x.pick(p); x.two = true
        x.beginCustom(lead: lead, on: on)
        let agents = x.companions.map(\.agent)
        check(Set(agents).count == agents.count && !agents.contains(lead), "\(p) lead \(lead): distinct non-lead \(agents)")
        check(x.companions.filter { $0.role == "reviewer" }.count == 2, "\(p) lead \(lead): two reviewers")
        check(x.problem(lead: lead, roles: roles) == nil, "\(p) lead \(lead): no problem after conversion")
    }
}
var auto2 = CrewChoice(); auto2.pick(.reviewed); auto2.two = true
check(auto2.line(lead: "claude", on: on, roles: roles).hasPrefix("Reviewer · Auto + Auto"), "auto pair is the Mac's pick")

// Helpers: no list (every agent) vs an explicit, possibly empty, list.
var hx = CrewChoice(); hx.manual = true
check(hx.body(agent: "claude", folder: "", name: "", prompt: "", issue: nil)["helpers"] == nil, "no list sent = every agent")
hx.helpers = []
check(hx.problem(lead: "claude", roles: roles) != nil, "every helper switched off is a problem, never 'all'")
hx.helpers = ["kimi"]
check(hx.body(agent: "claude", folder: "", name: "", prompt: "", issue: nil)["helpers"] as? String == "kimi", "explicit list sent")

// Review R2 (Codex #1): few agents on: reviewers come first, a missing slot is said, never promised or dropped silently.
var few = CrewChoice(); few.pick(.verified)
check(few.companionsFor(lead: "claude", on: ["claude", "codex"]).map(\.role) == ["reviewer"], "only the reviewer fits")
check(few.line(lead: "claude", on: ["claude", "codex"], roles: roles).contains("no agent free for a verifier"), "missing verifier said")
few.beginCustom(lead: "claude", on: ["claude", "codex"])
check(few.companions.map(\.role) == ["reviewer"] && few.companions.map(\.agent) == ["codex"], "custom keeps the Codex reviewer: \(few.companions)")
check(few.problem(lead: "claude", roles: roles) == nil, "no problem")
var few2 = CrewChoice(); few2.pick(.verified); few2.two = true
let s2 = few2.slots(lead: "claude", on: ["claude", "codex", "kimi"])
check(s2.filled.map(\.role) == ["reviewer", "reviewer"] && s2.missing == ["verifier"], "two reviewers before the verifier: \(s2)")
var lone = CrewChoice(); lone.pick(.reviewed)
check(lone.problem(lead: "claude", roles: roles) == nil, "reviewed fine with agents on (problem has no 'on' list)")
check(lone.slots(lead: "claude", on: ["claude"]).filled.isEmpty, "nobody to review")
check(lone.problem(lead: "claude", roles: roles, on: ["claude"]) != nil, "nobody to review is a problem")
var named = CrewChoice(); named.pick(.verified); named.reviewer = "kimi"
check(named.companionsFor(lead: "claude", on: on).map(\.agent) == ["kimi", "agy"], "named reviewer, verifier skips it")

// Review R2 (Codex #2): seat and model go with the crew.
let sb = CrewChoice().body(agent: "claude", folder: "", name: "", prompt: "", issue: nil, seat: "Claude2", model: "claude-sonnet-5-5")
check(sb["seat"] as? String == "Claude2" && sb["model"] as? String == "claude-sonnet-5-5", "seat + model in body")
check(CrewChoice().body(agent: "claude", folder: "", name: "", prompt: "", issue: nil)["seat"] == nil, "no seat = Mac default")

// Review R3 (Codex #1): Kimi picked, then Kimi goes away (only Claude + Codex on): picker, preview and request agree.
var gone = CrewChoice(); gone.pick(.reviewed); gone.reviewer = "kimi"
let two2 = ["claude", "codex"]
check(!CrewChoice.reviewerChoices(lead: "claude", on: two2).map(\.0).contains("kimi"), "picker no longer offers kimi")
check(gone.line(lead: "claude", on: two2, roles: roles).hasPrefix("Reviewer · Auto"), "preview says Auto")
check(gone.body(agent: "claude", folder: "", name: "", prompt: "", issue: nil, on: two2)["reviewer"] as? String == "auto", "request says auto")
gone.reconcile(lead: "claude", on: two2)
check(gone.reviewer == "auto", "stored pick reconciled to auto")
var kept = CrewChoice(); kept.pick(.reviewed); kept.reviewer = "codex"; kept.reconcile(lead: "claude", on: two2)
check(kept.reviewer == "codex" && kept.body(agent: "claude", folder: "", name: "", prompt: "", issue: nil, on: two2)["reviewer"] as? String == "codex",
      "an available pick is kept and sent")
check(CrewChoice.reviewerChoices(lead: "claude", on: two2).map(\.0) == ["auto", "codex"], "rows: auto + codex")

// Review R6 (Codex #1): the Mac's second-reviewer rule (never Gemini; another vendor first). Claude leads, Codex picked,
// only Gemini left: no second reviewer (said), Gemini is the verifier; Custom keeps Codex reviewer + Gemini verifier.
let three = ["claude", "codex", "gemini"]
var r6 = CrewChoice(); r6.pick(.verified); r6.reviewer = "codex"; r6.two = true
let sl = r6.slots(lead: "claude", on: three)
check(sl.filled.map(\.role) == ["reviewer", "verifier"] && sl.filled.map(\.agent) == ["codex", "gemini"], "verified: codex reviewer, gemini verifier \(sl)")
check(sl.missing == ["second reviewer"], "the missing second reviewer is said")
check(r6.line(lead: "claude", on: three, roles: roles).contains("no agent free for a second reviewer"), "line flags it")
r6.beginCustom(lead: "claude", on: three)
check(r6.companions.map(\.role) == ["reviewer", "verifier"] && r6.companions.map(\.agent) == ["codex", "gemini"], "custom keeps them \(r6.companions)")
var r6b = CrewChoice(); r6b.pick(.reviewed); r6b.reviewer = "codex"; r6b.two = true
check(r6b.companionsFor(lead: "claude", on: three).map(\.agent) == ["codex"], "reviewed never promises gemini as second reviewer")
check(CrewAgents.secondReviewer(lead: "claude", first: "codex", on: three) == nil, "port: gemini is no second reviewer")
check(CrewAgents.secondReviewer(lead: "claude", first: "codex", on: on) == "agy", "port: another vendor first (agy before kimi)")
check(CrewAgents.secondReviewer(lead: "codex", first: "claude", on: ["codex", "claude", "kimi", "agy"]) == "agy", "port: order codex,claude,agy,kimi")
// Auto with only one second-reviewer candidate: the second is not promised.
var r6c = CrewChoice(); r6c.pick(.reviewed); r6c.two = true
check(r6c.slots(lead: "claude", on: three).missing == ["second reviewer"], "auto: one candidate, no promise")
check(r6c.slots(lead: "claude", on: ["claude", "codex", "kimi"]).filled.count == 2, "auto: two candidates, two reviewers")
// Every Custom conversion: distinct, not the lead, second reviewer (if any) is a Mac candidate, nothing promised is lost.
for set in [three, ["claude", "codex", "kimi"], on, ["claude", "gemini", "agy"], ["codex", "claude", "gemini", "kimi"]] {
    for lead in set {
        for p in [CrewPreset.reviewed, .verified, .team] {
            for t in [false, true] {
                var x = CrewChoice(); x.pick(p); x.two = t
                let promised = x.slots(lead: lead, on: set).filled.count
                x.beginCustom(lead: lead, on: set)
                let ag = x.companions.map(\.agent)
                let reviewers = x.companions.filter { $0.role == "reviewer" }.map(\.agent)
                check(x.companions.count == promised, "\(p) two=\(t) lead \(lead) \(set): promised \(promised) got \(ag)")
                check(Set(ag).count == ag.count && !ag.contains(lead), "\(p) two=\(t) lead \(lead) \(set): distinct non-lead \(ag)")
                check(reviewers.count < 2 || CrewAgents.secondOrder.contains(reviewers[1]), "second reviewer is a Mac candidate \(reviewers)")
            }
        }
    }
}

// Review R7 (Codex #1): Auto + Two reviewers with one candidate keeps the reviewer when converted to Custom.
for p in [CrewPreset.reviewed, .verified, .team] {
    var y = CrewChoice(); y.pick(p); y.two = true
    y.beginCustom(lead: "claude", on: ["claude", "codex"])
    check(y.companions.first?.agent == "codex" && y.companions.first?.role == "reviewer", "\(p): codex kept \(y.companions)")
    check(y.problem(lead: "claude", roles: roles, on: ["claude", "codex"]) == nil, "\(p): no empty-crew problem")
}
// Exhaustive: every non-empty subset of the five agents × every lead in it × Auto and every available first reviewer ×
// the three presets × Two reviewers off/on: Custom keeps exactly the preview's roles (in order), distinct, non-lead.
var cases = 0, bad = 0
for mask in 1..<(1 << CrewAgents.all.count) {
    let set = CrewAgents.all.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element)
    for lead in set {
        for rev in ["auto"] + set.filter({ $0 != lead }) {
            for p in [CrewPreset.reviewed, .verified, .team] {
                for t in [false, true] {
                    cases += 1
                    var x = CrewChoice(); x.pick(p); x.reviewer = rev; x.two = t
                    let preview = x.slots(lead: lead, on: set).filled.map(\.role)
                    x.beginCustom(lead: lead, on: set)
                    let ag = x.companions.map(\.agent)
                    let reviewers = x.companions.filter { $0.role == "reviewer" }.map(\.agent)
                    let ok = x.companions.map(\.role) == preview && Set(ag).count == ag.count && !ag.contains(lead)
                        && (reviewers.count < 2 || CrewAgents.secondOrder.contains(reviewers[1]))
                        && (preview.isEmpty || x.problem(lead: lead, roles: roles, on: set) == nil)
                    if !ok { bad += 1; if bad <= 5 { print("case", set, lead, rev, p, t, "preview", preview, "custom", x.companions.map { "\($0.role):\($0.agent)" }) } }
                }
            }
        }
    }
}
check(bad == 0, "exhaustive preview→Custom: \(bad) of \(cases) cases differ")
print("crew sweep: \(cases) cases")

// Review (Antigravity round 16): leaving Team resets Subagents to the model's own; previews never borrow Team's helpers.
for p in [CrewPreset.solo, .reviewed, .verified] {
    var t = CrewChoice(); t.pick(.team); t.pick(p)
    check(!t.manual, "\(p) after team: manual off")
    check(p != .solo || !t.viaMac, "solo after team: not through the Mac")
    var team = CrewChoice(); team.pick(.team)
    var pv = team; pv.pick(p)   // what CrewSection.previewLine does while Team is selected
    check(!pv.line(lead: "claude", on: on, roles: roles).contains("helpers"), "\(p) preview while Team is on: \(pv.line(lead: "claude", on: on, roles: roles))")
}

// Review (Antigravity round 26 #1): re-picking the selected row or Custom keeps Manual helpers.
for p in [CrewPreset.solo, .reviewed, .verified] {
    var k = CrewChoice(); k.pick(p); k.manual = true; k.pick(p)
    check(k.manual, "\(p) re-picked keeps manual")
}
var cu = CrewChoice(); cu.pick(.team); cu.beginCustom(lead: "claude", on: on); cu.pick(.custom)
check(cu.manual && cu.preset == .custom, "custom re-picked keeps manual")
// Review (Antigravity round 26 #2): Team → every helper off → Solo → Team comes back launchable.
var tm = CrewChoice(); tm.pick(.team); tm.helpers = []; tm.pick(.solo); tm.pick(.team)
check(tm.helpers == nil && tm.problem(lead: "claude", roles: roles, on: on) == nil, "team re-picked has helpers: \(String(describing: tm.helpers))")
// Review (Codex loop 6 #1): Codex picked for Claude, then Codex becomes the lead; through Custom and Reviewed nothing
// names the lead or names an agent twice, and preview and request agree.
var lc = CrewChoice(); lc.pick(.reviewed); lc.reviewer = "codex"
lc.beginCustom(lead: "claude", on: on)                      // Custom: reviewer codex
lc.reconcile(lead: "codex", on: on)                          // the lead changes to Codex
check(!lc.companions.contains { $0.agent == "codex" }, "custom drops the new lead: \(lc.companions)")
check(lc.reviewer == "auto", "stored reviewer reconciled")
lc.pick(.reviewed)
check(lc.line(lead: "codex", on: on, roles: roles).hasPrefix("Reviewer · Auto"), "preview Auto")
check(lc.body(agent: "codex", folder: "", name: "", prompt: "", issue: nil, on: on)["reviewer"] as? String == "auto", "request auto")
lc.two = true; lc.beginCustom(lead: "codex", on: on)
let lcAgents = lc.companions.map(\.agent)
check(!lcAgents.contains("codex") && Set(lcAgents).count == lcAgents.count, "converted: no lead, no duplicate \(lcAgents)")
var hl = CrewChoice(); hl.manual = true; hl.helpers = ["kimi", "codex"]; hl.reconcile(lead: "claude", on: ["claude", "codex"])
check(hl.helpers == ["codex"], "helpers keep only agents that are on")

if failures > 0 { print("crew: \(failures) failed"); exit(1) }
print("crew: all passed")
