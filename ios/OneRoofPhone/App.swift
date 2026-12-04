import SwiftUI

// LAB-2356 · One Roof for iPhone: Sessions only. See the sessions on the owner's Mac, start one, answer it.

@Observable
final class AppModel {
    var pairing: Pairing? {
        didSet { Keychain.save(pairing); client = pairing.map(BridgeClient.init) }
    }
    private(set) var client: BridgeClient?
    var sessions: [RemoteSession] = []
    var older: BridgeClient.Older?
    /// Set while a list shows its Exited chip: the poll then fetches the day-old rows too.
    var includeOlder = false
    var error: String?
    var macName: String?
    var loaded = false
    private var learnedHosts = false

    init() {
        var p = Keychain.load()
        // Tests and the simulator: `-OneRoofPair oneroof://pair?…` pairs at launch (no tap on the open-link prompt).
        if let s = UserDefaults.standard.string(forKey: "OneRoofPair"), let url = URL(string: s), let q = Pairing(url: url) {
            p = q
            Keychain.save(q)
        }
        pairing = p
        client = p.map(BridgeClient.init)
    }

    @MainActor
    func refresh() async {
        guard let client else { return }
        do {
            if !learnedHosts, let hello = try? await client.hello() {   // LAB-2503, once per launch
                learnedHosts = true
                if let hosts = hello.hosts, let p = pairing, p.adding(hosts) != p { pairing = p.adding(hosts) }
            }
            let (list, older) = try await client.sessions(older: includeOlder)
            sessions = list
            self.older = older
            error = nil
            loaded = true
        } catch {
            self.error = error.localizedDescription
            loaded = true
        }
    }

    func pair(_ url: URL) -> Bool {
        guard let p = Pairing(url: url) else { return false }
        pairing = p
        sessions = []
        loaded = false
        return true
    }

    func unpair() {
        pairing = nil
        sessions = []
        loaded = false
    }
}

@main
struct OneRoofPhoneApp: App {
    @State private var model = AppModel()
    @AppStorage("tab") private var tab: ListKind = .sessions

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
                            .badge(model.sessions.filter { !$0.shell && $0.needsYou }.count)
                            .tag(ListKind.sessions)
                        SessionsView(kind: .terminals)
                            .tabItem { Label("Terminals", systemImage: "apple.terminal") }
                            .tag(ListKind.terminals)
                    }
                    .task {
                        while !Task.isCancelled {
                            await model.refresh()
                            try? await Task.sleep(for: .seconds(3))
                        }
                    }
                }
            }
            .environment(model)
            .onOpenURL { url in _ = model.pair(url) }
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
