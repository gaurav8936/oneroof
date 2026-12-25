import SwiftUI

// One Roof's entry point, one universal app (LAB-2877, owner 2026-12-08): on an iPhone the tabs below, on an iPad the
// iPad shell (../OneRoofPad, PadAppRoot: the Mac's rail with its 16 places). Same model, pairing, alerts and look.

@main
struct OneRoofPhoneApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()
    @AppStorage("tab") private var tab: ListKind = .sessions
    @AppStorage("filesSeenAt") private var filesSeenAt: Double = 0
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue   // LAB-2785

    /// ONR-52 · the simulator battery (`-OneRoofUITest YES` only), once the app is really launched (not in a prewarmed
    /// process, which has no launch arguments): no UIKit animations (SwiftTerm's blinking cursor repeats forever, so
    /// the app never went idle and XCUITest waited 60 s before every gesture), and a marker the test waits for.
    static func startUITestMode() {
        guard UserDefaults.standard.bool(forKey: "OneRoofUITest") else { return }
        UIView.setAnimationsEnabled(false)
        if let p = UserDefaults.standard.string(forKey: "OneRoofUITestFile") {
            try? "ready".write(toFile: p + ".ready", atomically: true, encoding: .utf8)
        }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if UIDevice.current.userInterfaceIdiom == .pad {
                    PadAppRoot()
                } else if model.pairing == nil {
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
            .onAppear { Self.startUITestMode() }   // ONR-52: after the real launch (never in a prewarmed process)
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
