import SwiftUI
import OneRoofCore

/// LAB-2921 · after the Mac restarts: the agents that were running, ticked to come back. Each continues its own
/// conversation (Claude, Codex) or starts again in its folder; nothing comes back without the owner's click, and a
/// session that ran in Full comes back in Manual unless "Keep Full" is ticked on its row. Offered once per restart.
struct RebootResumeSheet: View {
    @Environment(\.theme) private var t
    @ObservedObject var model: AppModel
    let candidates: [RebootResume.Candidate]
    var close: () -> Void

    @State private var picked: Set<String>
    @State private var keepFull: Set<String> = []

    init(model: AppModel, candidates: [RebootResume.Candidate], close: @escaping () -> Void) {
        self.model = model
        self.candidates = candidates
        self.close = close
        // Ticked by default only where a conversation continues; a fresh start is the owner's call.
        _picked = State(initialValue: Set(candidates.filter { $0.how != .fresh }.map(\.id)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Resume sessions").ui(20, .semibold).foregroundStyle(t.text.color)
                Text("Your Mac restarted while \(candidates.count) agent\(candidates.count == 1 ? " was" : "s were") running. Tick the ones to bring back.")
                    .ui(13).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(candidates) { c in row(c) }
                }
            }
            .frame(maxHeight: 360)
            HStack {
                Spacer()
                RoofButton("Not now") { answer([:]) }.fixedSize().keyboardShortcut(.cancelAction)
                RoofButton(picked.isEmpty ? "Resume" : "Resume \(picked.count) ⌘↩", .primary) {
                    answer(Dictionary(uniqueKeysWithValues: picked.map { ($0, keepFull.contains($0)) }))
                }
                .fixedSize().keyboardShortcut(.defaultAction).disabled(picked.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 560)
    }

    private func row(_ c: RebootResume.Candidate) -> some View {
        let on = picked.contains(c.id)
        return VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(get: { on }, set: { v in if v { picked.insert(c.id) } else { picked.remove(c.id) } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.name).ui(13.5, .semibold).foregroundStyle(t.text.color).lineLimit(1)
                    Text([c.agent.displayName, c.account, (c.repo as NSString).abbreviatingWithTildeInPath]
                        .compactMap { $0 }.joined(separator: " · "))
                        .ui(11.5).foregroundStyle(t.text3.color).lineLimit(1).truncationMode(.middle)
                    Text(c.detail).ui(11.5).foregroundStyle(t.text2.color)
                }
            }
            .toggleStyle(.checkbox)
            if c.wasFull {
                Toggle(isOn: Binding(get: { keepFull.contains(c.id) },
                                     set: { v in if v { keepFull.insert(c.id) } else { keepFull.remove(c.id) } })) {
                    Text("Keep Full (never asks before edits or commands). Otherwise it comes back in Manual.")
                        .ui(11.5).foregroundStyle(t.needsText.color)
                }
                .toggleStyle(.checkbox)
                .padding(.leading, 22)
                .disabled(!on)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(t.surface2.color))
    }

    private func answer(_ picks: [String: Bool]) {
        model.answerRebootResume(picks)
        close()
    }
}
