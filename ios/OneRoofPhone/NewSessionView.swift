import PhotosUI
import SwiftUI

/// Start a session on the Mac: which seat, which folder, and (optionally) the first message. The seats are the Mac's
/// own New session cards (LAB-2516: Claude1, Claude2, Codex, Kimi, Gemini, Antigravity …, from bridge 0.4.0), each
/// launched on its account exactly as the Mac does. From the Terminals tab it starts a terminal.
struct NewSessionView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var terminal = false
    /// LAB-2867 (iPad Projects): start from this issue (▷ on a ticket), as the Mac's "plan a session from a ticket".
    var startIssue: Ticket? = nil
    /// LAB-2875 (iPad Learn): start with these words in the prompt ("Use in a session" on a card).
    var startPrompt: String? = nil
    let onStart: (RemoteSession) -> Void

    @AppStorage("lastSeat") private var lastSeat = "Claude1"
    // ONR-97 · shared iPad and phone sheet
    @State private var track = SessionTrack.auto
    @State private var modelName = ""
    @State private var family = "Kimi K2.7 Code"
    private var candidates: [Seat] {
        seats.filter { s in
            switch track {
            case .auto: return !s.isShell && !["opencode", "goose"].contains(s.agent)
            case .closed: return ["claude", "codex", "gemini", "agy"].contains(s.agent)
            case .open: return family == "Kimi K2.7 Code" && s.agent == "kimi"
            }
        }
    }
    /// ONR-155: the coding agents with a seat on the Mac (all of them for a helper that lists no seats).
    private var crewAgentsOn: [String] { seats.isEmpty ? CrewAgents.all : CrewAgents.on(seats: seats.map(\.agent)) }
    private var canStart: Bool {
        if !terminal, macStatus?.crewReady == true, crew.problem(lead: seat?.agent ?? agent, roles: macStatus?.crewRoles ?? [], on: crewAgentsOn) != nil { return false }
        return terminal || (seats.isEmpty ? track != .open : candidates.contains { $0.id == seat?.id })
    }
    private func selectBest() {
        seat = candidates.min { $0.fitRank < $1.fitRank }
        if let last = candidates.first(where: { $0.id == lastSeat }), last.fitRank == seat?.fitRank { seat = last }
    }
    @State private var hosted: [HostedChoice] = []
    @State private var seats: [Seat] = []
    @State private var seat: Seat?
    @State private var agent = "claude"
    @State private var projects: [Project] = []
    @State private var folder = "~/Projects"
    @State private var search = ""
    @State private var prompt = ""
    @State private var label = ""
    @State private var starting = false
    @State private var error: String?
    @State private var macIndex = 0                        // LAB-2667
    @State private var issueQuery = ""                     // LAB-2665
    @State private var issues: [Ticket] = []
    @State private var issue: Ticket?
    @State private var photoItems: [PhotosPickerItem] = [] // LAB-2682
    @State private var images: [Data] = []
    @State private var attach = AttachModel()
    @State private var review = MacReviewChoice()          // ONR-98 · G-09
    @State private var crew = CrewChoice()                 // ONR-155 · the Mac's Crew (Mac 2.2.6-dev.15 + helper 0.23.2)
    @State private var macStatus: MacAppStatus?

    private var client: BridgeClient? { model.clients.indices.contains(macIndex) ? model.clients[macIndex] : model.client }

    private var filtered: [Project] {
        search.isEmpty ? projects : projects.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack {
            Form {
                if model.multiMac {
                    Section("Mac") {
                        Picker("Mac", selection: $macIndex) {
                            ForEach(Array(model.pairings.enumerated()), id: \.offset) { i, p in Text(p.name).tag(i) }
                        }
                        .pickerStyle(.segmented)
                    }
                }
                if !terminal {
                    SessionModels(track: $track, modelName: $modelName, family: $family, hosted: hosted, seat: seat)
                    if track != .open || !candidates.isEmpty {
                        SessionSeatPicker(seats: candidates, seat: $seat, agent: $agent, lastSeat: $lastSeat)
                    }
                }
                Section("Name (optional)") {
                    TextField("e.g. Fix the login bug", text: $label)
                }
                if !terminal, model.hasLinear(client?.pairing.name) {   // LAB-2747: only where the helper has Linear
                    // LAB-2665: start from a Linear issue: the first message names it, the name defaults to its key.
                    Section {
                        if let issue {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(issue.displayKey).font(.caption.monospaced().bold())
                                    Text(issue.title).font(.callout).lineLimit(2)
                                }
                                Spacer()
                                Button { self.issue = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                            }
                        } else {
                            TextField("Search issues (e.g. LAB-2658 or push)", text: $issueQuery)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                            IssueMatches(issues: issues) { t in
                                Button { issue = t; if label.isEmpty { label = t.key } } label: {
                                    VStack(alignment: .leading) {
                                        Text("\(t.displayKey) · \(t.status ?? "")").font(.caption.monospaced()).foregroundStyle(.secondary)
                                        Text(t.title).font(.callout).foregroundStyle(.primary).lineLimit(2)
                                    }
                                }
                            }
                        }
                    } header: { Text("From a Linear issue (optional)") }
                    .task(id: "\(macIndex)|\(issueQuery)") {
                        let q = issueQuery.trimmingCharacters(in: .whitespaces)
                        guard q.count >= 2, let c = client else { issues = []; return }
                        try? await Task.sleep(for: .milliseconds(300))
                        guard !Task.isCancelled else { return }
                        do {
                            let found = try await c.issues(project: nil, query: q)
                            if !Task.isCancelled { issues = found }
                        } catch { if !Task.isCancelled { issues = []; self.error = error.localizedDescription } }
                    }
                    Section {
                        TextField("What should it do?", text: $prompt, axis: .vertical).lineLimit(3...8)
                        PhotosPicker(selection: $photoItems, maxSelectionCount: 6, matching: .images) {
                            Label(images.isEmpty ? "Attach screenshots" : "\(images.count) image\(images.count == 1 ? "" : "s") attached",
                                  systemImage: "paperclip")
                        }
                        .onChange(of: photoItems) {
                            let items = photoItems
                            Task {
                                var out: [Data] = []
                                for i in items { if let d = try? await i.loadTransferable(type: Data.self) { out.append(d) } }
                                images = out
                            }
                        }
                    } header: { Text("First message (optional)") }
                }
                if !terminal {
                    if let st = macStatus, st.crewReady {
                        CrewSection(choice: $crew, status: st, lead: seat?.agent ?? agent, on: crewAgentsOn)
                    } else {
                        MacReviewSection(choice: $review, status: macStatus, lead: seat?.agent ?? agent)
                        if let st = macStatus, st.can("session.new"), !st.crewReady {
                            Section { Text("Crews (Reviewed + verified, Team, Custom) need One Roof 2.2.6-dev.15 and helper 0.23.2 on the Mac.").font(.footnote).foregroundStyle(.secondary) }
                        }
                    }
                }
                Section("Folder") {
                    TextField("Search folders", text: $search)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    ForEach(filtered.prefix(60)) { p in
                        Button {
                            folder = p.path
                        } label: {
                            HStack {
                                Text(p.name).foregroundStyle(.primary)
                                Spacer()
                                if folder == p.path { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }
                        }
                    }
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle(terminal ? "New terminal" : "New session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(starting ? "Starting…" : "Start") { start() }.disabled(starting || !canStart).bold()
                }
            }
            .safeAreaInset(edge: .bottom) {
                Text("in \(folder)").font(.caption.monospaced()).foregroundStyle(.secondary)
                    .padding(6).frame(maxWidth: .infinity).background(.bar)
            }
            .onAppear { if issue == nil, let startIssue { issue = startIssue }; if prompt.isEmpty, let startPrompt { prompt = startPrompt } }
            .onChange(of: seat?.id) { modelName = "" }
            .onChange(of: family) { selectBest() }
            .onChange(of: track) {
                modelName = ""
                selectBest()
            }
            .onChange(of: macIndex) { issue = nil; issues = []; issueQuery = ""; projects = []; folder = "~/Projects" }
            .refreshable { await loadChoices() }
            .task(id: macIndex) {
                seats = []; seat = nil; hosted = []; family = "Kimi K2.7 Code"
                await loadChoices()
            }
        }
    }

    private func loadChoices() async {
        let previous = seat?.id
        guard let c = client else { return }
        do {
            let folders = try await c.projects()
            if !Task.isCancelled { projects = folders }
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        macStatus = try? await c.macActions()   // ONR-98: nil from a helper before 0.23.0 (no review strip)
        if let options: SeatOptions = try? await c.request("GET", "/api/seats"), !Task.isCancelled {
            seats = options.seats
            hosted = options.hosted ?? []
            if let existing = candidates.first(where: { $0.id == previous }) { seat = existing }
            else { selectBest() }
        }
    }

    /// The row the Mac's app just started (its launch reaches the helper's list within a few seconds).
    private func found(_ uuid: String, _ c: BridgeClient) async throws -> RemoteSession {
        for _ in 0..<12 {
            await model.refresh()
            if let s = model.sessions.first(where: { $0.uuid?.uppercased() == uuid.uppercased() }) { return s }
            try? await Task.sleep(for: .seconds(1))
        }
        throw BridgeError(message: "Started on the Mac; it isn't in the list yet. Pull to refresh Sessions.")
    }

    private func start() {
        guard let c = client else { return }
        starting = true
        Task {
            do {
                let s: RemoteSession
                if !terminal, crew.viaMac, let st = macStatus, st.crewReady {
                    // ONR-155: the Mac's app starts it with the Crew (companions, helpers), as its own New Session does.
                    let words = [issue.map { "Work on \($0.key): \($0.title)" }, prompt.isEmpty ? nil : prompt].compactMap { $0 }.joined(separator: "\n\n")
                    let lead = seat?.agent ?? agent
                    let a = try await c.macSession(crew.body(agent: lead, folder: folder, name: label.isEmpty ? (issue?.key ?? "") : label,
                                                             prompt: words, issue: issue?.key, seat: seat?.id, model: modelName, on: crewAgentsOn))
                    guard a.ok, a.queued != true, let uuid = a.session else { throw BridgeError(message: a.text) }
                    s = try await found(uuid, c)
                    if !images.isEmpty {   // screenshots go in once the session is up (its opening message is already sent)
                        try? await Task.sleep(for: .seconds(2))
                        await attach.send(images, to: s.id, client: c, typePath: true)
                        try? await c.send(s.id, text: "These screenshots go with the task above.", submit: true)
                    }
                } else if !terminal, review.viaMac, macStatus?.can("session.new") == true {
                    // ONR-98 · G-09: the Mac's app starts it, so its review orchestrator and helpers exist.
                    let words = [issue.map { "Work on \($0.key): \($0.title)" }, prompt.isEmpty ? nil : prompt].compactMap { $0 }.joined(separator: "\n\n")
                    let a = try await c.macSession(MacReviewSection.body(review, agent: seat?.agent ?? agent, folder: folder,
                                                                         name: label.isEmpty ? (issue?.key ?? "") : label, prompt: words))
                    guard a.ok, a.queued != true, let uuid = a.session else { throw BridgeError(message: a.text) }
                    s = try await found(uuid, c)
                } else if terminal {
                    s = try await c.start(seat: seats.isEmpty ? nil : "Terminal", agent: "shell", cwd: folder, prompt: "", label: label)
                } else if images.isEmpty {
                    s = try await c.start(seat: seat?.id, agent: seat?.agent ?? agent, cwd: folder, prompt: prompt, label: label, issue: issue?.key, workspace: issue?.workspace, modelName: modelName)
                } else {
                    // LAB-2682: images go with the first message: start, attach (paths typed in), then the words + Enter.
                    s = try await c.start(seat: seat?.id, agent: seat?.agent ?? agent, cwd: folder, prompt: "", label: label, issue: nil, modelName: modelName)
                    try? await Task.sleep(for: .seconds(3))          // the agent's first screen
                    await attach.send(images, to: s.id, client: c, typePath: true)
                    let words = [issue.map { "Work on \($0.key): \($0.title)" }, prompt.isEmpty ? nil : prompt].compactMap { $0 }.joined(separator: "\n\n")
                    try await c.send(s.id, text: words, submit: true)
                }
                var started = s
                started.mac = c.pairing.name
                onStart(started)
            } catch {
                self.error = error.localizedDescription
            }
            starting = false
        }
    }
}
