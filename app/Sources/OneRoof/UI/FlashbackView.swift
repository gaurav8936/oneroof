import AppKit
import SwiftUI
import OneRoofCore

/// LAB-2958 · Home › Flashback: the "Since yesterday" card on the front page and the full page (Home › Flashback).
/// Both read `<app support>/flashback/digest/<date>.json` only (written by the nightly loop or Build now), so they
/// render at once with no model call. Every line's sources are links: a session opens in Sessions when One Roof
/// started it (else its transcript is shown in Finder), a commit or tag opens on its web remote, an issue in Linear, a
/// loop run in Loops, a file in the viewer.
final class FlashbackState: ObservableObject {
    static let shared = FlashbackState()
    @Published private(set) var digest: Flashback.Digest?
    @Published private(set) var dates: [String] = []
    @Published var selected: String?
    @Published private(set) var building = false
    @Published private(set) var lastResult: String?
    private let io = DispatchQueue(label: "oneroof.flashback")

    /// Re-read the dates and the selected (or newest) digest, off the main thread.
    func reload() {
        let want = selected
        io.async { [weak self] in
            let ds = Flashback.dates()
            let d = (want.flatMap { Flashback.read(date: $0) }) ?? Flashback.latest()
            DispatchQueue.main.async {
                guard let self else { return }
                if self.dates != ds { self.dates = ds }
                if self.digest != d { self.digest = d }
            }
        }
    }

    func select(_ date: String) { selected = date; reload() }

    /// Build now: the same run the nightly loop does, in the app.
    func buildNow() {
        guard !building else { return }
        building = true
        lastResult = "Building the digest: archiving sessions and reading today's commits…"
        io.async { [weak self] in
            let msg: String
            do {
                let r = try FlashbackNightly.run()
                msg = "Built \(r.digest.date) in \(String(format: "%.0f", r.digest.seconds ?? 0)) s · \(r.ingest.archived) sessions archived."
            } catch { msg = "Could not build the digest: \(error)" }
            DispatchQueue.main.async {
                guard let self else { return }
                self.building = false
                self.lastResult = msg
                self.selected = nil
                self.reload()
            }
        }
    }

    /// The bundled tool next to the app's executable (the loop's check runs it), else a SwiftPM build of it.
    static var toolPath: String? {
        let fm = FileManager.default
        if let exe = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("oneroof-flashback").path,
           fm.isExecutableFile(atPath: exe) { return exe }
        return nil
    }

    /// Register the nightly loop once (or re-point its check if the app moved). Never in a self-test.
    static func ensureLoop() {
        guard let tool = toolPath, !SelfTest.isActive else { return }
        DispatchQueue.global(qos: .utility).async {
            _ = try? FlashbackLoop.ensure(store: LoopInboxState.store(), tool: tool, repoPath: LoopBuiltIns.defaultRepoPath())
        }
    }
}

// MARK: Links

enum FlashbackLinks {
    static func open(_ s: Flashback.Source, model: AppModel, win: WindowState) {
        switch s.kind {
        case .session:
            let conv = s.ref.split(separator: ":").last.map(String.init) ?? s.ref
            if let item = model.sessionItems.first(where: { $0.session.conversationId == conv }) { model.reveal(item); return }
            if let p = s.path { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) } else { model.show(.history, in: win) }
        case .commit, .tag:
            let parts = s.ref.split(separator: "@", maxSplits: 1).map(String.init)
            guard parts.count == 2, let repo = s.path, let web = webURL(repo: repo) else {
                if let p = s.path { model.openInViewer(p) }
                return
            }
            let tail = s.kind == .commit ? "/commit/" + parts[1] : "/releases/tag/" + parts[1]
            if let u = URL(string: web + tail) { NSWorkspace.shared.open(u) }
        case .issue:
            if let u = s.url.flatMap(URL.init(string:)) { NSWorkspace.shared.open(u) }
        case .loopRun:
            model.openLoop(s.label, in: win)
        case .file, .handoff, .gotcha, .memory, .rule:
            if let p = s.path { model.openInViewer(p) }
        }
    }

    /// `git@github.com:o/r.git` or `https://github.com/o/r(.git)` → `https://github.com/o/r`.
    static func webURL(repo: String) -> String? {
        let (rc, out) = Foundations.run("/usr/bin/git", ["-C", repo, "remote", "get-url", "origin"], timeout: 5)
        guard rc == 0 else { return nil }
        return webURL(remote: out.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func webURL(remote r: String) -> String? {
        var s = r
        if s.hasPrefix("git@") { s = "https://" + s.dropFirst(4).replacingOccurrences(of: ":", with: "/") }
        guard s.hasPrefix("https://") else { return nil }
        if s.hasSuffix(".git") { s.removeLast(4) }
        return s
    }
}

// MARK: Home card

/// The "Since yesterday" card at the top of the front page.
struct FlashbackCard: View {
    let model: AppModel
    @ObservedObject var win: WindowState
    @Binding var mode: String
    @ObservedObject var state = FlashbackState.shared
    @Environment(\.theme) private var t

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("SINCE YESTERDAY").font(.system(size: 11.5, weight: .bold, design: .monospaced)).tracking(2).foregroundStyle(t.accentText.color)
                    .accessibilityAddTraits(.isHeader)
                if let d = state.digest { Text(FlashbackPageView.counts(d)).ui(TypeScale.small).foregroundStyle(t.text2.color).lineLimit(1) }
                Spacer(minLength: 8)
                RoofButton("Open Flashback", .secondary) { mode = "flashback" }.fixedSize()
            }
            if let d = state.digest {
                ForEach(d.headlineItems) { i in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(i.section == .drift ? "✕" : i.section == .shipped ? "✓" : "●").ui(12, .bold)
                            .foregroundStyle(i.section == .drift ? t.needsText.color : i.section == .shipped ? t.statusDone.color : t.text2.color)
                            .frame(width: 12)
                        Text(i.text).ui(14.5, .semibold).foregroundStyle(i.section == .drift ? t.needsText.color : t.text.color).lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                }
                HStack(spacing: 18) {
                    if d.counts.drift > 0 {
                        Text("\(Flashback.plural(d.counts.drift, "drift")) found").ui(TypeScale.small, .semibold).foregroundStyle(t.needsText.color)
                    } else {
                        Text("No drift found").ui(TypeScale.small).foregroundStyle(t.text2.color)
                    }
                    if let l = (d.items(.gettingBetter) + d.items(.agentsLearned)).first {
                        Text("Learned: " + l.text).ui(TypeScale.small).foregroundStyle(t.text2.color).lineLimit(1).truncationMode(.tail)
                    }
                    Spacer(minLength: 0)
                    Text(FlashbackPageView.stale(d)).ui(TypeScale.caption).foregroundStyle(t.text3.color).lineLimit(1)
                }
            } else {
                HStack(spacing: 10) {
                    Text("No Flashback yet: the nightly digest runs at 05:00. Build one now from today's sessions, commits and loops.")
                        .ui(TypeScale.body).foregroundStyle(t.text2.color)
                    Spacer(minLength: 8)
                    RoofButton(state.building ? "Building…" : "Build now", .primary) { state.buildNow() }.disabled(state.building).fixedSize()
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: Radius.card).fill(t.surface.color))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(t.separator.color))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Since yesterday")
        .onAppear { state.reload() }
    }
}

// MARK: Full page

struct FlashbackPageView: View {
    let model: AppModel
    @ObservedObject var win: WindowState
    @Binding var mode: String
    @ObservedObject var state = FlashbackState.shared
    @Environment(\.theme) private var t
    @Environment(\.v2Window) private var v2

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                if let d = state.digest { content(d) } else { empty }
            }
            .padding(.horizontal, v2 ? CGFloat(V2Layout.Bar.contentLead) : 28).padding(.top, 18).padding(.bottom, 28)
            .frame(maxWidth: 1500, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(t.window.color)
        .onAppear { state.reload() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("FLASHBACK").font(.system(size: 18, weight: .bold, design: .monospaced)).tracking(3).foregroundStyle(t.text.color)
                    .accessibilityAddTraits(.isHeader)
                if let d = state.digest {
                    Text(Self.windowLine(d)).ui(TypeScale.caption).foregroundStyle(t.text2.color).lineLimit(1)
                }
                Spacer()
                if state.dates.count > 1 {
                    Picker("Day", selection: Binding(get: { state.selected ?? state.digest?.date ?? "" }, set: { state.select($0) })) {
                        ForEach(state.dates, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().frame(width: 140).accessibilityLabel("Day")
                }
                RoofButton(state.building ? "Building…" : "Build now", .secondary) { state.buildNow() }.disabled(state.building).fixedSize()
                    .help("Run tonight's digest now: archive sessions, read the last 24 h, write the digest")
                RoofButton("Nightly loop", .secondary) { model.openLoop(FlashbackLoop.id, in: win) }.fixedSize()
                HomeModePicker(mode: $mode, model: model, win: win)
            }
            VStack(spacing: 2) { rule(2); rule(1) }.padding(.top, 4)
            if let r = state.lastResult { Text(r).ui(TypeScale.small).foregroundStyle(t.text2.color).padding(.top, 4) }
        }
    }

    private var empty: some View {
        Text("No digest yet. The flashback-nightly loop writes one at 05:00; Build now writes today's from this Mac's sessions, commits, loops and notes. Nothing leaves this Mac.")
            .ui(TypeScale.body).foregroundStyle(t.text2.color).padding(.top, 18)
    }

    @ViewBuilder private func content(_ d: Flashback.Digest) -> some View {
        Text(Self.counts(d)).ui(TypeScale.small, .semibold).foregroundStyle(t.text.color).padding(.top, 10)
        ForEach(d.notes, id: \.self) { n in Text(n).ui(TypeScale.caption).foregroundStyle(t.text3.color).padding(.top, 2) }
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 0) {
                section(d, .did); section(d, .shipped); section(d, .inFlight)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Rectangle().fill(t.separator.color).frame(width: 1)
            VStack(alignment: .leading, spacing: 0) {
                section(d, .drift); section(d, .agentsLearned); section(d, .loopsLearned); section(d, .gettingBetter); section(d, .questions)
            }
            .frame(width: 460, alignment: .leading)
        }
        .padding(.top, 8)
        rule(1).padding(.top, 18)
        Text("Built \(Self.clock(d.generatedAt)) · \(d.model.note) Cost cap $\(String(format: "%.2f", d.model.capUSD)), spent $\(String(format: "%.2f", d.model.spentUSD)).")
            .ui(TypeScale.caption).foregroundStyle(t.text3.color).padding(.top, 8)
    }

    @ViewBuilder private func section(_ d: Flashback.Digest, _ s: Flashback.Section) -> some View {
        let items = d.items(s)
        Text(s.title.uppercased()).font(.system(size: 11.5, weight: .bold, design: .monospaced)).tracking(2)
            .foregroundStyle(s == .drift && !items.isEmpty ? t.needsText.color : s == .shipped && !items.isEmpty ? t.statusDone.color : t.text2.color)
            .padding(.top, 18).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
        if items.isEmpty {
            Text(Self.emptyLine(s)).ui(TypeScale.small).foregroundStyle(t.text3.color)
        }
        ForEach(items.prefix(s == .did ? 24 : 12)) { i in row(i) }
        if items.count > (s == .did ? 24 : 12) {
            Text("and \(items.count - (s == .did ? 24 : 12)) more").ui(TypeScale.caption).foregroundStyle(t.text3.color)
        }
    }

    private func row(_ i: Flashback.Item) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(i.text).ui(TypeScale.body, i.section == .drift ? .semibold : .regular)
                    .foregroundStyle(i.section == .drift ? t.needsText.color : t.text.color).fixedSize(horizontal: false, vertical: true)
                if let n = i.count, n > 1 { Text("×\(n) days").ui(TypeScale.micro, mono: true).foregroundStyle(t.text2.color) }
                Spacer(minLength: 0)
            }
            if !i.detail.isEmpty {
                Text(i.detail).ui(TypeScale.small).foregroundStyle(t.text2.color).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            if !i.sources.isEmpty {
                FlashbackChipFlow(spacing: 6) {
                    ForEach(Array(i.sources.prefix(5).enumerated()), id: \.offset) { _, s in
                        Button { FlashbackLinks.open(s, model: model, win: win) } label: {
                            Text(Self.chip(s)).ui(TypeScale.micro, mono: true).foregroundStyle(t.accentText.color).lineLimit(1)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Capsule().fill(t.surface2.color)).fixedSize()
                        }
                        .buttonStyle(.plain).help("Open \(s.kind.rawValue) \(s.ref)")
                        .accessibilityLabel("Open \(s.kind.rawValue) \(s.label)")
                    }
                    if i.sources.count > 5 { Text("+\(i.sources.count - 5)").ui(TypeScale.micro, mono: true).foregroundStyle(t.text3.color) }
                }
            }
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .contain)
    }

    static func chip(_ s: Flashback.Source) -> String {
        switch s.kind {
        case .session: return s.label
        case .commit: return "commit " + s.label
        case .tag: return "tag " + s.label
        case .issue: return s.ref
        case .loopRun: return "run " + s.label
        case .file: return (s.label as NSString).lastPathComponent
        case .handoff, .gotcha, .memory, .rule: return s.kind.rawValue
        }
    }

    static func emptyLine(_ s: Flashback.Section) -> String {
        switch s {
        case .drift: return "No house rule broken."
        case .shipped: return "Nothing released or promoted."
        case .questions: return "Nothing waits on you."
        case .gettingBetter: return "Nothing has come up twice yet."
        default: return "Nothing in this window."
        }
    }

    static func counts(_ d: Flashback.Digest) -> String {
        let c = d.counts
        var parts = [Flashback.plural(c.sessions, "session"), Flashback.plural(c.commits, "commit"), "\(c.shipped) shipped",
                     Flashback.plural(c.loopRuns, "loop run") + (c.loopFailures > 0 ? " (\(c.loopFailures) failed)" : "")]
        if c.tokens > 0 { parts.append(String(format: "%.1fM tokens", Double(c.tokens) / 1_000_000)) }
        if let usd = c.costEstimateUSD { parts.append(String(format: "≈ $%.2f (estimate)", usd)) }
        return parts.joined(separator: " · ")
    }

    static func clock(_ d: Date) -> String { let f = DateFormatter(); f.dateFormat = "EEE HH:mm"; return f.string(from: d) }
    static func windowLine(_ d: Flashback.Digest) -> String { "\(clock(d.windowStart)) → \(clock(d.windowEnd))" }

    /// "Built 06:12" or "From 2 days ago" when the newest digest is old.
    static func stale(_ d: Flashback.Digest, now: Date = Date()) -> String {
        let age = now.timeIntervalSince(d.windowEnd)
        return age > 36 * 3600 ? "From \(Int(age / 86_400)) days ago" : "Built " + clock(d.generatedAt)
    }

    private func rule(_ h: CGFloat) -> some View {
        Rectangle().fill(h > 1 ? t.text.color : t.separator.color).frame(height: h).accessibilityHidden(true)
    }
}

extension FlashbackState {
    /// Every 15 min from the app's timer: archive new and changed transcripts (LAB-2954); the first time also registers
    /// the nightly loop. Never in a self-test (it would read the real agent folders into a test run).
    static func tick(first: Bool) {
        guard !SelfTest.isActive else { return }
        if first { ensureLoop() }
        DispatchQueue.global(qos: .utility).async { _ = try? FlashbackArchive().ingest(days: 2, redactor: FlashbackNightly.defaultRedactor, pricing: FlashbackNightly.defaultPricing) }
    }
}


/// Source chips that wrap onto a second line instead of widening the column.
struct FlashbackChipFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews) {
            for (i, x) in zip(row.items, row.xs) {
                subviews[i].place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + row.y), proposal: .unspecified)
            }
        }
    }

    private struct Row { var items: [Int] = []; var xs: [CGFloat] = []; var width: CGFloat = 0; var y: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for (i, v) in subviews.enumerated() {
            let size = v.sizeThatFits(.unspecified)
            var r = rows[rows.count - 1]
            let x = r.items.isEmpty ? 0 : r.width + spacing
            if !r.items.isEmpty && x + size.width > width {
                let y = r.y + r.height + 4
                rows.append(Row(items: [i], xs: [0], width: size.width, y: y, height: size.height))
                continue
            }
            r.items.append(i); r.xs.append(x); r.width = x + size.width; r.height = max(r.height, size.height)
            rows[rows.count - 1] = r
        }
        return rows.filter { !$0.items.isEmpty }
    }
}
