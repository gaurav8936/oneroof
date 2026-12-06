import Foundation

// LAB-2593 · V2 F1 · The shape language's colours as theme tokens (design reference V2 § 5.1, § 5.2, § 6.1), so views
// never carry a hex literal (app rule § 4). Light themes use the design's values; dark themes put the border colour at
// 24 % over the canvas and lighten the ink until it reads at 4.5:1 (the sticker rule, APPEARANCE § 5).

public enum BlockState: String, CaseIterable, Sendable { case normal, selected, error, lit, wait, dim }

public struct BlockColors: Equatable, Sendable {
    public var fill: RGB
    public var border: RGB
    /// The label's colour on the fill.
    public var ink: RGB
    /// The sub-line's colour on the fill.
    public var sub: RGB
}

public extension ThemeTokens {
    /// The canvas behind the blocks.
    var canvas: RGB { isDark ? surface : RGB(0xFFFFFF) }
    /// The dot grid.
    var canvasDot: RGB { isDark ? RGB(0x48484D) : RGB(0xD2D2D7) }

    /// Fill, border and ink for a block kind (§ 5.1). `ghost` draws the dashed suggestion.
    func block(_ k: BlockKind, ghost: Bool = false) -> BlockColors {
        if ghost {
            let ink = isDark ? RGB(0xA1A1A8) : RGB(0x6E6E73)
            return BlockColors(fill: canvas, border: RGB(0xA1A1A8), ink: ink, sub: ink)
        }
        let light: (fill: UInt32, border: UInt32, ink: UInt32) = {
            switch k {
            case .code: return (0xF2F2F5, 0x6E6E73, 0x1D1D1F)
            case .small: return (0xDCF1EE, 0x0F766E, 0x0B4F4A)
            case .lm, .agent: return (0xEFE6FB, 0x7C3AED, 0x4C1D95)
            case .person: return (0xFFF6E6, 0xA5520F, 0x7A3B08)
            case .gate: return (0xFDE7C2, 0xB4690E, 0x6B3A05)
            case .data: return (0xEEF3FD, 0x1D4FAE, 0x173F8A)
            case .write: return (0x1D1D1F, 0x1D1D1F, 0xFFFFFF)
            case .finish: return (0xE2F3E7, 0x2F8A4A, 0x1C5A2F)
            }
        }()
        if !isDark {
            let ink = RGB(light.ink)
            return BlockColors(fill: RGB(light.fill), border: RGB(light.border), ink: ink, sub: ink.opacity(0.78).over(RGB(light.fill)))
        }
        if k == .write {
            let fill = RGB(0x0B0B0C)
            return BlockColors(fill: fill, border: RGB(0x8E8E93), ink: RGB(0xFFFFFF), sub: RGB(0xC7C7CC))
        }
        let border = RGB(light.border)
        let fill = border.opacity(0.24).over(canvas)
        let lifted = Self.lighten(border, until: 3, on: canvas)
        let ink = Self.lighten(border, until: 7, on: fill)
        return BlockColors(fill: fill, border: lifted, ink: ink, sub: Self.lighten(border, until: 4.5, on: fill))
    }

    /// The ring a state draws (§ 5.2); nil for normal and dim.
    func ring(_ s: BlockState) -> RGB? {
        switch s {
        case .selected: return isDark ? RGB(0x4C8DF6) : RGB(0x1F63D8)
        case .error: return isDark ? RGB(0xFF6961) : RGB(0xD9483B)
        case .lit: return isDark ? RGB(0x4CC46E) : RGB(0x2F8A4A)
        case .wait: return isDark ? RGB(0xF0A14A) : RGB(0xE08A2E)
        case .normal, .dim: return nil
        }
    }

    /// LAB-2756 · Coverage heat as a gradient: level 0 (never exercised) is the error red; 1 a light green, 2 a mid
    /// green, 3 the dark green of `.lit` (the busiest blocks). Dark themes lift the greens so each still reads at 3:1 on
    /// the canvas; light themes darken towards level 3.
    func heat(_ level: Int) -> RGB {
        switch max(0, min(3, level)) {
        case 0: return ring(.error)!
        case 1: return isDark ? RGB(0xA8E6B8) : RGB(0x7CC891)
        case 2: return isDark ? RGB(0x6FD38A) : RGB(0x45A862)
        default: return isDark ? RGB(0x3FAE5F) : RGB(0x1E6B37)
        }
    }

    /// Wire strokes (§ 6.1).
    var wireForward: RGB { isDark ? RGB(0x8E8E93) : RGB(0x8E8E93) }
    var wireSendBack: RGB { isDark ? RGB(0xFF6961) : RGB(0xB3261E) }
    var wireGhost: RGB { isDark ? RGB(0x636366) : RGB(0xC7C7CC) }
    var wireLive: RGB { ring(.selected)! }

    /// Ports: a white dot with a grey edge.
    var portFill: RGB { canvas }
    var portEdge: RGB { isDark ? RGB(0x98989D) : RGB(0x8E8E93) }

    /// Badges: MOCK (dashed amber) and the token pill (blue).
    var mockFill: RGB { isDark ? RGB(0x4A3510) : RGB(0xFFF4DC) }
    var mockInk: RGB { isDark ? RGB(0xF5C26B) : RGB(0x8A4B00) }
    var tokenFill: RGB { ring(.selected)! }

    /// Frame strokes and labels (§ 7).
    var frameBudget: RGB { isDark ? RGB(0xE5E5EA) : RGB(0x1D1D1F) }
    var framePattern: RGB { isDark ? RGB(0xA78BFA) : RGB(0x8E8E93) }
    var framePatternFill: RGB { isDark ? RGB(0x7C3AED).opacity(0.08) : RGB(0x7C3AED).opacity(0.035) }
    var frameLane: RGB { isDark ? RGB(0x48484D) : RGB(0xD2D2D7) }

    /// Zone frames (V2 F1 part 2; gap analysis § 3 row 3): one hue per data class, a light tint inside, a solid edge
    /// and a label ink that reads at 4.5:1 on the canvas.
    func zone(_ c: DataClass?) -> (edge: RGB, fill: RGB, ink: RGB) {
        let base: UInt32, lightInk: UInt32
        switch c {
        case .public: (base, lightInk) = (0x2F8A4A, 0x1C5A2F)
        case .synthetic: (base, lightInk) = (0x1D4FAE, 0x173F8A)
        case .confidential: (base, lightInk) = (0xB4690E, 0x7A3B08)
        case .restricted: (base, lightInk) = (0xB3261E, 0x8C1D18)
        case nil: (base, lightInk) = (0x6E6E73, 0x48484D)
        }
        guard isDark else { return (RGB(base), RGB(base).opacity(0.06), RGB(lightInk)) }
        return (Self.lighten(RGB(base), until: 3, on: canvas), RGB(base).opacity(0.12), Self.lighten(RGB(base), until: 4.5, on: canvas))
    }

    /// The marquee rectangle (fill and edge).
    var marqueeFill: RGB { ring(.selected)!.opacity(0.10) }
    var marqueeEdge: RGB { ring(.selected)! }
    /// The minimap: its card, the viewport box, problem dots.
    var minimapFill: RGB { isDark ? RGB(0x1C1C1E) : RGB(0xF5F5F7) }
    var minimapEdge: RGB { isDark ? RGB(0x48484D) : RGB(0xD2D2D7) }
    var minimapViewport: RGB { ring(.selected)! }
    var problemDot: RGB { ring(.error)! }
    /// LAB-2671: the glyph on a port a check warns about (amber; at least 3:1 on the canvas in both themes).
    var portWarning: RGB { isDark ? Self.lighten(RGB(0xE8A33D), until: 3, on: canvas) : RGB(0xB4690E) }

    /// The run bar (§ 4.1): dark blue ready, dark red problems, dark amber warnings, dark green running.
    var runBarReady: RGB { RGB(0x0E2A5C) }
    var runBarProblems: RGB { RGB(0x5C130E) }
    var runBarWarnings: RGB { RGB(0x5A3A06) }
    var runBarRunning: RGB { RGB(0x0F3D1F) }
    var runBarInk: RGB { RGB(0xFFFFFF) }
}
