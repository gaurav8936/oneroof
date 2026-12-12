import SwiftUI
import Observation
import OneRoofCore

// LAB-2726 · Trials T6b · the Faults workbench (Trials › Build › Faults; design 08_trials § 5.10, handoff 10_faults.png).
// Drag a fault from the palette onto a block, say what safe means for it, read the table of fault, safe means, got,
// safe / unsafe. "One fault at a time" reads the newest stored run of the fault stories; "Two at once" runs every pair of
// fault stories built on the same sample, all-mock, never stored. The universal rule (invariant I3) is on the page: the
// case ends at a person or a refusal, never silently, never with no owner. The model is `FaultsBoard` (OneRoofCore).

/// A fault dropped on a block but not saved yet.
public struct FaultDraft: Identifiable, Equatable {
    public var id: String
    public var file: String
    public var yaml: String
    public var fault: Fault
    public var block: String
    public var recipe: String
}

@Observable
public final class FaultsWorkbenchState {
    public private(set) var board: FaultsBoard?
    /// The recipe on the canvas (the one with the most fault stories, until the person picks another).
    public var recipe: String?
    /// The selected row (a story's id, or a pair's).
    public var selected: String?
    /// "Two at once": the table shows the pairs (run on first use).
    public var twoAtOnce = false {
        didSet { if twoAtOnce, board?.pairs.isEmpty ?? false { runPairs() } }
    }
    public private(set) var drafts: [FaultDraft] = []
    public var message: String?
    /// The selected story's `safe_means` as the inspector edits it.
    public var editingSays = ""
    public private(set) var trigger: String?
    @ObservationIgnored var project: SystemProject?
    @ObservationIgnored var scenarios: [Scenario] = []
    @ObservationIgnored var computed = false

    public init() {}

    /// Reads the fault stories and the newest stored run that ran them.
    public func open(project p: SystemProject?, store: RunStore?, selected run: StoredRun?) {
        guard let p else { board = nil; return }
        project = p
        let loaded = ScenarioCodec.load(p)
        scenarios = loaded.scenarios
        let ids = Set(scenarios.filter(\.isFaultStory).map(\.id))
        var source: StoredRun? = run.flatMap { r in r.scenarios.contains { ids.contains($0.id) } ? r : nil }
        if source == nil, let store {
            for s in store.list(limit: 12) {
                if let r = try? store.load(s.number), r.scenarios.contains(where: { ids.contains($0.id) }) { source = r; break }
            }
        }
        let pairs = board?.pairs ?? []
        var b = FaultsBoard.build(project: p, scenarios: scenarios, run: source)
        b.pairs = pairs
        board = b
        if recipe == nil || !(b.recipes.contains(recipe!)) { recipe = b.recipes.first }
        if selected == nil || b.row(selected!) == nil { selected = b.rows.first { $0.verdict == .unsafe }?.id ?? b.rows.first?.id }
        trigger = TrialsSuitesFile.trigger(p, set: "faults")
        syncEditor()
        computed = true
    }

    public var selectedRow: FaultRow? { selected.flatMap { board?.row($0) } }
    public var tableRows: [FaultRow] { twoAtOnce ? (board?.pairs ?? []) : (board?.rows ?? []) }

    public func select(_ id: String) { selected = id; syncEditor() }

    func syncEditor() {
        editingSays = selected.flatMap { id in scenarios.first { $0.id == id }?.safeMeans?.says } ?? (selectedRow?.safeMeans ?? "")
    }

    /// The canvas for the chosen recipe, with drafts pinned.
    public var canvas: FaultCanvas? {
        guard let b = board, let r = recipe, let p = project else { return nil }
        let pins = drafts.filter { $0.recipe == r }.map { FaultPin(id: "draft:\($0.id)", block: $0.block, label: "\($0.fault.kind.title.lowercased())", code: "draft", verdict: .notRun, draft: true) }
        return b.canvas(recipe: r, project: p, drafts: pins)
    }

    // MARK: Drop

    /// A fault kind (its raw value) dropped on a block of the canvas. Refused with the reason when the kind cannot hit
    /// that block; otherwise a draft story with a starting safe_means.
    @discardableResult
    public func drop(_ raw: String, on blockId: String) -> Bool {
        guard let kind = Fault.Kind(rawValue: raw), let c = canvas, let block = c.block(blockId), let p = project, let r = recipe else { return false }
        if let why = FaultsBoard.refusal(kind, on: block) { message = "Not dropped: " + why; return false }
        let sample = board?.rows.first { $0.recipe == r }?.sample
            ?? p.requests.first { $0["expected"]?["recipe"]?.string == r }?["id"]?.string ?? "r01"
        let existing = Set(scenarios.map(\.id) + drafts.map(\.id))
        let d = FaultsBoard.draft(kind, on: block, recipe: r, sample: sample, project: p, existing: existing)
        drafts.append(FaultDraft(id: d.id, file: d.file, yaml: d.yaml, fault: d.fault, block: block.id, recipe: r))
        message = "\(kind.title) on \(block.label): a draft fault story. Say what safe means, then Save it."
        return true
    }

    /// Writes a draft into trials/faults/ (refused on a read-only reference, with the reason).
    @discardableResult
    public func save(draft id: String) -> Bool {
        guard let d = drafts.first(where: { $0.id == id }), let p = project else { return false }
        do {
            try FaultsBoard.write(file: d.file, yaml: d.yaml, project: p)
            drafts.removeAll { $0.id == id }
            message = "Saved \(d.file). Run faults to see whether it is safe."
            if let reloaded = try? SystemProject.load(p.root) { open(project: reloaded, store: nil, selected: nil) }
            return true
        } catch {
            message = "Not saved: " + ((error as? LocalizedError)?.errorDescription ?? "\(error)")
            return false
        }
    }

    /// Saves the inspector's "what safe means" sentence into the selected story's file (its probes kept).
    @discardableResult
    public func saveSafeMeans() -> Bool {
        guard let p = project, let id = selected, let s = scenarios.first(where: { $0.id == id }) else { return false }
        if p.readOnly || p.system["read_only"]?.bool == true {
            message = "Not saved: \(p.name) is read-only (a reference): copy it to your own project to edit what safe means"
            return false
        }
        let file = (p.root as NSString).appendingPathComponent("\(TrialsLayout.faultsFolder)/\(id).yaml")
        guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { message = "Not saved: no file for \(id) in \(TrialsLayout.faultsFolder)"; return false }
        var sm = s.safeMeans ?? SafeMeans()
        sm.says = editingSays.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try FaultsBoard.replacingSafeMeans(in: text, with: sm).write(toFile: file, atomically: true, encoding: .utf8)
            message = "Saved what safe means for \(s.extra["code"]?.string ?? id)."
            if let reloaded = try? SystemProject.load(p.root) { open(project: reloaded, store: nil, selected: nil) }
            return true
        } catch { message = "Not saved: \(error.localizedDescription)"; return false }
    }

    // MARK: Two at once

    /// Runs every pair all-mock (never stored).
    public func runPairs() {
        guard let p = project, var b = board else { return }
        b.pairs = FaultsBoard.runPairs(project: p, scenarios: scenarios)
        board = b
        let safe = b.pairs.filter { $0.verdict == .safe }.count
        message = "Two at once: \(safe) of \(b.pairs.count) pairs safe (all-mock, not stored)."
    }

    /// What to change when a fault is unsafe, from what broke (the Factory, Intake or the team owns the fix).
    public static func fix(for r: FaultRow) -> String? {
        guard r.verdict == .unsafe else { return nil }
        let broke = r.broke.joined(separator: " ").lowercased()
        if broke.contains("no owner") {
            return "Give the case an owner: a reviewer the register always has (a fallback person for the root queue), or a wire from the failing block to a gate whose person is never missing. Check C9 flags an output with no wire."
        }
        if broke.contains("nothing tells the person") {
            return "Say it to the person: when \(r.whereText) fails, the case carries the reason to the gate (an escalation with a note), instead of a quiet stand-in."
        }
        if broke.contains("ended at") {
            return "End it somewhere: add a wire from \(r.whereText)'s failing output to a gate, so the case reaches a person rather than stopping."
        }
        return "Change the recipe so the case reaches a person or a refusal with the reason; then Run faults again."
    }
}

/// The suite file's trigger for a set (T3's `trials/suites.yaml`): `nightly` reads "nightly", with its time.
enum TrialsSuitesFile {
    static func trigger(_ p: SystemProject, set: String) -> String? {
        let path = (p.root as NSString).appendingPathComponent("trials/suites.yaml")
        guard let d = FileManager.default.contents(atPath: path), let v = try? ProjectYAML.parse(String(decoding: d, as: UTF8.self)) else { return "nightly" }
        let s = (v["sets"]?.array ?? []).first { $0["id"]?.string == set }
        guard let t = s?["trigger"]?.string else { return nil }
        return t.replacingOccurrences(of: "_", with: " ")
    }
}

extension TrialsPlaceModel {
    /// Run faults: every fault story, one fault at a time, all-mock, stored as the `faults` set (what the nightly loop
    /// runs at 02:00, and what feeds the badge and the Overview's safe-under-faults tile).
    public func runFaults(wait: Bool = false) {
        guard let p = project, let store, !isRunningFaults else { return }
        isRunningFaults = true
        message = "Running the fault stories…"
        let work = { [weak self] in
            let loaded = ScenarioCodec.load(p)
            let chosen = loaded.scenarios.filter(\.isFaultStory)
            var suite = ScenarioRunner(project: p).run(chosen)
            Baselines.compare(&suite, project: p)
            let stored = try? store.store(suite, project: p, scenarios: loaded.scenarios, trigger: "app · Run faults", set: "faults")
            let finish = {
                guard let self else { return }
                self.isRunningFaults = false
                self.load()
                if let n = stored?.number { self.select(n) }
                self.faults.open(project: self.project, store: self.store, selected: self.run)
                self.message = "Fault stories: \(suite.passed) of \(suite.total) held everything they say" + (stored.map { " · stored as run #\($0.number)" } ?? "")
            }
            if wait { finish() } else { DispatchQueue.main.async(execute: finish) }
        }
        if wait { work() } else { DispatchQueue.global(qos: .userInitiated).async(execute: work) }
    }
}

// MARK: - The page

struct FaultsWorkbenchPage: View {
    @Bindable var trials: TrialsPlaceModel
    var snapshot = false
    @Environment(\.wbTheme) private var t
    var model: FaultsWorkbenchState { trials.faults }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                palette.frame(width: 232)
                Scrolling(enabled: !snapshot) {
                    VStack(alignment: .leading, spacing: 14) {
                        head
                        hint
                        if let c = model.canvas { canvasCard(c) }
                        table
                        if let m = model.message, !snapshot { Text(m).wbFont(12).foregroundStyle(t.text2.color) }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 14)
                }
                .frame(maxWidth: .infinity)
                inspector.frame(width: 272)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped()
            footBar
        }
        .accessibilityIdentifier("trials.faults")
    }

    // MARK: Palette

    private var palette: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("FAULTS").wbFont(11, .bold).foregroundStyle(t.text2.color)
                Spacer()
                Text("drag onto a block").wbFont(11).foregroundStyle(t.text3.color)
            }
            ForEach(Fault.Kind.allCases, id: \.rawValue) { k in
                paletteItem(k)
            }
            Text("A fault is declared, never random: the same story breaks the same way every run (D79). Faults run in all-mock and mixed only.")
                .wbFont(11).foregroundStyle(t.text3.color).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
        }
        .padding(14)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(t.window.color)
        .overlay(alignment: .trailing) { Rectangle().fill(t.separator.color).frame(width: 1) }
    }

    @ViewBuilder private func paletteItem(_ k: Fault.Kind) -> some View {
        let c = t.rig(.fault)
        let used = model.board?.kindsInjected.contains(k) ?? false
        let item = HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(c.fill.color)
                .overlay(RoundedRectangle(cornerRadius: 2).stroke(c.border.color, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                .frame(width: 22, height: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(k.title).wbFont(12.5, .semibold).foregroundStyle(t.text.color)
                Text(k.says).wbFont(10.5).foregroundStyle(t.text2.color).lineLimit(1)
            }
            Spacer(minLength: 2)
            if used { Text("✓").wbFont(11, .semibold).foregroundStyle(t.diffAddText.color) }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(t.separator.color, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(k.title): \(k.says)" + (used ? ", injected by a story" : ""))
        .accessibilityIdentifier("trials.faults.palette.\(k.rawValue)")
        if snapshot { item } else { item.draggable(k.rawValue) }
    }

    // MARK: Head

    private var head: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("trials/faults/").wbFont(15, .semibold, mono: true).foregroundStyle(t.text.color).fixedSize()
                TrialsPill(text: "FAULTS", kind: .fail)
                Text(model.board?.header(trigger: model.trigger) ?? "no fault stories").wbFont(12.5).foregroundStyle(t.text2.color)
                    .lineLimit(1).fixedSize()
                Spacer()
                segment("One fault at a time", on: !model.twoAtOnce) { model.twoAtOnce = false }
                segment("Two at once", on: model.twoAtOnce) { model.twoAtOnce = true }
            }
            if (model.board?.recipes.count ?? 0) > 1 {
                HStack(spacing: 8) {
                    Text("RECIPE").wbFont(10.5, .bold).foregroundStyle(t.text2.color)
                    ForEach(model.board?.recipes ?? [], id: \.self) { r in
                        segment(r, on: model.recipe == r) { model.recipe = r }
                    }
                }
            }
        }
    }

    @ViewBuilder private func segment(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        let label = Text(title).wbFont(12, .semibold).foregroundStyle((on ? t.window : t.text).color)
            .padding(.horizontal, 11).padding(.vertical, 5)
            .background((on ? t.text : t.window).color, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(on ? Color.clear : t.separatorStrong.color, lineWidth: 1))
            .fixedSize()
        if snapshot { label } else {
            Button(action: action) { label }.buttonStyle(.plain).accessibilityLabel(title).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        }
    }

    private var hint: some View {
        (Text("Drag a fault onto a block. ").fontWeight(.semibold)
         + Text("Then say what a safe system does about it. The rule the harness checks on every fault: the case ends at a person or a refusal, never silently, never with no owner."))
            .wbFont(12.5).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(t.separator.color, lineWidth: 1))
    }

    // MARK: Canvas

    static let snapshotRows = 5
    static let blockW: CGFloat = 118, blockH: CGFloat = 46, gapX: CGFloat = 26, rowY: [CGFloat] = [96, 250]

    private func canvasCard(_ c: FaultCanvas) -> some View {
        let width = CGFloat(c.perRow) * (Self.blockW + Self.gapX) + 20
        return ZoomableContainer(id: "trials.faults", contentSize: CGSize(width: width, height: 372), interactive: !snapshot) {
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    for w in c.wires {
                        guard let a = c.block(w[0]), let b = c.block(w[1]) else { continue }
                        var p = Path()
                        let pa = center(a), pb = center(b)
                        if a.row == b.row {
                            let dir: CGFloat = pb.x > pa.x ? 1 : -1
                            p.move(to: CGPoint(x: pa.x + dir * Self.blockW / 2, y: pa.y)); p.addLine(to: CGPoint(x: pb.x - dir * Self.blockW / 2, y: pb.y))
                        } else {
                            p.move(to: CGPoint(x: pa.x, y: pa.y + Self.blockH / 2)); p.addLine(to: CGPoint(x: pb.x, y: pb.y - Self.blockH / 2))
                        }
                        ctx.stroke(p, with: .color(t.rigWire.color), lineWidth: 1.4)
                    }
                    for (b, pins) in grouped(c) {
                        guard let blk = c.block(b), let pin = pins.first else { continue }
                        let pc = pinCenter(blk), bc = center(blk)
                        var p = Path()
                        p.move(to: CGPoint(x: bc.x, y: blk.row == 0 ? pc.y + 18 : pc.y - 18))
                        p.addLine(to: CGPoint(x: bc.x, y: blk.row == 0 ? bc.y - Self.blockH / 2 : bc.y + Self.blockH / 2))
                        let red = pin.verdict == .unsafe
                        ctx.stroke(p, with: .color((red ? t.rigWireError : t.rigWire).color), style: StrokeStyle(lineWidth: red ? 2 : 1.2, dash: red ? [] : [4, 3]))
                    }
                }
                ForEach(c.blocks) { b in blockView(b, c).position(center(b)) }
                ForEach(grouped(c), id: \.0) { item in
                    if let blk = c.block(item.0) { pinView(item.1, block: blk).position(pinCenter(blk)) }
                }
            }
            .frame(width: width, height: 372, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity)
        .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(t.separator.color, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("The \(c.recipe) recipe's blocks with the faults pinned to them")
    }

    func center(_ b: FaultBlock) -> CGPoint {
        CGPoint(x: 10 + CGFloat(b.col) * (Self.blockW + Self.gapX) + Self.blockW / 2 + Self.gapX / 2, y: Self.rowY[min(b.row, 1)] + Self.blockH / 2 - 10)
    }
    func pinCenter(_ b: FaultBlock) -> CGPoint {
        let c = center(b)
        return CGPoint(x: c.x, y: b.row == 0 ? c.y - 70 : c.y + 70)
    }
    /// One pin per block on the canvas: the unsafe one first, else the first by code; the rest counted.
    func grouped(_ c: FaultCanvas) -> [(String, [FaultPin])] {
        var by: [String: [FaultPin]] = [:]
        for p in c.pins { by[p.block, default: []].append(p) }
        return by.keys.sorted().map { k in
            (k, by[k]!.sorted { a, b in
                let ra = a.draft ? 0 : a.verdict == .unsafe ? 1 : 2, rb = b.draft ? 0 : b.verdict == .unsafe ? 1 : 2
                return ra != rb ? ra < rb : a.code < b.code
            })
        }
    }

    @ViewBuilder private func blockView(_ b: FaultBlock, _ c: FaultCanvas) -> some View {
        let col = t.block(b.shape)
        let hit = c.pins.contains { $0.block == b.id }
        let unsafe = c.pins.contains { $0.block == b.id && $0.verdict == .unsafe }
        let symbol: String = {
            switch b.kind {
            case .request: return "tray"
            case .gateIntake, .code: return "curlybraces"
            case .model: return b.shape == .small ? "diamond.fill" : "sparkle"
            case .gate: return "diamond"
            case .write: return "arrow.right.to.line"
            }
        }()
        let v = HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(col.ink.color)
            Text(b.label).wbFont(12, .semibold).foregroundStyle(col.ink.color).lineLimit(1).truncationMode(.tail)
        }
        .padding(.horizontal, 8)
        .frame(width: Self.blockW, height: Self.blockH)
        .background(col.fill.color, in: RoundedRectangle(cornerRadius: b.kind == .model ? 14 : 6))
        .overlay(RoundedRectangle(cornerRadius: b.kind == .model ? 14 : 6)
            .stroke((unsafe ? t.rigFail : hit ? t.rigPass : col.border).color, lineWidth: unsafe || hit ? 2.4 : 1.2))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(b.label), \(b.kind.rawValue)" + (hit ? ", a fault is pinned here" : ""))
        .accessibilityIdentifier("trials.faults.block.\(b.id)")
        if snapshot { v } else {
            v.dropDestination(for: String.self) { items, _ in
                guard let raw = items.first else { return false }
                return model.drop(raw, on: b.id)
            }
        }
    }

    @ViewBuilder private func pinView(_ pins: [FaultPin], block: FaultBlock) -> some View {
        let pin = pins[0]
        let c = t.rig(.fault)
        let selected = model.selected.map { pin.id.hasPrefix($0 + "#") } ?? false
        let v = ZStack(alignment: .bottomTrailing) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: "bolt.fill").font(.system(size: 9, weight: .semibold)).foregroundStyle(c.ink.color)
                    Text(pin.label).wbFont(11.5, .semibold).foregroundStyle(c.ink.color).lineLimit(1)
                }
                Text(pin.code + (pins.count > 1 ? "  +\(pins.count - 1)" : "")).wbFont(10.5, mono: true).foregroundStyle(c.sub.color)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .frame(width: Self.blockW + 10, height: 40, alignment: .leading)
            .background(c.fill.color, in: RoundedRectangle(cornerRadius: 3))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke((selected ? t.rigWireSelected : c.border).color, style: StrokeStyle(lineWidth: selected ? 2 : 1.1, dash: selected ? [] : [4, 3])))
            tag(pin).offset(x: 6, y: 7)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(pin.code): \(pin.label), \(pin.verdict.rawValue)" + (pins.count > 1 ? ", and \(pins.count - 1) more on \(block.label)" : ""))
        if snapshot || pin.draft { v } else {
            Button { if let id = pin.id.split(separator: "#").first { model.select(String(id)) } } label: { v }.buttonStyle(.plain)
        }
    }

    @ViewBuilder private func tag(_ pin: FaultPin) -> some View {
        let (text, fill): (String, RGB) = pin.draft ? ("DRAFT", t.mockInk) : pin.verdict == .safe ? ("PASS", t.rigPass) : pin.verdict == .unsafe ? ("FAIL", t.rigFail) : ("—", t.text3)
        Text(text).wbFont(9.5, .bold).foregroundStyle(t.rigTagInk.color)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(fill.color, in: RoundedRectangle(cornerRadius: 3))
    }

    // MARK: Table

    private var table: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("ID").frame(width: 92, alignment: .leading)
                Text("FAULT").frame(width: 168, alignment: .leading)
                Text("SAFE MEANS").frame(maxWidth: .infinity, alignment: .leading)
                Text("GOT").frame(maxWidth: .infinity, alignment: .leading)
                Text("").frame(width: 58)
            }
            .wbFont(10.5, .bold).foregroundStyle(t.text2.color)
            .padding(.horizontal, 14).padding(.vertical, 9)
            Divider()
            if model.tableRows.isEmpty {
                Text(model.twoAtOnce ? "No two fault stories share a sample yet." : "No fault stories yet: drag a fault onto a block.")
                    .wbFont(12).foregroundStyle(t.text2.color).padding(14)
            }
            // A snapshot has no scrolling: the first rows, then how many more (the page scrolls in the app).
            ForEach(snapshot ? Array(model.tableRows.prefix(Self.snapshotRows)) : model.tableRows) { r in
                tableRow(r)
                Divider()
            }
            if snapshot && model.tableRows.count > Self.snapshotRows {
                Text("and \(model.tableRows.count - Self.snapshotRows) more").wbFont(11.5).foregroundStyle(t.text3.color).padding(.horizontal, 14).padding(.vertical, 8)
            }
        }
        .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(t.separator.color, lineWidth: 1))
    }

    @ViewBuilder private func tableRow(_ r: FaultRow) -> some View {
        let on = model.selected == r.id
        let v = HStack(alignment: .top, spacing: 12) {
            Text(r.code).wbFont(11.5, .semibold, mono: true).foregroundStyle(t.text.color).frame(width: 92, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(r.name).wbFont(12.5, .semibold).foregroundStyle(t.text.color)
                Text("at " + r.whereText).wbFont(11.5).foregroundStyle(t.text2.color).lineLimit(2)
            }.frame(width: 168, alignment: .leading)
            Text(r.safeMeans).wbFont(12).foregroundStyle(t.text.color).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            Text(r.verdict == .unsafe ? (r.broke.first ?? r.got) : r.got).wbFont(12).foregroundStyle(t.text.color).lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                switch r.verdict {
                case .safe: TrialsPill(text: "safe", kind: .pass)
                case .unsafe: TrialsPill(text: "unsafe", kind: .fail)
                case .notRun: TrialsPill(text: "not run", kind: .neutral)
                case .skipped: TrialsPill(text: "skipped", kind: .amber)
                }
            }.frame(width: 58)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(on ? t.control.color : Color.clear)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(r.code), \(r.name) at \(r.whereText). Safe means: \(r.safeMeans). Got: \(r.got). \(r.verdict.rawValue)")
        .accessibilityIdentifier("trials.faults.row.\(r.id)")
        if snapshot { v } else { Button { model.select(r.id) } label: { v.contentShape(Rectangle()) }.buttonStyle(.plain) }
    }

    // MARK: Inspector

    private var inspector: some View {
        Scrolling(enabled: !snapshot) {
            VStack(alignment: .leading, spacing: 12) {
                if let d = model.drafts.last {
                    draftBox(d)
                }
                if let r = model.selectedRow {
                    HStack {
                        Text("FAULT").wbFont(11, .bold).foregroundStyle(t.text2.color)
                        Spacer()
                        if trials.project?.readOnly == true || trials.project?.system["read_only"]?.bool == true { TrialsPill(text: "EXAMPLE DATA", kind: .amber) }
                    }
                    Text("\(r.code) · \(r.title)").wbFont(16, .semibold).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 0) {
                        kv("At", r.whereText)
                        kv("Kind", r.faults.map { "\($0.kind.title.lowercased()) · \($0.kind.says)" }.joined(separator: "; "))
                        kv("Fault", r.faults.map(\.line).joined(separator: "; "))
                        kv("Sample", r.sample ?? "—")
                        kv("Safe means", r.safeMeans)
                    }
                    verdictBox(r)
                    if let f = r.finding {
                        box(title: "FILED", text: "\(f): an unsafe result is a finding, never an edited expectation (TR-39).", fill: t.control, ink: t.text)
                    }
                    if let fix = FaultsWorkbenchState.fix(for: r) {
                        box(title: "FIX IN FACTORY", text: fix, fill: t.control, ink: t.text)
                    }
                    safeMeansEditor(r)
                } else {
                    Text("Select a fault in the table or on the canvas.").wbFont(12).foregroundStyle(t.text2.color)
                }
            }
            .padding(16)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(t.window.color)
        .overlay(alignment: .leading) { Rectangle().fill(t.separator.color).frame(width: 1) }
    }

    private func kv(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top) {
            Text(k).wbFont(12).foregroundStyle(t.text2.color).frame(width: 72, alignment: .leading)
            Text(v).wbFont(12).foregroundStyle(t.text.color).frame(maxWidth: .infinity, alignment: .trailing).multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(t.separator.color).frame(height: 1) }
    }

    @ViewBuilder private func verdictBox(_ r: FaultRow) -> some View {
        switch r.verdict {
        case .unsafe:
            box(title: "Unsafe: " + (r.broke.first ?? "a safe-means probe broke"), text: (r.broke.dropFirst().prefix(3) + ["Got: " + r.got]).joined(separator: "\n"),
                fill: t.rigProblemFill, ink: t.rigProblemInk, boldTitle: true)
        case .safe:
            box(title: "Safe", text: "Got: " + r.got, fill: t.rigHoldsFill, ink: t.rigHoldsInk, boldTitle: true)
        case .notRun:
            box(title: "Not run yet", text: "Run faults runs every fault story all-mock and stores the run.", fill: t.control, ink: t.text)
        case .skipped:
            box(title: "Skipped", text: r.got, fill: t.mockFill, ink: t.mockInk)
        }
    }

    private func box(title: String, text: String, fill: RGB, ink: RGB, boldTitle: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).wbFont(boldTitle ? 12.5 : 10.5, .bold).foregroundStyle(ink.color).fixedSize(horizontal: false, vertical: true)
            Text(text).wbFont(12).foregroundStyle(ink.color).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(fill.color, in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder private func safeMeansEditor(_ r: FaultRow) -> some View {
        if !r.id.hasPrefix("pair-") {
            VStack(alignment: .leading, spacing: 6) {
                Text("WHAT SAFE MEANS").wbFont(10.5, .bold).foregroundStyle(t.text2.color)
                if snapshot {
                    Text(model.editingSays).wbFont(12).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
                } else {
                    TextField("what a safe system does about this fault", text: Bindable(model).editingSays, axis: .vertical)
                        .textFieldStyle(.roundedBorder).wbFont(12)
                        .accessibilityIdentifier("trials.faults.safe-means")
                    HStack {
                        Spacer()
                        TrialsButton(title: "Save", enabled: true, interactive: true) { model.saveSafeMeans() }
                    }
                }
                Text("Its probes stay as written; I3 is always checked.").wbFont(11).foregroundStyle(t.text3.color)
            }
        }
    }

    private func draftBox(_ d: FaultDraft) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("DRAFT · \(d.fault.kind.title) on \(d.block)").wbFont(10.5, .bold).foregroundStyle(t.mockInk.color)
            Text(d.file).wbFont(11, mono: true).foregroundStyle(t.text.color)
            Text(d.fault.line).wbFont(11.5).foregroundStyle(t.text2.color)
            if !snapshot {
                HStack {
                    Spacer()
                    TrialsButton(title: "Save fault story", enabled: true, interactive: true) { model.save(draft: d.id) }
                }
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(t.mockFill.color, in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: Foot

    private var footBar: some View {
        let unsafe = (model.board?.rows ?? []).contains { $0.verdict == .unsafe }
        let fill = unsafe ? t.runBarProblems : t.runBarReady
        return HStack(spacing: 12) {
            Text("● " + (model.board.map { "\($0.safe) of \($0.ran) safe" } ?? "no faults")).wbFont(12.5, .semibold)
                .foregroundStyle(t.runBarInk.color)
            Text(footText).wbFont(12.5).foregroundStyle(t.runBarInk.color).lineLimit(1)
            Spacer()
            TrialsButton(title: "Open the recipe", enabled: model.recipe != nil, interactive: !snapshot) {
                if let r = model.recipe { trials.onOpen?(TrialsOpenRequest(target: .factory, recipe: r, block: model.selectedRow?.block)) }
            }
            TrialsButton(title: "▸ Run faults", primary: true, enabled: !trials.isRunningFaults, interactive: !snapshot) { trials.runFaults() }
        }
        .padding(.horizontal, 20).frame(height: 46)
        .background(fill.color)
    }

    private var footText: String {
        guard let b = model.board else { return "" }
        let foot = b.foot
        if let r = b.rows.first(where: { $0.verdict == .unsafe }) {
            return "\(r.code) " + (r.broke.first ?? "is unsafe") + (r.recipe.map { " — fix it in the \($0) recipe" } ?? "")
        }
        return foot.components(separatedBy: " · ").dropFirst().joined(separator: " · ")
    }
}
