import SwiftUI
import Observation
import OneRoofCore

// LAB-2633 · V2 F9 batch 1 · The team workbench (Agents › Build › Team; gap analysis § 2 #4, W1): role cards are frames,
// people are blocks inside them, each card's approval limits are dials, and every gate of the project's recipes sits in
// a lane on the left with a wire to the card its Who names (C8, visible). F6's build-place pattern: the canvas is drawn
// from `team.yaml` (through `TeamDesign`), structure is changed from the palette, the inspector or by dragging a person
// into another card's frame, and every change is written back to the file (with the reviewers register and the
// manifest entries); a refused change says why in the help line.

@Observable
public final class TeamWorkbenchModel {
    public private(set) var design: TeamDesign
    public private(set) var workbench: WorkbenchModel
    public let project: String?
    public var message: String?
    public var showsFile = false
    public private(set) var savedFiles: [String] = []
    /// Trials T3e: the hold asked before each save (the app sets it for a system project).
    @ObservationIgnored public var saveAsLive: SaveAsLiveModel?

    public init(design: TeamDesign, project: String? = nil) {
        self.design = design; self.project = project
        workbench = WorkbenchModel(graph: Graph(), title: "", palette: [])
        rebuild()
        if let first = design.registry.roles.first { workbench.selection = .frame(TeamDesign.cardFrame(first.id)) }
    }

    public convenience init(project: String, readOnly: Bool? = nil) {
        self.init(design: TeamDesign.load(project: project, readOnly: readOnly), project: project)
    }

    public var readOnly: Bool { design.readOnly }

    func rebuild(relayout: Bool = false) {
        let fresh = workbench.graph.blocks.isEmpty
        let old = fresh ? nil : workbench
        var layout = design.layout()
        if let old, !relayout { for (k, v) in old.layout.positions where layout.positions[k] != nil { layout.positions[k] = v } }
        let wb = WorkbenchModel(graph: design.graph(), layout: layout, title: TeamRegistry.file, kindTag: "TEAM",
                                version: "\(design.registry.roles.count) role cards · \(design.registry.people.count) people · \(design.gates.count) gates", savedTo: "", palette: [])
        wb.checks = []
        wb.editor.structureLock = "Cards and people come from team.yaml: add them from the palette, drag a person into another card, or change them in the inspector."
        if let old {
            wb.viewport = old.viewport; wb.zoom = old.zoom; wb.pan = old.pan
            if case .block(let b) = old.selection, wb.graph.block(b) != nil { wb.selection = .block(b) }
            if case .frame(let f) = old.selection, wb.graph.frame(f) != nil { wb.selection = .frame(f) }
        }
        var st: [BlockID: BlockState] = [:]
        for g in design.gates { st[g.blockId] = g.card == nil && g.person == nil ? .error : .lit }
        wb.states = st
        wb.onBlocksDropped = { [weak self] moves in self?.dropped(moves) ?? false }
        workbench = wb
        if fresh || relayout { wb.fit() }
    }

    // MARK: Fold (LAB-2767)

    /// Folds or unfolds a card: a folded card is its own block (head count in the sub), people hidden, stacked with the
    /// other folded cards in one column; the canvas is laid out again and fitted.
    public func toggleFold(_ card: String) {
        design.toggleFold(card)
        rebuild(relayout: true)
        workbench.selection = .frame(TeamDesign.cardFrame(card))
        workbench.announce(design.isFolded(card) ? "Folded \(design.card(card)?.name ?? card)" : "Unfolded \(design.card(card)?.name ?? card)")
    }
    public var allFolded: Bool { !design.registry.roles.isEmpty && design.folded.count == design.registry.roles.count }
    /// Folds every card, or unfolds them all when they are all folded (the run bar's button).
    public func foldAllOrNone() {
        if allFolded { design.unfoldAll() } else { design.foldAll() }
        rebuild(relayout: true)
        workbench.announce(allFolded ? "Every role card folded" : "Every role card unfolded")
    }

    /// A drag ended: a person dropped inside another card's frame moves there. Anything else is just a move.
    func dropped(_ moves: [BlockID: GraphPoint]) -> Bool {
        let frames = workbench.scene.frames.filter { $0.key.hasPrefix("card:") }
        for (id, p) in moves {
            guard let seat = TeamDesign.seat(of: id) else { continue }
            let centre = CanvasPoint(p.x + CanvasMetrics.blockWidth(.person) / 2, p.y + CanvasMetrics.blockHeight / 2)
            guard let target = frames.first(where: { $0.key != TeamDesign.cardFrame(seat.card) && $0.value.contains(centre) })?.key else { continue }
            let to = String(target.dropFirst(5))
            edit("Moved \(design.person(seat.person)?.name ?? seat.person) to \(design.card(to)?.name ?? to)") { try $0.move(seat.person, from: seat.card, to: to) }
            workbench.selection = .block(TeamDesign.seatBlock(to, seat.person))
            return true
        }
        return false
    }

    /// Applies an edit to the design, writes the files, redraws; a refusal is the help line.
    func edit(_ done: String? = nil, _ change: (inout TeamDesign) throws -> Void) {
        var next = design
        do { try change(&next) } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            workbench.announce(message ?? "")
            return
        }
        design = next
        message = nil
        save()
        rebuild()
        if let d = done { workbench.announce(d) }
    }

    func save() {
        guard let p = project, !readOnly else { return }
        if let h = saveAsLive {
            let d = design
            h.changes = { [TeamRegistry.file: Data(d.text.utf8)] }
            h.writeLive = { _ = try d.save(project: p) }
            h.saveAsLive()
            return
        }
        do { savedFiles = try design.save(project: p) } catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    // MARK: Actions (palette, inspector, drag)

    public var selectedCard: String? {
        switch workbench.selection {
        case .frame(let f) where f.hasPrefix("card:"): return String(f.dropFirst(5))
        case .block(let b) where b.hasPrefix("card:"): return String(b.dropFirst(5))
        case .block(let b): return TeamDesign.seat(of: b)?.card
        default: return nil
        }
    }

    public func addCard(_ name: String = "New role card") {
        var id = ""
        edit("Added the role card \(name)") { id = try $0.addCard(name: name) }
        if !id.isEmpty { workbench.selection = .frame(TeamDesign.cardFrame(id)) }
    }

    public func addPerson(_ name: String = "New person", to card: String? = nil) {
        guard let c = card ?? selectedCard ?? design.registry.roles.first?.id else { message = "Add a role card first: people sit in cards."; return }
        var id = ""
        edit("Added \(name) to \(design.card(c)?.name ?? c)") { id = try $0.addPerson(name: name, to: c) }
        if !id.isEmpty { workbench.selection = .block(TeamDesign.seatBlock(c, id)) }
    }

    public func move(_ person: String, from: String, to: String) { edit("Moved to \(design.card(to)?.name ?? to)") { try $0.move(person, from: from, to: to) } }
    public func seat(_ person: String, in card: String) { edit("Also seated in \(design.card(card)?.name ?? card)") { try $0.seat(person, in: card) } }
    public func unseat(_ person: String, from card: String) { edit("Taken out of \(design.card(card)?.name ?? card)") { try $0.unseat(person, from: card) } }
    public func removePerson(_ person: String) { edit("Removed from the team") { try $0.removePerson(person) } }
    public func removeCard(_ card: String) { edit("Removed the role card") { try $0.removeCard(card) } }
    public func setLimit(_ card: String, kind: String, to v: Double?) {
        edit(v.map { "\(kind) limit \(TeamDesign.fmt($0))" } ?? "\(kind) limit off") { try $0.setLimit(card, kind: kind, to: v) }
    }
    public func renameCard(_ card: String, _ name: String) { edit { try $0.renameCard(card, to: name) } }
    public func setSays(_ card: String, _ s: String) { edit { try $0.setSays(card, s) } }
    public func renamePerson(_ person: String, _ name: String) { edit { try $0.renamePerson(person, to: name) } }
    public func setEscalation(_ person: String, _ to: String?) { edit { try $0.setEscalation(person, to: to) } }

    public var fileText: String { design.text }

    var tone: BuildPlaceRunBar.Tone { design.problems.isEmpty ? .ready : design.problems.contains { $0.hasPrefix("C16") || $0.contains("names nobody") || $0.contains("no role card or person") } ? .problem : .warning }
    var headline: String { design.problems.isEmpty ? "Every gate names a role card" : "\(design.problems.count) to fix" }
    var line: String {
        if let p = design.problems.first { return p }
        let named = design.gates.filter { $0.card != nil }.count
        return "\(named) of \(design.gates.count) gates name a role card · C8 passes · \(readOnly ? "read-only reference" : savedFiles.isEmpty ? "team.yaml" : "saved " + savedFiles.joined(separator: ", "))"
    }

    var palette: [(String, [BuildPaletteItem])] {
        let editable = !readOnly
        return [
            ("Team", [
                BuildPaletteItem(id: "role_card", kind: .person, label: "Role card", sub: "a frame people sit in", enabled: editable) { [weak self] in self?.addCard() },
                BuildPaletteItem(id: "person", kind: .person, label: "Person", sub: "into the selected card", enabled: editable) { [weak self] in self?.addPerson() },
            ]),
            ("On a card", [
                BuildPaletteItem(id: "limit", kind: .code, label: "Approval limit", sub: "a dial, capped by the customer", enabled: editable && selectedCard != nil) { [weak self] in
                    guard let self, let c = self.selectedCard else { return }
                    let kind = self.design.limitKinds(for: c).first { self.design.card(c)?.approvalLimits[$0] == nil } ?? "invoice_usd"
                    self.setLimit(c, kind: kind, to: 0)
                },
            ]),
            ("Read from the recipes", [
                BuildPaletteItem(id: "gates", kind: .gate, label: "Gates", sub: "\(design.gates.count) · each names a card") {},
            ]),
        ]
    }
}

public struct TeamWorkbenchView: View {
    @Bindable var model: TeamWorkbenchModel
    let theme: ThemeName
    var snapshot = false
    public init(model: TeamWorkbenchModel, theme: ThemeName = .daylight) { self.model = model; self.theme = theme }
    init(model: TeamWorkbenchModel, theme: ThemeName, snapshot: Bool) { self.model = model; self.theme = theme; self.snapshot = snapshot }

    public var body: some View {
        let t = theme.tokens
        BuildPlaceShell(workbench: model.workbench, palette: model.palette, showsFile: $model.showsFile, fileText: model.fileText,
                        help: "Role cards hold people; a gate's Who names a card, never a free name (C8). Drag a person into another card to move them. Limits only go as high as the customer allows (C16).",
                        message: model.message, snapshot: snapshot) {
            EmptyView()
        } inspector: {
            TeamInspector(model: model, scrolls: !snapshot, interactive: !snapshot)
        } runBar: {
            BuildPlaceRunBar(tone: model.tone, headline: model.headline, line: model.line,
                             buttons: [(model.allFolded ? "Unfold cards" : "Fold cards", !model.design.registry.roles.isEmpty, { model.foldAllOrNone() }),
                                       ("Add a person", !model.readOnly, { model.addPerson() }), ("Add a role card", !model.readOnly, { model.addCard() })],
                             interactive: !snapshot)
        }
        .environment(\.wbTheme, t)
        .environment(\.colorScheme, t.isDark ? .dark : .light)
    }
}

struct TeamInspector: View {
    @Bindable var model: TeamWorkbenchModel
    var scrolls = true
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        let d = model.design
        switch model.workbench.selection {
        case .block(let b) where b.hasPrefix("gate:"):
            if let g = d.gates.first(where: { $0.blockId == b }) { gate(g, d) }
        case .block(let b) where b.hasPrefix("seat:"):
            if let s = TeamDesign.seat(of: b), let p = d.person(s.person) { person(p, in: s.card, d) }
        default:
            if let c = model.selectedCard, let r = d.card(c) { card(r, d) }
            else { BuildInspector(kicker: "Team", title: d.registry.team, scrolls: scrolls) { Text("Select a role card, a person or a gate.").wbFont(12.5).foregroundStyle(t.text2.color) } }
        }
    }

    private func card(_ r: RoleCard, _ d: TeamDesign) -> some View {
        BuildInspector(kicker: "Role card", tag: d.readOnly ? "read-only" : nil, title: r.name, scrolls: scrolls) {
            slot("Name") { FieldBox(text: r.name, interactive: interactive && !d.readOnly) { model.renameCard(r.id, $0) } }
            slot("Says") { FieldBox(text: r.says ?? "", placeholder: "what this card decides", interactive: interactive && !d.readOnly) { model.setSays(r.id, $0) } }
            if !r.aliases.isEmpty { InspectorRow(key: "Also called", value: r.aliases.joined(separator: ", ")) }
            if let reg = r.registerRole { InspectorRow(key: "Register role", value: reg) }
            slot("Approval limits") {
                ForEach(d.limitKinds(for: r.id), id: \.self) { k in
                    LimitDial(kind: k, value: r.approvalLimits[k], cap: d.customerLimits[k], interactive: interactive && !d.readOnly) { model.setLimit(r.id, kind: k, to: $0) }
                }
                if d.limitKinds(for: r.id).isEmpty { Text("The customer's controls set no limit to approve against.").wbFont(11.5).foregroundStyle(t.text2.color) }
            }
            slot("People (\(r.people.count))") {
                ForEach(r.people, id: \.self) { pid in
                    HStack {
                        Text(d.person(pid)?.name ?? pid).wbFont(12.5).foregroundStyle(t.text.color).lineLimit(1)
                        Spacer()
                        if interactive && !d.readOnly { SmallButton(title: "Out", destructive: true) { model.unseat(pid, from: r.id) } }
                    }
                }
            }
            let named = d.gates(naming: r.id)
            slot("Named by \(named.count) gate\(named.count == 1 ? "" : "s")") {
                ForEach(named) { g in Text("\(g.label) · \(g.recipe)").wbFont(12).foregroundStyle(t.text2.color) }
            }
            HStack(spacing: 8) {
                SmallButton(title: d.isFolded(r.id) ? "Unfold" : "Fold", interactive: interactive) { model.toggleFold(r.id) }
                if interactive && !d.readOnly { SmallButton(title: "Remove the card", destructive: true) { model.removeCard(r.id) } }
            }
        }
    }

    private func person(_ p: TeamPerson, in card: String, _ d: TeamDesign) -> some View {
        BuildInspector(kicker: "Person", tag: d.readOnly ? "read-only" : nil, title: p.name, scrolls: scrolls) {
            slot("Name") { FieldBox(text: p.name, interactive: interactive && !d.readOnly) { model.renamePerson(p.id, $0) } }
            InspectorRow(key: "Id", value: p.id)
            InspectorRow(key: "Queue", value: p.queue ?? "none")
            InspectorRow(key: "Cards", value: d.cards(of: p.id).map(\.name).joined(separator: ", "))
            slot("Move to another card") {
                ChoiceBox(title: d.card(card)?.name ?? card, options: d.registry.roles.filter { $0.id != card }.map { Option(id: $0.id, label: $0.name) },
                          interactive: interactive && !d.readOnly) { model.move(p.id, from: card, to: $0) }
            }
            slot("Also sit in") {
                ChoiceBox(title: "a second card", options: d.registry.roles.filter { !$0.people.contains(p.id) }.map { Option(id: $0.id, label: $0.name) },
                          interactive: interactive && !d.readOnly) { model.seat(p.id, in: $0) }
            }
            slot("Escalates to") {
                ChoiceBox(title: p.escalatesTo.flatMap { d.person($0)?.name } ?? "nobody (end of the chain)",
                          options: [Option(id: "", label: "nobody (end of the chain)")] + d.registry.people.filter { $0.id != p.id }.map { Option(id: $0.id, label: $0.name) },
                          interactive: interactive && !d.readOnly) { model.setEscalation(p.id, $0.isEmpty ? nil : $0) }
            }
            if !p.covers.isEmpty {
                ForEach(p.covers.keys.sorted(), id: \.self) { k in InspectorRow(key: "Covers \(k.replacingOccurrences(of: "_", with: " "))", value: (p.covers[k] ?? []).joined(separator: ", ")) }
            }
            if interactive && !d.readOnly { SmallButton(title: "Remove from the team", destructive: true) { model.removePerson(p.id) } }
        }
    }

    private func gate(_ g: TeamGate, _ d: TeamDesign) -> some View {
        BuildInspector(kicker: "Gate · Who slot", title: g.label, scrolls: scrolls) {
            InspectorRow(key: "Recipe", value: g.recipe)
            InspectorRow(key: "Block", value: g.block)
            InspectorRow(key: "Names", value: g.names.isEmpty ? "nobody" : "“\(g.names)”")
            if let c = g.card, let r = d.card(c) {
                BuildPlaceNote(tone: .good, title: "C8 passes", text: "It names the role card \(r.name): \(r.people.count) on the team." + (g.names == c ? "" : " (“\(g.names)” is one of its names.)"))
            } else if let p = g.person.flatMap(d.person) {
                BuildPlaceNote(tone: .caution, title: "Names a person", text: "\(p.name) is on the team, but a gate is steadier naming a role card.")
            } else {
                BuildPlaceNote(tone: .bad, title: "C8 fails", text: "“\(g.names)” is no role card or person on the team. Pick one in the Factory's review queue inspector.")
            }
            Text("A gate's Who is set in the Factory (the review queue's Who slot); here you see what it resolves to.").wbFont(11.5).foregroundStyle(t.text2.color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func slot<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).wbFont(12.5, .semibold).foregroundStyle(t.text.color)
            c()
        }
    }
}

/// An approval-limit dial: an arc filled to the limit's share of the customer's cap, the value in its middle, − and +
/// steps (a tenth of the cap), and the value typed; VoiceOver adjusts it like a slider.
struct LimitDial: View {
    let kind: String
    let value: Double?
    let cap: Double?
    var interactive = true
    let set: (Double?) -> Void
    @Environment(\.wbTheme) private var t

    var body: some View {
        let top = cap ?? max(value ?? 0, 1) * 2
        let share = min(1, max(0, (value ?? 0) / max(top, 1)))
        let step = max(1, (top / 10).rounded())
        HStack(spacing: 12) {
            ZStack {
                Circle().trim(from: 0, to: 0.75).rotation(.degrees(135)).stroke(t.separator.color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                Circle().trim(from: 0, to: 0.75 * share).rotation(.degrees(135))
                    .stroke((value == nil ? t.text3 : share >= 1 ? t.mockInk : t.diffAddText).color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                Text(value.map { TeamDesign.fmt($0) } ?? "off").wbFont(11, .semibold, mono: true).foregroundStyle(t.text.color)
                    .minimumScaleFactor(0.6).lineLimit(1).padding(8)
            }
            .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(kind.replacingOccurrences(of: "_", with: " ")).wbFont(12.5, .semibold).foregroundStyle(t.text.color)
                Text(cap.map { "customer allows up to \(TeamDesign.fmt($0))" } ?? "no customer cap").wbFont(11).foregroundStyle(t.text2.color)
                HStack(spacing: 6) {
                    SmallButton(title: "−", interactive: interactive) { set(max(0, (value ?? 0) - step)) }
                    SmallButton(title: "+", interactive: interactive) { set((value ?? 0) + step) }
                    if value != nil { SmallButton(title: "Off", interactive: interactive) { set(nil) } }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(kind) approval limit")
        .accessibilityValue(value.map { TeamDesign.fmt($0) } ?? "off")
        .accessibilityAdjustableAction { dir in
            guard interactive else { return }
            switch dir {
            case .increment: set((value ?? 0) + step)
            case .decrement: set(max(0, (value ?? 0) - step))
            @unknown default: break
            }
        }
        .accessibilityIdentifier("team.limit.\(kind)")
    }
}
