import SwiftUI

/// One session: a live terminal (LAB-2405) when the session's holder supports a second screen, else its screen as
/// text (refreshed every second or so). Live = the terminal and nothing else (owner 4 Dec, LAB-2504): you type into it
/// directly; SwiftTerm's keyboard bar has Esc, Ctrl, Tab, the arrows and hide-keyboard. The text view keeps the question
/// banner, quick keys and a reply box, since it has no other way to type.
struct SessionView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var session: RemoteSession
    @State private var live: LiveTerminalModel?
    @State private var text = ""
    @State private var reply = ""
    @State private var error: String?
    @AppStorage("terminalTextSize") private var fontSize: Double = 13
    @State private var follow = true
    @State private var confirmClose = false
    @FocusState private var replyFocused: Bool
    @State private var keyboardUp = false
    @State private var showHistory = false

    private let keys: [(String, String?, [UInt8])] = [   // label, bridge key, bytes for the live terminal
        ("1", nil, [0x31]), ("2", nil, [0x32]), ("3", nil, [0x33]), ("⏎", "enter", [0x0D]), ("Esc", "esc", [0x1B]),
        ("↑", "up", [0x1B, 0x5B, 0x41]), ("↓", "down", [0x1B, 0x5B, 0x42]), ("Tab", "tab", [0x09]),
        ("⇧Tab", "shift-tab", [0x1B, 0x5B, 0x5A]), ("^C", "ctrl-c", [0x03]),
    ]

    private var isLive: Bool {
        guard let live else { return false }
        switch live.state {
        case .connecting, .live, .ended: return true
        default: return false
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !isLive && session.needsYou && !session.question.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "questionmark.bubble.fill").foregroundStyle(.orange)
                    Text(session.question).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(10)
                .background(Color.orange.opacity(0.12))
            }
            if let note = liveNote {
                Text(note).font(.caption).foregroundStyle(.secondary).padding(6).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let error {
                Text(error).font(.caption).foregroundStyle(.orange).padding(6).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let live, isLive {
                LiveTerminalView(model: live)
                    .background(Color(red: 0x1d / 255, green: 0x1f / 255, blue: 0x21 / 255))
                    .overlay(alignment: .bottomTrailing) {
                        // LAB-2513: one tap puts the keyboard away; a tap on the terminal brings it back.
                        if keyboardUp {
                            Button { live.hideKeyboard() } label: {
                                Image(systemName: "keyboard.chevron.compact.down")
                                    .font(.system(size: 17, weight: .semibold))
                                    .padding(10)
                                    .background(.ultraThinMaterial, in: Circle())
                            }
                            .padding(10)
                            .accessibilityLabel("Hide the keyboard")
                        }
                    }
            } else {
                textScreen
                keyBar
                replyBar
            }
        }
        .background(isLive ? Color(red: 0x1d / 255, green: 0x1f / 255, blue: 0x21 / 255) : Color(.systemBackground))
        .navigationTitle(session.displayName)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
        .sheet(isPresented: $showHistory) { HistorySheet(sessionId: session.id, title: session.displayName, fontSize: fontSize) }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(isLive ? Color(red: 0x1d / 255, green: 0x1f / 255, blue: 0x21 / 255) : Color(.systemBackground), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(isLive ? .dark : nil, for: .navigationBar)
        .toolbar {
            if let live, isLive {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        if keyboardUp { live.hideKeyboard() } else { live.showKeyboard() }
                    } label: { Image(systemName: keyboardUp ? "keyboard.chevron.compact.down" : "keyboard") }
                    .accessibilityLabel(keyboardUp ? "Hide the keyboard" : "Show the keyboard")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Section("Text size: \(Int(fontSize)) pt") {
                        Button { setSize(fontSize + 1) } label: { Label("Larger", systemImage: "plus.magnifyingglass") }
                        Button { setSize(fontSize - 1) } label: { Label("Smaller", systemImage: "minus.magnifyingglass") }
                    }
                    Section {
                        ForEach([11.0, 13.0, 15.0, 17.0], id: \.self) { v in
                            Button { setSize(v) } label: {
                                if v == fontSize { Label("\(Int(v)) pt", systemImage: "checkmark") } else { Text("\(Int(v)) pt") }
                            }
                        }
                    }
                } label: { Image(systemName: "textformat.size") }
                .accessibilityLabel("Text size")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if !isLive { Toggle(isOn: $follow) { Label("Follow output", systemImage: "arrow.down.to.line") } }
                    Button { live?.hideKeyboard(); showHistory = true } label: { Label("History as text", systemImage: "text.alignleft") }
                    Button { act { try await $0.interrupt(session.id) } } label: { Label("Interrupt (Ctrl-C)", systemImage: "stop.circle") }
                    Button(role: .destructive) { confirmClose = true } label: { Label("Close session", systemImage: "xmark.circle") }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .confirmationDialog("Close this session on your Mac?", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Close session", role: .destructive) {
                act { try await $0.close(session.id) }
                dismiss()
            }
        }
        .onAppear { startLive() }
        .onDisappear { live?.stop() }
        .task {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .milliseconds(isLive ? 3000 : (replyFocused ? 2000 : 1200)))
            }
        }
    }

    private var liveNote: String? {
        guard let live else { return nil }
        switch live.state {
        case .unsupported(let m): return m
        case .failed(let m): return "Live view unavailable (\(m)); showing text."
        case .ended: return "The session's program has ended."
        default: return nil
        }
    }

    private func startLive() {
        guard live == nil, let c = model.client, !session.exited else { return }
        live = LiveTerminalModel(client: c, sessionId: session.id, fontSize: fontSize)
    }

    private func setSize(_ v: Double) {
        fontSize = min(22, max(8, v))
        live?.setFontSize(fontSize)
    }

    private var textScreen: some View {
        ScrollViewReader { proxy in
            ScrollView([.vertical, .horizontal]) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(text.isEmpty ? " " : text)
                        .font(.system(size: fontSize, design: .monospaced))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: true, vertical: true)
                        .padding(8)
                    Color.clear.frame(height: 1).id("bottom")
                }
            }
            .defaultScrollAnchor(.topLeading)   // a short screen sits top-left, not centred (owner screenshot 23:13)
            .background(Color(.secondarySystemBackground))
            .onChange(of: text) { if follow { proxy.scrollTo("bottom", anchor: .bottomLeading) } }
            .onAppear { proxy.scrollTo("bottom", anchor: .bottomLeading) }
        }
    }

    private var keyBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(keys, id: \.0) { k in
                    Button(k.0) {
                        if isLive, let live { live.sendBytes(k.2) } else {
                            act { try await $0.send(session.id, text: k.1 == nil ? String(decoding: k.2, as: UTF8.self) : "", key: k.1) }
                        }
                    }
                    .font(.callout.monospaced())
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
        }
        .disabled(session.exited)
    }

    private var replyBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(session.exited ? "Session ended" : "Reply to \(session.agentName)…", text: $reply, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.roundedBorder)
                .focused($replyFocused)
                .disabled(session.exited)
            Button {
                let msg = reply
                reply = ""
                if isLive, let live { live.sendText(msg, submit: true) } else {
                    act { try await $0.send(session.id, text: msg, submit: true) }
                }
            } label: {
                Image(systemName: "arrow.up.circle.fill").font(.title2)
            }
            .disabled(reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || session.exited)
        }
        .padding(.horizontal, 8).padding(.bottom, 8).padding(.top, 2)
    }

    private func load() async {
        guard let c = model.client else { return }
        do {
            if isLive {
                session = try await c.screen(session.id, lines: 1).session   // the question and status only
            } else {
                let s = try await c.screen(session.id)
                if s.text != text { text = s.text }
                session = s.session
            }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func act(_ f: @escaping (BridgeClient) async throws -> Void) {
        guard let c = model.client else { return }
        Task {
            do { try await f(c); error = nil } catch { self.error = error.localizedDescription }
            try? await Task.sleep(for: .milliseconds(300))
            await load()
        }
    }
}

/// The session's output as plain text, up to 2000 lines (LAB-2512): scroll, select and copy anything, whatever the
/// agent's screen mode.
struct HistorySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let sessionId: String
    let title: String
    let fontSize: Double
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView([.vertical, .horizontal]) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(text.isEmpty ? (error ?? "Loading…") : text)
                            .font(.system(size: fontSize, design: .monospaced))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: true, vertical: true)
                            .padding(8)
                        Color.clear.frame(height: 1).id("end")
                    }
                }
                .defaultScrollAnchor(.bottomLeading)
                .onChange(of: text) { proxy.scrollTo("end", anchor: .bottomLeading) }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarLeading) {
                    Button { UIPasteboard.general.string = text } label: { Image(systemName: "doc.on.doc") }
                        .accessibilityLabel("Copy all")
                }
            }
            .task {
                do { text = try await model.client?.screen(sessionId, lines: 2000).text ?? "" }
                catch { self.error = error.localizedDescription }
            }
        }
    }
}
