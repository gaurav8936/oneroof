import SwiftUI
import AppKit
import OneRoofCore

// LAB-2714 · LAB-2715 · Trials T3e/T3f · Save as live in every Build place (D82, D85, D89; design 08_trials § 4, § 10).
// One model a place holds in one stored property (the F4/F7 pattern): the place says what it would write (`changes`),
// how to write it live (`writeLive`), and the hold decides. Save draft never asks the hold.
//
//   Save as live → TrialHold.evaluate(changes) → clear: written live (and the draft removed)
//                                              → changed: offered "Save and accept n differences" (signed) or
//                                                "Save as live without accepting" (Q6: changed never holds)
//                                              → held: refused, the failing must-pass scenarios listed; released by
//                                                "Re-run" (a passing re-run after a fix) or "Accept new behaviour"
//                                                (signed with a team.yaml id and a note; each probe edit verified)
//   Save draft  → `.oneroof/drafts/<file>` (`SaveDrafts`), never held, never run
//   after a live save → `OnSaveRunners.shared.saved` (Trials T3c: the crossing stories re-run in the background, so the
//                       header badge stays fresh)

@Observable
public final class SaveAsLiveModel {
    public let place: String
    public let projectRoot: String
    public private(set) var verdict: HoldVerdict?
    /// The team.yaml id that signs (picked from `signers`).
    public var signer = ""
    public var note = ""
    public private(set) var message: String?
    public private(set) var lines: [String] = []
    public private(set) var busy = false
    public private(set) var signers: [(id: String, what: String)] = []
    /// Where the last draft went.
    public private(set) var draftSaved: [String] = []

    @ObservationIgnored let hold: TrialHold
    /// The bytes Save as live would write (project-relative path → data; nil = removed). Nothing is written.
    @ObservationIgnored public var changes: () throws -> [String: Data?] = { [:] }
    /// Writes the change live (the place's own save).
    @ObservationIgnored public var writeLive: () throws -> Void = {}
    /// Called on the main thread after a live save (the place refreshes).
    @ObservationIgnored public var onSaved: (() -> Void)?
    /// Run the check inline (tests, the CLI); the app runs it off the main thread.
    @ObservationIgnored public var synchronous = false

    public init(place: String, projectRoot: String, base: String = RunStore.defaultBase) {
        self.place = place; self.projectRoot = projectRoot
        hold = TrialHold(root: projectRoot, base: base)
        if let p = try? SystemProject.load(projectRoot) { signers = Signers.all(p); signer = signers.first?.id ?? "" }
    }

    public var isHeld: Bool { verdict?.state == .held }
    public var offersAccept: Bool { verdict?.state == .changed }
    /// Something for the bar to show.
    public var showsBar: Bool { verdict.map { $0.state != .clear } ?? false || message != nil && busy }

    // MARK: Actions

    /// Save as live: asks the hold, and writes only when it lets the change through.
    public func saveAsLive() {
        guard !busy else { return }
        let ch: [String: Data?]
        do { ch = try changes() } catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)"; return }
        guard !ch.isEmpty else { message = "Nothing to save."; return }
        busy = true; lines = []
        message = "Checking the must-pass trial sets this change crosses…"
        let hold = self.hold, place = self.place
        work({ hold.evaluate(ch, place: place) }) { [weak self] v in
            guard let self else { return }
            self.busy = false
            self.verdict = v
            self.message = v.message
            if v.state == .clear { self.writeNow(ch) }
        }
    }

    /// Save draft: never held.
    public func saveDraft() {
        do {
            let ch = try changes()
            guard !ch.isEmpty else { message = "Nothing to save."; return }
            draftSaved = try SaveDrafts.write(ch, project: projectRoot)
            message = "Draft saved to " + draftSaved.joined(separator: ", ") + " (not live; Save as live checks the trial sets)"
        } catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    /// "Save as live without accepting" on a changed verdict (Q6: changed does not hold).
    public func saveAnyway() {
        guard verdict?.state == .changed, let ch = try? changes() else { return }
        writeNow(ch)
    }

    /// "Save and accept n differences", signed.
    public func saveAndAcceptDifferences() {
        guard let v = verdict, v.state == .changed, let ch = try? changes() else { return }
        do {
            lines = try hold.acceptDifferences(v, by: [signer], note: note)
            writeNow(ch)
        } catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    /// "Accept new behaviour", signed: edits the failing scenarios' probes (each verified on the change), checks again,
    /// and saves when the hold lets go.
    public func acceptNewBehaviourAndSave() {
        guard let v = verdict, v.holds, !busy else { return }
        let ch: [String: Data?]
        do { ch = try changes() } catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)"; return }
        busy = true
        let hold = self.hold, by = [signer], note = self.note
        work({ () -> Result<([String], HoldVerdict), Error> in
            Result { try hold.acceptAndRecheck(v, changes: ch, by: by, note: note) }
        }) { [weak self] r in
            guard let self else { return }
            self.busy = false
            switch r {
            case .success(let (lines, again)):
                self.lines = lines
                self.verdict = again
                self.message = again.state == .held ? again.message : "Released by a signed acceptance: " + again.message
                if again.state != .held { self.writeNow(ch) }
            case .failure(let e):
                self.message = (e as? LocalizedError)?.errorDescription ?? "\(e)"
            }
        }
    }

    /// "Re-run": the same check again (a fix made since releases the hold when it passes).
    public func recheck() { verdict = nil; saveAsLive() }

    public func dismiss() { verdict = nil; message = nil; lines = [] }

    func writeNow(_ ch: [String: Data?]) {
        do {
            try writeLive()
            SaveDrafts.remove(Array(ch.keys), project: projectRoot)
            // Trials T3c: the on-save runner re-runs the crossing stories in the background (no-op without one).
            OnSaveRunners.shared.saved(root: projectRoot, files: Array(ch.keys), place: place)
            let base = verdict?.state == .changed && !lines.isEmpty ? "Saved as live; " + lines.joined(separator: "; ") : "Saved as live"
            message = base + (verdict.map { $0.crossing.isEmpty ? "" : " · \($0.crossing.count) crossing scenario(s) checked" + ($0.run.map { " in run #\($0)" } ?? "") } ?? "")
            verdict = nil
            onSaved?()
        } catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    func work<T>(_ job: @escaping () -> T, _ done: @escaping (T) -> Void) {
        if synchronous { done(job()); return }
        DispatchQueue.global(qos: .userInitiated).async {
            let r = job()
            DispatchQueue.main.async { done(r) }
        }
    }
}

// MARK: - The bar

/// Above a place's run bar while a check runs, a save is held, or differences are offered.
public struct SaveAsLiveBar: View {
    @Bindable var model: SaveAsLiveModel
    var interactive = true
    @Environment(\.wbTheme) private var t

    public init(model: SaveAsLiveModel, interactive: Bool = true) { self.model = model; self.interactive = interactive }

    public var body: some View {
        if let v = model.verdict, v.state != .clear {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(v.holds ? "SAVE AS LIVE IS HELD" : "SAVE AS LIVE · \(v.changed.count) CHANGED")
                        .wbFont(11, .bold).foregroundStyle((v.holds ? t.diffDelText : t.mockInk).color)
                    if let n = v.run { Text("run #\(n)").wbFont(11, .semibold, mono: true).foregroundStyle(t.text3.color) }
                    Text(v.sets.joined(separator: " · ")).wbFont(11).foregroundStyle(t.text3.color)
                    Spacer()
                    if interactive { Button("Dismiss") { model.dismiss() }.buttonStyle(.plain).wbFont(11.5).foregroundStyle(t.text2.color) }
                }
                Text(v.message).wbFont(12).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
                ForEach(v.holds ? v.failing : v.changed) { item in
                    HStack(alignment: .top, spacing: 8) {
                        Text(v.holds ? "✕" : "~").wbFont(12, .bold).foregroundStyle((v.holds ? t.diffDelText : t.mockInk).color)
                        VStack(alignment: .leading, spacing: 2) {
                            Text((item.code.map { "\($0) · " } ?? "") + item.id).wbFont(12, .semibold, mono: true).foregroundStyle(t.text.color)
                            Text(item.details.first ?? item.line).wbFont(11.5).foregroundStyle(t.text2.color).lineLimit(2)
                            Text(item.why + (item.sets.isEmpty ? "" : " · in " + item.sets.joined(separator: ", "))).wbFont(11).foregroundStyle(t.text3.color)
                        }
                    }
                }
                HStack(spacing: 8) {
                    Text("SIGN AS").wbFont(10.5, .bold).foregroundStyle(t.text3.color)
                    signerPicker
                    noteField
                    Spacer(minLength: 6)
                    if v.holds {
                        button("Re-run") { model.recheck() }
                        button("Accept new behaviour and save", primary: true, enabled: canSign) { model.acceptNewBehaviourAndSave() }
                    } else {
                        button("Save as live without accepting") { model.saveAnyway() }
                        button(v.acceptLabel, primary: true, enabled: canSign) { model.saveAndAcceptDifferences() }
                    }
                }
                ForEach(model.lines, id: \.self) { Text($0).wbFont(11).foregroundStyle(t.text2.color).lineLimit(2) }
            }
            .padding(12)
            .background((v.holds ? t.diffDelFill : t.mockFill).color)
            .overlay(alignment: .top) { Rectangle().fill(t.separator.color).frame(height: 1) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(v.holds ? "Save as live is held" : "Save as live, \(v.changed.count) changed")
        } else if model.busy, let m = model.message {
            HStack { Text(m).wbFont(12).foregroundStyle(t.text2.color); Spacer() }.padding(.horizontal, 12).padding(.vertical, 6).background(t.canvas.color)
        }
    }

    var canSign: Bool { !model.signer.isEmpty && !model.note.trimmingCharacters(in: .whitespaces).isEmpty && !model.busy }

    @ViewBuilder var signerPicker: some View {
        if interactive {
            Menu {
                ForEach(model.signers, id: \.id) { s in Button("\(s.id) · \(s.what)") { model.signer = s.id } }
            } label: { Text(model.signer.isEmpty ? "no team.yaml id" : model.signer).wbFont(12, .semibold, mono: true) }
                .menuStyle(.borderlessButton).fixedSize()
                .accessibilityLabel("Signer, a team.yaml id")
        } else {
            Text(model.signer.isEmpty ? "no team.yaml id" : model.signer).wbFont(12, .semibold, mono: true).foregroundStyle(t.text.color)
        }
    }

    @ViewBuilder var noteField: some View {
        if interactive {
            TextField("why the new behaviour is right", text: $model.note).textFieldStyle(.roundedBorder).frame(maxWidth: 320)
                .accessibilityLabel("Note")
        } else {
            Text(model.note.isEmpty ? "why the new behaviour is right" : model.note).wbFont(12).foregroundStyle(t.text2.color)
        }
    }

    func button(_ title: String, primary: Bool = false, enabled: Bool = true, _ action: @escaping () -> Void) -> some View {
        TrialsButton(title: title, primary: primary, enabled: enabled, interactive: interactive, action: action)
    }
}

/// "Save draft" and "Save as live" for a place's run bar.
public struct SaveAsLiveButtons: View {
    @Bindable var model: SaveAsLiveModel
    var enabled: Bool
    var interactive = true
    public init(model: SaveAsLiveModel, enabled: Bool, interactive: Bool = true) { self.model = model; self.enabled = enabled; self.interactive = interactive }
    public var body: some View {
        HStack(spacing: 8) {
            TrialsButton(title: "Save draft", enabled: enabled, interactive: interactive) { model.saveDraft() }
                .help("Keep the change without going live: never held by the trials")
                .accessibilityIdentifier("runbar.saveDraft")
            TrialsButton(title: model.busy ? "Checking…" : model.isHeld ? "Held · Save as live" : "Save as live", primary: true, enabled: enabled && !model.busy, interactive: interactive) { model.saveAsLive() }
                .keyboardShortcut("s", modifiers: .command)
                .help("Save as live: the must-pass trial sets this change crosses run first (⌘S)")
                .accessibilityIdentifier("runbar.saveAsLive")
        }
    }
}
