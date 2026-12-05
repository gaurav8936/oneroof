import SwiftUI
import UIKit

// LAB-2686 · The Mac's six looks on the phone (owner, 4 Dec): one choice sets the list, its rows, the accent and the
// live terminal. Colours are the Mac's own (app/Sources/OneRoofCore/Theme.swift: pastel window/sidebar/surface;
// Graphite, Midnight and Daylight terminals).

enum Look: String, CaseIterable, Identifiable {
    case skyStudio, mintGarden, lavenderDusk, peachPaper, daylight, midnight
    var id: String { rawValue }
    static let storageKey = "look"

    static var current: Look { Look(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .skyStudio }

    var title: String {
        switch self {
        case .skyStudio: return "Sky Studio"
        case .mintGarden: return "Mint Garden"
        case .lavenderDusk: return "Lavender Dusk"
        case .peachPaper: return "Peach Paper"
        case .daylight: return "Daylight"
        case .midnight: return "Midnight"
        }
    }

    var blurb: String {
        switch self {
        case .skyStudio: return "Sky · Graphite terminal"
        case .mintGarden: return "Mint · Midnight terminal"
        case .lavenderDusk: return "Lavender · Midnight terminal"
        case .peachPaper: return "Warm paper · Graphite terminal"
        case .daylight: return "All light"
        case .midnight: return "All dark"
        }
    }

    /// Window (list background), sidebar (the swatch's side), surface (rows).
    private var chrome: (window: UInt32, sidebar: UInt32, surface: UInt32) {
        switch self {
        case .skyStudio: return (0xF3F7FE, 0xEBF1FC, 0xFBFCFF)
        case .mintGarden: return (0xF3FAF6, 0xEBF6F0, 0xFBFEFC)
        case .lavenderDusk: return (0xF8F5FE, 0xF4F0FC, 0xFDFCFF)
        case .peachPaper: return (0xFFF8F1, 0xFCF1E6, 0xFFFDFA)
        case .daylight: return (0xF0F1F6, 0xF0F1F6, 0xFFFFFF)
        case .midnight: return (0x161618, 0x121214, 0x1C1C1E)
        }
    }

    /// Terminal background and text: Graphite, Midnight or Daylight, as on the Mac.
    private var term: (bg: UInt32, fg: UInt32) {
        switch self {
        case .skyStudio, .peachPaper: return (0x232325, 0xF2F2F7)   // Graphite
        case .mintGarden, .lavenderDusk, .midnight: return (0x0B0B0D, 0xE5E5EA)   // Midnight
        case .daylight: return (0xFFFFFF, 0x1C1C1E)
        }
    }

    var isDark: Bool { self == .midnight }
    var terminalIsDark: Bool { self != .daylight }
    var scheme: ColorScheme { isDark ? .dark : .light }

    var window: Color { Color(hex6: chrome.window) }
    var sidebar: Color { Color(hex6: chrome.sidebar) }
    var surface: Color { Color(hex6: chrome.surface) }
    var accent: Color { Color(hex6: 0x0A84FF) }
    var terminalBackground: UIColor { UIColor(hex6: term.bg) }
    var terminalForeground: UIColor { UIColor(hex6: term.fg) }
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

/// Settings › Look: the Mac's cards: a swatch (sidebar + terminal), the name and one line.
struct LookPicker: View {
    @AppStorage(Look.storageKey) private var look: String = Look.skyStudio.rawValue

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 12) {
            ForEach(Look.allCases) { l in
                Button { look = l.rawValue } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 0) {
                            l.sidebar.frame(width: 18)
                            ZStack {
                                l.window
                                RoundedRectangle(cornerRadius: 4).fill(l.terminalBG).padding(6)
                                    .overlay(alignment: .topLeading) {
                                        Text("❯ _").font(.system(size: 9, design: .monospaced)).foregroundStyle(l.terminalFG)
                                            .padding(10)
                                    }
                            }
                        }
                        .frame(height: 58)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8)
                            .stroke(look == l.rawValue ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: look == l.rawValue ? 2.5 : 1))
                        Text(l.title).font(.caption.weight(.semibold)).foregroundStyle(.primary)
                        Text(l.blurb).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(l.title)
                .accessibilityAddTraits(look == l.rawValue ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
    }
}
