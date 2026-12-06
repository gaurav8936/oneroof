import Foundation

// LAB-2802 · polish · The declared wire types of a recipe file. A transition (or a store's `read_by`) joins an output
// port to an input port (the codec picks the pair, `RecipeCodec.ports`). When both ports' types are declared in the
// file (format v3: `{"name", "type"}`), the output's type must feed the input's: the same type, a declared widening
// (built-in or, inside the project's `PortTypeScope`, the project's own), or a canvas wildcard. The canvas already
// refuses such a wire when a person draws it (`GraphEditor.refusal`); a file written by hand, by an importer or by a
// generator was never compared. Ports whose type is only guessed from a name, or comes from an engine part, are left
// alone: this rule reads what the file declares and nothing else.
//
// Two kinds of wire are not data hand-offs and are skipped: a **send-back** carries the checker's verdict back to the
// maker as feedback (the codec ties it to the maker's first input), and a wire out of the **request block** hands the
// whole case, attachments and all, to the first stage (the empty recipe's `request → reader.document`).
//
// Measured before it was added (`20261205_25_polish-notes.md`): Acme's three recipes and the F8 example project's two
// are clean, so it is part of R0 (an error, on the wire), not a separate warning. The full suite then found the two
// conventions above in built-in generators (a blueprint import's `review → fix` send-back, the empty recipe's request
// wire); neither is a mismatch, so both are skipped rather than the rule demoted.

public enum RecipeWireTypes {
    public struct Mismatch: Equatable, Sendable {
        public var wire: WireID
        public var from: PortRef
        public var to: PortRef
        public var fromType: PortType
        public var toType: PortType
        public var message: String {
            "wire \(wire): \(from.block).\(from.port) is declared as \(fromType), which cannot feed \(to.block).\(to.port) (declared as \(toType))"
        }
    }

    /// Every transition or read wire whose two declared port types do not join, in wire order. Run it inside the
    /// project's port-type scope (`CheckContext.portTypes.run`) so the project's own widenings count.
    public static func mismatches(_ g: Graph) -> [Mismatch] { compare(g).mismatches }

    /// How many wires had a declared type at both ends (what the rule could compare), and the ones that do not join.
    public static func compare(_ g: Graph) -> (compared: Int, mismatches: [Mismatch]) {
        var out: [Mismatch] = [], n = 0
        let ghosts = Set(g.ghosts.map(\.id))
        for w in g.wires where (w.source == .transition || w.source == .reads) && !w.isSendBack {
            guard !ghosts.contains(w.from.block), !ghosts.contains(w.to.block),
                  let a = g.block(w.from.block), let b = g.block(w.to.block), a.typeRef?.part != .data,
                  let o = a.ports.output(w.from.port), let i = b.ports.input(w.to.port),
                  o.origin == .declared, i.origin == .declared else { continue }
            n += 1
            if o.type.feeds(i.type) { continue }
            out.append(Mismatch(wire: w.id, from: w.from, to: w.to, fromType: o.type, toType: i.type))
        }
        return (n, out)
    }
}
