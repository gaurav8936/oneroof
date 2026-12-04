import AppKit
import SwiftUI
import OneRoofCore

// 2.0.16 · E8 · + New › System… (design reference § 8.9): six questions draft the first system project from the
// reference's archetypes; the draft opens under DESIGNING and runs on the emulator with synthetic stand-ins until
// real samples are added.

enum NewSystemWindow {
    private static var window: NSWindow?

    static func show(theme: ThemeName) {
        if let w = window { w.makeKeyAndOrderFront(nil); return }
        let host = NSHostingController(rootView: NewSystemSheet(done: { window?.close(); window = nil }).themed(theme))
        let w = NSWindow(contentViewController: host)
        w.title = "New system"
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.center()
        window = w
        w.makeKeyAndOrderFront(nil)
    }
}

struct NewSystemSheet: View {
    @Environment(\.theme) private var t
    let done: () -> Void
    @State private var name = ""
    @State private var customer = ""
    @State private var regulators = ""
    @State private var arrives = ""
    @State private var channels: Set<String> = ["rest", "upload"]
    @State private var documents = true
    @State private var ruleChange = false
    @State private var never = ""
    @State private var dataClass = "confidential"
    @State private var reviewers = ""
    @State private var note: String?

    private var answers: NewSystemAnswers {
        var arch: Set<NewSystemAnswers.Archetype> = []
        if documents { arch.insert(.documents) }
        if ruleChange { arch.insert(.ruleChange) }
        func list(_ s: String) -> [String] { s.split(whereSeparator: { $0 == "," || $0 == "\n" }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        return NewSystemAnswers(name: name, customer: customer, regulators: list(regulators), arrives: arrives,
                                channels: IntakeRequest.channels.filter(channels.contains), archetypes: arch,
                                never: list(never), dataClass: dataClass, reviewers: list(reviewers))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New system").ui(TypeScale.title, .bold).foregroundStyle(t.text.color)
            Text("Six questions draft the first project: the contract, the archetype's crews, empty golden sets and a package manifest. You review the draft as files; the emulator runs it at once.")
                .ui(12.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            TextField("Name of the system", text: $name).textFieldStyle(.roundedBorder)
            q(1, "Who is the customer, and who regulates them?")
            HStack { TextField("Customer", text: $customer).textFieldStyle(.roundedBorder); TextField("Regulators (comma-separated)", text: $regulators).textFieldStyle(.roundedBorder) }
            q(2, "What arrives, and through which channels?")
            TextField("Documents, rule changes, questions…", text: $arrives).textFieldStyle(.roundedBorder)
            HStack {
                ForEach(IntakeRequest.channels, id: \.self) { c in
                    Toggle(c, isOn: Binding(get: { channels.contains(c) }, set: { on in if on { channels.insert(c) } else { channels.remove(c) } })).toggleStyle(.checkbox)
                }
            }
            q(3, "Which archetypes?")
            HStack {
                Toggle("Documents (extract → prove → apply rules → route)", isOn: $documents).toggleStyle(.checkbox)
                Toggle("Rule change (compare → interpret → decide)", isOn: $ruleChange).toggleStyle(.checkbox)
            }
            q(4, "What must the system never do?")
            TextField("One per line or comma-separated: approve a vendor, move money…", text: $never, axis: .vertical).lineLimit(2...4).textFieldStyle(.roundedBorder)
            q(5, "Which data class, and where may it go?")
            Picker("", selection: $dataClass) {
                Text("public · anywhere").tag("public"); Text("synthetic · anywhere").tag("synthetic")
                Text("confidential · this Mac or the customer").tag("confidential"); Text("restricted · inside the customer only").tag("restricted")
            }.labelsHidden().frame(width: 320)
            q(6, "Who reviews what?")
            TextField("Reviewer roles (comma-separated)", text: $reviewers).textFieldStyle(.roundedBorder)
            ForEach(answers.problems, id: \.self) { Text("✕ " + $0).ui(11.5).foregroundStyle(t.needsText.color) }
            if let note { Text(note).ui(12).foregroundStyle(t.needsText.color) }
            HStack {
                Spacer()
                RoofButton("Cancel", .secondary) { done() }.fixedSize()
                RoofButton("Draft the project…", .primary) { draft() }.fixedSize().disabled(!answers.problems.isEmpty || (!documents && !ruleChange))
            }
        }
        .padding(20).frame(width: 620)
        .background(t.window.color)
    }

    private func q(_ n: Int, _ text: String) -> some View {
        Text("\(n). \(text)").ui(13, .semibold).foregroundStyle(t.text.color).padding(.top, 4)
    }

    private func draft() {
        guard let ref = SystemProjectChecks.bundledReference() ?? ProjectCenter.referencePath else { note = "This build has no reference to draft from."; return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = SystemProjectChecks.slugName(name)
        panel.message = "Where should the new project go?"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let p = try NewSystem.draft(answers, reference: ref, to: url.path)
            ProjectCenter.shared.adopt(ProjectRef(name: name, path: p, readOnly: false))
            done()
        } catch { note = error.localizedDescription }
    }
}
