import Foundation

// LAB-2706 · Trials T2b · the rig's block colours as theme tokens (design 08_trials § 3.1; handoff 02_rig), so the rig's
// views carry no hex (app rule § 4). The four new kinds take the design's values in light themes; the around-the-system
// kinds reuse the V2 shape language (a request source and the clock are data blue, a cast binding is a person, a stand-in
// is a write, a model slot a small model). Dark themes follow `ShapeTokens`: the border lifted to 3:1 on the canvas, the
// fill at 24 % over it, the ink lifted to 7:1.

public extension ThemeTokens {
    /// Fill, border and ink for a rig block kind.
    func rig(_ k: RigKind) -> BlockColors {
        switch k {
        case .source, .clock: return block(.data)
        case .cast: return block(.person)
        case .standIn: return block(.write)
        case .slot: return block(.small)
        case .place:
            if isDark { return BlockColors(fill: canvas, border: RGB(0xE5E5EA), ink: RGB(0xFFFFFF), sub: RGB(0xC7C7CC)) }
            return BlockColors(fill: canvas, border: RGB(0x1D1D1F), ink: RGB(0x1D1D1F), sub: RGB(0x6E6E73))
        case .probe: return rigTinted(fill: 0xFDEAF3, border: 0xBE185D, ink: 0x9D174D)
        case .fault: return rigTinted(fill: 0xFFF0EE, border: 0xB42318, ink: 0x912018)
        case .scenario: return rigTinted(fill: 0xF7F9FE, border: 0x1F63D8, ink: 0x1747A6)
        }
    }

    private func rigTinted(fill: UInt32, border: UInt32, ink: UInt32) -> BlockColors {
        if !isDark {
            let i = RGB(ink)
            return BlockColors(fill: RGB(fill), border: RGB(border), ink: i, sub: i.opacity(0.78).over(RGB(fill)))
        }
        let b = RGB(border)
        let f = b.opacity(0.24).over(canvas)
        return BlockColors(fill: f, border: Self.lighten(b, until: 3, on: canvas), ink: Self.lighten(b, until: 7, on: f), sub: Self.lighten(b, until: 4.5, on: f))
    }

    /// The border width a kind draws: a place is a thick black border (§ 3.1).
    func rigBorderWidth(_ k: RigKind) -> Double { k == .place ? 2.5 : 1.25 }

    /// PASS (solid green) and FAIL (solid red) tags, white ink on both (§ 3.1).
    var rigPass: RGB { isDark ? RGB(0x2E8B4E) : RGB(0x2F8A4A) }
    var rigFail: RGB { isDark ? RGB(0xC0392B) : RGB(0xC4261D) }
    var rigTagInk: RGB { RGB(0xFFFFFF) }

    /// A lane: a light tint, a hairline and a small title chip.
    var rigLaneFill: RGB { isDark ? RGB(0xFFFFFF).opacity(0.03) : RGB(0x1D1D1F).opacity(0.025) }
    var rigLaneEdge: RGB { frameLane }
    var rigLaneTitle: RGB { text2 }

    /// Wire strokes: a contract wire, a refused (error) wire, a warning wire, a dashed helper wire.
    var rigWire: RGB { wireForward }
    var rigWireError: RGB { ring(.error)! }
    var rigWireWarning: RGB { ring(.wait)! }
    var rigWireSelected: RGB { ring(.selected)! }

    /// The problem box in the inspector (red) and the holds box (green).
    var rigProblemFill: RGB { diffDelFill }
    var rigProblemInk: RGB { diffDelText }
    var rigHoldsFill: RGB { diffAddFill }
    var rigHoldsInk: RGB { diffAddText }
}

// LAB-2754 · A Rehearse step's tag colours, one place for the overlay's chips and the steps list: fault and no recording
// red, real plain, a stand-in write in the write block's colours (the rig's stand-in kind), everything else (mock,
// plug-in, waits) the amber mock badge.
public struct TagColours: Equatable, Sendable {
    public var fill: RGB
    public var ink: RGB
    public var border: RGB
}

public extension ThemeTokens {
    func rehearseTag(_ tag: String) -> TagColours {
        switch tag {
        case "fault", "missing": return TagColours(fill: diffDelFill, ink: needsText, border: needsText)
        case "real": return TagColours(fill: control, ink: text, border: separator)
        case "stand-in":
            let c = rig(.standIn)
            return TagColours(fill: c.fill, ink: c.ink, border: c.border)
        default: return TagColours(fill: mockFill, ink: mockInk, border: mockInk)
        }
    }
}
