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
                    Section("Seat") {
                        if seats.isEmpty {   // a 0.3 bridge has no seat list
                            Picker("Agent", selection: $agent) {
                                Text("Claude").tag("claude")
                                Text("Codex").tag("codex")
                            }
                            .pickerStyle(.segmented)
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                                ForEach(seats.filter { !$0.isShell }) { s in
                                    Button { seat = s; lastSeat = s.id } label: {
                                        VStack(spacing: 4) {
                                            SeatBadgeView(badge: s.badge, size: 34)
                                            Text(s.label).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                                            if !s.permission.isEmpty {
                                                Text(s.permission).font(.caption2).foregroundStyle(.secondary)
                                            }
                                        }
                                        .frame(maxWidth: .infinity).padding(.vertical, 8)
                                        .background(RoundedRectangle(cornerRadius: 10)
                                            .fill(seat == s ? Color.accentColor.opacity(0.15) : Color(.tertiarySystemFill)))
                                        .overlay(RoundedRectangle(cornerRadius: 10)
                                            .stroke(seat == s ? Color.accentColor : .clear, lineWidth: 2))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(s.label)
                                }
                            }
                            .padding(.vertical, 4)
                        }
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
                                    Text(issue.key).font(.caption.monospaced().bold())
                                    Text(issue.title).font(.callout).lineLimit(2)
                                }
                                Spacer()
                                Button { self.issue = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                            }
                        } else {
                            TextField("Search issues (e.g. LAB-2658 or push)", text: $issueQuery)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                            ForEach(issues.prefix(8)) { t in
                                Button { issue = t; if label.isEmpty { label = t.key } } label: {
                                    VStack(alignment: .leading) {
                                        Text("\(t.key) · \(t.status ?? "")").font(.caption.monospaced()).foregroundStyle(.secondary)
                                        Text(t.title).font(.callout).foregroundStyle(.primary).lineLimit(2)
                                    }
                                }
                            }
                        }
                    } header: { Text("From a Linear issue (optional)") }
                    .task(id: issueQuery) {
                        let q = issueQuery.trimmingCharacters(in: .whitespaces)
                        guard q.count >= 2, let c = client else { issues = []; return }
                        try? await Task.sleep(for: .milliseconds(300))
                        if !Task.isCancelled, let r = try? await c.issues(project: nil, query: q) { issues = r }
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
                    Button(starting ? "Starting…" : "Start") { start() }.disabled(starting).bold()
                }
            }
            .safeAreaInset(edge: .bottom) {
                Text("in \(folder)").font(.caption.monospaced()).foregroundStyle(.secondary)
                    .padding(6).frame(maxWidth: .infinity).background(.bar)
            }
            .onAppear { if issue == nil, let startIssue { issue = startIssue }; if prompt.isEmpty, let startPrompt { prompt = startPrompt } }
            .task {
                do { projects = try await client?.projects() ?? [] } catch { self.error = error.localizedDescription }
                if let list = try? await client?.seats() {
                    seats = list
                    seat = list.first { $0.id == lastSeat && !$0.isShell } ?? list.first { !$0.isShell }
                }
            }
        }
    }

    private func start() {
        guard let c = client else { return }
        starting = true
        Task {
            do {
                let s: RemoteSession
                if terminal {
                    s = try await c.start(seat: seats.isEmpty ? nil : "Terminal", agent: "shell", cwd: folder, prompt: "", label: label)
                } else if images.isEmpty {
                    s = try await c.start(seat: seat?.id, agent: seat?.agent ?? agent, cwd: folder, prompt: prompt, label: label, issue: issue?.key)
                } else {
                    // LAB-2682: images go with the first message: start, attach (paths typed in), then the words + Enter.
                    s = try await c.start(seat: seat?.id, agent: seat?.agent ?? agent, cwd: folder, prompt: "", label: label, issue: nil)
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
