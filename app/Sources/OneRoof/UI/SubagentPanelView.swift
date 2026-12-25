import AppKit
import SwiftUI
import OneRoofCore

/// ONR-182 · a subagent's own stream, in the session panel where the lead's terminal is. Selecting a subagent row works
/// like selecting a companion (owner 2026-12-18): the right-hand panel shows that agent's work, not the lead's, and no
/// new panel opens. Claude subagents have no terminal, so this follows their transcript live; the lead's terminal is
/// cached and comes back when the lead is selected again.
struct SubagentPanelView: View {
    @Environment(\.theme) private var t
    let sub: Subagent
    let lead: BoardItem
    let onBack: () -> Void
    @StateObject private var feed = SubagentStreamFeed()
    @State private var follow = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Rectangle().fill(t.separator.color).frame(height: 1)
            if sub.transcript == nil, let screen = sub.screen {
                savedScreen(screen)
            } else if sub.transcript == nil {
                noTranscript
            } else {
                stream
            }
        }
        .background(t.terminal.background.color)
        .onAppear { feed.start(path: sub.transcript, running: sub.isRunning) }
        .onChange(of: sub.isRunning) { _, running in feed.start(path: sub.transcript, running: running) }
        .onChange(of: sub.id) { _, _ in feed.start(path: sub.transcript, running: sub.isRunning) }
        .onDisappear { feed.stop() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("Subagent").ui(10, .bold, mono: true).tracking(0.4).foregroundStyle(t.text3.color)
            Text(sub.name).ui(13, .semibold).foregroundStyle(t.terminal.foreground.color).lineLimit(1).truncationMode(.tail)
            Text(SubagentDetail.status(sub, now: Date())).ui(12, .medium)
                .foregroundStyle((sub.isRunning ? t.now : t.statusDone).color).lineLimit(1)
            Text("\(sub.model.isEmpty ? "model not recorded" : sub.model) · \(SubagentCard.tokens(sub.tokens)) tokens")
                .ui(11.5, mono: true).foregroundStyle(t.text3.color).lineLimit(1)
            Spacer(minLength: 8)
            Button { follow.toggle() } label: {
                Text(follow ? "Following ↓" : "Follow ↓").ui(11.5, .medium).foregroundStyle(t.text2.color)
            }
            .buttonStyle(.plain)
            .help(follow ? "New lines scroll into view; click to stop" : "Scroll to new lines as they arrive")
            Button(action: onBack) {
                Text("Back to \(lead.session.name)").ui(11.5, .medium).foregroundStyle(t.accentText.color).lineLimit(1)
            }
            .buttonStyle(.plain)
            .help("Show the lead's terminal again")
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Subagent \(sub.name), \(sub.isRunning ? "running" : "finished")")
    }

    private var stream: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if feed.lines.isEmpty {
                        Text(feed.loaded ? "No lines yet." : "Reading its transcript…").ui(12.5, mono: true).foregroundStyle(t.text3.color)
                    }
                    ForEach(feed.lines) { line in row(line).id(line.id) }
                    Color.clear.frame(height: 1).id(Int.max)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .textSelection(.enabled)
            }
            .onChange(of: feed.lines.count) { _, _ in if follow { proxy.scrollTo(Int.max, anchor: .bottom) } }
            .onChange(of: follow) { _, on in if on { proxy.scrollTo(Int.max, anchor: .bottom) } }
            .onAppear { proxy.scrollTo(Int.max, anchor: .bottom) }
        }
    }

    @ViewBuilder private func row(_ line: SubagentStreamLine) -> some View {
        switch line.kind {
        case .asked:
            labelled("Asked", line.text, t.text2.color)
        case .said:
            Text(line.text).ui(12.5, mono: true).foregroundStyle(t.terminal.foreground.color).fixedSize(horizontal: false, vertical: true)
        case .tool:
            Text("● " + line.text).ui(12.5, .semibold, mono: true).foregroundStyle(t.accentText.color).lineLimit(2)
        case .result:
            Text(line.text).ui(12, mono: true).foregroundStyle(t.text3.color).padding(.leading, 16).fixedSize(horizontal: false, vertical: true)
        case .error:
            Text(line.text).ui(12, mono: true).foregroundStyle(t.diffDelText.color).padding(.leading, 16).fixedSize(horizontal: false, vertical: true)
        case .handback:
            labelled("Handed back", line.text, t.statusDone.color)
        }
    }

    private func labelled(_ label: String, _ text: String, _ colour: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).ui(10, .bold, mono: true).tracking(0.4).foregroundStyle(colour)
            Text(text).ui(12.5, mono: true).foregroundStyle(t.terminal.foreground.color).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }

    /// ONR-185: a finished managed helper (any agent): its last screen, saved by One Roof while it ran.
    private func savedScreen(_ path: String) -> some View {
        let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Its last screen, saved by One Roof while it ran.").ui(11.5).foregroundStyle(t.text3.color)
                    if !sub.asked.isEmpty { labelled("Asked", sub.asked, t.text2.color) }
                    Text(text.isEmpty ? "The saved screen is empty." : text).ui(12, mono: true)
                        .foregroundStyle(t.terminal.foreground.color).fixedSize(horizontal: false, vertical: true)
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .textSelection(.enabled)
            }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    /// Inferred subagents (Codex, Kimi, Gemini children seen as new panes) and older Claude Code have no per-agent file.
    private var noTranscript: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(sub.id.hasPrefix("helper:") ? "This helper finished before One Roof saved its screen (it ran on an older version, or ended within seconds)."
                 : sub.inferred ? "This subagent was seen as a new pane under the session; its agent keeps no transcript of its own."
                 : "This Claude version keeps no separate transcript for its subagents.")
                .ui(12.5).foregroundStyle(t.text2.color)
            if !sub.asked.isEmpty { labelled("Asked", sub.asked, t.text2.color) }
            if let last = sub.lastText, !last.isEmpty { labelled("Latest words", last, t.text2.color) }
            Spacer()
        }
        .padding(14)
    }
}

/// Reads a subagent transcript off the main thread when it grows; once for a finished agent.
@MainActor
final class SubagentStreamFeed: ObservableObject {
    @Published private(set) var lines: [SubagentStreamLine] = []
    @Published private(set) var loaded = false
    private var timer: Timer?
    private var path: String?
    private var lastSize: UInt64 = .max
    /// The newest part of a very long transcript is what a terminal would show anyway.
    static let tailBytes = 4 << 20

    func start(path: String?, running: Bool) {
        stop()
        self.path = path
        lastSize = .max
        refresh()
        guard running else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func stop() { timer?.invalidate(); timer = nil }

    private func refresh() {
        guard let path else { loaded = true; return }
        let size = ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.uint64Value ?? 0
        guard size != lastSize else { return }
        lastSize = size
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let data = EngineHub.tail(path, bytes: SubagentStreamFeed.tailBytes) ?? Data()
            var text = String(decoding: data, as: UTF8.self)
            // A tail read can start mid-line: drop the partial first line.
            if UInt64(data.count) < size, let nl = text.firstIndex(of: "\n") { text = String(text[text.index(after: nl)...]) }
            let parsed = SubagentStream.lines(jsonl: text)
            DispatchQueue.main.async { self?.lines = parsed; self?.loaded = true }
        }
    }
}
