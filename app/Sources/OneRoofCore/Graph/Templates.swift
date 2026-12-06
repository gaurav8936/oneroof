import Foundation

// LAB-2640 · V2 F9 batch 3 (build plan item 63, gap analysis E9, F15) · Templates: recipe types and agent types as a
// `templates/` folder a person can hand to someone else, and read back.
//
//   templates/
//     INDEX.json                       what is in the folder (kind, id, title, file), so a reader needs no listing
//     recipe-types/<id>.yaml           {"template": {kind, id, title, line, crew, when_to_use, chip, source}, "recipe": <recipe file>}
//     agent-types/<id>.yaml            {"template": {kind, id, name, takes, gives, rule, source}, "agent": <agent file, when one is exported>}
//
// Export writes the nine built-in recipe types (their recipe files, exactly the bytes "Start from a type" saves) and
// the built-in agent types, plus, when asked, the project's own recipes and agents as types of their own (the
// software factories' "shared templates across an organisation"; our "New from this", exported). Import reads a folder back, refuses a
// template whose recipe or agent does not read, and an id that a built-in already uses with a different body, and
// creates a recipe or an agent in a project from any template. Files are JSON-as-YAML, two-space indent, sorted keys,
// so an export is stable byte for byte.

public struct RecipeTemplate: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var line: String
    public var crew: String
    public var whenToUse: String
    public var chip: String
    /// `built-in` or `project <name>`.
    public var source: String
    /// The recipe file (as `RecipeCodec` writes it).
    public var recipe: JSONValue
}

public struct AgentTemplate: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var takes: [String]
    public var gives: [String]
    public var rule: String
    public var source: String
    /// The agent file, when the template carries one (a project's agent); a built-in type carries none.
    public var agent: JSONValue?
}

public struct TemplateLibrary: Equatable, Sendable {
    public var recipes: [RecipeTemplate]
    public var agents: [AgentTemplate]
    /// Templates not taken, with why.
    public var refused: [String]
    public init(recipes: [RecipeTemplate] = [], agents: [AgentTemplate] = [], refused: [String] = []) {
        self.recipes = recipes; self.agents = agents; self.refused = refused
    }
    public func recipe(_ id: String) -> RecipeTemplate? { recipes.first { $0.id == id } }
    public func agent(_ id: String) -> AgentTemplate? { agents.first { $0.id == id } }
}

public enum Templates {
    public static let folder = "templates"
    public static let index = "templates/INDEX.json"
    public static let formatVersion = 1

    public struct Refusal: Error, LocalizedError, Equatable { public var message: String; public var errorDescription: String? { message } }

    // MARK: What there is to export

    public static func builtInRecipes() throws -> [RecipeTemplate] {
        try RecipeTypes.all.map { t in
            RecipeTemplate(id: t.id, title: t.title, line: t.line, crew: t.crew.rawValue, whenToUse: t.whenToUse, chip: t.chip, source: "built-in",
                           recipe: try JSONValue(data: RecipeTypes.file(t, id: t.id)))
        }
    }

    public static func builtInAgents() -> [AgentTemplate] {
        AgentType.all.map { AgentTemplate(id: $0.id, name: $0.name, takes: $0.takes.map(\.rawValue), gives: $0.gives.map(\.rawValue), rule: $0.rule, source: "built-in", agent: nil) }
    }

    /// The project's own recipes and agents, as templates (`<id>` kept; the source says where they came from).
    public static func projectTemplates(project: String) -> TemplateLibrary {
        let name = SystemProjectChecks.read(project, "system.yaml")?["name"]?.string ?? (project as NSString).lastPathComponent
        var lib = TemplateLibrary()
        for rel in ProjectCheck.recipeFiles(project) {
            guard let r = SystemProjectChecks.read(project, rel), let id = r["recipe"]?.string ?? r["id"]?.string else { continue }
            lib.recipes.append(RecipeTemplate(id: id, title: r["name"]?.string ?? id, line: r["summary"]?.string ?? "", crew: r["kind"]?.string ?? "system",
                                              whenToUse: r["use_case"]?.string.map { "the \($0) use case" } ?? "", chip: r["name"]?.string ?? id,
                                              source: "project \(name)", recipe: r))
        }
        let dir = (project as NSString).appendingPathComponent("agents")
        for f in ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter({ $0.hasSuffix(".yaml") }).sorted() {
            guard let a = SystemProjectChecks.read(project, "agents/\(f)"), let id = a["id"]?.string else { continue }
            let t = a["type"]?.string.flatMap(AgentType.named)
            lib.agents.append(AgentTemplate(id: id, name: t?.name ?? id, takes: (a["ports"]?["inputs"]?.array ?? []).compactMap { $0["type"]?.string },
                                            gives: (a["ports"]?["outputs"]?.array ?? []).compactMap { $0["type"]?.string }, rule: t?.rule ?? (a["instructions"]?.string ?? ""),
                                            source: "project \(name)", agent: a))
        }
        return lib
    }

    // MARK: Files

    static func json(_ t: RecipeTemplate) -> JSONValue {
        .object(["template": .object(["kind": "recipe-type", "format": .number(Double(formatVersion)), "id": .string(t.id), "title": .string(t.title), "line": .string(t.line),
                                      "crew": .string(t.crew), "when_to_use": .string(t.whenToUse), "chip": .string(t.chip), "source": .string(t.source)]),
                 "recipe": t.recipe])
    }

    static func json(_ t: AgentTemplate) -> JSONValue {
        var o: [String: JSONValue] = ["template": .object(["kind": "agent-type", "format": .number(Double(formatVersion)), "id": .string(t.id), "name": .string(t.name),
                                                           "takes": .array(t.takes.map { .string($0) }), "gives": .array(t.gives.map { .string($0) }),
                                                           "rule": .string(t.rule), "source": .string(t.source)])]
        if let a = t.agent { o["agent"] = a }
        return .object(o)
    }

    static func safeName(_ id: String) -> String { String(id.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "-" }) }

    /// Writes `templates/` into `root` (a project or any folder): built-ins, and the project's own when `project` is
    /// given. Returns the files written, relative to `root`.
    @discardableResult
    public static func export(to root: String, project: String? = nil, builtIns: Bool = true) throws -> [String] {
        var recipes = builtIns ? try builtInRecipes() : []
        var agents = builtIns ? builtInAgents() : []
        if let p = project {
            let own = projectTemplates(project: p)
            recipes += own.recipes.filter { r in !recipes.contains { $0.id == r.id } }
            agents += own.agents.filter { a in !agents.contains { $0.id == a.id } || a.agent != nil }
            // A project agent whose id is also a built-in type's: the project's carries a file, so it wins.
            agents = agents.reduce(into: [AgentTemplate]()) { acc, a in
                if let i = acc.firstIndex(where: { $0.id == a.id }) { if a.agent != nil { acc[i] = a } } else { acc.append(a) }
            }
        }
        var files: [String] = [], rows: [JSONValue] = []
        for t in recipes {
            let rel = "\(folder)/recipe-types/\(safeName(t.id)).yaml"
            try BuildPlaceFiles.write(json(t), project: root, rel: rel)
            files.append(rel)
            rows.append(.object(["kind": "recipe-type", "id": .string(t.id), "title": .string(t.title), "source": .string(t.source), "file": .string(rel)]))
        }
        for t in agents {
            let rel = "\(folder)/agent-types/\(safeName(t.id)).yaml"
            try BuildPlaceFiles.write(json(t), project: root, rel: rel)
            files.append(rel)
            rows.append(.object(["kind": "agent-type", "id": .string(t.id), "title": .string(t.name), "source": .string(t.source), "file": .string(rel)]))
        }
        try BuildPlaceFiles.write(.object(["format": .number(Double(formatVersion)), "templates": .array(rows)]), project: root, rel: index)
        files.append(index)
        if FileManager.default.fileExists(atPath: (root as NSString).appendingPathComponent("data/MANIFEST.yaml")) {
            _ = try? ProjectManifest.refresh(project: root, paths: files,
                                             added: Dictionary(uniqueKeysWithValues: files.map { ($0, ProjectManifest.Entry(path: $0, dataClass: "synthetic", source: "exported by One Roof's templates", licence: "same as One Roof")) }))
        }
        return files
    }

    /// Reads a `templates/` folder (the folder itself, or a root that holds one). Each template is checked: a recipe
    /// must read as a graph, an agent template must name what it takes and gives; an id a built-in uses with a different
    /// recipe is refused (a person renames it), the same body is simply the built-in.
    public static func read(_ path: String) -> TemplateLibrary {
        var dir = path
        if FileManager.default.fileExists(atPath: (path as NSString).appendingPathComponent(folder)) { dir = (path as NSString).appendingPathComponent(folder) }
        var lib = TemplateLibrary()
        let builtIns = (try? builtInRecipes()) ?? []
        func files(_ sub: String) -> [String] {
            let d = (dir as NSString).appendingPathComponent(sub)
            return ((try? FileManager.default.contentsOfDirectory(atPath: d)) ?? []).filter { $0.hasSuffix(".yaml") || $0.hasSuffix(".json") }.sorted().map { (d as NSString).appendingPathComponent($0) }
        }
        for f in files("recipe-types") {
            let name = (f as NSString).lastPathComponent
            guard let d = FileManager.default.contents(atPath: f), let v = try? JSONValue(data: d), let t = v["template"], let id = t["id"]?.string, let r = v["recipe"] else {
                lib.refused.append("\(name): not a recipe template (JSON with template and recipe)"); continue
            }
            do { _ = try RecipeCodec().graph(from: BuildPlaceFiles.data(r)) } catch {
                lib.refused.append("\(name): its recipe does not read: \((error as? LocalizedError)?.errorDescription ?? "\(error)")"); continue
            }
            if let b = builtIns.first(where: { $0.id == id }), !DocTree.equivalent(b.recipe, r) {
                lib.refused.append("\(name): \(id) is a built-in type with a different recipe; rename it to import it"); continue
            }
            lib.recipes.append(RecipeTemplate(id: id, title: t["title"]?.string ?? id, line: t["line"]?.string ?? "", crew: t["crew"]?.string ?? "system",
                                              whenToUse: t["when_to_use"]?.string ?? "", chip: t["chip"]?.string ?? id, source: t["source"]?.string ?? "imported", recipe: r))
        }
        for f in files("agent-types") {
            let name = (f as NSString).lastPathComponent
            guard let d = FileManager.default.contents(atPath: f), let v = try? JSONValue(data: d), let t = v["template"], let id = t["id"]?.string else {
                lib.refused.append("\(name): not an agent template (JSON with template)"); continue
            }
            let takes = t["takes"]?.strings ?? [], gives = t["gives"]?.strings ?? []
            if takes.isEmpty || gives.isEmpty { lib.refused.append("\(name): an agent type says what it takes and gives"); continue }
            lib.agents.append(AgentTemplate(id: id, name: t["name"]?.string ?? id, takes: takes, gives: gives, rule: t["rule"]?.string ?? "",
                                            source: t["source"]?.string ?? "imported", agent: v["agent"]))
        }
        return lib
    }

    /// A new recipe in `project` from a template: `recipes/<id>.yaml`, with the new id (and name) set. Refused on a
    /// read-only project, or when the id is taken.
    @discardableResult
    public static func newRecipe(_ t: RecipeTemplate, id: String, name: String? = nil, project: String) throws -> String {
        try writable(project)
        let rel = "recipes/\(safeName(id)).yaml"
        if FileManager.default.fileExists(atPath: (project as NSString).appendingPathComponent(rel)) { throw Refusal(message: "\(rel) exists: pick another id") }
        let r = t.recipe.setting(["recipe": .string(id), "name": .string(name ?? t.title), "version": 1])
        let g = try RecipeCodec().graph(from: BuildPlaceFiles.data(r))
        let data = try RecipeCodec().file(from: g, preserving: nil)
        let url = URL(fileURLWithPath: project).appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        _ = try? ProjectManifest.refresh(project: project, paths: [rel], added: [rel: .init(path: rel, dataClass: "synthetic", source: "from template \(t.id) (\(t.source))", licence: "same as One Roof")])
        return rel
    }

    /// A new agent in `project` from a template: the template's agent file when it has one, else a skeleton of its type.
    @discardableResult
    public static func newAgent(_ t: AgentTemplate, id: String, project: String) throws -> String {
        try writable(project)
        let rel = "agents/\(safeName(id)).yaml"
        if FileManager.default.fileExists(atPath: (project as NSString).appendingPathComponent(rel)) { throw Refusal(message: "\(rel) exists: pick another id") }
        let body: JSONValue = (t.agent ?? .object(["type": .string(t.id), "instructions": .string(t.rule),
                                                   "ports": .object(["inputs": .array(t.takes.map { .object(["name": .string($0), "type": .string($0)]) }),
                                                                     "outputs": .array(t.gives.map { .object(["name": .string($0), "type": .string($0)]) })])])).setting(["id": .string(id)])
        try BuildPlaceFiles.write(body, project: project, rel: rel)
        _ = try? ProjectManifest.refresh(project: project, paths: [rel], added: [rel: .init(path: rel, dataClass: "synthetic", source: "from template \(t.id) (\(t.source))", licence: "same as One Roof")])
        return rel
    }

    static func writable(_ project: String) throws {
        if SystemProjectChecks.read(project, "system.yaml")?["read_only"]?.bool == true {
            throw Refusal(message: "the project is read-only: copy it to a project of your own to add from a template")
        }
    }
}
