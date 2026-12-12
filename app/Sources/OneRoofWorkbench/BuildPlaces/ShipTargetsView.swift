import AppKit
import SwiftUI
import OneRoofCore

// LAB-3019 · Ship › Targets: the targets `roof ship` knows, each with the version it runs, its health and its rollouts.
// Small on purpose: the CLI is the contract (deploy, rollback, status); this view reads its state and says which command
// to run. Refresh re-reads the files; it never calls the target. LAB-3082: an http-upload target lists its workspaces,
// each with "Publish here", which runs `roof ship deploy <project> --target <id> --workspace <name>` through `publish`
// (the app opens a terminal for it, so the owner sees the output); without `publish` it copies the command.

public struct ShipTargetsView: View {
    let theme: ThemeName
    let project: String
    @State private var rows: [ShipTargetRow]
    let home: String
    /// Runs a command for the owner to watch: (command, title). Nil copies the command instead.
    let publish: ((String, String) -> Void)?

    public init(project: String, theme: ThemeName = .daylight, home: String = ShipTargets.home(),
                publish: ((String, String) -> Void)? = nil) {
        self.project = project; self.theme = theme; self.home = home; self.publish = publish
        _rows = State(initialValue: ShipTargets.load(home: home))
    }

    public var body: some View {
        let t = theme.tokens
        let name = (project as NSString).lastPathComponent
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("TARGETS").wbFont(11, .bold).foregroundStyle(t.text2.color)
                    Spacer()
                    Button("Refresh") { rows = ShipTargets.load(home: home) }
                        .buttonStyle(.plain).wbFont(12, .semibold).foregroundStyle(t.text.color)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separator.color, lineWidth: 1))
                        .accessibilityIdentifier("ship.targets.refresh")
                }
                if rows.isEmpty {
                    BuildPlaceNote(tone: .caution, title: "No targets yet",
                                   text: "A target is a kind One Roof knows (gitops-argo: package → PR → merge → ship command → health) plus an adapter config that lives with the system it deploys to. Register one: roof ship targets add <target.yaml>.")
                }
                ForEach(rows) { r in card(r, project: name, path: project).environment(\.wbTheme, t) }
                Text("Deploy: roof ship deploy \(name) [--dry-run] · roll back: roof ship rollback · read health: roof ship status")
                    .wbFont(12, mono: true).foregroundStyle(t.text2.color).textSelection(.enabled)
            }
            .padding(18)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(t.window.color)
        .environment(\.wbTheme, t)
        .environment(\.colorScheme, t.isDark ? .dark : .light)
    }

    private func card(_ r: ShipTargetRow, project: String, path: String) -> some View {
        ShipTargetCard(row: r, servesProject: r.serves.contains(project), publishTo: { ws in
            run(ShipTargets.deployCommand(project: path, target: r.id, workspace: ws), "Ship \(project) → \(ws)")
        }, runCommand: { cmd, title in run(cmd, title) })
    }

    /// Run a command in a terminal the owner sees, or copy it when the app gave no runner.
    private func run(_ cmd: String, _ title: String) {
        if let publish { publish(cmd, title) } else {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(cmd, forType: .string)
        }
    }
}

struct ShipTargetCard: View {
    let row: ShipTargetRow
    let servesProject: Bool
    var publishTo: ((String) -> Void)? = nil
    /// LAB-3096 · runs a `roof ship atlas …` command for the Atlas admin: (command, title).
    var runCommand: ((String, String) -> Void)? = nil
    @Environment(\.wbTheme) private var t

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(row.title).wbFont(15, .semibold).foregroundStyle(t.text.color)
                Text(row.id).wbFont(11.5, mono: true).foregroundStyle(t.text2.color)
                Spacer()
                TrialsPill(text: row.healthWord, kind: row.healthy == nil ? .neutral : row.healthy! ? .pass : .fail)
            }
            BuildInspectorRow(key: "Kind", value: row.kind, mono: true)
            BuildInspectorRow(key: "Serves", value: row.serves.joined(separator: ", ") + (servesProject ? " · this project" : ""))
            BuildInspectorRow(key: "Version", value: row.version.map { "\($0) · \(String((row.hash ?? "").prefix(19)))" } ?? "—", mono: true)
            BuildInspectorRow(key: "Revision", value: row.revision.map { String($0.prefix(7)) } ?? "—", mono: true)
            if !row.playbooks.isEmpty { BuildInspectorRow(key: "Playbooks", value: row.playbooks.joined(separator: ", "), mono: true) }
            BuildInspectorRow(key: "Health", value: (row.healthDetail ?? "not read yet") + (row.healthReadAt.map { " · read \($0)" } ?? ""))
            BuildInspectorRow(key: "Last rollout", value: row.lastRollout.map { "\($0.line) · \($0.at)" } ?? "none")
            if row.kind == "http-upload" && row.space == nil { workspaces }
            if row.kind == "http-upload" && row.space != nil { AtlasAdminPanel(row: row, run: runCommand) }
            if row.rollouts.count > 1 {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(row.rollouts.prefix(6)) { r in
                        Text("\(r.id)  \(r.line)").wbFont(11.5, mono: true).foregroundStyle(t.text2.color).lineLimit(1).truncationMode(.middle)
                    }
                }.padding(.top, 2)
            }
            Text(row.config).wbFont(11, mono: true).foregroundStyle(t.text2.color).lineLimit(1).truncationMode(.head).textSelection(.enabled)
        }
        .padding(14)
        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Target \(row.title), \(row.healthWord), version \(row.version ?? "unknown")")
        .accessibilityIdentifier("ship.target.\(row.id)")
    }

    /// LAB-3082 · an http-upload target's workspaces: name, what runs there, revision, and "Publish here".
    @ViewBuilder private var workspaces: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("WORKSPACES").wbFont(10.5, .bold).foregroundStyle(t.text2.color)
            if let e = row.workspacesError {
                Text(e).wbFont(11.5).foregroundStyle(t.text2.color).lineLimit(2)
            } else if row.workspaces.isEmpty {
                Text("none read yet · roof ship workspaces --target \(row.id)").wbFont(11.5, mono: true).foregroundStyle(t.text2.color)
            }
            ForEach(row.workspaces) { w in
                HStack(spacing: 8) {
                    Text(w.name + (w.name == row.workspace ? " · default" : "")).wbFont(12, .semibold, mono: true).foregroundStyle(t.text.color)
                    Text(w.running + " · \(w.versions) version\(w.versions == 1 ? "" : "s")").wbFont(11.5, mono: true)
                        .foregroundStyle(t.text2.color).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if servesProject, let publishTo {
                        Button("Publish here") { publishTo(w.name) }
                            .buttonStyle(.plain).wbFont(11.5, .semibold).foregroundStyle(t.text.color)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separator.color, lineWidth: 1))
                            .accessibilityLabel("Publish this project to workspace \(w.name)")
                            .accessibilityIdentifier("ship.target.\(row.id).publish.\(w.name)")
                    }
                }
                .accessibilityElement(children: .contain)
            }
        }.padding(.top, 2)
    }
}

/// LAB-3096 · the Atlas admin on an http-upload target with `space:`: pick a workspace → pick a deployment target (or
/// name a new one) → pick a lab template → Deploy. Each action runs `roof ship atlas …` in a terminal the owner sees;
/// "Read from Atlas" refreshes what this panel shows (the CLI caches it in the target's state, then Refresh re-reads).
struct AtlasAdminPanel: View {
    let row: ShipTargetRow
    var run: ((String, String) -> Void)?
    @Environment(\.wbTheme) private var t
    @State private var space = ""
    @State private var target = ""
    @State private var newTitle = ""
    @State private var template = ""
    @State private var newSpace = ""
    private static let newTarget = "+ new"

    private var atlas: AtlasView { row.atlas ?? AtlasView() }
    private var spaceRow: AtlasSpaceRow? { atlas.spaces.first { $0.name == space } }
    private var creating: Bool { target == Self.newTarget || (spaceRow?.targets.isEmpty ?? true) }
    private var targetName: String? { creating ? ShipTargets.slug(newTitle) : (target.isEmpty ? nil : target) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("ATLAS ADMIN · WORKSPACES → TARGETS → LAB").wbFont(10.5, .bold).foregroundStyle(t.text2.color)
                Spacer()
                button("Read from Atlas", id: "read") { run?(ShipTargets.atlasCommand(target: row.id, ["list"]), "Atlas · read workspaces") }
            }
            if let e = atlas.error { Text(e).wbFont(11.5).foregroundStyle(t.text2.color).lineLimit(2) }
            if row.atlas == nil { Text("not read yet: Read from Atlas, then Refresh").wbFont(11.5).foregroundStyle(t.text2.color) }
            ForEach(atlas.spaces) { s in
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.title + "  ·  " + s.name + (s.name == row.space ? " · default" : "")).wbFont(12, .semibold).foregroundStyle(t.text.color)
                    ForEach(s.targets) { tg in
                        HStack(spacing: 8) {
                            Circle().fill(tg.version == nil ? t.separator.color : Color.green).frame(width: 7, height: 7)
                            Text(tg.name).wbFont(11.5, .semibold, mono: true).foregroundStyle(t.text.color)
                            Text(tg.running).wbFont(11.5, mono: true).foregroundStyle(t.text2.color).lineLimit(1).truncationMode(.middle)
                        }.padding(.leading, 10)
                    }
                    if s.targets.isEmpty { Text("no targets yet").wbFont(11.5).foregroundStyle(t.text2.color).padding(.leading, 10) }
                }
            }
            Divider().padding(.vertical, 2)
            HStack(spacing: 8) {
                Picker("Workspace", selection: $space) {
                    ForEach(atlas.spaces) { s in Text(s.title).tag(s.name) }
                }.frame(maxWidth: 200).accessibilityIdentifier("ship.atlas.space")
                Picker("Target", selection: $target) {
                    ForEach(spaceRow?.targets ?? []) { tg in Text(tg.title).tag(tg.name) }
                    Text("New target…").tag(Self.newTarget)
                }.frame(maxWidth: 200).accessibilityIdentifier("ship.atlas.target")
            }
            if creating {
                TextField("New target title (e.g. Sales East)", text: $newTitle).textFieldStyle(.roundedBorder).frame(maxWidth: 408)
                    .accessibilityIdentifier("ship.atlas.newTarget")
            }
            HStack(spacing: 8) {
                Picker("Lab template", selection: $template) {
                    ForEach(atlas.templates) { tp in Text(tp.title + (tp.version.map { " · \($0)" } ?? "")).tag(tp.id) }
                }.frame(maxWidth: 300).accessibilityIdentifier("ship.atlas.template")
                Spacer()
                button(creating ? "Create + deploy" : "Deploy", id: "deploy", primary: true, disabled: space.isEmpty || template.isEmpty || targetName == nil) {
                    guard let to = targetName else { return }
                    run?(ShipTargets.atlasDeployCommand(target: row.id, space: space, to: to, template: template,
                                                        create: creating, title: creating ? newTitle : nil),
                         "Atlas · \(template) → \(space)/\(to)")
                }
            }
            HStack(spacing: 8) {
                TextField("New workspace (e.g. Dev)", text: $newSpace).textFieldStyle(.roundedBorder).frame(maxWidth: 220)
                button("Create workspace", id: "newSpace", disabled: newSpace.trimmingCharacters(in: .whitespaces).isEmpty) {
                    run?(ShipTargets.atlasCommand(target: row.id, ["create-workspace", newSpace]), "Atlas · new workspace \(newSpace)")
                    newSpace = ""
                }
                Spacer()
                if atlas.admin { Text("admin: roof ship atlas push-template <project> --id <id>").wbFont(10.5, mono: true).foregroundStyle(t.text2.color) }
            }
            if let r = atlas.readAt { Text("read \(r)").wbFont(10.5, mono: true).foregroundStyle(t.text2.color) }
        }
        .padding(.top, 2)
        .onAppear(perform: pickDefaults)
        .onChange(of: row.atlas) { _, _ in pickDefaults() }
        .onChange(of: space) { _, _ in target = spaceRow?.targets.first?.name ?? Self.newTarget }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ship.atlas.\(row.id)")
    }

    private func pickDefaults() {
        if space.isEmpty || !atlas.spaces.contains(where: { $0.name == space }) {
            space = atlas.spaces.first { $0.name == row.space }?.name ?? atlas.spaces.first?.name ?? ""
        }
        if target.isEmpty { target = spaceRow?.targets.first?.name ?? Self.newTarget }
        if template.isEmpty || !atlas.templates.contains(where: { $0.id == template }) { template = atlas.templates.first?.id ?? "" }
    }

    private func button(_ title: String, id: String, primary: Bool = false, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain).wbFont(11.5, .semibold)
            .foregroundStyle(primary ? t.window.color : t.text.color)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(primary ? t.text.color : Color.clear, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separator.color, lineWidth: 1))
            .opacity(disabled ? 0.45 : 1).disabled(disabled || run == nil)
            .accessibilityIdentifier("ship.atlas.\(row.id).\(id)")
    }
}
