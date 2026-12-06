import SwiftUI
import OneRoofCore

// LAB-2802 · polish · The `fields:` editor, shared by the contract board's intent inspector (the request carries these
// fields, at these classes: `intake/intents.json`) and the agent builder's permissions inspector (the agent is given
// these fields: `agents/<id>.yaml`). Each row is a field and its class (or "no class"); a row can be removed, and a new
// field is added with its class. Before this, both were edited by hand in the files.

struct FieldsEditor: View {
    let title: String
    let fields: [String: String]
    var interactive = true
    let set: (String, String?) -> Void
    let remove: (String) -> Void
    @State private var newName = ""
    @State private var newClass = ""
    @Environment(\.wbTheme) private var t

    static let noClass = "no class"
    static func label(_ c: String) -> String { c.isEmpty ? noClass : c }
    static var options: [Option] { [Option(id: "", label: noClass)] + DataFields.classes.map { Option(id: $0, label: $0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).wbFont(12.5, .semibold).foregroundStyle(t.text.color)
            if fields.isEmpty {
                Text("No fields declared: the whole \(title.lowercased().contains("agent") ? "agent" : "request") is checked at one class.")
                    .wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(fields.keys.sorted(), id: \.self) { f in
                HStack(spacing: 6) {
                    Text(f).wbFont(12, mono: true).foregroundStyle(t.text.color).lineLimit(1)
                    Spacer()
                    ChoiceBox(title: Self.label(fields[f] ?? ""), options: Self.options, interactive: interactive) { set(f, $0) }
                        .frame(width: 120)
                        .accessibilityLabel("Class of field \(f)")
                    if interactive {
                        SmallButton(title: "✕") { remove(f) }.accessibilityLabel("Remove field \(f)")
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("fields.\(f)")
            }
            if interactive {
                HStack(spacing: 6) {
                    TextField("field", text: $newName).textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                    ChoiceBox(title: Self.label(newClass), options: Self.options) { newClass = $0 }.frame(width: 110)
                    SmallButton(title: "Add") { set(newName, newClass); newName = ""; newClass = "" }
                        .accessibilityIdentifier("fields.add")
                }
            }
        }
    }
}

public extension IntakeBuildModel {
    /// LAB-2802: one field of an intent's request at a class (nil or "": no class); staged until Save.
    @discardableResult func setField(intent: String, _ field: String, class cls: String?) -> Bool {
        perform("\(intent) carries \(field)\(cls.map { $0.isEmpty ? "" : " (\($0))" } ?? "")") { try $0.setField(intent: intent, field, class: cls) }
    }
    @discardableResult func removeField(intent: String, _ field: String) -> Bool {
        perform("\(intent) no longer carries \(field)") { try $0.setField(intent: intent, field, class: nil, remove: true) }
    }
}

public extension AgentBuilderModel {
    /// LAB-2802: a field the agent is given, at its own class (nil or "": none); staged until Save.
    @discardableResult func setField(_ field: String, class cls: String?) -> Bool {
        perform("given \(field)\(cls.map { $0.isEmpty ? "" : " (\($0))" } ?? "")") { try $0.setField(field, class: cls) }
    }
    @discardableResult func removeField(_ field: String) -> Bool {
        perform("no longer given \(field)") { try $0.setField(field, class: nil, remove: true) }
    }
}
