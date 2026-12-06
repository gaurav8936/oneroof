import AVFoundation
import LocalAuthentication
import SwiftUI

// M10 · Polish (LAB-2781 snippets, LAB-2783 read-aloud) and M9 · S5 (LAB-2778 Face ID for risky answers and commands).
// SwiftTerm's own key bar above the keyboard already has Esc, Ctrl, Tab and the arrows; snippets add saved commands.

// MARK: - LAB-2781 · Snippets

/// Saved commands, kept on this iPhone. A tap sends one to the session and presses Enter.
@Observable final class Snippets {
    static let shared = Snippets()
    private static let key = "snippets"
    static let defaults = ["git status", "git diff --stat", "npm test", "/compact", "/clear", "y"]

    var items: [String] {
        didSet { UserDefaults.standard.set(items, forKey: Self.key) }
    }

    private init() { items = UserDefaults.standard.stringArray(forKey: Self.key) ?? Self.defaults }
}

struct SnippetsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var store = Snippets.shared
    @State private var draft = ""
    let send: (String) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.items, id: \.self) { s in
                        Button {
                            send(s)
                            dismiss()
                        } label: {
                            Text(s).font(.body.monospaced()).foregroundStyle(.primary).lineLimit(2)
                        }
                    }
                    .onDelete { store.items.remove(atOffsets: $0) }
                    .onMove { store.items.move(fromOffsets: $0, toOffset: $1) }
                } footer: { Text("Tap to send it and press Enter. Swipe to delete.") }
                Section("Add") {
                    HStack {
                        TextField("A command or a prompt", text: $draft)
                            .font(.body.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .onSubmit(add)
                        Button("Add", action: add).disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .navigationTitle("Snippets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { EditButton() }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func add() {
        let s = draft.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty, !store.items.contains(s) else { return }
        store.items.insert(s, at: 0)
        draft = ""
    }
}

// MARK: - LAB-2783 · Read aloud

/// Reads an agent's words aloud with the iPhone's own voices (nothing leaves the phone). Code fences are skipped.
@MainActor final class Speaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = Speaker()
    private let synth = AVSpeechSynthesizer()
    @Published private(set) var speakingId: String?

    override private init() {
        super.init()
        synth.delegate = self
    }

    func toggle(_ text: String, id: String) {
        if speakingId == id { stop(); return }
        stop()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        let u = AVSpeechUtterance(string: Self.speakable(text))
        u.rate = AVSpeechUtteranceDefaultSpeechRate
        speakingId = id
        synth.speak(u)
    }

    func stop() {
        synth.stopSpeaking(at: .immediate)
        speakingId = nil
    }

    nonisolated static func speakable(_ text: String) -> String { SpeakText.clean(text) }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in self.speakingId = nil }
    }
}

struct SpeakButton: View {
    @ObservedObject private var speaker = Speaker.shared
    let text: String
    let id: String

    var body: some View {
        Button { speaker.toggle(text, id: id) } label: {
            Image(systemName: speaker.speakingId == id ? "stop.circle.fill" : "speaker.wave.2")
                .font(.caption)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(speaker.speakingId == id ? "Stop reading" : "Read aloud")
    }
}

// MARK: - LAB-2778 · Face ID for risky actions

enum Guarded {
    /// Face ID (or the passcode) before a risky answer or command. A phone with no passcode at all can't prove who is
    /// holding it, so the action is refused with a reason rather than allowed silently.
    static func confirm(_ reason: String) async -> Result<Void, BridgeError> {
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else {
            return .failure(BridgeError(message: "Set a passcode on this iPhone to approve risky actions from it."))
        }
        do {
            return try await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
                ? .success(()) : .failure(BridgeError(message: "Not approved"))
        } catch {
            return .failure(BridgeError(message: "Not approved"))
        }
    }
}

// MARK: - LAB-2782 · Comment on a diff line (DiffLines is in PolishLogic.swift)

struct DiffCommentSheet: View {
    @Environment(\.dismiss) private var dismiss
    let path: String
    let line: Int?
    let code: String
    let send: (String) async throws -> Void
    @State private var note = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Section(line.map { "\(path) · line \($0)" } ?? path) {
                    Text(code.isEmpty ? " " : code).font(.caption.monospaced()).lineLimit(3)
                }
                Section {
                    TextField("What should change here?", text: $note, axis: .vertical).lineLimit(3...8)
                } footer: { Text("Sent to the session as a prompt, with the file and line.") }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .navigationTitle("Comment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") {
                        busy = true
                        Task {
                            do { try await send(DiffLines.prompt(path: path, line: line, code: code, note: note)); dismiss() }
                            catch { self.error = error.localizedDescription }
                            busy = false
                        }
                    }.disabled(note.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
