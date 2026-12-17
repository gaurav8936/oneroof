// ONR-98 review R1/R2 · the iPad's rules for actions the Mac's app takes (MacActionsLogic.swift).
import Foundation
var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FAIL", what) } }

let steps = [MacPlanStep(id: "s1", title: "Build", kind: "code", seat: "Claude1", model: nil, reason: "fits", mode: "Auto", after: [])]
let planned = MacAnswer(ok: true, message: "1 step", queued: nil, session: nil, steps: steps, fingerprint: "f1", replayed: nil)
var draft = WorkDraft(objective: "Add dark mode", doneWhen: "", repo: "~/Projects/a", budget: "")
let p = WorkPreview(draft: draft, answer: planned, op: "op-0123456789")!

// An unchanged preview starts; the body is the previewed draft + fingerprint + op.
check(WorkStartState.canStart(.idle, preview: p, current: draft, busy: false), "unchanged preview starts")
check(p.startBody == ["objective": "Add dark mode", "doneWhen": "", "repo": "~/Projects/a", "budget": "", "fingerprint": "f1", "op": "op-0123456789"], "start body")

// Editing any field after planning disables Start until a new preview.
for edit in [{ (d: inout WorkDraft) in d.repo = "~/Projects/b" }, { $0.objective += "!" }, { $0.doneWhen = "tests" }, { $0.budget = "1h" }] {
    var d = draft; edit(&d)
    check(!WorkStartState.canStart(.idle, preview: p, current: d, busy: false), "edited draft cannot start")
}
// A plan with no fingerprint (an older Mac) or a step without a seat never starts.
check(WorkPreview(draft: draft, answer: MacAnswer(ok: true, message: nil, queued: nil, session: nil, steps: steps, fingerprint: nil, replayed: nil)) == nil, "no fingerprint, no preview")
let noSeat = MacAnswer(ok: true, message: nil, queued: nil, session: nil,
                       steps: [MacPlanStep(id: "s1", title: "x", kind: "code", seat: nil, model: nil, reason: nil, mode: nil, after: [])], fingerprint: "f", replayed: nil)
check(!WorkStartState.canStart(.idle, preview: WorkPreview(draft: draft, answer: noSeat), current: draft, busy: false), "seatless step cannot start")

// A queued answer keeps Start off (only Check again, same op); an answer settles it.
let queued = MacAnswer(ok: true, message: "sent", queued: true, session: nil, steps: nil, fingerprint: nil, replayed: nil)
check(WorkStartState.after(queued) == .pending, "202 → pending")
check(!WorkStartState.canStart(.pending, preview: p, current: draft, busy: false), "pending cannot start again")
check(WorkStartState.after(MacAnswer(ok: true, message: "Started", queued: nil, session: nil, steps: nil, fingerprint: nil, replayed: true)) == .started, "replayed answer → started")
check(WorkStartState.after(MacAnswer(ok: false, message: "changed", queued: nil, session: nil, steps: nil, fingerprint: nil, replayed: nil)) == .refused, "refused")
check(!WorkStartState.canStart(.started, preview: p, current: draft, busy: false), "started cannot start again")
check(!WorkStartState.canStart(.idle, preview: p, current: draft, busy: true), "busy cannot start")

// Reviewers never offer the lead; a stale pick goes back to Auto.
check(!MacReviewers.choices(lead: "claude").contains { $0.0 == "claude" }, "lead not offered")
check(MacReviewers.choices(lead: "claude").contains { $0.0 == "auto" }, "auto offered")
check(MacReviewers.valid("claude", lead: "Claude") == "auto", "self pick → auto")
check(MacReviewers.valid("codex", lead: "claude") == "codex", "other pick kept")

// Intake Preview: a send clears the old answer; a late answer for another system or an older send is dropped.
var a = KeyedAnswer<String>()
let t1 = a.send(for: "sysA")
check(a.accept("PASS", key: "sysA", token: t1) && a.value == "PASS", "answer kept")
let t2 = a.send(for: "sysA")
check(a.value == nil, "send clears the previous decision")
check(a.accept(nil, key: "sysA", token: t2) && a.value == nil, "a failure shows no old decision")
let t3 = a.send(for: "sysA")
a.reset(for: "sysB")
check(!a.accept("LATE", key: "sysA", token: t3) && a.value == nil, "late answer after switching systems dropped")
check(!a.accept("OLD", key: "sysB", token: t2), "older token dropped")

// R3: a refusal (or a Start the Mac never heard of) opens Plan again; pending and started never do.
check(WorkStartState.canPlan(.idle, busy: false) && WorkStartState.canPlan(.refused, busy: false) && WorkStartState.canPlan(.unknown, busy: false), "plan after idle/refused/unknown")
check(!WorkStartState.canPlan(.pending, busy: false) && !WorkStartState.canPlan(.started, busy: false), "no plan while pending or started")
check(!WorkStartState.canPlan(.idle, busy: true), "no plan while busy")
// refused → re-plan → a fresh preview starts again
var st = WorkStartState.after(MacAnswer(ok: false, message: "changed", queued: nil, session: nil, steps: nil, fingerprint: nil, replayed: nil))
check(st == .refused && WorkStartState.canPlan(st, busy: false), "refused can re-plan")
st = .idle   // plan() resets it
let p2 = WorkPreview(draft: draft, answer: planned, op: "op-second-123")!
check(WorkStartState.canStart(st, preview: p2, current: draft, busy: false), "re-planned preview starts")
check(WorkStartState.after(MacAnswer(ok: false, message: "no record", queued: nil, session: nil, steps: nil, fingerprint: nil, replayed: nil, unknown: true)) == .unknown, "unknown op")

// R3/R4: a pending Start survives the sheet closing, bound to its Mac, with the same op and draft.
let d = UserDefaults(suiteName: "mac-actions-tests-\(getpid())")!
d.removeObject(forKey: PendingStart.key)
let onA = WorkPreview(draft: draft, answer: planned, op: "op-0123456789", mac: "MacA")!
check(PendingStart.load(mac: "MacA", d) == nil, "nothing pending")
PendingStart(onA).save(d)
let back = PendingStart.load(mac: "MacA", d)
check(back?.op == "op-0123456789" && back?.draft == draft && back?.fingerprint == "f1" && back?.mac == "MacA", "pending restored with the same op and Mac")
check(WorkPreview(pending: back!).startBody == onA.startBody && WorkPreview(pending: back!).mac == "MacA", "restored preview sends the same body to the same Mac")
check(PendingStart.load(mac: "MacB", d) == nil, "another Mac sees no draft")
PendingStart.clear(mac: "MacB", op: "op-0123456789", d)
check(PendingStart.load(mac: "MacA", d) != nil, "an answer from another Mac never clears A's record")
PendingStart.clear(mac: "MacA", op: "op-other-0000", d)
check(PendingStart.load(mac: "MacA", d) != nil, "an answer for another op never clears it")
PendingStart.clear(mac: "MacA", op: "op-0123456789", d)
check(PendingStart.load(mac: "MacA", d) == nil, "cleared after its own answer")

// R5 (Codex #8): a token Mac replaced by a same-named one is another Mac; keys mode uses the key; tokens never stored.
let a1 = WorkSheetBinding.macId(macKey: nil, token: "token-of-A", name: "Studio")
let b1 = WorkSheetBinding.macId(macKey: nil, token: "token-of-B", name: "Studio")
check(a1 != b1, "same name, new pairing → new identity")
check(!a1.contains("token-of-A"), "the token is not in the identity")
check(WorkSheetBinding.macId(macKey: "KEY", token: "", name: "Studio") == "KEY", "keys mode uses the Mac's key")
d.removeObject(forKey: PendingStart.key)
PendingStart(WorkPreview(draft: draft, answer: planned, op: "op-on-A-0001", mac: a1)!).save(d)
check(PendingStart.load(mac: b1, d) == nil, "the replacement Mac sees no draft")
PendingStart.clear(mac: b1, op: "op-on-A-0001", d)
check(PendingStart.load(mac: a1, d) != nil, "A's record survives the replacement's answer")

// R5 (Codex #7): the earlier build's single record stays visible as an unknown Mac until reconciled or forgotten.
d.removeObject(forKey: PendingStart.key)
let old = "{\"draft\":{\"objective\":\"Old\",\"doneWhen\":\"\",\"repo\":\"~/P\",\"budget\":\"\"},\"steps\":[],\"fingerprint\":\"f0\",\"op\":\"op-legacy-0001\"}"
d.set(old.data(using: .utf8), forKey: PendingStart.legacyKey)
let seen = PendingStart.all(d)[PendingStart.unknownMac]
check(seen?.op == "op-legacy-0001" && seen?.draft.objective == "Old", "legacy record visible after upgrade")
let pick = WorkSheetBinding.pick(PendingStart.all(d), fallback: b1)
check(pick.pending?.op == "op-legacy-0001" && pick.mac == PendingStart.unknownMac, "the sheet binds to it, not to a fresh plan")
check(!WorkStartState.canPlan(.pending, busy: false), "no fresh Start while it is pending")
PendingStart.clear(mac: PendingStart.unknownMac, op: "op-legacy-0001", d)
check(PendingStart.all(d).isEmpty && d.data(forKey: PendingStart.legacyKey) == nil, "forgetting it removes the legacy record")

// R5 (Antigravity #1): Forget on a gone Mac moves to the next pending Start, else to the connected Mac.
PendingStart(WorkPreview(draft: draft, answer: planned, op: "op-a-0001", mac: "MacA")!).save(d)
PendingStart(WorkPreview(draft: draft, answer: planned, op: "op-c-0002", mac: "MacC")!).save(d)
PendingStart.clear(mac: "MacA", op: "op-a-0001", d)
check(WorkSheetBinding.pick(PendingStart.all(d), fallback: "MacB").mac == "MacC", "next pending Mac after Forget")
PendingStart.clear(mac: "MacC", op: "op-c-0002", d)
let after = WorkSheetBinding.pick(PendingStart.all(d), fallback: "MacB")
check(after.mac == "MacB" && after.pending == nil && WorkStartState.canPlan(.idle, busy: false), "then the connected Mac, ready to plan")

if failures > 0 { print("mac actions: \(failures) failed"); exit(1) }
print("mac actions: all passed")
