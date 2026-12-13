import Foundation

/// One Roof v2 themes (UI v2 packet, theme/tokens.json): Daylight · Graphite · Midnight, chosen per panel, so a light
/// sessions panel can sit next to a dark terminal ("Apple meets terminal"). Paper is retired (owner, 2026-10-18: "no
/// off-white paper"); Blueprint stays as a hidden terminal-only theme. LAB-601: four pastel light themes (Mint, Sky,
/// Lavender, Peach) are Daylight with softly tinted backgrounds; new cases go at the end (menu tags index `allCases`).
/// LAB-2840 (owner, 7 Dec): the iPhone's three newer looks come to the Mac as dark themes: Deep Graphite (sky accent),
/// Lagoon (deep teal, amber accent) and Indigo (mint accent), the same colours as the phone (ios/OneRoofPhone/Look.swift).
public enum ThemeName: String, CaseIterable, Identifiable, Codable, Sendable {
    case daylight, graphite, midnight, blueprint
    case mint, sky, lavender, peach
    case deepGraphite, lagoon, indigo
    public var id: String { rawValue }
    public var label: String { self == .deepGraphite ? "Deep Graphite" : rawValue.capitalized }
    public var isDark: Bool { [.graphite, .midnight, .blueprint, .deepGraphite, .lagoon, .indigo].contains(self) }
    /// The coloured dark themes from the iPhone (LAB-2840).
    public static let deepColours: [ThemeName] = [.deepGraphite, .lagoon, .indigo]
    /// The pastel light themes (LAB-601), each named after the `Pastel` it is tinted with.
    public static let pastels: [ThemeName] = [.mint, .sky, .lavender, .peach]
    /// The pastel a pastel theme is tinted with (nil for Daylight and the dark themes).
    public var pastel: Pastel? { Self.pastels.contains(self) ? Pastel.named(rawValue) : nil }
    /// The themes offered for panels and centre views; Blueprint only for the terminal.
    public static let panelChoices: [ThemeName] = [.daylight, .graphite, .midnight] + pastels + deepColours
    public static let terminalChoices: [ThemeName] = [.daylight, .graphite, .midnight] + pastels + deepColours + [.blueprint]
    /// What a light theme turns into while the panels follow macOS Dark Mode.
    public var darkTwin: ThemeName { isDark ? self : .midnight }

    /// v0.1 names map onto v2: Light and Paper → Daylight, Dim → Graphite, Dark → Midnight.
    public init?(stored: String) {
        switch stored {
        case "light", "paper": self = .daylight
        case "dim": self = .graphite
        case "dark": self = .midnight
        default:
            guard let t = ThemeName(rawValue: stored) else { return nil }
            self = t
        }
    }

    public init(from d: Decoder) throws {
        let s = try d.singleValueContainer().decode(String.self)
        guard let t = ThemeName(stored: s) else {
            throw DecodingError.dataCorrupted(.init(codingPath: d.codingPath, debugDescription: "unknown theme \(s)"))
        }
        self = t
    }
}

/// An sRGB colour as 0xRRGGBB with an optional alpha (tokens.json writes alpha as RRGGBBAA).
public struct RGB: Equatable, Hashable, Sendable {
    public var hex: UInt32
    public var alpha: Double
    public init(_ hex: UInt32, alpha: Double = 1) { self.hex = hex; self.alpha = alpha }
    /// 0xRRGGBBAA.
    public init(rgba: UInt32) { self.init(rgba >> 8, alpha: Double(rgba & 0xFF) / 255) }
    public var r: Double { Double((hex >> 16) & 0xFF) / 255 }
    public var g: Double { Double((hex >> 8) & 0xFF) / 255 }
    public var b: Double { Double(hex & 0xFF) / 255 }
    public var css: String { String(format: "#%06x", hex) }
    public func opacity(_ a: Double) -> RGB { RGB(hex, alpha: a) }

    /// This colour painted over an opaque background.
    public func over(_ bg: RGB) -> RGB {
        guard alpha < 1 else { return self }
        func mix(_ f: Double, _ b: Double) -> UInt32 { UInt32((f * alpha + b * (1 - alpha)) * 255 + 0.5) }
        return RGB(mix(r, bg.r) << 16 | mix(g, bg.g) << 8 | mix(b, bg.b))
    }

    /// WCAG relative luminance (alpha ignored; composite with `over` first).
    public var luminance: Double {
        func lin(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    /// WCAG contrast ratio between two opaque colours (1…21).
    public static func contrast(_ a: RGB, _ b: RGB) -> Double {
        let (l1, l2) = (max(a.luminance, b.luminance), min(a.luminance, b.luminance))
        return (l1 + 0.05) / (l2 + 0.05)
    }
}

/// How a status pill draws its edge.
public enum PillEdge: Equatable, Sendable { case none, solid(RGB), dashed(RGB), strike }

/// A status pill: fill (nil = none), text colour and edge, per theme.
public struct PillStyle: Equatable, Sendable {
    public var fill: RGB?
    public var text: RGB
    public var edge: PillEdge
}

/// The terminal's colours (fed to libghostty as a Ghostty config).
public struct TerminalTokens: Equatable, Sendable {
    public var background: RGB
    public var foreground: RGB
    public var cursor: RGB
    public var selection: RGB
    public var paneHeader: RGB
    public var summaryStrip: RGB
    public var ansi: [RGB]
}

/// Colour tokens for one theme (tokens.json `themes.<name>`). Views never use a hex literal: everything comes from here.
public struct ThemeTokens: Sendable {
    public var name: ThemeName
    public var window: RGB
    public var toolbar: RGB
    public var sidebar: RGB
    public var surface: RGB
    public var surface2: RGB
    public var control: RGB
    public var separator: RGB
    public var separatorStrong: RGB
    public var text: RGB
    public var text2: RGB
    public var text3: RGB
    public var selection: RGB
    public var accent: RGB
    public var accentText: RGB
    public var onAccent: RGB
    public var now: RGB
    public var diffAddFill: RGB
    public var diffDelFill: RGB
    public var diffAddText: RGB
    public var diffDelText: RGB
    public var terminal: TerminalTokens
    public var isDark: Bool { name.isDark }

    /// The desk gradient behind fleet views (Overview, Board, Decisions, Subagents), top → bottom.
    public var desk: (top: RGB, bottom: RGB) {
        switch name {
        case _ where !isDark: return (RGB(0xDCE3EE), RGB(0xC3CCDA))
        case .graphite: return (RGB(0x4A4E5A), RGB(0x2E3038))
        case .deepGraphite: return (RGB(0x3A3F47), RGB(0x1E2125))
        case .lagoon: return (RGB(0x175A64), RGB(0x082C33))
        case .indigo: return (RGB(0x303783), RGB(0x14173F))
        default: return (RGB(0x1E2030), RGB(0x0B0C10))
        }
    }

    /// LAB-1233 · Learn Radio's "display" (the dark now-playing panel, the dial, the pressed band key and the play key):
    /// dark in every look, as the Learn prototype draws it (--disp, --dtx, --dmute, --dacc, --keyedge).
    public var display: (fill: RGB, text: RGB, mute: RGB, accent: RGB, keyEdge: RGB) {
        switch name {
        case .graphite: return (RGB(0x1C1C1E), RGB(0xF2F2F7), RGB(0x98989D), RGB(0x64D2FF), RGB(0x1C1C1E))
        case .midnight, .blueprint: return (RGB(0x0B0B0D), RGB(0xE5E5EA), RGB(0x8E8E93), RGB(0x64D2FF), RGB(0x000000))
        default: return (RGB(0x1C1C1E), RGB(0xF2F2F7), RGB(0x98989D), RGB(0x64D2FF), RGB(0xC7C8D0))
        }
    }

    // v0.1 names, kept so older views read the v2 palette.
    public var background: RGB { window }
    public var secondaryText: RGB { text2 }
    public var border: RGB { separator }
    /// Needs-you text on this theme (the only red in the UI). LAB-1951: Graphite's cards (surface #3A3A3C) are lighter
    /// than Midnight's, so its red is raised to its terminal's bright red (#FF8A82, 4.98:1 there; #FF6961 was 4.02:1).
    public var needsText: RGB {
        name == .graphite ? RGB(0xFF8A82) : ThemeName.deepColours.contains(name) ? RGB(0xFFA39D) : isDark ? RGB(0xFF6961) : RGB(0xC4261D)
    }

    /// LAB-2339 · Inbox v4.0: the console (list rows and the panel), dark in every look, so fixed values.
    public var console: ConsoleTokens { .fixed }

    // MARK: Syntax (S07 §1.5)

    /// Editor token colours: Daylight is Xcode's light palette; Graphite and Midnight use the Xcode Dark equivalents.
    /// Graphite's surface is lighter, so its comment grey is raised to #9CA7B2 to keep 4.5:1 (Midnight keeps #7F8C98).
    public func syntax(_ k: TokenKind) -> RGB {
        // LAB-2840: the coloured dark themes lift Midnight's token colours until they read at 4.5:1 on their surface.
        if ThemeName.deepColours.contains(name), k != .plain {
            return Self.lighten(ThemeName.midnight.tokens.syntax(k), until: 4.5, on: surface)
        }
        switch (k, isDark) {
        case (.keyword, false): return RGB(0x9B2393)
        case (.string, false): return RGB(0xC41A16)
        case (.comment, false): return RGB(0x5D6C79)
        case (.type, false): return RGB(0x0B4F79)
        case (.function, false): return RGB(0x326D74)
        case (.number, false): return RGB(0x1C00CF)
        case (.keyword, true): return RGB(0xFF7AB2)
        case (.string, true): return RGB(0xFF8170)
        case (.comment, true): return name == .graphite ? RGB(0x9CA7B2) : RGB(0x7F8C98)
        case (.type, true): return RGB(0x6BDFFF)
        case (.function, true): return RGB(0x67B7A4)
        case (.number, true): return RGB(0xD9C97C)
        case (.plain, _): return text
        }
    }

    // MARK: Status

    /// The status dot colour (the same in every theme).
    public static func dot(_ s: SessionStatus) -> RGB { StatusPalette.dot(s) }
    /// The status dot on this theme (Daylight darkens Ready and Idle so a 7 pt dot still reads at 3:1).
    public func statusColor(_ s: SessionStatus) -> RGB { StatusPalette.dot(s, theme: name) }
    public func pill(_ s: SessionStatus) -> PillStyle { StatusPalette.pill(s, theme: name) }

    // MARK: Stickers (APPEARANCE §5)

    /// Fill and ink for a sticker on this theme: Daylight uses the pastel pair; Graphite and Midnight use the ink hue
    /// at 20% over the panel, with the ink lightened until it reads at 4.5:1.
    public func sticker(_ p: Pastel, on bg: RGB? = nil) -> (fill: RGB, ink: RGB) {
        guard isDark else { return (p.lightFill, p.lightInk) }
        let base = bg ?? sidebar
        let fill = p.lightInk.opacity(0.2).over(base)
        return (fill, Self.lighten(p.lightInk, until: 4.5, on: fill))
    }

    /// Blend a colour towards white until it reaches `ratio` against `bg`.
    public static func lighten(_ c: RGB, until ratio: Double, on bg: RGB) -> RGB {
        var t = 0.0
        var out = c
        while RGB.contrast(out, bg) < ratio && t < 1 {
            t += 0.04
            out = RGB(0xFFFFFF, alpha: t).over(c)
        }
        return out
    }

    /// Ghostty config lines for a terminal in this theme.
    public var ghosttyConfig: String {
        let t = terminal
        var lines = [
            "background = \(t.background.css)",
            "foreground = \(t.foreground.css)",
            "cursor-color = \(t.cursor.css)",
            "selection-background = \(t.selection.over(t.background).css)",
            "selection-foreground = \(t.foreground.css)",
        ]
        for (i, c) in t.ansi.enumerated() { lines.append("palette = \(i)=\(c.css)") }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Status colours (tokens.json `status`). Labels: Needs you · Working · Ready · Idle · Next · Planned · Tonight · Exited · Parked.
public enum StatusPalette {
    public static func dot(_ s: SessionStatus) -> RGB {
        switch s {
        case .needsYou: return RGB(0xFF453A)
        case .running: return RGB(0x0A84FF)
        case .done: return RGB(0x30D158)
        case .idle: return RGB(0xC7C7CC)
        case .next: return RGB(0x8E8E93)
        case .planned: return RGB(0xC7C7CC)
        case .exited: return RGB(0x636366)
        case .doNotUse: return RGB(0x48484A)
        }
    }

    public static func dot(_ s: SessionStatus, theme: ThemeName) -> RGB {
        // LAB-2840: the coloured dark planes are lighter than Midnight's, so a dot is lifted until it reads at 3:1
        // on the theme's lightest plane (its surface).
        if ThemeName.deepColours.contains(theme) { return ThemeTokens.lighten(dot(s), until: 3, on: theme.tokens.surface) }
        guard !theme.isDark else { return dot(s) }
        switch s {
        case .done: return RGB(0x1F9D55)
        case .idle: return RGB(0x7C7C80)
        default: return dot(s)
        }
    }

    /// The v2 label for a status (Running reads "Working", Done reads "Ready", Do not use reads "Parked").
    public static func label(_ s: SessionStatus) -> String {
        switch s {
        case .needsYou: return "Needs you"
        case .running: return "Working"
        case .done: return "Ready"
        case .idle: return "Idle"
        case .next: return "Next"
        case .planned: return "Planned"
        case .exited: return "Exited"
        case .doNotUse: return "Parked"
        }
    }

    /// Dot for a scheduled ("Tonight") session.
    public static let scheduledDot = RGB(0x64D2FF)

    public static func scheduledPill(theme: ThemeName) -> PillStyle {
        switch theme {
        case _ where !theme.isDark: return PillStyle(fill: RGB(0xE6EFFC), text: RGB(0x2B63C0), edge: .none)
        case .graphite: return PillStyle(fill: RGB(rgba: 0x0A84FF29).over(RGB(0x3A3A3C)), text: RGB(0xA9D1FF), edge: .none)
        default: return PillStyle(fill: RGB(rgba: 0x0A84FF1F).over(RGB(0x1C1C1E)), text: RGB(0x9CCBFF), edge: .none)
        }
    }

    /// Pill colours per theme. Translucent fills are composited over the theme's surface so contrast is testable.
    public static func pill(_ s: SessionStatus, theme: ThemeName) -> PillStyle {
        let light = !theme.isDark
        let deep = ThemeName.deepColours.contains(theme)   // LAB-2840: coloured planes, so their own surface and meta text
        let surface: RGB = theme == .graphite ? RGB(0x3A3A3C) : (light || deep ? theme.tokens.surface : RGB(0x1C1C1E))
        let quiet: RGB = light ? RGB(0x6E6E73) : deep ? theme.tokens.text3 : (theme == .graphite ? RGB(0xAEAEB2) : RGB(0x8E8E93))
        switch s {
        case .needsYou:
            return light ? PillStyle(fill: RGB(0xFFE5E3), text: RGB(0xC4261D), edge: .solid(RGB(0xF5B5AE)))
                         : PillStyle(fill: RGB(0xFF453A), text: RGB(0x1A0E0E), edge: .solid(RGB(0xFF453A)))
        case .running:
            return light ? PillStyle(fill: RGB(0xECEDF2), text: RGB(0x1C1C1E), edge: .none)
                         : PillStyle(fill: RGB(rgba: 0xFFFFFF14).over(surface), text: theme == .graphite ? RGB(0xF2F2F7) : RGB(0xE5E5EA), edge: .none)
        case .done:
            switch theme {
            case _ where light: return PillStyle(fill: RGB(0xDDF6E5), text: RGB(0x1F7A3D), edge: .none)
            case .graphite: return PillStyle(fill: RGB(rgba: 0x30D15829).over(surface), text: RGB(0x7FE0A0), edge: .none)
            case _ where deep: return PillStyle(fill: RGB(rgba: 0x30D15829).over(surface), text: RGB(0x9CF5B8), edge: .none)
            default: return PillStyle(fill: RGB(rgba: 0x30D15824).over(surface), text: RGB(0x30D158), edge: .none)
            }
        case .idle:
            return PillStyle(fill: nil, text: quiet, edge: .none)
        case .next:
            switch theme {
            case _ where light: return PillStyle(fill: nil, text: RGB(0x48484A), edge: .dashed(RGB(0xB8B9C0)))
            case .graphite: return PillStyle(fill: nil, text: RGB(0xE5E5EA), edge: .dashed(RGB(0x8E8E93)))
            default: return PillStyle(fill: nil, text: RGB(0xE5E5EA), edge: .dashed(RGB(0x636366)))
            }
        case .planned:
            switch theme {
            case _ where light: return PillStyle(fill: nil, text: RGB(0x6E6E73), edge: .dashed(RGB(0xC7C8D0)))
            case .graphite: return PillStyle(fill: nil, text: RGB(0xAEAEB2), edge: .dashed(RGB(0x636366)))
            case _ where deep: return PillStyle(fill: nil, text: theme.tokens.text2, edge: .dashed(theme.tokens.separatorStrong))
            default: return PillStyle(fill: nil, text: RGB(0xAEAEB2), edge: .dashed(RGB(0x48484A)))
            }
        case .exited:
            return PillStyle(fill: nil, text: quiet, edge: .none)
        case .doNotUse:
            return PillStyle(fill: nil, text: quiet, edge: .strike)
        }
    }
}

/// The agent mark: a monogram squircle in the agent's colour. The two Claude accounts get their own
/// colours so they tell apart at a glance. Same colours in every theme.
public enum AgentMark: String, CaseIterable, Sendable {
    case claude1, claude2, codex, kimi, gemini, antigravity, opencode, goose, hermes, shell

    /// `marks` without Claude2 when this Mac has no second Claude account (~/.claude-2).
    public static func available(_ marks: [AgentMark], home: String = NSHomeDirectory()) -> [AgentMark] {
        AccountResolver.claudeAccounts(home: home).contains("Claude2") ? marks : marks.filter { $0 != .claude2 }
    }

    public var mono: String {
        switch self {
        case .claude1: return "C1"
        case .claude2: return "C2"
        case .codex: return "CX"
        case .kimi: return "KM"
        case .gemini: return "GM"
        case .antigravity: return "AG"
        case .opencode: return "OC"
        case .goose: return "GS"
        case .hermes: return "HM"
        case .shell: return ">_"
        }
    }

    public var fill: RGB {
        switch self {
        case .claude1: return RGB(0xFF9F0A)
        case .claude2: return RGB(0xFFD60A)
        case .codex: return RGB(0x30D158)
        case .kimi: return RGB(0xBF5AF2)
        case .gemini: return RGB(0x0A84FF)
        case .antigravity: return RGB(0xFF375F)
        case .opencode: return RGB(0x00A6A6)
        case .goose: return RGB(0xD4A017)
        case .hermes: return RGB(0x7D7AFF)
        case .shell: return RGB(0xC7C7CC)
        }
    }

    public static let ink = RGB(0x1C1C1E)

    /// Shell squircle on dark panels.
    public func fill(dark: Bool) -> RGB { self == .shell && dark ? RGB(0x3A3A3C) : fill }
    public func ink(dark: Bool) -> RGB { self == .shell && dark ? RGB(0xE5E5EA) : Self.ink }

    /// The mark for an agent on an account ("Claude2" → C2; any other Claude account → C1).
    public init(agent: AgentKind, account: String?) {
        switch agent {
        case .claude: self = (account ?? "").contains("2") ? .claude2 : .claude1
        case .codex: self = .codex
        case .kimi: self = .kimi
        case .gemini: self = .gemini
        case .agy: self = .antigravity
        case .opencode: self = .opencode
        case .goose: self = .goose
        case .hermes: self = .hermes
        case .shell: self = .shell
        }
    }
}

public extension ThemeName {
    var tokens: ThemeTokens {
        switch self {
        case .daylight:
            return ThemeTokens(
                name: self, window: RGB(0xFFFFFF), toolbar: RGB(0xF6F7FA), sidebar: RGB(0xF0F1F6), surface: RGB(0xFFFFFF),
                surface2: RGB(0xF2F2F7), control: RGB(0xE6E8EF), separator: RGB(0xD4D5DD), separatorStrong: RGB(0x868791),   // LAB-2071: edges you can see
                text: RGB(0x1C1C1E), text2: RGB(0x4A4A52), text3: RGB(0x5F5F66),   // LAB-2071: meta text reads at 4.5:1
                selection: RGB(0xDCE8FF), accent: RGB(0x0A84FF), accentText: RGB(0x0066CC), onAccent: RGB(0xFFFFFF),
                now: RGB(0x8A5A00),
                diffAddFill: RGB(0xE9F8EE), diffDelFill: RGB(0xFDECEC), diffAddText: RGB(0x1F7A3D), diffDelText: RGB(0xD70015),
                terminal: TerminalTokens(
                    background: RGB(0xFFFFFF), foreground: RGB(0x1C1C1E), cursor: RGB(0x0A84FF), selection: RGB(rgba: 0x0A84FF33),
                    paneHeader: RGB(0xF6F7FA), summaryStrip: RGB(0xF0F1F6),
                    ansi: [0x1C1C1E, 0xC4261D, 0x1F7A3D, 0x8A5A00, 0x0058C2, 0x8E3FA8, 0x0B6B73, 0x5E5E66,
                           0x8E8E93, 0xD70015, 0x1A7A3C, 0x7A5000, 0x0066CC, 0x9A3FB8, 0x0B7A80, 0x1C1C1E].map { RGB($0) }))
        case .graphite:
            return ThemeTokens(
                name: self, window: RGB(0x2C2C2E), toolbar: RGB(0x323236), sidebar: RGB(0x262628), surface: RGB(0x3A3A3C),
                surface2: RGB(0x323236), control: RGB(0x48484A), separator: RGB(0x56565A), separatorStrong: RGB(0x8A8A90),   // LAB-2071
                text: RGB(0xF2F2F7), text2: RGB(0xC7C7CC), text3: RGB(0xB0B0B5),
                selection: RGB(rgba: 0x0A84FF33), accent: RGB(0x0A84FF), accentText: RGB(0x64D2FF), onAccent: RGB(0xFFFFFF),
                now: RGB(0xFFD60A),
                diffAddFill: RGB(rgba: 0x30D15824), diffDelFill: RGB(rgba: 0xFF453A24), diffAddText: RGB(0x4CD964), diffDelText: RGB(0xFFA39D),
                terminal: TerminalTokens(
                    background: RGB(0x232325), foreground: RGB(0xF2F2F7), cursor: RGB(0xF2F2F7), selection: RGB(rgba: 0x0A84FF55),
                    paneHeader: RGB(0x2C2C2E), summaryStrip: RGB(0x262628),
                    ansi: [0x232325, 0xFF6961, 0x30D158, 0xFFD60A, 0x5AA9FF, 0xD08CF2, 0x64D2FF, 0xE5E5EA,
                           0x8E8E93, 0xFF8A82, 0x4CD964, 0xFFE066, 0x80BDFF, 0xDA8FFF, 0x8AE1FF, 0xFFFFFF].map { RGB($0) }))
        case .midnight:
            return ThemeTokens(
                name: self, window: RGB(0x161618), toolbar: RGB(0x1C1C1E), sidebar: RGB(0x121214), surface: RGB(0x1C1C1E),
                surface2: RGB(0x2C2C2E), control: RGB(0x2C2C2E), separator: RGB(0x38383C), separatorStrong: RGB(0x76767C),   // LAB-2071
                text: RGB(0xE5E5EA), text2: RGB(0xBCBCC1), text3: RGB(0x9E9EA3),
                selection: RGB(rgba: 0x0A84FF33), accent: RGB(0x0A84FF), accentText: RGB(0x64D2FF), onAccent: RGB(0xFFFFFF),
                now: RGB(0xFFD60A),
                diffAddFill: RGB(rgba: 0x30D15824), diffDelFill: RGB(rgba: 0xFF453A24), diffAddText: RGB(0x30D158), diffDelText: RGB(0xFF6961),
                terminal: TerminalTokens(
                    background: RGB(0x0B0B0D), foreground: RGB(0xE5E5EA), cursor: RGB(0xE5E5EA), selection: RGB(rgba: 0x0A84FF55),
                    paneHeader: RGB(0x161618), summaryStrip: RGB(0x121214),
                    ansi: [0x0B0B0D, 0xFF453A, 0x30D158, 0xFFD60A, 0x0A84FF, 0xBF5AF2, 0x64D2FF, 0xE5E5EA,
                           0x636366, 0xFF6961, 0x4CD964, 0xFFE066, 0x409CFF, 0xDA8FFF, 0x8AE1FF, 0xFFFFFF].map { RGB($0) }))
        case .blueprint:
            // Hidden, terminal-only; panel tokens follow Midnight so a stray choice still reads.
            var t = ThemeName.midnight.tokens
            t.name = self
            t.terminal = TerminalTokens(
                background: RGB(0x0B2A5B), foreground: RGB(0xF2F6FF), cursor: RGB(0xFFD84D), selection: RGB(0x2A5A9E),
                paneHeader: RGB(0x103571), summaryStrip: RGB(0x0D2F66),
                ansi: [0x103571, 0xFF9A9A, 0x7EF0C8, 0xFFD84D, 0x9CC3FF, 0xE2B4FF, 0x8AE8F0, 0xD8E3F7,
                       0x5679B0, 0xFFB8B8, 0xA4F5DA, 0xFFE68A, 0xC0D9FF, 0xEDCCFF, 0xB0F0F5, 0xFFFFFF].map { RGB($0) })
            return t
        case .mint:
            return pastelTheme(window: 0xF3FAF6, toolbar: 0xEEF7F2, sidebar: 0xEBF6F0, surface: 0xFBFEFC, surface2: 0xE8F4ED,
                               control: 0xD9ECE1, separator: 0xC3D9CB, separatorStrong: 0x6F907C, selection: 0xCDEBDB)
        case .sky:
            return pastelTheme(window: 0xF3F7FE, toolbar: 0xEEF3FC, sidebar: 0xEBF1FC, surface: 0xFBFCFF, surface2: 0xE7EEFA,
                               control: 0xD8E3F6, separator: 0xC2CEE6, separatorStrong: 0x7086AC, selection: 0xD2E2FF)
        case .lavender:
            return pastelTheme(window: 0xF8F5FE, toolbar: 0xF3EFFC, sidebar: 0xF4F0FC, surface: 0xFDFCFF, surface2: 0xEEE8F9,
                               control: 0xE2D9F4, separator: 0xCFC4E6, separatorStrong: 0x8676A8, selection: 0xE3D6FA)
        case .peach:
            return pastelTheme(window: 0xFFF8F1, toolbar: 0xFCF3EA, sidebar: 0xFCF1E6, surface: 0xFFFDFA, surface2: 0xF9EEE3,
                               control: 0xF0E0CF, separator: 0xE0CDB8, separatorStrong: 0x987B5C, selection: 0xFBE2C8)
        case .deepGraphite:
            return deepTheme(window: 0x25282D, toolbar: 0x2B2F35, sidebar: 0x212428, surface: 0x33373E, surface2: 0x2B2F35,
                             control: 0x3F444C, separator: 0x4B5058, separatorStrong: 0x8A9099,
                             text: 0xF4F6F8, text2: 0xD2D6DC, text3: 0xB3B9C2, accent: 0x8FD0FF, onAccent: 0x0B1420, now: 0xFFD60A,
                             termBG: 0x1B1E22, termFG: 0xEEF0F2)
        case .lagoon:
            return deepTheme(window: 0x0C3A42, toolbar: 0x0F424B, sidebar: 0x0A333A, surface: 0x14505A, surface2: 0x104650,
                             control: 0x1E5C66, separator: 0x2A6A74, separatorStrong: 0x6FA5AD,
                             text: 0xF2FAFB, text2: 0xD3EEF0, text3: 0xAFD6DA, accent: 0xFFC66B, onAccent: 0x1E1405, now: 0xFFE08A,
                             termBG: 0x06222A, termFG: 0xEAF6F7)
        case .indigo:
            return deepTheme(window: 0x1C2058, toolbar: 0x21266A, sidebar: 0x181B4C, surface: 0x2A3074, surface2: 0x242A66,
                             control: 0x363C84, separator: 0x444B92, separatorStrong: 0x8A90D0,
                             text: 0xF4F5FF, text2: 0xD9DCFA, text3: 0xB8BDF0, accent: 0x7FE8C8, onAccent: 0x0A1A14, now: 0xFFD60A,
                             termBG: 0x10123A, termFG: 0xEEF0FF)
        }
    }

    /// A coloured dark theme (LAB-2840): Graphite's status, diff and ANSI colours on the theme's own planes, with its
    /// accent (a light colour, so `onAccent` is dark) and its own terminal ground.
    private func deepTheme(window: UInt32, toolbar: UInt32, sidebar: UInt32, surface: UInt32, surface2: UInt32,
                           control: UInt32, separator: UInt32, separatorStrong: UInt32, text: UInt32, text2: UInt32,
                           text3: UInt32, accent: UInt32, onAccent: UInt32, now: UInt32, termBG: UInt32, termFG: UInt32) -> ThemeTokens {
        var t = ThemeName.graphite.tokens
        t.name = self
        t.window = RGB(window); t.toolbar = RGB(toolbar); t.sidebar = RGB(sidebar); t.surface = RGB(surface)
        t.surface2 = RGB(surface2); t.control = RGB(control); t.separator = RGB(separator)
        t.separatorStrong = RGB(separatorStrong); t.text = RGB(text); t.text2 = RGB(text2); t.text3 = RGB(text3)
        t.selection = RGB(accent, alpha: 0.2); t.accent = RGB(accent); t.accentText = RGB(accent); t.onAccent = RGB(onAccent)
        t.now = RGB(now)
        t.diffAddText = RGB(0x8CF0A8); t.diffDelText = RGB(0xFFB3AD)   // read at 4.5:1 on the tinted rows over these planes
        t.terminal.background = RGB(termBG); t.terminal.foreground = RGB(termFG); t.terminal.cursor = RGB(accent)
        t.terminal.selection = RGB(accent, alpha: 0.33); t.terminal.paneHeader = RGB(window); t.terminal.summaryStrip = RGB(sidebar)
        t.terminal.ansi[0] = RGB(termBG)
        return t
    }

    /// A pastel light theme (LAB-601): Daylight's text, accent, status and terminal palette on tinted backgrounds.
    /// The tints are pale enough that Daylight's text, status dots and pills keep their contrast (ThemeV2Tests).
    private func pastelTheme(window: UInt32, toolbar: UInt32, sidebar: UInt32, surface: UInt32, surface2: UInt32,
                             control: UInt32, separator: UInt32, separatorStrong: UInt32, selection: UInt32) -> ThemeTokens {
        var t = ThemeName.daylight.tokens
        t.name = self
        t.window = RGB(window); t.toolbar = RGB(toolbar); t.sidebar = RGB(sidebar); t.surface = RGB(surface)
        t.surface2 = RGB(surface2); t.control = RGB(control); t.separator = RGB(separator)
        t.separatorStrong = RGB(separatorStrong); t.selection = RGB(selection)
        // LAB-2071: Daylight's text2/text3 already read at 4.5:1 on these tints, so the pastels keep them.
        t.terminal.background = RGB(surface); t.terminal.paneHeader = RGB(toolbar); t.terminal.summaryStrip = RGB(sidebar)
        return t
    }
}

/// Which theme each panel uses; every panel is independent (APPEARANCE §2). Defaults: Sessions and Files Daylight,
/// Terminal Midnight, Plan Graphite, centre views Daylight. Stored under `panelThemes.v2`; v0.1's `panelThemes` is
/// migrated once (Light/Paper → Daylight, Dim → Graphite, Dark → Midnight).
public struct PanelThemes: Codable, Equatable, Sendable {
    public var sidebar: ThemeName
    public var files: ThemeName
    public var terminal: ThemeName
    public var plan: ThemeName
    public var centre: ThemeName

    public init(sidebar: ThemeName = .daylight, files: ThemeName? = nil, terminal: ThemeName = .midnight,
                plan: ThemeName = .graphite, centre: ThemeName = .daylight) {
        self.sidebar = sidebar; self.files = files ?? sidebar; self.terminal = terminal; self.plan = plan; self.centre = centre
    }

    public static let defaults = PanelThemes()
    public static let storageKey = "panelThemes.v2"
    public static let legacyKey = "panelThemes"

    enum CodingKeys: String, CodingKey { case sidebar, files, terminal, plan, centre }

    /// The themes to draw with: the owner's choice, or its dark twins while macOS is in Dark Mode and the panels
    /// follow it. Dark choices stay as they are.
    public func forAppearance(systemDark: Bool, follow: Bool) -> PanelThemes {
        guard follow && systemDark else { return self }
        return PanelThemes(sidebar: sidebar.darkTwin, files: files.darkTwin, terminal: terminal.darkTwin,
                           plan: plan.darkTwin, centre: centre.darkTwin)
    }

    /// Older settings had no `files` (→ the sessions panel's theme) and no `centre` (→ Daylight). Blueprint is
    /// terminal-only: on any other panel it reads as Midnight.
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func panel(_ t: ThemeName?) -> ThemeName? { t == .blueprint ? .midnight : t }
        sidebar = panel(try? c.decode(ThemeName.self, forKey: .sidebar)) ?? .daylight
        files = panel(try? c.decode(ThemeName.self, forKey: .files)) ?? sidebar
        terminal = (try? c.decode(ThemeName.self, forKey: .terminal)) ?? .midnight
        plan = panel(try? c.decode(ThemeName.self, forKey: .plan)) ?? .graphite
        centre = panel(try? c.decode(ThemeName.self, forKey: .centre)) ?? .daylight
    }

    /// Read from preferences: the v2 key, else a one-time migration of the v0.1 key, else the defaults.
    public static func load(_ defaults: UserDefaults) -> PanelThemes {
        if let d = defaults.data(forKey: storageKey), let t = try? JSONDecoder().decode(PanelThemes.self, from: d) { return Look.retiring(t) }
        if let d = defaults.data(forKey: legacyKey), let t = try? JSONDecoder().decode(PanelThemes.self, from: d) { return t }
        return PanelThemes()
    }
}

/// LAB-2339 · Inbox v4.0 console tokens (handover theme/tokens.md): the dark list rows and panel, the tier marks and
/// the postmark inks. The same in every look (the console is code and data, not mail).
public struct ConsoleTokens: Sendable {
    public var ground: RGB, strip: RGB, edge: RGB, rowEdge: RGB, text: RGB, dim: RGB, link: RGB, needs: RGB
    public var selected: RGB, selectedEdge: RGB, add: RGB, del: RGB, hunk: RGB
    /// Tier marks: (fill, text) for P0 · P1 · P2.
    public var p0: (fill: RGB, text: RGB), p1: (fill: RGB, text: RGB), p2: (fill: RGB, text: RGB)
    /// Postmark inks on the console.
    public var plan: RGB, loop: RGB, stopped: RGB, system: RGB, filedFill: RGB

    public static let fixed = ConsoleTokens(
        ground: RGB(0x0D0D0F), strip: RGB(0x1A1A1E), edge: RGB(0x3A3A40), rowEdge: RGB(0x2C2C31),
        text: RGB(0xE8E8EA), dim: RGB(0x9A9AA2), link: RGB(0x4C9AFF), needs: RGB(0xFF6B5E),
        selected: RGB(0x16233A), selectedEdge: RGB(0x2C3D5C), add: RGB(0x7EE2A0), del: RGB(0xFF9A92), hunk: RGB(0x7FB2FF),
        p0: (RGB(0xFF6B5E), RGB(0x1A0B0A)), p1: (RGB(0xE3B341), RGB(0x1D1608)), p2: (RGB(0x3A3A40), RGB(0xC8C8CE)),
        plan: RGB(0x7FB2FF), loop: RGB(0xC3A6FF), stopped: RGB(0xFF6B5E), system: RGB(0xA8A8B0), filedFill: RGB(0x2A2140))

    public func tier(_ t: InboxTier) -> (fill: RGB, text: RGB) { t == .p0 ? p0 : t == .p1 ? p1 : p2 }

    /// An agent's postmark ink: its badge colour, raised to 4.5:1 on the console.
    public func agentInk(_ mark: SeatMark) -> RGB { ThemeTokens.lighten(mark.fill(dark: true), until: 4.5, on: ground) }
}
