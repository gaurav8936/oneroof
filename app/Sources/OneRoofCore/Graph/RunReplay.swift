import Foundation

// LAB-2649 · V2 F9 batch 1 (gap analysis § 5: "FactoryRun → a Run replay overlay: a finished run's path lit, like
// Rehearse, from the run record") · A finished Factory run, replayed on its recipe's canvas step by step. The run record
// (`FactoryRun.v2`: the stage spans and gate spans with their results, the state's verdict reasons, the finish line) is
// turned into F4's step model (`Rehearsal`), so the Rehearse overlay draws it unchanged: blocks lit as the run reached
// them, the wire each step took glowing with its condition chip and the value that fired it (a checker's FAIL takes the
// send-back, a gate's answer its answer wire), the token on the current block, and a failed run's last failing step
// ringed red. Nothing is re-run: the record is the replay (the same reasoning as F4's D51, and T1's Failure replayed).

public enum RunReplay {
    public struct Refusal: Error, LocalizedError, Equatable { public var message: String; public var errorDescription: String? { message } }

    /// The runs a recipe's canvas can replay: finished, with a v2 record, newest first.
    public static func replayable(_ runs: [FactoryRun], recipe: String) -> [FactoryRun] {
        runs.filter { $0.recipeId == recipe && $0.status.finished && $0.v2 != nil }.sorted { ($0.finishedAt ?? $0.startedAt) > ($1.finishedAt ?? $1.startedAt) }
    }

    /// The chip a run shows in the overlay's header: `LAB-2424 · passed · round 2`.
    public static func chip(_ r: FactoryRun) -> String {
        "\(r.task.ticket ?? String(r.id.prefix(8))) · \(r.status.rawValue)" + (r.round > 1 ? " · round \(r.round)" : "")
    }

    static func fmtMinutes(_ s: TimeInterval) -> String {
        s < 60 ? "\(Int(s.rounded())) s" : "\(Int((s / 60).rounded())) min"
    }

    /// The wire a step took from `a` to `b` on `g`: the one whose condition reads the result (a verdict, a gate's
    /// answer), else the only wire between them, else none (`<a>><b>`, off the graph).
    static func hop(from a: String, to b: String, result: String?, gate: Bool, in g: Graph, outputs: [String: String] = [:]) -> RehearsalHop {
        let between = g.wires.filter { $0.from.block == a && $0.to.block == b }
        func matches(_ w: GraphWire) -> Bool {
            guard let r = result else { return false }
            if gate { return w.from.port == r || w.when == .gateAnswer(r) }
            switch w.when {
            case .verdict(let v)?: return v.rawValue == r.uppercased()
            case .gateAnswer(let x)?: return x == r
            case .outputIn(_, let vs)?: return vs.contains(r)
            default: return false
            }
        }
        let w = between.first(where: matches) ?? (between.count == 1 ? between.first : between.first { $0.when == nil })
        guard let w else { return RehearsalHop(id: "\(a)>\(b)", from: a, to: b, chip: "next", value: result, says: nil, onGraph: false) }
        // A stage's wire that reads one of its outputs (`scope = large`) fired on that output's value.
        let value = result ?? w.when?.output.flatMap { outputs["\(a).\($0)"] }
        return RehearsalHop(id: w.id, from: a, to: b, chip: w.when?.chip ?? (gate ? w.from.port : "always"), value: value, says: w.says, onGraph: true)
    }

    /// The run record as F4's step model on `graph` (the recipe's canvas). Step 1 is the task (the run's request, off
    /// the canvas, as Rehearse's request step is); then one step per stage or gate span in time order; then the finish
    /// line when it ran.
    public static func rehearsal(_ run: FactoryRun, graph g: Graph, project: String = "") throws -> Rehearsal {
        guard let v2 = run.v2 else { throw Refusal(message: "\(chip(run)) is a v1 run: it kept no stage times, so there is nothing to replay") }
        guard run.status.finished else { throw Refusal(message: "\(chip(run)) has not finished: watch it In flight instead") }
        let gateIds = Set(v2.gateSpans.map(\.stage))
        let timeline = (v2.spans.map { ($0, false) } + v2.gateSpans.map { ($0, true) }).enumerated()
            .sorted { ($0.element.0.start, $0.offset) < ($1.element.0.start, $1.offset) }.map(\.element)
        let finishBlock = g.blocks.first { $0.kind == .finish }?.id

        var steps: [RehearsalStep] = []
        let task = run.task
        steps.append(RehearsalStep(n: 1, phase: .intake, block: "intake", name: task.ticket.map { "\($0) · \(task.title)" } ?? task.title, tag: "person",
                                   mode: "task", decidedBy: "owner", result: "plan approved", ms: 0, input: task.details.isEmpty ? task.title : task.details,
                                   output: task.doneWhen.isEmpty ? "the plan, approved" : "done when: \(task.doneWhen)", fault: nil, who: "owner", hops: [],
                                   expected: nil, diverges: false))
        var stageRuns: [String: Int] = [:]
        for (span, isGate) in timeline {
            let block = span.stage
            stageRuns[block, default: 0] += 1
            let kind = g.block(block)?.kind
            let reasons = (run.verdicts[span.step]?.reasons ?? []).isEmpty ? (stageRuns[block] == v2.state.times(block) ? v2.state.reasons[block] ?? [] : []) : run.verdicts[span.step]!.reasons
            let secs = (span.end ?? run.finishedAt ?? span.start).timeIntervalSince(span.start)
            let tag: String = isGate || gateIds.contains(block) ? "person" : kind == .code ? "real" : kind == .person ? "person" : "real"
            let member = run.team.first { $0.role == (g.block(block)?.typeRef?.name ?? block) }
            var output = span.result.map { "\(isGate ? "answered" : "verdict") \($0)" } ?? (span.end == nil ? "did not finish" : "done")
            if !reasons.isEmpty { output += "\n" + reasons.map { "- " + $0 }.joined(separator: "\n") }
            steps.append(RehearsalStep(n: steps.count + 1, phase: isGate ? .gate : .recipe, block: block, name: g.block(block)?.label ?? block, tag: tag,
                                       mode: isGate ? "person" : (member.map { "session · \($0.agent)" } ?? "session"),
                                       decidedBy: isGate ? "person" : member?.agent, result: span.result, ms: Int(secs * 1000),
                                       input: "round \(stageRuns[block] ?? 1) · \(fmtMinutes(secs))" + (member?.model.map { " · \($0)" } ?? ""),
                                       output: output, fault: nil, who: isGate ? (g.block(block)?.properties["asks"]?.string ?? "owner") : nil, hops: [],
                                       expected: nil, diverges: false))
        }
        if let f = run.finish, let fb = finishBlock {
            steps.append(RehearsalStep(n: steps.count + 1, phase: .recipe, block: fb, name: g.block(fb)?.label ?? "finish line", tag: "real", mode: "code",
                                       decidedBy: "code", result: "exit \(f.exitCode)", ms: Int(f.seconds * 1000), input: f.command, output: f.outputTail,
                                       fault: nil, who: nil, hops: [], expected: nil, diverges: false))
        }
        // The wire each step took: from its block to the next step's block.
        for i in 1..<steps.count {
            let s = steps[i]
            guard i + 1 < steps.count else {
                if run.status == .passed, let fb = finishBlock, s.block != fb {
                    steps[i].hops = [hop(from: s.block, to: fb, result: s.result, gate: s.phase == .gate, in: g, outputs: v2.state.outputs)]
                }
                continue
            }
            let next = steps[i + 1]
            if next.block == s.block && next.phase == s.phase && next.result == nil { continue }
            steps[i].hops = [hop(from: s.block, to: next.block, result: s.result, gate: s.phase == .gate, in: g, outputs: v2.state.outputs)]
        }
        // A failed or stopped run: its last failing step is where it went wrong.
        var divergence: RehearsalDivergence?
        if run.status != .passed {
            let i = steps.lastIndex { ($0.result ?? "").uppercased() == "FAIL" || $0.result == "cancel" || $0.result == "reject" } ?? (steps.count - 1)
            steps[i].diverges = true
            divergence = RehearsalDivergence(step: steps[i].n, block: steps[i].block, message: run.outcome ?? "the run \(run.status.rawValue) at \(steps[i].name)")
        }
        let sends = v2.state.sendBacks
        let notable: String? = sends > 0 ? "sent back \(sends == 1 ? "once" : "\(sends) times")" + ((v2.state.reasons.values.first?.first).map { ": \($0)" } ?? "") : nil
        let recipeBlocks = steps.filter { $0.phase != .intake }.map(\.block)
        return Rehearsal(project: project, recipe: run.recipeId, recipeVersion: "v\(v2.recipeVersion)", scenario: run.id, title: task.title,
                         sample: task.ticket, chip: chip(run), outcomeLabel: run.status.rawValue, ghost: false, reachesRecipe: !recipeBlocks.isEmpty, refused: [],
                         steps: steps, intake: [],
                         expected: RehearsalExpectation(source: "none", blocks: [], wires: [], avoids: [], outcome: run.outcome ?? run.status.rawValue),
                         actualOutcome: run.outcome ?? run.status.rawValue, matches: run.status == .passed, result: run.status == .passed ? "pass" : "fail",
                         findings: run.status == .passed ? [] : [run.outcome ?? "the run \(run.status.rawValue)"], divergence: divergence, notable: notable,
                         summary: RehearsalSummary(steps: steps.count, codeMs: 0, mocks: 0, faults: 0,
                                                   modelSteps: steps.filter { $0.phase == .recipe && $0.mode.hasPrefix("session") }.count, hostedCalls: 0,
                                                   usd: run.dollars ?? v2.state.dollars))
    }
}
