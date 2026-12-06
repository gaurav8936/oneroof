import SwiftUI
import Observation
import OneRoofCore

// LAB-2719 · LAB-2567 · Trials T4c (old H6b, on-save runs) · `ImpactPanel` in the run bar of every Build place while a
// change is pending (design 08_trials § 5.11, § 18): "3 scenarios change: 1 better, 2 worse". It waits 1 s after the
// last edit (debounced), and the next edit cancels a preview still running. Places hand it their pending files:
// Factory (the recipe as it would be saved), Intake (F5's touched contract files and the gate), Agents (the agent and
// the recipes a model pick touched). Evals, Train and Ship save as they go, so theirs is what changed since the last
// commit. No place model changes: the panel lives in the run bar's host view (`ImpactPanelHost`), and a save (dirty →
// clean) clears it.

@Observable
public final class ImpactPanelModel {
    public enum State: Equatable {
        case idle
        case waiting
        case working
        case ready
        case failed(String)
    }

    public let projectRoot: String
    public let place: String
    public private(set) var state: State = .idle
    public private(set) var preview: ImpactPreview?
    /// Seconds from the last edit to the panel's line (debounce included).
    public private(set) var lastSeconds: Double?
    /// The base: the saved files (a place with unsaved edits) or the last commit (places that save as they go).
    public let base: ImpactBase
    /// With `.head`: the folders the place owns (only their changes count).
    public let scope: [String]
    @ObservationIgnored public var debounce: TimeInterval = 1.0
    @ObservationIgnored public var revert: (() -> Void)?
    @ObservationIgnored let storeBase: String
    @ObservationIgnored var generation = 0
    @ObservationIgnored var saved: SystemProject?
    @ObservationIgnored var savedAt: Date?

    public init(projectRoot: String, place: String, base: ImpactBase = .saved, scope: [String] = [], storeBase: String = RunStore.defaultBase) {
        self.projectRoot = projectRoot; self.place = place; self.base = base; self.scope = scope; self.storeBase = storeBase
    }

    /// An edit happened: wait `debounce`, then work out the impact of `pending` (the next edit cancels this one).
    public func edited(_ pending: [String: JSONValue]) {
        generation += 1
        let gen = generation, t0 = Date()
        if pending.isEmpty && base == .saved { clear(); return }
        state = .waiting
        DispatchQueue.main.asyncAfter(deadline: .now() + debounce) { [weak self] in
            guard let self, gen == self.generation else { return }
            self.start(pending, gen: gen, t0: t0, sync: false)
        }
    }

    /// Work it out now, on this thread (tests and snapshots).
    public func previewNow(_ pending: [String: JSONValue]) {
        generation += 1
        start(pending, gen: generation, t0: Date(), sync: true)
    }

    /// Saved (or reverted): nothing is pending any more.
    public func clear() {
        generation += 1
        state = .idle; preview = nil; lastSeconds = nil
        ImpactHandOffs.clear(projectRoot, place: place)
    }

    func start(_ pending: [String: JSONValue], gen: Int, t0: Date, sync: Bool) {
        state = .working
        let root = projectRoot, base = self.base, storeBase = self.storeBase, scope = self.scope
        let work = { [weak self] () -> Result<ImpactPreview?, Error> in
            Result {
                let p = try SystemProject.load(root)
                return ImpactPlanner(store: RunStore(project: p, base: storeBase))
                    .preview(saved: p, pending: pending, since: base, scope: scope, cancelled: { self.map { $0.generation != gen } ?? true })
            }
        }
        let done = { [weak self] (r: Result<ImpactPreview?, Error>) in
            guard let self, gen == self.generation else { return }
            switch r {
            case .success(let p?):
                self.preview = p
                self.lastSeconds = Date().timeIntervalSince(t0)
                self.state = p.diff.isEmpty ? .idle : .ready
                if !p.diff.isEmpty { ImpactHandOffs.set(ImpactHandOff(projectRoot: self.projectRoot, place: self.place, pending: pending, revert: self.revert)) }
            case .success(nil): break   // cancelled by a newer edit
            case .failure(let e): self.state = .failed((e as? LocalizedError)?.errorDescription ?? "\(e)")
            }
        }
        if sync { done(work()); return }
        DispatchQueue.global(qos: .userInitiated).async { let r = work(); DispatchQueue.main.async { done(r) } }
    }

    /// Shown at all: something is pending (or being worked out).
    public var visible: Bool { state != .idle }

    /// The panel's line: "3 scenarios change: 1 better, 2 worse".
    public var line: String {
        switch state {
        case .idle: return ""
        case .waiting: return "a change is pending: working out what it does in a moment"
        case .working: return preview.map { "re-running… (was: \($0.line))" } ?? "re-running the scenarios this change crosses, all-mock…"
        case .failed(let m): return "could not work out the impact: \(m)"
        case .ready: return preview?.line ?? ""
        }
    }

    /// Small print: what was re-run, how long it took, and the honest reading when it says "can't tell".
    public var detail: String {
        guard state == .ready, let p = preview else { return "" }
        if p.rows.isEmpty { return p.diff.headline }
        var s = "\(p.selected.count) of \(p.total) cross it · \(String(format: "%.1f", lastSeconds ?? p.seconds)) s"
        if !p.net.canTell { s += " · can't tell from \(p.net.scenarios) yet" }
        return s
    }

    public enum Tone { case calm, changed, worse, better }
    public var tone: Tone {
        guard let p = preview, state == .ready else { return .calm }
        if p.count(.worse) > 0 { return .worse }
        if p.count(.changed) > 0 { return .changed }
        if p.count(.better) > 0 { return .better }
        return .calm
    }
}

/// The strip above a place's run bar.
public struct ImpactPanelStrip: View {
    @Bindable var model: ImpactPanelModel
    var interactive = true
    @Environment(\.wbTheme) private var t

    public init(model: ImpactPanelModel, interactive: Bool = true) { self.model = model; self.interactive = interactive }

    public var body: some View {
        if model.visible {
            let ink: RGB = {
                switch model.tone { case .worse: return t.diffDelText; case .changed: return t.mockInk; case .better: return t.diffAddText; case .calm: return t.text2 }
            }()
            HStack(spacing: 10) {
                Text("● IMPACT").wbFont(10.5, .bold).foregroundStyle(ink.color)
                Text(model.line).wbFont(12.5, .semibold).foregroundStyle(t.text.color).lineLimit(1)
                    .accessibilityIdentifier("impact.panel.line")
                if !model.detail.isEmpty { Text(model.detail).wbFont(11.5).foregroundStyle(t.text2.color).lineLimit(1).truncationMode(.tail) }
                Spacer(minLength: 8)
                if let p = model.preview, model.state == .ready {
                    ForEach([ImpactVerdict.worse, .better, .changed], id: \.self) { v in
                        let n = p.count(v)
                        if n > 0 { TrialsPill(text: "\(n) \(v.rawValue)", kind: ImpactPage.kind(v)) }
                    }
                }
                let label = Text("See the impact →").wbFont(12, .semibold).foregroundStyle(t.accentText.color)
                if interactive {
                    Button { ImpactHandOffs.openImpact?(model.projectRoot) } label: { label }.buttonStyle(.plain)
                        .disabled(model.state != .ready || ImpactHandOffs.openImpact == nil)
                        .accessibilityIdentifier("impact.panel.open")
                } else { label }
            }
            .padding(.horizontal, 16).frame(height: 32)
            .background(t.canvas.color)
            .overlay(alignment: .top) { Rectangle().fill(t.separator.color).frame(height: 1) }
            .overlay(alignment: .leading) { Rectangle().fill(ink.color).frame(width: 3) }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Impact: \(model.line)")
        }
    }
}

/// Puts an `ImpactPanelStrip` over a run bar and feeds it the place's pending files. `revision` changes on every edit;
/// `dirty` false (saved) clears it. A preset panel (tests, snapshots) is used as it is.
public struct ImpactPanelHost: View {
    let projectRoot: String?
    let place: String
    let revision: Int
    let dirty: Bool
    let base: ImpactBase
    let scope: [String]
    let pending: () -> [String: JSONValue]
    var revert: (() -> Void)?
    @State private var panel: ImpactPanelModel?
    @Environment(\.impactPanelPreset) private var preset

    public init(projectRoot: String?, place: String, revision: Int, dirty: Bool, base: ImpactBase = .saved, scope: [String] = [],
                pending: @escaping () -> [String: JSONValue] = { [:] }, revert: (() -> Void)? = nil) {
        self.projectRoot = projectRoot; self.place = place; self.revision = revision; self.dirty = dirty; self.base = base; self.scope = scope
        self.pending = pending; self.revert = revert
    }

    public var body: some View {
        Group {
            if let p = preset ?? panel { ImpactPanelStrip(model: p, interactive: preset == nil) }
        }
        .onAppear { if dirty { feed() } }
        .onChange(of: revision) { _, _ in feed() }
        .onChange(of: dirty) { _, d in if !d { panel?.clear() } else { feed() } }
    }

    private func feed() {
        guard preset == nil, let root = projectRoot else { return }
        if panel == nil || panel?.projectRoot != root { panel = ImpactPanelModel(projectRoot: root, place: place, base: base, scope: scope) }
        panel?.revert = revert
        guard dirty || base == .head else { panel?.clear(); return }
        panel?.edited(pending())
    }
}

private struct ImpactPanelPresetKey: EnvironmentKey { static let defaultValue: ImpactPanelModel? = nil }
public extension EnvironmentValues {
    /// A panel to show instead of the host's own (snapshots and tests set it).
    var impactPanelPreset: ImpactPanelModel? {
        get { self[ImpactPanelPresetKey.self] }
        set { self[ImpactPanelPresetKey.self] = newValue }
    }
}

// MARK: - What each place has pending

public extension WorkbenchModel {
    /// The Factory: the recipe as Save would write it, by its project-relative path (nil outside a project).
    var impactPending: [String: JSONValue] {
        guard designer, let url = definitionURL, let root = rehearseProjectRoot,
              let data = try? codec.file(from: graph, preserving: original), let v = try? ImpactSnapshot.parse(data, path: url.path) else { return [:] }
        let rootPath = URL(fileURLWithPath: root).standardizedFileURL.resolvingSymlinksInPath().path
        let p = url.standardizedFileURL.resolvingSymlinksInPath().path
        guard p.hasPrefix(rootPath + "/") else { return [:] }
        return [String(p.dropFirst(rootPath.count + 1)): v]
    }
    /// Changes on every edit (and reads the graph, so a view using it redraws).
    var impactRevision: Int { _ = graph; return editor.revision }
    var impactProjectRoot: String? { rehearseProjectRoot }
}

public extension IntakeBuildModel {
    /// Intake (F5): the touched contract files and, when the order changed, the gate file.
    var impactPending: [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        for f in board.dirty { if let v = board.files[f] { out[f] = v } }
        if gateChanged { out[InputGateStrip.file] = strip.json }
        return out
    }
    var impactRevision: Int { var h = Hasher(); h.combine(board.dirty.sorted()); for f in board.dirty.sorted() { h.combine(board.files[f]?.text) }; h.combine(gateChanged ? strip.json.text : ""); return h.finalize() }
}

public extension AgentBuilderModel {
    /// Agents: the agent file and any recipe the model pick touched.
    var impactPending: [String: JSONValue] {
        guard builder.dirty else { return [:] }
        var out: [String: JSONValue] = [builder.file: builder.agent]
        for (k, v) in builder.recipeEdits { out[k] = v }
        return out
    }
    var impactRevision: Int { var h = Hasher(); h.combine(builder.agent.text); for k in builder.recipeEdits.keys.sorted() { h.combine(builder.recipeEdits[k]?.text) }; return h.finalize() }
}
