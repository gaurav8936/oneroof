import SwiftUI
import OneRoofCore

// LAB-2803 · polish · The Factory's write-block inspector edits a routed write's route (LAB-2795 showed the systems only
// in the subtitle; the route was edited in the file). "Route by" is the case field that picks the system; each row is a
// value and the system it writes to, removable; a new row adds one. A write with no route offers "Add a route". Each
// change is one undo step on the canvas; removing the last value removes the route (refused while the write names no
// system of its own, so it never writes nowhere).

struct WriteRouteBox: View {
    @Bindable var model: WorkbenchModel
    let block: Block
    var interactive = true
    @State private var newValue = ""
    @State private var newSystem = ""
    @Environment(\.wbTheme) private var t

    var body: some View {
        let route = GraphEditor.writeRoute(block)
        InspectorBox(title: route == nil ? "Route (none)" : "Route, by \(route!.by)") {
            if let r = route {
                FieldBox(text: r.by, placeholder: "attachments.0.doc_type", mono: true, interactive: interactive) { model.setWriteRouteBy(block.id, $0) }
                    .accessibilityLabel("Route by")
                ForEach(r.systems, id: \.value) { row in
                    HStack(spacing: 6) {
                        Text(row.value).wbFont(12.5, .semibold, mono: true).foregroundStyle(t.text.color)
                        Text("→").wbFont(12).foregroundStyle(t.text2.color)
                        FieldBox(text: row.system, placeholder: "system", mono: true, interactive: interactive) { model.setWriteRouteSystem(block.id, value: row.value, system: $0) }
                        SmallButton(title: "✕", interactive: interactive) { model.setWriteRouteSystem(block.id, value: row.value, system: nil) }
                            .accessibilityLabel("Remove route value \(row.value)")
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("writeRoute.\(row.value)")
                }
            } else {
                Text("The write goes to its one system. A route picks the system by a field of the case (a document type, say).")
                    .wbFont(12).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            }
            if interactive {
                HStack(spacing: 6) {
                    TextField("value", text: $newValue).textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                    TextField("system", text: $newSystem).textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                    SmallButton(title: route == nil ? "Add a route" : "Add") {
                        model.setWriteRouteSystem(block.id, value: newValue, system: newSystem); newValue = ""; newSystem = ""
                    }
                    .accessibilityIdentifier("writeRoute.add")
                }
            }
        }
    }
}
