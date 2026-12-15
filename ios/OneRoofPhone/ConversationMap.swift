import SwiftUI
import UIKit

// LAB-2677 / LAB-2684 · The conversation map, simplified (owner, 4 Dec): only the timeline along the right edge. Drag
// along it and a small blurred window shows what that point was; let go (or tap) and you are in the conversation
// itself at that point: your prompt, the agent's replies, its steps, scrollable both ways. No side or bottom panels.
// LAB-2685 · Compact by default: code blocks, diffs and tool output fold to one line; a toggle shows them.

@MainActor @Observable
final class MapModel {
    var timeline: Timeline?
    var unavailable = false
    private var lastFetch = Date.distantPast

    var milestones: [Timeline.Milestone] { timeline?.milestones ?? [] }

    func poll(client: BridgeClient, sessionId: String) async {
        while !Task.isCancelled {
            if Date().timeIntervalSince(lastFetch) > 10 {
                lastFetch = Date()
                do {
                    let t = try await client.timeline(sessionId)
                    if t != timeline { timeline = t }
                    unavailable = false
                } catch {
                    unavailable = timeline == nil
                }
            }
            try? await Task.sleep(for: .seconds(4))
        }
    }

    func elapsedText(now: Date = Date()) -> String? {
        guard let t = timeline else { return nil }
        let secs = t.elapsed ?? t.started.map { now.timeIntervalSince1970 - $0 } ?? 0
        let h = Int(secs) / 3600, m = Int(secs) % 3600 / 60
        let dur = h > 0 ? "\(h) h \(m) m" : "\(max(m, secs > 0 ? 1 : 0)) m"
        return "\(dur) · \(t.turns ?? milestones.count) turns"
    }

    /// ONR-35: one even slot per turn (top = first, bottom = latest), so every turn can be picked with a finger; the
    /// time is in the preview instead. Placing them by time piled busy minutes into one spot.
    func slots() -> [Double] {
        let n = milestones.count
        guard n > 0 else { return [] }
        return n == 1 ? [1] : (0..<n).map { Double($0) / Double(n - 1) }
    }

    /// Where each milestone sits between the session's start (0) and now (1).
    func positions(now: Double = Date().timeIntervalSince1970) -> [Double] {
        guard let t = timeline, !milestones.isEmpty else { return [] }
        let start = t.started ?? milestones.first?.at ?? 0
        let end = max(now, start + 1)
        return milestones.map { m in max(0, min(1, ((m.at ?? start) - start) / (end - start))) }
    }

    static func icon(milestone kind: String) -> String {
        switch kind {
        case "plan": return "list.bullet.clipboard"
        case "commit": return "checkmark.seal.fill"
        case "compact": return "archivebox"
        case "question": return "questionmark.bubble.fill"
        default: return "text.bubble"
        }
    }

    static func icon(step kind: String) -> String {
        switch kind {
        case "edit": return "pencil"
        case "command": return "terminal"
        case "test": return "checkmark.diamond"
        case "read": return "doc.text.magnifyingglass"
        case "web": return "globe"
        case "agent": return "person.2"
        case "plan": return "list.bullet"
        case "commit": return "checkmark.seal"
        case "question": return "questionmark.bubble"
        case "reply": return "text.bubble"
        default: return "wrench.and.screwdriver"
        }
    }

    static func tint(milestone kind: String) -> Color {
        switch kind {
        case "plan": return .purple
        case "commit": return .green
        case "compact": return .gray
        case "question": return .orange
        default: return .teal
        }
    }
}

/// The right-edge timeline: a tick per turn and a dot for now. Drag along it for a preview; let go to jump there.
/// ONR-35 (owner 14 Dec: "the navigation is not very clear"): evenly spaced turns, a "N turns" pill on top that says
/// what it is, a drag (not a touch) starts the preview, a tap opens the conversation at the latest turn, and the
/// terminal keeps clear of it (SessionView).
struct ProgressRail: View {
    var map: MapModel
    let status: Color
    let onJump: (String) -> Void
    @State private var scrubbing: Int?
    @State private var restedSince = Date()   // ONR-41 → ONR-70: when the finger last moved (not when the turn changed)
    @State private var lastDragPoint: CGPoint?
    @State private var flick = false          // ONR-70: this drag began as a fast flick: a scroll, never the rail
    static let width: CGFloat = 16

    var body: some View {
        GeometryReader { g in
            let h = g.size.height
            let ticks = map.slots()
            ZStack(alignment: .topLeading) {
                // the rail itself, 4 pt, at the far LEFT (ONR-70, owner 12-15: right-thumb scrolling never lands on it)
                ZStack(alignment: .top) {
                    Capsule().fill(Look.current.terminalFG.opacity(0.12)).frame(width: 4)
                    ForEach(Array(ticks.enumerated()), id: \.offset) { i, y in
                        let kind = map.milestones[i].kind
                        Capsule().fill(scrubbing == i ? Color.accentColor : (kind == "prompt" ? Look.current.terminalFG.opacity(0.65) : MapModel.tint(milestone: kind)))
                            .frame(width: scrubbing == i ? 14 : (kind == "prompt" ? 8 : 11), height: scrubbing == i ? 3 : 2)
                            .offset(y: max(0, min(h - 3, h * CGFloat(y))))
                    }
                    Circle().fill(status).frame(width: 9, height: 9)
                        .shadow(color: status.opacity(0.8), radius: 4)
                        .offset(y: h - 9)
                        .phaseAnimator([0.55, 1.0]) { v, p in v.opacity(p) } animation: { _ in .easeInOut(duration: 0.9) }
                }
                .frame(width: 14, height: h)

                // the preview window beside the finger
                if let i = scrubbing, i < map.milestones.count {
                    let m = map.milestones[i]
                    PreviewBubble(milestone: m, index: i + 1, total: map.milestones.count)
                        .frame(width: min(250, g.size.width * 0.75))
                        .offset(x: 22, y: max(0, min(h - 96, h * CGFloat(ticks[i]) - 40)))
                        .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .leading)))
                        .allowsHitTesting(false)
                }
            }
            .frame(width: g.size.width, height: h, alignment: .topLeading)
        }
        .frame(width: 280)
        .padding(.top, map.milestones.isEmpty ? 6 : 30)
        .padding(.bottom, 6)
        // The "N turns" pill: says what the rail is; a tap opens the conversation at the latest turn.
        .overlay(alignment: .topLeading) {
            if !map.milestones.isEmpty {
                Button { if let last = map.milestones.last { onJump(last.id) } } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "text.bubble").font(.system(size: 9, weight: .semibold))
                        Text("\(map.milestones.count)").font(.system(size: 10, weight: .semibold).monospacedDigit())
                    }
                    .padding(.horizontal, 5).padding(.vertical, 3)
                    .background(.ultraThinMaterial, in: Capsule())
                    .foregroundStyle(Look.current.terminalFG.opacity(0.85))
                }
                .accessibilityLabel("\(map.milestones.count) turns: open the conversation")
            }
        }
        // Only the right-edge strip takes touches; the rest of the 280 pt is room for the bubble. A drag scrubs
        // (6 pt before it starts, so a tap or a scroll near the edge never jumps); a tap opens the latest turn.
        .overlay(alignment: .leading) {
            GeometryReader { g in
                // ONR-57 → ONR-69 → ONR-70 (owner 12-15): previews on a drag from the rail itself, a 12 pt strip at the
                // LEFT edge (the right thumb scrolls on the right).
                Color.clear.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 4)
                        .onChanged { v in
                            // ONR-70 (reproduced 12-15 in the simulator): a thumb flick that starts on the edge is a
                            // scroll; it never wakes the rail.
                            if scrubbing == nil, lastDragPoint == nil, abs(v.velocity.height) > 700 { flick = true }
                            guard !flick else { return }
                            // "Resting" is the finger standing still, not the turn staying the same: with one or two
                            // turns the turn never changed, so any swipe over 0.45 s counted as a rest and opened the
                            // reader (the owner's "panel from the right").
                            if let p = lastDragPoint, hypot(v.location.x - p.x, v.location.y - p.y) > 3 { restedSince = Date() }
                            lastDragPoint = v.location
                            pick(y: v.location.y, height: g.size.height)
                        }
                        .onEnded { _ in
                            // ONR-41: the finger has to rest on a turn (0.45 s, still) before letting go.
                            if !flick, let i = scrubbing, i < map.milestones.count, Date().timeIntervalSince(restedSince) >= 0.45 {
                                onJump(map.milestones[i].id)
                            }
                            flick = false; lastDragPoint = nil
                            withAnimation(.easeOut(duration: 0.15)) { scrubbing = nil }
                        })
                    .onTapGesture { if let last = map.milestones.last { onJump(last.id) } }
            }
            .frame(width: 12)
            .padding(.top, map.milestones.isEmpty ? 6 : 30)
            .padding(.bottom, 6)
        }
        .accessibilityElement()
        .accessibilityLabel(map.elapsedText() ?? "Conversation")
        .accessibilityHint("Drag to preview a turn; hold on it, then let go to read it.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if let last = map.milestones.last { onJump(last.id) } }
    }

    /// The turn nearest the finger; a light tick each time it changes.
    private func pick(y: CGFloat, height: CGFloat) {
        let ticks = map.slots()
        guard !ticks.isEmpty, height > 0 else { return }
        let f = Double(max(0, min(1, y / height)))
        let i = ticks.enumerated().min { abs($0.element - f) < abs($1.element - f) }?.offset ?? 0
        if i != scrubbing {
            if scrubbing == nil { ConversationMapTest.previewsShown += 1 }   // ONR-69 battery: a preview opened
            UISelectionFeedbackGenerator().selectionChanged()
            restedSince = Date()
            withAnimation(.easeOut(duration: 0.12)) { scrubbing = i }
        }
    }
}

/// The small blurred window: which turn, what you asked, when, how much happened.
struct PreviewBubble: View {
    let milestone: Timeline.Milestone
    let index: Int
    let total: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: MapModel.icon(milestone: milestone.kind)).foregroundStyle(MapModel.tint(milestone: milestone.kind))
                Text("Turn \(index) of \(total)").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if let at = milestone.at { Text(Date(timeIntervalSince1970: at), style: .time).font(.caption2).foregroundStyle(.secondary) }
            }
            Text(milestone.title.isEmpty ? milestone.kind.capitalized : milestone.title)
                .font(.callout).lineLimit(3)
            Text("\(milestone.steps.count) steps" + (milestone.seconds.map { $0 >= 60 ? " · \(Int($0) / 60) m" : "" } ?? ""))
                .font(.caption2).foregroundStyle(.secondary)
            Text("Hold, then let go to read").font(.caption2.weight(.medium)).foregroundStyle(.teal)   // ONR-35
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
    }
}

// MARK: - The conversation itself

struct Conversation: Codable {
    struct Item: Codable, Identifiable, Hashable {
        let id: String
        let kind: String
        let title: String
        let at: Double?
        let ok: Bool?
        var text: String?
    }
    struct Turn: Codable, Identifiable, Hashable {
        let id: String
        let kind: String
        let title: String
        let at: Double?
        let text: String?
        var items: [Item]
    }
    let agent: String?
    var milestones: [Turn]
    let total: Int
    let first: Int?
    let last: Int?
}

extension BridgeClient {
    func conversation(_ id: String, around m: String, span: Int = 2, compact: Bool) async throws -> Conversation {
        try await request("GET", "/api/sessions/\(id)/conversation?m=\(m)&around=\(span)&compact=\(compact ? 1 : 0)")
    }
}

/// Jumped to from the rail: the real conversation, opened at that turn; more loads as you scroll up or down.
struct ConversationView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: RemoteSession
    let start: String
    /// ONR-32: opened by a drag on the live terminal: show the newest end (bottom of the latest turn), read upwards.
    var atNewest = false
    let onAsk: (String) -> Void
    /// ONR-43: shown in place over the live terminal (no navigation, nothing sent to the Mac); "↓ Current" calls this.
    var onCurrent: (() -> Void)? = nil
    @AppStorage("compactConversation") private var compact = true
    @AppStorage("terminalTextSize") private var fontSize: Double = 13
    @State private var turns: [Conversation.Turn] = []
    @State private var total = 0
    @State private var first = 0
    @State private var last = -1
    @State private var error: String?
    @State private var loading = false
    @State private var scrolledTo = false

    var body: some View {
        if let onCurrent {
            reader
                .overlay(alignment: .bottom) {
                    Button(action: onCurrent) {
                        Label("Current", systemImage: "arrow.down")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16).padding(.vertical, 9)
                            .background(.regularMaterial, in: Capsule())
                            .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                    }
                    .padding(.bottom, 12)
                    .accessibilityLabel("Back to the live terminal")
                }
        } else {
            reader
                .navigationTitle(session.displayName)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(Look.current.terminalBG, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbarColorScheme(Look.current.terminalIsDark ? .dark : .light, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Toggle(isOn: Binding(get: { !compact }, set: { compact = !$0 })) {
                            Label("Show code", systemImage: "chevron.left.forwardslash.chevron.right")
                        }
                        .toggleStyle(.button)
                        .accessibilityLabel(compact ? "Show code" : "Hide code")
                    }
                    ToolbarItem(placement: .bottomBar) {
                        Button { dismiss() } label: { Label("Back to live", systemImage: "dot.radiowaves.left.and.right") }
                    }
                }
        }
    }

    private var reader: some View {
        readerList
            .overlay {
                // ONR-57: never a blank screen while the conversation loads.
                if turns.isEmpty && error == nil {
                    ProgressView("Loading the conversation…")
                        .tint(Look.current.terminalFG)
                        .foregroundStyle(Look.current.terminalFG.opacity(0.8))
                }
            }
    }

    private var readerList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if first > 0 {
                        Button { Task { await loadEarlier() } } label: {
                            Label(loading ? "Loading…" : "Earlier turns", systemImage: "arrow.up").font(.caption)
                        }
                        .frame(maxWidth: .infinity)
                        .onAppear { Task { await loadEarlier() } }
                    }
                    ForEach(turns) { t in
                        TurnView(turn: t, index: (Int(t.id.dropFirst()) ?? 0) + 1, session: session, compact: compact, fontSize: fontSize, onAsk: ask)
                            .id(t.id)
                    }
                    if last >= 0 && last < total - 1 {
                        Button { Task { await loadLater() } } label: {
                            Label(loading ? "Loading…" : "Later turns", systemImage: "arrow.down").font(.caption)
                        }
                        .frame(maxWidth: .infinity)
                        .onAppear { Task { await loadLater() } }
                    }
                    if let error { Text(error).font(.caption).foregroundStyle(.orange) }
                    if onCurrent != nil { Color.clear.frame(height: 56) }   // room above the Current button
                    Color.clear.frame(height: 1).id("newest-end")
                }
                .padding(12)
            }
            .background(Look.current.terminalBG.ignoresSafeArea())
            .onChange(of: turns.count) {
                guard !scrolledTo, turns.contains(where: { $0.id == start }) else { return }
                scrolledTo = true
                DispatchQueue.main.async {
                    if atNewest { proxy.scrollTo("newest-end", anchor: .bottom) } else { proxy.scrollTo(start, anchor: .top) }
                }
            }
        }
        .task { await loadAround(start) }
        .onChange(of: compact) { Task { scrolledTo = false; await loadAround(turns.first?.id ?? start) } }
    }

    private func ask(_ text: String) { onAsk(text); if let onCurrent { onCurrent() } else { dismiss() } }

    private func loadAround(_ m: String) async {
        guard let c = model.client(for: session) else { return }
        do {
            let r = try await c.conversation(session.id, around: m, span: 2, compact: compact)
            turns = r.milestones
            total = r.total
            first = r.first ?? 0
            last = r.last ?? (r.milestones.count - 1)
            error = r.milestones.isEmpty ? "No conversation record for this session." : nil
        } catch { self.error = error.localizedDescription }
    }

    private func loadEarlier() async {
        guard !loading, first > 0, let c = model.client(for: session) else { return }
        loading = true
        defer { loading = false }
        if let r = try? await c.conversation(session.id, around: "m\(max(0, first - 3))", span: 2, compact: compact) {
            let have = Set(turns.map(\.id))
            turns = r.milestones.filter { !have.contains($0.id) } + turns
            first = min(first, r.first ?? first)
        }
    }

    private func loadLater() async {
        guard !loading, last < total - 1, let c = model.client(for: session) else { return }
        loading = true
        defer { loading = false }
        if let r = try? await c.conversation(session.id, around: "m\(last + 3)", span: 2, compact: compact) {
            let have = Set(turns.map(\.id))
            turns += r.milestones.filter { !have.contains($0.id) }
            last = max(last, r.last ?? last)
        }
    }
}

/// One turn: your prompt, then what the agent did and said. Compact folds code and tool output to one line.
struct TurnView: View {
    @Environment(AppModel.self) private var model
    let turn: Conversation.Turn
    let index: Int
    let session: RemoteSession
    let compact: Bool
    let fontSize: Double
    let onAsk: (String) -> Void
    @State private var open: Set<String> = []
    @State private var details: [String: String] = [:]
    @State private var run: RunRequest?

    private var fg: Color { Look.current.terminalFG }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // the turn's head: your prompt (or the landmark)
            HStack(alignment: .top, spacing: 8) {
                ZStack {
                    Circle().fill(MapModel.tint(milestone: turn.kind).opacity(turn.kind == "prompt" ? 0.3 : 0.9)).frame(width: 22, height: 22)
                    if turn.kind == "prompt" { Text("\(index)").font(.caption2.bold()).foregroundStyle(fg) }
                    else { Image(systemName: MapModel.icon(milestone: turn.kind)).font(.caption2.bold()).foregroundStyle(.white) }
                }
                VStack(alignment: .leading, spacing: 2) {
                    if let at = turn.at {
                        Text(Date(timeIntervalSince1970: at), format: .dateTime.hour().minute()).font(.caption2).foregroundStyle(fg.opacity(0.5))
                    }
                    ProseText(text: (turn.text?.isEmpty == false ? turn.text! : turn.title), compact: compact, fontSize: fontSize + 1, color: fg)
                        .fontWeight(turn.kind == "prompt" ? .semibold : .regular)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))

            ForEach(turn.items) { item in itemView(item) }
        }
        .sheet(item: $run) { RunSheet(request: $0) }
    }

    @ViewBuilder
    private func itemView(_ item: Conversation.Item) -> some View {
        if item.kind == "reply" || item.kind == "question" {
            ProseText(text: item.text ?? item.title, compact: compact, fontSize: fontSize, color: fg)
                .padding(.leading, 30)
                .overlay(alignment: .topLeading) { SpeakButton(text: item.text ?? item.title, id: item.id).padding(.top, 2) }   // LAB-2783
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Button {
                    if open.contains(item.id) { open.remove(item.id) } else { open.insert(item.id); load(item) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: MapModel.icon(step: item.kind)).font(.caption)
                            .foregroundStyle(item.ok == false ? .red : .teal)
                        Text(item.title.isEmpty ? item.kind : item.title).font(.caption.monospaced()).lineLimit(1)
                            .foregroundStyle(fg.opacity(0.75))
                        Spacer(minLength: 0)
                        Image(systemName: open.contains(item.id) ? "chevron.up" : "chevron.down").font(.caption2).foregroundStyle(fg.opacity(0.4))
                    }
                }
                .buttonStyle(.plain)
                if open.contains(item.id) || (!compact && (item.text?.isEmpty == false)) {
                    let text = details[item.id] ?? item.text ?? "Loading…"
                    Text(text)
                        .font(.system(size: fontSize - 1, design: .monospaced))
                        .foregroundStyle(fg.opacity(0.85))
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(fg.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    HStack(spacing: 14) {
                        if item.kind == "command" || item.kind == "test" {
                            Button { run = RunRequest(command: command(text), session: session) } label: { Label("Run…", systemImage: "play.fill") }
                        }
                        Button { onAsk("About step \(item.id) (\(item.kind) \(item.title)): ") } label: { Label("Ask about this", systemImage: "bubble.left") }
                    }
                    .font(.caption)
                }
            }
            .padding(.leading, 30)
        }
    }

    private func load(_ item: Conversation.Item) {
        guard details[item.id] == nil, item.text == nil, let c = model.client(for: session) else { return }
        Task { if let d = try? await c.step(session.id, item.id) { details[item.id] = d.text } }
    }

    private func command(_ text: String) -> String {
        let first = text.components(separatedBy: "\n\n").first ?? text
        return first.hasPrefix("$ ") ? String(first.dropFirst(2)) : first
    }
}

/// The agent's prose. In Compact a fenced code block becomes one tappable line ("code · 24 lines"); prose stays whole.
struct ProseText: View {
    let text: String
    let compact: Bool
    let fontSize: Double
    let color: Color
    @State private var expanded: Set<Int> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(ProseText.split(text).enumerated()), id: \.offset) { i, part in
                if part.code {
                    if compact && !expanded.contains(i) {
                        Button { expanded.insert(i) } label: {
                            Label("code\(part.lang.isEmpty ? "" : " · \(part.lang)") · \(part.lines) lines", systemImage: "chevron.left.forwardslash.chevron.right")
                                .font(.caption.monospaced())
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(color.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(color.opacity(0.7))
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            Text(part.text).font(.system(size: fontSize - 1, design: .monospaced))
                                .foregroundStyle(color.opacity(0.9)).textSelection(.enabled).padding(8)
                        }
                        .background(color.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                    }
                } else if !part.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(LocalizedStringKey(part.text))
                        .font(.system(size: fontSize))
                        .foregroundStyle(color)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    struct Part { let text: String; let code: Bool; let lang: String; var lines: Int { text.components(separatedBy: "\n").count } }

    /// Prose and ``` fenced blocks, in order.
    static func split(_ s: String) -> [Part] {
        var out: [Part] = []
        var buf: [String] = []
        var inCode = false
        var lang = ""
        for line in s.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                if inCode {
                    out.append(Part(text: buf.joined(separator: "\n"), code: true, lang: lang))
                    buf = []; inCode = false
                } else {
                    if !buf.isEmpty { out.append(Part(text: buf.joined(separator: "\n"), code: false, lang: "")) }
                    buf = []; inCode = true
                    lang = line.trimmingCharacters(in: .whitespaces).dropFirst(3).trimmingCharacters(in: .whitespaces)
                }
            } else {
                buf.append(line)
            }
        }
        if !buf.isEmpty { out.append(Part(text: buf.joined(separator: "\n"), code: inCode, lang: inCode ? lang : "")) }
        return out
    }
}

/// ONR-69 · for the simulator battery only: how many times a turn preview opened on the rail (read through the
/// session's test readout; the preview itself is gone once the finger lifts).
enum ConversationMapTest {
    nonisolated(unsafe) static var previewsShown = 0
}
