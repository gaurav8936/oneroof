import SwiftUI

// LAB-2872 · Resources on iPad (the Mac's Resources place) and LAB-2863 · every localhost server on the Mac.
// This Mac: memory, swap and disk; One Roof itself; each session's processes; apps by memory; the biggest processes,
// which can be ended (SIGTERM) after Face ID, never One Roof, roofd, the helper, system processes or another user's.
// Localhost: every server listening on the Mac (not only a session's), the session that started it, its page title;
// a tap opens it in an in-app browser through the helper's preview proxy (home network or Tailscale; not yet through
// the relay). "Chrome tabs" lists the Mac's Chrome tabs on localhost and opens the same page here.
// Needs helper 0.12.0 (bridge/machine.py).

struct LocalServer: Codable, Hashable, Identifiable {
    let port: Int
    let pid: Int?
    let process: String
    let app: String
    let host: String
    let dev: Bool
    let session: String?
    let sessionName: String?
    let url: String
    let web: Bool
    let status: String?
    let title: String?
    var id: Int { port }
}

struct ChromeTab: Codable, Hashable, Identifiable {
    let url: String
    let title: String
    let port: Int
    var id: String { url }
}

struct ChromeTabs: Codable { let tabs: [ChromeTab]; let running: Bool?; let error: String? }
struct LocalServers: Codable { let servers: [LocalServer]; let chrome: ChromeTabs? }

struct MacUsage: Codable, Hashable { let rssMB: Double; let cpu: Double; let processes: Int }
struct AppUsage: Codable, Hashable, Identifiable { let app: String; let rssMB: Double; let cpu: Double; let processes: Int; var id: String { app } }
struct SessionUsage: Codable, Hashable, Identifiable { let id: String; let name: String; let rssMB: Double; let cpu: Double; let processes: Int }
struct ProcessUsage: Codable, Hashable, Identifiable {
    let pid: Int
    let name: String
    let app: String
    let rssMB: Double
    let cpu: Double
    let etime: String
    let session: String?
    let canEnd: Bool
    var id: Int { pid }
}
struct MacResourcesPage: Codable {
    let mac: HomeMac
    let totalMB: Double
    let processes: Int
    let oneRoof: MacUsage
    let apps: [AppUsage]
    let sessions: [SessionUsage]
    let biggest: [ProcessUsage]
}
struct Ended: Codable { let ok: Bool; let pid: Int; let name: String }

extension BridgeClient {
    func localhost(chrome: Bool = false) async throws -> LocalServers { try await request("GET", "/api/localhost" + (chrome ? "?chrome=1" : "")) }
    func resources() async throws -> MacResourcesPage { try await request("GET", "/api/resources") }
    func endProcess(_ pid: Int) async throws -> Ended { try await request("POST", "/api/resources/end", body: ["pid": pid]) }
    /// A preview URL for a localhost port that opens `path` (the key travels once, then a cookie: bridge preview_auth).
    func previewURL(port: Int, path: String = "/") async throws -> URL? {
        guard let base = try await preview(port: port), var c = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        let p = URLComponents(string: path)
        c.path = (p?.path).flatMap { $0.isEmpty ? nil : $0 } ?? "/"
        c.queryItems = (c.queryItems ?? []) + (p?.queryItems ?? [])
        return c.url
    }
}

enum MachineTab: String, CaseIterable { case mac = "This Mac", localhost = "Localhost" }

struct PadMachine: View {
    @State private var traceRefresh = 0  // ONR-95
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    @AppStorage("padMachineTab") private var tab: MachineTab = .localhost
    @State private var page: MacResourcesPage?
    @State private var servers: [LocalServer] = []
    @State private var chrome: ChromeTabs?
    @State private var error: String?
    @State private var note: String?
    @State private var opening: URL?
    @State private var ending: ProcessUsage?
    private var look: Look { Look(stored: lookName) }
    private var viaRelay: Bool { !model.relayMacs.isEmpty }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Show", selection: $tab) { ForEach(MachineTab.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented)
                }
                .listRowBackground(Color.clear)
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                if let note { Label(note, systemImage: "checkmark.circle").foregroundStyle(.green) }
                switch tab {
                case .localhost: localhostSections
                case .mac:
                    // ONR-95 · browser Automation is requested only on opening this page.
                    NavigationLink("Show browser tabs") { PadRunPlus(title: "Browser tabs", path: "/api/resources/tabs") }
                    ResourceTraceCard().id(traceRefresh)
                    macSections
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(look.window)
            .navigationTitle("Resources")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await load(); traceRefresh += 1 }
            .task(id: tab) {
                while !Task.isCancelled {
                    await load()
                    try? await Task.sleep(for: .seconds(tab == .mac ? 5 : 15))
                }
            }
            .navigationDestination(item: $opening) { u in   // LAB-2892: through the Mac's Viewer proxy (per-port preview on an older helper)
                ViewerBrowser(client: model.client, start: u.absoluteString, fallbackPort: u.port)
            }
            .confirmationDialog("End \(ending?.name ?? "")?", isPresented: Binding(get: { ending != nil }, set: { if !$0 { ending = nil } }),
                                titleVisibility: .visible) {
                Button("End process", role: .destructive) { if let p = ending { Task { await end(p) } } }
            } message: {
                Text("It gets a quit signal on the Mac (SIGTERM) and may save first. Face ID asks first.")
            }
        }
    }

    private func load() async {
        guard let c = model.client else { return }
        do {
            switch tab {
            case .localhost: servers = try await c.localhost().servers
            case .mac: page = try await c.resources()
            }
            error = nil
        } catch { self.error = DeskError.explain(error).replacingOccurrences(of: DeskError.helperNeeded, with: "0.12.0") }
    }

    // MARK: Localhost

    @ViewBuilder private var localhostSections: some View {
        if viaRelay {
            Label("Away from home through the relay: opening a page needs Tailscale for now (the relay carries pages later).",
                  systemImage: "lock.icloud").font(.footnote).foregroundStyle(look.text2)
        }
        let web = servers.filter(\.web)
        let other = servers.filter { !$0.web }
        Section {
            if web.isEmpty { Text("No web server is running on the Mac.").foregroundStyle(look.text3) }
            ForEach(web) { serverRow($0) }
        } header: {
            Text("WEB SERVERS ON THE MAC · \(web.count)").font(.caption.weight(.bold)).foregroundStyle(look.text2)
        } footer: {
            Text("Every server listening on the Mac's localhost, whoever started it. Tap to open it here.").font(.caption)
        }
        Section {
            if let chrome {
                if let e = chrome.error { Text(e).font(.callout).foregroundStyle(.orange) }
                else if chrome.running == false { Text("Chrome is not running on the Mac.").foregroundStyle(look.text3) }
                else if chrome.tabs.isEmpty { Text("No Chrome tab is on localhost.").foregroundStyle(look.text3) }
                ForEach(chrome.tabs) { t in
                    Button { Task { await open(port: t.port, path: URL(string: t.url).map { u in u.path + (u.query.map { "?" + $0 } ?? "") } ?? "/") } } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.title.isEmpty ? t.url : t.title).font(.body.weight(.semibold)).foregroundStyle(look.text).lineLimit(1)
                            Text(t.url).font(.caption.monospaced()).foregroundStyle(look.text2).lineLimit(1)
                        }
                    }
                }
            }
            Button {
                Task {
                    chrome = nil
                    do { chrome = try await model.client?.localhost(chrome: true).chrome } catch { self.error = DeskError.explain(error) }
                }
            } label: { Label(chrome == nil ? "Show the Mac's Chrome tabs on localhost" : "Refresh Chrome tabs", systemImage: "globe") }
        } header: {
            Text("CHROME ON THE MAC").font(.caption.weight(.bold)).foregroundStyle(look.text2)
        } footer: {
            Text("The first time, the Mac asks you to let the One Roof helper read Chrome's tabs (Privacy & Security › Automation).").font(.caption)
        }
        if !other.isEmpty {
            Section {
                ForEach(other) { serverRow($0) }
            } header: {
                Text("OTHER LISTENING PORTS · \(other.count)").font(.caption.weight(.bold)).foregroundStyle(look.text2)
            }
        }
    }

    private func serverRow(_ s: LocalServer) -> some View {
        Button { if s.web { Task { await open(port: s.port, path: "/") } } } label: {
            HStack(alignment: .top, spacing: 12) {
                Text(":\(s.port)").font(.title3.monospacedDigit().weight(.bold)).foregroundStyle(s.web ? look.accent : look.text2)
                    .frame(width: 84, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.title?.nilIfEmpty ?? (s.web ? "Untitled page" : s.process)).font(.body.weight(.semibold)).foregroundStyle(look.text).lineLimit(1)
                    Text([s.process, s.sessionName.map { "from \($0)" }, s.host == "all" ? "open to the network" : nil, s.status]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(look.text2).lineLimit(2)
                }
                Spacer()
                if s.web { Image(systemName: "arrow.up.forward.app").foregroundStyle(look.accent) }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Copy http://localhost:\(s.port)") { UIPasteboard.general.string = s.url }
            if let id = s.session { Button("Open its session") { model.openSessionId = id } }
        }
    }

    private func open(port: Int, path: String) async {
        opening = URL(string: "http://localhost:\(port)" + (path.hasPrefix("/") ? path : "/" + path))
    }

    // MARK: This Mac

    @ViewBuilder private var macSections: some View {
        if let p = page {
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
                    if let f = p.mac.memoryFreePercent { figure("\(f)%", "memory free", f < 18) }
                    if let u = p.mac.swapUsedMB, let t = p.mac.swapTotalMB, t > 0 {
                        figure(String(format: "%.1f GB", Double(u) / 1024), "swap of \(Int((Double(t) / 1024).rounded())) GB", Double(u) > 0.85 * Double(t))
                    }
                    if let d = p.mac.diskFreeGB { figure(String(format: "%.0f GB", d), "disk free", d < 30) }
                    figure(String(format: "%.1f GB", p.totalMB / 1024), "in \(p.processes) processes", false)
                    figure(String(format: "%.0f MB", p.oneRoof.rssMB), "One Roof · \(p.oneRoof.processes) processes", false)
                }
            }
            .listRowBackground(Color.clear)
            Section("Sessions") {
                if p.sessions.isEmpty { Text("No live session").foregroundStyle(look.text3) }
                ForEach(p.sessions) { s in
                    Button { model.openSessionId = s.id } label: {
                        usageRow(s.name, s.rssMB, s.cpu, "\(s.processes) processes", max: p.sessions.first?.rssMB ?? 1)
                    }
                    .buttonStyle(.plain)
                }
            }
            Section("Apps by memory") {
                ForEach(p.apps.prefix(12)) { a in usageRow(a.app, a.rssMB, a.cpu, "\(a.processes) processes", max: p.apps.first?.rssMB ?? 1) }
            }
            Section("Biggest processes") {
                ForEach(p.biggest) { b in
                    HStack {
                        usageRow(b.name, b.rssMB, b.cpu, "pid \(b.pid) · \(b.etime)" + (b.app != b.name ? " · \(b.app)" : ""), max: p.biggest.first?.rssMB ?? 1)
                        if b.canEnd {
                            Button("End") { ending = b }.buttonStyle(.bordered).tint(.red).controlSize(.small)
                        }
                    }
                }
            }
        } else if error == nil {
            ProgressView()
        }
    }

    private func figure(_ value: String, _ label: String, _ warn: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title2.weight(.bold).monospacedDigit()).foregroundStyle(warn ? look.alert : look.text).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption).foregroundStyle(look.text2).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(look.surface))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(look.border))
    }

    private func usageRow(_ name: String, _ mb: Double, _ cpu: Double, _ meta: String, max: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(name).font(.callout.weight(.semibold)).foregroundStyle(look.text).lineLimit(1)
                Spacer()
                Text(mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)).font(.callout.monospacedDigit())
                Text(String(format: "%.0f%% CPU", cpu)).font(.caption.monospacedDigit()).foregroundStyle(look.text2).frame(width: 70, alignment: .trailing)
            }
            GeometryReader { g in
                Capsule().fill(look.accent.opacity(0.7)).frame(width: max > 0 ? g.size.width * min(1, mb / max) : 0, height: 4)
            }
            .frame(height: 4)
            Text(meta).font(.caption2).foregroundStyle(look.text3).lineLimit(1)
        }
    }

    private func end(_ p: ProcessUsage) async {
        ending = nil
        if case .failure(let e) = await Guarded.confirm("End \(p.name) on the Mac") { error = e.message; return }
        do {
            let r = try await model.client?.endProcess(p.pid)
            note = r.map { "Ended \($0.name) (\($0.pid))" }
            await load()
        } catch { self.error = DeskError.explain(error) }
    }
}
