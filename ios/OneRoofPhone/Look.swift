import SwiftUI
import UIKit

// LAB-2785 · Three looks made for the phone, for contrast (owner, 5 Dec: the Mac's six pastel looks were too faint on
// the list: rows and page nearly the same colour, grey meta text unreadable). Every text colour meets WCAG AAA (≥ 7:1)
// on its row; rows stand off the page with a border. Ratios (text · secondary · meta · accent on the row):
//   Ink   19.6 · 10.9 · 7.3 · 6.7     Night 17.6 · 11.8 · 8.1 · 7.5     Paper 17.5 · 10.5 · 7.5 · 6.4
// (replaces LAB-2686's six Mac looks; a stored old name maps to the nearest new one.)

enum Look: String, CaseIterable, Identifiable {
    case ink, night, paper
    var id: String { rawValue }
    static let storageKey = "look"

    /// The stored choice; the Mac-look names saved by 0.4.1–0.4.2 map to the nearest new look.
    init(stored: String?) {
        switch stored {
        case "night", "midnight", "lavenderDusk": self = .night
        case "paper", "peachPaper": self = .paper
        default: self = .ink
        }
    }

    static var current: Look { Look(stored: UserDefaults.standard.string(forKey: storageKey)) }

    var title: String {
        switch self {
        case .ink: return "Ink"
        case .night: return "Night"
        case .paper: return "Paper"
        }
    }

    var blurb: String {
        switch self {
        case .ink: return "Crisp light, dark terminal"
        case .night: return "True black, easy at night"
        case .paper: return "Warm light, dark terminal"
        }
    }

    private struct Palette {
        let window, surface, border, text, text2, text3, accent, accentInk, chip, alert, termBG, termFG: UInt32
    }

    private var p: Palette {
        switch self {
        case .ink:
            return Palette(window: 0xE4E8EF, surface: 0xFFFFFF, border: 0xC3C9D4, text: 0x0A0C10, text2: 0x363D4B,
                           text3: 0x4F5767, accent: 0x0A55C8, accentInk: 0xFFFFFF, chip: 0xD3D9E3, alert: 0xB3121B,
                           termBG: 0x0E1014, termFG: 0xF4F5F7)
        case .night:
            return Palette(window: 0x000000, surface: 0x17191E, border: 0x343842, text: 0xFFFFFF, text2: 0xD0D4DB,
                           text3: 0xA9B0BC, accent: 0x5AAEFF, accentInk: 0x000000, chip: 0x2B2F37, alert: 0xFF6B6B,
                           termBG: 0x000000, termFG: 0xEDEFF2)
        case .paper:
            return Palette(window: 0xE8DFCF, surface: 0xFFFDF8, border: 0xCDBFA6, text: 0x1B1712, text2: 0x463D31,
                           text3: 0x5C5244, accent: 0xA33E0C, accentInk: 0xFFFFFF, chip: 0xDBCFB9, alert: 0xB3121B,
                           termBG: 0x1D1A16, termFG: 0xF3EEE6)
        }
    }

    var isDark: Bool { self == .night }
    var terminalIsDark: Bool { true }
    var scheme: ColorScheme { isDark ? .dark : .light }

    /// The page behind the list.
    var window: Color { Color(hex6: p.window) }
    /// A row.
    var surface: Color { Color(hex6: p.surface) }
    /// A row's outline and separators.
    var border: Color { Color(hex6: p.border) }
    var text: Color { Color(hex6: p.text) }
    /// Captions and section headers.
    var text2: Color { Color(hex6: p.text2) }
    /// Seat · folder meta line.
    var text3: Color { Color(hex6: p.text3) }
    var accent: Color { Color(hex6: p.accent) }
    /// Text on an accent fill (the selected filter chip).
    var accentInk: Color { Color(hex6: p.accentInk) }
    /// An unselected filter chip.
    var chip: Color { Color(hex6: p.chip) }
    /// "Needs you" captions.
    var alert: Color { Color(hex6: p.alert) }
    var terminalBackground: UIColor { UIColor(hex6: p.termBG) }
    var terminalForeground: UIColor { UIColor(hex6: p.termFG) }
    var terminalBG: Color { Color(uiColor: terminalBackground) }
    var terminalFG: Color { Color(uiColor: terminalForeground) }
}

extension UIColor {
    convenience init(hex6: UInt32) {
        self.init(red: CGFloat((hex6 >> 16) & 0xFF) / 255, green: CGFloat((hex6 >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex6 & 0xFF) / 255, alpha: 1)
    }
}

extension Color {
    init(hex6: UInt32) { self.init(uiColor: UIColor(hex6: hex6)) }
}

/// Settings › Look: three cards, each a miniature of the list in that look (page, a row, its text, a chip).
struct LookPicker: View {
    @AppStorage(Look.storageKey) private var look: String = Look.ink.rawValue

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Look.allCases) { l in
                let selected = Look(stored: look) == l
                Button { look = l.rawValue } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        VStack(alignment: .leading, spacing: 5) {
                            Capsule().fill(l.accent).frame(width: 30, height: 9)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Session").font(.system(size: 11, weight: .semibold)).foregroundStyle(l.text)
                                Text("Needs you").font(.system(size: 9)).foregroundStyle(l.alert)
                                Text("Claude1 · app").font(.system(size: 8, design: .monospaced)).foregroundStyle(l.text3)
                            }
                            .padding(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(l.surface, in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(l.border))
                            RoundedRectangle(cornerRadius: 4).fill(l.terminalBG).frame(height: 14)
                                .overlay(alignment: .leading) {
                                    Text("❯ _").font(.system(size: 8, design: .monospaced)).foregroundStyle(l.terminalFG).padding(.leading, 4)
                                }
                        }
                        .padding(8)
                        .background(l.window, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10)
                            .stroke(selected ? Color.accentColor : Color.secondary.opacity(0.35), lineWidth: selected ? 2.5 : 1))
                        Text(l.title).font(.caption.weight(.semibold)).foregroundStyle(.primary)
                        Text(l.blurb).font(.caption2).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .accessibilityLabel(l.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
    }
}
