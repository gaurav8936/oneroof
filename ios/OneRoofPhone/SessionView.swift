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
    /// ONR-71 (owner 12-15): the turn bar is optional, off by default; with it off a swipe simply scrolls the terminal.
    @AppStorage("showTurnRail") private var showRail = false
    @State private var follow = true
    @State private var confirmClose = false
    @State private var closing = false
    var onExit: (() -> Void)? = nil
    @FocusState private var replyFocused: Bool
    @State private var keyboardUp = false
    @State private var showHistory = false
    @State private var attach = AttachModel()          // LAB-2682
    @State private var map = MapModel()                // LAB-2677
    @State private var selectText: SelectPayload?             // LAB-2679
    @State private var showVoice = false               // LAB-2663
    @State private var showChanges = false             // LAB-2661
    @State private var showFiles = false               // LAB-2828
    @State private var showCrew = false                // ONR-156: the session's Crew (lead, companions, helpers)
    @State private var showAgents = false              // ONR-156: the whole agent tree it belongs to
    @State private var viewer: SessionViewerRequest?
    @State private var viewerAfterSelection: URL?
    @State private var showSnippets = false            // LAB-2781
    @State private var context: SessionContext?        // LAB-2665
    @State private var jump: JumpTarget?               // LAB-2684: the turn picked on the rail
    @AppStorage("terminalAutocorrect") private var autocorrect = true   // ONR-34
    @State private var runRequest: RunRequest?         // ONR-31: a command picked off the screen
    @State private var runChoices: [String] = []       // ONR-33: the key bar's Run (commands on the screen)
    @State private var showRunPicker = false
    @State private var inPlace: String?                // ONR-43: the phone's own history over the terminal (from turn id)

    private let keys: [(String, String?, [UInt8])] = [   // label, bridge key, bytes for the live terminal
        ("1", nil, [0x31]), ("2", nil, [0x32]), ("3", nil, [0x33]), ("⏎", "enter", [0x0D]), ("Esc", "esc", [0x1B]),
        ("↑", "up", [0x1B, 0x5B, 0x41]), ("↓", "down", [0x1B, 0x5B, 0x42]), ("Tab", "tab", [0x09]),
        ("⇧Tab", "shift-tab", [0x1B, 0x5B, 0x5A]), ("^C", "ctrl-c", [0x03]),
    ]

    private var isLive: Bool {
        guard let live else { return false }
        switch live.state {
        case .connecting, .live, .reconnecting, .ended: return true
        default: return false
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !isLive && session.wantsYou && !session.question.isEmpty {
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
                QuestionCard(session: session)
                LiveTerminalView(model: live)
                    .padding(.trailing, !showRail || map.milestones.isEmpty ? 0 : ProgressRail.width)   // ONR-35: text never under the rail
                    .background(Color(uiColor: LiveTerminalModel.background))
                    .overlay(alignment: .trailing) {
                        // LAB-2684: drag the rail for a preview; let go to read that turn. ONR-71: only when turned on.
                        if showRail {
                            ProgressRail(map: map, status: statusColor) { id in live.hideKeyboard(); jump = JumpTarget(id: id) }
                                .padding(.trailing, 2)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        // ONR-71: the one control of simple scrolling: back to the newest line.
                        TimelineView(.periodic(from: .now, by: 0.4)) { _ in
                            if live.isAwayFromBottom {
                                Button { live.backToBottom() } label: {
                                    Label("Back to bottom", systemImage: "arrow.down")
                                        .font(.subheadline.weight(.semibold))
                                        .padding(.horizontal, 16).padding(.vertical, 9)
                                        .background(.regularMaterial, in: Capsule())
                                        .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                                }
                                .padding(.bottom, 12)
                                .accessibilityLabel("Back to bottom")
                            }
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        // LAB-2513: one tap puts the keyboard away; a tap on the terminal brings it back.
                        if keyboardUp {
                            Button { live.hideKeyboard() } label: {
                                Image(systemName: "keyboard.chevron.compact.down")
                                    .font(.system(size: 17, weight: .semibold))
                                    .padding(10)
                                    .background(.ultraThinMaterial, in: Circle())
                            }
                            .padding(.trailing, 22).padding(.bottom, 10)
                            .accessibilityLabel("Hide the keyboard")
                        }
                    }
                    .overlay {
                        if let start = inPlace {   // ONR-43: the phone's own history, in place
                            ConversationView(session: session, start: start, atNewest: true, onAsk: { ask($0) },
                                             onCurrent: { withAnimation(.easeInOut(duration: 0.18)) { inPlace = nil } })
                                .transition(.opacity)
                        }
                    }
                AttachStrip(attach: attach)
            } else {
                QuestionCard(session: session)
                textScreen
                AttachStrip(attach: attach)
                keyBar
                replyBar
            }
        }
        // LAB-2675: the dark reaches every edge (safe areas, where the keyboard was), and the tab bar stays away so
        // nothing light pops in when the keyboard goes down.
        .background((isLive ? Color(uiColor: LiveTerminalModel.background) : Color(.systemBackground)).ignoresSafeArea())
        .toolbar(.hidden, for: .tabBar)
        .navigationTitle(session.displayName)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
        .sheet(isPresented: $showHistory) { HistorySheet(sessionId: session.id, title: session.displayName, fontSize: fontSize) }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(isLive ? Color(uiColor: LiveTerminalModel.background) : Color(.systemBackground), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(isLive ? (Look.current.terminalIsDark ? .dark : .light) : nil, for: .navigationBar)
        .toolbar {
            // LAB-2665: the session's Linear issue under its name; a tap opens it.
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(session.displayName).font(.headline).lineLimit(1)
                    if let t = context?.tickets.first {
                        Button { if let u = t.url.flatMap(URL.init(string:)) { UIApplication.shared.open(u) } } label: {
                            Text("\(t.key) · \(t.title)").font(.caption2).lineLimit(1)
                        }
                        .foregroundStyle(.teal)
                    } else if let w = context?.workstream ?? session.workstream {
                        Text(w).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(isLive ? Look.current.terminalFG : .primary)
            }
            if let live, isLive {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        if keyboardUp { live.hideKeyboard() } else { live.showKeyboard() }
                    } label: { Image(systemName: keyboardUp ? "keyboard.chevron.compact.down" : "keyboard") }
                    .accessibilityLabel(keyboardUp ? "Hide the keyboard" : "Show the keyboard")
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                // ONR-36: the bar had 5 buttons and iOS dropped the last ones (Quit among them); the Viewer is in •••.
                if !session.exited {
                    AttachButton(sessionId: session.id, attach: attach)
                    Button { confirmClose = true } label: { Image(systemName: "power") }
                        .accessibilityLabel("Quit session")
                        .disabled(closing)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Section {
                        Button { openViewer() } label: { Label("Viewer", systemImage: "globe") }
                        Button { live?.hideKeyboard(); showSnippets = true } label: { Label("Snippets", systemImage: "text.badge.plus") }
                        Button { openSelect() } label: { Label("Select text", systemImage: "selection.pin.in.out") }
                        Button { live?.hideKeyboard(); jump = JumpTarget(id: map.milestones.last?.id ?? "") } label: {
                            Label("Conversation", systemImage: "text.bubble")
                        }
                        if let last = map.milestones.last {   // ONR-41: the native reader, by choice only
                            Button { openInPlace(last.id) } label: {
                                Label("Read from newest", systemImage: "text.line.last.and.arrowtriangle.forward")
                            }
                        }
                        Button { live?.hideKeyboard(); showChanges = true } label: { Label("Changes", systemImage: "plusminus") }
                        Button { live?.hideKeyboard(); showFiles = true } label: { Label("Files", systemImage: "doc.on.doc") }
                    }
                    Section("Crew") {   // ONR-156 (needs helper 0.18+ for the session tabs)
                        Button { live?.hideKeyboard(); showCrew = true } label: { Label("Session activity and crew", systemImage: "person.3") }
                            .accessibilityIdentifier("session.crew")
                        Button { live?.hideKeyboard(); showAgents = true } label: { Label("Agent tree", systemImage: "point.3.connected.trianglepath.dotted") }
                            .accessibilityIdentifier("session.agents")
                    }
                    Section {
                        if !session.exited {
                            Button { live?.hideKeyboard(); showVoice = true } label: { Label("Speak", systemImage: "mic") }
                        }
                        Button { live?.hideKeyboard(); showHistory = true } label: { Label("History as text", systemImage: "text.alignleft") }
                    }
                    Menu {
                        Button { setSize(fontSize + 1) } label: { Label("Larger", systemImage: "plus.magnifyingglass") }
                        Button { setSize(fontSize - 1) } label: { Label("Smaller", systemImage: "minus.magnifyingglass") }
                        ForEach([11.0, 13.0, 15.0, 17.0], id: \.self) { v in
                            Button { setSize(v) } label: {
                                if v == fontSize { Label("\(Int(v)) pt", systemImage: "checkmark") } else { Text("\(Int(v)) pt") }
                            }
                        }
                    } label: { Label("Text size: \(Int(fontSize)) pt", systemImage: "textformat.size") }
                    if let live, isLive {
                        Menu {
                            Button { live.container.changeZoom(by: 1.5) } label: { Label("Zoom in", systemImage: "plus.magnifyingglass") }
                            Button { live.container.changeZoom(by: 1 / 1.5) } label: { Label("Zoom out", systemImage: "minus.magnifyingglass") }
                            Button { live.container.setZoomScale(1, animated: true) } label: { Label("Reset zoom", systemImage: "arrow.counterclockwise") }
                        } label: { Label("Zoom", systemImage: "magnifyingglass") }
                    }
                    if !isLive { Toggle(isOn: $follow) { Label("Follow output", systemImage: "arrow.down.to.line") } }
                    if isLive {
                        Toggle(isOn: $autocorrect) { Label("Autocorrect", systemImage: "textformat.abc.dottedunderline") }
                    }
                    Section {
                        if !session.exited {
                            Button { act { try await $0.interrupt(session.id) } } label: { Label("Interrupt (Ctrl-C)", systemImage: "stop.circle") }
                        }
                        Button { exit() } label: { Label("Leave session view", systemImage: "rectangle.portrait.and.arrow.right") }
                        if !session.exited {   // ONR-36: an explicit way to end the session (no more typing /exit)
                            Button(role: .destructive) { live?.hideKeyboard(); confirmClose = true } label: {
                                Label("Quit session", systemImage: "power")
                            }
                        }
                    }
                } label: { Image(systemName: "ellipsis.circle").accessibilityIdentifier("session.more") }
            }
        }
        .sheet(item: $selectText,
               onDismiss: {
                   if let url = viewerAfterSelection {
                       viewerAfterSelection = nil
                       openViewer(url)
                   }
               }) { p in
            SelectSheet(text: p.text, session: session, fontSize: fontSize) {
                viewerAfterSelection = $0
                selectText = nil
            }
        }
        .sheet(isPresented: $showCrew) {
            NavigationStack {
                PadCrewTab(session: session)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showCrew = false } } }
            }
        }
        .sheet(isPresented: $showAgents) {
            NavigationStack {
                PadAgentsTab(sessionId: session.id)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showAgents = false } } }
            }
        }
        .sheet(isPresented: $showVoice) {
            VoiceSheet { said in
                if isLive, let live { live.sendText(said, submit: true) } else { act { try await $0.send(session.id, text: said, submit: true) } }
            }
        }
        .sheet(item: $viewer) { SessionViewerSheet(session: session, initialURL: $0.url) }
        .sheet(item: $runRequest) { RunSheet(request: $0) }
        // ONR-33: Run on the key bar: the newest commands on the screen, one tap each, or pick text yourself.
        .confirmationDialog("Run a command from the screen", isPresented: $showRunPicker, titleVisibility: .visible) {
            ForEach(runChoices, id: \.self) { c in
                Button(c.count > 60 ? String(c.prefix(57)) + "…" : c) { runRequest = RunRequest(command: c, session: session) }
            }
            Button("Select text…") { openSelect() }
        } message: {
            Text("It runs in a new terminal in \(session.place ?? session.cwd), after one look at it.")
        }
        .onChange(of: autocorrect) { _, on in live?.setAutocorrect(on && !session.shell) }
        .sheet(isPresented: $showSnippets) {
            SnippetsSheet { s in
                if isLive, let live { live.sendText(s, submit: true) } else { act { try await $0.send(session.id, text: s, submit: true) } }
            }
        }
        .navigationDestination(isPresented: $showChanges) { ChangesView(session: session) }
        .navigationDestination(isPresented: $showFiles) { FilesList(session: session) }
        .navigationDestination(item: $jump) { j in ConversationView(session: session, start: j.id) { ask($0) } }
        .task(id: session.id) {
            if let c = model.client(for: session) { await map.poll(client: c, sessionId: session.id) }
        }
        .task(id: session.id) { context = try? await model.client(for: session)?.context(session.id) }
        .confirmationDialog("Quit this session on your Mac?", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Quit session", role: .destructive) { quit() }
            Button("Leave session view") { exit() }
        } message: {
            Text("Quitting ends the running program. Leaving keeps it running on your Mac.")
        }
        .onAppear { startLive(); model.openSessions += 1; Push.shared.onScreen = session.id }
        .onDisappear {
            live?.onOpenViewer = nil
            live?.onSelectText = nil
            live?.stop()
            live = nil
            model.openSessions -= 1
            if Push.shared.onScreen == session.id { Push.shared.onScreen = nil }
        }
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
        case .reconnecting: return "Reconnecting…"
        default: return nil
        }
    }

    private var statusColor: Color {
        if session.wantsYou { return .orange }
        if session.exited { return .gray }
        return session.status == "working" ? .blue : .gray
    }

    /// LAB-2679: the phone's own terminal buffer (wrapped rows joined) when live, else the screen text.
    private func openSelect() {
        live?.hideKeyboard()
        if let live, isLive { selectText = SelectPayload(text: TerminalText.snapshot(live.view.getTerminal())) } else { selectText = SelectPayload(text: text) }
    }

    /// "Ask about this" from the map: the reference goes into the prompt, the keyboard comes up for the rest.
    private func ask(_ prefix: String) {
        if isLive, let live { live.sendText(prefix, submit: false); live.showKeyboard() } else { reply = prefix; replyFocused = true }
    }

    private func startLive() {
        guard live == nil, let c = model.client(for: session), !session.exited else { return }
        let terminal = LiveTerminalModel(client: c, sessionId: session.id, fontSize: fontSize)
        terminal.onOpenViewer = { openViewer($0) }
        terminal.onSelectText = { openSelect() }
        terminal.onRunCommand = { runRequest = RunRequest(command: $0, session: session) }
        terminal.onRunPicker = { [weak terminal] in
            guard let terminal else { return }
            let cmds = CleanCommand.detect(in: TerminalText.snapshot(terminal.view.getTerminal()))
            if cmds.isEmpty { openSelect(); return }
            terminal.hideKeyboard()
            runChoices = Array(cmds.reversed().prefix(5))
            showRunPicker = true
        }
        terminal.onQuit = { confirmClose = true }
        terminal.onSnippets = { showSnippets = true }
        // ONR-43 (owner 12-14): scrolling on the phone never moves the Mac. On an agent's full-screen view (Claude,
        // Codex: no history on the phone) a downward swipe fades the same area into the phone's own copy of the
        // conversation, at its newest end; "↓ Current" returns. No navigation, no bytes to the Mac; with no record yet,
        // the swipe does nothing. Normal-screen sessions (Antigravity, shells) scroll their own history as before.
        // ONR-71: with the turn bar off (the default) a swipe simply scrolls the terminal; the in-place history only
        // comes with the turn bar.
        terminal.onReadEarlier = session.shell || !showRail ? nil : { [weak terminal] in
            if let last = map.milestones.last {
                terminal?.hideKeyboard()
                openInPlace(last.id)
            }
            return true
        }
        terminal.testExtra = { " inplace=\(inPlace != nil) milestones=\(map.milestones.count) previews=\(ConversationMapTest.previewsShown)" }   // ONR-52 / ONR-69 battery
        terminal.setAutocorrect(autocorrect && !session.shell)   // ONR-34: a plain shell keeps raw typing
        live = terminal
    }

    private func openInPlace(_ start: String) {
        live?.hideKeyboard()
        withAnimation(.easeInOut(duration: 0.18)) { inPlace = start }
    }

    private func openViewer(_ url: URL? = nil) {
        live?.hideKeyboard()
        selectText = nil
        viewer = SessionViewerRequest(url: url?.absoluteString)
    }

    private func exit() {
        if let onExit { onExit() } else { dismiss() }
    }

    private func quit() {
        guard !closing else { return }
        guard let client = model.client(for: session) else {
            error = "This session’s Mac is unavailable."
            return
        }
        closing = true
        Task {
            defer { closing = false }
            do {
                try await client.close(session.id)
                exit()
                await model.refresh()
            } catch {
                self.error = error.localizedDescription
            }
        }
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
        guard let c = model.client(for: session) else { return }
        do {
            // LAB-2676: state changes only when something did, so SwiftUI doesn't re-render the screen every poll.
            if isLive {
                let s = try await c.screen(session.id, lines: 1).session   // the question and status only
                if s != session { session = s }
            } else {
                let s = try await c.screen(session.id)
                if s.text != text { text = s.text }
                if s.session != session { session = s.session }
            }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func act(_ f: @escaping (BridgeClient) async throws -> Void) {
        guard let c = model.client(for: session) else { return }
        Task {
            do { try await f(c); error = nil } catch { self.error = error.localizedDescription }
            try? await Task.sleep(for: .milliseconds(300))
            await load()
        }
    }
}

struct SessionViewerRequest: Identifiable { let id = UUID(); let url: String? }

struct SelectPayload: Identifiable { let id = UUID(); let text: String }
struct JumpTarget: Identifiable, Hashable { let id: String }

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
                do { text = try await model.client(forId: sessionId)?.screen(sessionId, lines: 2000).text ?? "" }
                catch { self.error = error.localizedDescription }
            }
        }
    }
}

