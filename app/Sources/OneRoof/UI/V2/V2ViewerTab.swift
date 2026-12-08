import AppKit
import Combine
import SwiftUI
import WebKit
import OneRoofCore

// LAB-2889 · LAB-2890 · The Viewer: a browser inside the session, the tab after Subagents. It opens what the session
// runs (the servers its processes listen on, the addresses it printed) and anything the Mac can reach (localhost, the
// LAN, a VPN), without a separate browser window. A link clicked in the session's terminal opens here (⌥-click: the
// default browser). Pages are kept per session and their web views stay alive while you switch tabs.

/// The Viewer's state for every session: open pages (saved), what each session offers (polled), and the web views.
/// Main thread only, like AppModel.
final class WebViewerHub: ObservableObject {
    static let shared = WebViewerHub()

    /// Session id → its open pages. Saved in `webViewer.tabs.v1`.
    @Published private(set) var tabs: [String: WebViewerTabs] = [:]
    /// Session id → what the Viewer offers (servers first, then printed addresses).
    @Published private(set) var offers: [String: [WebViewerOffer]] = [:]
    /// Bumped when a web view's back/forward/loading state changes, so the toolbar redraws.
    @Published private(set) var navTick = 0

    private var views: [String: ViewerWebView] = [:]
    private var watched: (session: String, roots: () -> [Int32], panes: () -> [String])?
    private var timer: Timer?
    private var polling = false
    private static let key = "webViewer.tabs.v1"
    static let pollSeconds: TimeInterval = 5

    private init() {
        if !SelfTest.isActive, let d = Prefs.defaults.data(forKey: Self.key),
           let t = try? JSONDecoder().decode([String: WebViewerTabs].self, from: d) { tabs = t }
    }

    private func save() {
        guard !SelfTest.isActive, let d = try? JSONEncoder().encode(tabs) else { return }
        Prefs.defaults.set(d, forKey: Self.key)
    }

    func tabs(_ session: String) -> WebViewerTabs { tabs[session] ?? WebViewerTabs() }

    func open(_ url: String, in session: String, replace: Bool = false) {
        var t = tabs(session)
        let id = t.open(url, replace: replace)
        tabs[session] = t
        save()
        if let v = views[id], v.url?.absoluteString != url, let u = URL(string: url) { v.load(URLRequest(url: u)) }
    }

    func select(_ id: String, in session: String) {
        var t = tabs(session); t.selected = id; tabs[session] = t; save()
    }

    func close(_ id: String, in session: String) {
        var t = tabs(session); t.close(id); tabs[session] = t; save()
        if let v = views.removeValue(forKey: id) { v.stopLoading(); v.removeFromSuperview() }
    }

    fileprivate func update(_ id: String, in session: String, url: String?, title: String?) {
        guard var t = tabs[session], t.pages.contains(where: { $0.id == id }) else { return }
        let before = t
        t.update(id, url: url, title: title)
        if t != before { tabs[session] = t; save() }
    }

    fileprivate func bump() { navTick &+= 1 }

    /// The page's web view, made once and kept (switching tabs or sessions never reloads a page).
    func webView(for page: WebViewerPage, session: String) -> ViewerWebView {
        if let v = views[page.id] { return v }
        let v = ViewerWebView(pageId: page.id, session: session, hub: self)
        views[page.id] = v
        if let u = URL(string: page.url) { v.load(URLRequest(url: u)) }
        return v
    }

    // MARK: What the session offers (LAB-2890)

    /// Poll one session (the one in front): its processes' listening ports and the addresses its panes printed.
    func watch(session: String, roots: @escaping () -> [Int32], panes: @escaping () -> [String], runtime: SessionRuntime) {
        if watched?.session == session, timer != nil { return }
        watched = (session, roots, panes)
        timer?.invalidate()
        refresh(runtime: runtime)
        timer = Timer.scheduledTimer(withTimeInterval: Self.pollSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh(runtime: runtime) }
        }
    }

    func refresh(runtime: SessionRuntime) {
        guard let w = watched, !polling else { return }
        polling = true
        let roots = w.roots(), panes = w.panes(), session = w.session
        DispatchQueue.global(qos: .utility).async {
            let found = Self.detect(roots: roots, panes: panes, runtime: runtime)
            DispatchQueue.main.async {
                self.polling = false
                if self.offers[session] != found { self.offers[session] = found }
            }
        }
    }

    static func detect(roots: [Int32], panes: [String], runtime: SessionRuntime) -> [WebViewerOffer] {
        var ports: [ListeningPort] = []
        if !roots.isEmpty {
            let lsof = Foundations.run("/usr/sbin/lsof", ListeningPorts.lsofArgs, timeout: 5).1
            let ps = Foundations.run("/bin/ps", ListeningPorts.psArgs, timeout: 3).1
            ports = ListeningPorts.forSession(roots: roots, lsof: lsof, ps: ps, exclude: Set(3980..<4000).union(3940..<3950))   // the helper's previews and Viewer proxy
        }
        var printed: [String] = []
        for p in panes {
            for u in WebViewerLinks.extract((try? runtime.read(pane: p, lines: 400)) ?? "") where !printed.contains(u) { printed.append(u) }
        }
        return WebViewerOffers.merge(ports: ports, printed: printed)
    }
}

/// A page's web view: reports its address and title to the hub, opens new-window links as Viewer pages.
final class ViewerWebView: WKWebView, WKNavigationDelegate, WKUIDelegate {
    let pageId: String
    let session: String
    private weak var hub: WebViewerHub?
    private var watches: [NSKeyValueObservation] = []
    @Published var lastError: String?

    init(pageId: String, session: String, hub: WebViewerHub) {
        self.pageId = pageId; self.session = session; self.hub = hub
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .default()   // sign-ins stay between pages and launches
        c.preferences.isElementFullscreenEnabled = true
        super.init(frame: .zero, configuration: c)
        navigationDelegate = self
        uiDelegate = self
        allowsBackForwardNavigationGestures = true
        allowsMagnification = true
        isInspectable = true   // Develop › Web Inspector works on the page, as in Safari
        let report: (ViewerWebView) -> Void = { v in
            Task { @MainActor in
                v.hub?.update(v.pageId, in: v.session, url: v.url?.absoluteString, title: v.title)
                v.hub?.bump()
            }
        }
        watches = [observe(\.url) { v, _ in report(v) }, observe(\.title) { v, _ in report(v) },
                   observe(\.canGoBack) { v, _ in report(v) }, observe(\.canGoForward) { v, _ in report(v) },
                   observe(\.isLoading) { v, _ in report(v) }]
    }

    required init?(coder: NSCoder) { nil }

    // target=_blank and window.open: a new page in this session's Viewer.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = navigationAction.request.url?.absoluteString { Task { @MainActor in hub?.open(u, in: session) } }
        return nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        // mailto:, zoommtg: and the like go to their apps; the web stays here.
        if let u = navigationAction.request.url, let s = u.scheme?.lowercased(), !["http", "https", "about", "blob", "data"].contains(s) {
            NSWorkspace.shared.open(u)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { lastError = nil }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { fail(error) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail(error) }

    private func fail(_ error: Error) {
        let e = error as NSError
        guard e.code != NSURLErrorCancelled else { return }
        lastError = e.localizedDescription
        Task { @MainActor in hub?.bump() }
    }

    // JavaScript alert/confirm: shown as sheets, so a page's dialog never blocks the app.
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor @Sendable () -> Void) {
        let a = NSAlert(); a.messageText = frame.request.url?.host ?? "Page"; a.informativeText = message
        if let w = window { a.beginSheetModal(for: w) { _ in completionHandler() } } else { completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor @Sendable (Bool) -> Void) {
        let a = NSAlert(); a.messageText = frame.request.url?.host ?? "Page"; a.informativeText = message
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        if let w = window { a.beginSheetModal(for: w) { completionHandler($0 == .alertFirstButtonReturn) } } else { completionHandler(false) }
    }
}

extension AppModel {
    /// The session whose Viewer a window shows: the selected session, or the session a selected Shell tab belongs to.
    func viewerSession(in w: WindowState) -> BoardItem? {
        let sel = w.selectedId.flatMap { item($0) }
        return sel.flatMap { s in Board.isTerminal(s.session) ? s.session.parentSessionId.flatMap { item($0) } : nil } ?? sel
    }

    /// The session and the terminals opened from it: the processes whose servers count as the session's.
    func viewerRoots(_ i: BoardItem, in w: WindowState) -> [Int32] {
        let all = [i] + (terminals(in: w).tabs[i.id] ?? [])
        return all.compactMap { x in (x.liveAgent ?? x.endedShell).flatMap { lastSnapshotSessions[$0]?.pid } }
    }

    func viewerPanes(_ i: BoardItem, in w: WindowState) -> [String] {
        ([i] + (terminals(in: w).tabs[i.id] ?? [])).compactMap { $0.paneId ?? $0.endedShell }
    }

    /// Start (or move) the Viewer's polling to the window's session.
    func watchViewer(in w: WindowState) {
        guard let i = viewerSession(in: w) else { return }
        // Looked up again on every poll: the row changes (a starting session gets its pane and pid a moment later).
        let id = i.id
        WebViewerHub.shared.watch(session: id, roots: { [weak self] in self?.item(id).map { self?.viewerRoots($0, in: w) ?? [] } ?? [] },
                                  panes: { [weak self] in self?.item(id).map { self?.viewerPanes($0, in: w) ?? [] } ?? [] }, runtime: runtime)
    }

    /// Open an address in a session's Viewer and bring the Viewer to the front (a terminal link, an offer, a menu).
    func openInWebViewer(_ url: String, session: BoardItem? = nil, in w: WindowState? = nil) {
        let win = w ?? active
        guard let i = session ?? viewerSession(in: win) else {
            if let u = URL(string: url) { NSWorkspace.shared.open(u) }   // no session: nowhere to keep the page
            return
        }
        if win.selectedId != i.id, !(viewerSession(in: win)?.id == i.id) { win.selectedId = i.id }
        WebViewerHub.shared.open(url, in: i.id)
        show(.web, in: win)
    }
}

/// The Viewer tab: page tabs, an address bar, what the session offers, and the page.
struct V2ViewerTab: View {
    @Environment(\.theme) private var t
    @ObservedObject var model: AppModel
    @ObservedObject var win: WindowState
    @ObservedObject private var hub = WebViewerHub.shared
    @State private var address = ""
    @State private var editing = false
    @FocusState private var addressFocused: Bool

    private var session: BoardItem? { model.viewerSession(in: win) }

    var body: some View {
        VStack(spacing: 0) {
            if let s = session {
                let tabs = hub.tabs(s.id)
                pageStrip(s, tabs)
                toolbar(s, tabs)
                Divider().overlay(t.separator.color)
                if let p = tabs.current {
                    ZStack(alignment: .top) {
                        ViewerWebHost(view: hub.webView(for: p, session: s.id)).id(p.id)
                        if let e = hub.webView(for: p, session: s.id).lastError { errorCard(e, url: p.url) }
                    }
                } else {
                    start(s)
                }
            } else {
                empty("Pick a session", "The Viewer shows the pages a session is building: its dev servers, the addresses it printed, and anything this Mac can reach.")
            }
        }
        .background(t.window.color)
        .onAppear { model.watchViewer(in: win); syncAddress() }
        .onChange(of: session?.id) { _, _ in model.watchViewer(in: win); syncAddress() }
        .onChange(of: hub.navTick) { _, _ in if !editing { syncAddress() } }
        .onChange(of: session.map { hub.tabs($0.id).selected }) { _, _ in syncAddress() }
    }

    private func current(_ s: BoardItem) -> ViewerWebView? {
        hub.tabs(s.id).current.map { hub.webView(for: $0, session: s.id) }
    }

    private func syncAddress() {
        guard let s = session else { address = ""; return }
        address = current(s)?.url?.absoluteString ?? hub.tabs(s.id).current?.url ?? ""
    }

    // MARK: Page tabs

    @ViewBuilder private func pageStrip(_ s: BoardItem, _ tabs: WebViewerTabs) -> some View {
        if tabs.pages.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(tabs.pages) { p in pageTab(p, on: p.id == tabs.current?.id, session: s.id) }
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
            }
            .frame(height: 34)
        }
    }

    private func pageTab(_ p: WebViewerPage, on: Bool, session: String) -> some View {
        HStack(spacing: 6) {
            Text(p.title.isEmpty ? WebViewerLinks.short(p.url) : p.title).ui(11.5, on ? .semibold : .regular)
                .foregroundStyle(on ? t.text.color : t.text2.color).lineLimit(1).frame(maxWidth: 180, alignment: .leading)
            Button { hub.close(p.id, in: session) } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                .buttonStyle(.plain).foregroundStyle(t.text3.color).help("Close this page").accessibilityLabel("Close \(p.title)")
        }
        .padding(.horizontal, 10).frame(height: 24)
        .background(Capsule().fill(on ? t.surface.color : .clear))
        .overlay(Capsule().strokeBorder(t.separator.color.opacity(on ? 1 : 0.5)))
        .contentShape(Capsule())
        .onTapGesture { hub.select(p.id, in: session) }
        .help(p.url)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel((p.title.isEmpty ? p.url : p.title) + (on ? ", selected" : ""))
    }

    // MARK: Address bar and offers

    private func toolbar(_ s: BoardItem, _ tabs: WebViewerTabs) -> some View {
        let v = current(s)
        _ = hub.navTick
        return VStack(spacing: 6) {
            HStack(spacing: 6) {
                navButton("chevron.left", "Back", enabled: v?.canGoBack == true) { v?.goBack() }
                navButton("chevron.right", "Forward", enabled: v?.canGoForward == true) { v?.goForward() }
                navButton(v?.isLoading == true ? "xmark" : "arrow.clockwise", v?.isLoading == true ? "Stop" : "Reload", enabled: v != nil) {
                    if v?.isLoading == true { v?.stopLoading() } else { v?.reload() }
                }
                HStack(spacing: 6) {
                    Image(systemName: lockSymbol(v)).font(.system(size: 10, weight: .semibold)).foregroundStyle(t.text3.color)
                    TextField("Address, or a port such as 3000", text: $address, onEditingChanged: { editing = $0 })
                        .textFieldStyle(.plain).ui(12, mono: true).foregroundStyle(t.text.color)
                        .focused($addressFocused)
                        .onSubmit { go(s, newPage: NSEvent.modifierFlags.contains(.command)) }
                        .accessibilityLabel("Address")
                }
                .padding(.horizontal, 10).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: Radius.button, style: .continuous).fill(t.surface.color))
                .overlay(RoundedRectangle(cornerRadius: Radius.button, style: .continuous)
                    .strokeBorder(addressFocused ? t.accent.color : t.separator.color, lineWidth: addressFocused ? 2 : 1))
                navButton("plus", "New page (⌘↩ in the address bar)", enabled: true) {
                    if let u = WebViewerAddress.url(address) { hub.open(u, in: s.id) } else { addressFocused = true }
                }
                navButton("arrow.up.right.square", "Open in the default browser", enabled: v?.url != nil) {
                    if let u = v?.url { NSWorkspace.shared.open(u) }
                }
            }
            offersRow(s)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
    }

    private func lockSymbol(_ v: ViewerWebView?) -> String {
        guard let u = v?.url else { return "globe" }
        return u.scheme == "https" ? (v?.hasOnlySecureContent == true ? "lock.fill" : "lock.open") : "globe"
    }

    private func go(_ s: BoardItem, newPage: Bool) {
        guard let u = WebViewerAddress.url(address) else { NSSound.beep(); return }
        address = u
        hub.open(u, in: s.id, replace: !newPage)
        addressFocused = false
    }

    @ViewBuilder private func offersRow(_ s: BoardItem) -> some View {
        let list = hub.offers[s.id] ?? []
        if !list.isEmpty {
            HStack(spacing: 6) {
                Text("IN THIS SESSION").ui(9.5, .semibold, mono: true).foregroundStyle(t.text3.color).fixedSize()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) { ForEach(list) { o in offerChip(o, session: s) } }
                }
            }
        }
    }

    private func offerChip(_ o: WebViewerOffer, session s: BoardItem) -> some View {
        let open = hub.tabs(s.id).pages.contains { $0.url == o.url }
        let server: String? = { if case .server(let c) = o.source { return c } else { return nil } }()
        return Button { hub.open(o.url, in: s.id) } label: {
            HStack(spacing: 5) {
                Circle().fill(server != nil ? t.statusDone.color : t.text3.color).frame(width: 6, height: 6)
                Text(o.label).ui(11, mono: true).lineLimit(1)
                if let server { Text(server).ui(10).foregroundStyle(t.text3.color).lineLimit(1) }
            }
            .foregroundStyle(open ? t.text.color : t.text2.color)
            .padding(.horizontal, 9).frame(height: 22)
            .background(Capsule().fill(open ? t.surface.color : .clear))
            .overlay(Capsule().strokeBorder(t.separator.color))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(server.map { "\(o.url) · served by \($0) in this session" } ?? "\(o.url) · printed in this session")
        .accessibilityLabel("Open \(o.label)" + (server.map { ", served by \($0)" } ?? ", printed in this session"))
    }

    private func navButton(_ symbol: String, _ help: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                .frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(enabled ? t.text2.color : t.text3.color.opacity(0.5)).disabled(!enabled)
        .help(help).accessibilityLabel(help)
    }

    // MARK: Start page, errors

    private func start(_ s: BoardItem) -> some View {
        let list = hub.offers[s.id] ?? []
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Viewer").ui(20, .semibold).foregroundStyle(t.text.color)
                Text("A browser inside this session. Type an address or a port above, click a link in the terminal, or open what the session is running.")
                    .ui(12.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                if list.isEmpty {
                    Text("Nothing from this session is serving or printed an address yet. Start a dev server in the session or in one of its Shell tabs and it shows up here within a few seconds.")
                        .ui(12).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(list) { o in
                            Button { hub.open(o.url, in: s.id) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: o.isLocal ? "server.rack" : "globe").frame(width: 18).foregroundStyle(t.accent.color)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(o.label).ui(13, .semibold, mono: true).foregroundStyle(t.text.color)
                                        Text({ if case .server(let c) = o.source { return "served by \(c) in this session" } else { return "printed in this session" } }())
                                            .ui(11).foregroundStyle(t.text3.color)
                                    }
                                    Spacer()
                                    Text("Open →").ui(11.5, .medium).foregroundStyle(t.accentText.color)
                                }
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(t.surface.color))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Open \(o.label)")
                        }
                    }
                }
                Text("⌥-click a link in the terminal to open it in your default browser instead.").ui(11).foregroundStyle(t.text3.color)
            }
            .frame(maxWidth: 620, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity)
        }
    }

    private func errorCard(_ e: String, url: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Could not open \(WebViewerLinks.short(url))").ui(13, .semibold).foregroundStyle(t.text.color)
            Text(e).ui(12).foregroundStyle(t.text2.color)
            if WebViewerLinks.isLocal(url) {
                Text("Is the server still running? Check the session's terminal.").ui(11.5).foregroundStyle(t.text3.color)
            }
        }
        .padding(14)
        .frame(maxWidth: 520, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(t.surface.color))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(t.separator.color))
        .padding(.top, 40)
    }

    private func empty(_ title: String, _ body: String) -> some View {
        VStack(spacing: 8) {
            Text(title).ui(16, .semibold).foregroundStyle(t.text.color)
            Text(body).ui(12.5).foregroundStyle(t.text2.color).multilineTextAlignment(.center).frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Hosts a kept web view: SwiftUI moves the same view between containers instead of making a new one.
struct ViewerWebHost: NSViewRepresentable {
    let view: ViewerWebView
    func makeNSView(context: Context) -> NSView {
        let box = NSView()
        attach(to: box)
        return box
    }
    func updateNSView(_ box: NSView, context: Context) { if view.superview !== box { attach(to: box) } }
    private func attach(to box: NSView) {
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(view)
        NSLayoutConstraint.activate([view.topAnchor.constraint(equalTo: box.topAnchor), view.bottomAnchor.constraint(equalTo: box.bottomAnchor),
                                     view.leadingAnchor.constraint(equalTo: box.leadingAnchor), view.trailingAnchor.constraint(equalTo: box.trailingAnchor)])
    }
}

