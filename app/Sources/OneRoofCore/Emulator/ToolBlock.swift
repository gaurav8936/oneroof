import Foundation

// 2.2.0 · LAB-2983 / LAB-2986 / LAB-2991 · a recipe block that names a tool (`tool: <id>`) on the emulator.
//
//   code             runs as the command block it always was (the tool's `run.command`): real code, on this Mac
//   human            answers from the recorded user turn when the case carries one (`case.user_turns.<role>`), else
//                    the block waits for a person (escalate): a person's answer is never invented
//   anything else    (MCP, connector action, HTTP, model) answers from the tool's recordings, keyed by its input
//                    (`input:` on the role, filled from the case), and says it is a recording. No recording: the block
//                    takes its fallback, as every model role does
// A role that keeps its old `command` next to `tool` runs the command (nothing that runs today changes).

extension CaseRun {
    mutating func toolBlock(_ role: String, _ def: JSONValue, tool name: String) {
        let t0 = Date()
        let root = engine.project.root
        let catalog = ToolCatalog.load(project: root)
        guard let tool = catalog.tool(name) ?? catalog.resolve(name) else {
            step(role, kind: "tool", def: def, t0: t0, summary: "no tool \(name) in the catalog: skipped", decidedBy: "no tool", mode: "skipped", result: "skipped")
            return
        }
        if tool.kind == .code, !tool.command.isEmpty, case .project = tool.origin {
            command(role, def.merging(["command": .array(tool.command.map { .string($0) })]))
            return
        }
        let values: [String: String] = ["case.id": caseValue["id"]?.string ?? "", "case.text": caseValue["text"]?.string ?? ""]
        let input = ConversationReplay.fill(def["input"] ?? .object([:]), values)
        if tool.kind == .human {
            if let turn = caseValue["user_turns"]?[role] {
                answered = turn.object
                step(role, kind: "tool", def: def, t0: t0, summary: "\(tool.id): the person's recorded answer", input: input, output: turn,
                     decidedBy: "person (recorded)", mode: "recording", result: "ok")
            } else {
                step(role, kind: "tool", def: def, t0: t0, summary: "\(tool.id): waiting for a person (no recorded turn)", input: input,
                     decidedBy: "person", mode: "waiting", result: "escalate")
            }
            return
        }
        if let out = ToolRecordings.replay(tool, input: input, project: root) {
            answered = out.object
            step(role, kind: "tool", def: def, t0: t0, summary: "\(tool.id): answered from its recording", input: input, output: out,
                 decidedBy: tool.kind.title, mode: "recording", result: out["result"]?.string ?? "ok", recordedFrom: .string(tool.recordingsPath))
            return
        }
        let answer = ModelAnswer(source: .none, output: .object(["error": .string("no recording")]), key: ToolRecordings.key(input), recordedFrom: nil,
                                 note: "\(tool.id) has no recording for this input: the emulator never invents an answer")
        if missing(role, kind: "tool", def: def, t0: t0, answer: answer) { return }
        step(role, kind: "tool", def: def, t0: t0, summary: "\(tool.id): no recording, skipped", input: input, decidedBy: "no recording", mode: "skipped", result: "skipped")
    }
}
