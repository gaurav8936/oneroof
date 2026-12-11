import Foundation

// LAB-3009 · The model-router block (Factory). A code block that sits before a model block and picks, at run time,
// which model plays it, from the router Train wrote (LAB-3008, `train/registry/router.json`). In the recipe file it is
// one role:
//
//     roles:
//       pick_classifier_model:
//         by: code
//         kind: model_router
//         routes: classifier            # the model role it picks for
//         router: train/registry/router.json   # optional (this is the default)
//         step: request-classifier      # optional: the router's step id (default: the routed role's agent)
//         fallback: claude-haiku-4-5    # optional: the incumbent (default: the routed role's own model)
//
// No router, or no model admitted: the fallback (the incumbent), said so. When the run comes back to the block after
// a check failed (a send-back wire from the check), it escalates: the strongest model not yet tried; when none is
// left, the case goes to a person. Every decision is written as the block's step: which model, why, the candidates
// and why each was or was not picked, so it shows in the run's steps (Emulator › Run a case) and its work record.

public enum ModelRouterBlock {
    public static let kind = "model_router"
    public static let defaultRouter = "train/registry/router.json"

    public struct Config: Equatable, Sendable {
        public var routes: String
        public var routerPath: String
        public var step: String
        public var fallback: String
    }

    /// The block's settings, from its role and the routed role's (nil when `routes` names no role).
    public static func config(role def: JSONValue, roles: JSONValue) -> Config? {
        guard let routes = def["routes"]?.string, let target = roles[routes] else { return nil }
        return Config(routes: routes, routerPath: def["router"]?.string ?? defaultRouter,
                      step: def["step"]?.string ?? target["agent"]?.string ?? routes,
                      fallback: def["fallback"]?.string ?? target["model"]?.string ?? "")
    }

    /// The router at `path` (relative to the project root), if Train has written one.
    public static func router(projectRoot: String, path: String) -> RouterModelV0? {
        let p = path.hasPrefix("/") ? path : (projectRoot as NSString).appendingPathComponent(path)
        guard let d = FileManager.default.contents(atPath: p) else { return nil }
        return try? JSONDecoder().decode(RouterModelV0.self, from: d)
    }

    /// The decision for one case. `tried`: models whose check already failed on it.
    public static func decide(_ c: Config, router: RouterModelV0?, tried: [String] = []) -> RouterDecision {
        if let router { return router.decide(step: c.step, fallback: c.fallback.isEmpty ? nil : c.fallback, tried: tried) }
        let considered = [RouterDecision.Considered(model: c.fallback, state: "incumbent", lcb: nil, meanCost: nil, n: 0, note: "the routed block's own model")]
        if tried.isEmpty || !tried.contains(c.fallback) {
            return RouterDecision(step: c.step, model: c.fallback, why: "no trained router at \(c.routerPath): the incumbent (train one in Train › Router)",
                                  fallback: true, escalated: !tried.isEmpty, tried: tried, considered: considered, exhausted: false)
        }
        return RouterDecision(step: c.step, model: c.fallback, why: "no trained router and the incumbent failed its check: the case goes to a person",
                              fallback: true, escalated: true, tried: tried, considered: considered, exhausted: true)
    }

    /// The step's one-line summary.
    public static func summary(_ d: RouterDecision, routes: String) -> String {
        (d.exhausted ? "no model left for \(routes): " : "\(routes) → \(d.model): ") + d.why
    }
}

extension CaseRun {
    /// LAB-3009: the model-router block on the emulator. Its choice is real code over the router file; the routed model
    /// block then answers from its recordings as always (a recording never depends on the routed model).
    mutating func modelRouter(_ role: String, _ def: JSONValue) {
        let t0 = Date()
        guard let c = ModelRouterBlock.config(role: def, roles: recipe["roles"] ?? .null) else {
            step(role, kind: "model router", def: def, t0: t0, summary: "routes names no role of this recipe: nothing routed",
                 decidedBy: "code", mode: "real", result: "skipped")
            return
        }
        var tried = routedTried[c.routes] ?? []
        if let before = routedModels[c.routes], !tried.contains(before) { tried.append(before) }   // back here: its check failed
        routedTried[c.routes] = tried
        let r = ModelRouterBlock.router(projectRoot: engine.project.root, path: c.routerPath)
        let d = ModelRouterBlock.decide(c, router: r, tried: tried)
        if !d.exhausted { routedModels[c.routes] = d.model }
        let out: JSONValue = .object(["model": .string(d.model), "routes": .string(c.routes), "decision": d.json])
        answered = ["model": .string(d.model)]
        step(role, kind: "model router", def: def, t0: t0, summary: ModelRouterBlock.summary(d, routes: c.routes),
             input: .object(["step": .string(c.step), "router": .string(r == nil ? "none" : c.routerPath), "tried": .array(tried.map { .string($0) })]),
             output: out, decidedBy: "code", mode: "real", result: d.exhausted ? "escalate" : "ok")
    }
}
