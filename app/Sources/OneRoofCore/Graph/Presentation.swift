import Foundation

// LAB-2656 · V2 F9 batch 4 (gap analysis E17) · Presentation mode: a read-only, annotated, step-by-step walk through a
// graph, for customers and for Learn lessons. It lights the graph the way Rehearse does (the blocks walked so far lit,
// the rest dimmed, the current block holding the token, the wires walked carrying a chip), but it runs nothing: the
// walk is the recipe's reading order (topological, forward wires; send-backs are mentioned, not walked).
//
// The words come from the recipe's `<name>.notes.json` (D64, a note per block id), so the notes a designer leaves on the
// canvas are the presenter's script. Two extra keys open and close the walk: `_intro` and `_outro`. A block without a
// note gets a written-out sentence (what it is, what it takes and gives, what its role does), marked as such, never
// presented as the designer's words.

public struct PresentationStep: Equatable, Sendable, Identifiable {
    public var id: Int { n }
    /// 0 is the opening card; the last step is the closing card.
    public var n: Int
    /// The block this step is about (nil for the opening and closing cards).
    public var block: BlockID?
    public var title: String
    public var note: String
    /// True when the note is the designer's (from notes.json), false when One Roof wrote it from the graph.
    public var written: Bool
    /// Blocks walked up to and including this step.
    public var lit: [BlockID]
    /// Forward wires walked up to and including this step (both ends lit).
    public var walked: [WireID]
    /// The wires that brought the walk to this block.
    public var arriving: [WireID]
}

public struct Presentation: Equatable, Sendable {
    public var title: String
    public var steps: [PresentationStep]
    /// How many of the block steps carry the designer's own note.
    public var writtenCount: Int { steps.filter { $0.block != nil && $0.written }.count }
    public var blockSteps: Int { steps.filter { $0.block != nil }.count }

    public static let introKey = "_intro", outroKey = "_outro"

    /// The walk through `g` with `notes` (block id → note, plus `_intro` / `_outro`).
    public static func make(_ g: Graph, notes: [String: String] = [:], title: String? = nil) -> Presentation {
        let name = title ?? g.settings["name"]?.string ?? g.settings["recipe"]?.string ?? "Recipe"
        let speech = GraphSpeech(g)
        let order = GraphOrder.topological(g, includeGhosts: false).filter { g.block($0) != nil }
        let forward = g.wires.filter { !$0.isSendBack }
        func note(_ k: String) -> String? { notes[k].flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 } }
        var steps: [PresentationStep] = []
        let summary = g.settings["summary"]?.string ?? g.settings["description"]?.string
        steps.append(PresentationStep(n: 0, block: nil, title: name, note: note(introKey) ?? summary.map { "\($0) \(order.count) steps follow." } ?? "\(order.count) steps, in the order work moves through them.",
                                      written: note(introKey) != nil, lit: [], walked: [], arriving: []))
        var lit: [BlockID] = [], walked: [WireID] = []
        for id in order {
            guard let b = g.block(id) else { continue }
            let litSet = Set(lit)
            let arriving = forward.filter { $0.to.block == id && litSet.contains($0.from.block) }.map(\.id)
            lit.append(id); walked += arriving
            let backs = g.wires.filter { $0.isSendBack && $0.from.block == id }
            var generated = speech.sentence(b)
            if let does = g.role(b.typeRef?.name ?? id)?.properties["does"]?.string { generated += " It does this: \(does)" }
            if let asks = b.properties["asks"]?.string { generated += " It asks \(asks)." }
            if let check = b.properties["check"]?.string { generated += " The finish line checks: \(check)." }
            for w in backs { generated += " It can send work back to \(g.block(w.to.block)?.label ?? w.to.block)" + (w.says.map { ": \($0)" } ?? ".") }
            steps.append(PresentationStep(n: steps.count, block: id, title: b.label, note: note(id) ?? generated, written: note(id) != nil,
                                          lit: lit, walked: walked, arriving: arriving))
        }
        let ending = g.blocks.first { $0.kind == .finish }?.properties["check"]?.string
        steps.append(PresentationStep(n: steps.count, block: nil, title: "The end", note: note(outroKey) ?? ending.map { "Every case ends at the finish line: \($0)." } ?? "That is the whole recipe.",
                                      written: note(outroKey) != nil, lit: lit, walked: walked, arriving: []))
        return Presentation(title: name, steps: steps)
    }

    /// The walk for a recipe file and its `<name>.notes.json`.
    public static func load(definition: URL) throws -> Presentation {
        let (g, _) = try RecipeCodec().load(definition)
        let url = CanvasSidecars.notesURL(for: definition)
        var notes: [String: String] = [:]
        if FileManager.default.fileExists(atPath: url.path) { notes = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: url)) }
        return make(g, notes: notes)
    }

    /// The walk as plain text (a handout, and what VoiceOver reads step by step).
    public var text: String {
        steps.map { s in
            "\(s.n == 0 ? "" : "\(s.n). ")\(s.title)\n   \(s.note)\(s.written || s.block == nil ? "" : " (written from the graph)")"
        }.joined(separator: "\n")
    }
}
