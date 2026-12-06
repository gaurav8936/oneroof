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
// LAB-2802 (polish): the button's scan runs off the main thread, with a progress line and Cancel
// (`startDrawThisRepo`); `drawThisRepo()` stays the synchronous form for the Harness and tests.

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

    /// LAB-2802 · the button's run: the scan and the imports are read off the main thread (a progress line counts the
    /// files looked at; Cancel stops it and changes nothing), then the drafter and the checks run here, as before.
    /// `completion` is called on the main thread when the run has ended (a proposal, a refusal or a cancel).
    func startDrawThisRepo(repo: String? = nil, completion: (() -> Void)? = nil) {
        guard drawRepoScan == nil else { return }
        guard let folder = repo ?? drawRepoFolder else {
            drawn = DrawRepoRun(repo: "", proposal: nil, refusal: "Save the recipe in a project first, or pick a folder to read.")
            completion?()
            return
        }
        let token = DrawRepoScan.Token()
        drawRepoScan = DrawRepoScan(repo: folder, looked: 0, token: token)
        drawn = nil
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try DrawRepo.gather(repo: folder, progress: { n in
                DispatchQueue.main.async { if self?.drawRepoScan?.token === token { self?.drawRepoScan?.looked = n } }
            }, isCancelled: { token.isCancelled }) }
            DispatchQueue.main.async {
                guard let self else { return }
                defer { completion?() }
                guard self.drawRepoScan?.token === token else { return }
                self.drawRepoScan = nil
                if token.isCancelled {
                    self.drawn = DrawRepoRun(repo: folder, proposal: nil, refusal: DrawRepo.cancelled)
                    self.announce(DrawRepo.cancelled)
                    return
                }
                do {
                    let g = try result.get()
                    let p = try self.portTypes.run {
                        try DrawRepo.propose(gathered: g, current: self.graph, drafter: self.drawRepoDrafter, rounds: 2, context: self.checkContext)
                    }
                    self.drawn = DrawRepoRun(repo: folder, proposal: p)
                    self.announce("Draw this repo: \(p.verdict.rawValue) after \(p.rounds) round\(p.rounds == 1 ? "" : "s"), \(p.diff.summary)")
                } catch {
                    let why = (error as? LocalizedError)?.errorDescription ?? "\(error)"
                    self.drawn = DrawRepoRun(repo: folder, proposal: nil, refusal: why)
                    self.announce(why)
                }
            }
        }
    }

    /// Stops the scan; the run ends with "cancelled" and nothing on the canvas changes.
    func cancelDrawThisRepo() { drawRepoScan?.token.cancel() }
}

/// LAB-2802 · a Draw this repo scan in progress.
public struct DrawRepoScan {
    public final class Token: @unchecked Sendable {
        private let lock = NSLock()
        private var flag = false
        public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return flag }
        public func cancel() { lock.lock(); flag = true; lock.unlock() }
    }
    public var repo: String
    /// Files looked at so far (every `DrawRepo.progressEvery`).
    public var looked: Int
    public let token: Token
    public var line: String { "Reading \((repo as NSString).abbreviatingWithTildeInPath): \(looked) file\(looked == 1 ? "" : "s") looked at" + (token.isCancelled ? " · cancelling" : "") }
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
            if let scan = model.drawRepoScan {
                // LAB-2802: the scan runs off the main thread; the canvas stays live and Cancel stops it.
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(scan.line).wbFont(11.5, mono: true).foregroundStyle(t.text2.color).lineLimit(2)
                        .accessibilityIdentifier("designer.drawRepo.progress")
                }
                SmallButton(title: "Cancel", interactive: interactive) { model.cancelDrawThisRepo() }
                    .accessibilityIdentifier("designer.drawRepo.cancel")
            } else {
                SmallButton(title: "Draw this repo", primary: true, interactive: interactive) { model.startDrawThisRepo() }
                    .accessibilityIdentifier("designer.drawRepo")
            }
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
