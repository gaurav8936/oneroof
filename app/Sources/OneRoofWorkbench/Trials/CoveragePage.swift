import SwiftUI
import OneRoofCore

// LAB-2563 · LAB-2564 · Trials T5c/T5d · the Coverage page (design 08_trials § 5.9, § 14, screen 09_coverage): coverage
// of the system, not the code. Six counters; the system map tinted by heat (red never exercised, green exercised, a
// badge counting scenarios per block); gaps ranked by risk, each with its drafted scenario and a Draft button that
// writes a ghost through the F4 draft path; the bar under the page. Coverage is evidence, never a bar (D83).

struct CoveragePage: View {
    @Bindable var model: TrialsPlaceModel
    var snapshot = false
    @Environment(\.wbTheme) private var t
    static let shown = 7

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                Scrolling(enabled: !snapshot) {
                    VStack(alignment: .leading, spacing: 16) {
                        head
                        if let c = model.t5.coverage {
                            counters(c)
                            mapCard(c)
                        } else {
                            TrialsCard(title: "NO STORED RUNS YET") {
                                Text("Coverage is read from stored runs: Run all on the Overview stores one.").wbFont(13).foregroundStyle(t.text2.color)
                            }
                        }
                    }
                    .padding(.horizontal, 24).padding(.vertical, 18)
                }
                .frame(maxWidth: .infinity)
                if let c = model.t5.coverage { gapsColumn(c).frame(width: 330) }
            }
            if let c = model.t5.coverage { footBar(c) }
        }
    }

    private var head: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("TRIALS · COVERAGE").wbFont(11, .bold).foregroundStyle(t.text2.color)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("Coverage of the system, not the code").wbFont(22, .semibold).foregroundStyle(t.text.color)
                    Text(model.t5.coverage?.subtitle ?? "").wbFont(12.5).foregroundStyle(t.text2.color)
                }
            }
            Spacer()
            segment("Heat", on: !model.t5.gapsOnly) { model.t5.gapsOnly = false }
            segment("Gaps only", on: model.t5.gapsOnly) { model.t5.gapsOnly = true }
        }
    }

    @ViewBuilder private func segment(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        let label = Text(title).wbFont(12.5, .semibold).foregroundStyle((on ? t.onAccent : t.text).color)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background((on ? t.text : t.window).color, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(on ? Color.clear : t.separatorStrong.color, lineWidth: 1))
        if snapshot { label } else {
            Button(action: action) { label }.buttonStyle(.plain).accessibilityLabel(title).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        }
    }

    private func counters(_ c: CoverageReport) -> some View {
        HStack(spacing: 12) {
            ForEach(c.counters) { k in
                VStack(alignment: .leading, spacing: 8) {
                    Text(k.kind.title.uppercased()).wbFont(10.5, .bold).foregroundStyle(t.text2.color)
                    Text(k.text).wbFont(22, .semibold).foregroundStyle(t.text.color)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(t.control.color)
                            Capsule().fill((k.covered == k.total ? t.diffAddText : t.mockInk).color).frame(width: g.size.width * CGFloat(k.fraction))
                        }
                    }.frame(height: 5)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(k.kind.title): \(k.covered) of \(k.total) exercised")
                .accessibilityIdentifier("trials.coverage.\(k.id)")
            }
        }
    }

    private func mapCard(_ c: CoverageReport) -> some View {
        TrialsCard(title: model.t5.gapsOnly ? "THE SYSTEM MAP · GAPS ONLY" : "THE SYSTEM MAP · HEAT") {
            if let wb = model.t5.coverageMap {
                TrialsCanvas(model: wb, snapshot: snapshot, id: "trials.coverage").frame(height: 560).clipShape(RoundedRectangle(cornerRadius: 9))
            } else {
                Text("The project's system map does not load.").wbFont(12).foregroundStyle(t.text2.color)
            }
            Text("Green: at least one scenario passes through the block (the badge counts them), darker the more scenarios cross it. Red: never exercised. A block exercised only by passing scenarios is still worth one that should fail. Coverage counts paths, not just visits, and is never a bar.")
                .wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                ForEach(c.counters.filter { [.intents, .gateAnswers, .castRules, .faultKinds].contains($0.kind) }) { k in
                    Text("\(k.kind.title): " + (k.gaps.isEmpty ? "all exercised" : k.gaps.prefix(3).map(\.label).joined(separator: ", ") + (k.gaps.count > 3 ? " +\(k.gaps.count - 3)" : "")))
                        .wbFont(11).foregroundStyle(t.text3.color).lineLimit(2)
                }
            }
        }
    }

    private func gapsColumn(_ c: CoverageReport) -> some View {
        Scrolling(enabled: !snapshot) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("GAPS WORTH A SCENARIO").wbFont(11, .bold).foregroundStyle(t.text2.color)
                    Spacer()
                    if model.project?.readOnly == true || model.project?.system["read_only"]?.bool == true { TrialsPill(text: "READ-ONLY REFERENCE", kind: .amber) }
                }
                Text("\(c.gaps.count) gap\(c.gaps.count == 1 ? "" : "s") · ranked by risk").wbFont(17, .semibold).foregroundStyle(t.text.color)
                ForEach(Array(c.gaps.prefix(Self.shown))) { g in
                    Divider()
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(g.item.label).wbFont(12.5, .semibold).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
                            Text("\(g.why) · \(g.tierText)").wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                            Text(g.draftLine).wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                            if let f = model.t5.drafted[g.id] { Text("drafted · \(f)").wbFont(11, mono: true).foregroundStyle(t.diffAddText.color) }
                        }
                        Spacer(minLength: 4)
                        TrialsButton(title: "Draft", enabled: g.plan != nil, interactive: !snapshot) { model.draftGap(g) }
                            .accessibilityIdentifier("trials.coverage.draft.\(g.id)")
                    }
                    .accessibilityElement(children: .contain)
                }
                if c.gaps.count > Self.shown {
                    Text("and \(c.gaps.count - Self.shown) more, lower in risk").wbFont(11.5).foregroundStyle(t.text3.color)
                }
                draftFrom
                VStack(alignment: .leading, spacing: 4) {
                    Text("DRAFTING").wbFont(10.5, .bold).foregroundStyle(t.text2.color)
                    Text("A draft is a scenario with the request, the expected path and probes filled from an all-mock run of a nearby scenario. It is written as a ghost: you check it and delete `ghost: true`; nothing joins a trial set until you do.")
                        .wbFont(11.5).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
                    if let m = model.t5.draftMessage { Text(m).wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true) }
                }
                .padding(12)
                .background(t.control.color, in: RoundedRectangle(cornerRadius: 9))
            }
            .padding(16)
        }
        .background(t.window.color)
        .overlay(alignment: .leading) { Rectangle().fill(t.separator.color).frame(width: 1) }
    }

    /// LAB-2755 · Draft from the system's own words: an Intake example (its text becomes the request) or New System
    /// answer 6 (the first trial set's missing drafts).
    private var draftFrom: some View {
        let examples = model.t5.intakeExamples
        let a6 = model.t5.answer6
        return VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text("DRAFT FROM").wbFont(10.5, .bold).foregroundStyle(t.text2.color)
            HStack(spacing: 8) {
                if !snapshot && !examples.isEmpty {
                    Menu {
                        ForEach(examples) { (e: IntakeExampleSource) in
                            Button("\(e.label): \(e.text.prefix(60))") { model.draftExample(e) }
                        }
                    } label: { Text("An Intake example ›").wbFont(12, .semibold) }
                        .menuStyle(.borderlessButton).fixedSize()
                        .accessibilityIdentifier("trials.coverage.draftFromIntake")
                } else {
                    Text(examples.isEmpty ? "No Intake examples" : "An Intake example ›").wbFont(12, .semibold).foregroundStyle((examples.isEmpty ? t.text3 : t.text).color)
                }
                Spacer()
                TrialsButton(title: "New System answer 6 ›", enabled: a6 != nil, interactive: !snapshot) { model.draftAnswer6() }
                    .help(a6.map { "Answer 6: \($0)" } ?? "This project was not made by New system, or answer 6 was left empty")
                    .accessibilityIdentifier("trials.coverage.draftFromAnswer6")
            }
            Text("\(examples.count) example\(examples.count == 1 ? "" : "s") on the intent cards" + (a6.map { " · answer 6: “\($0)”" } ?? " · no answer 6 (not made by New system)"))
                .wbFont(11).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func footBar(_ c: CoverageReport) -> some View {
        HStack(spacing: 12) {
            Text("● " + c.wiresLine).wbFont(12.5, .semibold).foregroundStyle(t.mockInk.color)
            Text(c.footLine).wbFont(12.5).foregroundStyle(t.text.color).lineLimit(1)
            Spacer()
            if let g = c.gaps.first {
                TrialsButton(title: "Draft the riskiest", enabled: g.plan != nil, interactive: !snapshot) { model.draftGap(g) }
            }
        }
        .padding(.horizontal, 24).frame(height: 46)
        .background(t.mockFill.color)
        .overlay(alignment: .top) { Rectangle().fill(t.separator.color).frame(height: 1) }
    }
}
