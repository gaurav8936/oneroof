import SwiftUI
import OneRoofCore

// LAB-2655 · V2 F9 batch 4 (gap analysis E16) · Agents › Agent types › "Your types": the agent-type and port-type
// editor. Declare a port type (an id and what it carries), then an agent type: its name, who plays it, the ports it
// takes and gives (typed by any built-in or project port type) and its rule, built from the check templates
// (`RuleTemplate`). The preview shows the block the palette will add; Save writes `types.yaml`. The Designer then lists
// the type under "Your types" and runs its rule as canvas check `T:<type>` (`WorkbenchModel.useProjectTypes`).

public struct PortRow: Identifiable, Equatable {
    public let id = UUID()
    public var name: String
    public var type: String
    public init(name: String, type: String) { self.name = name; self.type = type }
    public static func == (a: PortRow, b: PortRow) -> Bool { a.name == b.name && a.type == b.type }
}

@Observable
public final class AgentTypeEditorModel {
    public let project: String?
    public private(set) var types: ProjectTypes
    public var id = ""
    public var name = ""
    public var kind: BlockKind = .lm
    public var line = ""
    public var takes: [PortRow] = [PortRow(name: "document", type: "document")]
    public var gives: [PortRow] = [PortRow(name: "fields", type: "fields")]
    public var rules: [TypeRule] = []
    public var newPortId = ""
    public var newPortCarries = ""
    /// LAB-2799: the widenings typed for the port type in the form (comma-separated port types).
    public var newPortWidens = ""
    /// LAB-2799: the port type being edited (nil: a new one).
    public private(set) var editingPort: String?
    public private(set) var message: String?
    public private(set) var messageIsError = false
    /// The type being edited (nil: a new one).
    public private(set) var editing: String?

    public init(project: String?, types: ProjectTypes? = nil) {
        self.project = project
        self.types = types ?? project.map(ProjectTypes.load(project:)) ?? ProjectTypes()
    }

    public var readOnly: Bool { project.map { SystemProjectChecks.read($0, "system.yaml")?["read_only"]?.bool == true } ?? true }

    /// The type the form describes.
    public var draft: ProjectAgentType {
        ProjectAgentType(id: id.trimmingCharacters(in: .whitespaces), name: name.isEmpty ? id : name, kind: kind, line: line,
                         takes: takes.filter { !$0.name.isEmpty }.map { NamedPortDecl($0.name, PortType($0.type)) },
                         gives: gives.filter { !$0.name.isEmpty }.map { NamedPortDecl($0.name, PortType($0.type)) }, rules: rules)
    }

    /// The types with the draft in place of the one it edits.
    var withDraft: ProjectTypes {
        var t = types
        t.agentTypes.removeAll { $0.id == (editing ?? draft.id) || $0.id == draft.id }
        t.agentTypes.append(draft)
        return t
    }

    /// Why the draft cannot be saved yet.
    public var problems: [String] { id.isEmpty ? ["give the type an id"] : withDraft.validate().filter { $0.contains(draft.id) || $0.hasPrefix("port type") } }

    /// The block the palette will add.
    public var previewBlock: Block { draft.template.block(id: draft.id.isEmpty ? "new-type" : draft.id) }

    /// Every port type a port may carry: the built-ins (minus canvas-only ones) and the project's.
    public var portTypeChoices: [String] {
        PortType.registry.keys.map(\.rawValue).filter { !["any", "answer", "untyped"].contains($0) }.sorted() + types.portTypes.map(\.id)
    }

    /// What a rule may name: agent types (built-in and the project's) and block kinds.
    public var targetChoices: [String] {
        ["person", "gate", "code", "small", "lm"] + AgentType.all.map(\.id) + types.agentTypes.map(\.id).filter { $0 != draft.id }
    }

    /// Adds the port type in the form, or (LAB-2799) replaces the one being edited. Renaming one in use is refused.
    public func addPortType() {
        let widens = newPortWidens.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let t = ProjectPortType(id: newPortId.trimmingCharacters(in: .whitespaces), carries: newPortCarries, widensTo: widens)
        var next = types
        if let old = editingPort, old != t.id {
            let used = usesOfPortType(old)
            if !used.isEmpty {
                // LAB-2802: a rename of a type in use rewrites every reference (types.yaml, recipes/, agents/) as one
                // undo step. Only the form's unsaved ports cannot be rewritten: save or clear the form first.
                if used.contains("the type in the form") {
                    message = "Port type \(old) is used by the type in the form: save it or change its ports first, then rename"; messageIsError = true; return
                }
                renamePortType(old, to: t.id, carries: t.carries, widensTo: t.widensTo)
                return
            }
            next.portTypes.removeAll { $0.id == old }
        }
        if let i = next.portTypes.firstIndex(where: { $0.id == t.id }) { next.portTypes[i] = t } else { next.portTypes.append(t) }
        let ps = next.validate().filter { $0.hasPrefix("port type \(t.id)") || $0.hasPrefix("port type \"") }
        if let first = ps.first { message = first; messageIsError = true; return }
        let edited = editingPort != nil
        types = next
        newPortId = ""; newPortCarries = ""; newPortWidens = ""; editingPort = nil
        message = "Port type \(t.id) \(edited ? "changed" : "added"): save to keep it"; messageIsError = false
    }

    /// LAB-2802: the renames done here, newest last (each one undo step), with the types as they were.
    public private(set) var renames: [(rename: PortTypeRename, types: ProjectTypes)] = []
    public var canUndo: Bool { !renames.isEmpty }

    /// Renames a port type in use: every reference is rewritten and written now (a rename cannot be staged: the
    /// recipes and agents would name a type that does not exist). The form's carries and widenings go with it.
    @discardableResult
    public func renamePortType(_ old: String, to new: String, carries: String? = nil, widensTo: [String]? = nil) -> Bool {
        guard let project else { message = "Open a project of your own to rename a port type"; messageIsError = true; return false }
        var base = types
        if let i = base.portTypes.firstIndex(where: { $0.id == old }) {
            if let c = carries { base.portTypes[i].carries = c }
            if let w = widensTo { base.portTypes[i].widensTo = w.map { $0 == new ? old : $0 } }
        }
        do {
            let (renamed, r) = try ProjectTypes.renamePortType(old, to: new, in: base, project: project)
            renames.append((r, types))
            types = renamed
            newPortId = ""; newPortCarries = ""; newPortWidens = ""; editingPort = nil
            message = "Renamed \(old) to \(new) in \(r.rewrote.count) place\(r.rewrote.count == 1 ? "" : "s") (\(r.changedFiles.joined(separator: ", "))): ⌘Z undoes it"
            messageIsError = false
            return true
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"; messageIsError = true
            return false
        }
    }

    /// Undoes the last rename: every file it wrote goes back as it was, in one step.
    public func undo() {
        guard let project, let last = renames.popLast() else { return }
        do {
            try ProjectTypes.undo(last.rename, project: project)
            types = last.types
            message = "Undid the rename of \(last.rename.from) to \(last.rename.to)"; messageIsError = false
        } catch {
            renames.append(last)
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"; messageIsError = true
        }
    }

    /// LAB-2799: loads a project port type into the form.
    public func editPortType(_ id: String) {
        guard let p = types.portTypes.first(where: { $0.id == id }) else { return }
        editingPort = p.id; newPortId = p.id; newPortCarries = p.carries; newPortWidens = p.widensTo.joined(separator: ", ")
        message = nil
    }

    public func cancelPortEdit() { editingPort = nil; newPortId = ""; newPortCarries = ""; newPortWidens = "" }

    /// Where a port type is used: the project's types, the form's ports, and the project's recipes and agent files.
    public func usesOfPortType(_ id: String) -> [String] {
        var out = types.uses(ofPortType: id, project: project)
        if (takes + gives).contains(where: { $0.type == id }), !out.contains(where: { $0.hasPrefix("agent type \(draft.id) ") }) {
            out.append("the type in the form")
        }
        return out
    }

    /// LAB-2799: deletes a project port type, refused (with every use named) while anything uses it.
    @discardableResult
    public func deletePortType(_ id: String) -> Bool {
        guard types.portTypes.contains(where: { $0.id == id }) else { return false }
        let used = usesOfPortType(id)
        if !used.isEmpty {
            message = "Port type \(id) is in use, so it stays: \(used.joined(separator: ", "))"; messageIsError = true
            return false
        }
        types.portTypes.removeAll { $0.id == id }
        if editingPort == id { cancelPortEdit() }
        message = "Port type \(id) deleted: save to keep it"; messageIsError = false
        return true
    }

    /// Writes the port types (and the agent types as they are) to `types.yaml`, without the form's draft.
    @discardableResult
    public func savePortTypes() -> Bool {
        guard let project else { message = "Open a project of your own to declare types"; messageIsError = true; return false }
        do { try types.save(project: project) } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"; messageIsError = true; return false
        }
        message = "Saved the port types to types.yaml"; messageIsError = false
        return true
    }

    public func addRule(_ template: RuleTemplate, targets: [String] = [], count: Int? = nil) {
        rules.append(TypeRule(template, targets: targets, count: count))
    }

    public func removeRule(at i: Int) { if rules.indices.contains(i) { rules.remove(at: i) } }

    /// Loads an existing type into the form.
    public func edit(_ typeId: String) {
        guard let a = types.agentType(typeId) else { return }
        editing = a.id; id = a.id; name = a.name; kind = a.kind; line = a.line; rules = a.rules
        takes = a.takes.map { PortRow(name: $0.name, type: $0.decl.type.rawValue) }
        gives = a.gives.map { PortRow(name: $0.name, type: $0.decl.type.rawValue) }
    }

    public func new() {
        editing = nil; id = ""; name = ""; kind = .lm; line = ""; rules = []
        takes = [PortRow(name: "document", type: "document")]; gives = [PortRow(name: "fields", type: "fields")]
    }

    /// Saves the draft into `types.yaml`. False (with the reason in `message`) when it cannot.
    @discardableResult
    public func save() -> Bool {
        guard let project else { message = "Open a project of your own to declare types"; messageIsError = true; return false }
        if let p = problems.first { message = p; messageIsError = true; return false }
        let next = withDraft
        do { try next.save(project: project) } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"; messageIsError = true; return false
        }
        types = next
        editing = draft.id
        message = "Saved \(draft.name) to types.yaml: it is in the Designer's palette under Your types, and its rule runs as check T:\(draft.id)"
        messageIsError = false
        return true
    }
}

public extension WorkbenchModel {
    /// The project's own types: their palette section ("Your types") and their rules as canvas checks (`T:<type>`).
    func useProjectTypes(_ types: ProjectTypes) {
        var ctx = checkContext
        ctx.portTypes = types.scope   // LAB-2798: this workbench's project, never a process-wide list
        checkContext = ctx
        guard !types.isEmpty else { return }
        palette.removeAll { $0.section == "Your types" }
        if let s = types.paletteSection { palette.append(s) }
        checks = types.allChecks
    }
}

// MARK: - The editor

public struct AgentTypeEditorView: View {
    @Bindable var model: AgentTypeEditorModel
    let theme: ThemeName
    var snapshot = false

    public init(model: AgentTypeEditorModel, theme: ThemeName = .daylight, snapshot: Bool = false) { self.model = model; self.theme = theme; self.snapshot = snapshot }

    public var body: some View {
        let t = theme.tokens
        HStack(alignment: .top, spacing: 0) {
            form.frame(width: 520).padding(20)
            Divider()
            VStack(alignment: .leading, spacing: 16) { preview; yourTypes }.frame(maxWidth: .infinity, alignment: .topLeading).padding(20)
            Divider()
            portTypes.frame(width: 320).padding(20)
        }
        .background(t.window.color)
        .environment(\.wbTheme, t)
        .environment(\.colorScheme, t.isDark ? .dark : .light)
    }

    /// LAB-2802 (polish): the view's own theme. It used to read `wbTheme` from the environment, but the
    /// `.environment(\.wbTheme, …)` set in `body` reaches only the children, so the headings drawn here took the parent's
    /// (Daylight) ink on the Midnight window: about 1.2:1. The tokens are the theme's; headings are `text` (≥ 4.5:1) and
    /// sub-lines `text2` (≥ 3:1) on `window` (`PolishViewTests` measures both themes).
    private var t: ThemeTokens { theme.tokens }

    private func heading(_ s: String, _ sub: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(s).wbFont(15, .bold).foregroundStyle(t.text.color)
            if let sub { Text(sub).wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private func field(_ label: String, _ text: Binding<String>, mono: Bool = false, id: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).wbFont(10.5, .semibold).foregroundStyle(t.text3.color)
            Group {
                if snapshot { Text(text.wrappedValue.isEmpty ? " " : text.wrappedValue).frame(maxWidth: .infinity, alignment: .leading) }
                else { TextField(label, text: text).textFieldStyle(.plain) }
            }
            .wbFont(13, mono: mono).foregroundStyle(t.text.color)
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(t.control.color, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separator.color, lineWidth: 1))
            .accessibilityIdentifier("typeEditor.\(id)")
        }
    }

    private func chip(_ s: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(s).wbFont(11.5, .semibold).foregroundStyle((on ? t.accentText : t.text2).color)
                .padding(.horizontal, 9).padding(.vertical, 3)
                .background((on ? t.accent.color.opacity(0.14) : t.control.color), in: Capsule())
                .overlay(Capsule().stroke((on ? t.accent : t.separator).color, lineWidth: 1))
        }
        .buttonStyle(.plain).disabled(snapshot)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            heading(model.editing == nil ? "New agent type" : "Edit \(model.draft.name)", "A type fixes a block's ports and the rule the canvas checks. You choose the model, tools and permissions per agent.")
            HStack(spacing: 10) {
                field("ID", $model.id, mono: true, id: "id")
                field("NAME", $model.name, id: "name")
            }
            field("ONE LINE (THE PALETTE'S SUB-LINE)", $model.line, id: "line")
            VStack(alignment: .leading, spacing: 5) {
                Text("WHO PLAYS IT").wbFont(10.5, .semibold).foregroundStyle(t.text3.color)
                HStack(spacing: 6) {
                    ForEach([BlockKind.code, .small, .lm, .agent, .person], id: \.self) { k in
                        chip(k.spoken, on: model.kind == k) { model.kind = k }
                    }
                }
            }
            ports("TAKES", $model.takes)
            ports("GIVES", $model.gives)
            VStack(alignment: .leading, spacing: 6) {
                Text("RULE · BUILT FROM CHECK TEMPLATES").wbFont(10.5, .semibold).foregroundStyle(t.text3.color)
                if model.rules.isEmpty { Text("No rule yet: add one below.").wbFont(12).foregroundStyle(t.text2.color) }
                ForEach(Array(model.rules.enumerated()), id: \.offset) { i, r in
                    HStack(spacing: 8) {
                        Text(r.template.basedOn).wbFont(10, .bold, mono: true).foregroundStyle(t.text3.color).frame(width: 30, alignment: .leading)
                        Text(r.sentence).wbFont(12.5).foregroundStyle(t.text.color)
                        Spacer()
                        Text(r.severity == .error ? "error" : "warning").wbFont(10.5).foregroundStyle(t.text3.color)
                        if !snapshot { Button("✕") { model.removeRule(at: i) }.buttonStyle(.plain).foregroundStyle(t.text3.color).accessibilityLabel("Remove the rule") }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(t.surface.color, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(t.separator.color, lineWidth: 1))
                }
                WrapChips(items: RuleTemplate.allCases.map { $0.title }) { title in
                    chip("+ \(title)", on: false) {
                        guard let tpl = RuleTemplate.allCases.first(where: { $0.title == title }) else { return }
                        model.addRule(tpl, targets: tpl.takesTargets ? ["person"] : [], count: tpl.takesCount ? 1 : nil)
                    }
                }
            }
            if !model.problems.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(model.problems.prefix(4), id: \.self) { p in Text("● " + p).wbFont(11.5).foregroundStyle(t.needsText.color) }
                }
            }
            if let m = model.message { Text(m).wbFont(12).foregroundStyle((model.messageIsError ? t.needsText : t.accentText).color).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button { model.save() } label: {
                    Text("Save type").wbFont(12.5, .semibold).foregroundStyle(t.runBarInk.color)
                        .padding(.horizontal, 14).padding(.vertical, 6).background(t.accent.color, in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain).disabled(snapshot || model.readOnly || !model.problems.isEmpty)
                .accessibilityIdentifier("typeEditor.save")
                if model.readOnly { Text("read-only project: copy it to declare types").wbFont(11.5).foregroundStyle(t.text3.color) }
                Spacer()
                if model.editing != nil && !snapshot { Button("New type") { model.new() }.buttonStyle(.plain).foregroundStyle(t.accentText.color) }
            }
        }
    }

    private func ports(_ title: String, _ rows: Binding<[PortRow]>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).wbFont(10.5, .semibold).foregroundStyle(t.text3.color)
            ForEach(rows) { $row in
                HStack(spacing: 8) {
                    Group {
                        if snapshot { Text(row.name).frame(width: 150, alignment: .leading) } else { TextField("port", text: $row.name).textFieldStyle(.plain).frame(width: 150) }
                    }
                    .wbFont(12.5, mono: true).foregroundStyle(t.text.color)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(t.control.color, in: RoundedRectangle(cornerRadius: 7))
                    Text("carries").wbFont(11.5).foregroundStyle(t.text3.color)
                    if snapshot { PillChip(text: row.type, mono: true) }
                    else {
                        Picker("", selection: $row.type) { ForEach(model.portTypeChoices, id: \.self) { Text($0).tag($0) } }
                            .labelsHidden().frame(width: 150)
                    }
                    if model.types.portTypes.contains(where: { $0.id == row.type }) {
                        Text("project").wbFont(10).foregroundStyle(t.accentText.color)
                    }
                    Spacer()
                }
            }
            if !snapshot {
                Button("+ port") { rows.wrappedValue.append(PortRow(name: "", type: "document")) }.buttonStyle(.plain).wbFont(12).foregroundStyle(t.accentText.color)
            }
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("Preview", "The block the palette adds, with its typed ports.")
            let b = model.previewBlock
            HStack(alignment: .center, spacing: 14) {
                BlockFace(block: b, ghost: false, state: .normal, zoom: 1).frame(width: CanvasMetrics.blockWidth(b.kind), height: CanvasMetrics.blockHeight)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(b.ports.inputs, id: \.name) { p in Text("in  \(p.name): \(p.type.rawValue)").wbFont(11.5, mono: true).foregroundStyle(t.text2.color) }
                    ForEach(b.ports.outputs, id: \.name) { p in Text("out \(p.name): \(p.type.rawValue)").wbFont(11.5, mono: true).foregroundStyle(t.text2.color) }
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
            (Text("Rule: ").bold() + Text(model.draft.ruleLine)).wbFont(12.5).foregroundStyle(t.text.color)
            Text("Runs as canvas check T:\(model.draft.id.isEmpty ? "<id>" : model.draft.id), beside R0–C17.").wbFont(11.5).foregroundStyle(t.text3.color)
        }
    }

    private func portAction(_ title: String, id: String, destructive: Bool = false, _ action: @escaping () -> Void) -> some View {
        let label = Text(title).wbFont(11.5, .semibold).foregroundStyle((destructive ? t.needsText : t.accentText).color)
        return Group {
            if snapshot { label } else { Button(action: action) { label }.buttonStyle(.plain).accessibilityLabel("\(title) port type").accessibilityIdentifier(id) }
        }
    }

    private var yourTypes: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("Your types", "In the Designer's palette under Your types.")
            if model.types.agentTypes.isEmpty { Text("None yet.").wbFont(12).foregroundStyle(t.text2.color) }
            ForEach(model.types.agentTypes) { a in
                let row = HStack(spacing: 10) {
                    BlockShape(kind: a.kind).fill(t.block(a.kind).fill.color).overlay(BlockShape(kind: a.kind).stroke(t.block(a.kind).border.color, lineWidth: 1)).frame(width: 30, height: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(a.name).wbFont(13, .semibold).foregroundStyle(t.text.color)
                        Text("\(a.takes.map(\.decl.type.rawValue).joined(separator: ", ")) → \(a.gives.map(\.decl.type.rawValue).joined(separator: ", ")) · \(a.ruleLine)")
                            .wbFont(11).foregroundStyle(t.text2.color).lineLimit(2)
                    }
                    Spacer()
                }
                .padding(10).background((model.editing == a.id ? t.accent.color.opacity(0.08) : t.surface.color), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(t.separator.color, lineWidth: 1))
                if snapshot { row } else { Button { model.edit(a.id) } label: { row }.buttonStyle(.plain) }
            }
        }
    }

    private var portTypes: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("Port types", "What a port carries. A project's own types join the built-in ones.")
            ForEach(model.types.portTypes) { p in
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.id).wbFont(12.5, .semibold, mono: true).foregroundStyle(t.text.color)
                        Text(p.carries).wbFont(11.5).foregroundStyle(t.text2.color)
                        if !p.widensTo.isEmpty {
                            Text("also feeds " + p.widensTo.joined(separator: ", ")).wbFont(11, mono: true).foregroundStyle(t.text3.color)
                        }
                        let used = model.usesOfPortType(p.id)
                        Text(used.isEmpty ? "not used yet" : "used by \(used.count): \(used.prefix(2).joined(separator: ", "))\(used.count > 2 ? " …" : "")")
                            .wbFont(10.5).foregroundStyle(t.text3.color).lineLimit(2)
                    }
                    Spacer()
                    // LAB-2799: edit and delete (delete refused while in use; the reason shows under the form).
                    portAction("Edit", id: "portEdit.\(p.id)") { model.editPortType(p.id) }
                    portAction("Delete", id: "portDelete.\(p.id)", destructive: true) { model.deletePortType(p.id) }
                }
                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                .background((model.editingPort == p.id ? t.accent.color.opacity(0.08) : t.surface.color), in: RoundedRectangle(cornerRadius: 9))
            }
            field(model.editingPort == nil ? "NEW PORT TYPE" : "PORT TYPE (EDITING \(model.editingPort!.uppercased()))", $model.newPortId, mono: true, id: "portId")
            field("IT CARRIES", $model.newPortCarries, id: "portCarries")
            field("ALSO FEEDS (PORT TYPES, COMMA-SEPARATED)", $model.newPortWidens, mono: true, id: "portWidens")
            if !snapshot {
                HStack(spacing: 14) {
                    Button(model.editingPort == nil ? "Add port type" : "Change port type") { model.addPortType() }
                        .buttonStyle(.plain).wbFont(12.5, .semibold).foregroundStyle(t.accentText.color)
                    if model.editingPort != nil {
                        Button("Cancel") { model.cancelPortEdit() }.buttonStyle(.plain).wbFont(12.5).foregroundStyle(t.text2.color)
                    }
                    Button("Save port types") { model.savePortTypes() }.buttonStyle(.plain).wbFont(12.5, .semibold).foregroundStyle(t.accentText.color)
                }
            }
            Divider()
            Text("BUILT IN").wbFont(10.5, .semibold).foregroundStyle(t.text3.color)
            Text(PortType.registry.keys.map(\.rawValue).filter { !["any", "answer", "untyped"].contains($0) }.sorted().joined(separator: " · "))
                .wbFont(11, mono: true).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Chips that wrap onto as many lines as they need.
struct WrapChips<Chip: View>: View {
    let items: [String]
    let chip: (String) -> Chip
    var body: some View {
        WrapRowLayout(spacing: 6) { ForEach(items, id: \.self) { chip($0) } }
    }
}

struct WrapRowLayout: Layout {
    var spacing: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 500
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for s in subviews {
            let d = s.sizeThatFits(.unspecified)
            if x + d.width > w, x > 0 { x = 0; y += rowH + spacing; rowH = 0 }
            x += d.width + spacing; rowH = max(rowH, d.height)
        }
        return CGSize(width: w, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let d = s.sizeThatFits(.unspecified)
            if x + d.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(d))
            x += d.width + spacing; rowH = max(rowH, d.height)
        }
    }
}

/// Agents › Agent types: the project's own types and the editor, under the built-in gallery.
struct YourTypesSection: View {
    let project: String
    @State private var model: AgentTypeEditorModel?
    @Environment(\.wbTheme) private var t

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Your types").wbFont(17, .bold).foregroundStyle(t.text.color)
                Text("declared in this project's types.yaml; in the Designer's palette, their rules run as canvas checks").wbFont(12).foregroundStyle(t.text2.color)
            }
            if let m = model {
                AgentTypeEditorView(model: m, theme: t.isDark ? .midnight : .daylight)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
            }
        }
        .onAppear { if model == nil { model = AgentTypeEditorModel(project: project) } }
    }
}
