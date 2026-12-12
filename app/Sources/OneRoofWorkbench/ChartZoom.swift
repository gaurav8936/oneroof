import SwiftUI
import AppKit
import OneRoofCore

// LAB-3121 / LAB-3129 · Shared zoom controls and container for every chart/canvas surface in One Roof.
// Brings − / editable % / + / Fit / 100% buttons, mouse-wheel + ⌘-scroll + pinch zoom, centered Fit/100% and pan
// consistently to every chart and Build canvas.

/// Any canvas or chart model that exposes standard zoom actions.
public protocol CanvasZoomable: AnyObject {
    var zoom: Double { get }
    func zoomIn()
    func zoomOut()
    func fit()
    func actualSize()
    func setZoom(_ value: Double)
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
        if percents[id] != percent {
            percents[id] = percent
        }
    }

    public func percent(for id: String) -> Int? {
        percents[id]
    }

    public func registerButton(key: String, view: NSView) {
        buttons[key] = WeakView(view)
    }

    public func unregisterButton(key: String, view: NSView) {
        if buttons[key]?.view === view {
            buttons.removeValue(forKey: key)
        }
    }

    public func buttonView(for key: String) -> NSView? {
        guard let v = buttons[key]?.view, v.window != nil, !v.isHiddenOrHasHiddenAncestor else { return nil }
        return v
    }
}

/// Non-hit-testing NSView anchor so self-test journeys can click the real SwiftUI button pixels via AppKit events.
struct ZoomButtonAnchor: NSViewRepresentable {
    let key: String
    func makeNSView(context: Context) -> AnchorView {
        let v = AnchorView()
        v.anchorKey = key
        ChartZoomRegistry.shared.registerButton(key: key, view: v)
        return v
    }
    func updateNSView(_ v: AnchorView, context: Context) {
        v.anchorKey = key
        ChartZoomRegistry.shared.registerButton(key: key, view: v)
    }
    static func dismantleNSView(_ v: AnchorView, coordinator: ()) {
        let k = v.anchorKey
        ChartZoomRegistry.shared.unregisterButton(key: k, view: v)
    }
    final class AnchorView: NSView {
        var anchorKey: String = ""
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
    /// Set once the user manually zooms or pans so initial auto-centering never overrides user position.
    public var userInteracted = false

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
        userInteracted = true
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
        userInteracted = true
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

    public func setZoom(_ value: Double) {
        let target = min(maxZoom, max(minZoom, value))
        step(to: target)
    }

    private func step(to target: Double) {
        let anchor = viewportSize.width > 0 && viewportSize.height > 0
            ? CGPoint(x: viewportSize.width / 2, y: viewportSize.height / 2)
            : .zero
        zoom(by: target / max(0.01, zoom), around: anchor)
    }

    /// Compute the scale that fits `contentSize` inside `viewportSize`, capped at `fitMaxZoom`.
    public var fitZoom: Double {
        guard contentSize.width > 1, contentSize.height > 1,
              viewportSize.width > 1, viewportSize.height > 1 else { return 1.0 }
        let pad: CGFloat = 24
        let availW = max(1, viewportSize.width - pad)
        let availH = max(1, viewportSize.height - pad)
        let sx = Double(availW / contentSize.width)
        let sy = Double(availH / contentSize.height)
        return min(fitMaxZoom, max(minZoom, min(sx, sy)))
    }

    /// Pan offset that centers `contentSize * scale` inside `viewportSize` (never pinned top-left when smaller).
    public func centeredPan(for scale: Double) -> CGSize {
        guard contentSize.width > 1, contentSize.height > 1,
              viewportSize.width > 1, viewportSize.height > 1 else { return .zero }
        let sw = contentSize.width * scale
        let sh = contentSize.height * scale
        let dx = sw < viewportSize.width ? (viewportSize.width - sw) / 2 : 0
        let dy = sh < viewportSize.height ? (viewportSize.height - sh) / 2 : 0
        return CGSize(width: dx, height: dy)
    }

    public func fit() {
        userInteracted = true
        let z = fitZoom
        zoom = z
        pan = centeredPan(for: z)
    }

    public func actualSize() {
        userInteracted = true
        zoom = 1.0
        pan = centeredPan(for: 1.0)
    }
}

/// Shared − / editable % / + / Fit / 100% control strip, used inline in toolbars or as a floating overlay on charts.
public struct ZoomControls: View {
    public enum Style { case toolbar, overlay }

    let staticZoomPercent: Int
    let zoomModel: (any CanvasZoomable)?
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
    let onSetZoom: ((Double) -> Void)?
    @Environment(\.wbTheme) private var envTokens

    @State private var editingPercent = false
    @State private var percentDraft = ""
    @FocusState private var percentFocused: Bool

    private var t: ThemeTokens { tokensOverride ?? envTokens }
    /// Read `model.zoom` inside `ZoomControls.body` (not in `init`) so zooming never invalidates the parent view's body.
    private var zoomPercent: Int {
        zoomModel.map { Int(($0.zoom * 100).rounded()) } ?? staticZoomPercent
    }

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
        onActualSize: @escaping () -> Void,
        onSetZoom: ((Double) -> Void)? = nil
    ) {
        self.staticZoomPercent = zoomPercent
        self.zoomModel = nil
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
        self.onSetZoom = onSetZoom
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
        self.staticZoomPercent = 100
        self.zoomModel = model
        self.id = id
        self.style = style
        self.interactive = interactive
        self.showPercent = showPercent
        self.showActualSize = showActualSize
        self.keyboardShortcuts = keyboardShortcuts
        self.tokensOverride = tokens
        self.onZoomOut = { withAnimation(WBMotion.snappy) { model.zoomOut() } }
        self.onZoomIn = { withAnimation(WBMotion.snappy) { model.zoomIn() } }
        self.onFit = { withAnimation(WBMotion.snappy) { model.fit() } }
        self.onActualSize = { withAnimation(WBMotion.snappy) { model.actualSize() } }
        self.onSetZoom = { v in withAnimation(WBMotion.snappy) { model.setZoom(v) } }
    }

    public var body: some View {
        let pct = zoomPercent
        let _ = { if interactive { ChartZoomRegistry.shared.record(id: id, percent: pct) } }()
        Group {
            switch style {
            case .toolbar:
                HStack(spacing: 8) {
                    toolbarButton("−", label: "Zoom out", help: "Zoom out (⌘− or scroll wheel)", axId: "zoom.\(id).out", shortcut: keyboardShortcuts ? "-" : nil, action: onZoomOut)
                    if showPercent {
                        percentControl(compact: false)
                    }
                    toolbarButton("+", label: "Zoom in", help: "Zoom in (⌘= or scroll wheel)", axId: "zoom.\(id).in", shortcut: keyboardShortcuts ? "=" : nil, action: onZoomIn)
                    toolbarButton("Fit", label: "Fit", help: "Fit chart centered in view", axId: "zoom.\(id).fit", shortcut: nil, action: onFit)
                    if showActualSize {
                        toolbarButton("100%", label: "100%", help: "Actual size (100%, centered)", axId: "zoom.\(id).actual", shortcut: nil, action: onActualSize)
                    }
                }
            case .overlay:
                HStack(spacing: 2) {
                    overlayButton("−", label: "Zoom out", help: "Zoom out (scroll wheel, ⌘-scroll, or pinch)", axId: "zoom.\(id).out", width: 22, action: onZoomOut)
                    if showPercent {
                        percentControl(compact: true)
                    }
                    overlayButton("+", label: "Zoom in", help: "Zoom in (scroll wheel, ⌘-scroll, or pinch)", axId: "zoom.\(id).in", width: 22, action: onZoomIn)
                    Rectangle().fill(t.separator.color).frame(width: 1, height: 14).padding(.horizontal, 2)
                    overlayButton("Fit", label: "Fit", help: "Fit centered in view", axId: "zoom.\(id).fit", width: nil, action: onFit)
                    if showActualSize {
                        overlayButton("100%", label: "100%", help: "Actual size (100%, centered)", axId: "zoom.\(id).actual", width: nil, action: onActualSize)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
                .background(t.window.color.opacity(0.94), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(t.separator.color, lineWidth: 1))
                .padding(8)
            }
        }
        .onAppear { if interactive { ChartZoomRegistry.shared.record(id: id, percent: zoomPercent) } }
        .onChange(of: zoomPercent) { _, v in if interactive { ChartZoomRegistry.shared.record(id: id, percent: v) } }
    }

    @ViewBuilder
    private func percentControl(compact: Bool) -> some View {
        if interactive && editingPercent && onSetZoom != nil {
            HStack(spacing: 2) {
                TextField("", text: $percentDraft)
                    .textFieldStyle(.plain)
                    .wbFont(compact ? 10.5 : 11.5, .medium, mono: true)
                    .foregroundStyle(t.text.color)
                    .multilineTextAlignment(.trailing)
                    .frame(width: compact ? 34 : 38)
                    .focused($percentFocused)
                    .onSubmit { commitPercent() }
                    .onExitCommand { editingPercent = false }
                    .onChange(of: percentFocused) { _, focused in
                        if !focused && editingPercent { commitPercent() }
                    }
                Text("%").wbFont(compact ? 10 : 11, mono: true).foregroundStyle(t.text3.color)
            }
            .padding(.horizontal, compact ? 4 : 6)
            .padding(.vertical, compact ? 2 : 4)
            .background(t.surface.color, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(t.accent.color, lineWidth: 1.2))
            .accessibilityIdentifier("zoom.\(id).input")
        } else {
            let label = Text(compact ? "\(zoomPercent)%" : "\(zoomPercent) %")
                .wbFont(compact ? 10.5 : 11.5, .medium, mono: true)
                .foregroundStyle((compact ? t.text2 : t.text3).color)
                .padding(.horizontal, compact ? 4 : 6)
                .padding(.vertical, compact ? 2 : 4)
                .fixedSize()
                .contentShape(Rectangle())
            if interactive && onSetZoom != nil {
                Button {
                    percentDraft = "\(zoomPercent)"
                    editingPercent = true
                    DispatchQueue.main.async { percentFocused = true }
                } label: {
                    label
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(t.separator.color.opacity(0.45), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .background(ZoomButtonAnchor(key: "zoom.\(id).pct"))
                .accessibilityLabel("Zoom \(zoomPercent) percent. Click to type a custom magnification")
                .accessibilityValue("\(zoomPercent) %")
                .accessibilityIdentifier("zoom.\(id).pct")
                .help("Click to type a custom zoom % (e.g. 125) and press Enter")
            } else {
                label
                    .accessibilityLabel("Zoom \(zoomPercent) percent")
                    .accessibilityValue("\(zoomPercent) %")
                    .accessibilityIdentifier("zoom.\(id).pct")
            }
        }
    }

    private func commitPercent() {
        let cleaned = percentDraft.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "%", with: "")
        if let val = Double(cleaned), val > 0 {
            let clamped = min(300, max(25, val))
            onSetZoom?(clamped / 100.0)
        }
        editingPercent = false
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

/// Wraps any fixed or flexible chart view with mouse-wheel/⌘-scroll zoom, pinch zoom, pan (when zoomed), and overlay ZoomControls.
/// At 100% / unpanned, plain trackpad two-finger scroll passes through so enclosing ScrollViews continue to scroll normally.
public struct ZoomableContainer<Content: View>: View {
    let id: String
    let externalState: ChartZoomState?
    let fixedContentSize: CGSize?
    let fillHeight: Bool
    let interactive: Bool
    let showControls: Bool
    let controlsAlignment: Alignment
    let initialFit: Bool
    let tokens: ThemeTokens?
    let content: Content

    @State private var ownedState = ChartZoomState()

    public init(
        id: String,
        state: ChartZoomState? = nil,
        contentSize: CGSize? = nil,
        fillHeight: Bool = false,
        interactive: Bool = true,
        showControls: Bool = true,
        controlsAlignment: Alignment = .topTrailing,
        initialFit: Bool = false,
        tokens: ThemeTokens? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.id = id
        self.externalState = state
        self.fixedContentSize = contentSize
        self.fillHeight = fillHeight
        self.interactive = interactive
        self.showControls = showControls
        self.controlsAlignment = controlsAlignment
        self.initialFit = initialFit
        self.tokens = tokens
        self.content = content()
    }

    private var model: ChartZoomState { externalState ?? ownedState }

    private func applyInitialLayout(_ s: ChartZoomState) {
        guard fixedContentSize != nil, !s.userInteracted else { return }
        if initialFit, s.viewportSize.width > 0, s.viewportSize.height > 0,
           s.contentSize.width > 0, s.contentSize.height > 0 {
            let pad: CGFloat = 24
            let sx = max(0.1, (s.viewportSize.width - pad) / s.contentSize.width)
            let sy = max(0.1, (s.viewportSize.height - pad) / s.contentSize.height)
            let target = min(1.0, max(s.minZoom, min(Double(sx), Double(sy))))
            s.zoom = target
            s.pan = s.centeredPan(for: target)
        } else {
            s.pan = s.centeredPan(for: s.zoom)
        }
    }

    public var body: some View {
        let s = model
        Group {
            if let fixed = fixedContentSize, interactive {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: fillHeight ? .infinity : nil)
                    .frame(height: fillHeight ? nil : fixed.height)
                    .overlay(alignment: .topLeading) {
                        content
                            .scaleEffect(s.zoom, anchor: .topLeading)
                            .offset(s.pan)
                    }
                    .clipped()
            } else {
                content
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
                        applyInitialLayout(s)
                    }
                    .onChange(of: geo.size) { _, newSize in
                        s.viewportSize = newSize
                        if fixedContentSize == nil { s.contentSize = newSize }
                        applyInitialLayout(s)
                    }
                    .onChange(of: fixedContentSize) { _, newContent in
                        s.contentSize = newContent ?? s.viewportSize
                        applyInitialLayout(s)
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
                            let clamped = max(-35.0, min(35.0, Double(delta.height)))
                            s.zoom(by: Foundation.exp(clamped * 0.008), around: at)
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

// MARK: - Collapsible Inspector Chrome (LAB-3129)

/// Shared toolbar button that toggles the right-hand inspector (collapsed by default on live Build canvases).
public struct InspectorToggleButton: View {
    @Binding var isOpen: Bool
    var interactive: Bool = true
    var id: String = "inspector"
    @Environment(\.wbTheme) private var t

    public init(isOpen: Binding<Bool>, interactive: Bool = true, id: String = "inspector") {
        _isOpen = isOpen
        self.interactive = interactive
        self.id = id
    }

    public var body: some View {
        let chip = HStack(spacing: 4) {
            Image(systemName: "sidebar.right")
                .font(.system(size: 11.5, weight: .medium))
            Text(isOpen ? "Hide" : "Inspector")
                .wbFont(11.5, .medium)
        }
        .foregroundStyle((isOpen ? t.accentText : t.text).color)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background((isOpen ? t.accent.color.opacity(0.12) : t.control.color), in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke((isOpen ? t.accent : t.separatorStrong).color.opacity(0.6), lineWidth: 1))
        .fixedSize()
        .contentShape(Rectangle())
        if interactive {
            Button {
                withAnimation(WBMotion.snappy) { isOpen.toggle() }
            } label: { chip }
            .buttonStyle(.plain)
            .background(ZoomButtonAnchor(key: "zoom.\(id).toggle"))
            .keyboardShortcut("i", modifiers: [.command, .option])
            .accessibilityLabel(isOpen ? "Hide inspector" : "Show inspector")
            .accessibilityValue(isOpen ? "open" : "closed")
            .accessibilityIdentifier("inspector.toggle")
            .help("Toggle inspector (⌥⌘I)")
        } else {
            chip
        }
    }
}

/// Slim header bar at the top of an open inspector pane with a one-click close button.
public struct InspectorCollapseBar: View {
    var title: String = "INSPECTOR"
    var interactive: Bool = true
    var onClose: () -> Void
    @Environment(\.wbTheme) private var t

    public init(title: String = "INSPECTOR", interactive: Bool = true, onClose: @escaping () -> Void) {
        self.title = title
        self.interactive = interactive
        self.onClose = onClose
    }

    public var body: some View {
        if interactive {
            HStack(spacing: 8) {
                Text(title).wbFont(10, .bold).kerning(0.6).foregroundStyle(t.text3.color)
                Spacer()
                Button {
                    withAnimation(WBMotion.snappy) { onClose() }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(t.text2.color)
                        .frame(width: 22, height: 22)
                        .background(t.control.color, in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(ZoomButtonAnchor(key: "zoom.inspector.close"))
                .accessibilityLabel("Close inspector")
                .accessibilityIdentifier("inspector.close")
                .help("Close inspector (⌥⌘I)")
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(t.surface.color)
            Divider()
        }
    }
}
