import SwiftUI
import AppKit
import OneRoofCore

// V2 F9 batch 4 · The Factory Library's "Templates…" and "Import…" buttons (batch 3 left templates and blueprint import
// in the core and the CLI only). Both open a preview panel over the Library:
//   Templates…  every recipe type (the built-ins, the project's own, "Draw this repo") and agent type, the selected
//               one's graph drawn small with what it holds; "Create in project" writes `recipes/<id>.yaml` (or
//               `agents/<id>.yaml`) and opens it; "Export templates…" writes a `templates/` folder anywhere;
//               "Read a templates folder…" adds another folder's templates (refusals listed with why).
//   Import…     a file: a factory blueprint, a lab plug-in, a Python state graph or a crew. The preview draws the draft
//               with its ghosts and lists what is left to decide (in the source's own words) and what was ignored;
//               "Save draft" writes the recipe and its layout sidecar (ghosts kept) and opens it in the Designer,
//               where the decisions are made on the canvas.
// Nothing is written until the person presses a button, and a read-only project refuses with the reason.

@Observable
public final class LibraryImportModel {
    public enum Mode: Equatable, Sendable { case templates, draft }
    public enum Selection: Hashable, Sendable { case recipe(String), agent(String) }

    public let project: String?
    public private(set) var mode: Mode
    public private(set) var library = TemplateLibrary()
    public var selected: Selection?
    public private(set) var message: String?
    public private(set) var messageIsError = false
    /// The draft being previewed (Import…).
    public private(set) var draftTitle = ""
    public private(set) var draftSource = ""
    public private(set) var draftGraph: Graph?
    public private(set) var open: [(kind: String, target: String, said: String)] = []
    public private(set) var ignored: [String] = []
    @ObservationIgnored var blueprint: FactoryBlueprintImport?
    @ObservationIgnored var code: CodeImport?
    @ObservationIgnored var thumbs: [String: WorkbenchModel] = [:]
    /// What was written last (relative to the project), for the host to open.
    public private(set) var created: String?

    init(project: String?, mode: Mode) { self.project = project; self.mode = mode }

    /// The templates panel: built-ins, the project's own and "Draw this repo".
    public static func templates(project: String?) -> LibraryImportModel {
        let m = LibraryImportModel(project: project, mode: .templates)
        var lib = TemplateLibrary(recipes: (try? Templates.builtInRecipes()) ?? [], agents: Templates.builtInAgents())
        if let p = project {
            let own = Templates.projectTemplates(project: p)
            lib.recipes += own.recipes.filter { r in !lib.recipes.contains { $0.id == r.id } }
            lib.agents += own.agents.filter { a in !lib.agents.contains { $0.id == a.id } }
        }
        lib.recipes.append(DrawRepo.template)
        m.library = lib
        m.selected = lib.recipes.first.map { .recipe($0.id) }
        return m
    }

    /// The import panel for a file's text.
    public static func draft(text: String, filename: String, project: String?) -> LibraryImportModel {
        let m = LibraryImportModel(project: project, mode: .draft)
        m.read(text: text, filename: filename)
        return m
    }

    /// What a file (or a templates folder) is, read into this panel.
    public static func open(_ url: URL, project: String?) -> LibraryImportModel {
        var dir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &dir), dir.boolValue {
            let m = templates(project: project)
            m.addFolder(url)
            return m
        }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            let m = LibraryImportModel(project: project, mode: .draft)
            m.message = "\(url.lastPathComponent) does not read as text"; m.messageIsError = true
            return m
        }
        return draft(text: text, filename: url.lastPathComponent, project: project)
    }

    func read(text: String, filename: String) {
        mode = .draft
        blueprint = nil; code = nil; draftGraph = nil; open = []; ignored = []
        // A factory blueprint has a name and stages; anything else is code.
        if let b = try? FactoryBlueprintImport.read(text) {
            blueprint = b
            draftTitle = b.graph.settings["name"]?.string ?? b.recipeId
            draftSource = "factory blueprint · \(filename)"
            draftGraph = b.graph
            open = b.unknowns.map { ($0.kind.rawValue, $0.target, $0.said) }
            ignored = b.ignored
            return
        }
        do {
            let c = try CodeImport.read(text, filename: filename)
            code = c
            draftTitle = c.title
            draftSource = "\(c.format.title) · \(filename)"
            draftGraph = c.graph
            open = c.unknowns.map { ($0.kind.rawValue, $0.target, $0.said) }
            ignored = c.ignored
        } catch {
            message = "\(filename): " + ((error as? LocalizedError)?.errorDescription ?? "\(error)") + " — or a factory blueprint (a name and stages)"
            messageIsError = true
        }
    }

    public var recipeId: String { blueprint?.recipeId ?? code?.recipeId ?? "" }

    /// Adds another folder's templates (its refusals listed).
    public func addFolder(_ url: URL) {
        let other = Templates.read(url.path)
        library.recipes += other.recipes.filter { r in !library.recipes.contains { $0.id == r.id } }
        library.agents += other.agents.filter { a in !library.agents.contains { $0.id == a.id } }
        library.refused += other.refused
        message = "Read \(other.recipes.count) recipe and \(other.agents.count) agent template(s) from \(url.lastPathComponent)" + (other.refused.isEmpty ? "" : "; \(other.refused.count) refused")
        messageIsError = !other.refused.isEmpty
    }

    public var selectedRecipe: RecipeTemplate? { if case .recipe(let id) = selected { return library.recipe(id) }; return nil }
    public var selectedAgent: AgentTemplate? { if case .agent(let id) = selected { return library.agent(id) }; return nil }

    /// The graph the preview draws: the selected recipe template's, or the draft's (with its ghosts).
    public var previewGraph: Graph? {
        if mode == .draft { return draftGraph }
        guard let r = selectedRecipe else { return nil }
        return try? RecipeCodec().graph(from: BuildPlaceFiles.data(r.recipe))
    }

    func thumb(size: CGSize) -> WorkbenchModel? {
        guard let g = previewGraph else { return nil }
        let key = (mode == .draft ? "draft:" : "t:") + (selectedRecipe?.id ?? recipeId)
        if let m = thumbs[key] { return m }
        let m = WorkbenchModel(graph: g, layout: TidyLayout(.d61(for: g)).layout(g), title: key)
        m.checks = []
        m.viewport = MiniGraph.canvas(for: size)
        m.fit()
        thumbs[key] = m
        return m
    }

    func refuse(_ s: String) { message = s; messageIsError = true }

    /// Creates the selected template in the project under `id` (default: the template's id, made fresh).
    @discardableResult
    public func createSelected(id: String? = nil) -> String? {
        guard let p = project else { refuse("Open a project of your own to create from a template"); return nil }
        do {
            if let r = selectedRecipe {
                let rid = id ?? FactoryLibrary.freshId(r.id, project: p)
                created = try Templates.newRecipe(r, id: rid, project: p)
            } else if let a = selectedAgent {
                var aid = id ?? a.id, i = 2
                while FileManager.default.fileExists(atPath: (p as NSString).appendingPathComponent("agents/\(aid).yaml")) { aid = "\(id ?? a.id)-\(i)"; i += 1 }
                created = try Templates.newAgent(a, id: aid, project: p)
            } else { refuse("Pick a template"); return nil }
        } catch { refuse((error as? LocalizedError)?.errorDescription ?? "\(error)"); return nil }
        message = "Created \(created ?? "")"; messageIsError = false
        return created
    }

    /// Writes the draft into the project (recipe + layout sidecar with its ghosts).
    @discardableResult
    public func saveDraft(id: String? = nil) -> String? {
        guard let p = project else { refuse("Open a project of your own to import into it"); return nil }
        do {
            if let b = blueprint {
                if let id, id != b.recipeId { refuse("a factory blueprint saves under its own id (\(b.recipeId))"); return nil }
                created = try b.save(project: p)
            } else if let c = code {
                created = try c.save(project: p, id: id ?? FactoryLibrary.freshId(c.recipeId, project: p))
            } else { refuse("Nothing to save"); return nil }
        } catch { refuse((error as? LocalizedError)?.errorDescription ?? "\(error)"); return nil }
        message = "Saved \(created ?? "") with \(draftGraph?.ghosts.count ?? 0) ghost(s): decide them on the canvas"; messageIsError = false
        return created
    }

    /// Writes a `templates/` folder into `folder` (built-ins and the project's own).
    @discardableResult
    public func export(to folder: String) -> [String] {
        do {
            let files = try Templates.export(to: folder, project: project)
            message = "Exported \(files.count - 1) template(s) to \((folder as NSString).lastPathComponent)/templates"; messageIsError = false
            return files
        } catch { refuse((error as? LocalizedError)?.errorDescription ?? "\(error)"); return [] }
    }
}

public extension FactoryLibraryModel {
    /// Opens the templates panel over the Library.
    func showTemplates() { importer = LibraryImportModel.templates(project: project) }

    /// Opens the import panel for a file (or a templates folder).
    func showImport(_ url: URL) { importer = LibraryImportModel.open(url, project: project) }

    func closeImporter() { importer = nil }

    /// The card for a recipe the panel just wrote (after `refresh()`), for the host to open.
    func card(forCreated rel: String) -> LibraryCard? { cards.first { $0.file == rel || $0.file.map { $0.hasSuffix(rel) } == true } }
}

// MARK: - The panel

struct LibraryImportPanel: View {
    @Bindable var library: FactoryLibraryModel
    @Bindable var model: LibraryImportModel
    var interactive: Bool
    var open: (LibraryCard) -> Void
    @Environment(\.wbTheme) private var t

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.mode == .templates ? "TEMPLATES" : "IMPORT · PREVIEW").wbFont(11, .bold).foregroundStyle(t.text2.color)
                    Text(model.mode == .templates ? "Start from a template, or hand yours to someone else" : model.draftTitle.isEmpty ? "Import a definition" : model.draftTitle)
                        .wbFont(20, .bold).foregroundStyle(t.text.color)
                    if model.mode == .draft, !model.draftSource.isEmpty { Text(model.draftSource).wbFont(12).foregroundStyle(t.text2.color) }
                }
                Spacer()
                SmallButton(title: "Close", interactive: interactive) { library.closeImporter() }.accessibilityIdentifier("library.importer.close")
            }
            .padding(20)
            Divider()
            HStack(alignment: .top, spacing: 0) {
                if model.mode == .templates { list.frame(width: 340); Divider() }
                detail.frame(maxWidth: .infinity, alignment: .topLeading)
            }
            Divider()
            footer.padding(16)
        }
        .background(t.window.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separatorStrong.color, lineWidth: 1))
        .shadow(color: .black.opacity(t.isDark ? 0.5 : 0.18), radius: 24, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library.importer")
    }

    private func row(_ title: String, _ sub: String, _ source: String, _ sel: LibraryImportModel.Selection) -> some View {
        let on = model.selected == sel
        let v = HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).wbFont(13, .semibold).foregroundStyle(t.text.color).lineLimit(1)
                Text(sub).wbFont(11).foregroundStyle(t.text2.color).lineLimit(2)
            }
            Spacer(minLength: 4)
            Text(source == "built-in" ? "BUILT-IN" : "YOURS").wbFont(9.5, .bold).foregroundStyle((source == "built-in" ? t.text3 : t.accentText).color)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(on ? t.accent.color.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 9))
        return Group { if interactive { Button { model.selected = sel } label: { v }.buttonStyle(.plain) } else { v } }
    }

    private var list: some View {
        Scrolling(enabled: interactive) {
            VStack(alignment: .leading, spacing: 2) {
                Text("RECIPE TYPES").wbFont(10.5, .bold).foregroundStyle(t.text3.color).padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 4)
                ForEach(model.library.recipes) { r in row(r.title, r.line, r.source, .recipe(r.id)) }
                Text("AGENT TYPES").wbFont(10.5, .bold).foregroundStyle(t.text3.color).padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 4)
                ForEach(model.library.agents.prefix(interactive ? 200 : 6)) { a in row(a.name, "\(a.takes.joined(separator: ", ")) → \(a.gives.joined(separator: ", "))", a.source, .agent(a.id)) }
                if !interactive && model.library.agents.count > 6 { Text("… \(model.library.agents.count - 6) more").wbFont(11).foregroundStyle(t.text3.color).padding(.horizontal, 10) }
            }
            .padding(8)
        }
    }

    @ViewBuilder private var detail: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let thumb = model.thumb(size: CGSize(width: 760, height: 260)) {
                MiniGraph(model: thumb).frame(height: 260)
                    .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 10))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(t.separator.color, lineWidth: 1))
            }
            if model.mode == .templates {
                if let r = model.selectedRecipe {
                    Text(r.title).wbFont(16, .bold).foregroundStyle(t.text.color)
                    Text(r.line).wbFont(13).foregroundStyle(t.text.color)
                    if !r.whenToUse.isEmpty { (Text("When to use: ").bold() + Text(r.whenToUse)).wbFont(12.5).foregroundStyle(t.text2.color) }
                    if let g = model.previewGraph { Text(CostMix.of(g).line + " · \(g.wires.count) wires").wbFont(12, mono: true).foregroundStyle(t.text2.color) }
                } else if let a = model.selectedAgent {
                    Text(a.name).wbFont(16, .bold).foregroundStyle(t.text.color)
                    HStack(spacing: 6) { PillChip(text: a.takes.joined(separator: ", "), mono: true); Text("→").foregroundStyle(t.text2.color); PillChip(text: a.gives.joined(separator: ", "), mono: true) }
                    (Text("Rule: ").bold() + Text(a.rule)).wbFont(12.5).foregroundStyle(t.text.color)
                    Text(a.agent == nil ? "A type: Create makes an agent file with its ports to fill in." : "Carries an agent file: Create copies it.").wbFont(12).foregroundStyle(t.text2.color)
                }
                if !model.library.refused.isEmpty {
                    ForEach(model.library.refused, id: \.self) { r in Text("✕ " + r).wbFont(11.5).foregroundStyle(t.needsText.color) }
                }
            } else {
                if model.draftGraph != nil {
                    let g = model.draftGraph!
                    Text("\(g.blocks.count) blocks · \(g.wires.count) wires · \(g.ghosts.count) ghost(s) · saves as recipes/\(model.recipeId).yaml")
                        .wbFont(12, mono: true).foregroundStyle(t.text2.color)
                    Text("LEFT TO DECIDE · \(model.open.count)").wbFont(10.5, .bold).foregroundStyle(t.text3.color)
                    ForEach(Array(model.open.enumerated()), id: \.offset) { _, u in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(u.kind).wbFont(10.5, .bold, mono: true).foregroundStyle(t.mockInk.color)
                                .padding(.horizontal, 5).padding(.vertical, 1).background(t.mockFill.color, in: RoundedRectangle(cornerRadius: 4))
                            Text(u.target).wbFont(12, .semibold, mono: true).foregroundStyle(t.text.color)
                            Text(u.said).wbFont(12).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if !model.ignored.isEmpty { (Text("Not used: ").bold() + Text(model.ignored.joined(separator: ", "))).wbFont(12).foregroundStyle(t.text3.color) }
                }
            }
        }
        .padding(20)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let m = model.message {
                Text(m).wbFont(12).foregroundStyle((model.messageIsError ? t.needsText : t.accentText).color).lineLimit(2)
            } else if library.project == nil || library.example {
                Text("The example is read-only: copy it to a project of your own to create or import.").wbFont(12).foregroundStyle(t.text3.color)
            }
            Spacer()
            if model.mode == .templates {
                SmallButton(title: "Read a templates folder…", interactive: interactive) { if let u = Self.pick(folder: true) { model.addFolder(u) } }
                SmallButton(title: "Export templates…", interactive: interactive) { if let u = Self.pick(folder: true) { model.export(to: u.path) } }
                SmallButton(title: "Create in project", primary: true, interactive: interactive) { done(model.createSelected()) }
                    .accessibilityIdentifier("library.importer.create")
            } else {
                SmallButton(title: "Save draft", primary: true, interactive: interactive && model.draftGraph != nil) { done(model.saveDraft()) }
                    .accessibilityIdentifier("library.importer.save")
            }
        }
    }

    private func done(_ rel: String?) {
        guard let rel else { return }
        library.refresh()
        if rel.hasPrefix("recipes/"), let c = library.card(forCreated: rel) { library.closeImporter(); open(c) }
    }

    /// An open panel for a folder or a definition file.
    static func pick(folder: Bool) -> URL? {
        let p = NSOpenPanel()
        p.canChooseDirectories = folder; p.canChooseFiles = !folder; p.allowsMultipleSelection = false
        p.message = folder ? "Choose a folder" : "Choose a factory blueprint, a lab plug-in, a Python state graph or a crew (agents and tasks)"
        return p.runModal() == .OK ? p.url : nil
    }
}
