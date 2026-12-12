import SwiftUI
import OneRoofCore

// LAB-3121 · Shared zoom controls and container for every chart/canvas surface in One Roof.
// Brings the Designer's − / % / + / Fit / 100% buttons, ⌘-scroll around pointer, pinch and pan to all surfaces.

/// Any canvas or chart model that exposes standard zoom actions.
public protocol CanvasZoomable: AnyObject {
    var zoom: Double { get }
    func zoomIn()
    func zoomOut()
    func fit()
    func actualSize()
}

extension WorkbenchModel: CanvasZoomable {}

/// Live registry of active zoom controls and button frames for self-test gesture journeys (LAB-3121).
@MainActor
public final class ChartZoomRegistry {
    public static let shared = ChartZoomRegistry()
    private var percents: [String: Int] = [:]
    private final class WeakView { weak var view: NSView?; init(_ v: NSView) { self.view = v } }
    private var buttons: [String: WeakView] = [:]

    public func record(id: String, percent: Int) {
        percents[id] = percent
    }

    public func percent(for id: String) -> Int? {
        percents[id]
    }

    public func registerButton(key: String, view: NSView) {
        buttons[key] = WeakView(view)
    }

    public func buttonView(for key: String) -> NSView? {
        guard let v = buttons[key]?.view, v.window != nil, !v.isHiddenOrHasHiddenAncestor else { return nil }
        return v
    }
}

/// Non-hit-testing NSView anchor so self-test journeys can click the real SwiftUI button pixels via AppKit events.
private struct ZoomButtonAnchor: NSViewRepresentable {
    let key: String
    func makeNSView(context: Context) -> AnchorView {
        let v = AnchorView()
        ChartZoomRegistry.shared.registerButton(key: key, view: v)
        return v
    }
    func updateNSView(_ v: AnchorView, context: Context) {
        ChartZoomRegistry.shared.registerButton(key: key, view: v)
    }
    final class AnchorView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// Reusable observable zoom + pan state for fixed or flexible SwiftUI charts and boards.
@Observable
public final class ChartZoomState: CanvasZoomable {
    public var zoom: Double
    public var pan: CGSize = .zero
    public var contentSize: CGSize = .zero
    public var viewportSize: CGSize = .zero
    public var minZoom: Double
    public var maxZoom: Double
    public var fitMaxZoom: Double

    public static let steps: [Double] = [0.25, 0.33, 0.5, 0.67, 0.8, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0]

    public init(zoom: Double = 1.0, minZoom: Double = 0.25, maxZoom: Double = 3.0, fitMaxZoom: Double = 1.0) {
        self.zoom = zoom
        self.minZoom = minZoom
        self.maxZoom = maxZoom
        self.fitMaxZoom = fitMaxZoom
    }

    public var isTransformed: Bool {
        abs(zoom - 1.0) > 0.001 || abs(pan.width) > 0.5 || abs(pan.height) > 0.5
    }

    /// Zoom by `factor`, keeping the visual point under `anchor` (in viewport coordinates) stationary.
    public func zoom(by factor: Double, around anchor: CGPoint) {
        let old = zoom
        let next = min(maxZoom, max(minZoom, old * factor))
        guard abs(next - old) > 0.0001 else { return }
        let ratio = next / old
        pan = CGSize(
            width: anchor.x - (anchor.x - pan.width) * ratio,
            height: anchor.y - (anchor.y - pan.height) * ratio
        )
        zoom = next
    }

    public func pan(by delta: CGSize) {
        pan.width += delta.width
        pan.height += delta.height
    }

    public func zoomIn() {
        let target = Self.steps.first { $0 > zoom + 0.001 } ?? maxZoom
        step(to: target)
    }

    public func zoomOut() {
        let target = Self.steps.last { $0 < zoom - 0.001 } ?? minZoom
        step(to: target)
    }

    private func step(to target: Double) {
        let anchor = viewportSize.width > 0 && viewportSize.height > 0
            ? CGPoint(x: viewportSize.width / 2, y: viewportSize.height / 2)
            : .zero
        zoom(by: target / zoom, around: anchor)
    }

    /// Compute the scale that fits `contentSize` inside `viewportSize`, capped at `fitMaxZoom`.
    public var fitZoom: Double {
        guard contentSize.width > 1, contentSize.height > 1,
              viewportSize.width > 1, viewportSize.height > 1 else { return 1.0 }
        let sx = Double(viewportSize.width / contentSize.width)
        let sy = Double(viewportSize.height / contentSize.height)
        return min(fitMaxZoom, max(minZoom, min(sx, sy)))
    }

    public func fit() {
        zoom = fitZoom
        pan = .zero
    }

    public func actualSize() {
        zoom = 1.0
        pan = .zero
    }
}

/// Shared − / % / + / Fit / 100% control strip, used inline in toolbars or as a floating overlay on charts.
public struct ZoomControls: View {
    public enum Style { case toolbar, overlay }

    let zoomPercent: Int
    let id: String
    let style: Style
    let interactive: Bool
    let showPercent: Bool
    let showActualSize: Bool
    let keyboardShortcuts: Bool
    let tokensOverride: ThemeTokens?
    let onZoomOut: () -> Void
    let onZoomIn: () -> Void
    let onFit: () -> Void
    let onActualSize: () -> Void
    @Environment(\.wbTheme) private var envTokens

    private var t: ThemeTokens { tokensOverride ?? envTokens }

    public init(
        zoomPercent: Int,
        id: String,
        style: Style = .overlay,
        interactive: Bool = true,
        showPercent: Bool = true,
        showActualSize: Bool = true,
        keyboardShortcuts: Bool = false,
        tokens: ThemeTokens? = nil,
        onZoomOut: @escaping () -> Void,
        onZoomIn: @escaping () -> Void,
        onFit: @escaping () -> Void,
        onActualSize: @escaping () -> Void
    ) {
        self.zoomPercent = zoomPercent
        self.id = id
        self.style = style
        self.interactive = interactive
        self.showPercent = showPercent
        self.showActualSize = showActualSize
        self.keyboardShortcuts = keyboardShortcuts
        self.tokensOverride = tokens
        self.onZoomOut = onZoomOut
        self.onZoomIn = onZoomIn
        self.onFit = onFit
        self.onActualSize = onActualSize
    }

    public init(
        model: CanvasZoomable,
        id: String,
        style: Style = .overlay,
        interactive: Bool = true,
        showPercent: Bool = true,
        showActualSize: Bool = true,
        keyboardShortcuts: Bool = false,
        tokens: ThemeTokens? = nil
    ) {
        self.init(
            zoomPercent: Int((model.zoom * 100).rounded()),
            id: id,
            style: style,
            interactive: interactive,
            showPercent: showPercent,
            showActualSize: showActualSize,
            keyboardShortcuts: keyboardShortcuts,
            tokens: tokens,
            onZoomOut: { withAnimation(WBMotion.snappy) { model.zoomOut() } },
            onZoomIn: { withAnimation(WBMotion.snappy) { model.zoomIn() } },
            onFit: { withAnimation(WBMotion.snappy) { model.fit() } },
            onActualSize: { withAnimation(WBMotion.snappy) { model.actualSize() } }
        )
    }

    public var body: some View {
        let _ = { if interactive { Task { @MainActor in ChartZoomRegistry.shared.record(id: id, percent: zoomPercent) } } }()
        Group {
            switch style {
            case .toolbar:
                HStack(spacing: 8) {
                    toolbarButton("−", label: "Zoom out", help: "Zoom out (⌘−)", axId: "zoom.\(id).out", shortcut: keyboardShortcuts ? "-" : nil, action: onZoomOut)
                    if showPercent {
                        Text("\(zoomPercent) %")
                            .wbFont(11, mono: true)
                            .foregroundStyle(t.text3.color)
                            .fixedSize()
                            .accessibilityLabel("Zoom \(zoomPercent) percent")
                            .accessibilityValue("\(zoomPercent) %")
                            .accessibilityIdentifier("zoom.\(id).pct")
                    }
                    toolbarButton("+", label: "Zoom in", help: "Zoom in (⌘=)", axId: "zoom.\(id).in", shortcut: keyboardShortcuts ? "=" : nil, action: onZoomIn)
                    toolbarButton("Fit", label: "Fit", help: "Fit chart in view", axId: "zoom.\(id).fit", shortcut: nil, action: onFit)
                    if showActualSize {
                        toolbarButton("100%", label: "100%", help: "Actual size (100%)", axId: "zoom.\(id).actual", shortcut: nil, action: onActualSize)
                    }
                }
            case .overlay:
                HStack(spacing: 2) {
                    overlayButton("−", label: "Zoom out", help: "Zoom out (⌘-scroll or pinch)", axId: "zoom.\(id).out", width: 22, action: onZoomOut)
                    if showPercent {
                        Text("\(zoomPercent)%")
                            .wbFont(10.5, .medium, mono: true)
                            .foregroundStyle(t.text2.color)
                            .padding(.horizontal, 4)
                            .fixedSize()
                            .accessibilityLabel("Zoom \(zoomPercent) percent")
                            .accessibilityValue("\(zoomPercent) %")
                            .accessibilityIdentifier("zoom.\(id).pct")
                    }
                    overlayButton("+", label: "Zoom in", help: "Zoom in (⌘-scroll or pinch)", axId: "zoom.\(id).in", width: 22, action: onZoomIn)
                    Rectangle().fill(t.separator.color).frame(width: 1, height: 14).padding(.horizontal, 2)
                    overlayButton("Fit", label: "Fit", help: "Fit in view", axId: "zoom.\(id).fit", width: nil, action: onFit)
                    if showActualSize {
                        overlayButton("100%", label: "100%", help: "Actual size (100%)", axId: "zoom.\(id).actual", width: nil, action: onActualSize)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
                .background(t.window.color.opacity(0.92), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(t.separator.color, lineWidth: 1))
                .padding(8)
            }
        }
        .onAppear { if interactive { ChartZoomRegistry.shared.record(id: id, percent: zoomPercent) } }
        .onChange(of: zoomPercent) { _, v in if interactive { ChartZoomRegistry.shared.record(id: id, percent: v) } }
    }

    @ViewBuilder
    private func toolbarButton(_ title: String, label: String, help: String, axId: String, shortcut: KeyEquivalent?, action: @escaping () -> Void) -> some View {
        let chip = Text(title).wbFont(12.5, .medium).foregroundStyle(t.text.color)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separatorStrong.color.opacity(0.6), lineWidth: 1))
            .fixedSize()
            .contentShape(Rectangle())
        if interactive {
            if let shortcut {
                Button(action: action) { chip }
                    .buttonStyle(.plain)
                    .background(ZoomButtonAnchor(key: axId))
                    .keyboardShortcut(shortcut, modifiers: .command)
                    .accessibilityLabel(label)
                    .accessibilityIdentifier(axId)
                    .help(help)
            } else {
                Button(action: action) { chip }
                    .buttonStyle(.plain)
                    .background(ZoomButtonAnchor(key: axId))
                    .accessibilityLabel(label)
                    .accessibilityIdentifier(axId)
                    .help(help)
            }
        } else {
            chip
        }
    }

    @ViewBuilder
    private func overlayButton(_ title: String, label: String, help: String, axId: String, width: CGFloat?, action: @escaping () -> Void) -> some View {
        let chip = Text(title)
            .wbFont(width != nil ? 13 : 10.5, .semibold, mono: title == "100%")
            .foregroundStyle(t.text.color)
            .frame(minWidth: width ?? 0, minHeight: 20)
            .padding(.horizontal, width != nil ? 0 : 5)
            .contentShape(Rectangle())
        if interactive {
            Button(action: action) { chip }
                .buttonStyle(.plain)
                .background(ZoomButtonAnchor(key: axId))
                .accessibilityLabel(label)
                .accessibilityIdentifier(axId)
                .help(help)
        } else {
            chip
        }
    }
}

/// Wraps any fixed or flexible chart view with ⌘-scroll zoom, pinch zoom, pan (when zoomed), and overlay ZoomControls.
/// At 100% / unpanned, plain two-finger scroll passes through so enclosing ScrollViews continue to scroll normally.
public struct ZoomableContainer<Content: View>: View {
    let id: String
    let externalState: ChartZoomState?
    let fixedContentSize: CGSize?
    let interactive: Bool
    let showControls: Bool
    let controlsAlignment: Alignment
    let tokens: ThemeTokens?
    let content: () -> Content

    @State private var ownedState = ChartZoomState()

    public init(
        id: String,
        state: ChartZoomState? = nil,
        contentSize: CGSize? = nil,
        interactive: Bool = true,
        showControls: Bool = true,
        controlsAlignment: Alignment = .topTrailing,
        tokens: ThemeTokens? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.id = id
        self.externalState = state
        self.fixedContentSize = contentSize
        self.interactive = interactive
        self.showControls = showControls
        self.controlsAlignment = controlsAlignment
        self.tokens = tokens
        self.content = content
    }

    private var model: ChartZoomState { externalState ?? ownedState }

    public var body: some View {
        let s = model
        Group {
            if let fixed = fixedContentSize, interactive {
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: fixed.height)
                    .overlay(alignment: .topLeading) {
                        content()
                            .scaleEffect(s.zoom, anchor: .topLeading)
                            .offset(s.pan)
                    }
                    .clipped()
            } else {
                content()
                    .scaleEffect(s.zoom, anchor: .topLeading)
                    .offset(s.pan)
                    .clipped()
            }
        }
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        s.viewportSize = geo.size
                        s.contentSize = fixedContentSize ?? geo.size
                    }
                    .onChange(of: geo.size) { _, newSize in
                        s.viewportSize = newSize
                        if fixedContentSize == nil { s.contentSize = newSize }
                    }
            }
        }
        .background {
            if interactive {
                ScrollZoomCatcher(
                    id: id,
                    shouldConsumeScroll: { _, zoomKey in
                        zoomKey || s.isTransformed
                    },
                    onScroll: { delta, at, zoomKey in
                        if zoomKey {
                            s.zoom(by: Foundation.exp(Double(delta.height) * 0.01), around: at)
                        } else if s.isTransformed {
                            s.pan(by: delta)
                        }
                    },
                    onMagnify: { m, at in
                        s.zoom(by: 1 + m, around: at)
                    }
                )
            }
        }
        .overlay(alignment: controlsAlignment) {
            if showControls {
                ZoomControls(model: s, id: id, style: .overlay, interactive: interactive, tokens: tokens)
            }
        }
    }
}
