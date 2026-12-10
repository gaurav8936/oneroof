import SwiftTerm
import SwiftUI
import UIKit

// LAB-2679 · Select mode: the terminal's text frozen into a native text view (system handles, Select All, Copy).
// LAB-2680 · Clean copy: a command copied off a terminal screen runs when pasted.
// LAB-2681 · Run…: a picked command runs in a new terminal (in the session's folder) or an open one.

enum TerminalText {
    /// The phone's own buffer (scrollback + screen) with soft-wrapped rows joined back into the lines the program
    /// printed, trailing padding dropped. On the alternate screen (Claude, Codex) that is the screen itself.
    static func snapshot(_ t: Terminal) -> String {
        var lines: [String] = []
        var current: String?
        var row = 0
        while row < 300_000 {
            guard let line = t.getScrollInvariantLine(row: row) else {
                if current != nil { break }      // past the end
                row += 1                          // before the first kept row (trimmed scrollback)
                continue
            }
            let nextWraps = t.getScrollInvariantLine(row: row + 1)?.isWrapped ?? false
            let text = line.translateToString(trimRight: !nextWraps)
            if line.isWrapped, current != nil { current! += text } else {
                if let c = current { lines.append(c) }
                current = text
            }
            row += 1
        }
        if let c = current { lines.append(c) }
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        return lines.map { $0.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression) }.joined(separator: "\n")
    }
}

/// Select mode (LAB-2679): the session's text, frozen, in a native text view. Commands found on it sit on top as
/// chips; selected text gets Copy (clean) and Run… in the edit menu.
struct SelectSheet: View {
    @Environment(\.dismiss) private var dismiss
    let text: String
    let session: RemoteSession
    let fontSize: Double
    let onOpenViewer: (URL) -> Void
    @State private var run: RunRequest?
    @State private var copied = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                let cmds = CleanCommand.detect(in: text)
                if !cmds.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(cmds.reversed(), id: \.self) { c in
                                Button { run = RunRequest(command: c, session: session) } label: {
                                    Label(c, systemImage: "play.fill").lineLimit(1).font(.caption.monospaced())
                                        .frame(maxWidth: 240)
                                }
                                .buttonStyle(.bordered).controlSize(.small)
                            }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8)
                    }
                    Divider()
                }
                SelectableText(text: text, fontSize: fontSize, onRun: {
                    run = RunRequest(command: $0, session: session)
                }, onOpenViewer: onOpenViewer)
            }
            .navigationTitle("Select")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarLeading) {
                    Button { UIPasteboard.general.string = text; copied = true } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    }
                    .accessibilityLabel("Copy all")
                }
            }
            .sheet(item: $run) { RunSheet(request: $0) }
        }
    }
}

/// UITextView: real word/line selection and handles; Copy cleans what it copies; Run… is in the edit menu.
struct SelectableText: UIViewRepresentable {
    let text: String
    let fontSize: Double
    let onRun: (String) -> Void
    let onOpenViewer: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onRun: onRun, onOpenViewer: onOpenViewer) }

    func makeUIView(context: Context) -> UITextView {
        let v = CleanCopyTextView()
        v.isEditable = false
        v.isSelectable = true
        v.alwaysBounceVertical = true
        v.backgroundColor = LiveTerminalModel.background
        v.textColor = Look.current.terminalForeground
        v.tintColor = .systemTeal
        v.font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        v.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 30, right: 8)
        v.delegate = context.coordinator
        v.text = text
        DispatchQueue.main.async { v.scrollRangeToVisible(NSRange(location: max(0, (text as NSString).length - 1), length: 1)) }
        return v
    }

    func updateUIView(_ v: UITextView, context: Context) {}

    final class Coordinator: NSObject, UITextViewDelegate {
        let onRun: (String) -> Void
        let onOpenViewer: (URL) -> Void

        init(onRun: @escaping (String) -> Void, onOpenViewer: @escaping (URL) -> Void) {
            self.onRun = onRun
            self.onOpenViewer = onOpenViewer
        }

        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            let picked = (textView.text as NSString).substring(with: range)
            guard !picked.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return UIMenu(children: suggestedActions) }
            let run = UIAction(title: "Run…", image: UIImage(systemName: "play.fill")) { [onRun] _ in onRun(picked) }
            var actions: [UIMenuElement] = [run]
            if let url = LiveTerminalModel.webSelection(picked) {
                actions.insert(UIAction(title: "Open in Viewer", image: UIImage(systemName: "globe")) { [onOpenViewer] _ in
                    onOpenViewer(url)
                }, at: 0)
            }
            return UIMenu(children: actions + suggestedActions)
        }
    }
}

/// Copy from Select mode copies the cleaned text (LAB-2680), so it pastes into a terminal and runs.
final class CleanCopyTextView: UITextView {
    override func copy(_ sender: Any?) {
        guard let r = selectedTextRange, let s = text(in: r) else { return super.copy(sender) }
        UIPasteboard.general.string = CleanCommand.clean(s)
    }
}

struct RunRequest: Identifiable {
    let id = UUID()
    let command: String
    let session: RemoteSession
}

/// Run… (LAB-2681): the cleaned command, editable; New terminal (in the session's folder) or one of the open ones.
struct RunSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let request: RunRequest
    @State private var command = ""
    @State private var busy = false
    @State private var error: String?
    @State private var confirm: RemoteSession??
    @State private var opened: RemoteSession?

    private var terminals: [RemoteSession] { model.sessions.filter { $0.shell && $0.openable && $0.id != request.session.id } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $command)
                        .font(.system(.callout, design: .monospaced))
                        .frame(minHeight: 70, maxHeight: 180)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    if command.contains("\n") && !command.contains("<<") {
                        Button("Join into one line") { command = CleanCommand.joinWrapped(command) }.font(.caption)
                    }
                    if CleanCommand.isRisky(command) {
                        Label("This command changes things that are hard to undo. Check it before running.", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange)
                    }
                } header: { Text("Command") } footer: {
                    Text("Runs on your Mac. New terminal starts in \(request.session.place ?? request.session.cwd).")
                }
                Section("Run in") {
                    Button { go(nil) } label: { Label("New terminal", systemImage: "plus.rectangle.on.rectangle") }
                    ForEach(terminals) { t in
                        Button { go(t) } label: {
                            VStack(alignment: .leading) {
                                Text(t.displayName)
                                Text(t.place ?? t.cwd).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .disabled(busy || command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Section {
                    Button { UIPasteboard.general.string = command; dismiss() } label: { Label("Copy", systemImage: "doc.on.doc") }
                }
                if let error { Text(error).foregroundStyle(.orange).font(.caption) }
            }
            .navigationTitle("Run command")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear { if command.isEmpty { command = CleanCommand.clean(request.command) } }
            .confirmationDialog("Run this on your Mac?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                                titleVisibility: .visible) {
                Button("Run", role: .destructive) { if let c = confirm { run(c) } }
            } message: { Text(command) }
            .navigationDestination(item: $opened) { SessionView(session: $0) }
        }
    }

    private func go(_ t: RemoteSession?) {
        if CleanCommand.isRisky(command) { confirm = .some(t) } else { run(t) }
    }

    private func run(_ target: RemoteSession?) {
        guard let c = model.client(for: request.session) else { return }
        busy = true
        let cmd = command
        Task {
            defer { busy = false }
            if CleanCommand.isRisky(cmd), case .failure(let e) = await Guarded.confirm("Run a risky command on \(request.session.mac ?? "your Mac")") {
                self.error = e.message   // LAB-2778
                return
            }
            do {
                var t = target
                if t == nil {
                    let label = String(cmd.split(separator: "\n").first ?? "").prefix(40)
                    t = try await c.start(seat: "Terminal", agent: "shell", cwd: request.session.cwd, prompt: "", label: String(label))
                    t?.mac = request.session.mac
                    try? await Task.sleep(for: .milliseconds(900))   // the login shell's first prompt
                }
                guard let t else { return }
                try await c.send(t.id, text: cmd, submit: true)
                await model.refresh()
                opened = t
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
