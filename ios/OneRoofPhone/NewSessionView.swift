import SwiftUI

/// Start a session on the Mac: which seat, which folder, and (optionally) the first message. The seats are the Mac's
/// own New session cards (LAB-2516: Claude1, Claude2, Codex, Kimi, Gemini, Antigravity …, from bridge 0.4.0), each
/// launched on its account exactly as the Mac does. From the Terminals tab it starts a terminal.
struct NewSessionView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var terminal = false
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

    private var filtered: [Project] {
        search.isEmpty ? projects : projects.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack {
            Form {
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
                if !terminal {
                    Section("First message (optional)") {
                        TextField("What should it do?", text: $prompt, axis: .vertical).lineLimit(3...8)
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
                    Button(starting ? "Starting…" : "Start") { start() }.disabled(starting).bold()
                }
            }
            .safeAreaInset(edge: .bottom) {
                Text("in \(folder)").font(.caption.monospaced()).foregroundStyle(.secondary)
                    .padding(6).frame(maxWidth: .infinity).background(.bar)
            }
            .task {
                do { projects = try await model.client?.projects() ?? [] } catch { self.error = error.localizedDescription }
                if let list = try? await model.client?.seats() {
                    seats = list
                    seat = list.first { $0.id == lastSeat && !$0.isShell } ?? list.first { !$0.isShell }
                }
            }
        }
    }

    private func start() {
        guard let c = model.client else { return }
        starting = true
        Task {
            do {
                let s: RemoteSession
                if terminal {
                    s = try await c.start(seat: seats.isEmpty ? nil : "Terminal", agent: "shell", cwd: folder, prompt: "", label: label)
                } else {
                    s = try await c.start(seat: seat?.id, agent: seat?.agent ?? agent, cwd: folder, prompt: prompt, label: label)
                }
                onStart(s)
            } catch {
                self.error = error.localizedDescription
            }
            starting = false
        }
    }
}
