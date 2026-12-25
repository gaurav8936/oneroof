import SwiftUI
import UIKit

// LAB-ONEROOF-IPAD · the Mac's places on the iPad. Same names, symbols, order and groups as `Place` in
// app/Sources/OneRoofCore/Look.swift (the Mac's rail): WORK · BUILD · RUN · SANDBOX, then the foot. The iPad adds
// Files and Macs to the foot (the iPhone's tabs). Each place says which iPad version brings it; until then its page
// shows what it does on the Mac, with a picture of the Mac's page (Resources/mac-<place>.jpg, One Roof 2.1.3).

enum PadPlace: String, CaseIterable, Identifiable, Hashable {
    case home, needsYou, sessions, work                 // WORK · your desk, today
    case intake, tools, factory, agents, evals, train   // BUILD (2.2.0: Tools before Factory) · design and prove a system
    case loops, trace, machine, ship                    // RUN · operate it and deliver it
    case emulator, trials, experiments, learn           // SANDBOX (2.2.0: Trials → QA, Experiments)
    case files, macs                                    // the foot (iPad: the iPhone's Files and Settings)
    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"; case .needsYou: return "Inbox"; case .sessions: return "Sessions"; case .work: return "Use Cases"
        case .intake: return "Intake"; case .tools: return "Tools"; case .factory: return "Factory"; case .agents: return "Agents"; case .evals: return "Evals"; case .train: return "Train"
        case .loops: return "Loops"; case .trace: return "Trace"; case .machine: return "Resources"; case .ship: return "Ship"
        case .emulator: return "Emulator"; case .trials: return "QA"; case .experiments: return "Experiments"; case .learn: return "Learn"
        case .files: return "Files"; case .macs: return "Macs & Settings"
        }
    }

    var symbol: String {
        switch self {
        case .home: return "house"; case .needsYou: return "tray"; case .sessions: return "rectangle.stack"; case .work: return "square.grid.2x2"
        case .intake: return "list.bullet.clipboard"; case .tools: return "wrench.and.screwdriver"; case .factory: return "rectangle.3.group"; case .agents: return "person.2"
        case .evals: return "chart.bar.xaxis"; case .train: return "brain"
        case .loops: return "arrow.triangle.2.circlepath"; case .trace: return "waveform.path.ecg"; case .machine: return "gauge"; case .ship: return "shippingbox"
        case .emulator: return "play.display"; case .trials: return "flask"; case .experiments: return "chart.dots.scatter"; case .learn: return "graduationcap"
        case .files: return "doc.on.doc"; case .macs: return "gearshape"
        }
    }

    func symbol(count: Int) -> String { self == .needsYou && count > 0 ? "tray.full" : symbol }

    enum Group: String, CaseIterable {
        case work = "WORK", build = "BUILD", run = "RUN", sandbox = "SANDBOX", foot = ""
        var places: [PadPlace] { PadPlace.allCases.filter { $0.group == self } }
        var purpose: String {
            switch self {
            case .work: return "Your desk, today"
            case .build: return "Design and prove a system"
            case .run: return "Operate it and deliver it"
            case .sandbox: return "A copy of the system: run it, drive and judge it, learn"
            case .foot: return ""
            }
        }
    }

    var group: Group {
        switch self {
        case .home, .needsYou, .sessions, .work: return .work
        case .intake, .tools, .factory, .agents, .evals, .train: return .build
        case .loops, .trace, .machine, .ship: return .run
        case .emulator, .trials, .experiments, .learn: return .sandbox
        case .files, .macs: return .foot
        }
    }

    /// The iPad version that makes this place live (docs/projects/lab-oneroof-ipad/version-plan.md).
    var version: Int {
        switch self {
        case .needsYou, .sessions, .files, .macs: return 1
        case .home, .work: return 2
        case .loops, .trace, .machine, .ship: return 3
        case .intake, .factory, .agents, .evals, .train: return 4
        case .emulator, .trials, .learn: return 5
        case .tools, .experiments: return 8   // ONR-IPHONE: iPad parity with One Roof 2.2.6
        }
    }

    static let builtVersion = 10   // ONR-100 (1.4.1): no new places; Architecture, Evals › Models, Intake Examples/Preview, Emulator parts, Capabilities
    // v9 · ONR-92 (1.4.0): no new places; the tabs and pages of Mac 2.2.6-dev.9
    var isLive: Bool { version <= Self.builtVersion }

    /// The Mac's ⌃⌘ key for the place (KeymapV2.places); the iPad takes the same keys with a hardware keyboard.
    var controlKey: Character? {
        switch self {
        case .home: return "1"; case .needsYou: return "2"; case .sessions: return "3"; case .work: return "4"; case .machine: return "5"
        case .loops: return "6"; case .learn: return "7"; case .evals: return "8"; case .trace: return "9"
        case .intake: return "i"; case .tools: return "l"; case .agents: return "a"; case .factory: return "p"; case .train: return "r"; case .ship: return "s"
        case .emulator: return "e"; case .trials: return "x"
        case .experiments: return "m"   // Mac 2.2.0: ⌃⌘M
        case .files, .macs: return nil
        }
    }

    /// What the place is on the Mac (One Roof 2.1.3), in one line.
    var oneLine: String {
        switch self {
        case .home: return "A front page of what needs you, what is running and what ran overnight."
        case .needsYou: return "Every agent's ask in one place, answered with one tap per option."
        case .sessions: return "Every agent session and terminal on your Mac, kept alive by roofd."
        case .work: return "Linear teams, projects, milestones and tickets; plan a session from a ticket."
        case .tools: return "Every tool an agent can call: contracts, the catalog, Try a call, tests, MCP servers and conversations."
        case .experiments: return "One step of a system run on every request × every model, scored: which model to route it to."
        case .intake: return "The contract with the customer: use cases, intents, data classes, controls and input safety."
        case .factory: return "Recipes (teams of agents) run on a ticket in a worktree, with gates, cases and a review queue."
        case .agents: return "The performance record of every agent and model, from 30 days of transcripts, and the agent builder."
        case .evals: return "What can we trust to do our work? Benchmarks for models and agents, judges, runs and results."
        case .train: return "Training jobs from templates, datasets, the model registry and what to label next."
        case .loops: return "Work that runs by itself: watch, check, report, improve; tonight, this week, needs you."
        case .trace: return "History of every session's key moments, with X-ray and Cost."
        case .machine: return "Memory and CPU of One Roof, roofd, every session and every app on the Mac; end a process."
        case .ship: return "Package the system, two gates, promote, deploys and rollback."
        case .emulator: return "Run a copy of the system on its dataset, with the models answering from recordings."
        case .trials: return "QA: drive the system with written stories and judge it: rig, cast, scenarios, faults, suites."
        case .learn: return "Agentic Engineering: the radio, writing, every card, how do I…, a narration player."
        case .files: return "What the agents made on your Macs: every session's files, Quick Look and share."
        case .macs: return "Paired Macs, keys and devices, the relay, looks, alerts and storage."
        }
    }

    /// What the place holds on the Mac, the list the iPad version has to reach.
    var features: [String] {
        switch self {
        case .home: return ["Masthead and ticker (seats, Mac, version)", "Lead story and side stories", "Decide now", "Overnight river", "Overview: window cards, activity feed, objectives, agents at work, seat usage, just finished"]
        case .needsYou: return ["Permission prompts with risk and details", "Question menus", "Finished turns with a reply box", "Plan approve / edit / reject", "Loop items", "Decided history and always-allow rules"]
        case .sessions: return ["Session list: groups, tiers, stickers, colours", "Live terminal", "New session (seat, project, issue, when)", "Plan panel, composer, steps", "Single · Grid · Wall layouts, split panes", "Files, changes, subagents, objectives, board"]
        case .work: return ["Teams → projects → roadmap", "Status chips and QA badges", "Change a ticket's state", "Plan a session from a ticket", "New work item", "Issue quality bar"]
        case .tools: return ["Catalog: this project, built in, MCP servers, connectors", "Contract detail: side effects, approval, cost", "Try a call (real or emulator)", "Tool tests (fixtures)", "MCP servers: discover and import", "Conversation designs and replay"]
        case .experiments: return ["Experiment files (project, example, yours)", "Plan with live prices", "Run under a hard budget cap", "Models × pass rate × cost, the frontier", "Best model per request", "Export for Train"]
        case .intake: return ["Overview", "The contract", "Examples", "Preview", "Capabilities", "Contract board on the canvas"]
        case .factory: return ["Five patterns of recipes", "Run on a task", "Run page and In flight", "Cases and the review queue", "Rehearse", "Recipe editor"]
        case .agents: return ["Kind × agent·model matrix", "Tokens, minutes, turns per cell", "Agent definitions", "The system's record per step"]
        case .evals: return ["Overview", "Your evals", "Explore (129 benchmarks)", "Run", "Results and compare", "Model as judge, golden sets"]
        case .train: return ["Jobs", "Datasets", "Model registry", "Label next", "A/B comparison", "Export the record"]
        case .loops: return ["Kinds: watch, check, report, improve", "Today, tonight, this week", "Needs you", "Run now, pause, stop, pin", "Run reports and ledger", "New / edit a loop"]
        case .trace: return ["History: every session's key moments", "Filters and search", "Action log: decisions and rules", "X-ray", "Cost"]
        case .machine: return ["Sessions, One Roof, this Mac, swap, roofd cards", "By app, and browser tabs", "One Roof itself", "End a process"]
        case .ship: return ["Package manifest with checks", "Promote (with reasons when blocked)", "Deploys: staging, prod, customer VM", "Bundles", "Blueprint capabilities"]
        case .emulator: return ["System project (Acme 2015)", "Run on its dataset", "Recorded model answers"]
        case .trials: return ["Rig and cast", "Scenarios and faults", "Suites", "Impact, efficacy, coverage"]
        case .learn: return ["Radio", "Writing", "All cards", "How do I…?", "Narration player", "Use in a session"]
        case .files: return ["By day, filter chips, search", "Quick Look for PDF, Office, CSV, images, video", "Share", "Files a session sent with roof-share"]
        case .macs: return ["Several Macs", "Direct, Tailscale or relay", "Keys, paired devices, revoke, activity", "Looks", "Alerts", "Files kept on this iPad"]
        }
    }

    /// The picture of the Mac's page bundled with the app (nil for the iPad-only foot places).
    var macScreen: UIImage? { UIImage(named: "mac-\(rawValue).jpg") }
}
