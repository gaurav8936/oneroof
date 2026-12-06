import SwiftUI
import Observation
import OneRoofCore

// LAB-2649 · V2 F9 batch 1 · The run replay overlay: any finished Factory run of the open recipe, lit on the Designer
// step by step from its run record (gap analysis § 5, V1 screen 02-3 "Factory › Runs › one run"). It is F4's Rehearse
// overlay fed a `Rehearsal` built from the record (`RunReplay.rehearsal`, OneRoofCore), the way T1's Failure replayed
// feeds it a stored scenario run: `RehearseOverlayModel.load(_:)` draws the lit path, the fired wires with their chips,
// the token, the inspector's step list and the summary card; this file adds the header (the runs as chips, ◀ Step ▶)
// and the run bar. While it is on, `model.rehearse` is the overlay and `model.runReplay` says it is a replay.

@Observable
public final class RunReplayModel {
    /// Finished runs of this recipe, newest first.
    public private(set) var runs: [FactoryRun]
    public private(set) var selected: String?
    public private(set) var replay: Rehearsal?
    public private(set) var message: String?
    @ObservationIgnored public let overlay: RehearseOverlayModel
    @ObservationIgnored weak var workbench: WorkbenchModel?

    init(runs: [FactoryRun], overlay: RehearseOverlayModel) { self.runs = runs; self.overlay = overlay }

    public var current: FactoryRun? { runs.first { $0.id == selected } }

    /// Replays one run from its first step.
    public func pick(_ id: String) {
        guard let run = runs.first(where: { $0.id == id }), let wb = workbench else { return }
        do {
            let r = try RunReplay.rehearsal(run, graph: wb.graph, project: wb.projectPath ?? "")
            selected = id; replay = r; message = nil
            overlay.load(r)
            wb.announce("Replaying \(r.chip): \(r.steps.count) steps.")
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            wb.announce(message ?? "")
        }
    }

    public var cursor: Int { overlay.cursor }
    public func stepForward() { overlay.stepForward() }
    public func stepBack() { overlay.stepBack() }
    public func toEnd() { overlay.toEnd() }
    public func move(to i: Int) { overlay.move(to: i) }
}

public extension WorkbenchModel {
    /// True while a finished run is replayed on this canvas.
    var isReplayingRun: Bool { runReplay != nil && rehearse != nil && rehearse === runReplay?.overlay }

    /// Turns the run replay on with the recipe's finished runs (newest first) and stands on the first step of `pick`
    /// (default the newest). Rehearse and In flight stop first. Nil, with the reason in the help line, when the recipe
    /// has no finished run to replay.
    @discardableResult
    func startRunReplay(runs all: [FactoryRun], pick key: String? = nil) -> RunReplayModel? {
        let recipe = graph.settings["recipe"]?.string ?? title
        let runs = RunReplay.replayable(all, recipe: recipe)
        if isInFlight { stopInFlight() }
        if isRehearsing { stopRehearse() }
        guard !runs.isEmpty else {
            message = "\(recipe) has no finished run to replay yet: a run's path lights here once it has passed, failed or stopped"
            messageIsWarning = true
            announce(message ?? "")
            return nil
        }
        let project = SystemProject(root: projectPath ?? "", system: .object(["name": .string("run record")]), files: [:])
        let overlay = RehearseOverlayModel(session: RehearseSession(project: project, recipe: recipe, recipeFile: "", graph: graph, blockers: [], all: []))
        overlay.workbench = self
        let m = RunReplayModel(runs: runs, overlay: overlay)
        m.workbench = self
        rehearse = overlay
        runReplay = m
        m.pick(key ?? runs[0].id)
        return m
    }

    /// Back to designing.
    func stopRunReplay() {
        guard runReplay != nil else { return }
        runReplay = nil
        if rehearse != nil { stopRehearse() }
    }
}

// MARK: Views (each draws nothing unless a run is replayed)

/// REPLAY · the recipe's finished runs as chips · ◀ Step · Step ▶ · To the end.
struct RunReplayHeader: View {
    @Bindable var model: WorkbenchModel
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        if let m = model.runReplay, model.isReplayingRun {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("REPLAY").wbFont(10, .bold).foregroundStyle(t.accentText.color)
                        .padding(.horizontal, 6).padding(.vertical, 2).background(t.selection.color, in: RoundedRectangle(cornerRadius: 4))
                    Text(line(m)).wbFont(12).foregroundStyle(t.text2.color).lineLimit(1)
                    Spacer(minLength: 8)
                    control("◀ Step", enabled: m.cursor > 0) { m.stepBack() }
                        .accessibilityIdentifier("replay.stepBack")
                    control("Step ▶", enabled: !(model.rehearse?.atEnd ?? true)) { m.stepForward() }
                        .accessibilityIdentifier("replay.stepForward")
                    control("To the end", enabled: !(model.rehearse?.atEnd ?? true)) { m.toEnd() }
                        .accessibilityIdentifier("replay.toEnd")
                }
                RehearseFlow(spacing: 6) {
                    Text("RUN").wbFont(10.5, .bold).foregroundStyle(t.text2.color).padding(.trailing, 2)
                    ForEach(m.runs, id: \.id) { r in chip(r, m) }
                }
                if let msg = m.message { Text(msg).wbFont(12).foregroundStyle(t.needsText.color) }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(t.canvas.color)
            .overlay(alignment: .bottom) { Divider() }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Run replay: runs and steps")
        }
    }

    func line(_ m: RunReplayModel) -> String {
        guard let r = m.current else { return "pick a run" }
        let mins = Int(((r.finishedAt ?? r.startedAt).timeIntervalSince(r.startedAt) / 60).rounded())
        return "\(r.recipeName) · from the run record · \(mins) min" + (r.dollars.map { " · $" + String(format: "%.2f", $0) } ?? "") + " · nothing is re-run"
    }

    private func chip(_ r: FactoryRun, _ m: RunReplayModel) -> some View {
        let on = m.selected == r.id
        let bad = r.status != .passed
        let label = Text(RunReplay.chip(r)).wbFont(12, .medium, mono: true)
            .foregroundStyle((on ? t.canvas : bad ? t.needsText : t.text).color)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background((on ? t.text : t.canvas).color, in: Capsule())
            .overlay(Capsule().stroke((bad ? t.needsText : t.separatorStrong).color, lineWidth: 1))
        return Group {
            if interactive { Button { m.pick(r.id) } label: { label }.buttonStyle(.plain) } else { label }
        }
        .accessibilityLabel("Run \(RunReplay.chip(r))")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("replay.run.\(r.id)")
    }

    private func control(_ s: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(s).wbFont(12.5, .medium).foregroundStyle((enabled ? t.text : t.text3).color)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(t.control.color, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separator.color, lineWidth: 1))
        }
        .buttonStyle(.plain).disabled(!enabled || !interactive)
        .accessibilityLabel(s)
    }
}

/// Replaying · run k of N · step i of M · what the step was; Back to designing.
struct RunReplayRunBar: View {
    @Bindable var model: WorkbenchModel
    @Bindable var replay: RunReplayModel
    @Environment(\.wbTheme) private var t

    var body: some View {
        HStack(spacing: 14) {
            Text("● Replaying").wbFont(12.5, .bold)
            Text(line).wbFont(12.5).lineLimit(1).accessibilityIdentifier("replay.line")
            Spacer()
            Button("Back to designing") { model.stopRunReplay() }.accessibilityIdentifier("replay.back")
        }
        .buttonStyle(.plain)
        .foregroundStyle(t.runBarInk.color)
        .padding(.horizontal, 16).frame(height: 44)
        .background(((replay.current?.status ?? .passed) == .passed ? t.runBarRunning : t.runBarProblems).color)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("replay.runBar")
    }

    var line: String {
        guard let r = replay.replay, let run = replay.current else { return replay.message ?? "pick a run" }
        let k = (replay.runs.firstIndex { $0.id == run.id }).map { "\($0 + 1) of \(replay.runs.count)" } ?? ""
        var s = "run \(r.chip) · \(k) · step \(replay.cursor + 1) of \(r.steps.count)"
        if let c = model.rehearse?.current {
            s += " · \(c.name)"
            if let res = c.result { s += " → \(res)" }
            if c.diverges { s += " · where it went wrong" }
        }
        return s
    }
}
