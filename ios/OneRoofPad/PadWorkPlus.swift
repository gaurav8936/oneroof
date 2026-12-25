import SwiftUI

// ONR-97 · Use Cases and Projects & Admin share the existing three columns.
struct PadUseCase: Decodable, Identifiable {
    let id, name, purpose, customer: String
    let archetypes: [String]
    let recipes, agents, evals: Int
    let readOnly: Bool
    var counts: String { "\(recipes) recipes · \(agents) agents · \(evals) evals" }
}

private struct CasePage: Decodable { let cases: [PadUseCase] }

struct PadWorkList: View {
    @Environment(AppModel.self) private var model
    @AppStorage("padToolsProject") private var active = ""
    @Binding var admin: Bool
    @Binding var selected: String?
    @Binding var cases: [PadUseCase]
    @State private var query = ""
    @State private var error: String?
    @State private var loaded = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("Use Cases", selection: $admin) {
                Text("Use Cases").tag(false)
                Text("Projects & Admin").tag(true)
            }.pickerStyle(.segmented).padding()
            if admin {
                PadProjectsList(selected: $selected)
            } else {
                List(selection: Binding<String?>(get: { active }, set: { if let id = $0 { active = id } })) {
                    if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    if !loaded { ProgressView() }
                    section(false, "Your use cases")
                    section(true, "Templates & reference")
                }
                .searchable(text: $query, prompt: "Filter use cases or templates")
                .navigationTitle("Use Cases").navigationBarTitleDisplayMode(.inline)
                .task { await load() }.refreshable { await load() }
            }
        }
    }

    private func section(_ reference: Bool, _ title: String) -> some View {
        let rows = cases.filter { $0.readOnly == reference && (query.isEmpty ||
            ($0.name + " " + $0.customer + " " + $0.purpose).localizedCaseInsensitiveContains(query)) }
        return Section("\(title) (\(rows.count))") {
            if loaded && rows.isEmpty {
                Text(query.isEmpty ? (reference ? "No templates found in the Mac app." :
                    "No custom use cases yet. Create or duplicate one on the Mac.") : "No matches.")
                    .foregroundStyle(.secondary)
            }
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 5) {
                    Text(row.name).font(.headline)
                    if active == row.id { Text("ACTIVE").font(.caption.bold()) }
                    Text(row.counts).font(.caption).foregroundStyle(.secondary)
                }.tag(row.id)
            }
        }
    }

    private func load() async {
        defer { loaded = true }
        guard let c = model.client else { error = "Connect to a Mac to see its use cases."; return }
        do {
            let page: CasePage = try await c.request("GET", "/api/usecases")
            cases = page.cases
            if !cases.contains(where: { $0.id == active }) {
                active = cases.first(where: { !$0.readOnly })?.id ?? cases.first?.id ?? ""
            }
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

struct PadPipeline: View {
    @Environment(\.padOpen) private var navigate
    @AppStorage("padToolsProject") private var active = ""
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @Environment(AppModel.self) private var model
    @AppStorage("padEmulatorProject") private var emulator = ""
    @Binding var cases: [PadUseCase]
    @State private var error: String?
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        if let row = cases.first(where: { $0.id == active }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let error { Text(error).foregroundStyle(.orange) }
                    Text(row.name).font(.largeTitle.bold())
                    Text(([row.readOnly ? "Reference" : "Custom", row.customer] + row.archetypes)
                        .filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline.bold()).foregroundStyle(look.accent)
                    if !row.purpose.isEmpty { Text(row.purpose) }
                    Text(row.counts).foregroundStyle(look.text2)
                    Text("BUILD & RUN PIPELINE").font(.caption.bold())
                    ForEach([PadPlace.Group.build, .run], id: \.rawValue) { group in
                        Text(group.rawValue).font(.caption).foregroundStyle(look.text2)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150))]) {
                            ForEach(group.places + (group == .run ? [.emulator, .trials] : [])) { place in
                                Button { if place == .emulator { emulator = active }; navigate.open(place) } label: {
                                    Label(place.title, systemImage: place.symbol).font(.headline)
                                        .frame(maxWidth: .infinity, alignment: .leading).padding()
                                        .background(look.surface, in: RoundedRectangle(cornerRadius: 12))
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }.padding(24)
            }.background(look.window)
            .refreshable {
                guard let c = model.client else { return }
                do {
                    let page: CasePage = try await c.request("GET", "/api/usecases")
                    cases = page.cases
                    error = nil
                } catch { self.error = error.localizedDescription }
            }
        } else {
            ContentUnavailableView("Pick a use case", systemImage: "square.grid.2x2",
                                   description: Text("Pull down in Use Cases to refresh the Mac’s folders."))
        }
    }
}

enum PadGrouping: String, CaseIterable {
    case status = "Status", repo = "Repo", project = "Project", agent = "Agent", account = "Account", folder = "Folder"

    func sections(_ rows: [RemoteSession]) -> [(String, [RemoteSession])] {
        if self == .status { return SessionsView.sections(rows) }
        let groups = Dictionary(grouping: rows) { s -> String in
            switch self {
            case .repo: return ((s.repo?.nilIfEmpty ?? s.cwd) as NSString).lastPathComponent.nilIfEmpty ?? "No repo"
            case .project: return s.workstream?.nilIfEmpty ?? "No project"
            case .agent: return s.agent?.nilIfEmpty ?? "Terminal"
            case .account: return s.seat?.nilIfEmpty ?? "No account"
            default: return s.cwd.nilIfEmpty ?? "No folder"
            }
        }
        return groups.keys.sorted().map { ($0, groups[$0] ?? []) }
    }
}

// ONR-97 · Launch only native CLI seats. HostedRuntime belongs to the Mac app.
struct SeatOptions: Decodable {
    let seats: [Seat]
    let hosted: [HostedChoice]?
}

struct HostedChoice: Decodable {
    let name, provider: String
    let hasKey: Bool
    let models: [String]
}

enum SessionTrack: String, CaseIterable {
    case auto = "Auto (Best Fit)", closed = "Closed-Weight", open = "Open-Weight"
}

struct SessionModels: View {
    @Binding var track: SessionTrack
    @Binding var modelName: String
    @Binding var family: String
    let hosted: [HostedChoice]
    private var families: [String] { Set(hosted.flatMap(\.models) + ["Kimi K2.7 Code"]).sorted() }
    let seat: Seat?

    var body: some View {
        Section("Model") {
            Picker("Track", selection: $track) {
                ForEach(SessionTrack.allCases, id: \.self) { Text($0.rawValue) }
            }
            if track == .open {
                Picker("Model family", selection: $family) {
                    ForEach(families, id: \.self) { Text($0) }
                }
                if family == "Kimi K2.7 Code" { Text("Kimi Code subscription · Start with a Kimi seat below.") }
                Text("On the Mac · Hosted routes require Hosted Runtime. Add keys in Settings › Seats & accounts or Evals › Setup.")
                ForEach(hosted.indices, id: \.self) { index in
                    let c = hosted[index]
                    if c.models.contains(family) {
                        LabeledContent(c.name + " · " + c.provider, value: c.hasKey ? "Key present" : "Missing key")
                            .foregroundStyle(c.hasKey ? Color.secondary : Color.orange)
                    }
                }
            } else if track == .closed, let seat, ["claude", "codex", "gemini", "kimi"].contains(seat.agent) {
                TextField("CLI default", text: $modelName).autocorrectionDisabled().textInputAutocapitalization(.never)
                if seat.agent == "claude" {
                    Menu("Suggested models") {
                        ForEach(["opus", "sonnet", "haiku"], id: \.self) { m in Button(m) { modelName = m } }
                    }
                }
            } else if track == .auto {
                Text("Prefers signed-in seats with lower recorded usage. You can pick another seat.").font(.caption)
            }
        }
    }
}

extension Seat {
    var fitRank: Int {
        (signedIn == true ? 0 : signedIn == nil ? 200 : 400) + (usage ?? 101)
    }
    var accessNote: String {
        [signedIn.map { $0 ? "Signed in" : "Not signed in" }, usage.map { "\($0)% used" }]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

extension RoadTeam {
    func selection(_ code: String) -> String { (workspace ?? "primary") + "|" + code }
    var suffix: String { workspaceName.map { " (\($0))" } ?? "" }
}

struct SessionSeatPicker: View {
    let seats: [Seat]
    @Binding var seat: Seat?
    @Binding var agent: String
    @Binding var lastSeat: String

    var body: some View {
        Section("Seat") {
            if seats.isEmpty {
                Picker("Agent", selection: $agent) {
                    Text("Claude").tag("claude")
                    Text("Codex").tag("codex")
                }.pickerStyle(.segmented)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 112))]) {
                    ForEach(seats) { s in
                        Button { seat = s; lastSeat = s.id } label: {
                            VStack(spacing: 4) {
                                SeatBadgeView(badge: s.badge, size: 34)
                                Text(s.label).font(.caption.weight(.medium))
                                if !s.accessNote.isEmpty { Text(s.accessNote).font(.caption2) }
                                if !s.permission.isEmpty { Text(s.permission).font(.caption2).foregroundStyle(.secondary) }
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 10)
                                .fill(seat == s ? Color.accentColor.opacity(0.15) : Color(.tertiarySystemFill)))
                            .overlay(RoundedRectangle(cornerRadius: 10)
                                .stroke(seat == s ? Color.accentColor : .clear, lineWidth: 2))
                        }.buttonStyle(.plain).accessibilityLabel(s.label + " " + s.accessNote)
                    }
                }
                if seat?.signedIn == false {
                    Text("Not signed in. Sign in to this seat on the Mac.").foregroundStyle(.orange)
                }
            }
        }
    }
}

struct IssueMatches<Content: View>: View {
    let issues: [Ticket]
    let content: (Ticket) -> Content
    @State private var workspace = ""
    private var spaces: [String] { Set(issues.compactMap(\.workspace)).sorted() }

    var body: some View {
        if spaces.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach([""] + spaces, id: \.self) { id in
                        Button(id.isEmpty ? "All" : issues.first { $0.workspace == id }?.workspaceName ?? id) {
                            workspace = id
                        }.buttonStyle(.bordered).tint(workspace == id ? Color.accentColor : Color.secondary)
                    }
                }
            }
        }
        ForEach(issues.filter { !spaces.contains(workspace) || $0.workspace == workspace }, content: content)
    }
}
