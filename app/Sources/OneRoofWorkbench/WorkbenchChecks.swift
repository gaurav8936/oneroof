import SwiftUI
import OneRoofCore

// LAB-2520 · LAB-2606 · V2 F2 · The workbench's checks: after each edit the canvas checks run on a 30 ms debounce off
// the main actor (§ 16) and publish to `problems`; the run bar, the block and wire badges and the Problems rotor read
// them through `CanvasProblemsSource`. Fixes go through the editor, so each one (and "Fix all safe") is one undo step.

extension WorkbenchModel {
    /// The debounce before checks run after an edit (§ 16).
    static let checkDebounce: UInt64 = 30_000_000

    /// Use a project's context (registry, team, controls …) and check now.
    public func useChecks(_ ctx: CheckContext) {
        checkContext = ctx
        checkGeneration += 1
        checkTask?.cancel()
        publish(CanvasChecks.run(graph, ctx, checks: checks), announce: false)
    }

    /// Runs the checks off the main actor after the debounce; a newer edit cancels an older run.
    func scheduleChecks() {
        checkTask?.cancel()
        checkGeneration += 1
        let generation = checkGeneration, g = graph, ctx = checkContext, list = checks
        checkTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.checkDebounce)
            if Task.isCancelled { return }
            let found = await Task.detached(priority: .userInitiated) { CanvasChecks.run(g, ctx, checks: list) }.value
            await MainActor.run { [weak self] in
                guard let self, self.checkGeneration == generation else { return }
                self.publish(found, announce: true)
            }
        }
    }

    /// Check now, on the calling thread (tests, a headless harness, "Check" in the run bar); new problems are announced.
    public func checkNow(announce: Bool = true) {
        checkTask?.cancel()
        checkGeneration += 1
        publish(CanvasChecks.run(graph, checkContext, checks: checks), announce: announce)
    }

    /// The safe fixes "Fix all safe" would apply now, and what they change in the file.
    public var safeFixPreview: FixPreview? {
        let (next, applied) = CanvasFixes.allSafe(graph, checkContext, checks: checks)
        guard !applied.isEmpty else { return nil }
        return CanvasFixes.preview(from: graph, to: next, titles: applied.map(\.title), original: nil)
    }

    public var safeFixCount: Int { problems.flatMap(\.fixes).filter { $0.safe && $0.isGraphFix }.count }

    /// Applies one fix (one undo step) and re-checks.
    public func apply(_ fix: Fix) {
        do { try editor.apply(fix); message = nil } catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
        checkNow()
    }

    /// "Fix all safe": every safe fix as ONE undo step, then re-check.
    public func fixAllSafe() {
        do { _ = try editor.applyAllSafe(checkContext, checks: checks); message = nil } catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
        checkNow()
    }

    /// The wire's stroke when a check fails on it (§ 6.1 "refused": solid red).
    func refused(_ w: WireID) -> Bool { severity(ofWire: w) == .error }

    /// LAB-2671: the warning on one port (C7's "never read" and any other check that points at a port), for the port's
    /// amber glyph. An error on the port is drawn by its block's red state instead.
    public func portWarning(_ block: BlockID, _ port: String) -> CanvasProblem? {
        problems.first { $0.severity == .warning && $0.at.contains(.port(block, port)) }
    }

    /// The run bar's colour: problems red, warnings amber, else ready blue.
    func runBarColour(_ t: ThemeTokens) -> RGB {
        problems.contains { $0.severity == .error } ? t.runBarProblems : problems.isEmpty ? t.runBarReady : t.runBarWarnings
    }
}

/// The run bar's problems list (a popover from the count): each problem, where it is, and its fixes.
struct ProblemsList: View {
    @Bindable var model: WorkbenchModel
    @Environment(\.wbTheme) private var t

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("PROBLEMS").wbFont(11, .bold).foregroundStyle(t.text2.color)
                Spacer()
                if model.safeFixCount > 0 {
                    Button("Fix all safe") { model.fixAllSafe() }.accessibilityIdentifier("runbar.fixAllSafe")
                }
            }
            if model.problems.isEmpty { Text("No problems.").wbFont(12.5).foregroundStyle(t.text2.color) }
            ForEach(model.problems) { p in
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(p.check) · \(p.message)").wbFont(12.5, p.severity == .error ? .semibold : .regular)
                        .foregroundStyle((p.severity == .error ? t.needsText : t.text).color)
                    HStack(spacing: 8) {
                        ForEach(p.fixes.filter { $0.isGraphFix }) { f in
                            Button(f.title) { model.apply(f) }.wbFont(11.5)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("problem.\(p.id)")
            }
        }
        .padding(14).frame(width: 420, alignment: .leading)
    }
}
