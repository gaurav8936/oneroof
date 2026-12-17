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

// R3: a pending Start survives the sheet closing, with the same op and draft (a lost answer is reconciled, not resent).
let d = UserDefaults(suiteName: "mac-actions-tests-\(getpid())")!
PendingStart.clear(d)
check(PendingStart.load(d) == nil, "nothing pending")
PendingStart(p).save(d)
let back = PendingStart.load(d)
check(back?.op == "op-0123456789" && back?.draft == draft && back?.fingerprint == "f1", "pending restored with the same op")
check(WorkPreview(pending: back!).startBody == p.startBody, "restored preview sends the same body")
PendingStart.clear(d)
check(PendingStart.load(d) == nil, "cleared after an answer")

if failures > 0 { print("mac actions: \(failures) failed"); exit(1) }
print("mac actions: all passed")
