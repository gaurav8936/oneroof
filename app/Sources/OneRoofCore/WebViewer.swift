import Foundation

// LAB-2889 / LAB-2890 · The Viewer: a browser inside the session. Pure logic only (no AppKit, no WebKit), so it is
// unit-tested: the addresses a session printed, the servers its processes listen on, what the Viewer offers, the
// pages open per session, and what a typed address means. The views live in `UI/V2/V2ViewerTab.swift`.

/// http(s) addresses in a terminal's text: what a dev server or an agent printed ("Local: http://localhost:5173/").
public enum WebViewerLinks {
    /// ESC [ … letter (CSI) and ESC ] … BEL / ESC \ (OSC, e.g. OSC 8 hyperlinks), which can wrap a printed address.
    private static let ansi = try! NSRegularExpression(pattern: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]|\u{1B}\\][^\u{07}\u{1B}]*(\u{07}|\u{1B}\\\\)")
    private static let url = try! NSRegularExpression(pattern: "https?://[^\\s<>\"'`|\\\\^{}]+", options: [.caseInsensitive])
    /// Characters that end a sentence or close a bracket around an address, not part of it.
    private static let trailing = CharacterSet(charactersIn: ".,;:!?)]}>'\"*`")

    /// Every address in `text`, normalised, newest (last printed) first, each once.
    public static func extract(_ text: String) -> [String] {
        let plain = ansi.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        var out: [String] = [], seen = Set<String>()
        for m in url.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)).reversed() {
            guard let r = Range(m.range, in: plain), let n = normalise(String(plain[r])), seen.insert(n).inserted else { continue }
            out.append(n)
        }
        return out
    }

    /// One printed address as the Viewer opens it: trailing punctuation dropped (a ")" only when unbalanced),
    /// 0.0.0.0 / 127.0.0.1 / [::] / [::1] read as localhost (a server "listening on 0.0.0.0" is reached at localhost),
    /// nil when it has no host.
    public static func normalise(_ raw: String) -> String? {
        var s = raw
        while let last = s.unicodeScalars.last, trailing.contains(last) {
            if last == ")", s.filter({ $0 == "(" }).count >= s.filter({ $0 == ")" }).count { break }
            s.removeLast()
        }
        guard var c = URLComponents(string: s), let host = c.host, !host.isEmpty,
              let scheme = c.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        c.scheme = scheme
        if ["0.0.0.0", "127.0.0.1", "::", "::1", "[::]", "[::1]"].contains(host.lowercased()) { c.host = "localhost" }
        else { c.host = host.lowercased() }
        if c.path.isEmpty { c.path = "/" }
        return c.string
    }

    /// True for an address on this Mac (localhost, a loopback address or `*.localhost`).
    public static func isLocal(_ s: String) -> Bool {
        guard let h = URLComponents(string: s)?.host?.lowercased() else { return false }
        return h == "localhost" || h.hasSuffix(".localhost") || h == "127.0.0.1" || h == "0.0.0.0" || h == "::1" || h == "[::1]"
    }

    /// The port an address points at (the scheme's default when it names none).
    public static func port(_ s: String) -> Int? {
        guard let c = URLComponents(string: s) else { return nil }
        if let p = c.port { return p }
        switch c.scheme?.lowercased() { case "http": return 80; case "https": return 443; default: return nil }
    }

    /// "localhost:5173/admin" or "grafana.corp/d/x": the address without the scheme and the trailing slash.
    public static func short(_ s: String) -> String {
        guard let c = URLComponents(string: s), let h = c.host else { return s }
        var out = h + (c.port.map { ":\($0)" } ?? "")
        let path = c.path == "/" ? "" : c.path
        out += path + (c.query.map { "?" + $0 } ?? "")
        return out
    }
}

/// A TCP server listening on this Mac.
public struct ListeningPort: Equatable, Sendable, Hashable {
    public var port: Int
    public var pid: Int32
    public var command: String
    public init(port: Int, pid: Int32, command: String) { self.port = port; self.pid = pid; self.command = command }
}

/// Which servers a session's processes listen on (the Mac app's twin of the helper's `ports(sid)`, LAB-2666).
public enum ListeningPorts {
    /// `lsof -nP -iTCP -sTCP:LISTEN -Fpcn`: every listening TCP socket of this user, one field per line.
    public static let lsofArgs = ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fpcn"]
    public static let psArgs = ["-axo", "pid=,ppid="]

    /// lsof's -F output → one entry per port (the first process that holds it), sorted by port. Only sockets on
    /// loopback or on every address count: something bound to one LAN address only is not "localhost".
    public static func parse(_ raw: String) -> [ListeningPort] {
        var out: [Int: ListeningPort] = [:]
        var pid: Int32?, cmd = ""
        for line in raw.split(separator: "\n", omittingEmptySubsequences: true) {
            let tag = line.first, val = String(line.dropFirst())
            switch tag {
            case "p": pid = Int32(val); cmd = ""
            case "c": cmd = val
            case "n":
                guard let pid, let colon = val.lastIndex(of: ":") else { continue }
                let host = String(val[..<colon]), port = String(val[val.index(after: colon)...])
                guard ["127.0.0.1", "[::1]", "*", "localhost", "0.0.0.0", "[::]"].contains(host), let p = Int(port) else { continue }
                if out[p] == nil { out[p] = ListeningPort(port: p, pid: pid, command: cmd) }
            default: continue
            }
        }
        return out.values.sorted { $0.port < $1.port }
    }

    /// `roots` and every process below them, from `ps -axo pid=,ppid=`.
    public static func tree(roots: [Int32], ps: String) -> Set<Int32> {
        var kids: [Int32: [Int32]] = [:]
        for line in ps.split(separator: "\n") {
            let f = line.split(separator: " ", omittingEmptySubsequences: true)
            guard f.count == 2, let p = Int32(f[0]), let pp = Int32(f[1]) else { continue }
            kids[pp, default: []].append(p)
        }
        var seen = Set<Int32>(), todo = roots
        while let p = todo.popLast() {
            guard seen.insert(p).inserted else { continue }
            todo.append(contentsOf: kids[p] ?? [])
        }
        return seen
    }

    /// The listening ports that belong to the process trees under `roots`, leaving out `exclude` (One Roof's own).
    public static func forSession(roots: [Int32], lsof: String, ps: String, exclude: Set<Int> = []) -> [ListeningPort] {
        guard !roots.isEmpty else { return [] }
        let mine = tree(roots: roots, ps: ps)
        return parse(lsof).filter { mine.contains($0.pid) && !exclude.contains($0.port) }
    }
}

/// One thing the Viewer offers to open for a session.
public struct WebViewerOffer: Identifiable, Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        /// A server the session's processes are listening on (the process's name).
        case server(String)
        /// An address the session printed.
        case printed
    }
    public var url: String
    public var source: Source
    public var id: String { url }
    public var port: Int? { WebViewerLinks.port(url) }
    public var isLocal: Bool { WebViewerLinks.isLocal(url) }
    public var label: String { WebViewerLinks.short(url) }
    public init(url: String, source: Source) { self.url = url; self.source = source }
}

public enum WebViewerOffers {
    /// What the Viewer offers: one entry per listening server (opened at the newest printed address on that port, so
    /// a printed path such as /admin is kept), then the other printed addresses, newest first. A printed localhost
    /// address on a port that nothing listens on any more is left out (the server stopped); other hosts stay.
    /// Capped at `limit`.
    public static func merge(ports: [ListeningPort], printed: [String], limit: Int = 12) -> [WebViewerOffer] {
        var out: [WebViewerOffer] = []
        var used = Set<String>()
        let listening = Set(ports.map(\.port))
        for p in ports {
            let hit = printed.first { WebViewerLinks.isLocal($0) && WebViewerLinks.port($0) == p.port }
            let url = hit ?? "http://localhost:\(p.port)/"
            used.insert(url)
            out.append(WebViewerOffer(url: url, source: .server(p.command)))
        }
        for u in printed where !used.contains(u) {
            // A localhost address whose port nothing listens on: the server is gone (or never ran here).
            if WebViewerLinks.isLocal(u), let p = WebViewerLinks.port(u), !listening.contains(p) { continue }
            used.insert(u)
            out.append(WebViewerOffer(url: u, source: .printed))
        }
        return Array(out.prefix(limit))
    }
}

/// One page open in a session's Viewer.
public struct WebViewerPage: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var url: String
    public var title: String
    public init(id: String = UUID().uuidString, url: String, title: String = "") { self.id = id; self.url = url; self.title = title }
}

/// The pages open in one session's Viewer and which one is in front. Saved per session.
public struct WebViewerTabs: Codable, Equatable, Sendable {
    public var pages: [WebViewerPage] = []
    public var selected: String?
    public static let maxPages = 12

    public init(pages: [WebViewerPage] = [], selected: String? = nil) { self.pages = pages; self.selected = selected }

    public var current: WebViewerPage? { pages.first { $0.id == selected } ?? pages.last }

    /// Open `url`: brings an open page with the same address forward, else adds a page (or, with `replace`, loads it in
    /// the page in front). The oldest page goes when there are more than `maxPages`. Returns the page's id.
    @discardableResult
    public mutating func open(_ url: String, replace: Bool = false) -> String {
        if let p = pages.first(where: { $0.url == url }) { selected = p.id; return p.id }
        if replace, let c = current, let i = pages.firstIndex(where: { $0.id == c.id }) {
            pages[i].url = url; pages[i].title = ""; selected = c.id; return c.id
        }
        let p = WebViewerPage(url: url)
        pages.append(p)
        if pages.count > Self.maxPages { pages.removeFirst(pages.count - Self.maxPages) }
        selected = p.id
        return p.id
    }

    /// Close a page; the one to its left (or the new first) comes to the front.
    public mutating func close(_ id: String) {
        guard let i = pages.firstIndex(where: { $0.id == id }) else { return }
        pages.remove(at: i)
        if selected == id { selected = pages.isEmpty ? nil : pages[max(0, i - 1)].id }
    }

    /// The page navigated (a click inside it) or learnt its title.
    public mutating func update(_ id: String, url: String? = nil, title: String? = nil) {
        guard let i = pages.firstIndex(where: { $0.id == id }) else { return }
        if let url { pages[i].url = url }
        if let title { pages[i].title = title }
    }
}

/// What the owner typed into the Viewer's address bar.
public enum WebViewerAddress {
    /// "3000" or ":3000" → localhost:3000; "localhost:5173/x" → http://…; "grafana.corp" → https://…; an address with a
    /// scheme as it is; a bare IP with a port → http. Nil for something that is not an address (no search engine here).
    public static func url(_ typed: String) -> String? {
        let s = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.contains(" ") else { return nil }
        if let n = Int(s.hasPrefix(":") ? String(s.dropFirst()) : s), (1...65535).contains(n) { return "http://localhost:\(n)/" }
        if s.lowercased().hasPrefix("http://") || s.lowercased().hasPrefix("https://") { return WebViewerLinks.normalise(s) }
        if s.contains("://") { return nil }
        let host = String(s.split(separator: "/", maxSplits: 1).first ?? "").split(separator: ":").first.map(String.init) ?? ""
        let local = host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local")
            || host.allSatisfy { $0.isNumber || $0 == "." } || !host.contains(".")
        guard !host.isEmpty else { return nil }
        return WebViewerLinks.normalise((local ? "http://" : "https://") + s)
    }
}
