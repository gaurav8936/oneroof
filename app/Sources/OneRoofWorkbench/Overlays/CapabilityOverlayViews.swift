import SwiftUI
import OneRoofCore

// LAB-2638 · V2 F9 batch 3 · The capability overlay on any canvas (gap analysis E12): a "Capabilities" toggle in the
// toolbar; with it on, each block carries a chip with the capabilities it exercises, and the stage's capability map
// becomes the canvas's legend (bottom right): the 85 tiles by stage, lit when a block (or, on the system map, a project
// file) exercises them. The run bar's projected dollars a case and p50 (E13) are `ProjectionChip`.

extension WorkbenchModel {
    /// Each block's capabilities (cached on the graph: the overlay asks once per block per render).
    public var blockCapabilities: [BlockID: [String]] {
        if let c = CapabilityCache.shared.value(for: graph) { return c }
        let v = CapabilityOverlay.blocks(graph)
        CapabilityCache.shared.store(v, for: graph)
        return v
    }

    /// What the legend lights: the host's project coverage, else this canvas's blocks.
    public var legendCoverage: CapabilityCoverage { capabilityLegend ?? CapabilityOverlay.coverage(graph) }

    public func toggleCapabilities() {
        showsCapabilities.toggle()
        if showsCapabilities, capabilityLegend == nil, let p = legendProvider { capabilityLegend = p() }
        announce(showsCapabilities ? "Capabilities on: \(legendCoverage.count) of \(legendCoverage.total) lit" : "Capabilities off")
    }
}

/// One graph's capability map, kept until the graph changes.
final class CapabilityCache: @unchecked Sendable {
    static let shared = CapabilityCache()
    private let lock = NSLock()
    private var graph: Graph?
    private var map: [BlockID: [String]] = [:]
    func value(for g: Graph) -> [BlockID: [String]]? { lock.lock(); defer { lock.unlock() }; return graph == g ? map : nil }
    func store(_ m: [BlockID: [String]], for g: Graph) { lock.lock(); graph = g; map = m; lock.unlock() }
}

/// Shared Capabilities toolbar toggle button usable on any Build screen (LAB-3130).
struct CapabilityToggleButton: View {
    @Binding var isOn: Bool
    var interactive = true
    var action: (() -> Void)? = nil
    @Environment(\.wbTheme) private var t

    var body: some View {
        let chip = Text("Capabilities").wbFont(12.5, .medium).foregroundStyle((isOn ? t.accentText : t.text).color)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background((isOn ? t.accent.color.opacity(0.14) : t.control.color), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke((isOn ? t.accent : t.separator).color, lineWidth: 1))
            .fixedSize()
            .contentShape(Rectangle())
        if interactive {
            Button {
                if let action { action() } else { isOn.toggle() }
            } label: { chip }
            .buttonStyle(.plain)
            .background(ZoomButtonAnchor(key: "zoom.capabilities.toggle"))
            .accessibilityLabel("Capabilities overlay")
            .accessibilityValue(isOn ? "on" : "off")
            .accessibilityIdentifier("toolbar.capabilities")
            .help("Show which of the blueprint's 85 capabilities are exercised")
        } else {
            chip
        }
    }
}

struct CapabilityToggle: View {
    @Bindable var model: WorkbenchModel
    var interactive = true

    var body: some View {
        if model.viewMode == .graph {
            CapabilityToggleButton(
                isOn: Binding(get: { model.showsCapabilities }, set: { _ in model.toggleCapabilities() }),
                interactive: interactive,
                action: { model.toggleCapabilities() }
            )
        }
    }
}

/// Under a block: how many capabilities it exercises and the first two names.
struct CapabilityBlockChip: View {
    @Bindable var model: WorkbenchModel
    let block: BlockID
    @Environment(\.wbTheme) private var t

    var body: some View {
        let caps = model.blockCapabilities[block] ?? []
        if !caps.isEmpty {
            let names = caps.prefix(2).map { $0.split(separator: ":", maxSplits: 1).last.map(String.init) ?? $0 }
            Text("\(caps.count) · \(names.joined(separator: " · "))\(caps.count > 2 ? " …" : "")")
                .wbFont(9.5, .semibold).foregroundStyle(t.accentText.color).lineLimit(1)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(t.surface.color, in: Capsule())
                .overlay(Capsule().stroke(t.accent.color.opacity(0.6), lineWidth: 1))
                .offset(x: 6, y: 12)
                .accessibilityLabel("Exercises \(caps.count) capabilities: \(caps.map { $0.split(separator: ":", maxSplits: 1).last.map(String.init) ?? $0 }.joined(separator: ", "))")
                .accessibilityIdentifier("capabilities.\(block)")
        }
    }
}

/// The legend: the blueprint's six stages as columns, each capability a tile, lit when exercised.
struct CapabilityLegendView: View {
    @Bindable var model: WorkbenchModel
    var interactive = true

    var body: some View {
        CapabilityLegendCard(coverage: model.legendCoverage, interactive: interactive)
    }
}

/// Reusable 85-tile Blueprint Capabilities legend card for every Build screen (LAB-3130).
struct CapabilityLegendCard: View {
    let coverage: CapabilityCoverage
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        let c = coverage
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("CAPABILITIES").wbFont(10.5, .bold).foregroundStyle(t.text2.color)
                Spacer()
                Text("\(c.count) of \(c.total) exercised").wbFont(11.5, .semibold).foregroundStyle(t.text.color)
            }
            HStack(alignment: .top, spacing: 6) {
                ForEach(Blueprint.stages, id: \.self) { s in
                    let caps = Blueprint.capabilities(s)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(s.title) \(c.byStage(s).lit)/\(caps.count)").wbFont(9.5, .bold).foregroundStyle(t.text2.color).lineLimit(1)
                        ForEach(caps) { cap in
                            let on = c.lit(cap)
                            Text(cap.name).wbFont(8.5, on ? .semibold : .regular).lineLimit(1)
                                .foregroundStyle((on ? t.accentText : t.text3).color)
                                .padding(.horizontal, 4).padding(.vertical, 1.5)
                                .frame(width: 92, alignment: .leading)
                                .background(on ? t.accent.color.opacity(0.14) : t.control.color.opacity(0.5), in: RoundedRectangle(cornerRadius: 4))
                                .accessibilityLabel("\(cap.name), \(on ? "exercised by \(c.exercised[cap.id]?.count ?? 0)" : "not exercised")")
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(t.surface.color.opacity(0.97), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
        .background { if interactive { ZoomButtonAnchor(key: "zoom.capabilities.legend") } }
        .padding(12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Capability legend, \(c.count) of \(c.total) exercised")
        .accessibilityIdentifier("capabilities.legend")
    }
}

/// The run bar's projected dollars a case and p50, with where the numbers come from on hover.
public struct ProjectionChip: View {
    let projection: CostProjection
    @Environment(\.wbTheme) private var t
    public init(projection: CostProjection) { self.projection = projection }

    public var body: some View {
        Text(projection.runBarLine + (projection.usesStandIns ? " · stand-in" : ""))
            .wbFont(12, .semibold).foregroundStyle(t.runBarInk.color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(t.runBarInk.color.opacity(0.12), in: Capsule())
            .help(projection.detail)
            .accessibilityLabel(projection.runBarLine)
            .accessibilityHint(projection.detail)
            .accessibilityIdentifier("runbar.projection")
    }
}
