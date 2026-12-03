import SwiftUI

/// Start a session on the Mac: which agent, which folder, and (optionally) the first message.
struct NewSessionView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let onStart: (RemoteSession) -> Void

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
                Section("Agent") {
                    Picker("Agent", selection: $agent) {
                        Text("Claude").tag("claude")
                        Text("Codex").tag("codex")
                        Text("Terminal").tag("shell")
                    }
                    .pickerStyle(.segmented)
                }
                Section("Name (optional)") {
                    TextField("e.g. Fix the login bug", text: $label)
                }
                if agent != "shell" {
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
            .navigationTitle("New session")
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
            }
        }
    }

    private func start() {
        guard let c = model.client else { return }
        starting = true
        Task {
            do {
                let s = try await c.start(agent: agent, cwd: folder, prompt: agent == "shell" ? "" : prompt, label: label)
                onStart(s)
            } catch {
                self.error = error.localizedDescription
            }
            starting = false
        }
    }
}
