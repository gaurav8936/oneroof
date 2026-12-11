import SwiftUI
import OneRoofCore

// LAB-3019 · Ship › Targets: the targets `roof ship` knows, each with the version it runs, its health and its rollouts.
// Small on purpose: the CLI is the contract (deploy, rollback, status); this view reads its state and says which command
// to run. Refresh re-reads the files; it never calls the target.

public struct ShipTargetsView: View {
    let theme: ThemeName
    let project: String
    @State private var rows: [ShipTargetRow]
    let home: String

    public init(project: String, theme: ThemeName = .daylight, home: String = ShipTargets.home()) {
        self.project = project; self.theme = theme; self.home = home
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
                ForEach(rows) { r in card(r, project: name).environment(\.wbTheme, t) }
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

    private func card(_ r: ShipTargetRow, project: String) -> some View {
        ShipTargetCard(row: r, servesProject: r.serves.contains(project))
    }
}

struct ShipTargetCard: View {
    let row: ShipTargetRow
    let servesProject: Bool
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
}
