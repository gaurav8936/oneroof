import Foundation

// LAB-3004 · The task-typed model part. A model role that says its studio task type (`task_type`, StudioTaskTypes.swift)
// and that no named part plays (archetype 4's classifier, planner, writer, HTML generator, critic …) answers here, from
// the recordings of the agent that plays it, like every model role on the emulator (§ 6.4): nothing is computed and
// nothing is invented. A miss follows the role's `on_missing` (escalate by default).
//
// Key: the content hash of `task: <task_type> · block: <stage> · request: <the case's text>` (normalised as every
// recording key is), so the same request reaches the same answer at each step whatever the sample file is called.
// `examples/proposal-desk/tools/rekey-recordings.py` computes the same key. The answer is `{result, outputs, summary}`
// (the command block's shape): `outputs` become the block's outputs, `result` picks the transition.
//
// A plug-in slot on the role (real mode) is sent `{task_type, block, request, inputs}`, the inputs being the block
// outputs carried so far.

extension CaseRun {
    /// A model role with a task type: played by this part when no named part plays its kind.
    static func playsTaskModel(_ def: JSONValue) -> Bool {
        guard def[StudioTaskType.key]?.string != nil else { return false }
        return !["code", "person", "people", "human"].contains((def["by"]?.string ?? "model").lowercased())
    }

    /// The text a task-typed model role's recording is keyed by.
    public static func taskModelInput(taskType: String, block: String, request text: String) -> String {
        "task: \(taskType)\nblock: \(block)\nrequest: \(text)"
    }

    mutating func taskModel(_ role: String, _ def: JSONValue) {
        let t0 = Date()
        let task = def[StudioTaskType.key]?.string ?? "model"
        let b = block.isEmpty ? role : block
        let text = caseValue["text"]?.string ?? ""
        let input = Self.taskModelInput(taskType: task, block: b, request: text)
        // A request-tagged case may also find a recording by its readable ref ({request, block}).
        var refFields: [String: JSONValue] = [:]
        if let r = caseValue["request"]?.string { refFields = ["request": .string(r), "block": .string(b)] }
        let payload: JSONValue = .object(["task_type": .string(task), "block": .string(b), "request": .string(text), "inputs": .object(carriedOutputs)])
        let ans = engine.modelAnswer(role: agentId(role, def), key: Recordings.key(input), refFields: refFields, payload: payload)
        let kind = "model · \(task)"
        guard ans.source != .none else {
            if missing(role, kind: kind, def: def, t0: t0, answer: ans) { return }
            // fallback-template: there is no template for a task-typed step; the case goes on by its error output.
            step(role, kind: kind, def: def, t0: t0, summary: "\(ans.note ?? "no recording for this input"): no answer, the case leaves by escalate",
                 output: ans.output, decidedBy: "no recording", mode: "no recording", result: "escalate")
            return
        }
        var outputs = ans.output["outputs"]?.object ?? [:]
        for (k, v) in ans.output.object where !["result", "outputs", "summary", "cost_usd"].contains(k) && outputs[k] == nil { outputs[k] = v }
        answered = outputs
        let result = ans.output["result"]?.string ?? "ok"
        step(role, kind: kind, def: def, t0: t0, summary: ans.output["summary"]?.string ?? "\(task) answered \(result)",
             input: .string(String(input.prefix(400))), output: .object(outputs), decidedBy: ans.isMock ? "recording" : "model",
             mode: ans.source.rawValue, result: result, recordedFrom: ans.recordedFrom, cost: ans.output["cost_usd"]?.double ?? 0)
    }
}
