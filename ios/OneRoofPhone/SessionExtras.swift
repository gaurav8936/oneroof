import AVFoundation
import Speech
import SwiftUI
import UIKit
import WebKit

// LAB-2659 one-tap answers · LAB-2661 changes · LAB-2663 voice · LAB-2666 preview: the pieces around a live session.

// MARK: - LAB-2659 · Question card

/// When the session needs you and the Mac can read the choices off its screen, one button per choice. Unknown prompts
/// show no card: the terminal is the fallback. Never answers by itself.
struct QuestionCard: View {
    @Environment(AppModel.self) private var model
    let session: RemoteSession
    @State private var question: Question?
    @State private var sending: String?

    var body: some View {
        Group {
            if let q = question, !q.choices.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    if let card = q.card, card.title != nil {   // ONR-73 (G-04): the Mac's typed card, laid out
                        TypedCardHeader(card: card, risky: q.isRisky)
                    }
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "questionmark.bubble.fill").foregroundStyle(.orange)
                        Text(q.card?.title != nil ? "\(session.agentName) asks to go ahead" : q.text.isEmpty ? "\(session.agentName) is asking" : q.text)
                            .font(.callout).lineLimit(4).foregroundStyle(Look.current.terminalFG)
                        Spacer(minLength: 0)
                        SpeakButton(text: ([q.text] + q.choices.map(\.label)).joined(separator: ". "), id: "q-\(session.id)")   // LAB-2783
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(q.choices, id: \.self) { c in
                                Button { answer(c) } label: {
                                    HStack(spacing: 4) {
                                        if sending == c.label { ProgressView().controlSize(.mini) }
                                        Text(c.label).lineLimit(1)
                                    }
                                    .font(.callout.weight(.semibold))
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(c.safe == true ? .teal : (c.label.lowercased().hasPrefix("no") ? .gray : .orange))
                                .disabled(sending != nil)
                            }
                        }
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if let refused { Text(refused).font(.caption2).foregroundStyle(.red).padding(4) }
                }
                .padding(10)
                .background(Color.orange.opacity(0.16))
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: question)
        .task(id: session.wantsYou) {
            guard session.wantsYou else { question = nil; return }
            while !Task.isCancelled && session.wantsYou {
                if let c = model.client(for: session), let q = try? await c.question(session.id) { if q != question { question = q } }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    @State private var refused: String?

    private func answer(_ c: Question.Choice) {
        guard let client = model.client(for: session) else { return }
        sending = c.label
        Task {
            if question?.needsFaceID(c) == true {   // LAB-2778: "always allow", and any yes to a risky command, need Face ID
                if case .failure(let e) = await Guarded.confirm("\(c.label) for \(session.displayName)") {
                    refused = e.message
                    sending = nil
                    return
                }
            }
            refused = nil
            try? await client.answer(session.id, c)
            try? await Task.sleep(for: .milliseconds(500))
            sending = nil
            question = nil
        }
    }
}

// MARK: - LAB-2661 · Changes

struct ChangesView: View {
    @Environment(AppModel.self) private var model
    let session: RemoteSession
    @State private var changes: Changes?
    @State private var error: String?

    var body: some View {
        List {
            if let c = changes {
                Section {
                    if c.files.isEmpty { Text("No changes in this repo.").foregroundStyle(.secondary) }
                    ForEach(c.files) { f in
                        NavigationLink { DiffView(session: session, file: f) } label: {
                            HStack {
                                Text(statusMark(f.status)).font(.caption.monospaced().bold())
                                    .foregroundStyle(statusColor(f.status)).frame(width: 22)
                                Text(f.path).font(.callout.monospaced()).lineLimit(2).truncationMode(.head)
                                Spacer()
                                if let a = f.added { Text("+\(a)").font(.caption.monospaced()).foregroundStyle(.green) }
                                if let r = f.removed { Text("−\(r)").font(.caption.monospaced()).foregroundStyle(.red) }
                            }
                        }
                    }
                } header: {
                    Text([c.repo.map { ($0 as NSString).lastPathComponent }, c.branch].compactMap { $0 }.joined(separator: " · "))
                }
            } else if let error {
                Text(error).foregroundStyle(.orange)
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Changes")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        guard let c = model.client(for: session) else { return }
        do { changes = try await c.changes(session.id); error = nil } catch { self.error = error.localizedDescription }
    }

    private func statusMark(_ s: String) -> String {
        switch s.trimmingCharacters(in: .whitespaces) { case "??": return "new"; case "A": return "A"; case "D": return "D"; default: return "M" }
    }
    private func statusColor(_ s: String) -> Color {
        switch s.trimmingCharacters(in: .whitespaces) { case "??", "A": return .green; case "D": return .red; default: return .orange }
    }
}

struct DiffView: View {
    @Environment(AppModel.self) private var model
    let session: RemoteSession
    let file: Changes.File
    @State private var diff: FileDiff?
    @State private var error: String?
    @State private var comment: LineComment?          // LAB-2782
    @AppStorage("terminalTextSize") private var fontSize: Double = 13

    struct LineComment: Identifiable { let id = UUID(); let line: Int?; let code: String }

    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            if let d = diff {
                if d.binary == true { Text("Binary file").foregroundStyle(.secondary).padding() } else {
                    let lines = d.diff.components(separatedBy: "\n")
                    let numbers = DiffLines.numbers(lines)
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                            Text(line.isEmpty ? " " : line)
                                .font(.system(size: fontSize - 1, design: .monospaced))
                                .foregroundStyle(color(line))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .background(bg(line))
                                .contextMenu {   // LAB-2782: long-press a line to tell the agent what to change there
                                    if !line.hasPrefix("@@") {
                                        Button { comment = LineComment(line: numbers[i], code: String(line.dropFirst())) } label: {
                                            Label("Comment on this line", systemImage: "text.bubble")
                                        }
                                    }
                                    Button { UIPasteboard.general.string = String(line.dropFirst()) } label: { Label("Copy line", systemImage: "doc.on.doc") }
                                }
                        }
                        if d.truncated == true { Text("… cut at 200 KB").font(.caption).foregroundStyle(.secondary).padding(8) }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
            } else if let error { Text(error).foregroundStyle(.orange).padding() } else { ProgressView().padding() }
        }
        .background(Color(uiColor: LiveTerminalModel.background))
        .navigationTitle((file.path as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $comment) { cm in
            DiffCommentSheet(path: file.path, line: cm.line, code: cm.code) { prompt in
                guard let c = model.client(for: session) else { throw BridgeError(message: "Not connected") }
                try await c.send(session.id, text: prompt, submit: true)
            }
        }
        .task {
            guard let c = model.client(for: session) else { return }
            do { diff = try await c.diff(session.id, path: file.path) } catch { self.error = error.localizedDescription }
        }
    }

    private func color(_ l: String) -> Color {
        let fg = Look.current.terminalFG
        let dark = Look.current.terminalIsDark
        if l.hasPrefix("+++") || l.hasPrefix("---") { return fg.opacity(0.6) }
        if l.hasPrefix("+") { return dark ? Color(red: 0.55, green: 0.9, blue: 0.55) : Color(red: 0.1, green: 0.5, blue: 0.2) }
        if l.hasPrefix("-") { return dark ? Color(red: 1, green: 0.55, blue: 0.55) : Color(red: 0.75, green: 0.15, blue: 0.12) }
        if l.hasPrefix("@@") { return dark ? .cyan : .blue }
        return fg.opacity(0.85)
    }
    private func bg(_ l: String) -> Color {
        if l.hasPrefix("+") && !l.hasPrefix("+++") { return .green.opacity(0.12) }
        if l.hasPrefix("-") && !l.hasPrefix("---") { return .red.opacity(0.12) }
        return .clear
    }
}

// MARK: - LAB-2663 · Voice, recognised on the phone

@MainActor @Observable
final class Dictation {
    var text = ""
    var listening = false
    var error: String?
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let recognizer = SFSpeechRecognizer()

    func start() async {
        error = nil
        let auth = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        guard auth == .authorized else { error = "Allow Speech Recognition in Settings to talk to a session."; return }
        guard await AVAudioApplication.requestRecordPermission() else { error = "Allow the microphone in Settings."; return }
        guard let recognizer, recognizer.isAvailable else { error = "Speech recognition isn't available right now."; return }
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.record, mode: .measurement, options: .duckOthers)
            try s.setActive(true, options: .notifyOthersOnDeactivation)
            let r = SFSpeechAudioBufferRecognitionRequest()
            r.shouldReportPartialResults = true
            if recognizer.supportsOnDeviceRecognition { r.requiresOnDeviceRecognition = true }   // no audio leaves the phone
            request = r
            let input = engine.inputNode
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { [weak r] buf, _ in r?.append(buf) }
            engine.prepare()
            try engine.start()
            listening = true
            task = recognizer.recognitionTask(with: r) { [weak self] result, err in
                Task { @MainActor in
                    if let result { self?.text = result.bestTranscription.formattedString }
                    if err != nil || result?.isFinal == true { self?.stop() }
                }
            }
        } catch {
            self.error = error.localizedDescription
            stop()
        }
    }

    func stop() {
        guard listening || engine.isRunning else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.finish()
        listening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// Hold the mic or tap it: what you say appears, you can edit it, then Send types it into the session and presses Enter.
struct VoiceSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onSend: (String) -> Void
    @State private var dictation = Dictation()

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                TextEditor(text: $dictation.text)
                    .font(.body)
                    .frame(minHeight: 120)
                    .overlay(alignment: .topLeading) {
                        if dictation.text.isEmpty {
                            Text(dictation.listening ? "Listening…" : "Tap the mic and speak").foregroundStyle(.secondary).padding(8)
                        }
                    }
                    .padding(8)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                if let e = dictation.error { Text(e).font(.caption).foregroundStyle(.orange) }
                Button {
                    Task { if dictation.listening { dictation.stop() } else { await dictation.start() } }
                } label: {
                    Image(systemName: dictation.listening ? "stop.circle.fill" : "mic.circle.fill")
                        .font(.system(size: 64))
                        .foregroundStyle(dictation.listening ? .red : .accentColor)
                        .symbolEffect(.pulse, isActive: dictation.listening)
                }
                .accessibilityLabel(dictation.listening ? "Stop" : "Speak")
                Text("Recognised on this \(thisDevice). Nothing is sent to a cloud.").font(.caption2).foregroundStyle(.secondary)
                Spacer()
            }
            .padding()
            .navigationTitle("Speak")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dictation.stop(); dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") { dictation.stop(); onSend(dictation.text); dismiss() }
                        .disabled(dictation.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .task { await dictation.start() }
            .onDisappear { dictation.stop() }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - LAB-2666 · Preview the app a session is building

struct PreviewList: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: RemoteSession
    @State private var ports: [Port]?
    @State private var error: String?
    @State private var opened: URL?

    var body: some View {
        NavigationStack {
            List {
                if let ports {
                    if ports.isEmpty {
                        Text("Nothing from this session is serving on a local port right now.").foregroundStyle(.secondary)
                    }
                    ForEach(ports) { p in
                        Button { open(p) } label: {
                            HStack {
                                Image(systemName: "safari")
                                VStack(alignment: .leading) {
                                    Text("localhost:\(p.port)").font(.callout.monospaced())
                                    if let c = p.command { Text(c).font(.caption).foregroundStyle(.secondary) }
                                }
                            }
                        }
                    }
                } else if let error { Text(error).foregroundStyle(.orange) } else { ProgressView() }
            }
            .navigationTitle("Preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { await load() }
            .refreshable { await load() }
            .navigationDestination(item: $opened) { PreviewPage(url: $0) }
        }
    }

    private func load() async {
        guard let c = model.client(for: session) else { return }
        do { ports = try await c.ports(session.id); error = nil } catch { self.error = error.localizedDescription }
    }

    private func open(_ p: Port) {
        guard let c = model.client(for: session) else { return }
        Task {
            do { opened = try await c.preview(port: p.port) } catch { self.error = error.localizedDescription }
        }
    }
}

extension URL: @retroactive Identifiable { public var id: String { absoluteString } }

struct PreviewPage: View {
    let url: URL
    @State private var reload = 0
    var body: some View {
        WebPage(url: url, reload: reload)
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle(url.host ?? "Preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button { reload += 1 } label: { Image(systemName: "arrow.clockwise") } }
                ToolbarItem(placement: .topBarTrailing) { Button { UIApplication.shared.open(url) } label: { Image(systemName: "safari") } }
            }
    }
}

struct WebPage: UIViewRepresentable {
    let url: URL
    let reload: Int
    func makeUIView(context: Context) -> WKWebView {
        let w = WKWebView()
        w.allowsBackForwardNavigationGestures = true
        w.load(URLRequest(url: url))
        return w
    }
    func updateUIView(_ w: WKWebView, context: Context) {
        if context.coordinator.reload != reload { context.coordinator.reload = reload; w.reload() }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var reload = 0 }
}


/// ONR-73 (iPad parity G-04) · a typed card from roofd's ask queue as the Mac's Inbox shows it: the kind chip coloured by
/// risk, the title, why, and the detail (folded past a few lines).
struct TypedCardHeader: View {
    let card: Question.Card
    let risky: Bool
    @State private var more = false
    private var color: Color {
        switch card.kind {
        case "Files", "Send": return .teal
        case "Shell", "Spend", "Account": return .red
        default: return .orange
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(card.kind.uppercased()).font(.caption2.weight(.heavy)).foregroundStyle(color)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(color.opacity(0.15), in: Capsule())
                if risky { Text("RISKY").font(.caption2.weight(.heavy)).foregroundStyle(.red) }
                if let src = card.source, !src.isEmpty { Text(src).font(.caption2).foregroundStyle(.secondary) }
            }
            if let t = card.title, !t.isEmpty { Text(t).font(.callout.weight(.semibold)).foregroundStyle(Look.current.terminalFG) }
            if let w = card.why, !w.isEmpty { Text(w).font(.caption).foregroundStyle(Look.current.terminalFG.opacity(0.8)) }
            if let d = card.detail, !d.isEmpty {
                Text(d).font(.caption.monospaced()).lineLimit(more ? nil : 4).foregroundStyle(Look.current.terminalFG.opacity(0.85))
                    .textSelection(.enabled)
                if d.split(separator: "\n").count > 4 || d.count > 300 {
                    Button(more ? "Less" : "More") { more.toggle() }.font(.caption.weight(.semibold))
                }
            }
        }
    }
}
