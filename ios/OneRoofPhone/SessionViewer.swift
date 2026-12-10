import Network
import SwiftUI
import UIKit
import WebKit

// LAB-2892 · The Viewer on the iPhone and the iPad (the iPad compiles this file too): a browser inside the session
// that loads pages THROUGH the Mac (LAB-2891). The helper (roof-bridge 0.17.0) runs an authenticated proxy; the web
// view's data store points at it (iOS 17 proxyConfigurations), so a page keeps its real address
// (http://localhost:5173, https://grafana.corp) and every request leaves from the Mac: a page that calls another
// localhost port works, and so does a host only the Mac's VPN reaches. A helper before 0.17.0 has no proxy: the
// Viewer falls back to the per-port previews (LAB-2666) for the session's servers.

struct ViewerOffer: Codable, Hashable, Identifiable {
    let url: String
    let source: String   // "server" | "printed"
    let command: String?
    var id: String { url }
    var isServer: Bool { source == "server" }
    /// "localhost:5173/admin" or "grafana.corp/d/1".
    var label: String { ViewerAddress.short(url) }
}

struct ViewerOffers: Codable { let offers: [ViewerOffer] }

/// The proxy the helper runs for the Viewer.
struct BrowseProxy: Codable, Equatable {
    let host: String
    let port: Int
    let user: String
    let password: String
}

extension BridgeClient {
    func viewerOffers(_ id: String) async throws -> [ViewerOffer] { try await (request("GET", "/api/sessions/\(id)/viewer") as ViewerOffers).offers }

    /// The Mac's Viewer proxy, at the address this phone reached the Mac on (the helper's Host guess is only a fallback).
    func browseProxy() async throws -> BrowseProxy {
        let p: BrowseProxy = try await request("POST", "/api/browse")
        let h = host.flatMap { $0 == Self.relayMarker ? nil : $0 } ?? p.host
        return BrowseProxy(host: Self.bare(h), port: p.port, user: p.user, password: p.password)
    }

    /// "mac.local:3972" → "mac.local", "[fd7a::1]:3972" → "fd7a::1".
    static func bare(_ h: String) -> String {
        if h.hasPrefix("["), let end = h.firstIndex(of: "]") { return String(h[h.index(after: h.startIndex)..<end]) }
        let parts = h.split(separator: ":")
        return parts.count == 2 ? String(parts[0]) : h
    }
}

enum ViewerAddress {
    /// What the owner typed: "3000" → http://localhost:3000/, "localhost:5173/x" → http://…, "grafana.corp" → https://….
    static func url(_ typed: String) -> String? {
        let s = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.contains(" ") else { return nil }
        if let n = Int(s.hasPrefix(":") ? String(s.dropFirst()) : s), (1...65535).contains(n) { return "http://localhost:\(n)/" }
        let lower = s.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return URL(string: s) != nil ? s : nil }
        if s.contains("://") { return nil }
        let host = String(s.split(separator: "/").first ?? "").split(separator: ":").first.map(String.init) ?? ""
        guard !host.isEmpty else { return nil }
        let local = host == "localhost" || host.hasSuffix(".local") || host.allSatisfy { $0.isNumber || $0 == "." } || !host.contains(".")
        return (local ? "http://" : "https://") + s
    }

    static func short(_ s: String) -> String {
        guard let c = URLComponents(string: s), let h = c.host else { return s }
        return h + (c.port.map { ":\($0)" } ?? "") + (c.path == "/" ? "" : c.path) + (c.query.map { "?" + $0 } ?? "")
    }

    /// WebKit never sends localhost / 127.0.0.1 / [::1] to a proxy (on a phone they are the phone), so the Viewer asks
    /// for the Mac's localhost by this name; the helper's proxy connects to the Mac's own localhost (bridge/browse.py).
    static let macAlias = "mac.localhost"
    static let loopback: Set<String> = ["localhost", "127.0.0.1", "0.0.0.0", "::1", "[::1]"]

    /// http://localhost:5173/x → http://mac.localhost:5173/x (other addresses unchanged).
    static func toMac(_ s: String) -> String {
        guard var c = URLComponents(string: s), let h = c.host?.lowercased(), loopback.contains(h) else { return s }
        c.host = macAlias
        return c.string ?? s
    }

    /// What the address bar shows: the Mac's localhost as localhost.
    static func forDisplay(_ s: String) -> String {
        guard var c = URLComponents(string: s), c.host?.lowercased() == macAlias else { return s }
        c.host = "localhost"
        return c.string ?? s
    }

    /// Runs first in every frame: the page's own fetch, XMLHttpRequest, WebSocket and EventSource calls to localhost
    /// go to the Mac's localhost too (a UI on :5173 calling its API on :8000).
    static let pageScript = """
    (function(){var A='mac.localhost',L=/^(localhost|127\\.0\\.0\\.1|0\\.0\\.0\\.0|\\[::1\\])$/i;
    function fix(u){try{var x=new URL(u,location.href);if(L.test(x.hostname)){x.hostname=A;return x.toString();}}catch(e){}return u;}
    var f=window.fetch;if(f){window.fetch=function(i,o){if(typeof i==='string'||i instanceof URL){i=fix(String(i));}
    else if(i&&i.url){var n=fix(i.url);if(n!==i.url){i=new Request(n,i);}}return f.call(this,i,o);};}
    var xo=XMLHttpRequest.prototype.open;XMLHttpRequest.prototype.open=function(m,u){arguments[1]=fix(String(u));return xo.apply(this,arguments);};
    var W=window.WebSocket;if(W){var P=function(u,p){u=fix(String(u));return p===undefined?new W(u):new W(u,p);};
    P.prototype=W.prototype;['CONNECTING','OPEN','CLOSING','CLOSED'].forEach(function(k){P[k]=W[k];});window.WebSocket=P;}
    var E=window.EventSource;if(E){var Q=function(u,c){return new E(fix(String(u)),c);};Q.prototype=E.prototype;window.EventSource=Q;}})();
    """

    static func isLocal(_ s: String) -> Bool {
        let h = URLComponents(string: s)?.host?.lowercased() ?? ""
        return h == "localhost" || h.hasSuffix(".localhost") || h == "127.0.0.1"
    }
}

/// One shared data store for every Viewer page: sign-ins stay between pages; its proxy follows the Mac in front.
@MainActor
enum ViewerStore {
    private static let id = UUID(uuidString: "6B0E4C1A-2F6D-4C8B-9E31-0F1E2D3C4B5A")!
    static func store(for proxy: BrowseProxy) -> WKWebsiteDataStore {
        let s = WKWebsiteDataStore(forIdentifier: id)
        var c = ProxyConfiguration(httpCONNECTProxy: .hostPort(host: NWEndpoint.Host(proxy.host), port: NWEndpoint.Port(integerLiteral: UInt16(proxy.port))))
        c.applyCredential(username: proxy.user, password: proxy.password)
        // localhost, 127.0.0.1 and *.local are proxied too: "localhost" means the Mac here, never this phone.
        c.allowFailover = false
        s.proxyConfigurations = [c]
        return s
    }
}

/// The Viewer for a session: what it serves and printed, an address bar, and the page.
struct SessionViewerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: RemoteSession
    let initialURL: String?
    @State private var offers: [ViewerOffer]?
    @State private var error: String?
    @State private var address = ""
    @State private var opened: ViewerTarget?

    init(session: RemoteSession, initialURL: String? = nil) {
        self.session = session
        self.initialURL = initialURL
    }

    var body: some View {
        NavigationStack {
            if let initialURL {
                ViewerBrowser(client: model.client(for: session), start: initialURL)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            } else {
                addressList
            }
        }
    }

    private var addressList: some View {
        List {
            Section {
                HStack {
                    Image(systemName: "globe").foregroundStyle(.secondary)
                    TextField("Address, or a port such as 3000", text: $address)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        .font(.callout.monospaced()).submitLabel(.go).onSubmit { go() }
                    if !address.isEmpty { Button("Open") { go() }.buttonStyle(.borderless) }
                }
            } footer: {
                Text("Pages load through your Mac: localhost is the Mac's, and hosts its VPN reaches work too.")
            }
            Section("In this session") {
                if let offers {
                    if offers.isEmpty {
                        Text("Nothing from this session is serving or printed an address yet. Start a dev server in the session and pull to refresh.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(offers) { o in
                        Button { opened = ViewerTarget(url: o.url, offer: o) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: o.isServer ? "server.rack" : "globe").frame(width: 22).foregroundStyle(.tint)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(o.label).font(.callout.monospaced()).foregroundStyle(.primary).lineLimit(1)
                                    Text(o.isServer ? "served by \(o.command ?? "a process") in this session" : "printed in this session")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } else if let error { Text(error).foregroundStyle(.orange) } else { ProgressView() }
            }
        }
        .navigationTitle("Viewer")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .task { await load() }
        .refreshable { await load() }
        .navigationDestination(item: $opened) { t in
            ViewerBrowser(client: model.client(for: session), start: t.url,
                          fallbackPort: t.offer?.isServer == true ? URLComponents(string: t.url)?.port : nil)
        }
    }

    private func load() async {
        guard let c = model.client(for: session) else { return }
        do { offers = try await c.viewerOffers(session.id); error = nil }
        catch {
            // A helper before 0.17.0: its listening ports only (LAB-2666).
            if let ports = try? await c.ports(session.id) {
                offers = ports.map { ViewerOffer(url: "http://localhost:\($0.port)/", source: "server", command: $0.command) }
                self.error = nil
            } else { self.error = error.localizedDescription }
        }
    }

    private func go() {
        guard let u = ViewerAddress.url(address) else { return }
        opened = ViewerTarget(url: u, offer: nil)
    }
}

struct ViewerTarget: Hashable, Identifiable {
    let url: String
    let offer: ViewerOffer?
    var id: String { url }
}

/// A browser through the Mac: back, forward, reload, an address bar, open in Safari. Used by the session Viewer and
/// the iPad's Localhost list.
struct ViewerBrowser: View {
    let client: BridgeClient?
    let start: String
    /// A helper without the proxy: open this localhost port through its per-port preview instead.
    var fallbackPort: Int? = nil
    @StateObject private var page = ViewerPageModel()
    @State private var address = ""
    @State private var problem: String?
    @FocusState private var editing: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { page.web?.goBack() } label: { Image(systemName: "chevron.left") }.disabled(!page.canGoBack)
                Button { page.web?.goForward() } label: { Image(systemName: "chevron.right") }.disabled(!page.canGoForward)
                TextField("Address", text: $address)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .font(.footnote.monospaced()).submitLabel(.go).focused($editing)
                    .onSubmit {
                        guard let typed = ViewerAddress.url(address) else { return }
                        if let u = URL(string: page.throughMac ? ViewerAddress.toMac(typed) : typed) { page.web?.load(URLRequest(url: u)) }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(.secondarySystemBackground)))
                Button { if page.isLoading { page.web?.stopLoading() } else { page.web?.reload() } } label: {
                    Image(systemName: page.isLoading ? "xmark" : "arrow.clockwise")
                }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 12).padding(.vertical, 8)
            if page.isLoading { ProgressView(value: page.progress).progressViewStyle(.linear) }
            ZStack {
                if let web = page.web { ViewerWebHost(web: web) }
                if let problem {
                    VStack(spacing: 10) {
                        Image(systemName: "wifi.exclamationmark").font(.largeTitle).foregroundStyle(.secondary)
                        Text(problem).multilineTextAlignment(.center).foregroundStyle(.secondary)
                    }
                    .padding(32)
                } else if page.web == nil { ProgressView() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle(page.title.isEmpty ? ViewerAddress.short(start) : page.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { if let u = page.web?.url { UIPasteboard.general.url = u } } label: { Image(systemName: "doc.on.doc") }
                    .accessibilityLabel("Copy address")
            }
        }
        .onChange(of: page.url) { _, u in if !editing { address = u.map { ViewerAddress.forDisplay($0.absoluteString) } ?? address } }
        .task { await open() }
    }

    private func open() async {
        address = start
        guard page.web == nil, let client else { if client == nil { problem = "No Mac is paired." }; return }
        do {
            let proxy = try await client.browseProxy()
            page.make(store: ViewerStore.store(for: proxy), throughMac: true)
            if let u = URL(string: ViewerAddress.toMac(start)) { page.web?.load(URLRequest(url: u)) }
        } catch {
            if let port = fallbackPort ?? (ViewerAddress.isLocal(start) ? URLComponents(string: start)?.port : nil),
               let base = try? await client.preview(port: port), var c = URLComponents(url: base, resolvingAgainstBaseURL: false) {
                c.path = URLComponents(string: start).map { $0.path.isEmpty ? "/" : $0.path } ?? "/"   // the key query stays; the cookie takes over
                guard let u = c.url else { return }
                page.make(store: .default())   // the per-port preview: the Mac answers at its own address
                page.web?.load(URLRequest(url: u))
                return
            }
            let m = error.localizedDescription
            problem = m.contains("same network") || m.contains("relay")
                ? "The Viewer needs your Mac on the same Wi-Fi or on Tailscale. Through the relay it only carries the app, not web pages (yet)."
                : "Could not start the Viewer on the Mac: \(m)"
        }
    }
}

/// Owns the page's web view and mirrors its state for SwiftUI.
@MainActor
final class ViewerPageModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    @Published private(set) var web: WKWebView?
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var isLoading = false
    @Published var progress = 0.0
    @Published var title = ""
    @Published var url: URL?
    /// Pages load through the Mac's proxy (localhost is rewritten to the Mac's); false on the per-port preview.
    private(set) var throughMac = false
    private var watches: [NSKeyValueObservation] = []

    func make(store: WKWebsiteDataStore, throughMac: Bool = false) {
        self.throughMac = throughMac
        let c = WKWebViewConfiguration()
        c.websiteDataStore = store
        if throughMac {
            c.userContentController.addUserScript(WKUserScript(source: ViewerAddress.pageScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        c.allowsInlineMediaPlayback = true
        let w = WKWebView(frame: .zero, configuration: c)
        w.allowsBackForwardNavigationGestures = true
        w.isInspectable = true
        w.navigationDelegate = self
        w.uiDelegate = self
        watches = [
            w.observe(\.canGoBack) { [weak self] v, _ in Task { @MainActor in self?.canGoBack = v.canGoBack } },
            w.observe(\.canGoForward) { [weak self] v, _ in Task { @MainActor in self?.canGoForward = v.canGoForward } },
            w.observe(\.isLoading) { [weak self] v, _ in Task { @MainActor in self?.isLoading = v.isLoading } },
            w.observe(\.estimatedProgress) { [weak self] v, _ in Task { @MainActor in self?.progress = v.estimatedProgress } },
            w.observe(\.title) { [weak self] v, _ in Task { @MainActor in self?.title = v.title ?? "" } },
            w.observe(\.url) { [weak self] v, _ in Task { @MainActor in self?.url = v.url } },
        ]
        web = w
    }

    /// A link or redirect to localhost: load the Mac's localhost instead (the proxy never sees loopback).
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        if throughMac, let u = navigationAction.request.url, navigationAction.targetFrame?.isMainFrame != false {
            let fixed = ViewerAddress.toMac(u.absoluteString)
            if fixed != u.absoluteString, let f = URL(string: fixed) {
                decisionHandler(.cancel)
                webView.load(URLRequest(url: f))
                return
            }
        }
        decisionHandler(.allow)
    }

    // target=_blank: open in this same page (one page per screen on the phone).
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
    }
}

struct ViewerWebHost: UIViewRepresentable {
    let web: WKWebView
    func makeUIView(context: Context) -> WKWebView { web }
    func updateUIView(_ w: WKWebView, context: Context) {}
}

