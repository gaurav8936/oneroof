import AppKit
import SwiftUI
import OneRoofCore
import OneRoofWorkbench

// 2.0.16 · E3 / E6 · the frame every studio place uses (design reference § 7.2, § 7.3): a header row with the place's
// tabs and, on the right, Designing (the project) and Running on (the target); then the four levels: the stage's
// question with one picture and three questions; one tab per job; one item in full; the capability map by layer.

/// One tab in a studio place's header.
struct StudioTabSpec: Identifiable, Equatable {
    let id: String
    let title: String
    var count: Int? = nil
}

/// The header row: tabs on the left; Designing, Running on and Refresh on the right (D19).
struct StudioHeaderBar: View {
    @Environment(\.theme) private var t
    let tabs: [StudioTabSpec]
    @Binding var selected: String
    /// V2 F3: a place with Check and Build puts its mode switch before the tabs (§ 4.2).
    var leading: AnyView? = nil
    @ObservedObject var center = StudioCenter.shared
    @ObservedObject var projects = ProjectCenter.shared

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            if let leading { leading }
            HStack(spacing: 16) {
                ForEach(tabs) { tab in
                    Button { selected = tab.id } label: {
                        VStack(spacing: 6) {
                            HStack(spacing: 5) {
                                Text(tab.title).ui(13, selected == tab.id ? .semibold : .regular)
                                    .foregroundStyle(selected == tab.id ? t.text.color : t.text2.color)
                                if let n = tab.count {
                                    Text("\(n)").ui(10.5, .semibold).foregroundStyle(t.text2.color)
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(Capsule().fill(t.control.color))
                                }
                            }
                            Rectangle().fill(selected == tab.id ? t.text.color : .clear).frame(height: 2)
                        }
                        .fixedSize().contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected == tab.id ? [.isSelected, .isButton] : .isButton)
                }
            }
            Spacer(minLength: 12)
            DesigningPicker()
            RunningOnPicker()
            RoofButton("Refresh", .secondary) { center.refresh() }.fixedSize()
                .help(StudioPerf.summary())
        }
        .padding(.bottom, 2)
        .overlay(alignment: .bottom) { Rectangle().fill(t.separator.color).frame(height: 1) }
    }
}

/// USE CASE: the open use case (a templateable business process folder; the reference opens read-only).
struct DesigningPicker: View {
    @Environment(\.theme) private var t
    @ObservedObject var projects = ProjectCenter.shared

    var body: some View {
        HStack(spacing: 6) {
            Text("USE CASE").ui(10.5, .bold).tracking(0.6).foregroundStyle(t.text3.color)
            Menu {
                ForEach(projects.projects) { p in
                    Button(p.label) { projects.open(p.id) }
                }
                Divider()
                Button("Open a use case folder…") { projects.chooseFolder() }
                if projects.current.readOnly { Button("Duplicate as new use case…") { projects.copyCurrentToNewProject() } }
            } label: {
                Text(projects.current.label).ui(12, .semibold).foregroundStyle(t.text.color).lineLimit(1)
            }
            .menuStyle(.borderlessButton).fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: Radius.button, style: .continuous).stroke(t.border.color, lineWidth: 1))
            .help("The use case you are building (a templateable business process). \(projects.current.path)")
        }
    }
}

/// RUNNING ON: the target the design is previewed on: the emulator (always first) or a connected system.
struct RunningOnPicker: View {
    @Environment(\.theme) private var t
    @ObservedObject var center = StudioCenter.shared
    @State private var adding = false

    var body: some View {
        HStack(spacing: 6) {
            TrialsHeaderBadge().padding(.trailing, 8)   // Trials T3d: the badge in every place, next to Running on
            Text("RUNNING ON").ui(10.5, .bold).tracking(0.6).foregroundStyle(t.text3.color)
            Circle().fill(center.snapshot.reachable ? t.diffAddText.color : (center.reading ? t.text3.color : t.needsText.color))
                .frame(width: 7, height: 7)
            Menu {
                ForEach(center.systems) { s in
                    Button(StudioCenter.targetLabel(s)) { center.systemId = s.id }
                }
                Divider()
                Button("Add a system…") { adding = true }
            } label: {
                Text(StudioCenter.targetLabel(center.system)).ui(12, .semibold).foregroundStyle(t.text.color).lineLimit(1)
            }
            .menuStyle(.borderlessButton).fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: Radius.button, style: .continuous).stroke(t.border.color, lineWidth: 1))
            .help(center.error ?? "Where the design runs: the emulator on this Mac, or a connected system")
        }
        .sheet(isPresented: $adding) { AddSystemSheet(done: { adding = false }) }
    }
}

/// Add a connected system by its address (and a token for a hosted one).
struct AddSystemSheet: View {
    @Environment(\.theme) private var t
    let done: () -> Void
    @State private var name = ""
    @State private var url = "http://"
    @State private var token = ""
    @State private var placement = "hosted (staging)"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Add a system").ui(TypeScale.section, .semibold).foregroundStyle(t.text.color)
            TextField("Name", text: $name).textFieldStyle(.roundedBorder)
            TextField("Address (http://host:port)", text: $url).textFieldStyle(.roundedBorder)
            SecureField("Token (optional, sent as a bearer header)", text: $token).textFieldStyle(.roundedBorder)
            TextField("Where it runs", text: $placement).textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                RoofButton("Cancel", .secondary) { done() }.fixedSize()
                RoofButton("Add", .primary) {
                    let id = name.lowercased().replacingOccurrences(of: " ", with: "-")
                    StudioCenter.shared.addSystem(StudioSystem(id: id.isEmpty ? UUID().uuidString : id, name: name.isEmpty ? url : name,
                                                               baseURL: url, token: token.isEmpty ? nil : token, placement: placement))
                    done()
                }.fixedSize().disabled(!(url.hasPrefix("http://") || url.hasPrefix("https://")) || url.count < 10)
            }
        }
        .padding(18).frame(width: 420)
    }
}

/// An action button in a place's head: up to three, one primary (principle 8).
struct StudioAction {
    let title: String
    var primary = false
    var disabledReason: String? = nil
    let run: () -> Void
}

/// Level 1's head: eyebrow, the place name with its count line, the actions, then the stage's question.
struct StudioHead: View {
    @Environment(\.theme) private var t
    let eyebrow: String
    let title: String
    var badge: String? = nil
    let countLine: String
    var actions: [StudioAction] = []
    let question: String
    let explainer: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(eyebrow.uppercased()).ui(10.5, .bold).tracking(0.7).foregroundStyle(t.text3.color)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(title).ui(26, .bold).foregroundStyle(t.text.color).accessibilityAddTraits(.isHeader)
                        if let badge { StudioBadge(text: badge) }
                    }
                    Text(countLine).ui(13).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 16)
                HStack(spacing: 8) {
                    ForEach(Array(actions.prefix(3).enumerated()), id: \.offset) { _, a in
                        RoofButton(a.title, a.primary ? .primary : .secondary) { a.run() }.fixedSize()
                            .disabled(a.disabledReason != nil).help(a.disabledReason ?? "")
                    }
                }
            }
            Text(question).ui(30, .bold).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            Text(explainer).ui(TypeScale.body).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 860, alignment: .leading)
        }
    }
}

/// A black-on-white tag: "REFERENCE · ACME 2015", "REQUEST PATH".
struct StudioBadge: View {
    @Environment(\.theme) private var t
    let text: String
    var body: some View {
        Text(text.uppercased()).ui(10, .bold).tracking(0.6).foregroundStyle(t.window.color)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(t.text.color))
    }
}

/// The picture: one big rounded panel under the question.
struct StudioPicture<C: View>: View {
    @Environment(\.theme) private var t
    let badge: String
    let title: String
    var note: String? = nil
    @ViewBuilder let content: () -> C

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                StudioBadge(text: badge)
                Text(title).ui(20, .semibold).foregroundStyle(t.text.color)
                Spacer()
                if let note { Text(note).ui(12).foregroundStyle(t.text3.color) }
            }
            content()
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(t.control.color.opacity(0.45)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(t.border.color, lineWidth: 1))
    }
}

/// One of the three questions: the question, Open ›, and today's answer (Evals' answer block).
struct StudioQuestion {
    let question: String
    let answer: EvalsAAnswer
    let openTab: String
}

struct StudioQuestions: View {
    @Environment(\.theme) private var t
    let title: String
    let questions: [StudioQuestion]
    let open: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).ui(20, .bold).foregroundStyle(t.text.color)
            HStack(alignment: .top, spacing: 14) {
                ForEach(Array(questions.enumerated()), id: \.offset) { i, q in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("QUESTION \(i + 1)").ui(10.5, .bold).tracking(0.6).foregroundStyle(t.accentText.color)
                            Spacer()
                            RoofButton("Open ›", .secondary) { open(q.openTab) }.fixedSize()
                        }
                        Text(q.question).ui(17, .semibold).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
                        EvalsAAnswerBlock(answer: q.answer)
                        Spacer(minLength: 0)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(t.surface.color))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(t.border.color, lineWidth: 1))
                }
            }
        }
    }
}

/// "WHERE <PLACE> SITS": how the stage connects to the others, and its capability bar.
struct StudioWhereItSits: View {
    @Environment(\.theme) private var t
    let place: Place
    let lines: [(String, String)]
    let openCapabilities: () -> Void
    @ObservedObject var center = StudioCenter.shared

    var body: some View {
        let caps = Blueprint.capabilities(place)
        let c = CoverageCount.of(caps, in: center.snapshot)
        VStack(alignment: .leading, spacing: 10) {
            Text("WHERE \(place.title.uppercased()) SITS").ui(10.5, .bold).tracking(0.6).foregroundStyle(t.text3.color)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                (Text(l.0).fontWeight(.semibold) + Text(" " + l.1)).ui(12.5).foregroundStyle(t.text.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(action: openCapabilities) {
                Text("\(c.provided) of \(c.total) capabilities · \(c.live) live · \(c.studio) One Roof ›").ui(12.5, .semibold).foregroundStyle(t.text.color)
            }.buttonStyle(.plain)
            CoverageBar(count: c)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(t.control.color.opacity(0.5)))
    }
}

/// Live green · One Roof blue · unproven grey · missing red, in proportion.
struct CoverageBar: View {
    @Environment(\.theme) private var t
    let count: CoverageCount
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, n = max(1, count.total)
            HStack(spacing: 0) {
                Rectangle().fill(t.diffAddText.color).frame(width: w * CGFloat(count.live) / CGFloat(n))
                Rectangle().fill(t.accent.color.opacity(0.7)).frame(width: w * CGFloat(count.studio) / CGFloat(n))
                Rectangle().fill(t.text3.color.opacity(0.6)).frame(width: w * CGFloat(count.unproven) / CGFloat(n))
                Rectangle().fill(t.needsText.color).frame(width: w * CGFloat(count.missing) / CGFloat(n))
            }
            .clipShape(Capsule())
        }
        .frame(height: 5)
    }
}

/// A capability's tag on a target: LIVE · EMULATOR on the emulator (D15).
struct CapabilityTag: View {
    @Environment(\.theme) private var t
    let status: Capability.Status
    var emulator = false

    var body: some View {
        let (text, ink, fill) = style
        Text(text).ui(9.5, .bold).tracking(0.5).foregroundStyle(ink)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(fill))
    }

    private var style: (String, Color, Color) {
        switch status {
        case .live: return (emulator ? "LIVE · EMULATOR" : "LIVE", t.diffAddText.color, t.diffAddFill.color)
        case .studio: return ("ONE ROOF", t.accentText.color, t.accent.color.opacity(0.14))
        case .unproven: return ("UNPROVEN", t.text2.color, t.control.color)
        case .missing: return ("MISSING", t.needsText.color, t.needsText.color.opacity(0.12))
        }
    }
}

/// Level 4: the stage's capabilities by layer, one selected in full on the right (the shared CapMap).
struct CapMap: View {
    @Environment(\.theme) private var t
    let stage: Place
    let question: String
    @ObservedObject var center = StudioCenter.shared
    @State private var selected: String?

    static let layers = ["Interfaces", "Logic", "Models", "Data", "Infrastructure", "Governance"]

    var body: some View {
        let caps = Blueprint.capabilities(stage)
        let snap = center.snapshot
        let c = CoverageCount.of(caps, in: snap)
        let emu = center.isEmulator
        VStack(alignment: .leading, spacing: 12) {
            Text(question).ui(26, .bold).foregroundStyle(t.text.color)
            Text("The blueprint's \(caps.count) \(stage.title) capabilities, by layer. A capability is live only when the target's own answers prove it: here, \(StudioCenter.targetLabel(center.system)). Click one for what it is and its evidence.")
                .ui(TypeScale.body).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Stage \((Blueprint.stages.firstIndex(of: stage) ?? 0) + 1) · \(stage.title) · \(c.provided) of \(c.total) provided")
                    .ui(14, .semibold).foregroundStyle(t.text.color)
                Text("\(c.live) live · \(c.studio) One Roof · \(c.unproven) unproven · \(c.missing) missing").ui(12.5).foregroundStyle(t.text2.color)
            }
            CoverageBar(count: c)
            HStack(alignment: .top, spacing: 16) {
                ZoomableContainer(id: "studio.capmap", tokens: t) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Self.layers, id: \.self) { layer in
                            let row = caps.filter { $0.layer == layer }
                            if !row.isEmpty {
                                HStack(alignment: .top, spacing: 10) {
                                    Text(layer.uppercased()).ui(10.5, .bold).tracking(0.6).foregroundStyle(t.text2.color).frame(width: 120, alignment: .leading)
                                        .padding(.top, 8)
                                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 8)], alignment: .leading, spacing: 8) {
                                        ForEach(row) { cap in tile(cap, snap: snap, emu: emu) }
                                    }
                                }
                                .padding(12)
                                Rectangle().fill(t.separator.color).frame(height: 1)
                            }
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(t.surface.color))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(t.border.color, lineWidth: 1))
                }
                detail(caps.first { $0.id == (selected ?? caps.first?.id) }, snap: snap, emu: emu)
                    .frame(width: 320)
            }
        }
    }

    private func tile(_ cap: Capability, snap: SystemSnapshot, emu: Bool) -> some View {
        let (st, _) = cap.status(in: snap)
        let on = (selected ?? Blueprint.capabilities(stage).first?.id) == cap.id
        return Button { selected = cap.id } label: {
            VStack(alignment: .leading, spacing: 5) {
                CapabilityTag(status: st, emulator: emu)
                Text(cap.name).ui(13, .semibold).foregroundStyle(t.text.color).lineLimit(2)
                Text(cap.runsIn).ui(11).foregroundStyle(t.text3.color).lineLimit(1)
            }
            .padding(10).frame(maxWidth: .infinity, minHeight: 70, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(t.control.color.opacity(0.4)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(on ? t.text.color : t.border.color, lineWidth: on ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(cap.name), \(CapabilityList.label(st))")
    }

    @ViewBuilder private func detail(_ cap: Capability?, snap: SystemSnapshot, emu: Bool) -> some View {
        if let cap {
            let (st, why) = cap.status(in: snap)
            VStack(alignment: .leading, spacing: 10) {
                Text("\(cap.layer.uppercased()) · RUNS IN \(cap.runsIn.uppercased())").ui(10.5, .bold).tracking(0.6).foregroundStyle(t.text3.color)
                HStack(spacing: 8) {
                    Text(cap.name).ui(20, .bold).foregroundStyle(t.text.color)
                    CapabilityTag(status: st, emulator: emu)
                }
                Text(cap.what).ui(13).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
                Text("EVIDENCE").ui(10.5, .bold).tracking(0.6).foregroundStyle(t.text3.color)
                Text(why).ui(12, mono: true).foregroundStyle(t.text.color).padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(t.border.color, lineWidth: 1))
                Text("IN THE REFERENCE").ui(10.5, .bold).tracking(0.6).foregroundStyle(t.text3.color)
                Text(cap.acme).ui(12).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                Text("USE IT IN ONE ROOF").ui(10.5, .bold).tracking(0.6).foregroundStyle(t.text3.color)
                Text(cap.whereInOneRoof).ui(12.5, .semibold).foregroundStyle(t.accentText.color)
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(t.surface.color))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(t.border.color, lineWidth: 1))
        }
    }
}

/// A breadcrumb back to a place's overview from a level-3 item.
struct StudioCrumb: View {
    @Environment(\.theme) private var t
    let place: String
    let item: String
    let back: () -> Void
    var body: some View {
        HStack(spacing: 4) {
            Button(place, action: back).buttonStyle(.link).ui(12.5)
            Text("›").ui(12.5).foregroundStyle(t.text3.color)
            Text(item).ui(12.5).foregroundStyle(t.text.color)
        }
    }
}

/// Role chips: who plays a role (code, small trained model, language model) and whether it is mocked (principle 10).
struct RoleChip: View {
    @Environment(\.theme) private var t
    enum By: String { case code, smallModel = "small trained model", model = "language model" }
    let name: String
    let detail: String
    let by: By
    var mock = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).ui(12, .semibold).foregroundStyle(ink)
            Text(detail + (mock ? " · mock" : "")).ui(11).foregroundStyle(ink.opacity(0.85)).lineLimit(1)
        }
        .padding(.horizontal, 9).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(fill))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(mock ? ink.opacity(0.5) : .clear, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
    }

    private var fill: Color {
        switch by {
        case .code: return t.control.color
        case .smallModel: return t.diffAddFill.color
        case .model: return t.sticker(Pastel.named("lavender") ?? Pastel.all[7]).fill.color
        }
    }
    private var ink: Color {
        switch by {
        case .code: return t.text.color
        case .smallModel: return t.diffAddText.color
        case .model: return t.sticker(Pastel.named("lavender") ?? Pastel.all[7]).ink.color
        }
    }

    static func by(_ s: String) -> By {
        let k = s.lowercased()
        if k.contains("small") || k.contains("classic") || k.contains("cross") || k.contains("minilm") || k.contains("onnx") { return .smallModel }
        if k == "code" || k == "rules" || k.contains("deterministic") || k.contains("template") || k.isEmpty { return .code }
        return .model
    }
}

/// The legend over role chips.
struct RoleLegend: View {
    @Environment(\.theme) private var t
    var body: some View {
        HStack(spacing: 8) {
            Text("WHO PLAYS A ROLE").ui(10.5, .bold).tracking(0.6).foregroundStyle(t.text3.color)
            RoleChip(name: "code", detail: "exact", by: .code)
            RoleChip(name: "small trained model", detail: "cheap, local", by: .smallModel)
            RoleChip(name: "language model", detail: "phrases, judges", by: .model)
            RoleChip(name: "mock", detail: "a recorded answer", by: .code, mock: true)
        }
    }
}
