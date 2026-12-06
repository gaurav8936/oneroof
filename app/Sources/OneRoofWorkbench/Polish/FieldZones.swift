import SwiftUI
import OneRoofCore

// LAB-2802 · polish · Per-field zones over the canvas. With the overlay on, every block a declared field reaches
// carries a chip per field in that field's class colour (the zone frames' hues), and a legend lists each field: its
// class, who gives it, where it enters and how many blocks it reaches. The trace is C2's (`FieldTrace`): a field enters
// where an agent is given it and reaches every block downstream. Toggled from the recipe's settings ("Field zones") or
// the toolbar's View ▾ menu; it is a view setting, never written.

public extension WorkbenchModel {
    /// The fields declared for this recipe, traced along its wires (empty for a project that declares none).
    /// Cached per graph and per the agents' and intents' declared fields (each block's chip asks once per render).
    var fieldTrace: FieldTrace {
        let key = checkContext.agents.keys.sorted().map { "\($0)=\(checkContext.agents[$0]!.fields.sorted { $0.key < $1.key })" }.joined(separator: ";")
            + "|" + "\(((checkContext.intake?.intents ?? []) + (checkContext.intake?.runtimeIntents ?? [])).map { "\($0.id)=\($0.fields.sorted { $0.key < $1.key })" })"
        if let c = FieldTraceCache.shared.value(for: graph, key: key) { return c }
        let v = FieldTrace.trace(graph, checkContext)
        FieldTraceCache.shared.store(v, for: graph, key: key)
        return v
    }

    func toggleFieldZones() {
        showsFieldZones.toggle()
        let n = fieldTrace.fields.count
        announce(showsFieldZones ? "Field zones on: \(n) field\(n == 1 ? "" : "s") traced" : "Field zones off")
    }
}

/// One graph's field trace, kept until the graph or the declared fields change.
final class FieldTraceCache: @unchecked Sendable {
    static let shared = FieldTraceCache()
    private let lock = NSLock()
    private var graph: Graph?
    private var key = ""
    private var trace = FieldTrace()
    func value(for g: Graph, key k: String) -> FieldTrace? { lock.lock(); defer { lock.unlock() }; return graph == g && key == k ? trace : nil }
    func store(_ t: FieldTrace, for g: Graph, key k: String) { lock.lock(); graph = g; key = k; trace = t; lock.unlock() }
}

extension FieldTrace.Field {
    /// The zone hue for its class (internal and unclassed read grey).
    var zoneClass: DataClass? { DataClass(rawValue: dataClass) }
}

/// Above a block: one chip per field that reaches it, in its class colour; an entry is marked with "→".
struct FieldZoneChips: View {
    @Bindable var model: WorkbenchModel
    let block: BlockID
    @Environment(\.wbTheme) private var t

    var body: some View {
        let fs = model.fieldTrace.fields(reaching: block)
        if !fs.isEmpty {
            HStack(spacing: 3) {
                ForEach(fs) { f in
                    let z = t.zone(f.zoneClass)
                    Text((f.entries.contains(block) ? "→ " : "") + f.name)
                        .wbFont(9.5, .semibold, mono: true).foregroundStyle(z.ink.color).lineLimit(1)
                        .padding(.horizontal, 5).padding(.vertical, 1.5)
                        .background(t.surface.color, in: Capsule())
                        .background(z.fill.color, in: Capsule())
                        .overlay(Capsule().stroke(z.edge.color, lineWidth: 1))
                }
            }
            .fixedSize()
            .offset(x: 6, y: -9)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Fields here: " + fs.map { "\($0.name), \($0.dataClass.isEmpty ? "no class" : $0.dataClass)\($0.entries.contains(block) ? ", enters here" : "")" }.joined(separator: "; "))
            .accessibilityIdentifier("fieldZones.\(block)")
        }
    }
}

/// The legend: each field, its class, who gives it, where it enters and how far it reaches.
struct FieldZoneLegend: View {
    @Bindable var model: WorkbenchModel
    @Environment(\.wbTheme) private var t

    var body: some View {
        let trace = model.fieldTrace
        VStack(alignment: .leading, spacing: 5) {
            Text("FIELD ZONES").wbFont(10.5, .bold).foregroundStyle(t.text2.color)
            if trace.isEmpty {
                Text("No field is declared: add fields: to an intent or an agent").wbFont(11).foregroundStyle(t.text2.color)
            }
            ForEach(trace.fields) { f in
                let z = t.zone(f.zoneClass)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    RoundedRectangle(cornerRadius: 3).fill(z.fill.color).overlay(RoundedRectangle(cornerRadius: 3).stroke(z.edge.color, lineWidth: 1.2))
                        .frame(width: 12, height: 12)
                    Text(f.name).wbFont(11.5, .semibold, mono: true).foregroundStyle(t.text.color)
                    Text(f.dataClass.isEmpty ? "no class" : f.dataClass).wbFont(11, .semibold).foregroundStyle(z.ink.color)
                    Text("enters at \(f.entries.compactMap { model.graph.block($0)?.label }.joined(separator: ", ")) · reaches \(f.reached.count) block\(f.reached.count == 1 ? "" : "s")")
                        .wbFont(11).foregroundStyle(t.text2.color).lineLimit(1)
                }
            }
        }
        .padding(10)
        .background(t.surface.color.opacity(0.97), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
        .padding(12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Field zones legend, \(trace.fields.count) fields")
        .accessibilityIdentifier("fieldZones.legend")
    }
}

/// In the recipe's settings: the toggle, with how many fields are declared.
struct FieldZonesBox: View {
    @Bindable var model: WorkbenchModel
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        let n = model.fieldTrace.fields.count
        InspectorBox(title: "Field zones") {
            Text(n == 0 ? "No field is declared for this recipe. Declare fields on an intent (Intake › Contract board) or an agent (Agents › Permissions)."
                 : "\(n) field\(n == 1 ? "" : "s") declared. A field enters where an agent is given it and reaches every block downstream; C2 checks each model it reaches.")
                .wbFont(12).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            SmallButton(title: model.showsFieldZones ? "Hide field zones" : "Show field zones", primary: !model.showsFieldZones, interactive: interactive) { model.toggleFieldZones() }
                .accessibilityIdentifier("designer.fieldZones")
                .accessibilityValue(model.showsFieldZones ? "on" : "off")
        }
    }
}
