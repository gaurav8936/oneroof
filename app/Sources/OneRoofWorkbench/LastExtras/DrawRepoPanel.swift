import SwiftUI
import AppKit
import OneRoofCore

// LAB-2799 · V2 last extras · The Designer's "Draw this repo" button (batch 4 left it core-only). It sits in the
// recipe's settings (nothing selected), never in the toolbar. Pressing it runs the builder-crew loop of the template
// (`DrawRepo.recipe`: scan → draft → check, sent back while rounds are left) on a folder: the project's repository by
// default, or one the person picks. The drafter is `ImportsOnlyDrafter` unless a caller sets another (tests use
// `ScriptedDrafter`); One Roof never calls a paid agent here. The result is a proposal card (the crew's log, the
// verdict, what would change); "Apply as one undo step" puts the proposal on the canvas and opens Compare against the
// recipe as it was, so ⌘Z gives the old recipe back.

/// One run of the button: where it looked and what the crew proposed.
public struct DrawRepoRun {
    public var repo: String
    public var proposal: DrawRepo.Proposal?
    public var refusal: String?
    public var applied = false
}

public extension WorkbenchModel {
    /// The folder the button reads: the one the person picked, else the project's repository.
    var drawRepoFolder: String? { drawRepoPick ?? projectPath.map(DrawRepo.repoRoot(near:)) }

    /// Runs the crew on `repo` (default `drawRepoFolder`) and keeps the proposal for the card. Nothing on the canvas
    /// changes until `applyDrawnRepo()`.
    @discardableResult
    func drawThisRepo(repo: String? = nil) -> DrawRepo.Proposal? {
        guard let folder = repo ?? drawRepoFolder else {
            drawn = DrawRepoRun(repo: "", proposal: nil, refusal: "Save the recipe in a project first, or pick a folder to read.")
            return nil
        }
        do {
            let p = try portTypes.run {
                try DrawRepo.propose(repo: folder, current: graph, drafter: drawRepoDrafter, rounds: 2, context: checkContext)
            }
            drawn = DrawRepoRun(repo: folder, proposal: p)
            announce("Draw this repo: \(p.verdict.rawValue) after \(p.rounds) round\(p.rounds == 1 ? "" : "s"), \(p.diff.summary)")
            return p
        } catch {
            let why = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            drawn = DrawRepoRun(repo: folder, proposal: nil, refusal: why)
            announce(why)
            return nil
        }
    }

    /// Puts the proposal on the canvas as one undo step and compares it with the recipe as it was.
    func applyDrawnRepo() {
        guard var run = drawn, let p = run.proposal, !run.applied else { return }
        let before = graph
        editor.replace(with: p.graph, name: "Draw this repo")
        run.applied = true
        drawn = run
        compare(with: before, label: "before Draw this repo")
    }

    func dismissDrawnRepo() { drawn = nil }
}

/// The box in the recipe's settings.
struct DrawRepoBox: View {
    @Bindable var model: WorkbenchModel
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        InspectorBox(title: "Draw this repo") {
            Text(DrawRepo.templateLine.prefix(1).uppercased() + DrawRepo.templateLine.dropFirst() + ". Nothing changes on the canvas until you apply it.")
                .wbFont(12).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Text(model.drawRepoFolder.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "no folder yet")
                    .wbFont(11.5, mono: true).foregroundStyle(t.text.color).lineLimit(1).truncationMode(.middle)
                Spacer()
                SmallButton(title: "Choose…", interactive: interactive) { choose() }
            }
            SmallButton(title: "Draw this repo", primary: true, interactive: interactive) { model.drawThisRepo() }
                .accessibilityIdentifier("designer.drawRepo")
            if let run = model.drawn { result(run) }
        }
    }

    @ViewBuilder private func result(_ run: DrawRepoRun) -> some View {
        if let why = run.refusal {
            Text(why).wbFont(12).foregroundStyle(t.needsText.color).fixedSize(horizontal: false, vertical: true)
        } else if let p = run.proposal {
            HStack(spacing: 6) {
                PillChip(text: p.verdict == .pass ? "PASS" : "FAIL", mono: true)
                Text("\(p.rounds) round\(p.rounds == 1 ? "" : "s") · \(p.scan.found.count) definition\(p.scan.found.count == 1 ? "" : "s")")
                    .wbFont(12, .semibold).foregroundStyle(t.text.color)
            }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(p.log.enumerated()), id: \.offset) { _, l in
                    Text(l).wbFont(11, mono: true).foregroundStyle(t.text2.color).lineLimit(2)
                }
            }
            Text(p.diff.summary).wbFont(12).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
            if !p.problems.isEmpty {
                Text("Left for you: " + p.problems.prefix(3).map { "\($0.check) \($0.message)" }.joined(separator: " · "))
                    .wbFont(11.5).foregroundStyle(t.needsText.color).lineLimit(4)
            }
            if run.applied {
                Text("Applied: Compare shows it against the recipe as it was; ⌘Z undoes it.").wbFont(11.5).foregroundStyle(t.diffAddText.color)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 6) {
                    SmallButton(title: "Apply as one undo step", primary: true, interactive: interactive) { model.applyDrawnRepo() }
                    SmallButton(title: "Dismiss", interactive: interactive) { model.dismissDrawnRepo() }
                }
            }
        }
    }

    private func choose() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = false
        p.message = "The folder to draw: a lab plug-in, a Python state graph or a crew"
        if p.runModal() == .OK, let u = p.url { model.drawRepoPick = u.path }
    }
}
