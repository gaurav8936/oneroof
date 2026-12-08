import SwiftUI

// LAB-2356 · One Roof for iPhone: Sessions only. See the sessions on the owner's Mac, start one, answer it.

@Observable
final class AppModel {
    /// LAB-2667: every paired Mac. `pairing` / `client` are the first (default) one.
    var pairings: [Pairing] = [] {
        didSet {
            Keychain.saveAll(pairings)
            clients = pairings.map(BridgeClient.init)
        }
    }
    private(set) var clients: [BridgeClient] = []
    var pairing: Pairing? {
        get { pairings.first }
        set { if let newValue { if pairings.isEmpty { pairings = [newValue] } else { pairings[0] = newValue } } else { pairings = [] } }
    }
    var client: BridgeClient? { clients.first }
    var allClients: [BridgeClient] { clients }
    var sessions: [RemoteSession] = []
    var older: BridgeClient.Older?
    /// Set while a list shows its Exited chip: the poll then fetches the day-old rows too.
    var includeOlder = false
    var error: String?
    /// Per Mac, when one of several is unreachable (the others still show).
    var macErrors: [String: String] = [:]
    /// LAB-2801: a Mac missed a refresh or two but its last list still shows; the error waits until it has been
    /// unreachable for `Self.giveUpAfter` (one slow reply over cellular + Tailscale used to empty the list).
    var reconnecting = false
    static let giveUpAfter: TimeInterval = 15
    /// LAB-2807: Macs reached through the relay right now (no address answered).
    var relayMacs: Set<String> = []
    private var lastGood: [String: [RemoteSession]] = [:]
    private var lastGoodOlder: [String: BridgeClient.Older] = [:]
    private var failingSince: [String: Date] = [:]
    /// LAB-2747: what each Mac's helper said about itself (backend, Linear), by Mac name, learned once per launch.
    var hellos: [String: Hello] = [:]
    /// Linear features show only for a Mac whose helper has a Linear key (an older helper says nothing: shown, as before).
    func hasLinear(_ mac: String?) -> Bool {
        guard let h = hellos[mac ?? pairing?.name ?? ""] else { return !(pairing?.isDemo ?? false) }
        return h.linear ?? (h.backend == nil)
    }
    var macName: String?
    var loaded = false
    /// LAB-2676: while a session is open the list behind it refreshes every 10 s, not every 3 s.
    var openSessions = 0
    /// LAB-2658: an alert was tapped: the list opens this session.
    var openSessionId: String?
    /// LAB-2828: every paired Mac's files (the Files tab), and a file an alert asked to open (LAB-2830).
    var files: [RoofFile] = []
    var filesLoaded = false
    var filesOldHelper: Set<String> = []
    var filesError: String?
    var openFile: String?
    private var learnedHosts: Set<String> = []

    init() {
        var ps = Keychain.loadAll()
        // Tests and the simulator: `-OneRoofPair oneroof://pair?…` pairs at launch (no tap on the open-link prompt).
        var v2: URL?
        if let s = UserDefaults.standard.string(forKey: "OneRoofPair"), let url = URL(string: s), let q = Pairing(url: url) {
            if q.code != nil { v2 = url } else {   // a v2 link pairs through the Mac (below)
                ps = [q] + ps.filter { $0.name != q.name }
                Keychain.saveAll(ps)
            }
        }
        pairings = ps
        clients = ps.map(BridgeClient.init)
        if let v2 { _ = pair(v2) }
    }

    var multiMac: Bool { pairings.count > 1 }

    /// The client for the Mac a session lives on.
    func client(for s: RemoteSession) -> BridgeClient? {
        guard multiMac, let mac = s.mac else { return client }
        return clients.first { $0.pairing.name == mac } ?? client
    }

    func client(forId id: String) -> BridgeClient? {
        sessions.first { $0.id == id }.map { client(for: $0) } ?? client
    }

    @MainActor
    func refresh() async {
        guard !clients.isEmpty else { return }
        let older = includeOlder
        let results: [(Int, Result<([RemoteSession], BridgeClient.Older?), Error>)] = await withTaskGroup(of: (Int, Result<([RemoteSession], BridgeClient.Older?), Error>).self) { g in
            for (i, c) in clients.enumerated() {
                g.addTask {
                    do { return (i, .success(try await c.sessions(older: older))) } catch let e as BridgeError where !e.message.hasPrefix("Can't reach") {
                        return (i, .failure(e))   // the Mac answered with an error: no point asking again
                    } catch {
                        // LAB-2801: one quick second try: the first request after the phone wakes often times out while
                        // the network path (Tailscale on cellular especially) comes back.
                        do { return (i, .success(try await c.sessions(older: older))) } catch { return (i, .failure(error)) }
                    }
                }
            }
            var out: [(Int, Result<([RemoteSession], BridgeClient.Older?), Error>)] = []
            for await r in g { out.append(r) }
            return out.sorted { $0.0 < $1.0 }
        }
        var merged: [RemoteSession] = []
        var olderTotal: BridgeClient.Older?
        var errs: [String: String] = [:]
        var waiting = false
        let now = Date()
        func addOlder(_ o: BridgeClient.Older?) {
            if let o { olderTotal = BridgeClient.Older(sessions: (olderTotal?.sessions ?? 0) + o.sessions, terminals: (olderTotal?.terminals ?? 0) + o.terminals) }
        }
        for (i, r) in results {
            let name = pairings.indices.contains(i) ? pairings[i].name : "Mac"
            switch r {
            case .success(let (list, o)):
                let rows = list.map { var s = $0; s.mac = name; return s }
                merged += rows
                addOlder(o)
                lastGood[name] = rows
                lastGoodOlder[name] = o
                failingSince[name] = nil
            case .failure(let e):
                // LAB-2801: keep showing this Mac's last list until it has been unreachable for a while.
                let since = failingSince[name] ?? now
                failingSince[name] = since
                if now.timeIntervalSince(since) < Self.giveUpAfter, let rows = lastGood[name] {
                    merged += rows
                    addOlder(lastGoodOlder[name])
                    waiting = true
                } else {
                    errs[name] = e.localizedDescription
                }
            }
        }
        reconnecting = waiting
        let viaRelay = Set(clients.filter(\.onRelay).map(\.pairing.name))   // LAB-2807: the small "via relay" note
        if viaRelay != relayMacs { relayMacs = viaRelay }
        if merged != sessions { sessions = merged }        // LAB-2676: no re-render when nothing changed
        if olderTotal?.sessions != self.older?.sessions || olderTotal?.terminals != self.older?.terminals { self.older = olderTotal }
        macErrors = errs
        error = errs.count == clients.count ? errs.values.first : nil
        RoofLiveActivity.sync(merged, mac: multiMac ? "\(pairings.count) Macs" : pairing?.name ?? "Mac")   // LAB-2660
        loaded = true
        for (i, c) in clients.enumerated() where !learnedHosts.contains(c.pairing.name) {   // LAB-2503, once per Mac per launch
            learnedHosts.insert(c.pairing.name)
            guard let hello = try? await c.hello() else { continue }
            hellos[c.pairing.name] = hello
            if pairings.indices.contains(i), pairings[i].updated(from: hello) != pairings[i] {   // + the relay (LAB-2807)
                pairings[i] = pairings[i].updated(from: hello)
            }
        }
    }

    /// LAB-2776: a v2 link (the Mac's key and a one-time code) is being sent to the Mac; the result lands here.
    var pairingWith: String?
    var pairMessage: String?

    /// A pairing link: a Mac already paired (same name) is replaced, a new one is added (LAB-2667). A v2 link first
    /// sends this iPhone's key to the Mac (once, with the code); it is kept only when the Mac accepts it.
    func pair(_ url: URL) -> Bool {
        guard let p = Pairing(url: url) else { return false }
        guard p.code != nil else {
            keep(p)
            return true
        }
        pairingWith = p.name
        pairMessage = nil
        Task { @MainActor in
            do {
                keep(try await BridgeClient.register(p))
            } catch {
                pairMessage = "Could not pair with \(p.name): \(error.localizedDescription)"
            }
            pairingWith = nil
        }
        return true
    }

    private func keep(_ p: Pairing) {
        if let i = pairings.firstIndex(where: { $0.name == p.name }) { pairings[i] = p } else { pairings.append(p) }
        loaded = false
        Task { await Push.shared.registerWithMacs() }
    }

    func unpair(_ name: String? = nil) {
        if let name { lastGood[name] = nil; failingSince[name] = nil } else { lastGood = [:]; failingSince = [:] }
        if let name { pairings.removeAll { $0.name == name } } else { pairings = [] }
        sessions = sessions.filter { $0.mac != name && name != nil }
        loaded = false
    }
}

@main
struct OneRoofPhoneApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()
    @AppStorage("tab") private var tab: ListKind = .sessions
    @AppStorage("filesSeenAt") private var filesSeenAt: Double = 0
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue   // LAB-2785

    var body: some Scene {
        WindowGroup {
            Group {
                if model.pairing == nil {
                    PairView()
                } else {
                    // LAB-2515: agent sessions and plain terminals in their own tabs.
                    TabView(selection: $tab) {
                        SessionsView(kind: .sessions)
                            .tabItem { Label("Sessions", systemImage: "rectangle.stack") }
                            .badge(model.sessions.filter { !$0.shell && $0.wantsYou }.count)
                            .tag(ListKind.sessions)
                        SessionsView(kind: .terminals)
                            .tabItem { Label("Terminals", systemImage: "apple.terminal") }
                            .tag(ListKind.terminals)
                        // LAB-2828: what the agents made on the Mac; the badge counts files sent with roof-share.
                        FilesTab()
                            .tabItem { Label("Files", systemImage: "doc.on.doc") }
                            .badge(tab == .files ? 0 : model.newFiles(since: filesSeenAt))
                            .tag(ListKind.files)
                    }
                    .task { AppDelegate.model = model; await Push.shared.start() }
                    .task {
                        while !Task.isCancelled {
                            await model.refresh()
                            try? await Task.sleep(for: .seconds(model.openSessions > 0 ? 10 : 3))
                        }
                    }
                    .task {   // LAB-2828: the Files badge (the tab itself refreshes every 15 s while open)
                        while !Task.isCancelled {
                            if tab != .files { await model.refreshFiles() }
                            try? await Task.sleep(for: .seconds(60))
                        }
                    }
                    .onChange(of: model.openFile) { if model.openFile != nil { tab = .files } }
                }
            }
            .environment(model)
            .preferredColorScheme(Look(stored: lookName).scheme)
            .tint(Look(stored: lookName).accent)
            .onOpenURL { url in
                // oneroof://session/<id> opens a session (alerts, Live Activity); oneroof://file/<id> opens a file;
                // oneroof://pair?… pairs a Mac.
                if url.host == "session", let id = url.pathComponents.dropFirst().first { model.openSessionId = id }
                else if url.host == "file", let id = url.pathComponents.dropFirst().first { model.openFile = id }   // LAB-2830
                else { _ = model.pair(url) }
            }
        }
    }
}

/// The Dusk roof mark (Mark.imageset; the light-roof version in dark mode).
struct RoofMark: View {
    var height: CGFloat = 22
    var body: some View {
        Image("Mark").resizable().scaledToFit().frame(height: height).accessibilityLabel("One Roof")
    }
}
