import SwiftUI
import AppKit
import OneRoofCore

// LAB-2561 · Trials T1 · Failure replayed (design 08_trials § 5.7, screen 07_failure-replayed): the system map with F4's
// overlay fed a stored run (expected dashed, actual lit, the divergence block red and numbered), Step back / Step on, Show
// expected | actual | both, what the diverging block saw (the text, the scores, the rule that decided), which probes held
// and which broke, and the two ways out: open the block in its place (the change is wrong), or accept the new behaviour
// (the expectation is wrong) through `roof trials accept` with a note; the team-id signature is T3's (D89).

struct FailureReplayPage: View {
    @Bindable var model: TrialsPlaceModel
    var snapshot = false
    @Environment(\.wbTheme) private var t

    var body: some View {
        if let r = model.replay {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        topBar(r)
                        Divider()
                        legend(r)
                        if let wb = model.replayCanvas { TrialsCanvas(model: wb, snapshot: snapshot, id: "trials.replay").frame(maxWidth: .infinity, maxHeight: .infinity) }
                        HStack(alignment: .top, spacing: 14) { sawCard(r); probesCard(r) }
                            .padding(16)
                            .frame(height: 230)
                    }
                    .frame(maxWidth: .infinity)
                    Divider()
                    Scrolling(enabled: !snapshot) { side(r).padding(16) }.frame(width: 340)
                }
                runBar(r)
            }
        }
    }

    private func topBar(_ r: TrialReplay) -> some View {
        HStack(spacing: 10) {
            Group {
                if snapshot { Text("Run #\(r.run)").wbFont(13).foregroundStyle(t.text2.color) }
                else { Button("Run #\(r.run)") { model.closeReplay() }.buttonStyle(.plain).wbFont(13).foregroundStyle(t.accentText.color).accessibilityIdentifier("trials.replay.back") }
            }
            Text("▸").wbFont(12).foregroundStyle(t.text3.color)
            Text("\(r.code.map { "\($0) · " } ?? "")\(r.scenario)").wbFont(15, .semibold).foregroundStyle(t.text.color).lineLimit(1)
            TrialsPill(text: r.result == "pass" ? "passed" : r.result == "changed" ? "changed" : "failed", kind: r.result == "pass" ? .pass : .fail)
            Spacer()
            stepButton("Step", symbol: "chevron.left", leading: true) { model.stepBack() }
            stepButton("Step", symbol: "chevron.right", leading: false) { model.stepForward() }
            segmented
            TrialsButton(title: model.replayWholeMap ? "Path only" : "Whole map", interactive: !snapshot) { model.setReplayWholeMap(!model.replayWholeMap) }
        }
        .padding(.horizontal, 16).frame(height: 48)
    }

    @ViewBuilder private func stepButton(_ title: String, symbol: String, leading: Bool, _ action: @escaping () -> Void) -> some View {
        let label = HStack(spacing: 5) {
            if leading { Image(systemName: symbol).font(.system(size: 10, weight: .bold)) }
            Text(title).wbFont(12.5, .semibold)
            if !leading { Image(systemName: symbol).font(.system(size: 10, weight: .bold)) }
        }
        .foregroundStyle(t.text.color)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separatorStrong.color, lineWidth: 1))
        if snapshot { label } else {
            Button(action: action) { label }.buttonStyle(.plain)
                .accessibilityLabel(leading ? "Step back" : "Step on")
                .keyboardShortcut(leading ? .leftArrow : .rightArrow, modifiers: [])
        }
    }

    private var segmented: some View {
        HStack(spacing: 0) {
            ForEach(TrialsPlaceModel.ReplayShows.allCases, id: \.self) { s in
                let on = model.replayShows == s
                let label = Text(s.rawValue == "expected" ? "Show expected" : s.rawValue).wbFont(12, on ? .semibold : .regular)
                    .foregroundStyle((on ? t.window : t.text).color)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background((on ? t.text : t.window.opacity(0)).color, in: RoundedRectangle(cornerRadius: 6))
                if snapshot { label } else { Button { model.showReplay(s) } label: { label }.buttonStyle(.plain).accessibilityIdentifier("trials.replay.show.\(s.rawValue)") }
            }
        }
        .padding(2)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(t.separatorStrong.color, lineWidth: 1))
    }

    private func legend(_ r: TrialReplay) -> some View {
        let lit = t.ring(.lit) ?? t.accent
        return HStack(spacing: 14) {
            HStack(spacing: 6) {
                Rectangle().stroke(lit.color, style: StrokeStyle(lineWidth: 2, dash: [5, 4])).frame(width: 22, height: 0.5)
                Text("expected path").wbFont(12).foregroundStyle(t.text2.color)
            }
            HStack(spacing: 6) {
                Rectangle().fill(lit.color).frame(width: 22, height: 2.5)
                Text("what happened").wbFont(12).foregroundStyle(t.text2.color)
            }
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 3).stroke((t.ring(.error) ?? t.accent).color, lineWidth: 2).frame(width: 14, height: 10)
                Text("divergence").wbFont(12).foregroundStyle(t.text2.color)
            }
            Text(r.headline).wbFont(12).foregroundStyle(t.text.color).lineLimit(1)
            Spacer()
            Text("step \(model.replayCursor + 1) of \(r.steps.count)").wbFont(11.5, mono: true).foregroundStyle(t.text2.color)
        }
        .padding(.horizontal, 16).frame(height: 36)
        .background(t.canvas.color)
    }

    private func sawCard(_ r: TrialReplay) -> some View {
        TrialsCard(title: r.saw.map { "STEP \($0.step) · \($0.name.uppercased()) · WHAT IT SAW" } ?? "WHAT THE BLOCK SAW") {
            if let s = r.saw {
                Text("“\(TrialReplay.short(s.text, 220))”").wbFont(12.5).foregroundStyle(t.text.color).lineLimit(3)
                if !s.scores.isEmpty {
                    Text(s.scores.map { "\($0.intent) \(String(format: "%.2f", $0.score))\($0.present ? " ✓" : "")" }.joined(separator: " · "))
                        .wbFont(11.5, mono: true).foregroundStyle(t.text2.color).lineLimit(2)
                } else if !s.output.isEmpty {
                    Text(s.output).wbFont(11.5, mono: true).foregroundStyle(t.text2.color).lineLimit(2)
                }
                Text(s.rule).wbFont(12).foregroundStyle(t.text.color).lineLimit(2)
            } else {
                Text(r.result == "pass" ? "Every probe held: nothing diverged." : "No step explains the failure.").wbFont(12.5).foregroundStyle(t.text2.color)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private func probesCard(_ r: TrialReplay) -> some View {
        if !r.probeResults.isEmpty { probeResultsCard(r) } else { findingsCard(r) }
    }

    /// The scenario's own probes (T0e): held, broke, not checkable yet; taps are left out (they record, never judge).
    private func probeResultsCard(_ r: TrialReplay) -> some View {
        let ps = r.probeResults.filter { $0.status != .recorded }
        let broke = ps.filter { $0.status == .broke }, rest = ps.filter { $0.status != .broke }
        return TrialsCard(title: "PROBES · \(ps.filter { $0.status == .held }.count) HELD · \(broke.count) BROKE") {
            ForEach(Array((broke + rest).prefix(6).enumerated()), id: \.offset) { _, p in
                HStack(alignment: .top, spacing: 8) {
                    Text(p.status == .held ? "✓" : p.status == .broke ? "✕" : "●").wbFont(12, .bold)
                        .foregroundStyle((p.status == .held ? t.diffAddText : p.status == .broke ? t.diffDelText : t.text3).color).frame(width: 14)
                    Text("\(p.probe)\(p.status == .notCheckable ? " · not checkable yet" : "")\(p.status == .broke ? ": " + (p.messages.first ?? "") : "")")
                        .wbFont(12).foregroundStyle(t.text.color).lineLimit(1)
                }
            }
            if ps.count > 6 { Text("+ \(ps.count - 6) more").wbFont(11.5).foregroundStyle(t.text3.color) }
            Text("Invariants: \(r.probes.filter { $0.id.hasPrefix("I") && $0.id.count <= 3 && $0.ok }.count) held, \(r.probes.filter { $0.id.hasPrefix("I") && $0.id.count <= 3 && !$0.ok }.count) broke")
                .wbFont(11.5).foregroundStyle(t.text2.color)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func findingsCard(_ r: TrialReplay) -> some View {
        TrialsCard(title: "PROBES · \(r.held.count) HELD · \(r.broken.count) BROKE") {
            let shown = Array((r.broken + r.held).prefix(6))
            ForEach(Array(shown.enumerated()), id: \.offset) { _, f in
                HStack(alignment: .top, spacing: 8) {
                    Text(f.ok ? "✓" : "✕").wbFont(12, .bold).foregroundStyle((f.ok ? t.diffAddText : t.diffDelText).color).frame(width: 14)
                    Text("\(f.id): \(f.message)").wbFont(12).foregroundStyle(t.text.color).lineLimit(1)
                }
            }
            if r.probes.count > shown.count { Text("+ \(r.probes.count - shown.count) more held").wbFont(11.5).foregroundStyle(t.text3.color) }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func side(_ r: TrialReplay) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("REPLAY").wbFont(11, .bold).foregroundStyle(t.text2.color)
                Spacer()
                TrialsPill(text: "FROM RUN #\(r.run)", kind: .neutral)
            }
            Text(r.divergence.map { "Diverged at the \($0.name)" } ?? "No divergence").wbFont(19, .semibold).foregroundStyle(t.text.color)
            if let d = r.divergence { Text(d.message).wbFont(12).foregroundStyle(t.diffDelText.color).fixedSize(horizontal: false, vertical: true) }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(r.steps, id: \.n) { s in stepRow(r, s) }
            }
            whatToDo(r)
        }
    }

    @ViewBuilder private func stepRow(_ r: TrialReplay, _ s: ReplayStep) -> some View {
        let after = (r.divergence?.step ?? Int.max) <= s.n
        let bad = s.diverges || (after && s.expected == false)
        let on = model.replayCursor == s.n - 1
        let row = HStack(alignment: .top, spacing: 8) {
            Circle().fill((bad ? t.ring(.error) ?? t.accent : t.ring(.lit) ?? t.accent).color).frame(width: 8, height: 8).padding(.top, 4)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(s.n). \(s.name)\(s.result.map { " · \($0)" } ?? "")").wbFont(12.5, s.diverges ? .semibold : .regular).foregroundStyle(t.text.color).lineLimit(1)
                Text(s.diverges ? "diverges here" : s.expected == false ? "not expected" : s.expected == true ? "as expected" : "")
                    .wbFont(11).foregroundStyle((bad ? t.diffDelText : t.text3).color)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 5).padding(.horizontal, 6)
        .background((on ? t.selection : (s.diverges ? t.diffDelFill.opacity(0.5) : t.window.opacity(0))).color, in: RoundedRectangle(cornerRadius: 7))
        if snapshot { row } else {
            Button { model.moveReplay(to: s.n - 1) } label: { row.contentShape(Rectangle()) }.buttonStyle(.plain)
        }
    }

    private func whatToDo(_ r: TrialReplay) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text("WHAT TO DO").wbFont(11, .bold).foregroundStyle(t.text2.color)
                Text("Either the change is wrong (\(model.openLabel.lowercased().replacingOccurrences(of: "open ", with: "open ")) and put it back), or the expectation is wrong (accept the new behaviour, with a note on why).")
                    .wbFont(12).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .background(t.control.color, in: RoundedRectangle(cornerRadius: 9))
            TrialsButton(title: model.openLabel, primary: true, enabled: r.divergence != nil, interactive: !snapshot) { model.openInPlace() }
                .accessibilityIdentifier("trials.replay.open")
            if snapshot {
                Text(model.acceptNote.isEmpty ? "Why the new behaviour is right…" : model.acceptNote).wbFont(12).foregroundStyle(t.text3.color)
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separatorStrong.color, lineWidth: 1))
            } else {
                TextField("Why the new behaviour is right…", text: $model.acceptNote).textFieldStyle(.roundedBorder).accessibilityIdentifier("trials.replay.note")
            }
            HStack(spacing: 8) {
                Text("SIGN AS").wbFont(10.5, .bold).foregroundStyle(t.text3.color)
                let shown = model.acceptSigner.isEmpty ? (model.signers.first?.id ?? "no team.yaml id") : model.acceptSigner
                if snapshot {
                    Text(shown).wbFont(12, .semibold, mono: true).foregroundStyle(t.text.color)
                } else {
                    Menu { ForEach(model.signers, id: \.id) { s in Button("\(s.id) · \(s.what)") { model.acceptSigner = s.id } } }
                        label: { Text(shown).wbFont(12, .semibold, mono: true) }
                        .menuStyle(.borderlessButton).fixedSize()
                        .accessibilityLabel("Signer, a team.yaml id")
                }
            }
            TrialsButton(title: "Accept new behaviour, update \(TrialsOverviewPage.short(r.scenario))", interactive: !snapshot) { model.accept() }
                .accessibilityIdentifier("trials.replay.accept")
            Text("Signed with a team.yaml id, never a name (D89): a failed scenario's broken probes are rewritten to what it did and `accepted:` is appended to its file; a changed one's baseline is written.")
                .wbFont(11).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true)
            let hist = model.history(r.scenario)
            if !hist.isEmpty {
                Text("ACCEPTED BEFORE").wbFont(10.5, .bold).foregroundStyle(t.text3.color)
                ForEach(Array(hist.prefix(4).enumerated()), id: \.offset) { _, h in
                    Text(h.line).wbFont(11).foregroundStyle(t.text2.color).lineLimit(2)
                }
            }
            ForEach(Array(model.acceptOutput.enumerated()), id: \.offset) { _, l in Text(l).wbFont(11.5, mono: true).foregroundStyle(t.text2.color) }
        }
    }

    private func runBar(_ r: TrialReplay) -> some View {
        HStack(spacing: 12) {
            Text("● \(TrialsOverviewPage.short(r.scenario)) \(r.result == "pass" ? "passed" : "failed")").wbFont(12.5, .semibold).foregroundStyle(t.runBarInk.color)
            Text("\(r.broken.count) of \(r.probes.count) probes broke\(r.divergence.map { " · first divergence at step \($0.step)" } ?? "") · all-mock, replayable exactly")
                .wbFont(12.5).foregroundStyle(t.runBarInk.color.opacity(0.85))
            Spacer()
            TrialsButton(title: "Copy as a bug", interactive: !snapshot) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(Self.bugText(r), forType: .string)
                model.message = "Copied \(r.scenario) as a bug"
            }
            TrialsButton(title: model.openLabel, interactive: !snapshot) { model.openInPlace() }
        }
        .padding(.horizontal, 20).frame(height: 46)
        .background((r.result == "pass" ? t.runBarRunning : t.runBarProblems).color)
    }

    /// The text "Copy as a bug" puts on the pasteboard: Seen · Expected · where it diverged · how to replay it.
    static func bugText(_ r: TrialReplay) -> String {
        var l = ["\(r.scenario) \(r.result) in trial run #\(r.run)", "", "Seen: \(r.actualOutcome)", "Expected: \(r.expectedOutcome)"]
        if let d = r.divergence { l.append("Diverged at step \(d.step) of \(d.of), \(d.name): \(d.message)") }
        for f in r.broken { l.append("Broke: \(f.id): \(f.message)") }
        l.append(""); l.append("Replay: roof trials show \(r.run) · QA ▸ Runs ▸ #\(r.run) ▸ \(r.scenario)")
        return l.joined(separator: "\n")
    }
}
