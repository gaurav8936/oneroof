import Foundation

/// LAB-3097 · a side column a person can resize by dragging its edge (palettes, inspectors, list columns). Pure rules,
/// so they are unit-tested; the SwiftUI handle is `ResizableColumn` (OneRoofWorkbench).
public struct PaneWidth: Equatable, Sendable {
    public let key: String
    public let preferred: Double
    public let min: Double
    public let max: Double

    public init(_ key: String, preferred: Double, min: Double, max: Double) {
        self.key = key; self.preferred = preferred; self.min = min; self.max = max
    }

    /// The defaults key the width is kept under.
    public var storeKey: String { "pane.width." + key }

    /// The width to draw: the saved width (else the preferred one) inside min…max.
    public func width(saved: Double?) -> Double {
        guard let s = saved, s.isFinite else { return preferred }
        return Swift.min(max, Swift.max(min, s))   // a drag past the edge (even below zero) stops at the limit
    }

    /// A drag of `delta` points on the edge from a column `from` wide. `trailing`: the edge is the column's right side
    /// (dragging right widens it); else its left side (dragging left widens it).
    public func dragged(from: Double, delta: Double, trailing: Bool) -> Double {
        width(saved: from + (trailing ? delta : -delta))
    }

    /// The keyboard / VoiceOver step.
    public func stepped(from: Double, up: Bool) -> Double { width(saved: from + (up ? 20 : -20)) }

    // The columns that resize (one place each; the keys never change, a saved width survives a release).
    public static let buildPalette = PaneWidth("build.palette", preferred: 232, min: 180, max: 460)
    public static let buildInspector = PaneWidth("build.inspector", preferred: 300, min: 240, max: 560)
    public static let designerPalette = PaneWidth("designer.palette", preferred: 232, min: 180, max: 460)
    public static let designerInspector = PaneWidth("designer.inspector", preferred: 300, min: 240, max: 560)
    public static let toolsList = PaneWidth("tools.list", preferred: 340, min: 240, max: 620)
    public static let experimentsList = PaneWidth("experiments.list", preferred: 280, min: 200, max: 520)
    public static let inboxList = PaneWidth("inbox.list", preferred: 440, min: 300, max: 720)
    public static let loopsPanel = PaneWidth("loops.panel", preferred: 340, min: 260, max: 640)
    public static let all: [PaneWidth] = [buildPalette, buildInspector, designerPalette, designerInspector, toolsList,
                                          experimentsList, inboxList, loopsPanel]
}
