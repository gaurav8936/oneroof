import SwiftUI
import UniformTypeIdentifiers
import OneRoofCore

// LAB-2592 · V2 F1 · The workbench module's small helpers. The app's own helpers (`RGB.color`, `.ui(size)`) live in
// the app target, which this library cannot import, so the two it needs are repeated here, internal to the module
// (the app never sees them, so nothing clashes).

extension RGB {
    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: alpha) }
}

extension View {
    /// SF Pro, or SF Mono for ids and code (app rule § 4).
    func wbFont(_ size: CGFloat, _ weight: Font.Weight = .regular, mono: Bool = false) -> some View {
        font(.system(size: size, weight: weight, design: mono ? .monospaced : .default))
    }

    /// LAB-3086 · after a `scaleEffect` zoom, draw the view as vectors at its final size. A plain `scaleEffect` scales
    /// the 1× drawing, so canvas text and outlines went soft at any zoom but 100 % (worst on a 1× display).
    /// Always on (not only off 100 %), so a block keeps its identity as the zoom passes 100 %.
    /// LAB-3102 · the offscreen drawing is the size of the view's frame, and `scaleEffect` does not change the frame: at
    /// 2.2.2 every block past 100 % was cut to its 100 % box (half a block at 200 %). The frame is the zoomed size
    /// (`size` × zoom) here, with a margin for the badges and pills that sit over a block's edges.
    func crispZoom(_ zoom: Double, size: CGSize) -> some View {
        let m = 24 * max(1, zoom)
        return frame(width: size.width * zoom, height: size.height * zoom, alignment: .topLeading)
            .padding(m).drawingGroup().padding(-m)
    }
}

private struct WorkbenchThemeKey: EnvironmentKey { static let defaultValue = ThemeName.daylight.tokens }
extension EnvironmentValues {
    var wbTheme: ThemeTokens {
        get { self[WorkbenchThemeKey.self] }
        set { self[WorkbenchThemeKey.self] = newValue }
    }
}

extension CanvasPoint {
    var cg: CGPoint { CGPoint(x: x, y: y) }
}

extension UTType {
    /// A palette block being dragged (declared as exported in the app's Info.plist).
    static let oneRoofBlockTemplate = UTType(exportedAs: "io.github.gaurav8936.oneroof.block-template")
}

/// What the palette drags (research § 3.4: `CodableRepresentation`, not `FileRepresentation`, on macOS 14).
public struct BlockTemplateDrag: Codable, Transferable, Equatable {
    public var template: BlockTemplate
    public init(_ t: BlockTemplate) { template = t }
    public static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .oneRoofBlockTemplate)
    }
}

/// Reduce Motion (app rule § 4; § 14: no animation).
enum WBMotion {
    static var reduce: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var snappy: Animation? { reduce ? nil : .snappy(duration: 0.22) }
}

public extension View {
    /// V2 F3: the app hands its theme to the workbench's own views (header, Library, gallery).
    func workbenchTheme(_ t: ThemeTokens) -> some View { environment(\.wbTheme, t) }
}
