import Foundation

// 2.2.0 · LAB-2984 · tools that talk to the person: ask a question, confirm an action, choose from options, fill a form,
// show a preview. They are what a conversational or task system needs besides code and models. In One Roof they run in
// the Tools place's chat pane ("Try a call") and in a conversation design replayed with recorded user turns
// (`Conversation`). A human tool never answers by itself: its answer is a person's, typed or recorded.

public enum HumanTools {
    public static let widgets = ["ask", "confirm", "choose", "form", "preview"]

    static func obj(_ d: [String: JSONValue]) -> JSONValue { .object(d) }
    static func list(_ s: String...) -> JSONValue { .array(s.map { .string($0) }) }
    static func str(_ minLength: Bool = false) -> JSONValue { minLength ? obj(["type": "string", "minLength": 1]) : obj(["type": "string"]) }

    /// The five built-in human tools, each with its contract.
    public static let all: [ToolContract] = [
        tool("ask", "Ask a question", "Ask the person one question and wait for their answer in words.",
             input: obj(["type": "object", "required": list("question"), "properties": obj(["question": str(true), "placeholder": str()])]),
             output: obj(["type": "object", "required": list("answer"), "properties": obj(["answer": str(true)])])),
        tool("confirm", "Confirm an action", "Show the action about to happen and wait for yes or no. Nothing writes until the person says yes.",
             input: obj(["type": "object", "required": list("action"), "properties": obj(["action": str(true), "details": str()])]),
             output: obj(["type": "object", "required": list("confirmed"), "properties": obj(["confirmed": obj(["type": "boolean"])])])),
        tool("choose", "Choose from options", "Offer a short list of options and wait for the person to pick one.",
             input: obj(["type": "object", "required": list("question", "options"),
                         "properties": obj(["question": str(true), "options": obj(["type": "array", "minItems": 2, "items": str(true)])])]),
             output: obj(["type": "object", "required": list("choice"), "properties": obj(["choice": str(true)])])),
        tool("form", "Fill a form", "Ask for several named values at once (each field a label and a type).",
             input: obj(["type": "object", "required": list("title", "fields"),
                         "properties": obj(["title": str(true), "fields": obj(["type": "array", "minItems": 1, "items": obj([
                            "type": "object", "required": list("name", "label"),
                            "properties": obj(["name": str(true), "label": str(true), "type": obj(["enum": list("text", "number", "date", "yes-no")])])])])])]),
             output: obj(["type": "object", "required": list("values"), "properties": obj(["values": obj(["type": "object"])])])),
        tool("preview", "Show a preview", "Show what will be sent or written, for the person to read before it goes.",
             input: obj(["type": "object", "required": list("title", "body"), "properties": obj(["title": str(true), "body": str(true)])]),
             output: obj(["type": "object", "required": list("acknowledged"), "properties": obj(["acknowledged": obj(["type": "boolean"])])])),
    ]

    static func tool(_ ui: String, _ name: String, _ summary: String, input: JSONValue, output: JSONValue) -> ToolContract {
        ToolContract(id: "human.\(ui)", name: name, version: "1.0.0", summary: summary, kind: .human, run: .object(["ui": .string(ui)]),
                     input: input, output: output, sideEffects: .none, dataClasses: ["public", "synthetic", "internal", "confidential"],
                     callers: ["*"], approval: "none", costClass: "free", latencyClass: "slow", tier: .l3, origin: .builtIn)
    }

    /// The answer a person gave, shaped as the tool's output (the UI calls this; so does a recorded turn).
    public static func answer(ui: String, text: String? = nil, confirmed: Bool? = nil, choice: String? = nil, values: [String: String]? = nil) -> JSONValue {
        switch ui {
        case "ask": return .object(["answer": .string(text ?? "")])
        case "confirm": return .object(["confirmed": .bool(confirmed ?? false)])
        case "choose": return .object(["choice": .string(choice ?? "")])
        case "form": return .object(["values": .object((values ?? [:]).mapValues { .string($0) })])
        default: return .object(["acknowledged": .bool(confirmed ?? true)])
        }
    }
}

// MARK: - A conversation design, replayed with recorded user turns

/// `conversations/<id>.yaml` (JSON syntax): a task done by talking: steps that each call one tool (a human tool for the
/// person's part, a code or connector tool for the act), values saved from answers, and a step that stops the run
/// when its condition holds (`stop_if: "confirmed == false"`). Recorded user turns: `conversations/recordings/<id>.jsonl`,
/// one `{"step", "output"}` per human step.
public struct ConversationDesign: Equatable, Sendable {
    public struct Step: Equatable, Sendable {
        public var id: String
        public var tool: String
        public var input: JSONValue
        /// variable → the output field it takes (`{"office": "choice"}`).
        public var save: [String: String]
        public var stopIf: String?
        public var say: String?
    }
    public var id: String
    public var name: String
    public var steps: [Step]

    public static func parse(_ v: JSONValue) throws -> ConversationDesign {
        guard let id = v["id"]?.string else { throw ToolContractParser.Failure(message: "a conversation needs an id") }
        let steps = try v["steps"]?.array.map { s -> Step in
            guard let sid = s["id"]?.string, let tool = s["tool"]?.string else { throw ToolContractParser.Failure(message: "\(id): every step needs an id and a tool") }
            return Step(id: sid, tool: tool, input: s["input"] ?? .object([:]), save: s["save"]?.object.compactMapValues(\.string) ?? [:],
                        stopIf: s["stop_if"]?.string, say: s["say"]?.string)
        } ?? []
        return ConversationDesign(id: id, name: v["name"]?.string ?? id, steps: steps)
    }

    public static func load(project: String) -> [ConversationDesign] {
        let dir = (project as NSString).appendingPathComponent("conversations")
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".yaml") || $0.hasSuffix(".json") }.sorted()
        return names.compactMap { n in
            FileManager.default.contents(atPath: (dir as NSString).appendingPathComponent(n)).flatMap { try? JSONValue(data: $0) }.flatMap { try? parse($0) }
        }
    }
}

public struct ConversationTurn: Equatable, Sendable, Identifiable {
    public var id: String { step }
    public var step: String
    public var tool: String
    public var who: String          // "person (recorded)", "tool (real)", "tool (recording)"
    public var input: JSONValue
    public var output: JSONValue?
    public var note: String
}

public struct ConversationRun: Equatable, Sendable {
    public var turns: [ConversationTurn]
    public var finished: Bool
    public var stoppedAt: String?
    public var error: String?
    public var values: [String: String]
}

public enum ConversationReplay {
    /// Fill `{name}` in every string of `v` from `values`.
    public static func fill(_ v: JSONValue, _ values: [String: String]) -> JSONValue {
        switch v {
        case .string(let s):
            var out = s
            for (k, x) in values { out = out.replacingOccurrences(of: "{\(k)}", with: x) }
            return .string(out)
        case .array(let a): return .array(a.map { fill($0, values) })
        case .object(let o): return .object(o.mapValues { fill($0, values) })
        default: return v
        }
    }

    /// `"confirmed == false"`, `"choice == Other"`: true when the output's field equals the value.
    public static func holds(_ cond: String, _ output: JSONValue) -> Bool {
        let parts = cond.components(separatedBy: "==").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, let v = output[parts[0]] else { return false }
        return (v.string ?? v.text) == parts[1]
    }

    /// Replay a conversation end to end on the emulator: each human step takes its recorded user turn (never invented:
    /// a missing turn stops the run and says so), each tool step goes through `call` (the emulator answers a write from
    /// the tool's recordings, never for real).
    public static func replay(_ c: ConversationDesign, turns recorded: [String: JSONValue], catalog: ToolCatalog,
                              call: (ToolContract, JSONValue) -> ToolCallResult) -> ConversationRun {
        var values: [String: String] = [:]
        var turns: [ConversationTurn] = []
        for s in c.steps {
            guard let tool = catalog.resolve(s.tool) else {
                return ConversationRun(turns: turns, finished: false, stoppedAt: s.id, error: "\(s.id): no tool \(s.tool) in the catalog", values: values)
            }
            let input = fill(s.input, values)
            var output: JSONValue?
            var who = ""
            var note = s.say.map { fill(.string($0), values).string ?? $0 } ?? ""
            if tool.kind == .human {
                guard let r = recorded[s.id] else {
                    turns.append(ConversationTurn(step: s.id, tool: tool.id, who: "person", input: input, output: nil, note: "no recorded user turn: waiting for a person"))
                    return ConversationRun(turns: turns, finished: false, stoppedAt: s.id, error: "\(s.id): no recorded user turn (the emulator never invents one)", values: values)
                }
                let bad = SchemaValidator(tool.output).validate(r)
                if !bad.isEmpty { return ConversationRun(turns: turns, finished: false, stoppedAt: s.id, error: "\(s.id): the recorded turn breaks \(tool.id)'s output: \(bad.map(\.description).joined(separator: "; "))", values: values) }
                output = r; who = "person (recorded)"
            } else {
                let res = call(tool, input)
                guard res.ok, let o = res.output else {
                    turns.append(ConversationTurn(step: s.id, tool: tool.id, who: "tool", input: input, output: nil, note: res.error ?? "no answer"))
                    return ConversationRun(turns: turns, finished: false, stoppedAt: s.id, error: "\(s.id): \(res.error ?? "no answer")", values: values)
                }
                output = o; who = "tool (\(res.source.rawValue))"
                if note.isEmpty { note = o["summary"]?.string ?? "" }
            }
            for (k, field) in s.save { if let v = output?[field] { values[k] = v.string ?? v.text } }
            if let say = s.say { note = ConversationReplay.fill(.string(say), values).string ?? say }   // after this step's values are saved
            turns.append(ConversationTurn(step: s.id, tool: tool.id, who: who, input: input, output: output, note: note))
            if let cond = s.stopIf, let o = output, holds(cond, o) {
                return ConversationRun(turns: turns, finished: true, stoppedAt: s.id, error: nil, values: values)
            }
        }
        return ConversationRun(turns: turns, finished: true, stoppedAt: nil, error: nil, values: values)
    }

    /// The recorded user turns for a conversation (`conversations/recordings/<id>.jsonl`; one set per file, `set` lines
    /// group several sets: `{"set": "declines", "step", "output"}`).
    public static func recordedTurns(project: String, id: String, set: String? = nil) -> [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        for l in SystemProjectChecks.readLines(project, "conversations/recordings/\(id).jsonl") {
            if (l["set"]?.string ?? "default") != (set ?? "default") { continue }
            if let s = l["step"]?.string, let o = l["output"] { out[s] = o }
        }
        return out
    }
}
