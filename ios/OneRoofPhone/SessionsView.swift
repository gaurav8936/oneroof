import SwiftUI

/// The sessions on the Mac, the ones that need you first. Refreshes every few seconds while open.
struct SessionsView: View {
    @Environment(AppModel.self) private var model
    @State private var path: [RemoteSession] = []
    @State private var showNew = false
    @State private var showSettings = false
    @State private var closing: RemoteSession?

    private var groups: [(String, [RemoteSession])] {
        let live = model.sessions.filter { !$0.exited }
        let needs = live.filter(\.needsYou)
        let working = live.filter { !$0.needsYou && $0.status == "working" }
        let rest = live.filter { !$0.needsYou && $0.status != "working" }
        let ended = model.sessions.filter(\.exited)
        return [("Needs you", needs), ("Working", working), ("Idle", rest), ("Ended", ended)].filter { !$0.1.isEmpty }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if let error = model.error {
                    Section {
                        Label(error, systemImage: "wifi.exclamationmark").foregroundStyle(.orange).font(.callout)
                    }
                }
                if model.loaded && model.sessions.isEmpty && model.error == nil {
                    ContentUnavailableView("No sessions", systemImage: "rectangle.stack",
                                           description: Text("Start one with +."))
                }
                ForEach(groups, id: \.0) { title, items in
                    Section(title) {
                        ForEach(items) { s in
                            NavigationLink(value: s) { SessionRow(session: s) }
                                .swipeActions {
                                    Button("Close", role: .destructive) { closing = s }
                                }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .refreshable { await model.refresh() }
            .navigationDestination(for: RemoteSession.self) { s in SessionView(session: s) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { RoofMark(height: 22) }
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text("Sessions").font(.headline)
                        Text(model.pairing?.name ?? "").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showNew = true } label: { Image(systemName: "plus") }.accessibilityLabel("New session")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showNew) {
                NewSessionView { started in
                    showNew = false
                    Task { await model.refresh() }
                    path.append(started)
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .confirmationDialog("Close \(closing?.label ?? "")?", isPresented: Binding(get: { closing != nil }, set: { if !$0 { closing = nil } }),
                                titleVisibility: .visible) {
                Button("Close session", role: .destructive) {
                    if let s = closing, let c = model.client {
                        Task { try? await c.close(s.id); await model.refresh() }
                    }
                    closing = nil
                }
            } message: { Text("This ends the session on your Mac.") }
            .task {
                while !Task.isCancelled {
                    await model.refresh()
                    // Tests and the simulator: `-OneRoofOpen <session id>` opens that session once.
                    if let open = UserDefaults.standard.string(forKey: "OneRoofOpen"), path.isEmpty,
                       let s = model.sessions.first(where: { $0.id == open }) {
                        UserDefaults.standard.removeObject(forKey: "OneRoofOpen")
                        path.append(s)
                    }
                    try? await Task.sleep(for: .seconds(3))
                }
            }
        }
    }
}

struct StatusDot: View {
    let session: RemoteSession
    var color: Color {
        if session.exited { return .gray }
        if session.needsYou { return .orange }
        switch session.status {
        case "working": return .blue
        case "done": return .green
        default: return .secondary
        }
    }
    var body: some View { Circle().fill(color).frame(width: 9, height: 9) }
}

struct SessionRow: View {
    let session: RemoteSession
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            StatusDot(session: session).padding(.top, 6)
            VStack(alignment: .leading, spacing: 3) {
                Text(session.label).font(.body.weight(.medium)).lineLimit(1)
                HStack(spacing: 6) {
                    Text(session.agentName)
                    Text("·")
                    Text(statusText)
                    if let d = session.activeDate {
                        Text("·")
                        Text(d, style: .relative)
                    }
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if !session.question.isEmpty {
                    Text(session.question).font(.caption).foregroundStyle(.orange).lineLimit(2)
                } else if !session.cwd.isEmpty {
                    Text(session.cwd).font(.caption2.monospaced()).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head)
                }
            }
        }
        .padding(.vertical, 2)
    }
    var statusText: String {
        if session.exited { return "ended" }
        if session.needsYou { return "needs you" }
        return session.status == "unknown" ? "ready" : session.status
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var hello: Hello?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Mac") {
                    LabeledContent("Name", value: hello?.name ?? model.pairing?.name ?? "—")
                    LabeledContent("One Roof", value: hello?.roofd ?? "—")
                    LabeledContent("Bridge", value: hello?.bridge ?? "—")
                    ForEach(model.pairing?.hosts ?? [], id: \.self) { h in
                        Text(h).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    if let error { Text(error).foregroundStyle(.orange).font(.caption) }
                }
                Section {
                    Button("Unpair this iPhone", role: .destructive) { model.unpair(); dismiss() }
                }
                Section {
                    Text("One Roof for iPhone \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task {
                do { hello = try await model.client?.hello() } catch { self.error = error.localizedDescription }
            }
        }
    }
}
