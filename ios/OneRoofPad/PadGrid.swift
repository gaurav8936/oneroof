import SwiftUI

// LAB-2868 · several live terminals at once, the Mac's Grid layout (Single · Grid · Wall). Up to four sessions, each a
// live SwiftTerm view of its own (one WebSocket each). The grid holds the sessions you add from the list (⋯ › Add to
// grid, or long-press a row), filled up with the newest live agent sessions. Viewing never resizes the Mac's terminal
// (LAB-2841: the size follows whoever types). Tap a tile's title to open it on its own.

enum PadLayout: String, CaseIterable { case single = "Single", grid = "Grid" }

/// The sessions picked for the grid, kept across launches.
enum PadGridPicks {
    static let key = "padGrid"
    static let max = 4
    static func read() -> [String] { (UserDefaults.standard.string(forKey: key) ?? "").split(separator: ",").map(String.init) }
    static func write(_ ids: [String]) { UserDefaults.standard.set(ids.prefix(max * 2).joined(separator: ","), forKey: key) }
    static func toggle(_ id: String) {
        var ids = read()
        if let i = ids.firstIndex(of: id) { ids.remove(at: i) } else { ids.insert(id, at: 0) }
        write(ids)
    }
    static func contains(_ id: String) -> Bool { read().contains(id) }
}

struct PadGrid: View {
    @Environment(AppModel.self) private var model
    @AppStorage(PadGridPicks.key) private var picks = ""
    @AppStorage("padLayout") private var layout: PadLayout = .single
    let focus: String?
    let open: (String) -> Void

    /// The picked sessions still live, then the focused one, then the newest live agents, up to four.
    private var tiles: [RemoteSession] {
        let live = model.sessions.filter { $0.openable && !$0.exited }
        var out: [RemoteSession] = []
        func add(_ s: RemoteSession?) { if let s, !out.contains(where: { $0.id == s.id }), out.count < PadGridPicks.max { out.append(s) } }
        for id in picks.split(separator: ",").map(String.init) { add(live.first { $0.id == id }) }
        add(live.first { $0.id == focus })
        for s in live where !s.shell { add(s) }
        for s in live { add(s) }
        return out
    }

    var body: some View {
        let t = tiles
        GeometryReader { geo in
            let cols = t.count <= 1 ? 1 : 2
            let rows = Int(ceil(Double(max(t.count, 1)) / Double(cols)))
            let w = (geo.size.width - CGFloat(cols - 1) * 6) / CGFloat(cols)
            let h = (geo.size.height - CGFloat(rows - 1) * 6) / CGFloat(rows)
            if t.isEmpty {
                ContentUnavailableView("No live sessions", systemImage: "square.grid.2x2", description: Text("Start one with ⌘N."))
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(w), spacing: 6), count: cols), spacing: 6) {
                    ForEach(t) { s in
                        GridTile(session: s, focused: s.id == focus, open: { open(s.id) })
                            .frame(width: w, height: h)
                            .id(s.id)
                    }
                }
            }
        }
        .padding(6)
        .background(Color.black)
    }
}

/// One live terminal in the grid with a title bar.
struct GridTile: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    let session: RemoteSession
    let focused: Bool
    let open: () -> Void
    @State private var live: LiveTerminalModel?
    @State private var viewer: SessionViewerRequest?
    private var look: Look { Look(stored: lookName) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if let b = session.badge { SeatBadgeView(badge: b, dot: StatusDot.color(session)).scaleEffect(0.8) }
                Button(action: open) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(session.displayName).font(.caption.weight(.semibold)).lineLimit(1)
                        Text(session.caption ?? session.status.capitalized).font(.caption2).lineLimit(1)
                            .foregroundStyle(session.wantsYou ? look.alert : .secondary)
                    }
                }
                .buttonStyle(.plain)
                Spacer()
                if PadGridPicks.contains(session.id) {
                    Button { PadGridPicks.toggle(session.id) } label: { Image(systemName: "pin.fill").font(.caption) }
                        .buttonStyle(.borderless).accessibilityLabel("Unpin from the grid")
                }
                Button { viewer = SessionViewerRequest(url: nil) } label: { Image(systemName: "globe").font(.caption) }
                    .buttonStyle(.borderless).accessibilityLabel("Viewer")
                Button(action: open) { Image(systemName: "arrow.up.left.and.arrow.down.right").font(.caption) }
                    .buttonStyle(.borderless).accessibilityLabel("Open on its own")
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(focused ? look.accent.opacity(0.25) : Color(white: 0.16))
            .foregroundStyle(.white)
            Group {
                if let live {
                    switch live.state {
                    case .failed(let m), .unsupported(let m):
                        Text(m).font(.caption).foregroundStyle(.secondary).padding().frame(maxWidth: .infinity, maxHeight: .infinity)
                    case .ended:
                        Text("Session ended").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                    default:
                        LiveTerminalView(model: live)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(look.terminalBG)
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(focused ? look.accent : Color(white: 0.25), lineWidth: focused ? 2 : 1))
        .sheet(item: $viewer) { SessionViewerSheet(session: session, initialURL: $0.url) }
        .onAppear {
            guard live == nil, let c = model.client(for: session) else { return }
            let terminal = LiveTerminalModel(client: c, sessionId: session.id, fontSize: 11)
            terminal.onOpenViewer = { viewer = SessionViewerRequest(url: $0.absoluteString) }
            live = terminal
            model.openSessions += 1
        }
        .onDisappear {
            live?.onOpenViewer = nil
            live?.stop()
            live = nil
            model.openSessions = max(0, model.openSessions - 1)
        }
    }
}
