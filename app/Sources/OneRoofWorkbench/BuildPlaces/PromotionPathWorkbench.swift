import SwiftUI
import Observation
import OneRoofCore

// LAB-2635 · LAB-2643 · V2 F9 batch 2 · Ship › Build › Path (gap analysis W2, § 2 #6, #7, #10): environments as zones,
// promotion wires with condition chips (exam bar · package check · trials gate never come off), a canary block with a %
// dial, and a rollback wire per promoted-into environment that cannot be deleted (C15). Secret blocks sit in the zones
// by reference; dragging one onto the package's pinned lane is refused with C14's reason, into another zone moves it.
// Every structural change writes `ship/environments.yaml`; Promote, the canary's end and Roll back write
// `package/promotions.json`, where F6's composer reads them.

@Observable
public final class PromotionPathModel {
    public private(set) var path: PromotionPath
    public private(set) var workbench: WorkbenchModel
    public let project: String?
    public var message: String?
    public var showsFile = false
    public private(set) var savedFiles: [String] = []
    /// The package composer (F6) whose version and gates a promotion uses; the app passes its own (with the target's
    /// exam evidence), tests pass a fixture.
    @ObservationIgnored public var loadComposer: () -> PackageComposer?
    /// The composer as last read (read again after each change, promotion or rollback; views read this, never the files).
    public private(set) var pkg: PackageComposer?
    @ObservationIgnored public var now: () -> Date = { Date() }
    /// Trials T3e: the hold asked before each save (the app sets it for a system project).
    @ObservationIgnored public var saveAsLive: SaveAsLiveModel?

    public init(path: PromotionPath, project: String? = nil, composer: @escaping () -> PackageComposer? = { nil }) {
        self.path = path; self.project = project; self.loadComposer = composer
        workbench = WorkbenchModel(graph: Graph(), title: "", palette: [])
        rebuild()
        if let s = path.ordered.first(where: { $0.kind == "staging" }) { workbench.selection = .frame(PromotionPath.zoneFrame(s.id)) }
    }

    public convenience init(project: String, readOnly: Bool? = nil, evidence: [ExamEvidence] = []) {
        self.init(path: PromotionPath.load(project: project, readOnly: readOnly), project: project, composer: { PackageComposer.load(project: project, evidence: evidence) })
    }

    public var readOnly: Bool { path.readOnly }

    func rebuild() {
        let fresh = workbench.graph.blocks.isEmpty
        let old = fresh ? nil : workbench
        var layout = path.layout()
        if let old { for (k, v) in old.layout.positions where layout.positions[k] != nil && (k.hasPrefix("env:") || k.hasPrefix("canary:") || k == PromotionPath.packageBlock) { layout.positions[k] = v } }   // a zone's contents restack
        pkg = loadComposer()
        let c = pkg
        let wb = WorkbenchModel(graph: path.graph(packageVersion: c?.version), layout: layout, title: PromotionPath.file, kindTag: "PATH",
                                version: "\(path.environments.count) environments · \(path.wires.count) promotion wire\(path.wires.count == 1 ? "" : "s")\(path.isDefault ? " · default path" : "")",
                                savedTo: "", palette: [])
        wb.checks = []
        wb.editor.structureLock = "The path is ship/environments.yaml: add zones and secrets from the palette, change wires in the inspector. A rollback wire can't be deleted (C15)."
        if let old {
            wb.viewport = old.viewport; wb.zoom = old.zoom; wb.pan = old.pan
            if case .block(let b) = old.selection, wb.graph.block(b) != nil { wb.selection = .block(b) }
            if case .frame(let f) = old.selection, wb.graph.frame(f) != nil { wb.selection = .frame(f) }
            if case .wire(let w) = old.selection, wb.graph.wire(w) != nil { wb.selection = .wire(w) }
        }
        var st: [BlockID: BlockState] = [:]
        for e in path.environments {
            if path.canaryRunning(e.id) != nil { st[PromotionPath.envBlock(e.id)] = .wait }
            else if path.current(e.id) != nil { st[PromotionPath.envBlock(e.id)] = .lit }
            else if let c, e.kind != "local", let up = path.upstream(of: e.id).first, !path.blocked(from: up, to: e.id, version: c.version, composer: c, now: now()).isEmpty {
                st[PromotionPath.envBlock(e.id)] = .dim
            }
        }
        wb.states = st
        wb.onBlocksDropped = { [weak self] moves in self?.dropped(moves) ?? false }
        wb.onDeleteSelection = { [weak self] sel in self?.delete(sel) ?? false }
        workbench = wb
        if fresh { wb.fit() }
    }

    /// A secret block dragged onto the pinned lane is refused (C14); into another zone, it moves there.
    func dropped(_ moves: [BlockID: GraphPoint]) -> Bool {
        for (id, p) in moves {
            guard let s = PromotionPath.secret(of: id) else { continue }
            let centre = CanvasPoint(p.x + CanvasMetrics.blockWidth(.write) / 2, p.y + CanvasMetrics.blockHeight / 2)
            if let pinned = workbench.scene.frames[PromotionPath.pinnedLane], pinned.contains(centre) {
                let ref = path.environment(s.env)?.secrets.first { $0.name == s.name } ?? SecretRef(name: s.name, ref: "")
                refuse(SecretPlacement.check(ref, into: .pinned(.image, "package \(pkg?.version ?? "")")) ?? "C14 refuses")
                rebuild()
                return true
            }
            guard let target = workbench.scene.frames.first(where: { $0.key.hasPrefix("zone:env:") && $0.key != PromotionPath.zoneFrame(s.env) && $0.value.contains(centre) })?.key else { continue }
            let to = String(target.dropFirst("zone:env:".count))
            edit("Moved \(s.name) to \(path.environment(to)?.name ?? to)") { try $0.moveSecret(s.name, from: s.env, to: to) }
            workbench.selection = .block(PromotionPath.secretBlock(to, s.name))
            return true
        }
        return false
    }

    /// Delete: the rollback wire is refused (C15); a promotion wire, a secret block or a zone goes through the path.
    func delete(_ sel: WorkbenchSelection) -> Bool {
        switch sel {
        case .wire(let w) where w.hasPrefix("rollback:"):
            let env = String(w.dropFirst("rollback:".count))
            edit { try $0.removeRollback(env) }
            return true
        case .wire(let w) where w.hasPrefix("promote:") || w.hasPrefix("into:"):
            if let pw = path.wire(named: w) { disconnect(pw.from, pw.to) }
            return true
        case .block(let b) where b.hasPrefix("secret:"):
            if let s = PromotionPath.secret(of: b) { removeSecret(s.name, from: s.env) }
            return true
        case .block(let b) where b.hasPrefix("canary:"):
            if let pw = path.wire(named: b) { setCanary(nil, from: pw.from, to: pw.to) }
            return true
        case .frame(let f) where f.hasPrefix("zone:env:"):
            removeEnvironment(String(f.dropFirst("zone:env:".count)))
            return true
        case .block(let b) where b.hasPrefix("env:"):
            removeEnvironment(String(b.dropFirst(4)))
            return true
        default:
            refuse("The package, previous freight and config blocks come from the path: change them in the inspector.")
            return true
        }
    }

    func refuse(_ s: String) { message = s; workbench.announce(s) }

    /// Applies a change, writes the file, redraws; a refusal is the help line.
    func edit(_ done: String? = nil, _ change: (inout PromotionPath) throws -> Void) {
        var next = path
        do { try change(&next) } catch { refuse((error as? LocalizedError)?.errorDescription ?? "\(error)"); return }
        path = next
        message = nil
        save()
        rebuild()
        if let d = done { workbench.announce(d) }
    }

    func save() {
        guard let p = project, !readOnly else { return }
        if let h = saveAsLive {
            let d = path
            h.changes = { [PromotionPath.file: Data(d.text.utf8)] }
            h.writeLive = { var x = d; _ = try x.save(project: p) }
            h.saveAsLive()
            return
        }
        do { savedFiles = try path.save(project: p) } catch { refuse((error as? LocalizedError)?.errorDescription ?? "\(error)") }
    }

    /// A promotion, a canary's end or a rollback (writes package/promotions.json, not the path file).
    func act(_ done: String, _ change: (inout PromotionPath, String) throws -> Void) {
        guard let p = project else { refuse("Open a project under Designing to promote."); return }
        var next = path
        do { try change(&next, p) } catch { refuse((error as? LocalizedError)?.errorDescription ?? "\(error)"); return }
        path = next
        message = nil
        rebuild()
        workbench.announce(done)
    }

    // MARK: Actions

    public var selectedEnvironment: String? {
        switch workbench.selection {
        case .frame(let f) where f.hasPrefix("zone:env:"): return String(f.dropFirst("zone:env:".count))
        case .block(let b) where b.hasPrefix("env:"): return String(b.dropFirst(4))
        case .block(let b) where b.hasPrefix("secret:"): return PromotionPath.secret(of: b)?.env
        case .block(let b) where b.hasPrefix("config:") || b.hasPrefix("freight:"):
            return String(b.split(separator: ":", maxSplits: 1).last ?? "")
        default: return nil
        }
    }

    public var selectedWire: PromotionWire? {
        switch workbench.selection {
        case .wire(let w): return path.wire(named: w)
        case .block(let b) where b.hasPrefix("canary:"): return path.wire(named: b)
        default: return nil
        }
    }

    public func addEnvironment(kind: String = "customer-vm", title: String? = nil) {
        var id = ""
        edit("Added a zone") { id = try $0.addEnvironment(kind: kind, title: title) }
        if !id.isEmpty { workbench.selection = .frame(PromotionPath.zoneFrame(id)) }
    }
    public func removeEnvironment(_ id: String) { edit("Removed the zone") { try $0.removeEnvironment(id) } }
    public func connect(_ from: String, _ to: String) { edit("Wired \(from) → \(to)") { try $0.connect(from, to) } }
    public func disconnect(_ from: String, _ to: String) { edit("Took the wire \(from) → \(to) off") { try $0.disconnect(from, to) } }
    public func removeRollback(_ env: String) { edit { try $0.removeRollback(env) } }
    public func setRollback(_ env: String, to t: String) { edit("Rolls back to \(t)") { try $0.setRollback(env, to: t) } }
    public func addCondition(_ c: PromotionCondition, from: String, to: String) { edit("Added \(c.chip)") { try $0.addCondition(c, from: from, to: to) } }
    public func removeCondition(_ c: PromotionCondition, from: String, to: String) { edit("Took \(c.chip) off") { try $0.removeCondition(c, from: from, to: to) } }
    public func setCanary(_ c: Canary?, from: String, to: String) { edit(c.map { "Canary \($0.line)" } ?? "Canary off") { try $0.setCanary(c, from: from, to: to) } }
    public func addSecret(_ s: SecretRef, to env: String) {
        edit("Added the secret block \(s.name)") { try $0.addSecret(s, to: env) }
        if message == nil { workbench.selection = .block(PromotionPath.secretBlock(env, s.name)) }
    }
    public func removeSecret(_ name: String, from env: String) { edit("Removed \(name)") { try $0.removeSecret(name, from: env) } }
    public func setConfig(_ key: String, _ value: String?, in env: String) { edit { try $0.setConfig(key, value.map { .string($0) }, in: env) } }
    public func rename(_ env: String, _ t: String) { edit { try $0.rename(env, t) } }

    /// The next promotion the run bar offers: the first wire whose source runs (or is local) and whose target does not
    /// run the composer's version yet.
    public var nextWire: PromotionWire? {
        guard let c = pkg else { return nil }
        for e in path.ordered {
            for w in path.wires where w.from == e.id {
                let srcOK = path.environment(w.from)?.kind == "local" || path.current(w.from)?.version == c.version
                if srcOK && path.current(w.to)?.version != c.version { return w }
            }
        }
        return nil
    }

    public func promote(_ w: PromotionWire? = nil) {
        guard let w = w ?? nextWire, let c = pkg else { refuse("Nothing to promote: every environment runs \(pkg?.version ?? "the package")."); return }
        act("Promoted \(c.version) to \(path.environment(w.to)?.name ?? w.to)\(w.canary.map { " (canary \(TeamDesign.fmt($0.percent))%)" } ?? "")") {
            try $0.promote(from: w.from, to: w.to, composer: c, project: $1, now: now())
        }
    }

    public func finishCanary(_ env: String, errorRate: Double) {
        act("Canary ended at \(TeamDesign.fmt(errorRate * 100))% errors") { _ = try $0.finishCanary(env, observedErrorRate: errorRate, project: $1, now: now()) }
    }

    public func rollBack(_ env: String) { act("Rolled \(path.environment(env)?.name ?? env) back") { try $0.rollBack(env, project: $1, now: now()) } }

    // MARK: LAB-2788 · approvals and the canary feed

    /// Records an approval for the composer's version into `env` by a person (the wire inspector's "Approve as…").
    public func approve(as person: String, for env: String) {
        guard let c = pkg else { refuse("No package to approve: compose one in Ship › Package composer."); return }
        act("\(path.team?.person(person)?.name ?? person) approved \(c.version) for \(path.environment(env)?.name ?? env)") {
            try $0.approve(version: c.version, for: env, by: person, project: $1, now: now())
        }
    }

    /// Who may approve an `approved by <card>` chip: the people on that card.
    public func approvers(_ card: String) -> [TeamPerson] { (path.team?.role(card)?.people ?? []).compactMap { path.team?.person($0) } }

    /// Has someone on `card` approved the composer's version into `env`?
    public func approved(_ card: String, into env: String) -> String? {
        guard let c = pkg else { return nil }
        let people = Set(path.team?.role(card)?.people ?? [])
        return path.approvals.last { $0["version"]?.string == c.version && $0["to"]?.string == env && people.contains($0["by"]?.string ?? "") }?["by"]?.string
    }

    /// The runtime feed's reading for a running canary (nil: no feed file, the error rate is typed by hand).
    public func canaryReading(_ env: String) -> Result<CanaryReading, Error>? {
        guard let p = project else { return nil }
        do { return try CanaryFeed.read(project: p, env: env).map { .success($0) } } catch { return .failure(error) }
    }

    /// Ends the canary with the feed's error rate.
    public func finishCanaryFromFeed(_ env: String) {
        var line = "Canary ended from the runtime feed"
        act(line) { path, p in
            let r = try path.finishCanaryFromFeed(env, project: p, now: now())
            line = "Canary \(r.passed ? "passed" : "rolled back") at \(TeamDesign.fmt((r.reading.errorRate * 1000).rounded() / 10))% errors (\(r.reading.source))"
        }
        if message == nil { workbench.announce(line) }
    }

    public var fileText: String { path.text }

    // MARK: Run bar

    var heldReasons: [String] {
        guard let w = nextWire, let c = pkg else { return [] }
        return path.blocked(from: w.from, to: w.to, version: c.version, composer: c, now: now())
    }
    var tone: BuildPlaceRunBar.Tone {
        if !path.problems.isEmpty { return .problem }
        if nextWire == nil { return .running }
        return heldReasons.isEmpty ? .ready : .warning
    }
    var headline: String {
        if let p = path.problems.first { _ = p; return "\(path.problems.count) to fix" }
        guard let w = nextWire, let c = pkg else { return "Every environment runs \(pkg?.version ?? "the package")" }
        let to = path.environment(w.to)?.name ?? w.to
        return heldReasons.isEmpty ? "Ready to promote \(c.version) to \(to)" : "\(c.version) held before \(to)"
    }
    var line: String {
        if let p = path.problems.first { return p }
        if let r = heldReasons.first { return r + (heldReasons.count > 1 ? " · +\(heldReasons.count - 1) more" : "") }
        let rollbacks = path.environments.filter { $0.rollback != nil }.count
        return "C15: \(rollbacks) rollback wire\(rollbacks == 1 ? "" : "s") · C14: secrets by reference only · \(readOnly ? "read-only reference" : savedFiles.isEmpty ? PromotionPath.file : "saved " + savedFiles.joined(separator: ", "))"
    }

    var palette: [(String, [BuildPaletteItem])] {
        let editable = !readOnly
        let env = selectedEnvironment
        let wire = selectedWire
        return [
            ("Zones", [
                BuildPaletteItem(id: "env.staging", kind: .finish, label: "Staging zone", sub: "hosted · Kargo", enabled: editable) { [weak self] in self?.addEnvironment(kind: "staging", title: "Staging 2") },
                BuildPaletteItem(id: "env.vm", kind: .finish, label: "Customer VM zone", sub: "install.sh", enabled: editable) { [weak self] in self?.addEnvironment(kind: "customer-vm", title: "Customer VM 2") },
            ]),
            ("In a zone", [
                BuildPaletteItem(id: "secret", kind: .write, label: "Secret block", sub: "a name and a reference, never a value", enabled: editable && env != nil) { [weak self] in
                    guard let self, let e = env else { return }
                    let n = self.path.packageEnv.first { n in PromotionPath.looksSecret(n) && !(self.path.environment(e)?.secrets.contains { $0.name == n } ?? false) } ?? "NEW_SECRET"
                    let store = self.path.environment(e)?.kind == "local" ? "keychain" : "cluster-secret"
                    self.addSecret(SecretRef(name: n, ref: "\(store):\(self.path.projectName.lowercased().replacingOccurrences(of: " ", with: "-"))/\(n.lowercased())"), to: e)
                },
                BuildPaletteItem(id: "config", kind: .code, label: "Config", sub: "region, tenant, compute", enabled: editable && env != nil) { [weak self] in
                    guard let self, let e = env else { return }
                    self.setConfig("region", "us-west", in: e)
                },
            ]),
            ("On a wire", [
                BuildPaletteItem(id: "canary", kind: .gate, label: "Canary block", sub: "a % dial and an error bar", enabled: editable && wire != nil) { [weak self] in
                    guard let w = wire else { return }
                    self?.setCanary(w.canary ?? Canary(), from: w.from, to: w.to)
                },
                BuildPaletteItem(id: "soak", kind: .gate, label: "Soak chip", sub: "ran ≥ 24 h upstream", enabled: editable && wire != nil) { [weak self] in
                    guard let w = wire else { return }
                    self?.addCondition(.soak(hours: 24), from: w.from, to: w.to)
                },
                BuildPaletteItem(id: "approval", kind: .person, label: "Approval chip", sub: "approved by a role card", enabled: editable && wire != nil) { [weak self] in
                    guard let self, let w = wire, let card = self.path.team?.roles.first?.id else { self?.refuse("Add a role card on Agents › Team first."); return }
                    self.addCondition(.approvedBy(card: card), from: w.from, to: w.to)
                },
            ]),
            ("Always on every wire", [
                BuildPaletteItem(id: "required", kind: .gate, label: "Exam bar · package check · trials gate", sub: "they never come off", enabled: false) {},
            ]),
        ]
    }
}

public struct PromotionPathView: View {
    @Bindable var model: PromotionPathModel
    let theme: ThemeName
    var snapshot = false
    public init(model: PromotionPathModel, theme: ThemeName = .daylight) { self.model = model; self.theme = theme }
    init(model: PromotionPathModel, theme: ThemeName, snapshot: Bool) { self.model = model; self.theme = theme; self.snapshot = snapshot }

    public var body: some View {
        let t = theme.tokens
        let w = model.nextWire
        BuildPlaceShell(workbench: model.workbench, palette: model.palette, showsFile: $model.showsFile, fileText: model.fileText,
                        help: "Zones are environments. Every promotion carries the exam bar, the package check and the trials gate; a rollback wire can't be deleted (C15). Secrets sit in zones by reference, never in the package (C14).",
                        message: model.message, snapshot: snapshot) {
            EmptyView()
        } inspector: {
            PromotionPathInspector(model: model, scrolls: !snapshot, interactive: !snapshot)
        } runBar: {
            BuildPlaceRunBar(tone: model.tone, headline: model.headline, line: model.line,
                             buttons: [("Roll back", !model.readOnly && model.selectedEnvironment.flatMap { model.path.current($0) } != nil,
                                        { if let e = model.selectedEnvironment { model.rollBack(e) } }),
                                       (w.map { "Promote to \(model.path.environment($0.to)?.name ?? $0.to)" } ?? "Promote", !model.readOnly && w != nil && model.heldReasons.isEmpty, { model.promote() })],
                             interactive: !snapshot)
        }
        .environment(\.wbTheme, t)
        .environment(\.colorScheme, t.isDark ? .dark : .light)
    }
}

struct PromotionPathInspector: View {
    @Bindable var model: PromotionPathModel
    var scrolls = true
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        let p = model.path
        if case .wire(let id) = model.workbench.selection, id.hasPrefix("rollback:"), let e = p.environment(String(id.dropFirst("rollback:".count))) {
            rollback(e, p)
        } else if let w = model.selectedWire {
            wire(w, p)
        } else if case .block(let b) = model.workbench.selection, let s = PromotionPath.secret(of: b), let ref = p.environment(s.env)?.secrets.first(where: { $0.name == s.name }) {
            secret(ref, in: s.env, p)
        } else if let id = model.selectedEnvironment, let e = p.environment(id) {
            zone(e, p)
        } else {
            BuildInspector(kicker: "Path", title: p.projectName, scrolls: scrolls) {
                Text("Select a zone, a promotion wire, a canary, a rollback wire or a secret block.").wbFont(12.5).foregroundStyle(t.text2.color)
            }
        }
    }

    private func zone(_ e: ShipEnvironment, _ p: PromotionPath) -> some View {
        BuildInspector(kicker: "Zone · \(e.kind)", tag: p.readOnly ? "read-only" : nil, title: e.name, scrolls: scrolls) {
            slot("Name") { FieldBox(text: e.name, interactive: interactive && !p.readOnly) { model.rename(e.id, $0) } }
            InspectorRow(key: "Runs", value: e.kind == "local" ? "the design, on the emulator" : p.current(e.id).map { "\($0.version) · \($0.how)" } ?? "nothing yet")
            if e.kind != "local" { InspectorRow(key: "Previous freight", value: p.previousFreight(e.id) ?? "none yet") }
            if let r = e.rollback {
                InspectorRow(key: "Rolls back to", value: r == EnvironmentsModel.previousFreight ? "the previous freight" : p.environment(r)?.name ?? r)
            }
            slot("Secrets (\(e.secrets.count))") {
                ForEach(e.secrets) { s in InspectorRow(key: s.name, value: PromotionPath.store(s.ref)) }
                if e.secrets.isEmpty { Text("No secret blocks. Add one from the palette: a name and where the value is kept.").wbFont(11.5).foregroundStyle(t.text2.color) }
            }
            slot("Config") {
                ForEach(e.config, id: \.0) { kv in InspectorRow(key: kv.0, value: kv.1.string ?? kv.1.text) }
                if e.config.isEmpty { Text("No settings.").wbFont(11.5).foregroundStyle(t.text2.color) }
            }
            let held = p.wires.filter { $0.to == e.id }
            ForEach(held) { w in
                if let c = model.pkg {
                    let why = p.blocked(from: w.from, to: w.to, version: c.version, composer: c, now: model.now())
                    BuildPlaceNote(tone: why.isEmpty ? .good : .caution, title: why.isEmpty ? "\(c.version) may come in from \(p.environment(w.from)?.name ?? w.from)" : "Held: \(why.count) reason\(why.count == 1 ? "" : "s")",
                                   text: why.isEmpty ? w.chips : why.prefix(4).joined(separator: "\n"))
                }
            }
            if let run = p.canaryRunning(e.id) { canaryEnd(e, run, p) }
            let h = p.history(e.id)
            if !h.isEmpty {
                slot("Freight") { ForEach(Array(h.suffix(5).enumerated()), id: \.offset) { _, f in InspectorRow(key: f.version, value: "\(f.how) · \(f.at.prefix(16))") } }
            }
            if interactive && !p.readOnly && e.kind != "local" { SmallButton(title: "Remove the zone", destructive: true) { model.removeEnvironment(e.id) } }
        }
    }

    private func wire(_ w: PromotionWire, _ p: PromotionPath) -> some View {
        BuildInspector(kicker: "Promotion wire", tag: p.readOnly ? "read-only" : nil, title: "\(p.environment(w.from)?.name ?? w.from) → \(p.environment(w.to)?.name ?? w.to)", scrolls: scrolls) {
            slot("Condition chips") {
                ForEach(w.conditions, id: \.self) { c in
                    HStack {
                        Text(c.chip).wbFont(12.5, .semibold).foregroundStyle(t.text.color)
                        Spacer()
                        if c.isRequired { Text("always").wbFont(11).foregroundStyle(t.text3.color) }
                        else if interactive && !p.readOnly { SmallButton(title: "Off", destructive: true) { model.removeCondition(c, from: w.from, to: w.to) } }
                    }
                }
            }
            ForEach(w.conditions.compactMap { c -> String? in if case .approvedBy(let card) = c { return card }; return nil }, id: \.self) { card in
                approval(card, w, p)
            }
            BuildPlaceNote(tone: .good, title: "The trials gate stays", text: "Promotion along any wire needs the Ship-gate trials passed in real mode (T7), the exam bar in real mode and a clean package check.")
            slot("Canary") {
                if let c = w.canary {
                    CanaryDial(canary: c, interactive: interactive && !p.readOnly) { model.setCanary($0, from: w.from, to: w.to) }
                } else {
                    Text("No canary: the freight takes all the traffic at once.").wbFont(11.5).foregroundStyle(t.text2.color)
                    if interactive && !p.readOnly { SmallButton(title: "Add a canary") { model.setCanary(Canary(), from: w.from, to: w.to) } }
                }
            }
            if let c = model.pkg {
                let why = p.blocked(from: w.from, to: w.to, version: c.version, composer: c, now: model.now())
                BuildPlaceNote(tone: why.isEmpty ? .good : .caution, title: why.isEmpty ? "\(c.version) may go along it now" : "\(c.version) held",
                               text: why.isEmpty ? "Promote from the run bar." : why.prefix(5).joined(separator: "\n"))
            }
            if interactive && !p.readOnly { SmallButton(title: "Take the wire off", destructive: true) { model.disconnect(w.from, w.to) } }
        }
    }

    /// LAB-2788 · "Approve as…": a person on the chip's card approves the composer's version into the wire's target.
    @ViewBuilder private func approval(_ card: String, _ w: PromotionWire, _ p: PromotionPath) -> some View {
        let name = p.team?.role(card)?.name ?? card
        slot("Approved by \(name)") {
            if let by = model.approved(card, into: w.to) {
                BuildPlaceNote(tone: .good, title: "Approved", text: "\(p.team?.person(by)?.name ?? by) approved \(model.pkg?.version ?? "the package") for \(p.environment(w.to)?.name ?? w.to).")
            } else {
                ChoiceBox(title: "Approve as…", options: model.approvers(card).map { Option(id: $0.id, label: $0.name) },
                          interactive: interactive && !p.readOnly && model.pkg != nil) { model.approve(as: $0, for: w.to) }
                    .accessibilityIdentifier("path.approve.\(card)")
                Text("Recorded in \(PromotionPath.approvalsFile); the chip opens once someone on \(name) approves this version.")
                    .wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// LAB-2788 · a running canary ends from the runtime feed when there is one, else from the error rate typed here.
    @ViewBuilder private func canaryEnd(_ e: ShipEnvironment, _ run: Freight, _ p: PromotionPath) -> some View {
        slot("Canary · \(run.version)") {
            switch model.canaryReading(e.id) {
            case .success(let r)?:
                BuildPlaceNote(tone: r.isFinal ? .good : .caution, title: "Runtime feed: \(TeamDesign.fmt((r.errorRate * 1000).rounded() / 10))% errors",
                               text: r.source + (r.phase.map { " · \($0)" } ?? "") + (r.version.map { " · \($0)" } ?? ""))
                SmallButton(title: "End the canary from the feed", primary: true, interactive: interactive && !p.readOnly) { model.finishCanaryFromFeed(e.id) }
                    .accessibilityIdentifier("path.canary.feed")
            case .failure(let err)?:
                BuildPlaceNote(tone: .bad, title: "Runtime feed unreadable", text: (err as? LocalizedError)?.errorDescription ?? "\(err)")
            case nil:
                Text("No runtime feed (\(CanaryFeed.file(e.id))): type the error rate the canary saw.").wbFont(11.5).foregroundStyle(t.text2.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            FieldBox(text: "", placeholder: "observed errors, e.g. 1.5%", mono: true, interactive: interactive && !p.readOnly) { s in
                if let v = Double(s.trimmingCharacters(in: CharacterSet(charactersIn: "% "))) { model.finishCanary(e.id, errorRate: v / 100) }
            }
            .accessibilityIdentifier("path.canary.manual")
        }
    }

    private func rollback(_ e: ShipEnvironment, _ p: PromotionPath) -> some View {
        BuildInspector(kicker: "Rollback wire · C15", tag: p.readOnly ? "read-only" : nil, title: "\(e.name) rolls back", scrolls: scrolls) {
            BuildPlaceNote(tone: .good, title: "Always there", text: "\(e.name) is promoted into, so it always has a way back. The wire can be pointed elsewhere, never deleted.")
            slot("Goes back to") {
                ChoiceBox(title: e.rollback == EnvironmentsModel.previousFreight ? "the previous freight" : p.environment(e.rollback ?? "")?.name ?? "—",
                          options: [Option(id: EnvironmentsModel.previousFreight, label: "the previous freight")] + p.environments.filter { $0.id != e.id }.map { Option(id: $0.id, label: $0.name) },
                          interactive: interactive && !p.readOnly) { model.setRollback(e.id, to: $0) }
            }
            InspectorRow(key: "Now runs", value: p.current(e.id)?.version ?? "nothing")
            InspectorRow(key: "Would go back to", value: e.rollback == EnvironmentsModel.previousFreight ? (p.previousFreight(e.id) ?? "nothing yet") : (p.current(e.rollback ?? "")?.version ?? "nothing yet"))
            if interactive && !p.readOnly {
                HStack {
                    SmallButton(title: "Roll back now") { model.rollBack(e.id) }
                    SmallButton(title: "Delete the wire", destructive: true) { model.removeRollback(e.id) }
                }
            }
        }
    }

    private func secret(_ s: SecretRef, in env: String, _ p: PromotionPath) -> some View {
        BuildInspector(kicker: "Secret block", tag: p.readOnly ? "read-only" : nil, title: s.name, scrolls: scrolls) {
            InspectorRow(key: "Zone", value: p.environment(env)?.name ?? env)
            InspectorRow(key: "Kept in", value: PromotionPath.store(s.ref))
            InspectorRow(key: "Reference", value: s.ref)
            InspectorRow(key: "Value", value: "never shown, never stored here")
            BuildPlaceNote(tone: .good, title: "C14", text: "A secret sits in an environment, by reference. Dragging it onto the package is refused: pinned parts are copied into the image.")
            if interactive && !p.readOnly { SmallButton(title: "Remove the secret block", destructive: true) { model.removeSecret(s.name, from: env) } }
        }
    }

    private func slot<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).wbFont(12.5, .semibold).foregroundStyle(t.text.color)
            c()
        }
    }
}

/// The canary's % dial and its error bar, stepped with − and +; VoiceOver adjusts the share.
struct CanaryDial: View {
    let canary: Canary
    var interactive = true
    let set: (Canary?) -> Void
    @Environment(\.wbTheme) private var t

    var body: some View {
        let share = min(1, canary.percent / 100)
        HStack(spacing: 12) {
            ZStack {
                Circle().stroke(t.separator.color, lineWidth: 6)
                Circle().trim(from: 0, to: share).rotation(.degrees(-90)).stroke(t.mockInk.color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                Text("\(TeamDesign.fmt(canary.percent))%").wbFont(11, .semibold, mono: true).foregroundStyle(t.text.color)
            }
            .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text("errors ≤ \(TeamDesign.fmt(canary.errorMax * 100))%, then 100%").wbFont(12).foregroundStyle(t.text2.color)
                HStack(spacing: 6) {
                    SmallButton(title: "−", interactive: interactive) { set(Canary(percent: max(1, canary.percent - 5), errorMax: canary.errorMax)) }
                    SmallButton(title: "+", interactive: interactive) { set(Canary(percent: min(99, canary.percent + 5), errorMax: canary.errorMax)) }
                    SmallButton(title: "Off", interactive: interactive) { set(nil) }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Canary share")
        .accessibilityValue("\(TeamDesign.fmt(canary.percent)) percent")
        .accessibilityAdjustableAction { dir in
            guard interactive else { return }
            switch dir {
            case .increment: set(Canary(percent: min(99, canary.percent + 5), errorMax: canary.errorMax))
            case .decrement: set(Canary(percent: max(1, canary.percent - 5), errorMax: canary.errorMax))
            @unknown default: break
            }
        }
        .accessibilityIdentifier("path.canary")
    }
}
