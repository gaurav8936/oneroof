import Foundation
import CryptoKit

/// Hosted inference is independent of the CLI agent. Endpoints are never free-form credential destinations.
public enum HostedProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case together, fireworks, openrouter
    public var id: String { rawValue }
    /// Owner 2026-12-17: Fireworks is the primary open-weight provider; OpenRouter is the fallback, then Together. A model
    /// offered by several providers defaults to the first one that can start, in this order; price decides only within one.
    public var preference: Int {
        switch self { case .fireworks: return 0; case .openrouter: return 1; case .together: return 2 }
    }
    /// Routes in the default order: provider preference, then price.
    public static func preferred(_ a: HostedModel, _ b: HostedModel) -> Bool {
        (a.provider.preference, a.inputPerMillion) < (b.provider.preference, b.inputPerMillion)
    }
    public var displayName: String {
        switch self { case .together: return "Together AI"; case .fireworks: return "Fireworks"; case .openrouter: return "OpenRouter" }
    }
    public var baseURL: String {
        switch self {
        case .together: return "https://api.together.ai/v1"
        case .fireworks: return "https://api.fireworks.ai/inference/v1"
        case .openrouter: return "https://openrouter.ai/api/v1"
        }
    }
    /// The default model for a new connection: the first verified one.
    public var testedModel: String { verifiedModels.first?.id ?? "" }

    /// LAB-1930 · open-weight coding models this provider serves, each checked with BOTH OpenCode and Goose through the
    /// supervised hosted session (a reply, one real tool call, then a follow-up the agent must answer from memory).
    /// Commercial (closed-weight) models are deliberately absent. Prices are USD per million tokens as listed on the
    /// verified date: Together and OpenRouter from their live catalogues, Fireworks from its model pages.
    public var verifiedModels: [HostedModel] { HostedModel.verified.filter { $0.provider == self } }

    public func verifiedModel(_ id: String) -> HostedModel? { verifiedModels.first { $0.id == id } }
}

/// One verified model × provider row (LAB-1930). The kit carries the same rows (ae/hostedmodels.py); a test keeps them equal.
public struct HostedModel: Equatable, Identifiable, Sendable {
    public let provider: HostedProvider
    public let id: String
    public let displayName: String
    public let inputPerMillion: Double
    public let outputPerMillion: Double
    public let verified: String
    public let priceSource: String
    /// ONR-200 · the context window the provider's own model page states (checked 2026-12-18); nil = not verified, and
    /// OpenCode keeps the kit's fixed 32768.
    public var contextTokens: Int? = nil

    public var priceLabel: String {
        func usd(_ v: Double) -> String { v < 0.1 ? String(format: "$%.3f", v) : String(format: "$%.2f", v) }
        return "\(usd(inputPerMillion)) / \(usd(outputPerMillion)) per M"
    }

    // MODEL-LIST-BEGIN (the table in docs/help/hosted-agents.md; keep in step with the kit's ae/hostedmodels.py)
    public static let verified: [HostedModel] = [
        HostedModel(provider: .together, id: "zai-org/GLM-5.3-Flash", displayName: "GLM-5.3-Flash", inputPerMillion: 0.15, outputPerMillion: 0.5, verified: "2026-10-31",
                    priceSource: "https://api.together.ai/v1/models", contextTokens: 1_000_000),
        HostedModel(provider: .together, id: "deepseek-ai/DeepSeek-V4.1-Flash", displayName: "DeepSeek V4.1 Flash", inputPerMillion: 0.3, outputPerMillion: 1.2, verified: "2026-10-31",
                    priceSource: "https://api.together.ai/v1/models"),
        HostedModel(provider: .together, id: "openai/gpt-oss-120b", displayName: "gpt-oss-120b", inputPerMillion: 0.15, outputPerMillion: 0.6, verified: "2026-10-31",
                    priceSource: "https://api.together.ai/v1/models"),
        HostedModel(provider: .together, id: "MiniMaxAI/MiniMax-M3", displayName: "MiniMax M3", inputPerMillion: 0.3, outputPerMillion: 1.2, verified: "2026-10-31",
                    priceSource: "https://api.together.ai/v1/models"),
        // ONR-79 · Fireworks: the cost/perf lab's open-weight models that passed the coding check (fix a failing test,
        // tool calls, our own run of the unchanged test) on OpenCode AND Goose, 2026-12-16; Standard-tier prices
        // (fireworks.ai/pricing, each model's page) as the lab checked them (2026-12-14/15). Not offered: Inkling 2 Mini (failed on OpenCode twice);
        // Qwen 4 Max (no published open weights: API-only, not an open-weight model).
        HostedModel(provider: .fireworks, id: "accounts/fireworks/models/glm-5p3-flash", displayName: "GLM-5.3-Flash", inputPerMillion: 0.15, outputPerMillion: 0.5, verified: "2026-12-16",
                    priceSource: "https://fireworks.ai/models/fireworks/glm-5p3-flash", contextTokens: 1_040_000),
        HostedModel(provider: .fireworks, id: "accounts/fireworks/models/glm-5p3", displayName: "GLM-5.3", inputPerMillion: 1.4, outputPerMillion: 4.4, verified: "2026-12-16",
                    priceSource: "https://fireworks.ai/models/fireworks/glm-5p3", contextTokens: 1_040_000),
        HostedModel(provider: .fireworks, id: "accounts/fireworks/models/kimi-k3", displayName: "Kimi K3", inputPerMillion: 3, outputPerMillion: 15, verified: "2026-12-16",
                    priceSource: "https://fireworks.ai/models/fireworks/kimi-k3"),
        HostedModel(provider: .fireworks, id: "accounts/fireworks/models/deepseek-v4p1-flash", displayName: "DeepSeek V4.1 Flash", inputPerMillion: 0.3, outputPerMillion: 1.2, verified: "2026-12-16",
                    priceSource: "https://fireworks.ai/models/deepseek-ai/deepseek-v4p1-flash"),
        HostedModel(provider: .fireworks, id: "accounts/fireworks/models/minimax-m3", displayName: "MiniMax M3", inputPerMillion: 0.3, outputPerMillion: 1.2, verified: "2026-12-16",
                    priceSource: "https://fireworks.ai/models/fireworks/minimax-m3"),
        HostedModel(provider: .fireworks, id: "accounts/fireworks/models/minimax-m3p1-flash", displayName: "MiniMax M3.1 Flash", inputPerMillion: 0.15, outputPerMillion: 0.6, verified: "2026-12-16",
                    priceSource: "https://fireworks.ai/models/fireworks/minimax-m3p1-flash"),
        HostedModel(provider: .fireworks, id: "accounts/fireworks/models/inkling-2-small", displayName: "Inkling 2 Small", inputPerMillion: 0.3, outputPerMillion: 1, verified: "2026-12-16",
                    priceSource: "https://fireworks.ai/models/fireworks/inkling-2-small"),
        HostedModel(provider: .fireworks, id: "accounts/fireworks/models/nemotron-lightning-3p5-30b-a3b", displayName: "Nemotron Lightning 3.5", inputPerMillion: 0.05, outputPerMillion: 0.2, verified: "2026-12-16",
                    priceSource: "https://fireworks.ai/models/fireworks/nemotron-lightning-3p5-30b-a3b"),
        HostedModel(provider: .fireworks, id: "accounts/fireworks/models/hy4-flash", displayName: "HY4 Flash", inputPerMillion: 0.07, outputPerMillion: 0.281, verified: "2026-12-16",
                    priceSource: "https://fireworks.ai/models/fireworks/hy4-flash"),
        HostedModel(provider: .fireworks, id: "accounts/fireworks/models/muse-spark-open", displayName: "Muse Spark Open", inputPerMillion: 1.25, outputPerMillion: 4.25, verified: "2026-12-16",
                    priceSource: "https://fireworks.ai/models/fireworks/muse-spark-open"),
        HostedModel(provider: .fireworks, id: "accounts/fireworks/models/gpt-oss-120b", displayName: "gpt-oss-120b", inputPerMillion: 0.15, outputPerMillion: 0.6, verified: "2026-10-31",
                    priceSource: "https://fireworks.ai/models/fireworks/gpt-oss-120b"),
        // ONR-81 · OpenRouter prices refreshed from its live catalogue 2026-12-16 (openrouter.ai/api/v1/models).
        // Devstral 2 (2512) left: OpenRouter no longer serves it (2026-12-16).
        HostedModel(provider: .openrouter, id: "z-ai/glm-5.3-flash", displayName: "GLM-5.3-Flash", inputPerMillion: 0.074, outputPerMillion: 0.24, verified: "2026-10-31",
                    priceSource: "https://openrouter.ai/api/v1/models"),
        HostedModel(provider: .openrouter, id: "qwen/qwen3-coder-next", displayName: "Qwen3-Coder-Next", inputPerMillion: 0.12, outputPerMillion: 0.8, verified: "2026-10-31",
                    priceSource: "https://openrouter.ai/api/v1/models"),
        HostedModel(provider: .openrouter, id: "moonshotai/kimi-k2.7-code", displayName: "Kimi K2.7 Code", inputPerMillion: 0.63, outputPerMillion: 3.5, verified: "2026-10-31",
                    priceSource: "https://openrouter.ai/api/v1/models"),
        HostedModel(provider: .openrouter, id: "deepseek/deepseek-v4.1-flash", displayName: "DeepSeek V4.1 Flash", inputPerMillion: 0.05, outputPerMillion: 0.48, verified: "2026-10-31",
                    priceSource: "https://openrouter.ai/api/v1/models"),
        HostedModel(provider: .openrouter, id: "openai/gpt-oss-120b", displayName: "gpt-oss-120b", inputPerMillion: 0.09, outputPerMillion: 0.36, verified: "2026-10-31",
                    priceSource: "https://openrouter.ai/api/v1/models"),
        HostedModel(provider: .openrouter, id: "minimax/minimax-m3", displayName: "MiniMax M3", inputPerMillion: 0.3, outputPerMillion: 1.2, verified: "2026-10-31",
                    priceSource: "https://openrouter.ai/api/v1/models"),
    ]
    // MODEL-LIST-END

    /// ONR-79 · checked and left out (the help page's "left out" list): never offered for a new session, and a saved
    /// session on one is told why instead of "choose a verified model".
    public static let notOffered: [String: String] = [
        "Qwen/Qwen3-Coder-Next-FP8": "Together AI rejected it (HTTP 400; not served on demand)",
        "moonshotai/Kimi-K2.7-Code": "Together AI rejected it (HTTP 400; not served on demand)",
        "accounts/fireworks/models/inkling-2-mini": "it failed One Roof's coding check on OpenCode",
        "accounts/fireworks/models/qwen4-max": "it has no published open weights (API-only)",
        "mistralai/devstral-2512": "OpenRouter no longer serves it",
    ]

    /// Why `id` can't start a hosted session, in words: left out (with the reason), or not in the provider's list.
    public static func unavailableReason(_ id: String?) -> String {
        if let id, let why = notOffered[id] { return "\(id) is no longer offered: \(why). Pick another model for this session." }
        return "Choose one of the connection's verified models for this hosted session."
    }
}

/// References and explicit limits only. There is deliberately no API-key value property.
public struct HostedConnection: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var provider: HostedProvider
    public var model: String
    public var keyFile: String
    public var inputPerMillion: Double
    public var outputPerMillion: Double
    public var priceChecked: String
    public var priceSource: String?
    public var sessionBudgetUSD: Double
    public var sharedBudgetUSD: Double
    public var maxRequests: Int
    public var maxOutputTokens: Int
    public var maxRequestBytes: Int
    public var maxTurns: Int
    /// ONR-79 review R2 #3 · the owner saved this connection in Settings; an adopted one then keeps the owner's model
    /// and prices instead of following the catalogue (nil on connections saved before).
    public var ownerEdited: Bool?

    public init(id: String = UUID().uuidString, name: String, provider: HostedProvider,
                model: String, keyFile: String) {
        self.id = id; self.name = name; self.provider = provider; self.model = model; self.keyFile = keyFile
        inputPerMillion = 0; outputPerMillion = 0; priceChecked = ""; priceSource = nil
        sessionBudgetUSD = 1; sharedBudgetUSD = 10   // ONR-200: kept for saved settings only; no ceiling is applied
        maxRequests = 80; maxOutputTokens = 8192; maxRequestBytes = 180000; maxTurns = 12
    }

    /// ONR-200 · the context window OpenCode is told for this connection's model (when it summarises, not a stop): the
    /// provider page's verified window. Nil for a model with no verified window (the kit then keeps 32768).
    public var contextTokens: Int? { provider.verifiedModel(model)?.contextTokens }

    /// Models a session on this connection may use: its own model first, then its provider's verified list (LAB-1930).
    public var sessionModels: [String] {
        // ONR-79 review R1 #2: a model that is no longer offered is not offered again, even as the connection's own.
        ([model] + provider.verifiedModels.map(\.id).filter { $0 != model }).filter { HostedModel.notOffered[$0] == nil }
    }

    /// This connection with `id` chosen for one session: same key reference, ceilings and shared ledger, that verified
    /// model's prices. The connection's own price check (today) still gates paid work. Nil for a model the provider's
    /// verified list does not hold.
    public func choosing(model id: String?) -> HostedConnection? {
        guard let id, !id.isEmpty else { return nil }
        if id == model { return self }
        guard let m = provider.verifiedModel(id) else { return nil }
        var c = self
        c.model = m.id; c.inputPerMillion = m.inputPerMillion; c.outputPerMillion = m.outputPerMillion; c.priceSource = m.priceSource
        return c
    }

    /// ONR-58 review R1 #1: the date the launcher sees. Catalogue prices count as checked today (the kit's
    /// `ae.hosted.load` refuses any other date); owner-entered prices keep the date they were checked.
    public func effectivePriceChecked(_ now: Date = Date()) -> String {
        pricesFromVerifiedCatalogue ? Self.today(now) : priceChecked
    }

    /// ONR-58: the model is in its provider's verified catalogue and these are exactly its catalogue prices.
    public var pricesFromVerifiedCatalogue: Bool {
        guard let m = provider.verifiedModel(model) else { return false }
        return m.inputPerMillion == inputPerMillion && m.outputPerMillion == outputPerMillion
    }

    public static func today(_ now: Date = Date()) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = .current; f.dateFormat = "yyyy-MM-dd"
        return f.string(from: now)
    }

    public func configurationErrors(now: Date = Date()) -> [String] {
        var errors: [String] = []
        if UUID(uuidString: id) == nil { errors.append("Connection identity is invalid; create a new connection.") }
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { errors.append("Name this hosted connection.") }
        if model.isEmpty || !model.contains("/") || model.contains(where: { $0.isWhitespace }) { errors.append("Choose an exact provider-specific model ID.") }
        if !keyFile.hasPrefix("/") && !keyFile.hasPrefix("~/") { errors.append("Choose an external credential file; never paste a key value.") }
        if !inputPerMillion.isFinite || !outputPerMillion.isFinite || inputPerMillion <= 0 || outputPerMillion <= 0 {
            errors.append("Enter verified positive input/output prices per million tokens.")
        }
        // ONR-58: prices equal to One Roof's verified catalogue need no check every morning; any other price does.
        if priceChecked != Self.today(now) && !pricesFromVerifiedCatalogue {
            errors.append("Verify this model's prices today before starting paid work.")
        }
        // ONR-200 · owner 2026-12-18: no dollar ceilings ("remove the ceiling entirely"), so the stored session/shared
        // ceiling values are neither checked nor used.
        // ONR-200 · owner 2026-12-18: no limits of One Roof's own (requests, request size, turns); the provider key's
        // limits are the only ones. The reply length is a model setting (Fireworks defaults to 2,048 without it).
        if maxOutputTokens <= 0 { errors.append("Reply length (output tokens per request) must be positive.") }
        return errors
    }
}

public extension Array where Element == HostedConnection {
    /// ONR-147 · a request names an open-weight model by a short name ("glm", "deepseek", "kimi"): the saved connection
    /// that can run a verified model whose id contains it, Fireworks first (ONR-139), then the cheapest. Nil when none.
    func picking(model name: String) -> HostedConnection? {
        let q = name.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return nil }
        let options = flatMap { c -> [HostedConnection] in
            ([c.model] + c.provider.verifiedModels.map(\.id)).filter { $0.lowercased().contains(q) }.compactMap { c.choosing(model: $0) }
        }
        return options.min { ($0.provider.preference, $0.inputPerMillion) < ($1.provider.preference, $1.inputPerMillion) }
    }

    /// The saved connection `id` with the session's model chosen (LAB-1930); nil when either is unknown.
    func resolved(id: String?, model: String?) -> HostedConnection? {
        first(where: { $0.id == id })?.choosing(model: model)
    }
}

/// The runtime installation is shared by connections; every launched session gets its own managed home.
public struct HostedRuntimeConfiguration: Codable, Equatable, Sendable {
    public var pythonExecutable: String
    public var kitDirectory: String
    public var nativeExecutables: [String: String]
    public var storageDirectory: String
    public var baseConfigPath: String?
    public var timeoutSeconds: Double

    public init(pythonExecutable: String, kitDirectory: String, nativeExecutables: [String: String], storageDirectory: String,
                baseConfigPath: String? = nil, timeoutSeconds: Double = 3600) {
        self.pythonExecutable = pythonExecutable; self.kitDirectory = kitDirectory
        self.nativeExecutables = nativeExecutables; self.storageDirectory = storageDirectory
        self.baseConfigPath = baseConfigPath; self.timeoutSeconds = timeoutSeconds
    }
}

public enum HostedSetupError: Error, CustomStringConvertible {
    case invalid([String])
    case failed(String)
    public var description: String {
        switch self { case .invalid(let errors): return errors.joined(separator: " "); case .failed(let message): return message }
    }
}

/// A pure private-file/argv plan; applying it is an explicit, off-main-thread setup operation.
public struct HostedPreparationPlan: @unchecked Sendable {
    public let connectionID: String
    public let agent: AgentKind
    public let model: String
    public let provider: HostedProvider
    public let runDirectory: String
    public let homeDirectory: String
    public let profilePath: String
    public let configPath: String
    public let recordPath: String
    public let executable: String
    public let arguments: [String]
    public let environment: [String: String]
    public let profile: [String: Any]
    public let kitConfig: [String: Any]
}

/// LAB-1931 · what New session needs before a hosted (OpenCode/Goose) session can start: a runtime, a valid saved
/// connection and a supported start. Where it starts is not a condition: ~/Projects or any repository, as for every
/// other agent (the runtime and credential checks happen in `HostedPreparation.plan`).
public enum HostedSheetRules {
    public static func blockedReason(hasRuntime: Bool, connection: HostedConnection?, startSupported: Bool,
                                     repo: String, now: Date = Date()) -> String? {
        if !hasRuntime { return "Configure the hosted runtime in Settings › Seats & accounts" }
        guard let c = connection else { return "Choose a saved hosted connection" }
        if let error = c.configurationErrors(now: now).first { return error }
        if !startSupported { return "Hosted sessions support Now, Next or On demand" }
        return nil
    }
}

public enum HostedPreparation {
    static func fullPath(_ path: String) -> String {
        URL(fileURLWithPath: Workspace.expand(path)).standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// LAB-1931 · the session starts at the whole workspace (~/Projects), as any other agent may.
    static func isWorkspaceRoot(_ root: String, workspace: String = Workspace.projectsRoot) -> Bool {
        fullPath(root) == fullPath(workspace)
    }

    static func inside(_ path: String, _ root: String) -> Bool { path == root || path.hasPrefix(root + "/") }

    public static func plan(connection c: HostedConnection, runtime r: HostedRuntimeConfiguration,
                            agent: AgentKind, repo: String, sharedDocs: String, now: Date = Date(),
                            workspace: String = Workspace.projectsRoot, otherKeyFiles: [String] = [],
                            kitDenyRules: [[String: String]]? = nil, unattended: Bool = false) throws -> HostedPreparationPlan {
        var errors = c.configurationErrors(now: now)
        if !agent.isHosted { errors.append("Choose OpenCode or Goose for a hosted connection.") }
        guard let native = r.nativeExecutables[agent.rawValue], native.hasPrefix("/") else {
            throw HostedSetupError.invalid(errors + ["Choose the pinned native executable for \(agent.displayName)."])
        }
        if !r.pythonExecutable.hasPrefix("/") || !r.kitDirectory.hasPrefix("/") || !r.storageDirectory.hasPrefix("/") {
            errors.append("Runtime Python, kit and private storage paths must be absolute.")
        }
        if !r.timeoutSeconds.isFinite || r.timeoutSeconds <= 0 { errors.append("Set a finite positive session duration.") }
        let root = fullPath(repo), storage = fullPath(r.storageDirectory), credential = fullPath(c.keyFile)
        // LAB-1931: at the workspace root (~/Projects) the runtime, private files and credential may sit inside the
        // session's root, as they do for every other agent. The kit's guard then keeps them off limits: no tool reads
        // the credential or the private files (protected_read), no tool edits the kit, Python or native agent
        // (protected_write). A specific repository that holds them is still refused: use a worktree for the kit.
        let atWorkspace = isWorkspaceRoot(root, workspace: workspace)
        var protectedRead: [String] = [], protectedWrite: [String] = []
        if inside(storage, root) {
            if atWorkspace { protectedRead.append(storage) } else { errors.append("Private launch files must be outside the agent's repository.") }
        }
        for trusted in [native, r.pythonExecutable, r.kitDirectory] {
            let path = fullPath(trusted)
            guard inside(path, root) else { continue }
            if atWorkspace { if !protectedWrite.contains(path) { protectedWrite.append(path) } }
            else { errors.append("Keep the native executable, Python and kit outside this session's repository; use a worktree when editing the kit.") }
        }
        if inside(credential, root) {
            if atWorkspace { protectedRead.append(credential) } else { errors.append("Keep the provider credential outside the agent's repository.") }
        }
        // ONR-78 (+ review R1 #1): the packaged kit's own credentials-folder read rule carries a neutral name (the public
        // build names no key folder, LAB-2164). One Roof puts it back from the owner's own key locations: every folder
        // holding a key it knows (this connection's and every Evals key, wherever the chosen key lives) is protected by
        // path, and by name anywhere in the workspace when it sits inside the workspace.
        let keyGuard = credentialFolderGuard(keyFiles: [c.keyFile] + otherKeyFiles, root: root, workspace: workspace)
        for f in keyGuard.paths where !protectedRead.contains(f) { protectedRead.append(f) }
        // ONR-82 review R1 #1: the chosen key and One Roof's pasted-keys folder are protected wherever they are (a read
        // root such as shared docs or the kit could otherwise hold them). Not the whole storage: the agent's home is there.
        // Review R2 #1: every key file One Roof knows (all connections, Evals), not only the chosen one.
        for f in [credential, fullPath(HostedKeyStore.folder)] + otherKeyFiles.filter { !$0.isEmpty }.map(fullPath)
        where !protectedRead.contains(f) { protectedRead.append(f) }
        if !errors.isEmpty { throw HostedSetupError.invalid(errors) }
        let connectionDir = storage + "/connections/" + c.id
        let run = connectionDir + "/runs/" + UUID().uuidString
        let home = run + "/home", profilePath = run + "/hosted.json", configPath = run + "/ae.config.json"
        let record = run + "/usage.json", docs = fullPath(sharedDocs)
        var profile: [String: Any] = ["provider": c.provider.rawValue, "model": c.model, "key_file": credential,
            "input_per_million": c.inputPerMillion, "output_per_million": c.outputPerMillion, "price_checked": c.effectivePriceChecked(now),
            // ONR-200 · owner 2026-12-18: no limits of One Roof's own ("the limits are set directly in the Fireworks
            // API key"): no dollar ceiling, request count, request size or turn count. The kit still counts requests and
            // writes each answered request's real cost; the connection's spend goes to a fresh ledger (the old
            // aggregate-ledger.json held never-released worst-case reservations and a capped identity).
            "uncapped": true, "ledger": run + "/phase-ledger.json",
            "shared_ledger": connectionDir + "/spend-ledger.json", "max_output_tokens": c.maxOutputTokens]
        if let window = c.contextTokens { profile["context_tokens"] = window }
        // ONR-143: "No waiting: trust and fences" on: the open-weight agent runs shell and edits without asking; the
        // kit's guard plugin still refuses anything outside its roots, protected paths and compound commands.
        if unattended { profile["unattended"] = true }
        var agents: [String: Any] = [:]
        for name in ["claude", "codex", "gemini", "kimi", "antigravity", "opencode", "goose"] {
            agents[name] = ["enabled": name == agent.rawValue, "bin": native]
        }
        var permissions: [String: Any] = ["interactive_review": true, "read_roots": [docs], "write_roots": [docs + "/next-session-handoff"]]
        var deny = keyGuard.patterns.map { ["action": "read", "pattern": $0, "why": "a folder that holds provider keys (One Roof)"] }
        // One Roof review R3 #1: the bundled kit's own credentials-folder rule carries a neutral name, so a credentials
        // folder One Roof holds no key for would lose it. A kit checked out in the workspace (the owner's own) keeps its
        // real read/edit rules: they are added as they are, whatever keys are configured.
        let kitRules = kitDenyRules ?? Self.workspaceKitDenyRules(workspace: workspace)
        for r in kitRules
        where !deny.contains(where: { $0["pattern"] == r["pattern"] && $0["action"] == r["action"] }) { deny.append(r) }
        if !deny.isEmpty { permissions["deny"] = deny }
        // Review R4 (Codex #2 / Antigravity #2): the kit's shell check (cat, rg, …) enforces protected_read paths but
        // not deny patterns, so every folder a "**/<name>/**" rule names is also protected by its real path.
        for f in Self.foldersNamed(by: kitRules.map { $0["pattern"] ?? "" } + keyGuard.patterns, in: workspace)
        where !protectedRead.contains(f) && !inside(root, f) { protectedRead.append(f) }
        if !protectedRead.isEmpty { permissions["protected_read"] = protectedRead }
        if !protectedWrite.isEmpty { permissions["protected_write"] = protectedWrite }
        let config: [String: Any] = ["version": 1, "scope": "user", "install": "link", "profile": "standard", "packs": ["kit"],
            "workspace": ["root": root, "read_first": docs + "/READ-FIRST.md", "docs": "docs", "handoffs": docs + "/next-session-handoff"],
            "agents": agents, "rules": ["user": true],
            "permissions": permissions,
            "tracker": ["adapter": "none"], "notifier": ["adapter": "none"], "knowledge": ["adapter": "none"],
            "journal": ["root": run + "/journal", "commit": false], "hosts": ["oneroof": true],
            "loops": ["scheduler": "none", "enabled": [String]()]]
        // Workspace configuration is never blindly included. An optional reviewed
        // source contributes MCP definitions only through the supervisor setup helper.
        let args = ["-m", "ae.hostedsession", "--agent", agent.rawValue, "--binary", native, "--home", home,
                    "--cwd", root, "--profile", profilePath, "--record", record, "--timeout", String(r.timeoutSeconds)]
        // One Roof review R3 #3: the kit may sit inside the signed app; Python must never write __pycache__ there.
        let env = ["PYTHONPATH": fullPath(r.kitDirectory), "PYTHONDONTWRITEBYTECODE": "1"]
        return HostedPreparationPlan(connectionID: c.id, agent: agent, model: c.model, provider: c.provider,
            runDirectory: run, homeDirectory: home, profilePath: profilePath, configPath: configPath,
            recordPath: record, executable: r.pythonExecutable, arguments: args, environment: env, profile: profile, kitConfig: config)
    }
}

public extension HostedPreparation {
    /// One Roof review R3 #1 · the read/edit deny rules of every agentic-engineering kit checked out in the workspace
    /// (`<ws>/<x>/kit/permissions/*.yaml` or `<ws>/<x>/<y>/kit/permissions/*.yaml`, `- {action: …, pattern: "…", why: …}`
    /// lines). On a Mac with the owner's kit this restores the kit's real folder names; elsewhere it finds nothing.
    /// Review R4 · the real folders under `workspace` (four levels down, skipping hidden, build and dependency folders)
    /// whose name a `**/<name>/**` pattern gives, by full path.
    static func foldersNamed(by patterns: [String], in workspace: String, depth: Int = 4) -> [String] {
        let names = Set(patterns.compactMap { p -> String? in
            guard p.hasPrefix("**/"), p.hasSuffix("/**") else { return nil }
            let n = String(p.dropFirst(3).dropLast(3))
            return n.isEmpty || n.contains("/") || n.contains("*") ? nil : n
        })
        guard !names.isEmpty else { return [] }
        let fm = FileManager.default, skip: Set<String> = ["node_modules", ".build", "build", "dist", "DerivedData", "Pods", ".venv", "venv"]
        var out: [String] = []
        func walk(_ dir: String, _ level: Int) {
            guard level < depth, let items = try? fm.contentsOfDirectory(atPath: dir) else { return }
            for n in items where !n.hasPrefix(".") && !skip.contains(n) {
                let p = dir + "/" + n
                var d: ObjCBool = false
                guard fm.fileExists(atPath: p, isDirectory: &d), d.boolValue else { continue }
                if names.contains(n) { out.append(fullPath(p)); continue }
                walk(p, level + 1)
            }
        }
        walk((Workspace.expand(workspace) as NSString).standardizingPath, 0)
        return out.sorted()
    }

    static func workspaceKitDenyRules(workspace: String) -> [[String: String]] {
        let fm = FileManager.default
        let ws = (Workspace.expand(workspace) as NSString).standardizingPath
        func dirs(_ p: String) -> [String] {
            ((try? fm.contentsOfDirectory(atPath: p)) ?? []).filter { !$0.hasPrefix(".") }.map { p + "/" + $0 }
                .filter { var d: ObjCBool = false; return fm.fileExists(atPath: $0, isDirectory: &d) && d.boolValue }
        }
        let level1 = dirs(ws)
        let roots = level1 + level1.flatMap(dirs)
        let rule = try? NSRegularExpression(pattern: #"^\s*-\s*\{\s*action:\s*(read|edit)\s*,\s*pattern:\s*"([^"]+)""#)
        var out: [[String: String]] = []
        for r in roots {
            let perms = r + "/kit/permissions"
            for f in ((try? fm.contentsOfDirectory(atPath: perms)) ?? []).sorted() where f.hasSuffix(".yaml") {
                guard let text = try? String(contentsOfFile: perms + "/" + f, encoding: .utf8) else { continue }
                // Review R4 (Codex #3): only entries under the top-level `deny:` section (allow / ask entries are not denies).
                var inDeny = false
                for line in text.split(separator: "\n").map(String.init) {
                    if let c = line.first, !c.isWhitespace, c != "#", c != "-" { inDeny = line.hasPrefix("deny:") }
                    guard inDeny else { continue }
                    let ns = line as NSString
                    guard let m = rule?.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { continue }
                    let rr: [String: String] = ["action": ns.substring(with: m.range(at: 1)), "pattern": ns.substring(with: m.range(at: 2)),
                                                "why": "the workspace kit's own rule (One Roof)"]
                    if !out.contains(where: { $0["pattern"] == rr["pattern"] && $0["action"] == rr["action"] }) { out.append(rr) }
                }
            }
        }
        return out
    }

    /// ONR-78 review R1 #1 · the credential folders to keep off limits: `paths` (each key's folder inside the session's
    /// root, never the root itself or a folder that contains it) and `patterns` ("**/<name>/**" for a key folder inside the
    /// workspace, so the same-named folder in any repository is denied too). A name that would cover the session's own
    /// root, or the workspace, gives no pattern.
    static func credentialFolderGuard(keyFiles: [String], root: String, workspace: String = Workspace.projectsRoot)
        -> (paths: [String], patterns: [String]) {
        let ws = fullPath(workspace), home = fullPath(NSHomeDirectory())
        var paths: [String] = [], patterns: [String] = []
        for kf in keyFiles where kf.hasPrefix("/") || kf.hasPrefix("~/") {
            let folder = (fullPath(kf) as NSString).deletingLastPathComponent
            guard folder != "/", folder != home, folder != ws, !inside(root, folder) else { continue }
            if inside(folder, root), !paths.contains(folder) { paths.append(folder) }
            let name = (folder as NSString).lastPathComponent
            guard inside(folder, ws), !name.isEmpty, !name.contains("*"),
                  !(root + "/").contains("/" + name + "/"), !(ws + "/").contains("/" + name + "/") else { continue }
            let pattern = "**/" + name + "/**"
            if !patterns.contains(pattern) { patterns.append(pattern) }
        }
        return (paths, patterns)
    }
}

/// Saved session metadata contains references only, never provider credentials or local bridge tokens.
public struct HostedPreparedLaunch: Codable, Equatable, Sendable {
    public var connectionID: String
    public var agent: AgentKind
    public var provider: HostedProvider
    public var model: String
    public var executable: String
    public var arguments: [String]
    public var environment: [String: String]
    public var homeDirectory: String
    public var profilePath: String
    public var recordPath: String
    public var preparedAt: Date
    public var nativeVersion: String?
    public var profileSHA256: String
}

public extension HostedPreparation {
    typealias Runner = (String, [String], String, [String: String]) -> (Int32, String)

    static func safeEnvironment(_ extra: [String: String]) -> [String: String] {
        let allowed = Set(["PATH", "LANG", "LC_ALL", "TMPDIR", "TERM", "USER", "SHELL", "SSL_CERT_FILE", "SSL_CERT_DIR"])
        var env = ProcessInfo.processInfo.environment.filter { allowed.contains($0.key) }
        if env["PATH"] == nil { env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin" }
        if env["USER"] == nil { env["USER"] = NSUserName() }
        for (key, value) in extra where key == "PYTHONPATH" { env[key] = value }
        env["PYTHONDONTWRITEBYTECODE"] = "1"   // review R3 #3: never into the signed app's bundled kit
        return env
    }

    /// Run on a background queue. It writes scoped private files, installs only the selected home,
    /// and requests local readiness from the Python supervisor without an inference call.
    static func apply(_ p: HostedPreparationPlan, baseMCP: String? = nil, run: Runner? = nil) throws -> HostedPreparedLaunch {
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: p.executable),
              fm.fileExists(atPath: p.environment["PYTHONPATH", default: ""] + "/ae/hostedsession.py") else {
            throw HostedSetupError.failed("Install Python 3.11+ with PyYAML and select a kit containing the hosted-session launcher.")
        }
        guard let key = p.profile["key_file"] as? String, fm.isReadableFile(atPath: key) else {
            throw HostedSetupError.failed("The external credential file is missing or unreadable. Choose its reference in Settings.")
        }
        guard Foundations.childExitCodesReadable else {
            throw HostedSetupError.failed("Child process exit codes are unavailable; hosted setup cannot be verified safely.")
        }
        try fm.createDirectory(atPath: p.runDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.createDirectory(atPath: p.homeDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for (path, object) in [(p.profilePath, p.profile), (p.configPath, p.kitConfig)] {
            let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        }
        var args = p.arguments + ["--prepare", "--config", p.configPath]
        if let baseMCP, !baseMCP.isEmpty { args += ["--base-mcp", fullPath(baseMCP)] }
        let runner: Runner = run ?? { exe, args, cwd, env in Foundations.run(exe, args, cwd: cwd, timeout: 45, environment: env) }
        guard let index = p.arguments.firstIndex(of: "--cwd"), p.arguments.indices.contains(index + 1) else {
            throw HostedSetupError.failed("The hosted launch workspace is missing.")
        }
        let result = runner(p.executable, args, p.arguments[index + 1], safeEnvironment(p.environment))
        // Never surface arbitrary helper output: plugins/binaries could print private data.
        guard result.0 == 0, let raw = result.1.split(separator: "\n").last,
              let object = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
              object["ready"] as? Bool == true, object["agent"] as? String == p.agent.rawValue,
              object["provider"] as? String == p.provider.rawValue, object["model"] as? String == p.model else {
            throw HostedSetupError.failed("Hosted setup did not verify the guard, pinned agent and remaining reservation budget. Check the runtime installation, current prices and connection limits.")
        }
        // ONR-141: OpenCode's plugin package comes from One Roof's read-only cache (built once per version), cloned into
        // this run's own home, instead of a 55 s install on first start. No cache yet: OpenCode installs it as before.
        if p.agent == .opencode, let v = object["version"] as? String {
            var storage = p.runDirectory as NSString   // <storage>/connections/<id>/runs/<run>
            for _ in 0..<4 { storage = storage.deletingLastPathComponent as NSString }
            if HostedDepsCache.apply(cache: HostedDepsCache.cacheDirectory(storage: storage as String, version: v), home: p.homeDirectory) {
                NSLog("One Roof: OpenCode %@ plugin package cloned from the cache into the run home (ONR-141)", v)
            }
        }
        return HostedPreparedLaunch(connectionID: p.connectionID, agent: p.agent, provider: p.provider, model: p.model,
            executable: p.executable, arguments: p.arguments, environment: p.environment, homeDirectory: p.homeDirectory,
            profilePath: p.profilePath, recordPath: p.recordPath, preparedAt: Date(), nativeVersion: object["version"] as? String,
            profileSHA256: SHA256.hash(data: try Data(contentsOf: URL(fileURLWithPath: p.profilePath))).map { String(format: "%02x", $0) }.joined())
    }
}

public extension HostedPreparation {
    /// Catalogue access updates rates only. It does not imply authenticated inference or a billing balance.
    static func refreshPrices(connection c: HostedConnection, runtime r: HostedRuntimeConfiguration,
                              repo: String, run: Runner? = nil) throws -> HostedConnection {
        let fm = FileManager.default
        guard UUID(uuidString: c.id) != nil, !c.model.isEmpty,
              fm.isExecutableFile(atPath: r.pythonExecutable),
              fm.fileExists(atPath: r.kitDirectory + "/ae/hostedsession.py"),
              fm.isReadableFile(atPath: fullPath(c.keyFile)) else {
            throw HostedSetupError.failed("Choose a runtime, exact model and readable external credential reference before checking prices.")
        }
        let root = fullPath(repo), credential = fullPath(c.keyFile)
        guard credential != root, !credential.hasPrefix(root + "/") else {
            throw HostedSetupError.failed("Keep the credential outside the agent workspace.")
        }
        let dir = fullPath(r.storageDirectory) + "/connections/" + c.id + "/catalog/" + UUID().uuidString
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = dir + "/catalog.json"
        let profile = ["provider": c.provider.rawValue, "model": c.model, "key_file": credential]
        try JSONSerialization.data(withJSONObject: profile).write(to: URL(fileURLWithPath: path), options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        let args = ["-m", "ae.hostedsession", "--agent", "opencode", "--binary", r.pythonExecutable,
                    "--home", dir + "/home", "--cwd", root, "--profile", path, "--refresh-prices"]
        let runner: Runner = run ?? { exe, args, cwd, env in Foundations.run(exe, args, cwd: cwd, timeout: 35, environment: env) }
        let result = runner(r.pythonExecutable, args, root, safeEnvironment(["PYTHONPATH": r.kitDirectory]))
        guard result.0 == 0, let line = result.1.split(separator: "\n").last,
              let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              obj["provider"] as? String == c.provider.rawValue, obj["model"] as? String == c.model,
              obj["price_checked"] as? String == HostedConnection.today(),
              obj["unit"] as? String == "USD per million tokens",
              let incoming = obj["input_per_million"] as? Double, let outgoing = obj["output_per_million"] as? Double,
              incoming.isFinite, outgoing.isFinite, incoming > 0, outgoing > 0 else {
            throw HostedSetupError.failed("Verified catalogue prices are unavailable. Check the provider's model page and enter today's verified rates manually; no old price was marked fresh.")
        }
        var updated = c
        updated.inputPerMillion = incoming; updated.outputPerMillion = outgoing
        updated.priceChecked = HostedConnection.today(); updated.priceSource = c.provider.baseURL + "/models"
        return updated
    }
}

public extension HostedPreparedLaunch {
    /// Stored argv is data, never a free-form command. Recheck its complete shape at every relaunch.
    func matches(repo: String, workspace: String = Workspace.projectsRoot) -> Bool {
        let flags = ["--agent", "--binary", "--home", "--cwd", "--profile", "--record", "--timeout"]
        guard arguments.count == 2 + flags.count * 2,
              Array(arguments.prefix(2)) == ["-m", "ae.hostedsession"],
              executable.hasPrefix("/"),
              // PYTHONPATH, plus (One Roof review R3 #3) PYTHONDONTWRITEBYTECODE=1 on launches prepared since; nothing else.
              Set(environment.keys).isSubset(of: ["PYTHONPATH", "PYTHONDONTWRITEBYTECODE"]),
              environment["PYTHONDONTWRITEBYTECODE"].map({ $0 == "1" }) ?? true,
              let kit = environment["PYTHONPATH"], kit.hasPrefix("/") else { return false }
        var values: [String: String] = [:]
        for (i, flag) in flags.enumerated() {
            guard arguments[2 + i * 2] == flag else { return false }
            values[flag] = arguments[3 + i * 2]
        }
        guard values["--agent"] == agent.rawValue, values["--home"] == homeDirectory,
              values["--profile"] == profilePath, values["--record"] == recordPath,
              let cwd = values["--cwd"], HostedPreparation.fullPath(cwd) == HostedPreparation.fullPath(repo),
              let timeout = Double(values["--timeout"] ?? ""), timeout.isFinite, timeout > 0,
              let native = values["--binary"], native.hasPrefix("/") else { return false }
        let root = HostedPreparation.fullPath(repo)
        // LAB-1931: at the workspace root these may sit inside it; the kit's launch check then requires its guard to
        // protect them, and refuses otherwise.
        if HostedPreparation.isWorkspaceRoot(root, workspace: workspace) { return true }
        return [executable, kit, native, homeDirectory, profilePath, recordPath].allSatisfy {
            let p = HostedPreparation.fullPath($0)
            return p != root && !p.hasPrefix(root + "/")
        }
    }
}

/// Small read-only usage view. Reservations are estimates; provider billing is never inferred.
public struct HostedSessionUsage: Equatable, Sendable {
    public var requests: Int
    /// What the ledger holds: confirmed spend plus the whole estimate of every failed or in-flight request.
    public var reservedUSD: Double
    /// Nil: no dollar ceiling (ONR-200).
    public var ceilingUSD: Double?
    public var reportedTokens: Int?
    /// Review (Codex, loop 3): the provider-reported cost of answered requests only (the kit's `settled_usd`); nil on a
    /// ledger written before the kit recorded it.
    public var settledUSD: Double? = nil
    /// Review (Antigravity, loop 3 R2): the estimates of failed and in-flight requests, as the kit records them
    /// (`held_usd`); nil on older ledgers, where it can only be derived (inexact when an answer cost more than its bound).
    public var heldUSD: Double? = nil

    /// The one line the session popover shows. Only `settledUSD` is called spent; the rest is labelled as estimates.
    public var line: String {
        if let cap = ceilingUSD {
            return String(format: "%d requests · $%.4f reserved / $%.2f session ceiling", requests, reservedUSD, cap)
        }
        guard let spent = settledUSD else {
            return String(format: "%d requests · $%.4f held (estimates; provider cost not recorded) · no ceiling", requests, reservedUSD)
        }
        let held = heldUSD ?? max(0, reservedUSD - spent)
        return held < 0.00005
            ? String(format: "%d requests · $%.4f spent (provider-reported) · no ceiling", requests, spent)
            : String(format: "%d requests · $%.4f spent (provider-reported) + $%.4f held (estimates for failed or in-flight requests) · no ceiling",
                     requests, spent, held)
    }

    public static func read(_ launch: HostedPreparedLaunch) -> HostedSessionUsage? {
        func object(_ path: String) -> [String: Any]? {
            guard let a = try? FileManager.default.attributesOfItem(atPath: path),
                  (a[.size] as? NSNumber)?.intValue ?? Int.max < 1_048_576,
                  let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
            return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
        guard let profile = object(launch.profilePath), profile["model"] as? String == launch.model,
              let ledger = profile["ledger"] as? String else { return nil }
        let cap = profile["budget_usd"] as? Double
        let counters = object(ledger)
        if FileManager.default.fileExists(atPath: ledger), counters == nil { return nil }
        if let cap, !(cap.isFinite && cap > 0) { return nil }
        let record = object(launch.recordPath)
        let rows = record?["requests"] as? [[String: Any]] ?? []
        let totals = rows.compactMap { ($0["usage"] as? [String: Any])?["total_tokens"] as? Int }.filter { $0 >= 0 }
        var total = 0, overflow = false
        for n in totals { let sum = total.addingReportingOverflow(n); total = sum.partialValue; overflow = overflow || sum.overflow }
        return HostedSessionUsage(requests: counters?["requests"] as? Int ?? 0,
            reservedUSD: counters?["reserved_usd"] as? Double ?? 0, ceilingUSD: cap,
            reportedTokens: totals.isEmpty || overflow ? nil : total, settledUSD: counters?["settled_usd"] as? Double,
            heldUSD: counters?["held_usd"] as? Double)
    }
}

public extension HostedPreparedLaunch {
    /// Refresh a managed phase when the owner verifies new rates or changes connection/runtime settings.
    /// The stable connection aggregate ledger still enforces the retained shared ceiling.
    func isCurrent(connection c: HostedConnection, runtime r: HostedRuntimeConfiguration) -> Bool {
        guard connectionID == c.id, provider == c.provider, model == c.model,
              executable == r.pythonExecutable, environment["PYTHONPATH"] == HostedPreparation.fullPath(r.kitDirectory),
              let binary = r.nativeExecutables[agent.rawValue],
              arguments.contains(binary), arguments.last == String(r.timeoutSeconds),
              let attributes = try? FileManager.default.attributesOfItem(atPath: profilePath),
              let size = attributes[.size] as? NSNumber, size.intValue < 65_536,
              let data = try? Data(contentsOf: URL(fileURLWithPath: profilePath)),
              let profile = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              profile["key_file"] as? String == HostedPreparation.fullPath(c.keyFile),
              profile["price_checked"] as? String == c.effectivePriceChecked(),
              c.effectivePriceChecked() == HostedConnection.today() else { return false }
        let expected: [String: Double] = ["input_per_million": c.inputPerMillion, "output_per_million": c.outputPerMillion,
            "max_output_tokens": Double(c.maxOutputTokens)]
        guard (profile["context_tokens"] as? Int) == c.contextTokens, profile["uncapped"] as? Bool == true,
              profile["budget_usd"] == nil, profile["max_requests"] == nil, profile["max_turns"] == nil else { return false }
        // Review R1: JSON brings 0.0163 back as 0.016299999999999999; compare within a rounding margin, not exactly.
        return expected.allSatisfy { e in (profile[e.key] as? Double).map { abs($0 - e.value) <= 1e-9 * max(1, abs(e.value)) } ?? false }
    }
}

/// ONR-19 · Which saved connection can start an open-weight route right now. A connection counts as ready only when
/// it passes `configurationErrors` for that route's model (today's price check included), never just because one is saved.
public enum HostedRoutePicker {
    /// A launchable connection for the route's provider, else any saved one for that provider (so the sheet can say why).
    public static func connection(for route: HostedModel, in connections: [HostedConnection], now: Date = Date()) -> HostedConnection? {
        let mine = connections.filter { $0.provider == route.provider }
        return mine.first { errors(route, $0, now).isEmpty } ?? mine.first
    }

    public static func isLaunchable(_ route: HostedModel, in connections: [HostedConnection], now: Date = Date()) -> Bool {
        blockReason(route, in: connections, now: now) == nil
    }

    /// nil when the route can start now; otherwise the first reason it can't.
    public static func blockReason(_ route: HostedModel, in connections: [HostedConnection], now: Date = Date()) -> String? {
        guard let c = connection(for: route, in: connections, now: now) else {
            return "No saved \(route.provider.displayName) connection. Add one in Settings › Seats & accounts."
        }
        return errors(route, c, now).first
    }

    /// The route a family defaults to: the first launchable one, else the first with a saved connection, else the first,
    /// in provider preference order (Fireworks, OpenRouter, Together), cheapest first within a provider.
    public static func best(_ routes: [HostedModel], in connections: [HostedConnection], now: Date = Date()) -> HostedModel? {
        let sorted = routes.sorted(by: HostedProvider.preferred)
        return sorted.first { isLaunchable($0, in: connections, now: now) }
            ?? sorted.first { r in connections.contains { $0.provider == r.provider } }
            ?? sorted.first
    }

    private static func errors(_ route: HostedModel, _ c: HostedConnection, _ now: Date) -> [String] {
        (c.choosing(model: route.id) ?? c).configurationErrors(now: now)
    }
}
