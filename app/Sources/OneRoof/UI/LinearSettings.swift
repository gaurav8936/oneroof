import AppKit
import SwiftUI
import OneRoofCore

/// LAB-2102 · Settings › Linear: connect (a key, kept readable only by you), test the connection, the recommended Linear
/// setup in plain words, and how One Roof maps it, with fields for the names that differ in your workspace (ticket
/// states, Type labels) and the teams Projects shows. One Roof ships no tracker data: Projects is empty until you connect.
struct LinearSettings: View {
    @ObservedObject var model: AppModel
    @State private var keyField = ""
    @State private var testing = false
    @State private var testLine: (text: String, ok: Bool)?
    @State private var draft = LinearMapping.standard
    @State private var loadedDraft = false
    @State private var saveLine: (text: String, ok: Bool)?
    @State private var checking = false
    @State private var problems: [String]?
    /// Where the key comes from, worked out off the main thread when the pane opens or a key is saved.
    @State private var keySource = ""
    // Additional Linear workspaces
    @State private var newWorkspaceName = ""
    @State private var newWorkspaceKey = ""
    @State private var newWorkspaceKeyPath = ""
    @State private var addWorkspaceError: String?
    @State private var workspaceTesting: Set<String> = []
    @State private var workspaceTestLines: [String: (text: String, ok: Bool)] = [:]

    private func readKeySource() {
        let hasKey = model.linear.hasKey
        DispatchQueue.global(qos: .utility).async {
            let s: String
            if let e = ProcessInfo.processInfo.environment["LINEAR_API_KEY"], !e.isEmpty { s = "from LINEAR_API_KEY in the environment" }
            else if FileManager.default.fileExists(atPath: LinearClient.keyPath) { s = "saved in \((LinearClient.keyPath as NSString).abbreviatingWithTildeInPath), readable only by you" }
            else if FileManager.default.fileExists(atPath: LegacyMigration.linearKeyPath) { s = "from an older key file" }
            else { s = hasKey ? "for this run only" : "" }
            DispatchQueue.main.async { keySource = s }
        }
    }

    var body: some View {
        Form {
            connect
            additionalWorkspaces
            recommended
            mapping
        }
        .formStyle(.grouped)
        .onAppear {
            if !loadedDraft { draft = model.linearMapping; loadedDraft = true }
            readKeySource()
            if model.hasAnyLinearKey && model.linearTeams.isEmpty { model.loadWorkstreams() }
        }
    }

    // MARK: Connect

    private var connect: some View {
        Section("Primary workspace") {
            LabeledContent("Status") {
                let wsName = model.linearWorkspaceNames[LinearWorkspaceStore.primaryId]
                let prefix = model.linear.hasKey ? ("Connected" + (wsName.map { " (\($0))" } ?? "")) : "Not connected"
                Text(model.linear.hasKey ? prefix + (keySource.isEmpty ? "" : " · " + keySource) : "Not connected")
                    .foregroundStyle(model.linear.hasKey ? Color.primary : Color.secondary)
                    .textSelection(.enabled)
            }
            HStack {
                SecureField("Linear API key", text: $keyField, prompt: Text(model.linear.hasKey ? "paste a new key to replace it" : "lin_api_…"))
                    .accessibilityLabel("Linear API key")
                Button("Save key") { saveKey() }.disabled(keyField.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || testing)
            }
            Text("Make a personal API key in Linear › Settings › Security & access. One Roof keeps it in a file only you can read (the same place Setup saves it); LINEAR_API_KEY in the environment wins over the file.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Test connection") { test() }.disabled(!model.linear.hasKey || testing)
                if testing { ProgressView().controlSize(.small) }
                if let l = testLine {
                    Text(l.text).font(.caption).foregroundStyle(l.ok ? Color.secondary : Color.red).fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            Text("One Roof never ships anyone's tracker data: Projects stays empty until you connect your own Linear, and reads it live (every few minutes while Projects is open).")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Additional workspaces

    private var additionalWorkspaces: some View {
        Section("Additional workspaces") {
            Text("Connect extra Linear workspaces (for example, a work workspace alongside your personal one). Their teams and projects appear together in Projects and New Session, with a workspace filter.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            ForEach(model.linearWorkspaces) { ws in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Toggle(isOn: Binding(get: { ws.enabled }, set: { on in
                            var copy = ws; copy.enabled = on
                            try? model.updateLinearWorkspace(copy)
                        })) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(model.linearWorkspaceNames[ws.id] ?? ws.name).font(.body.weight(.medium))
                                Text((ws.keyPath as NSString).abbreviatingWithTildeInPath)
                                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                        }
                        Spacer()
                        if workspaceTesting.contains(ws.id) {
                            ProgressView().controlSize(.small)
                        } else {
                            Button("Test") { testWorkspace(ws) }
                                .disabled(!ws.enabled)
                        }
                        Button("Remove", role: .destructive) { removeWorkspace(ws) }
                    }
                    if let line = workspaceTestLines[ws.id] {
                        Text(line.text).font(.caption).foregroundStyle(line.ok ? Color.secondary : Color.red)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }
                .padding(.vertical, 2)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Add a workspace").font(.callout.weight(.semibold))
                TextField("Workspace name (optional — detected from Linear)", text: $newWorkspaceName)
                    .textFieldStyle(.roundedBorder)
                SecureField("Linear API key (lin_api_…)", text: $newWorkspaceKey)
                    .textFieldStyle(.roundedBorder)
                HStack(spacing: 8) {
                    TextField("Or existing key file path (~/.config/…)", text: $newWorkspaceKeyPath)
                        .textFieldStyle(.roundedBorder)
                    Button("Choose file…") { chooseKeyFile() }
                }
                HStack(spacing: 10) {
                    Button("Add & test workspace") { addWorkspace() }
                        .disabled(newWorkspaceKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  && newWorkspaceKeyPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let err = addWorkspaceError {
                        Text(err).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text("Saved in \((LinearWorkspaceStore.configPath as NSString).abbreviatingWithTildeInPath) (mode 0600). Pasted keys are stored under ~/.config/oneroof/linear-workspaces/; existing key files are read in place and never copied.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 4)
        }
    }

    // MARK: Recommended setup

    private var recommended: some View {
        Section("Recommended setup") {
            ForEach(LinearSetupGuide.recommended, id: \.0) { row in
                LabeledContent(row.0) {
                    Text(row.1).font(.callout).multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: Mapping

    private var mapping: some View {
        let multiWs = model.connectedLinearWorkspaces.count > 1
        return Group {
            Section("Ticket statuses · your names") {
                Text("One Roof moves tickets between these six. If a state is called something else in your teams, type its name; leave it as is when it matches.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ForEach(LinearMapping.canonicalStates, id: \.self) { c in
                    LabeledContent(c) {
                        TextField(c, text: Binding(get: { draft.stateName(c) }, set: { draft.setState(c, to: $0) }), prompt: Text(c))
                            .labelsHidden().textFieldStyle(.roundedBorder).frame(maxWidth: 220)
                            .accessibilityLabel("Your name for the \(c) state")
                    }
                }
            }
            Section("Type labels · your names") {
                Text("Each ticket carries one Type label. One Roof reads these names (and the standard ones) and puts yours on new items.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ForEach(LinearMapping.typeKinds) { k in
                    LabeledContent(k.labelNames.first ?? k.rawValue) {
                        TextField(k.labelNames.first ?? k.rawValue, text: Binding(get: { draft.labelName(k) }, set: { draft.setLabel(k, to: $0) }),
                                  prompt: Text(k.labelNames.first ?? k.rawValue))
                            .labelsHidden().textFieldStyle(.roundedBorder).frame(maxWidth: 220)
                            .accessibilityLabel("Your label for \(k.rawValue) tickets")
                    }
                }
            }
            Section("Teams on Projects") {
                if model.linearTeams.isEmpty {
                    Text(model.hasAnyLinearKey ? "Reading your teams from Linear…" : "Connect Linear to list your teams.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(model.linearTeams) { team in
                        let scopeKey = team.scopedKey
                        Toggle(isOn: Binding(get: { !draft.isTeamHidden(team.key, workspaceId: team.workspaceId) },
                                             set: { draft.setTeam(scopeKey, shown: $0) })) {
                            HStack(spacing: 6) {
                                Text(team.key).font(.system(.body, design: .monospaced))
                                + Text(team.name != team.key ? "  " + team.name : "")
                                if multiWs && !team.workspaceName.isEmpty {
                                    Text(team.workspaceName).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .accessibilityLabel("Show team \(team.key) \(team.name) on Projects")
                    }
                }
            }
            Section {
                HStack(spacing: 10) {
                    Button("Save mapping") { save() }.disabled(draft == model.linearMapping)
                    Button("Use the recommended names") { draft = .standard }.disabled(draft.isStandard)
                    Spacer()
                    Button("Check against Linear") { check() }.disabled(!model.hasAnyLinearKey || model.linearTeams.isEmpty || checking)
                    if checking { ProgressView().controlSize(.small) }
                }
                if let l = saveLine { Text(l.text).font(.caption).foregroundStyle(l.ok ? Color.secondary : Color.red) }
                if let p = problems {
                    if p.isEmpty {
                        Text("Every team has each state and Type label this mapping names.").font(.caption).foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(p.prefix(40), id: \.self) { Text($0).font(.caption) }
                            if p.count > 40 { Text("and \(p.count - 40) more").font(.caption).foregroundStyle(.secondary) }
                        }
                        .textSelection(.enabled)
                    }
                }
                Text("Saved in \((LinearMapping.path as NSString).abbreviatingWithTildeInPath), next to the key; never part of the app.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Actions (network off the main thread)

    private func saveKey() {
        let key = keyField.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        if SelfTest.isActive {
            model.linear = LinearClient(key: key, mapping: model.linearMapping)   // a self-test never writes the key file
        } else {
            do { try LinearClient.saveKey(key); model.reconnectLinear() }
            catch { testLine = ("Could not save the key: \(error)", false); return }
        }
        keyField = ""
        readKeySource()
        test()
    }

    private func test() {
        testing = true; testLine = nil
        let c = model.linear
        DispatchQueue.global(qos: .userInitiated).async {
            let line: (String, Bool)
            var orgName: String?
            do {
                let r = try c.testConnection()
                orgName = r.workspace
                line = ("Connected as \(r.user) · workspace \(r.workspace) · \(r.teams) team\(r.teams == 1 ? "" : "s")", true)
            } catch { line = ("\(error)", false) }
            DispatchQueue.main.async {
                testing = false; testLine = line
                if let orgName, !orgName.isEmpty { model.linearWorkspaceNames[LinearWorkspaceStore.primaryId] = orgName }
                if line.1 { model.loadWorkstreams(force: true) }
            }
        }
    }

    private func chooseKeyFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose a file containing your Linear API key"
        if panel.runModal() == .OK, let url = panel.url {
            newWorkspaceKeyPath = (url.path as NSString).abbreviatingWithTildeInPath
        }
    }

    private func addWorkspace() {
        addWorkspaceError = nil
        let name = newWorkspaceName.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = newWorkspaceKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = newWorkspaceKeyPath.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let cfg = try model.addLinearWorkspace(name: name, apiKey: key.isEmpty ? nil : key, existingKeyPath: path.isEmpty ? nil : path)
            newWorkspaceName = ""; newWorkspaceKey = ""; newWorkspaceKeyPath = ""
            testWorkspace(cfg, updateNameIfDefault: name.isEmpty)
        } catch {
            addWorkspaceError = "\(error)"
        }
    }

    private func testWorkspace(_ ws: LinearWorkspaceConfig, updateNameIfDefault: Bool = false) {
        workspaceTesting.insert(ws.id)
        workspaceTestLines[ws.id] = nil
        let c = model.linearClient(forWorkspace: ws.id)
        DispatchQueue.global(qos: .userInitiated).async {
            let line: (String, Bool)
            var orgName: String?
            do {
                let r = try c.testConnection()
                orgName = r.workspace
                line = ("Connected as \(r.user) · workspace \(r.workspace) · \(r.teams) team\(r.teams == 1 ? "" : "s")", true)
            } catch {
                line = ("\(error)", false)
            }
            DispatchQueue.main.async {
                workspaceTesting.remove(ws.id)
                workspaceTestLines[ws.id] = line
                if let orgName, !orgName.isEmpty {
                    model.linearWorkspaceNames[ws.id] = orgName
                    if updateNameIfDefault, var current = model.linearWorkspaces.first(where: { $0.id == ws.id }), current.name == "Linear workspace" {
                        current.name = orgName
                        try? model.updateLinearWorkspace(current)
                    }
                }
                if line.1 { model.loadWorkstreams(force: true) }
            }
        }
    }

    private func removeWorkspace(_ ws: LinearWorkspaceConfig) {
        workspaceTestLines.removeValue(forKey: ws.id)
        try? model.removeLinearWorkspace(id: ws.id)
    }

    private func save() {
        do { try model.applyLinearMapping(draft); saveLine = ("Saved. Projects reads Linear again with these names.", true) }
        catch { saveLine = ("Could not save: \(error)", false) }
    }

    private func check() {
        checking = true; problems = nil
        let teamsToCheck = Array(model.linearTeams.prefix(30))
        let clientsByWs: [String: LinearClient] = Dictionary(uniqueKeysWithValues: model.allLinearClients.map { ($0.workspaceId, $0.with(mapping: draft)) })
        let fallback = model.linear.with(mapping: draft)
        DispatchQueue.global(qos: .userInitiated).async {
            var out: [String] = []
            for tm in teamsToCheck {
                let c = clientsByWs[tm.workspaceId] ?? fallback
                do {
                    let t = try c.team(key: tm.key)
                    out += draft.problems(teamKey: tm.key, states: t.states, labels: Array(t.labels.keys))
                } catch { out.append("\(tm.key): \(error)") }
            }
            DispatchQueue.main.async { checking = false; problems = out }
        }
    }
}
