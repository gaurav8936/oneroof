import SwiftUI
import AppKit
import OneRoofCore

// LAB-2558 · Trials T1a · the Trials place's shell (design 08_trials § 2, screens 01, 06, 07): the header (Trials,
// Check | Build, the ten tabs, greyed with "comes in T<n>" where a later phase brings them), the one sentence on every
// page ("Exams test parts · Trials test the whole · Rehearse runs one recipe", each phrase a link to its place), and the
// tab's page. Colours come from the theme tokens only; glyphs from the app's list (→ ▸ ✓ ✕ ●) and SF Symbols.

public struct TrialsPlaceView: View {
    @Bindable var model: TrialsPlaceModel
    let theme: ThemeName
    var snapshot = false
    let trailing: AnyView?

    public init(model: TrialsPlaceModel, theme: ThemeName = .daylight, trailing: AnyView? = nil) {
        self.model = model; self.theme = theme; self.trailing = trailing
    }
    init(model: TrialsPlaceModel, theme: ThemeName, snapshot: Bool, trailing: AnyView? = nil) {
        self.model = model; self.theme = theme; self.snapshot = snapshot; self.trailing = trailing
    }

    public var body: some View {
        let t = theme.tokens
        VStack(spacing: 0) {
            TrialsHeader(model: model, interactive: !snapshot, trailing: trailing)
            TrialsSentence(model: model, interactive: !snapshot)
            Group {
                switch model.tab {
                case .overview: TrialsOverviewPage(model: model, snapshot: snapshot)
                case .runs:
                    if model.replay != nil { FailureReplayPage(model: model, snapshot: snapshot) } else { TrialsRunsPage(model: model, snapshot: snapshot) }
                case .cast:
                    if let c = model.castPageModel { CastPage(model: c, snapshot: snapshot) } else { TrialsComingPage(tab: model.tab) }
                case .rig: RigWorkbenchPage(trials: model, snapshot: snapshot)
                case .efficacy: EfficacyPage(model: model, snapshot: snapshot)
                case .coverage: CoveragePage(model: model, snapshot: snapshot)
                case .impact:   // Trials T4b
                    if let m = model.impactPageModel { ImpactPage(model: m, snapshot: snapshot) } else { TrialsComingPage(tab: model.tab) }
                case .suites:
                    if let s = model.suitesPageModel { SuitesPage(model: s, snapshot: snapshot) } else { TrialsComingPage(tab: model.tab) }
                case .faults: FaultsWorkbenchPage(trials: model, snapshot: snapshot)
                case .plans, .results:   // ONR-89 · QA › Run
                    if let q = model.qaRun { QARunPage(model: q, tab: model.tab, snapshot: snapshot) } else { TrialsComingPage(tab: model.tab) }
                case .scenarios:   // Trials T2e
                    if let s = model.scenariosPageModel { ScenarioWorkbenchPage(model: s, snapshot: snapshot) } else { TrialsComingPage(tab: model.tab) }
                default: TrialsComingPage(tab: model.tab)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(t.window.color)
        .environment(\.wbTheme, t)
        .environment(\.colorScheme, t.isDark ? .dark : .light)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("QA, \(model.mode.title), \(model.tab.title)")
    }
}

/// The place header: name, Check | Build, the ten tabs, then the host's Designing / Running on.
struct TrialsHeader: View {
    @Bindable var model: TrialsPlaceModel
    var interactive = true
    let trailing: AnyView?
    @Environment(\.wbTheme) private var t

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Text("QA").wbFont(17, .semibold).foregroundStyle(t.text.color)
                ModeSwitch(mode: $model.mode, interactive: interactive, modes: [.check, .build, .run])   // ONR-89: + Run
                Spacer()
                Text(model.mode == .run ? "⌘1 Check · ⌘2 Build · ⌘3 Run · a run starts a new session" : "⌘1 Check · ⌘2 Build · ⌘3 Run · Run all from the Overview").wbFont(11.5).foregroundStyle(t.text3.color)
            }
            HStack(spacing: 20) {
                // ONR-89: Run has its own tabs (Plans · Results); Check and Build keep theirs.
                ForEach(TrialsTab.allCases.filter { model.mode == .run ? $0.mode == .run : $0.mode != .run }) { tab in tabButton(tab) }
                Spacer(minLength: 12)
                if let trailing { trailing }
            }
        }
        .padding(.horizontal, 24).padding(.top, 12)
        .background(t.window.color)
        .overlay(alignment: .bottom) { Rectangle().fill(t.separator.color).frame(height: 1) }
    }

    @ViewBuilder private func tabButton(_ tab: TrialsTab) -> some View {
        let on = model.tab == tab
        let label = VStack(spacing: 6) {
            HStack(spacing: 4) {
                Text(tab.title).wbFont(13, on ? .semibold : .regular)
                    .foregroundStyle((on ? t.text : tab.comes == nil ? t.text2 : t.text3).color)
                if let c = tab.comes { Text(c).wbFont(9.5, .semibold, mono: true).foregroundStyle(t.text3.color) }
            }
            Rectangle().fill(on ? t.text.color : .clear).frame(height: 2)
        }.fixedSize()
        if interactive {
            Button { model.tab = tab } label: { label }.buttonStyle(.plain)
                .help(tab.comes.map { "\(tab.title) comes in Trials \($0)" } ?? tab.title)
                .accessibilityLabel(tab.comes.map { "\(tab.title), comes in Trials \($0)" } ?? tab.title)
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("trials.tab.\(tab.rawValue)")
        } else { label }
    }
}

/// The one sentence on every Trials page, each phrase a link to its place (§ 2.2).
struct TrialsSentence: View {
    let model: TrialsPlaceModel
    var interactive = true
    @Environment(\.wbTheme) private var t

    static let phrases: [(text: String, place: String)] = [("Exams test parts", "evals"), ("QA tests the whole", "trials"), ("Rehearse runs one recipe", "factory")]
    static var text: String { phrases.map(\.text).joined(separator: " · ") }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(Self.phrases.enumerated()), id: \.offset) { i, p in
                if i > 0 { Text("·").wbFont(12).foregroundStyle(t.text3.color) }
                let label = Text(p.text).wbFont(12, .medium).foregroundStyle(t.accentText.color)
                if interactive {
                    Button {
                        if p.place == "trials" { model.tab = .overview } else { model.onPlace?(p.place) }
                    } label: { label }.buttonStyle(.plain)
                        .accessibilityIdentifier("trials.sentence.\(p.place)")
                } else { label }
            }
            Spacer()
        }
        .padding(.horizontal, 24).frame(height: 30)
        .background(t.canvas.color)
        .overlay(alignment: .bottom) { Rectangle().fill(t.separator.color).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Self.text)
    }
}

/// A tab a later phase brings: what it will answer, and which phase.
struct TrialsComingPage: View {
    let tab: TrialsTab
    @Environment(\.wbTheme) private var t
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("TRIALS · \(tab.title.uppercased())").wbFont(11, .bold).foregroundStyle(t.text2.color)
            Text("\(tab.title) comes in Trials \(tab.comes ?? "")").wbFont(22, .semibold).foregroundStyle(t.text.color)
            Text(tab.answers).wbFont(13).foregroundStyle(t.text2.color).frame(maxWidth: 640, alignment: .leading)
            Text("Overview, Runs, Cast and Suites work now, from the stored runs (`roof trials run` stores one; `roof trials runs` lists them).")
                .wbFont(12).foregroundStyle(t.text3.color)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: Shared pieces

struct TrialsCard<Content: View>: View {
    var title: String?
    var trailing: String?
    @ViewBuilder var content: Content
    @Environment(\.wbTheme) private var t
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                HStack {
                    Text(title).wbFont(11, .bold).foregroundStyle(t.text2.color)
                    Spacer()
                    if let trailing { Text(trailing).wbFont(11.5, .semibold).foregroundStyle(t.text2.color) }
                }
            }
            content
        }
        .padding(14)
        .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
    }
}

/// A small pill: pass (green), fail (red), changed / coming (amber), neutral.
struct TrialsPill: View {
    enum Kind { case pass, fail, amber, neutral }
    let text: String
    let kind: Kind
    @Environment(\.wbTheme) private var t
    var body: some View {
        let (fill, ink): (RGB, RGB) = {
            switch kind {
            case .pass: return (t.diffAddFill, t.diffAddText)
            case .fail: return (t.diffDelFill, t.diffDelText)
            case .amber: return (t.mockFill, t.mockInk)
            case .neutral: return (t.control, t.text2)
            }
        }()
        Text(text).wbFont(11, .semibold).foregroundStyle(ink.color)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(fill.color, in: Capsule())
            .fixedSize()
    }
}

struct TrialsButton: View {
    let title: String
    var primary = false
    var enabled = true
    var interactive = true
    let action: () -> Void
    @Environment(\.wbTheme) private var t
    var body: some View {
        let label = Text(title).wbFont(12.5, .semibold)
            .foregroundStyle((primary ? t.onAccent : enabled ? t.text : t.text3).color)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background((primary ? t.accent : t.window).color.opacity(enabled ? 1 : 0.5), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(primary ? Color.clear : t.separatorStrong.color, lineWidth: 1))
            .fixedSize()
        if interactive { Button(action: action) { label }.buttonStyle(.plain).disabled(!enabled).accessibilityLabel(title) } else { label }
    }
}

/// The map card's canvas: a still picture in snapshots, the live canvas in the app, with −/+ / Fit / 100% overlay.
struct TrialsCanvas: View {
    let model: WorkbenchModel
    var snapshot: Bool
    var id: String = "trials.map"
    var body: some View {
        Group {
            if snapshot { WorkbenchCanvas(model: model, interactive: false) } else { CanvasHost(model: model, id: id) }
        }
        .overlay(alignment: .topTrailing) {
            ZoomControls(model: model, id: id, style: .overlay, interactive: !snapshot)
        }
    }
}

extension TrialsPlaceModel {
    /// "decision refuse, expected route" → (got "decision refuse", expected "decision route").
    static func gotExpected(_ f: ScenarioFinding?) -> (got: String, expected: String) {
        guard let f else { return ("", "") }
        if let r = f.message.range(of: ", expected ") {
            let got = String(f.message[..<r.lowerBound])
            let want = String(f.message[r.upperBound...])
            let key = got.split(separator: " ").first.map(String.init) ?? f.id
            return (got, want.hasPrefix(key) ? want : "\(key) \(want)")
        }
        return (f.message, f.ok ? "" : "held")
    }

    /// The tile label: the scenario's code, else its sample id, else the id.
    static func tileLabel(_ s: StoredScenario) -> String {
        if let c = s.code { return c }
        return String(s.id.prefix(while: { $0 != "-" }))
    }
}
