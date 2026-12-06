import SwiftUI
import OneRoofCore

// LAB-2709 · Trials T2g · the Cast page (design 08_trials § 5.4, handoff screen 04_cast). Left: the team (team.yaml)
// and the case fields a rule can read. Middle: `trials/cast.yaml` as one card per person, rules as rows that drag to a
// new place (first match wins, so the order is the meaning), each row's answer coloured and how many stored scenarios
// it answered, a drop row for a new rule, the timing line on the virtual clock, then the gap callout. Right: the cast
// member (plays, reads, the rules' order, no match fails, timing on a small clock), who answers (Script · Pause and ask
// me · Record my answers) and the selected rule's pickers. The run bar: the gaps, Run with pauses, Save the cast.

struct CastPage: View {
    @Bindable var model: CastPageModel
    var snapshot = false
    @Environment(\.wbTheme) private var t

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Scrolling(enabled: !snapshot) { palette.padding(14) }.frame(width: 232)
                Divider()
                Scrolling(enabled: !snapshot) {
                    VStack(alignment: .leading, spacing: 14) {
                        head
                        if let q = model.paused { pausedCard(q) }
                        if let o = model.rerunOffer { rerunCard(o) }
                        if let p = model.problem {
                            TrialsCard(title: "THE CAST FILE DOES NOT READ") { Text(p).wbFont(12.5).foregroundStyle(t.diffDelText.color) }
                        } else if model.doc.people.isEmpty {
                            TrialsCard(title: "NO CAST YET") {
                                Text("Nobody answers the gates yet. Add a person from the team on the left; each gets one rule to start.")
                                    .wbFont(12.5).foregroundStyle(t.text2.color)
                            }
                        } else {
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14, alignment: .top), GridItem(.flexible(), spacing: 14, alignment: .top)],
                                      alignment: .leading, spacing: 14) {
                                ForEach(model.doc.people) { p in CastCard(model: model, person: p, interactive: !snapshot) }
                            }
                        }
                        ForEach(model.coverage.gaps.prefix(snapshot ? 3 : 50)) { g in gapCard(g) }
                        if snapshot && model.coverage.gaps.count > 3 {
                            Text("+ \(model.coverage.gaps.count - 3) more gap(s)").wbFont(12).foregroundStyle(t.text3.color)
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 16)
                }
                .frame(maxWidth: .infinity)
                Divider()
                Scrolling(enabled: !snapshot) { CastInspector(model: model, interactive: !snapshot).padding(16) }.frame(width: 320)
            }
            runBar
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Cast, \(model.doc.people.count) people, \(model.ruleCount) rules")
    }

    // MARK: Left: the team and the fields

    private var palette: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("TEAM").wbFont(11, .bold).foregroundStyle(t.text2.color)
            Text(model.team == nil ? "No team.yaml: people come from the register" : "from team.yaml · never invented")
                .wbFont(11).foregroundStyle(t.text3.color)
            ForEach(model.team?.people ?? []) { p in
                let inCast = model.doc.person(p.id) != nil
                let row = HStack(spacing: 8) {
                    PersonGlyph(size: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.name).wbFont(12, .semibold).foregroundStyle(t.text.color).lineLimit(1)
                        Text(model.role(p.id) ?? p.id).wbFont(10.5).foregroundStyle(t.text3.color).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Text(inCast ? "✓" : "+").wbFont(12, .semibold).foregroundStyle((inCast ? t.diffAddText : t.accentText).color)
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(t.separator.color, lineWidth: 1))
                if snapshot || inCast {
                    row.onTapGesture { if inCast { model.selected = p.id; model.selectedRule = nil } }
                } else {
                    Button { model.addPerson(p.id) } label: { row }.buttonStyle(.plain)
                        .accessibilityLabel("Add \(p.name) to the cast")
                }
            }
            approvals
            if let who = model.selected {
                Text("CASE FIELDS").wbFont(11, .bold).foregroundStyle(t.text2.color).padding(.top, 10)
                Text("what \(model.name(who))'s gate shows · tap to add a rule").wbFont(11).foregroundStyle(t.text3.color)
                ForEach(model.fieldChoices(who).prefix(14), id: \.key) { f in
                    let row = HStack {
                        Text(f.key).wbFont(11.5, .medium, mono: true).foregroundStyle(t.text.color).lineLimit(1)
                        Spacer(minLength: 4)
                        if f.value != .null { Text(f.text).wbFont(10.5, mono: true).foregroundStyle(t.text3.color).lineLimit(1) }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(t.control.color, in: RoundedRectangle(cornerRadius: 7))
                    if snapshot { row } else {
                        Button { model.addRule(who, CastRuleRow(when: .object([f.key: f.value == .null ? .object(["present": .bool(true)]) : f.ruleValue]),
                                                                answer: model.answerChoices(who).first ?? "approve")) } label: { row }
                            .buttonStyle(.plain).accessibilityLabel("Add a rule on \(f.key)")
                    }
                }
            }
        }
    }

    // MARK: Import from Intake approvals (LAB-2753)

    @ViewBuilder private var approvals: some View {
        let limits = model.approvalLimits
        if !limits.isEmpty {
            Text("IMPORT FROM INTAKE APPROVALS").wbFont(11, .bold).foregroundStyle(t.text2.color).padding(.top, 10)
            Text("approval limits from Intake and team.yaml · pick the case field each is compared with").wbFont(11).foregroundStyle(t.text3.color)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(limits) { l in
                VStack(alignment: .leading, spacing: 4) {
                    Text(l.who.map(model.name) ?? "nobody carries it").wbFont(12, .semibold).foregroundStyle(t.text.color).lineLimit(1)
                    Text("\(l.kind) ≤ \(CastApprovals.number(l.max))").wbFont(10.5, mono: true).foregroundStyle(t.text3.color)
                    let fields = model.limitFields(l)
                    if !snapshot && l.who != nil {
                        if fields.isEmpty {
                            Text("add them to the cast to pick a field").wbFont(10.5).foregroundStyle(t.text3.color)
                        } else {
                            Menu("Import on a field") {
                                ForEach(fields.prefix(20), id: \.self) { f in Button(f) { model.importApproval(l, field: f) } }
                            }
                            .menuStyle(.borderlessButton).font(.system(size: 11))
                            .accessibilityLabel("Import \(l.text) as two rules")
                        }
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(t.control.color, in: RoundedRectangle(cornerRadius: 9))
                .accessibilityElement(children: .contain)
            }
        }
    }

    // MARK: Middle

    private var head: some View {
        HStack(spacing: 10) {
            Text(model.file).wbFont(15, .semibold, mono: true).foregroundStyle(t.text.color)
            TrialsPill(text: "CAST", kind: .amber)
            let n = model.coverage.allScenarios.count
            Text("\(model.doc.people.count) people · \(model.ruleCount) rules · used by \(n) scenario\(n == 1 ? "" : "s")")
                .wbFont(12.5).foregroundStyle(t.text2.color)
            if model.isDirty { TrialsPill(text: "unsaved", kind: .amber) }
            if model.readOnly { TrialsPill(text: "read-only reference", kind: .neutral) }
            Spacer()
            if !snapshot && model.isDirty { TrialsButton(title: "Undo") { model.undo() } }
            if !model.addable.isEmpty && !snapshot {
                Menu {
                    ForEach(model.addable) { p in Button(p.name) { model.addPerson(p.id) } }
                } label: { Text("+ Person").wbFont(12.5, .semibold) }
                    .menuStyle(.borderlessButton).fixedSize()
                    .accessibilityIdentifier("cast.addPerson")
            } else {
                TrialsButton(title: "+ Person", enabled: !model.addable.isEmpty, interactive: false) {}
            }
        }
    }

    private func pausedCard(_ q: CastQuestion) -> some View {
        TrialsCard(title: "PAUSED · \(q.scenario) · \(model.name(q.who)) at \(q.gate)", trailing: q.mode == .record ? "your answer becomes a rule" : "answer by hand") {
            VStack(alignment: .leading, spacing: 8) {
                Text(q.fields.prefix(6).map { "\($0.key) = \($0.text)" }.joined(separator: " · ")).wbFont(12, mono: true).foregroundStyle(t.text2.color)
                HStack(spacing: 8) {
                    ForEach(q.answers, id: \.self) { a in
                        TrialsButton(title: a == ScriptedAnswer.noAnswer ? "never answers" : a, primary: a == q.answers.first, interactive: !snapshot) { model.answerPaused(a) }
                    }
                    Spacer()
                    TrialsButton(title: "Stop the run", interactive: !snapshot) { model.answerPaused(nil) }
                }
            }
        }
        .accessibilityIdentifier("cast.paused")
    }

    private func rerunCard(_ o: CastRerunOffer) -> some View {
        HStack(spacing: 10) {
            Text("↻").wbFont(14, .semibold).foregroundStyle(t.accentText.color)
            Text("You changed \(o.name)'s rules.").wbFont(12.5).foregroundStyle(t.text.color)
            Spacer()
            TrialsButton(title: o.label, primary: !o.scenarios.isEmpty, enabled: !o.scenarios.isEmpty && !(model.place?.isRunning ?? false), interactive: !snapshot) { model.rerun() }
                .accessibilityIdentifier("cast.rerun")
        }
        .padding(10)
        .background(t.selection.opacity(0.35).color, in: RoundedRectangle(cornerRadius: 9))
    }

    private func gapCard(_ g: CastGap) -> some View {
        HStack(alignment: .top, spacing: 12) {
            TrialsPill(text: "gap", kind: .amber)
            Text(g.text).wbFont(12.5).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Text("Draft a scenario ›").wbFont(12, .semibold).foregroundStyle(t.text3.color)
                .help("Drafting a scenario from a gap comes with Coverage (Trials T5)")
        }
        .padding(12)
        .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
        .onTapGesture { if let w = g.who { model.selected = w; model.selectedRule = g.rule } }
        .accessibilityLabel("Gap: \(g.text)")
    }

    // MARK: The run bar

    private var runBar: some View {
        let gaps = model.coverage.gaps
        let fill: RGB = gaps.isEmpty ? t.runBarReady : t.runBarWarnings
        return HStack(spacing: 12) {
            gapSummary(gaps)
            if let m = model.message { Text("· " + m).wbFont(12).foregroundStyle(t.runBarInk.opacity(0.8).color).lineLimit(1) }
            Spacer()
            barButton("Run with pauses", enabled: model.doc.people.contains { $0.mode != .script } && !model.isRunning) { model.runPaused() }
            barButton(model.readOnly ? "Read-only: copy to save" : "Save the cast", primary: true, enabled: model.isDirty && !model.readOnly) { model.save() }
                .accessibilityIdentifier("cast.save")
        }
        .padding(.horizontal, 20).frame(height: 50)
        .background(fill.color)
    }

    @ViewBuilder private func gapSummary(_ gaps: [CastGap]) -> some View {
        if let g = gaps.first {
            let count = "● \(gaps.count) gap" + (gaps.count == 1 ? "" : "s")
            let amber: RGB = t.ring(.wait) ?? t.runBarInk
            let target: String = g.who.map(model.name) ?? g.gate ?? ""
            let answer: String = g.answer.map { " → " + $0 } ?? ""
            Text(count).wbFont(12.5, .semibold).foregroundStyle(amber.color)
            Text(g.kind.rawValue + ": " + target + answer).wbFont(12.5).foregroundStyle(t.runBarInk.color).lineLimit(1)
        } else {
            Text("✓ no gaps").wbFont(12.5, .semibold).foregroundStyle(t.runBarInk.color)
        }
    }

    private func barButton(_ title: String, primary: Bool = false, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        let label = Text(title).wbFont(12.5, .semibold)
            .foregroundStyle((primary ? t.runBarWarnings : t.runBarInk).color.opacity(enabled ? 1 : 0.55))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background((primary ? t.runBarInk : t.runBarInk.opacity(0)).color.opacity(enabled ? 1 : 0.7), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.runBarInk.opacity(0.6).color, lineWidth: primary ? 0 : 1))
            .fixedSize()
        return Group {
            if snapshot { label } else { Button(action: action) { label }.buttonStyle(.plain).disabled(!enabled).accessibilityLabel(title) }
        }
    }
}

/// The person glyph: the person block's colours (F7 block kinds), as the handoff's cards draw it.
struct PersonGlyph: View {
    var size: CGFloat = 26
    @Environment(\.wbTheme) private var t
    var body: some View {
        let c = t.block(.person)
        RoundedRectangle(cornerRadius: size * 0.3).fill(c.fill.color)
            .overlay(RoundedRectangle(cornerRadius: size * 0.3).stroke(c.border.color, lineWidth: 1))
            .frame(width: size * 1.3, height: size)
            .accessibilityHidden(true)
    }
}

/// An answer as a coloured pill: approve green, reject red, correct amber, escalate blue, none grey.
struct AnswerPill: View {
    let answer: String
    @Environment(\.wbTheme) private var t
    var body: some View {
        let (fill, ink): (RGB, RGB) = {
            switch answer {
            case "approve": return (t.diffAddFill, t.diffAddText)
            case "reject": return (t.diffDelFill, t.diffDelText)
            case "correct": return (t.mockFill, t.mockInk)
            case "escalate": return (t.block(.data).fill, t.block(.data).ink)
            default: return (t.control, t.text2)
            }
        }()
        Text(CastCard.answerLabel(answer)).wbFont(11, .semibold).foregroundStyle(ink.color)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(fill.color, in: Capsule())
            .fixedSize()
    }
}

/// One person's card: name, role line, the rules in order (drag a row to move it), a drop row, the timing line.
struct CastCard: View {
    @Bindable var model: CastPageModel
    let person: CastPerson
    var interactive = true
    @Environment(\.wbTheme) private var t
    @State private var dropTarget: Int?

    static func answerLabel(_ a: String) -> String {
        switch a { case "correct": return "send back"; case ScriptedAnswer.noAnswer: return "never answers"; default: return a }
    }

    var body: some View {
        let on = model.selected == person.who
        let unused = model.unused(person.who)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                PersonGlyph()
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(model.name(person.who)).wbFont(14, .semibold).foregroundStyle(t.text.color).lineLimit(1)
                        if person.mode != .script { TrialsPill(text: person.mode == .pause ? "PAUSE" : "RECORD", kind: .amber) }
                    }
                    Text(model.subtitle(person)).wbFont(11.5).foregroundStyle(t.text2.color).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            ForEach(Array(person.rules.enumerated()), id: \.offset) { i, r in ruleRow(i, r, unused: unused.contains(i)) }
            dropRow
            Text("⏱ " + model.timing(person.who).line + (model.timing(person.who).remindedFirst ? " · reminded first" : ""))
                .wbFont(11.5).foregroundStyle(t.text3.color)
        }
        .padding(14)
        .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke((on ? t.accent : t.separator).color, lineWidth: on ? 2 : 1))
        .contentShape(Rectangle())
        .onTapGesture { if interactive { model.selected = person.who; model.selectedRule = nil } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(model.name(person.who)), \(person.rules.count) rules, \(person.mode.label)")
    }

    @ViewBuilder private func ruleRow(_ i: Int, _ r: CastRuleRow, unused: Bool) -> some View {
        let picked = model.selected == person.who && model.selectedRule == i
        let uses = model.coverage.uses(person.who, r).count
        let row = HStack(spacing: 8) {
            Text("⋮⋮").wbFont(10, .bold).foregroundStyle(t.text3.color)
            Text("when " + r.whenText).wbFont(12.5).foregroundStyle(t.text.color).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 6)
            if let a = r.answersAfter { Text("⏱ " + (TrialTime.seconds(a).map { CastTiming.hours($0) } ?? a.text)).wbFont(10.5).foregroundStyle(t.text3.color) }
            Text(unused ? "unused" : "\(uses)×").wbFont(10.5, .medium, mono: true).foregroundStyle((unused ? t.mockInk : t.text3).color)
                .help(unused ? "No stored scenario used this rule" : "Answered \(uses) stored scenario(s)")
            AnswerPill(answer: r.answer)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background((picked ? t.selection : t.window).color, in: RoundedRectangle(cornerRadius: 9))
        .overlay(alignment: .top) { if dropTarget == i { Rectangle().fill(t.accent.color).frame(height: 2) } }
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(t.separator.color, lineWidth: 1))
        if interactive {
            row.contentShape(Rectangle())
                .onTapGesture { model.selected = person.who; model.selectedRule = i }
                .draggable("cast-rule|\(person.who)|\(i)")
                .dropDestination(for: String.self) { items, _ in drop(items, at: i) } isTargeted: { dropTarget = $0 ? i : (dropTarget == i ? nil : dropTarget) }
                .accessibilityLabel("Rule \(i + 1): when \(r.whenText), \(Self.answerLabel(r.answer))")
                .accessibilityAction(named: "Move up") { model.moveRule(person.who, from: i, to: i - 1) }
                .accessibilityAction(named: "Move down") { model.moveRule(person.who, from: i, to: i + 1) }
        } else { row }
    }

    private var dropRow: some View {
        let row = Text("+ drop a rule").wbFont(12).foregroundStyle(t.text3.color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .overlay(RoundedRectangle(cornerRadius: 9).stroke((dropTarget == person.rules.count ? t.accent : t.separatorStrong).color, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        return Group {
            if interactive {
                row.contentShape(Rectangle())
                    .onTapGesture { model.addRule(person.who) }
                    .dropDestination(for: String.self) { items, _ in drop(items, at: person.rules.count) } isTargeted: { dropTarget = $0 ? person.rules.count : nil }
                    .accessibilityLabel("Add a rule for \(model.name(person.who))")
                    .accessibilityAddTraits(.isButton)
            } else { row }
        }
    }

    /// A rule row dropped here: from this card it moves; from another card it is copied in.
    private func drop(_ items: [String], at i: Int) -> Bool {
        dropTarget = nil
        guard let s = items.first else { return false }
        let parts = s.split(separator: "|").map(String.init)
        guard parts.count == 3, parts[0] == "cast-rule", let from = Int(parts[2]) else { return false }
        if parts[1] == person.who {
            model.moveRule(person.who, from: from, to: from < i ? i - 1 : i)
        } else if let r = model.doc.person(parts[1])?.rules[safe: from] {
            model.addRule(person.who, r)
            model.moveRule(person.who, from: (model.doc.person(person.who)?.rules.count ?? 1) - 1, to: i)
        }
        return true
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// The right column: the cast member, who answers, the clock, the selected rule's pickers.
struct CastInspector: View {
    @Bindable var model: CastPageModel
    var interactive = true
    @Environment(\.wbTheme) private var t
    @State private var matcherText = ""

    var body: some View {
        if let p = model.person {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("CAST MEMBER").wbFont(11, .bold).foregroundStyle(t.text2.color)
                    Spacer()
                    if model.readOnly { TrialsPill(text: "REFERENCE", kind: .amber) }
                }
                Text(model.name(p.who)).wbFont(19, .semibold).foregroundStyle(t.text.color)
                VStack(spacing: 0) {
                    fact("Plays", (p.plays ?? ["any gate"]).map { "gate \($0)" }.joined(separator: ", "))
                    fact("Reads", p.reads.isEmpty ? "nothing (always)" : p.reads.joined(separator: ", "))
                    fact("Rules", "first match wins, top to bottom")
                    fact("If no rule matches", "fail the scenario", ink: t.diffDelText)
                    fact("Timing", model.timing(p.who).answersAfter.map { CastTiming.hours($0) + " · fast-forwarded" } ?? "at once")
                }
                clock(model.timing(p.who))
                afterRow(p)
                waitTooLong(p)
                Text("Who answers").wbFont(13, .semibold).foregroundStyle(t.text.color).padding(.top, 4)
                modeSwitch(p)
                Text(p.mode.says).wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                if let i = model.selectedRule, let r = p.rules[safe: i] { ruleEditor(p, i, r) }
                VStack(alignment: .leading, spacing: 6) {
                    Text(p.mode == .script ? "WHY SCRIPTED" : "IN THE CLI AND CI").wbFont(11, .bold).foregroundStyle(t.text2.color)
                    Text(p.mode == .script
                         ? "An end-to-end run stalls at the first gate without a person. A script makes every run repeatable, and a rule that matches nothing fails loudly instead of guessing."
                         : "A run outside the app never pauses: a scenario that reaches \(model.name(p.who)) fails, and says why. Set them back to Script before CI runs.")
                        .wbFont(12).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .background(t.control.color, in: RoundedRectangle(cornerRadius: 9))
                if interactive {
                    TrialsButton(title: "Remove \(model.name(p.who)) from the cast") { model.removePerson(p.who) }
                }
            }
        } else {
            Text("Pick a person to see their rules.").wbFont(12.5).foregroundStyle(t.text2.color)
        }
    }

    private func fact(_ k: String, _ v: String, ink: RGB? = nil) -> some View {
        HStack(alignment: .top) {
            Text(k).wbFont(12.5).foregroundStyle(t.text2.color)
            Spacer(minLength: 12)
            Text(v).wbFont(12.5, ink == nil ? .regular : .semibold).foregroundStyle((ink ?? t.text).color).multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(t.separator.color).frame(height: 1) }
    }

    /// The virtual clock: their answer, the reminder and the deputy, on one line from +0.
    private func clock(_ c: CastTiming) -> some View {
        let end = max(c.deputyAt ?? 0, c.reminderAt ?? 0, c.answersAfter ?? 0, 3600) * 1.08
        let marks: [(at: Double, label: String, ink: RGB)] = [
            c.answersAfter.map { ($0, "answers \(TrialTime.offset($0))", t.diffAddText) },
            c.reminderAt.map { ($0, "reminder \(TrialTime.offset($0))", t.mockInk) },
            c.deputyAt.map { ($0, "deputy \(TrialTime.offset($0))", t.needsText) },
        ].compactMap { $0 }
        return VStack(alignment: .leading, spacing: 6) {
            Text("VIRTUAL CLOCK").wbFont(10.5, .bold).foregroundStyle(t.text3.color)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Rectangle().fill(t.separatorStrong.color).frame(height: 2).offset(y: 6)
                    ForEach(Array(marks.enumerated()), id: \.offset) { _, m in
                        Circle().fill(m.ink.color).frame(width: 9, height: 9).offset(x: g.size.width * m.at / end - 4, y: 6)
                    }
                }
            }
            .frame(height: 14)
            HStack(spacing: 10) {
                ForEach(Array(marks.enumerated()), id: \.offset) { _, m in Text("● " + m.label).wbFont(10.5).foregroundStyle(m.ink.color) }
            }
            if let w = c.waitLine { Text(w).wbFont(11).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(10)
        .background(t.window.color, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(t.separator.color, lineWidth: 1))
    }

    /// Three full-width options, one per row: the labels are long ("Record my answers") and the column is 320 pt.
    private func modeSwitch(_ p: CastPerson) -> some View {
        VStack(spacing: 2) {
            ForEach(CastMode.allCases, id: \.self) { m in
                let on = p.mode == m
                let label = Text(m.label).wbFont(12.5, .semibold).lineLimit(1)
                    .foregroundStyle((on ? t.window : t.text).color)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background((on ? t.text : t.window.opacity(0)).color, in: RoundedRectangle(cornerRadius: 6))
                if interactive {
                    Button { model.setMode(p.who, m) } label: { label }.buttonStyle(.plain)
                        .accessibilityLabel(m.label).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                        .accessibilityIdentifier("cast.mode.\(m.rawValue)")
                } else { label }
            }
        }
        .padding(2)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(t.separatorStrong.color, lineWidth: 1))
    }

    private func ruleEditor(_ p: CastPerson, _ i: Int, _ r: CastRuleRow) -> some View {
        let field: String? = r.reads.count == 1 ? r.reads[0] : nil
        return VStack(alignment: .leading, spacing: 8) {
            Text("RULE \(i + 1) OF \(p.rules.count)").wbFont(11, .bold).foregroundStyle(t.text2.color)
            whenRow(p, i, r, field)
            if let field { matcherRow(p, i, r, field) }
            answerRow(p, i, r)
            if interactive { orderRow(p, i) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(t.window.color, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(t.accent.color, lineWidth: 1))
    }

    @ViewBuilder private func whenRow(_ p: CastPerson, _ i: Int, _ r: CastRuleRow, _ field: String?) -> some View {
        HStack {
            Text("when").wbFont(12).foregroundStyle(t.text2.color)
            if interactive {
                Menu {
                    Button("always") { model.setWhen(p.who, i, field: nil, matcher: nil) }
                    ForEach(model.fieldChoices(p.who), id: \.key) { (f: CastField) in
                        Button(Self.choiceLabel(f)) { model.setWhen(p.who, i, field: f.key, matcher: f.value == .null ? nil : f.ruleValue) }
                    }
                } label: { Text(field ?? (r.when == nil ? "always" : "several fields")).wbFont(12, .semibold, mono: true) }
                    .menuStyle(.borderlessButton).fixedSize()
            } else {
                Text(field ?? r.whenText).wbFont(12, .semibold, mono: true).foregroundStyle(t.text.color)
            }
        }
    }

    static func choiceLabel(_ f: CastField) -> String { f.value == .null ? f.key : "\(f.key)  (\(f.text))" }

    @ViewBuilder private func matcherRow(_ p: CastPerson, _ i: Int, _ r: CastRuleRow, _ field: String) -> some View {
        let shown: String = r.when?[field].map { CastField.show($0) } ?? "present"
        HStack {
            Text("is").wbFont(12).foregroundStyle(t.text2.color)
            if interactive {
                TextField(shown, text: $matcherText)
                    .textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                    .onSubmit { model.setWhen(p.who, i, field: field, matcher: CastPageModel.matcher(matcherText)); matcherText = "" }
            } else {
                Text(shown).wbFont(12, mono: true).foregroundStyle(t.text.color)
            }
        }
    }

    @ViewBuilder private func answerRow(_ p: CastPerson, _ i: Int, _ r: CastRuleRow) -> some View {
        HStack {
            Text("answer").wbFont(12).foregroundStyle(t.text2.color)
            if interactive {
                Menu {
                    ForEach(model.answerChoices(p.who), id: \.self) { (a: String) in Button(CastCard.answerLabel(a)) { model.setAnswer(p.who, i, a) } }
                } label: { AnswerPill(answer: r.answer) }.menuStyle(.borderlessButton).fixedSize()
                Spacer()
                Menu {
                    Button("the person's time") { model.setRuleAfter(p.who, i, nil) }
                    ForEach(Self.times, id: \.self) { (x: String) in Button(x) { model.setRuleAfter(p.who, i, x) } }
                } label: { Text("⏱ " + (r.answersAfter?.text ?? "person's time")).wbFont(11.5) }.menuStyle(.borderlessButton).fixedSize()
            } else {
                AnswerPill(answer: r.answer)
            }
        }
    }

    static let times = ["30m", "1h", "2h", "4h", "8h", "24h", "48h", "96h"]

    private func orderRow(_ p: CastPerson, _ i: Int) -> some View {
        HStack(spacing: 8) {
            TrialsButton(title: "↑", enabled: i > 0) { model.moveRule(p.who, from: i, to: i - 1) }
            TrialsButton(title: "↓", enabled: i < p.rules.count - 1) { model.moveRule(p.who, from: i, to: i + 1) }
            Spacer()
            TrialsButton(title: "Remove the rule", enabled: p.rules.count > 1) { model.removeRule(p.who, i) }
        }
    }

    /// LAB-2753: the person's own answer time, always on the inspector (a rule's own time, when set, wins for that rule).
    private func afterRow(_ p: CastPerson) -> some View {
        HStack {
            Text("Answers after").wbFont(12.5).foregroundStyle(t.text2.color)
            Spacer()
            if interactive {
                Menu {
                    Button("at once") { model.setAnswersAfter(p.who, nil) }
                    ForEach(Self.times, id: \.self) { (x: String) in Button(x) { model.setAnswersAfter(p.who, x) } }
                } label: { Text((p.answersAfter?.string ?? p.answersAfter?.text) ?? "at once").wbFont(12.5, .semibold) }.menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel("\(model.name(p.who)) answers after").accessibilityIdentifier("cast.answersAfter")
            } else {
                Text((p.answersAfter?.string ?? p.answersAfter?.text) ?? "at once").wbFont(12.5, .semibold).foregroundStyle(t.text.color)
            }
        }
    }

    /// LAB-2738 / LAB-2753: what happens when they wait too long, written straight to the recipe gate (reminders, a
    /// deputy named for the gate) and team.yaml (the person's own deputy).
    @ViewBuilder private func waitTooLong(_ p: CastPerson) -> some View {
        if let g = model.remindingGate(p.who) {
            let tm = model.timing(p.who)
            let people = model.team?.people ?? []
            VStack(alignment: .leading, spacing: 6) {
                Text("IF THEY WAIT TOO LONG · GATE \(g.id.uppercased())").wbFont(10.5, .bold).foregroundStyle(t.text3.color)
                pickRow("Reminders first", "\(g.reminders)" + (g.timeoutReminders == nil ? " (default)" : ""), id: "cast.reminders") {
                    Button("default (1)") { model.setReminders(gate: g.id, nil) }
                    ForEach(0..<4) { (n: Int) in Button("\(n)") { model.setReminders(gate: g.id, n) } }
                }
                pickRow("Deputy at \(g.id)", g.timeoutDeputy.map(model.name) ?? "each person's own", id: "cast.gateDeputy") {
                    Button("each person's own") { model.setGateDeputy(gate: g.id, nil) }
                    ForEach(people) { (q: TeamPerson) in Button(q.name) { model.setGateDeputy(gate: g.id, q.id) } }
                }
                pickRow("\(model.name(p.who))'s own deputy", model.team?.person(p.who)?.escalatesTo.map(model.name) ?? "nobody above", id: "cast.personDeputy") {
                    Button("nobody above (the root reviewer)") { model.setPersonDeputy(p.who, nil) }
                    ForEach(people.filter { $0.id != p.who }) { (q: TeamPerson) in Button(q.name) { model.setPersonDeputy(p.who, q.id) } }
                }
                if let src = tm.deputySource, let d = tm.deputy {
                    Text("Takes over: \(d), \(src).").wbFont(11).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                }
                Text("Reminders and the gate's deputy are written to the recipe; a person's own deputy to team.yaml.")
                    .wbFont(10.5).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .background(t.window.color, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(t.separator.color, lineWidth: 1))
        }
    }

    private func pickRow<Items: View>(_ k: String, _ v: String, id: String, @ViewBuilder _ items: () -> Items) -> some View {
        HStack {
            Text(k).wbFont(12).foregroundStyle(t.text2.color)
            Spacer(minLength: 8)
            if interactive && !model.readOnly {
                Menu { items() } label: { Text(v).wbFont(12, .semibold) }.menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel(k).accessibilityIdentifier(id)
            } else {
                Text(v).wbFont(12, .semibold).foregroundStyle(t.text.color)
            }
        }
    }
}
