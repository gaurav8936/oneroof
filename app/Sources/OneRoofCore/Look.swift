import Foundation

/// One Roof v2 · a look sets every panel theme at once (handover theme/looks.json).
/// LAB-2840 (owner, 7 Dec): Peach Paper retired (the owner dislikes paper colours, as on the iPhone); Graphite, Lagoon
/// and Indigo come from the iPhone. Someone on Peach Paper moves to Graphite (`retiring`).
public enum Look: String, CaseIterable, Identifiable, Codable, Sendable {
    case skyStudio, mintGarden, lavenderDusk, daylight, midnight, deepGraphite, lagoon, indigo
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .skyStudio: return "Sky Studio"
        case .mintGarden: return "Mint Garden"
        case .lavenderDusk: return "Lavender Dusk"
        case .daylight: return "Daylight"
        case .midnight: return "Midnight"
        case .deepGraphite: return "Graphite"   // the look's name on the phone; its theme is Deep Graphite
        case .lagoon: return "Lagoon"
        case .indigo: return "Indigo"
        }
    }

    public var blurb: String {
        switch self {
        case .skyStudio: return "Sky sidebar · Graphite terminal · Daylight plan"
        case .mintGarden: return "Mint all round · Midnight terminal"
        case .lavenderDusk: return "Lavender chrome · Midnight terminals"
        case .daylight: return "All light, including the terminal"
        case .midnight: return "All dark"
        case .deepGraphite: return "Deep grey · sky-blue accent"
        case .lagoon: return "Deep teal · amber accent"
        case .indigo: return "Rich indigo · mint accent"
        }
    }

    /// The rail and dock theme (deepest plane). Uses `control` of this theme.
    public var rail: ThemeName { panelThemes.sidebar }

    public var panelThemes: PanelThemes {
        switch self {
        case .skyStudio: return PanelThemes(sidebar: .sky, files: .sky, terminal: .graphite, plan: .daylight, centre: .sky)
        case .mintGarden: return PanelThemes(sidebar: .mint, files: .mint, terminal: .midnight, plan: .mint, centre: .mint)
        case .lavenderDusk: return PanelThemes(sidebar: .lavender, files: .lavender, terminal: .midnight, plan: .lavender, centre: .lavender)
        case .daylight: return PanelThemes(sidebar: .daylight, files: .daylight, terminal: .daylight, plan: .daylight, centre: .daylight)
        case .midnight: return PanelThemes(sidebar: .midnight, files: .midnight, terminal: .midnight, plan: .midnight, centre: .midnight)
        case .deepGraphite: return Self.all(.deepGraphite)
        case .lagoon: return Self.all(.lagoon)
        case .indigo: return Self.all(.indigo)
        }
    }

    private static func all(_ t: ThemeName) -> PanelThemes { PanelThemes(sidebar: t, files: t, terminal: t, plan: t, centre: t) }

    /// The panel themes the retired Peach Paper look set (LAB-2840).
    public static let peachPaperThemes = PanelThemes(sidebar: .peach, files: .peach, terminal: .graphite, plan: .peach, centre: .peach)
    /// Saved panel themes, with a retired look moved to its replacement: Peach Paper → Graphite. A custom mix that
    /// uses Peach on some panels stays as it is (Peach remains a panel theme under Customize).
    public static func retiring(_ t: PanelThemes) -> PanelThemes { t == peachPaperThemes ? Look.deepGraphite.panelThemes : t }

    /// The look that matches saved per-panel themes, or nil when the owner customised them.
    public static func matching(_ t: PanelThemes) -> Look? { allCases.first { $0.panelThemes == t } }
    public static let storageKey = "look.v2"

    /// LAB-1951 · ONEROOF_SELFTEST_LOOK=<look | theme>: the panel themes a self-test starts with. A look's name
    /// (skyStudio, midnight, …) gives its themes; a theme's name (daylight · graphite · midnight, or the v0.1
    /// light · dim · dark) puts every panel in that theme. Before 1.9.35 the variable only set Settings' look name and
    /// the panels kept the saved (or, on a fresh profile, default) themes, so LOOK=midnight changed nothing.
    public static func selfTestThemes(_ value: String) -> PanelThemes? {
        if value == "peachPaper" { return Look.deepGraphite.panelThemes }   // LAB-2840: retired
        if let l = Look(rawValue: value) { return l.panelThemes }
        guard let t = ThemeName(stored: value.lowercased()) else { return nil }
        return PanelThemes(sidebar: t, files: t, terminal: t, plan: t, centre: t)
    }
}

/// The Focus ladder (shared/FOCUS_LADDER.md). Stored per window.
public enum FocusStep: Int, CaseIterable, Codable, Sendable, Comparable {
    case full = 0, sessions = 1, wide = 2, focus = 3
    public static func < (a: FocusStep, b: FocusStep) -> Bool { a.rawValue < b.rawValue }
    public var title: String { ["Full", "Sessions", "Wide", "Focus"][rawValue] }
    public var next: FocusStep { FocusStep(rawValue: min(3, rawValue + 1)) ?? .focus }
    public var previous: FocusStep { FocusStep(rawValue: max(0, rawValue - 1)) ?? .full }
    /// The step a click on the toolbar's step button goes to: the next one, and from Focus round to Full (LAB-1235).
    /// ⌥⌘F keeps `next` and leaves Focus to the step before it; ⇧⌥⌘F is `previous`.
    public var clicked: FocusStep { self == .focus ? .full : next }

    public var showsRail: Bool { self == .full || self == .wide }
    public var showsIconRow: Bool { self == .sessions }
    public var showsSessionColumn: Bool { self != .focus }
    public var showsAvatars: Bool { self == .focus }
    public var showsInspector: Bool { self == .full }
    public var showsInspectorTab: Bool { self == .sessions || self == .wide }
    public var showsDock: Bool { self == .full }
    public var showsDockLine: Bool { self == .sessions }
    public var seatsInRail: Bool { self == .wide }
}

/// Places (shared/NAVIGATION.md).
public enum Place: String, CaseIterable, Identifiable, Codable, Sendable {
    // LAB-2452 (owner 2026-12-03): 14 places in three groups for a development environment, plus Learn at the foot.
    // WORK is your desk today; BUILD designs and proves a system (Agents next to Evals: both measure, a record and an
    // exam); RUN operates and delivers it. Intake, Factory, Agents, Train and Ship are PLANNED placeholders; History
    // folds into Trace (its first tab). The case order is the rail order (LAB-2332 had six groups).
    case home, needsYou, sessions, work               // WORK · your desk, today
    case intake, tools, factory, agents, evals, train   // BUILD · design and prove a system (2.2.0 LAB-2980: Tools before Factory)
    case loops, trace, machine, ship                  // RUN · operate it and deliver it
    case emulator, trials, experiments, learn         // SANDBOX · under a line below Ship: the engine, what drives and judges it (QA, was Trials), what compares models on one step (Experiments, LAB-3007), what explains it (D10; Trials T1 / D70)
    public var id: String { rawValue }

    /// LAB-2332: a stored "history" (window state, menus, self-test fixtures, deep links) opens Trace, which holds
    /// History as its first tab. Written by hand so the synthesized Codable reads old values the same way.
    public init?(rawValue: String) {
        if rawValue == "history" { self = .trace; return }
        if rawValue == "qa" { self = .trials; return }   // LAB-3007: Trials is shown as QA; the stored name stays "trials", "qa" is its alias
        if rawValue == "usecases" || rawValue == "projects" { self = .work; return }   // LAB-3132: Use Cases (stored name stays "work")
        guard let p = Place.allCases.first(where: { $0.rawValue == rawValue }) else { return nil }
        self = p
    }

    public var title: String {
        switch self { case .home: return "Home"; case .needsYou: return "Inbox"; case .sessions: return "Sessions"; case .work: return "Use Cases"   // LAB-3132 (was Projects ← Work); Resources: LAB-2039 (was Machine)
        case .intake: return "Intake"; case .tools: return "Tools"; case .agents: return "Agents"; case .factory: return "Factory"; case .loops: return "Loops"; case .trace: return "Trace"
        case .machine: return "Resources"; case .evals: return "Evals"; case .train: return "Train"; case .ship: return "Ship"; case .emulator: return "Emulator"; case .trials: return "QA"; case .experiments: return "Experiments"; case .learn: return "Learn" }   // LAB-3007: Trials → QA (raw value kept)
    }
    public var symbol: String {
        switch self { case .home: return "house"; case .needsYou: return "tray"; case .sessions: return "rectangle.stack"; case .work: return "square.grid.2x2"
        case .intake: return "list.bullet.clipboard"; case .tools: return "wrench.and.screwdriver"; case .agents: return "person.2"; case .factory: return "rectangle.3.group"; case .loops: return "arrow.triangle.2.circlepath"
        case .trace: return "waveform.path.ecg"; case .machine: return "gauge"; case .evals: return "chart.bar.xaxis"; case .train: return "brain"
        case .ship: return "shippingbox"; case .emulator: return "play.display"; case .trials: return "flask"; case .experiments: return "chart.dots.scatter"; case .learn: return "graduationcap" }   // Trials T1a: the flask (D70)
    }
    /// LAB-2043: the Inbox's icon fills when something waits (tray → tray.full); the others never change.
    public func symbol(count: Int) -> String { self == .needsYou && count > 0 ? "tray.full" : symbol }
    /// Key for the ⌃⌘ place keys (KeymapV2.places). ⌘1–⌘6 stay Group by; ⌥⌘1–9 stay Workspaces.
    /// LAB-2044: an explicit table, not the rail order, so no place's key moves when the rail changes. LAB-2332: Trace
    /// takes History's ⌃⌘9; the new places take letters (Factory is ⌃⌘P, playbook: macOS keeps ⌃⌘F for full screen).
    /// LAB-2452: Intake is ⌃⌘I (free: no menu item, place or macOS default uses it).
    public var controlKey: Character {
        switch self {
        case .home: return "1"; case .needsYou: return "2"; case .sessions: return "3"; case .work: return "4"; case .machine: return "5"
        case .loops: return "6"; case .learn: return "7"; case .evals: return "8"; case .trace: return "9"
        case .intake: return "I"; case .agents: return "A"; case .factory: return "P"; case .train: return "R"; case .ship: return "S"
        case .tools: return "L"      // 2.2.0 (LAB-2982): ⌃⌘L, tooLs (no menu item, place or macOS default uses it)
        case .emulator: return "E"   // 2.0.16: ⌃⌘E (no menu item, place or macOS default uses it)
        case .trials: return "X"     // Trials T1a: ⌃⌘X (⌃⌘T is a menu item's; X is free: no menu item, place or macOS default); QA keeps it
        case .experiments: return "M"   // LAB-3007: ⌃⌘M, models (free: no menu item, place or macOS default)
        }
    }
    /// LAB-2452: the rail's groups, in order: WORK · BUILD · RUN in the place list, each under its small label with a
    /// gap and a hairline between them; Learn sits in the rail's foot, next to Settings.
    public var group: PlaceGroup {
        switch self {
        case .home, .needsYou, .sessions, .work: return .work
        case .intake, .tools, .factory, .agents, .evals, .train: return .build
        case .loops, .trace, .machine, .ship: return .run
        case .emulator, .trials, .experiments, .learn: return .sandbox   // 2.0.16 (D10) under a line below Ship (LAB-2492); Trials T1a (D70): SANDBOX; LAB-3007: Experiments
        }
    }
    /// LAB-2332: places that are coming: their page is a placeholder (`PlannedPlaceCopy`) and the rail tags them.
    /// LAB-ONEROOF-STUDIO: the six studio places work now (they keep their copy as the page's head), so none is Planned.
    public var isPlanned: Bool { PlannedPlaceCopy.of(self) != nil && !Blueprint.stages.contains(self) }
    /// LAB-2332: the step-1 icon row in the toolbar shows every place, in the rail's groups, with no "more" menu
    /// (owner 2026-11-19, option C). LAB-2452: the same order and groups as the rail (Work · Build · Run · Learn).
    public static var iconRowGroups: [[Place]] { PlaceGroup.allCases.map(\.places).filter { !$0.isEmpty } }
    /// LAB-2452: the places in the rail's list (Learn is in the foot).
    public static var railList: [Place] { allCases.filter { $0.group.isLabelled } }
    /// Step a place opens at.
    public var defaultStep: FocusStep { self == .sessions ? .sessions : .full }
}

/// LAB-2452: the rail's groups (WORK · BUILD · RUN, then the foot with Learn). Each labelled group shows its micro-label
/// over its places; the foot has no label and sits next to Settings.
public enum PlaceGroup: String, CaseIterable, Sendable {
    case work, build, run, sandbox, foot
    public var places: [Place] { Place.allCases.filter { $0.group == self } }
    /// The rail's group label (nil: the foot), in the top-left corner of the group's tray (LAB-2838).
    public var label: String? {
        switch self { case .work: return "WORK"; case .build: return "BUILD"; case .run: return "RUN"; case .sandbox: return "SANDBOX"; case .foot: return nil }
    }
    /// What the group is for (the label's help and VoiceOver hint).
    public var purpose: String {
        switch self {
        case .work: return "Your desk, today"
        case .build: return "Design and prove a system"
        case .run: return "Operate it and deliver it"
        case .sandbox: return "A copy of the system: the emulator runs it, QA drives and judges it, Experiments compares models on one step, Learn explains it"
        case .foot: return "Settings"
        }
    }
    public var isLabelled: Bool { label != nil }
    /// The groups drawn in the rail's place list, in order.
    public static var labelled: [PlaceGroup] { allCases.filter(\.isLabelled) }
}

/// LAB-2332: the words on a planned place's page, in one table so the page and the tests read the same text.
public struct PlannedPlaceCopy: Equatable, Sendable {
    /// Where the nearest thing already lives today.
    public enum Link: Equatable, Sendable {
        case place(Place)
        case settings(pane: Int, name: String)
        case doc(title: String, path: String)
    }
    public let place: Place
    public let oneLine: String
    public let coming: [String]
    public let today: [(label: String, link: Link)]
    public let tickets: [String]

    public static func == (a: Self, b: Self) -> Bool {
        a.place == b.place && a.oneLine == b.oneLine && a.coming == b.coming && a.tickets == b.tickets
            && a.today.map(\.label) == b.today.map(\.label) && a.today.map(\.link) == b.today.map(\.link)
    }

    public static let tag = "Planned"
    /// A ticket's page in the connected Linear workspace (nil when none is connected: the id shows as text).
    public static func ticketURL(_ id: String, workspace: String?) -> URL? {
        guard let workspace, !workspace.isEmpty else { return nil }
        return URL(string: "https://linear.app/\(workspace)/issue/\(id)")
    }
    /// The workspace key from any Linear URL the app has loaded ("https://linear.app/<key>/project/…").
    public static func workspace(fromLinearURLs urls: [String]) -> String? {
        for u in urls {
            guard let c = URL(string: u), c.host == "linear.app" else { continue }
            let parts = c.path.split(separator: "/")
            if parts.count >= 2, let k = parts.first { return String(k) }
        }
        return nil
    }

    public static func of(_ p: Place) -> PlannedPlaceCopy? { all.first { $0.place == p } }

    /// Settings pane numbers (SettingsView.v2Panes): 2 = Seats & accounts, 11 = Evals.
    public static let all: [PlannedPlaceCopy] = [
        .init(place: .intake,
              oneLine: "The contract with the customer: use cases, intent classification, channels and APIs, restrictions, customer controls, input safety.",
              coming: ["Now: try a request on a connected system (REST, upload, mailbox, webhook) and see the safety gate, intents, decision and reason",
                       "Now: its use cases and intents, the customer's controls (stop switch, thresholds, limits) and the audit log, changed from here",
                       "Now: each of the stage's 15 blueprint capabilities, live on the system, in One Roof, unproven or missing, with the evidence",
                       "Now: design a system's intake contract (use cases, intents, keywords, examples, restrictions), try every example, export its registry"],
              today: [("Projects (+ New work item)", .place(.work)), ("Evals", .place(.evals))],
              tickets: ["LAB-2477", "LAB-2453"]),
        .init(place: .agents,
              oneLine: "The performance record of every agent and model on your own work: what each is good for, what it costs, how much of you it needs.",
              coming: ["Now: a work record per session (Claude Code, Codex and Kimi, every account) and the matrix kind of task × agent and model, each number with its sample size",
                       "Now: collected every 30 minutes while One Roof runs, so yesterday's work is there in the morning",
                       "Next: Antigravity transcripts, a kind classifier you can correct",
                       "Then: 'who should do X under $Y' with the evidence, and the Factory staffing its roles from the record"],
              today: [("Settings › Seats & accounts", .settings(pane: 2, name: "Seats & accounts")), ("Sessions", .place(.sessions))],
              tickets: ["LAB-2361", "LAB-2383", "LAB-2386", "LAB-2393", "LAB-2479"]),
        .init(place: .factory,
              oneLine: "The playbook: teams of agents for a kind of task, with the roles, the pattern they work in, the finish line and the budget, and running one on a task.",
              coming: ["Now: run a recipe on a ticket or an ask: a worktree, a plan you approve, rounds sent back on a FAIL, the finish line, the result to QA",
                       "Now: all five patterns run (pipeline, maker → checker, two answers → judge, loop until the check passes, fan-out → merge); each run has its page and Discard",
                       "Now: a connected system's review queue, cases and recipes, and the stage's blueprint capabilities with evidence",
                       "Now: every role hands off under four headings (Did, Files, How to check, Left); gaps show on the run's page",
                       "Next: budget in dollars, roles filled from Agents' evidence"],
              today: [("Sessions", .place(.sessions)), ("Loops", .place(.loops))],
              tickets: ["LAB-2362", "LAB-2427", "LAB-2430", "LAB-2431", "LAB-2478"]),
        .init(place: .train,
              oneLine: "Fine-tune, RL and pre-training jobs on GPUs, fed by what Evals finds.",
              coming: ["Now: training jobs from five templates, with a budget and the data boundary (restricted data trains only where it lives)",
                       "Now: datasets with content hashes, the model registry with lineage and exam results, two runs side by side",
                       "Now: what to label next from reviewer corrections, and the record exported scrubbed",
                       "Next: start jobs on hosted GPUs from here (today they run on this Mac; copy the command elsewhere)"],
              today: [("Evals", .place(.evals)), ("Settings › Evals", .settings(pane: 11, name: "Evals"))],
              tickets: ["LAB-2481", "LAB-2327"]),
        .init(place: .ship,
              oneLine: "live → lift → develop → main for many people and teams: releases and deploy status in one place.",
              coming: ["Now: a system's package manifest checked (pinned, no secrets, exams named, install path), the promotion gate, deploys and kept bundles",
                       "Every repo's live, develop and main, and what is waiting to ship",
                       "Lift, pull request and merge from one page, with the checks",
                       "Staging and production status from Woodpecker, Kargo and Argo CD",
                       "Releases: version, notes, who approved"],
              today: [("Projects", .place(.work)), ("The CI/CD runbook", .doc(title: "CI/CD runbook", path: "_common/docs/runbooks/20261020_01_cicd-woodpecker-kargo-argo.md"))],
              tickets: ["LAB-2482", "LAB-2328", "LAB-2308"]),
    ]
}

/// LAB-2044: Single · Grid · Wall arrange terminals only. Scroll (LAB-1831) left the switch and became the History place.
public enum SessionLayout: String, CaseIterable, Codable, Sendable { case single, grid, wall
    public var title: String { rawValue.capitalized }
    /// A saved layout, read back: "scroll" (One Roof 1.9.31–1.9.37) opens as Single; anything unknown is nil.
    public init?(stored: String) {
        if stored == "scroll" { self = .single; return }
        self.init(rawValue: stored)
    }
    public var defaultStep: FocusStep { self == .single ? .sessions : .wide }
}
