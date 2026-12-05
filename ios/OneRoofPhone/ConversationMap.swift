import SwiftUI

// LAB-2677 · Conversation map (owner, 4 Dec): how long the conversation has been, and a way back to earlier steps.
//   1. Always on: a thin progress rail on the right edge: start at the top, now at the bottom, a tick per prompt, a
//      pulsing dot for where the agent is.
//   2. On demand, left: Milestones, scrolling vertically: your prompts, with plans, commits, compactions and
//      questions as heavier landmarks.
//   3. On demand, bottom: the Steps inside the chosen milestone, scrolling horizontally, with a scrubber; a tap opens
//      the step itself (command + output, edit, reply) with Run… and Ask about this.
// Built on the Mac from the agent's own transcript (bridge /timeline); nothing leaves the Mac except to this phone.

@MainActor @Observable
final class MapModel {
    var timeline: Timeline?
    var unavailable = false
    var open = false
    var selected: String?
    private var lastFetch = Date.distantPast

    var milestones: [Timeline.Milestone] { timeline?.milestones ?? [] }
    var current: Timeline.Milestone? { milestones.first { $0.id == selected } ?? milestones.last }

    func poll(client: BridgeClient, sessionId: String) async {
        while !Task.isCancelled {
            if open || Date().timeIntervalSince(lastFetch) > 12 {
                lastFetch = Date()
                do {
                    let t = try await client.timeline(sessionId)
                    if t != timeline { timeline = t }
                    unavailable = false
                } catch {
                    unavailable = timeline == nil
                }
            }
            try? await Task.sleep(for: .seconds(open ? 3 : 4))
        }
    }

    func elapsedText(now: Date = Date()) -> String? {
        guard let t = timeline else { return nil }
        let secs = t.elapsed ?? t.started.map { now.timeIntervalSince1970 - $0 } ?? 0
        let h = Int(secs) / 3600, m = Int(secs) % 3600 / 60
        let dur = h > 0 ? "\(h) h \(m) m" : "\(max(m, secs > 0 ? 1 : 0)) m"
        return "\(dur) · \(t.turns ?? milestones.count) turns · \(t.steps ?? milestones.reduce(0) { $0 + $1.steps.count }) steps"
    }

    static func icon(milestone kind: String) -> String {
        switch kind {
        case "plan": return "list.bullet.clipboard"
        case "commit": return "checkmark.seal.fill"
        case "compact": return "archivebox"
        case "question": return "questionmark.bubble.fill"
        case "test": return "checkmark.diamond"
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

/// 1 · The rail: always on, right edge.
struct ProgressRail: View {
    var map: MapModel
    let status: Color
    let onTap: () -> Void

    var body: some View {
        GeometryReader { g in
            let h = g.size.height
            let ticks = positions()
            ZStack(alignment: .top) {
                Capsule().fill(Color.white.opacity(0.10)).frame(width: 4)
                Capsule().fill(Color.teal.opacity(0.45)).frame(width: 4, height: max(6, h * CGFloat(ticks.last ?? 0)))
                ForEach(Array(ticks.enumerated()), id: \.offset) { i, y in
                    let kind = i < map.milestones.count ? map.milestones[i].kind : "prompt"
                    Capsule().fill(kind == "prompt" ? Color.white.opacity(0.7) : MapModel.tint(milestone: kind))
                        .frame(width: kind == "prompt" ? 8 : 11, height: kind == "prompt" ? 2 : 3)
                        .offset(y: max(0, min(h - 3, h * CGFloat(y))))
                }
                Circle().fill(status).frame(width: 9, height: 9)
                    .shadow(color: status.opacity(0.8), radius: 4)
                    .offset(y: h - 9)
                    .phaseAnimator([0.55, 1.0]) { v, p in v.opacity(p) } animation: { _ in .easeInOut(duration: 0.9) }
            }
            .frame(width: 14, height: h)
            .contentShape(Rectangle().inset(by: -10))
            .onTapGesture(perform: onTap)
        }
        .frame(width: 14)
        .padding(.vertical, 6)
        .accessibilityElement()
        .accessibilityLabel(map.elapsedText() ?? "Conversation")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onTap() }
    }

    /// Where each milestone sits between the session's start (0) and now (1).
    private func positions() -> [Double] {
        guard let t = map.timeline, !map.milestones.isEmpty else { return [] }
        let start = t.started ?? map.milestones.first?.at ?? 0
        let now = max(Date().timeIntervalSince1970, start + 1)
        return map.milestones.map { m in
            guard let at = m.at else { return 0 }
            return max(0, min(1, (at - start) / (now - start)))
        }
    }
}

/// 2 + 3 · The panel: Milestones on the left (vertical), Steps along the bottom (horizontal) with a scrubber.
struct MapPanel: View {
    @Environment(AppModel.self) private var model
    var map: MapModel
    let session: RemoteSession
    let onAsk: (String) -> Void
    @State private var reading: Timeline.Step?
    @State private var scrub: Double = 0

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .bottomLeading) {
                Color.black.opacity(0.35).ignoresSafeArea().onTapGesture { close() }
                milestonesColumn.frame(width: min(300, g.size.width * 0.72)).frame(maxHeight: .infinity, alignment: .top)
                    .padding(.bottom, 120)
                    .transition(.move(edge: .leading))
                stepsStrip.transition(.move(edge: .bottom))
            }
        }
        .gesture(DragGesture(minimumDistance: 20).onEnded { v in if v.translation.width < -60 { close() } })
        .sheet(item: $reading) { StepReader(session: session, step: $0, onAsk: onAsk) }
    }

    private func close() { withAnimation(.snappy) { map.open = false } }

    private var milestonesColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Milestones").font(.headline).foregroundStyle(.white)
                Spacer()
                Button { close() } label: { Image(systemName: "xmark").foregroundStyle(.white.opacity(0.7)) }
            }
            .padding(.horizontal, 12).padding(.top, 10)
            if let e = map.elapsedText() {
                Text(e).font(.caption).foregroundStyle(.white.opacity(0.6)).padding(.horizontal, 12).padding(.bottom, 6)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        if map.milestones.isEmpty {
                            Text(map.unavailable ? "No conversation record for this session." : "Loading…")
                                .font(.caption).foregroundStyle(.white.opacity(0.6)).padding(12)
                        }
                        ForEach(Array(map.milestones.enumerated()), id: \.element.id) { i, m in
                            milestoneCard(m, index: i + 1).id(m.id)
                                .onTapGesture { withAnimation(.snappy) { map.selected = m.id; scrub = 0 } }
                        }
                    }
                    .padding(10)
                }
                .onAppear { if let id = map.current?.id { proxy.scrollTo(id, anchor: .center) } }
                .onChange(of: map.milestones.count) { if map.selected == nil, let id = map.milestones.last?.id { proxy.scrollTo(id, anchor: .bottom) } }
            }
        }
        .background(.ultraThinMaterial.opacity(0.95))
        .background(Color(uiColor: LiveTerminalModel.background).opacity(0.85))
        .clipShape(UnevenRoundedRectangle(bottomTrailingRadius: 14, topTrailingRadius: 14))
    }

    private func milestoneCard(_ m: Timeline.Milestone, index: Int) -> some View {
        let heavy = m.kind != "prompt"
        let isCurrent = m.id == map.current?.id
        return HStack(alignment: .top, spacing: 8) {
            ZStack {
                Circle().fill(MapModel.tint(milestone: m.kind).opacity(heavy ? 0.9 : 0.25)).frame(width: 24, height: 24)
                if heavy { Image(systemName: MapModel.icon(milestone: m.kind)).font(.caption2.bold()).foregroundStyle(.white) }
                else { Text("\(index)").font(.caption2.bold()).foregroundStyle(.white) }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(m.title.isEmpty ? m.kind.capitalized : m.title)
                    .font(heavy ? .callout.weight(.semibold) : .callout).foregroundStyle(.white).lineLimit(3)
                HStack(spacing: 6) {
                    if let at = m.at { Text(Date(timeIntervalSince1970: at), style: .time) }
                    if let s = m.seconds, s >= 1 { Text("· " + Self.duration(s)) }
                    Text("· \(m.steps.count) steps")
                }
                .font(.caption2).foregroundStyle(.white.opacity(0.55))
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(isCurrent ? Color.teal.opacity(0.28) : Color.white.opacity(heavy ? 0.10 : 0.05)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(isCurrent ? Color.teal : .clear, lineWidth: 1))
    }

    private var stepsStrip: some View {
        let steps = map.current?.steps ?? []
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(map.current.map { "Steps · \($0.title)" } ?? "Steps").font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                Spacer()
                Text("\(steps.count)").font(.caption2).foregroundStyle(.white.opacity(0.5))
            }
            .padding(.horizontal, 12)
            if steps.count > 1 {
                Slider(value: $scrub, in: 0...Double(steps.count - 1), step: 1).tint(.teal).padding(.horizontal, 12)
            }
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 6) {
                        ForEach(Array(steps.enumerated()), id: \.element.id) { i, s in
                            Button { reading = s } label: { stepChip(s, highlighted: Int(scrub) == i && steps.count > 1) }
                                .buttonStyle(.plain).id(s.id)
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .onChange(of: scrub) { if Int(scrub) < steps.count { withAnimation(.snappy) { proxy.scrollTo(steps[Int(scrub)].id, anchor: .center) } } }
            }
            .frame(height: 54)
        }
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .background(Color(uiColor: LiveTerminalModel.background).opacity(0.85))
    }

    private func stepChip(_ s: Timeline.Step, highlighted: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: MapModel.icon(step: s.kind)).font(.caption)
                .foregroundStyle(s.ok == false ? .red : .teal)
            VStack(alignment: .leading, spacing: 1) {
                Text(s.title.isEmpty ? s.kind : s.title).font(.caption.monospaced()).foregroundStyle(.white).lineLimit(1)
                if let at = s.at { Text(Date(timeIntervalSince1970: at), style: .time).font(.caption2).foregroundStyle(.white.opacity(0.5)) }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(maxWidth: 220, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9).fill(highlighted ? Color.teal.opacity(0.35) : Color.white.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(s.ok == false ? Color.red.opacity(0.6) : .clear))
    }

    static func duration(_ s: Double) -> String {
        s >= 3600 ? "\(Int(s) / 3600) h \(Int(s) % 3600 / 60) m" : s >= 60 ? "\(Int(s) / 60) m" : "\(Int(s)) s"
    }
}

/// A step itself: the command and its output, the edit, the reply. Run… for commands; Ask about this.
struct StepReader: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: RemoteSession
    let step: Timeline.Step
    let onAsk: (String) -> Void
    @State private var detail: StepDetail?
    @State private var error: String?
    @State private var run: RunRequest?
    @AppStorage("terminalTextSize") private var fontSize: Double = 13

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(detail?.text ?? error ?? "Loading…")
                    .font(.system(size: fontSize, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.9))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(Color(uiColor: LiveTerminalModel.background))
            .navigationTitle(step.title.isEmpty ? step.kind.capitalized : step.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItemGroup(placement: .bottomBar) {
                    if step.kind == "command" || step.kind == "test" {
                        Button { run = RunRequest(command: command, session: session) } label: { Label("Run…", systemImage: "play.fill") }
                    }
                    Spacer()
                    Button {
                        onAsk("About step \(step.id) (\(step.kind) \(step.title)): ")
                        dismiss()
                    } label: { Label("Ask about this", systemImage: "bubble.left") }
                    Button { UIPasteboard.general.string = detail?.text } label: { Image(systemName: "doc.on.doc") }
                }
            }
            .sheet(item: $run) { RunSheet(request: $0) }
            .task {
                guard let c = model.client(for: session) else { return }
                do { detail = try await c.step(session.id, step.id) } catch { self.error = error.localizedDescription }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// The exact command from the transcript: the first block of the detail, before its output.
    private var command: String {
        guard let t = detail?.text else { return step.title }
        let first = t.components(separatedBy: "\n\n").first ?? t
        return first.hasPrefix("$ ") ? String(first.dropFirst(2)) : first
    }
}
