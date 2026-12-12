import AppKit
import SwiftUI
import OneRoofCore
import OneRoofWorkbench

// 2.0.16 · E6 · the studio places in four levels (design reference § 7.3, § 8): Overview (the stage's question, one
// picture of the stage for the open project, three questions), one tab per job, one item in full, and the capability
// map by layer. Every number comes from the target (the emulator by default) or the project's files; none is invented.

struct StudioPlacePage: View {
    @Environment(\.theme) private var t
    let place: Place
    @ObservedObject var model: AppModel
    @ObservedObject var win: WindowState
    weak var controller: MainWindowController?
    @ObservedObject var center = StudioCenter.shared
    @ObservedObject var projects = ProjectCenter.shared
    // LAB-2973: ONEROOF_SELFTEST_STUDIOTAB opens a place on one tab (self-test captures).
    @State private var tab = AgentDesignSelfTest.initialTab ?? "overview"
    /// V2 F3: the Factory's Check | Build (§ 4.2).
    @ObservedObject var build = FactoryBuildCenter.shared
    /// V2 F5: Intake's and Agents' Check | Build.
    @ObservedObject var placeBuild = PlaceBuildCenter.shared

    /// V2 F6: Train's and Ship's Check | Build.
    @ObservedObject var buildPlaces = BuildPlacesCenter.shared

    var body: some View {
        if (place == .train || place == .ship) && buildPlaces.mode(place == .train ? "train" : "ship") == .build {
            BuildPlacePage(place: place == .train ? "train" : "ship")
                .onAppear { buildPlaces.runCommand = { [weak model] cmd, title in model?.runInTerminal(cmd, title: title) } }   // LAB-3082
        } else if place == .factory && build.mode == .build {
            FactoryBuildPage()
                .onAppear {
                    EmulatorCenter.shared.ensureStarted(); if center.snapshot.bodies.isEmpty { center.refresh() }
                    // V2 F7: a gate answered on the In flight canvas goes through the app, as the Inbox's does.
                    build.answerGate = { [weak model] id, gate, answer in model?.answerGate(runId: id, gate: gate, answer: answer) }
                }
        } else if (place == .intake || place == .agents) && placeBuild.mode(place) == .build {
            PlaceBuildPage(place: place, win: win)
                .onAppear { EmulatorCenter.shared.ensureStarted(); if center.snapshot.bodies.isEmpty { center.refresh() } }
        } else {
            checkPage
                .onChange(of: build.mode) { _, m in
                    // Switching back from Build keeps what was open: the recipe's place in Check is Recipes.
                    if place == .factory && m == .check && build.designer != nil { tab = "recipes" }
                }
        }
    }

    private var checkPage: some View {
        VStack(spacing: 0) {
            StudioHeaderBar(tabs: tabs, selected: $tab, leading: place == .factory ? AnyView(FactoryModeSwitch())
                            : (place == .intake || place == .agents) ? AnyView(PlaceModeSwitch(place: place))
                            : place == .train ? AnyView(BuildPlaceModeSwitch(place: "train")) : place == .ship ? AnyView(BuildPlaceModeSwitch(place: "ship")) : nil)
                .padding(.horizontal, 24).padding(.top, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if let e = center.error, !center.snapshot.reachable {
                        Text("Cannot reach \(StudioCenter.targetLabel(center.system)): \(e)").ui(12).foregroundStyle(t.needsText.color)
                    }
                    content
                }
                .frame(maxWidth: 1240, alignment: .leading)
                .padding(.horizontal, 24).padding(.vertical, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(t.window.color)
        .onAppear { EmulatorCenter.shared.ensureStarted(); if center.snapshot.bodies.isEmpty { center.refresh() } }
        .onReceive(RouterOpenRequest.shared.$pending) { p in if p && place == .train { RouterOpenRequest.shared.pending = false; tab = "router" } }   // LAB-3008: Experiments → Train the router
        .accessibilityElement(children: .contain)
        .accessibilityLabel(place.title)
    }

    private var s: SystemSnapshot { center.snapshot }

    private var tabs: [StudioTabSpec] {
        let caps = StudioTabSpec(id: "capabilities", title: "Capabilities", count: Blueprint.capabilities(place).count)
        switch place {
        case .intake:
            return [.init(id: "overview", title: "Overview"), .init(id: "contract", title: "The contract"),
                    .init(id: "examples", title: "Examples", count: StudioFacts.contract(s).intents.reduce(0) { $0 + $1.examples.count }),
                    .init(id: "preview", title: "Preview"), caps]
        case .factory:
            return [.init(id: "overview", title: "Overview"), .init(id: "recipes", title: "Recipes", count: AgentRecipes.load().recipes.count),
                    .init(id: "runs", title: "Runs", count: FactoryCenter.shared.runs.count),
                    .init(id: "cases", title: "Cases", count: StudioFacts.cases(s).count),
                    .init(id: "agentrun", title: "Agent run"), caps]   // LAB-2968 · LAB-2973
        case .agents:
            return [.init(id: "overview", title: "Overview"), .init(id: "architecture", title: "Architecture"),   // LAB-2966 · LAB-2973
                    .init(id: "agents", title: "Agents"), .init(id: "records", title: "Work records"),
                    .init(id: "models", title: "Models"), caps]
        case .train:
            return [.init(id: "overview", title: "Overview"), .init(id: "new", title: "New job"), .init(id: "compare", title: "Compare"),
                    .init(id: "registry", title: "Registry and label next"), .init(id: "router", title: "Router"), caps]   // LAB-3008: Router
        case .ship:
            return [.init(id: "overview", title: "Overview"), .init(id: "package", title: "Package"), .init(id: "promote", title: "Promote"),
                    .init(id: "deploys", title: "Deploys and rollback"), caps]
        default:
            return [.init(id: "overview", title: "Overview"), caps]
        }
    }

    @ViewBuilder private var content: some View {
        if tab == "capabilities" {
            StudioCrumb(place: place.title, item: "Capabilities") { tab = "overview" }
            CapMap(stage: place, question: StudioCopy.capQuestion(place))
        } else {
            switch place {
            case .intake: IntakePlace(tab: $tab)
            case .factory: FactoryPlace(tab: $tab, model: model)
            case .agents: AgentsPlace(tab: $tab, model: model)
            case .train: TrainPlace(tab: $tab)
            case .ship: ShipPlace(tab: $tab)
            default: EmptyView()
            }
        }
    }
}

/// The words each place's frame uses (eyebrow, question, explainer, the capability map's question).
enum StudioCopy {
    static func eyebrow(_ p: Place) -> String {
        switch p {
        case .intake: return "Stage 1 of 6 · Build · the contract"
        case .factory: return "Stage 2 of 6 · Build · the crew"
        case .agents: return "Stage 3 of 6 · Build · what does the work"
        case .evals: return "Stage 4 of 6 · Build · the exam"
        case .train: return "Stage 5 of 6 · Build · the improvement"
        case .ship: return "Stage 6 of 6 · Run · package and deploy"
        default: return ""
        }
    }
    static func capQuestion(_ p: Place) -> String {
        switch p {
        case .intake: return "Is every part of the contract really there?"
        case .factory: return "Is every part of the crew really there?"
        case .agents: return "Is every part of what does the work really there?"
        case .train: return "Is every part of the improvement loop really there?"
        case .ship: return "Is every part of packaging and deploying really there?"
        default: return "Is every part really there?"
        }
    }
}

/// Facts read from a snapshot, shared by the places' overviews.
enum StudioFacts {
    static func useCases(_ s: SystemSnapshot) -> [JSONValue] { s.body("/intake/use-cases")?["use_cases"]?.array ?? [] }
    static func intents(_ s: SystemSnapshot) -> [JSONValue] { s.body("/intake/intents")?["intents"]?.array ?? [] }
    static func cases(_ s: SystemSnapshot) -> [JSONValue] { s.body("/cases")?["cases"]?.array ?? [] }
    static func recipes(_ s: SystemSnapshot) -> [JSONValue] { s.body("/factory/recipes")?["recipes"]?.array ?? [] }
    static func contract(_ s: SystemSnapshot) -> IntakeContract {
        IntakeContract.from(system: s.body("/health")?["service"]?.string ?? "system",
                            useCases: s.body("/intake/use-cases") ?? .null, intents: s.body("/intake/intents") ?? .null)
    }
    /// Routed, to a person, refused: from the cases' decisions (or states).
    static func decisions(_ s: SystemSnapshot) -> (routed: Int, person: Int, refused: Int) {
        var r = 0, p = 0, f = 0
        for c in cases(s) {
            let d = (c["decision"]?.string ?? "").lowercased(), st = (c["state"]?.string ?? "").lowercased()
            if d == "refuse" || st == "refused" { f += 1 } else if d == "person" || ["with_person", "needs_review"].contains(st) && d != "route" { p += 1 } else { r += 1 }
        }
        return (r, p, f)
    }
    static func project() -> String { ProjectCenter.shared.current.name }
    /// The open project recognises intents with its own rules (Acme 2015's `intake/rules.json`), not the keyword rule.
    static var ownRules: Bool { FileManager.default.fileExists(atPath: ProjectCenter.shared.current.path + "/intake/rules.json") }
}

/// "Where <place> sits" words (§ 8).
enum StudioWhere {
    static func lines(_ p: Place) -> [(String, String)] {
        switch p {
        case .intake: return [("Designed", "here, in the project's intake/ files. Previewed on the emulator; runs in the runtime on every request."),
                              ("Feeds", "Factory with routed cases, and Evals: the contract's examples become the intake exam's first golden items."),
                              ("Fed by", "Agents: every misrouted request a reviewer corrects.")]
        case .factory: return [("Designed", "here, in recipes/; system crews rehearse on the emulator and run in the runtime on every routed request."),
                               ("Fed by", "Intake (routed cases) and Agents (who should play each role)."),
                               ("Feeds", "Agents: every step writes a work record. A recipe that proves itself can become a Loop.")]
        case .agents: return [("Designed", "here, in agents/ and models.yaml: each agent's six parts and the catalogue."),
                              ("Fed by", "every run: builder sessions on this Mac and the system's own record per step."),
                              ("Feeds", "Factory (who should play each role) and Train (what to label next).")]
        case .train: return [("Designed", "here, in train/: dataset versions (content hashes) and jobs, inside the data boundary."),
                             ("Fed by", "Agents' record and the reviewers' verdicts (what to label next)."),
                             ("Feeds", "Evals: nothing a round produces is trusted until it passes the exam again; then the registry and Ship.")]
        case .ship: return [("Designed", "here, in package/manifest.yaml: engines, pinned images, settings by name, exams, install."),
                            ("Fed by", "Evals (every bar must pass on real-mode results) and the model registry."),
                            ("Feeds", "the customer: and what the system does there flows back into Agents' record.")]
        default: return []
        }
    }
}

/// The bottom row of every overview: a place-specific card on the left, "Where it sits" on the right.
struct StudioBottomRow<L: View>: View {
    let place: Place
    @Binding var tab: String
    @ViewBuilder let left: () -> L
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            left().frame(maxWidth: .infinity, alignment: .topLeading)
            StudioWhereItSits(place: place, lines: StudioWhere.lines(place)) { tab = "capabilities" }.frame(width: 420)
        }
    }
}

/// One step of a path picture: number and title, its question, who plays it, two or three lines.
struct PathStep: View {
    @Environment(\.theme) private var t
    let n: Int
    let kicker: String
    let title: String
    let by: String
    let lines: [String]
    var foot: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(n) · \(kicker.uppercased())").ui(10.5, .bold).tracking(0.6).foregroundStyle(t.text3.color)
            Text(title).ui(15, .semibold).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
            Text(by).ui(10.5, .semibold).foregroundStyle(t.text2.color).padding(.horizontal, 6).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(t.control.color))
            ForEach(lines, id: \.self) { Text($0).ui(12).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true) }
            Spacer(minLength: 0)
            if let foot { Text(foot).ui(12, .semibold).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(14).frame(maxWidth: .infinity, minHeight: 210, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(t.surface.color))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(t.border.color, lineWidth: 1))
    }
}

struct PathArrow: View {
    @Environment(\.theme) private var t
    var body: some View { Text("→").ui(14).foregroundStyle(t.text3.color).frame(width: 14) }
}

// MARK: Intake

struct IntakePlace: View {
    @Environment(\.theme) private var t
    @Binding var tab: String
    @ObservedObject var center = StudioCenter.shared

    var body: some View {
        let s = center.snapshot
        switch tab {
        case "contract":
            StudioCrumb(place: "Intake", item: "The contract") { tab = "overview" }
            Text("What does the system do, what does it refuse, and what may the customer switch?").ui(26, .bold).foregroundStyle(t.text.color)
            StudioIntake().studioShow(["Use cases", "Intents", "Customer controls", "Design a contract", "Audit"])
        case "examples":
            StudioCrumb(place: "Intake", item: "Examples") { tab = "overview" }
            Text("Would every example be recognised?").ui(26, .bold).foregroundStyle(t.text.color)
            ExamplesView(contract: StudioFacts.contract(s))
        case "preview":
            StudioCrumb(place: "Intake", item: "Preview") { tab = "overview" }
            Text("What would this design do with a request?").ui(26, .bold).foregroundStyle(t.text.color)
            Text("A debugging tool, not the hero: a sample or typed request runs on \(StudioCenter.targetLabel(center.system)) and every step shows its evidence.")
                .ui(TypeScale.body).foregroundStyle(t.text2.color)
            StudioIntake().studioShow(["Try a request"])
        default: overview(s)
        }
    }

    private func overview(_ s: SystemSnapshot) -> some View {
        let uc = StudioFacts.useCases(s), ints = StudioFacts.intents(s)
        let restricted = ints.filter { $0["restricted"]?.bool == true }
        let ctl = s.body("/control")
        let thr = ctl?["intent_threshold"]?.double ?? s.body("/intake/intents")?["threshold"]?.double ?? 0.85
        let rthr = ctl?["restricted_threshold"]?.double
        let d = StudioFacts.decisions(s)
        let ex = StudioFacts.contract(s).tryExamples()
        let missed = ex.filter { !$0.ok }, guesses = ex.filter { $0.ok && !$0.confident }
        let channels = Array(Set(uc.flatMap { $0["channels"]?.array.compactMap(\.string) ?? [] })).sorted()
        let total = max(1, d.routed + d.person + d.refused)
        return VStack(alignment: .leading, spacing: 22) {
            StudioHead(eyebrow: StudioCopy.eyebrow(.intake), title: "Intake",
                       countLine: "\(StudioFacts.project()) · \(uc.count) use cases · \(ints.count) intents, \(restricted.count) restricted · \(ex.count) examples",
                       actions: [StudioAction(title: "Capabilities · \(CoverageCount.of(Blueprint.capabilities(.intake), in: s).provided) of 15") { tab = "capabilities" },
                                 StudioAction(title: "Preview a request") { tab = "preview" },
                                 StudioAction(title: "Edit the contract", primary: true) { tab = "contract" }],
                       question: "What is this system for, what is this request asking, and is it allowed?",
                       explainer: "You design the contract: what the system takes, how it recognises each request, what it must never do, and what the customer may switch. Every request passes these five steps before any agent works.")
            StudioPicture(badge: "Request path", title: "One request, five steps", note: "this design · its requests on \(center.isEmulator ? "the emulator" : center.system.name)") {
                HStack(alignment: .top, spacing: 6) {
                    PathStep(n: 1, kicker: "Arrive", title: "How did it come in?", by: "code",
                             lines: [channels.isEmpty ? "rest · upload · mailbox · webhook" : channels.joined(separator: " · "),
                                     "Every door becomes one request shape. One Roof checks the shape before it sends."])
                    PathArrow()
                    PathStep(n: 2, kicker: "Safe to read?", title: "12 checks, cheapest first", by: "code",
                             lines: ["Type, size, integrity, encryption, active content, duplicates, scan quality, injection, hidden text, personal data, page limit. A reject always says why."])
                    PathArrow()
                    PathStep(n: 3, kicker: "What does it intend?", title: "\(ints.count) intents · route at \(String(format: "%.2f", thr))", by: "rules + small model",
                             lines: ["Several intents per message, each with its own score. \"None of these\" is a real answer and goes to a person."],
                             foot: rthr.map { "Restricted intents count from \(String(format: "%.1f", $0))" })
                    PathArrow()
                    PathStep(n: 4, kicker: "Is it allowed?", title: "\(restricted.count) restricted · \(ctl?.object.count ?? 0) controls", by: "code, always",
                             lines: ["Restrictions no request can override. Controls the customer sets, which can only tighten."],
                             foot: "Stop switch: \(ctl?["kill_switch"]?.bool == true ? "ON" : "off")")
                    PathArrow()
                    VStack(alignment: .leading, spacing: 8) {
                        PathStep(n: 5, kicker: "Where does it go?", title: "Route, person or refuse", by: "code",
                                 lines: ["\(d.routed) routed to a recipe", "\(d.person) to a person", "\(d.refused) refused, with the reason"])
                            .overlay(alignment: .center) {
                                GeometryReader { g in
                                    HStack(spacing: 0) {
                                        Rectangle().fill(t.accent.color).frame(width: g.size.width * CGFloat(d.routed) / CGFloat(total))
                                        Rectangle().fill(t.sticker(Pastel.named("peach") ?? Pastel.all[1]).ink.color).frame(width: g.size.width * CGFloat(d.person) / CGFloat(total))
                                        Rectangle().fill(t.text3.color).frame(width: g.size.width * CGFloat(d.refused) / CGFloat(total))
                                    }.clipShape(Capsule()).frame(height: 6).padding(.horizontal, 14).offset(y: 14)
                                }.frame(height: 30).allowsHitTesting(false)
                            }
                    }
                }
                HStack(spacing: 8) {
                    Text("NEVER, WHATEVER THE REQUEST SAYS").ui(10.5, .bold).tracking(0.6).foregroundStyle(t.needsText.color)
                    ForEach(restricted.prefix(4), id: \.text) { i in
                        Text(i["description"]?.string ?? i["id"]?.string ?? "").ui(12, .semibold).foregroundStyle(t.text.color)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Capsule().stroke(t.border.color, lineWidth: 1))
                            .lineLimit(1)
                    }
                    Spacer()
                    Button("The contract ›") { tab = "contract" }.buttonStyle(.link).ui(12.5)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(t.surface.color))
            }
            StudioQuestions(title: "Three questions about this design", questions: [
                StudioQuestion(question: "Is the menu right?",
                               answer: EvalsAAnswer(tone: uc.isEmpty ? .gap : .call,
                                                    headline: uc.isEmpty ? "No use cases read yet" : "\(uc.filter { $0["enabled"]?.bool != false }.count) use cases on; \(restricted.count) restricted intents go to a person",
                                                    body: ints.contains { $0["id"]?.string == "out_of_scope" } ? "An out_of_scope intent exists. Every intent has a decision." : "No out_of_scope intent: every system needs a real \"none of these\"."),
                               openTab: "contract"),
                StudioQuestion(question: "Would every example be recognised?",
                               answer: EvalsAAnswer(tone: missed.isEmpty ? (guesses.isEmpty ? .call : .cantTell) : .cantTell,
                                                    headline: "\(ex.count - missed.count - guesses.count) of \(ex.count) · \(guesses.count) best guesses, \(missed.count) missed",
                                                    body: StudioFacts.ownRules ? "Scored with the contract designer's keyword rule; this project's runtime recognises intents with its own rules (intake/rules.json): Preview shows what it really does."
                                                        : (missed.first.map { "\"\($0.example)\" is missed. Scored with the runtime's own rule." } ?? "Scored with the runtime's own rule (a phrase 0.6, a word 0.45, hits combine).")),
                               openTab: "examples"),
                StudioQuestion(question: "Does the gate hold on our samples?",
                               answer: EvalsAAnswer(tone: StudioFacts.cases(s).isEmpty ? .gap : .call,
                                                    headline: StudioFacts.cases(s).isEmpty ? "No requests run yet" : "\(d.person) to a person, \(d.refused) refused of \(d.routed + d.person + d.refused)",
                                                    body: "Preview a sample request to see every check the gate ran, with the reason."),
                               openTab: "preview"),
            ]) { tab = $0 }
            StudioBottomRow(place: .intake, tab: $tab) {
                StudioCard(title: "Requests on the target · newest first") {
                    ForEach(StudioFacts.cases(s).prefix(6), id: \.text) { c in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(c["channel"]?.string ?? "").ui(11.5).foregroundStyle(t.text3.color).frame(width: 62, alignment: .leading)
                            Text(c["intents"]?.array.compactMap(\.string).joined(separator: ", ") ?? "").ui(11.5, mono: true).foregroundStyle(t.text.color).frame(width: 170, alignment: .leading).lineLimit(1)
                            Text(c["decision"]?.string ?? c["state"]?.string ?? "").ui(11.5, .semibold).foregroundStyle(t.text.color).frame(width: 60, alignment: .leading)
                            Text(c["text"]?.string ?? "").ui(11.5).foregroundStyle(t.text2.color).lineLimit(1)
                        }
                    }
                    if StudioFacts.cases(s).isEmpty { Text("None yet: preview a request.").ui(12).foregroundStyle(t.text3.color) }
                }
            }
        }
    }
}

/// Every example of every intent, scored with the runtime's rule: recognised, best guess only, or missed.
struct ExamplesView: View {
    @Environment(\.theme) private var t
    let contract: IntakeContract

    var body: some View {
        let res = contract.tryExamples()
        let ok = res.filter { $0.ok && $0.confident }.count, guess = res.filter { $0.ok && !$0.confident }.count, miss = res.filter { !$0.ok }.count
        VStack(alignment: .leading, spacing: 10) {
            Text("\(ok) recognised · \(guess) best guess only · \(miss) missed · threshold \(String(format: "%.2f", contract.threshold))")
                .ui(13, .semibold).foregroundStyle(t.text.color)
            if StudioFacts.ownRules {
                Text("This project's runtime recognises intents with its own rules (intake/rules.json); these scores use the contract designer's keyword rule. Preview a request for what the runtime really decides.")
                    .ui(12).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            }
            StudioCard(title: "Examples · scored with the keyword rule") {
                ForEach(Array(res.enumerated()), id: \.offset) { _, r in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(r.ok ? (r.confident ? "✓" : "≈") : "✕").ui(12, .bold)
                            .foregroundStyle(r.ok ? (r.confident ? t.diffAddText.color : t.text2.color) : t.needsText.color).frame(width: 16)
                        Text(r.intent).ui(11.5, mono: true).foregroundStyle(t.text.color).frame(width: 200, alignment: .leading).lineLimit(1)
                        Text(r.example).ui(12).foregroundStyle(t.text.color).lineLimit(1)
                        Spacer()
                        Text(r.got.isEmpty ? (r.best.map { "best: \($0)" } ?? "none") : r.got.joined(separator: ", ")).ui(11, mono: true).foregroundStyle(t.text3.color).lineLimit(1)
                    }
                }
                if res.isEmpty { Text("No examples: add at least two per intent in The contract.").ui(12).foregroundStyle(t.text3.color) }
            }
        }
    }
}

// MARK: Factory

struct FactoryPlace: View {
    @Environment(\.theme) private var t
    @Binding var tab: String
    @ObservedObject var model: AppModel
    @ObservedObject var center = StudioCenter.shared
    @ObservedObject var factory = FactoryCenter.shared

    var body: some View {
        let s = center.snapshot
        switch tab {
        case "agentrun":
            AgentRunTab(tab: $tab)
        case "recipes":
            StudioCrumb(place: "Factory", item: "Recipes") { tab = "overview" }
            Text("Which crew does each job, and how?").ui(26, .bold).foregroundStyle(t.text.color)
            RecipeV2Library()
            FactoryLibrary(model: model)
            StudioFactory().studioShow(["The system's recipes"])
        case "runs":
            StudioCrumb(place: "Factory", item: "Runs") { tab = "overview" }
            Text("What did each crew do, and where is work waiting?").ui(26, .bold).foregroundStyle(t.text.color)
            WorkInFlightBoard(model: model)
            FactoryRunList(runs: factory.runs, model: model)
        case "cases":
            StudioCrumb(place: "Factory", item: "Cases") { tab = "overview" }
            Text("What did the crew decide, and do you agree?").ui(26, .bold).foregroundStyle(t.text.color)
            StudioFactory().studioShow(["Review queue", "Cases"])
        default: overview(s)
        }
    }

    private func overview(_ s: SystemSnapshot) -> some View {
        let builders = AgentRecipes.load().recipes
        let crews = StudioFacts.recipes(s)
        let waiting = StudioFacts.cases(s).filter { ["needs_review", "with_person"].contains($0["state"]?.string ?? "") }.count
        let mocked = EmulatorCenter.shared.mockedRoles
        let langRoles = crews.flatMap { $0["roles"]?.array ?? [] }.filter { RoleChip.by($0["model"]?.string ?? "") == .model }.count
        let allRoles = crews.flatMap { $0["roles"]?.array ?? [] }.count
        let stats = Dictionary(grouping: factory.runs, by: \.recipeId).mapValues(RecipeStats.of)
        let proven = stats.values.filter { $0.finished >= AgentMatrix.minRecords }
        return VStack(alignment: .leading, spacing: 22) {
            StudioHead(eyebrow: StudioCopy.eyebrow(.factory), title: "Factory",
                       countLine: "\(StudioFacts.project()) · \(crews.count) system crews · \(builders.count) builder recipes · \(waiting) cases waiting for a person",
                       actions: [StudioAction(title: "Capabilities · \(CoverageCount.of(Blueprint.capabilities(.factory), in: s).provided) of 15") { tab = "capabilities" },
                                 StudioAction(title: "New recipe") { tab = "recipes" },
                                 StudioAction(title: "Run on a task", primary: true) { tab = "recipes" }],
                       question: "Which crew does each job, and how?",
                       explainer: "A recipe names the roles, who plays each, the pattern they work in, the finish line and the budget. The rule: every step is done by the cheapest thing that does it well, and exact things are done by code.")
            StudioPicture(badge: "Crews", title: "Builder crews and system crews, never mixed") {
                RoleLegend()
                HStack(alignment: .top, spacing: 16) {
                    BuilderCrews(builders: builders, stats: stats).frame(maxWidth: .infinity, alignment: .topLeading)
                    SystemCrews(crews: crews, mocked: center.isEmulator ? mocked : []).frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            StudioQuestions(title: "Three questions, answered from our runs and the target", questions: [
                StudioQuestion(question: "Which recipe fits this kind of job?",
                               answer: proven.isEmpty ? EvalsAAnswer(tone: .gap, headline: "Not enough runs to say", body: "Pass rate and dollars per pass show after \(AgentMatrix.minRecords) runs of a recipe.")
                                                      : EvalsAAnswer(tone: .call, headline: "\(proven.count) recipes have \(AgentMatrix.minRecords)+ finished runs", body: "Open Runs for pass rate and dollars per pass."),
                               openTab: "runs"),
                StudioQuestion(question: "What is waiting at a gate?",
                               answer: EvalsAAnswer(tone: (factory.waitingGateCount + waiting) > 0 ? .cantTell : .call,
                                                    headline: "\(factory.waitingGateCount) gates · \(waiting) review-queue cases",
                                                    body: "Builder runs wait for your answer at their gates; the target's review queue holds the cases a person decides."),
                               openTab: waiting > 0 ? "cases" : "runs"),
                StudioQuestion(question: "Does each crew pay for strength only where needed?",
                               answer: EvalsAAnswer(tone: allRoles == 0 ? .gap : .call,
                                                    headline: "\(langRoles) of \(allRoles) roles are language models",
                                                    body: "Code and small models do the rest; every language-model role is shown with its model."),
                               openTab: "recipes"),
            ]) { tab = $0 }
            StudioBottomRow(place: .factory, tab: $tab) { WorkInFlightBoard(model: model) }
        }
    }

    static func shortModel(_ m: String) -> String {
        let s = m.components(separatedBy: " · ").first ?? m
        return s.count > 34 ? String(s.prefix(33)) + "…" : s
    }
}

/// Our builder crews: recipes that build software, with their runs.
struct BuilderCrews: View {
    @Environment(\.theme) private var t
    let builders: [AgentRecipe]
    let stats: [String: RecipeStats]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) { StudioBadge(text: "Our builder crews"); Text("Recipes that build software").ui(16, .semibold).foregroundStyle(t.text.color) }
            ForEach(Array(builders.prefix(6)), id: \.id) { r in row(r) }
        }
    }

    private func row(_ r: AgentRecipe) -> some View {
        let who = r.agents.map(\.displayName).joined(separator: " + ")
        let runs = stats[r.id]?.runs ?? 0
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(r.name).ui(13, .semibold).foregroundStyle(t.text.color)
                Spacer()
                Text("\(who) · \(r.budget.minutes) min · $\(Int(r.budget.dollars))").ui(11).foregroundStyle(t.text3.color)
            }
            HStack {
                Text(r.pattern.steps).ui(11.5, mono: true).foregroundStyle(t.text2.color).lineLimit(1)
                Spacer()
                Text("\(runs) runs").ui(11).foregroundStyle(t.text3.color)
            }
        }
        .padding(10).background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(t.surface.color))
    }
}

/// The system's crews: the open project's recipes, each role coloured by who plays it, mocked roles marked.
struct SystemCrews: View {
    @Environment(\.theme) private var t
    let crews: [JSONValue]
    let mocked: Set<String>

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) { StudioBadge(text: "The system's crews"); Text("Crews you are designing · \(StudioFacts.project())").ui(16, .semibold).foregroundStyle(t.text.color) }
            ForEach(crews, id: \.text) { r in crew(r) }
            if crews.isEmpty { Text("No crews read from the target yet.").ui(12).foregroundStyle(t.text3.color) }
        }
    }

    private func crew(_ r: JSONValue) -> some View {
        let roles = r["roles"]?.array ?? []
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(r["id"]?.string ?? "").ui(13, .semibold, mono: true).foregroundStyle(t.text.color)
                Spacer()
                Text(r["pattern"]?.string ?? "").ui(11).foregroundStyle(t.text3.color)
            }
            FlowRow(spacing: 6) {
                ForEach(roles, id: \.text) { role in chip(role) }
            }
        }
        .padding(10).background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(t.surface.color))
    }

    private func chip(_ role: JSONValue) -> RoleChip {
        let name = role["role"]?.string ?? "", m = role["model"]?.string ?? ""
        return RoleChip(name: name, detail: FactoryPlace.shortModel(m), by: RoleChip.by(m), mock: mocked.contains(name))
    }
}

/// Runs by stage for each recipe in use: runs in each stage now, median time in stage (n), gates highlighted, rework,
/// pass rate and dollars per pass, the bottleneck (§ 9.5, `WorkInFlight`). Gates waiting on you can be answered here.
struct WorkInFlightBoard: View {
    @Environment(\.theme) private var t
    @ObservedObject var model: AppModel
    @ObservedObject var factory = FactoryCenter.shared

    var body: some View {
        let w = WorkInFlight.of(factory.runs)
        let gates = factory.waitingGates
        StudioCard(title: "Work in flight · by stage") {
            if !gates.isEmpty {
                ForEach(gates, id: \.id) { g in gateRow(g) }
            }
            if w.recipes.isEmpty {
                Text("No runs yet. Run a recipe on a task; each run sits in the column of the stage it is in.").ui(12).foregroundStyle(t.text3.color)
            }
            ForEach(w.recipes, id: \.recipeId) { r in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(r.recipeName).ui(12.5, .semibold).foregroundStyle(t.text.color)
                        Text("\(r.inFlight) in flight · \(r.runs) runs · pass \(r.passRate.line)").ui(11.5).foregroundStyle(t.text2.color)
                        Spacer()
                        if let b = r.bottleneck { Text("bottleneck: \(b)").ui(11.5, .semibold).foregroundStyle(t.needsText.color) }
                    }
                    ZoomableContainer(id: "factory.inflight", tokens: t) {
                        ScrollView(.horizontal) {
                            HStack(alignment: .top, spacing: 8) {
                                ForEach(r.stages, id: \.stage) { st in
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack { Text(st.stage.uppercased()).ui(10.5, .bold).foregroundStyle(t.text.color); Spacer(); Text("\(st.now)").ui(11, .bold).foregroundStyle(t.text.color) }
                                        Spacer(minLength: 0)
                                        Text(st.medianMinutes.map { String(format: "median %.0f min · n = %d", $0, st.n) } ?? "median — · n = \(st.n)").ui(10.5).foregroundStyle(t.text3.color)
                                    }
                                    .padding(8).frame(width: 140, height: 70, alignment: .topLeading)
                                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(st.isGate ? t.sticker(Pastel.named("peach") ?? Pastel.all[1]).fill.color : t.control.color.opacity(0.5)))
                                }
                            }
                        }
                    }
                    Text("rework \(r.reworkRate.map { String(format: "%.1f send-backs a run", $0) } ?? "—") · \(r.dollarsPerPass.map { String(format: "$%.2f a pass", $0) } ?? "$ — a pass") · \(r.budgetStops) budget stops · \(r.waitingAtGates) waiting at gates")
                        .ui(11).foregroundStyle(t.text3.color)
                }
            }
            Text("Every run in its own worktree, never pushed or merged here.").ui(11.5).foregroundStyle(t.text3.color)
        }
    }

    private func gateRow(_ g: GateWait) -> some View {
        let shows = g.shows.map { "\($0.0): \($0.1)" }.joined(separator: " · ")
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("WAITING ON YOU").ui(10, .bold).foregroundStyle(t.needsText.color)
            Text("\(g.recipeName) · \(g.runLabel) · \(g.gate)").ui(12, .semibold).foregroundStyle(t.text.color)
            Text(shows).ui(11.5).foregroundStyle(t.text2.color).lineLimit(1)
            Spacer()
            ForEach(g.answers, id: \.self) { a in
                RoofButton(a.capitalized, a == g.answers.first ? .primary : .secondary) { model.answerGate(runId: g.runId, gate: g.gate, answer: a) }.fixedSize()
            }
        }
    }
}

/// Wraps children onto new lines.
struct FlowRow: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 600
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > w && x > 0 { x = 0; y += line + spacing; line = 0 }
            x += sz.width + spacing; line = max(line, sz.height)
        }
        return CGSize(width: w, height: y + line)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > bounds.maxX && x > bounds.minX { x = bounds.minX; y += line + spacing; line = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing; line = max(line, sz.height)
        }
    }
}

// MARK: Agents

struct AgentsPlace: View {
    @Environment(\.theme) private var t
    @Binding var tab: String
    @ObservedObject var model: AppModel
    @ObservedObject var center = StudioCenter.shared
    @ObservedObject var records = AgentRecordCenter.shared

    var body: some View {
        let s = center.snapshot
        switch tab {
        case "architecture":
            AgentArchitectureTab(tab: $tab)
        case "agents":
            StudioCrumb(place: "Agents", item: "Agents") { tab = "overview" }
            Text("What is each agent made of?").ui(26, .bold).foregroundStyle(t.text.color)
            Text("Six parts: model, serving, harness, tools and context, instructions, permissions. Builder agents and the system's agents are kept apart.").ui(TypeScale.body).foregroundStyle(t.text2.color)
            StudioAgents().studioShow(["Agent definitions"])
        case "records":
            StudioCrumb(place: "Agents", item: "Work records") { tab = "overview" }
            Text("How did each piece of work go?").ui(26, .bold).foregroundStyle(t.text.color)
            StudioBadge(text: "Our builders' record")
            AgentsRecordView(model: model)
            StudioBadge(text: "The system's record")
            StudioAgents().studioShow(["record"])
        case "models":
            StudioCrumb(place: "Agents", item: "Models") { tab = "overview" }
            Text("Which models may this system use, and who plays each role?").ui(26, .bold).foregroundStyle(t.text.color)
            StudioAgents().studioShow(["Model catalogue"])
            SlotsCard()
        default:
            VStack(alignment: .leading, spacing: 22) {
                StudioHead(eyebrow: StudioCopy.eyebrow(.agents), title: "Agents",
                           countLine: "\(StudioFacts.project()) · \(records.records.count) builder work records · \(StudioFacts.recipes(s).flatMap { $0["roles"]?.array ?? [] }.count) system roles",
                           actions: [StudioAction(title: "Capabilities · \(CoverageCount.of(Blueprint.capabilities(.agents), in: s).provided) of 14") { tab = "capabilities" },
                                     StudioAction(title: "Models") { tab = "models" },
                                     StudioAction(title: "Work records", primary: true) { tab = "records" }],
                           question: "What does the work, and how well did it do?",
                           explainer: "The record: kind of task × agent and model, each cell with its n. Two records, kept apart: our builders' (Claude Code, Codex, Kimi sessions on this Mac) and the system's (each step of each case, with who decided it).")
                StudioPicture(badge: "The record", title: "Kind of task × agent and model") {
                    AgentsRecordView(model: model)
                }
                StudioQuestions(title: "Three questions, answered from our record", questions: answers(s)) { tab = $0 }
                StudioBottomRow(place: .agents, tab: $tab) { StudioAgents().studioShow(["Agent definitions"]) }
            }
        }
    }

    private func answers(_ s: SystemSnapshot) -> [StudioQuestion] {
        let m = AgentMatrix.build(records.records)
        let enough = m.rows.compactMap { m.best(in: $0) }.count
        let turns = records.records.isEmpty ? nil : Double(records.records.map(\.ownerTurns).reduce(0, +)) / Double(records.records.count)
        let tokens = records.records.map(\.totalTokens).reduce(0, +)
        return [
            StudioQuestion(question: "Who should play this role?",
                           answer: enough == 0 ? EvalsAAnswer(tone: .gap, headline: "Not enough records yet", body: "A cell needs \(AgentMatrix.minRecords) records before it ranks.")
                                               : EvalsAAnswer(tone: .call, headline: "\(enough) kinds of task have a leader", body: "Only among cells with enough records."),
                           openTab: "records"),
            StudioQuestion(question: "How much of a person did it need?",
                           answer: turns.map { EvalsAAnswer(tone: .call, headline: String(format: "%.1f owner turns per piece of work", $0), body: "Across \(records.records.count) records.") }
                                ?? EvalsAAnswer(tone: .gap, headline: "No records yet", body: "The record fills as sessions end."),
                           openTab: "records"),
            StudioQuestion(question: "What did it cost?",
                           answer: EvalsAAnswer(tone: tokens == 0 ? .gap : .call, headline: "\(tokens / 1_000_000) M tokens across \(records.records.count) records",
                                                body: "Per model in Work records; the system's cost per step in its record."),
                           openTab: "records"),
        ]
    }
}

/// Plug-in slots per model role (§ 5.5): mock by default; local file, hosted or command.
struct SlotsCard: View {
    @Environment(\.theme) private var t
    @ObservedObject var emu = EmulatorCenter.shared

    var body: some View {
        StudioCard(title: "Plug-in slots · the emulator answers every model role from recordings unless a slot is on") {
            if emu.roles.isEmpty { Text("Open the Emulator place to load the project's roles.").ui(12).foregroundStyle(t.text3.color) }
            ForEach(emu.roles, id: \.name) { r in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(r.name).ui(12, .semibold).foregroundStyle(t.text.color).frame(width: 160, alignment: .leading)
                    Text(r.mode).ui(11.5, mono: true).foregroundStyle(r.mode == "real" ? t.diffAddText.color : t.text2.color).frame(width: 90, alignment: .leading)
                    Text(r.detail).ui(11.5).foregroundStyle(t.text3.color).lineLimit(1)
                    Spacer()
                    if r.model {
                        Menu("Slot") {
                            Button("Mock (recordings)") { emu.setSlot(role: r.name, kind: "mock", value: nil) }
                            Button("Command…") { emu.chooseCommand(role: r.name) }
                            Button("Hosted (Keychain key)…") { emu.chooseHosted(role: r.name) }
                            Button("Local model file…") { emu.chooseLocalFile(role: r.name) }
                        }.menuStyle(.borderlessButton).fixedSize()
                    }
                }
            }
            if let n = emu.note { Text(n).ui(12).foregroundStyle(t.needsText.color) }
        }
    }
}

// MARK: Train

struct TrainPlace: View {
    @Environment(\.theme) private var t
    @Binding var tab: String
    @ObservedObject var center = StudioCenter.shared

    var body: some View {
        let s = center.snapshot
        switch tab {
        case "new":
            StudioCrumb(place: "Train", item: "New job") { tab = "overview" }
            Text("Which round is worth running, and where may it run?").ui(26, .bold).foregroundStyle(t.text.color)
            StudioTrain().studioShow(["New training job", "Datasets"])
        case "compare":
            StudioCrumb(place: "Train", item: "Compare") { tab = "overview" }
            Text("What changed, and did it help by more than the noise?").ui(26, .bold).foregroundStyle(t.text.color)
            StudioTrain().studioShow(["Jobs"])
        case "router":   // LAB-3008: the router model v0, its exam and its fitness record
            StudioCrumb(place: "Train", item: "Router") { tab = "overview" }
            TrainRouterView()
        case "registry":
            StudioCrumb(place: "Train", item: "Registry and label next") { tab = "overview" }
            Text("Where did each model come from, and what should we label next?").ui(26, .bold).foregroundStyle(t.text.color)
            StudioTrain().studioShow(["Model registry", "Label next", "Export the record"])
        default:
            let models = ModelRegistry().all(), jobs = TrainStore().jobs()
            let label = ActiveLearning.queue(cases: StudioFacts.cases(s), work: s.body("/record/work")?["work"]?.array ?? [])
            VStack(alignment: .leading, spacing: 22) {
                StudioHead(eyebrow: StudioCopy.eyebrow(.train), title: "Train",
                           countLine: "\(StudioFacts.project()) · \(jobs.count) jobs · \(models.count) registered models · \(label.count) cases worth a label",
                           actions: [StudioAction(title: "Capabilities · \(CoverageCount.of(Blueprint.capabilities(.train), in: s).provided) of 14") { tab = "capabilities" },
                                     StudioAction(title: "Compare") { tab = "compare" },
                                     StudioAction(title: "New job", primary: true) { tab = "new" }],
                           question: "How does the weak part get better?",
                           explainer: "The record finds the weak spot; one training round, cheapest template first, inside the data boundary; the exam decides; then ship and watch. Nothing a round produces is trusted until it passes the exam again.")
                StudioPicture(badge: "The loop", title: "Train → exam → ship → watch → train again") {
                    HStack(alignment: .top, spacing: 6) {
                        PathStep(n: 1, kicker: "Find", title: "The weak spot", by: "Agents' record", lines: ["\(label.count) cases a person corrected, escalated or is reviewing"])
                        PathArrow()
                        PathStep(n: 2, kicker: "Train", title: "One round", by: "This Mac · customer", lines: ["5 templates, cheapest first", "restricted data trains only inside the customer"])
                        PathArrow()
                        PathStep(n: 3, kicker: "Exam", title: "Did it help?", by: "Evals", lines: ["every rate with its interval; synthetic and real apart"])
                        PathArrow()
                        PathStep(n: 4, kicker: "Ship", title: "Register, then promote", by: "Registry · Ship", lines: ["\(models.count) model versions with lineage"])
                    }
                    if !models.isEmpty {
                        StudioCard(title: "Model history") {
                            ForEach(models.prefix(6)) { m in KV(k: "\(m.name) v\(m.version)", v: m.exams.map { "\($0.key) \(String(format: "%.3f", $0.value))" }.sorted().joined(separator: " · ")) }
                        }
                    }
                }
                StudioQuestions(title: "Three questions, answered from the project and the target", questions: [
                    StudioQuestion(question: "What should we label next?",
                                   answer: EvalsAAnswer(tone: label.isEmpty ? .gap : .call, headline: label.isEmpty ? "Nothing waiting" : "\(label.count) cases, strongest signal first",
                                                        body: label.first.map { "\($0.caseId): \($0.why)" } ?? "Corrections and rejections come first, then escalations."),
                                   openTab: "registry"),
                    StudioQuestion(question: "Did the last round help by more than the noise?",
                                   answer: jobs.count < 2 ? EvalsAAnswer(tone: .gap, headline: "Fewer than two runs to compare", body: "Compare puts two jobs side by side.")
                                                          : EvalsAAnswer(tone: .cantTell, headline: "Compare the last two jobs", body: "A difference inside the exam's interval is noise."),
                                   openTab: "compare"),
                    StudioQuestion(question: "Where may this data go?",
                                   answer: EvalsAAnswer(tone: .call, headline: "Public and synthetic: anywhere · confidential: this Mac or the customer · restricted: the customer only",
                                                        body: "Checked before a job exists; an unknown class counts as restricted."),
                                   openTab: "new"),
                ]) { tab = $0 }
                StudioBottomRow(place: .train, tab: $tab) { StudioTrain().studioShow(["Label next"]) }
            }
        }
    }
}

// MARK: Ship

struct ShipPlace: View {
    @Environment(\.theme) private var t
    @Binding var tab: String
    @ObservedObject var center = StudioCenter.shared

    var body: some View {
        let s = center.snapshot
        switch tab {
        case "package":
            StudioCrumb(place: "Ship", item: "Package") { tab = "overview" }
            Text("Is this package safe to hand over?").ui(26, .bold).foregroundStyle(t.text.color)
            StudioShip().studioShow(["Package"])
        case "promote":
            StudioCrumb(place: "Ship", item: "Promote") { tab = "overview" }
            Text("May this version move from staging to production?").ui(26, .bold).foregroundStyle(t.text.color)
            if center.isEmulator {
                Text("On the emulator, exams run with mocked models: they rehearse the gate but never open it (D18). Only real-mode results count.")
                    .ui(12.5).foregroundStyle(t.needsText.color)
            }
            StudioShip().studioShow(["Promote"])
        case "deploys":
            StudioCrumb(place: "Ship", item: "Deploys and rollback") { tab = "overview" }
            Text("Where is it running, and how far is the way back?").ui(26, .bold).foregroundStyle(t.text.color)
            StudioShip().studioShow(["Deploys", "Bundles"])
        default:
            let manifest = s.body("/package")?["manifest"] ?? .null
            let checks = PackageChecks.run(manifest)
            let exams = (s.body("/evals")?["sets"]?.array ?? []).compactMap(ExamRun.from)
            // Trials T7f: the third gate, the Ship-gate trials in real mode (the local project's `trials/.realpass.json`).
            let trialsGate = ProjectCenter.shared.current.path.isEmpty ? nil : TrialsGate.cached(root: ProjectCenter.shared.current.path)
            let gate = PromotionGate.decide(exams: exams, package: checks, emulator: center.isEmulator, trials: trialsGate)
            let deploys = s.body("/deploys")?["deploys"]?.array ?? []
            let bundles = BundleStore().list(system: center.system.id)
            VStack(alignment: .leading, spacing: 22) {
                StudioHead(eyebrow: StudioCopy.eyebrow(.ship), title: "Ship",
                           countLine: "\(StudioFacts.project()) · \(manifest["version"]?.string ?? "no version") · \(checks.filter(\.ok).count) of \(checks.count) package checks · \(deploys.count) deploys · \(bundles.count) bundles kept",
                           actions: [StudioAction(title: "Capabilities · \(CoverageCount.of(Blueprint.capabilities(.ship), in: s).provided) of 14") { tab = "capabilities" },
                                     StudioAction(title: "Package") { tab = "package" },
                                     StudioAction(title: "Promote", primary: true) { tab = "promote" }],
                           question: "How does the proven version reach the customer?",
                           explainer: "Package, pass the exam gate, staging, then production or the customer's VM; and the way back, the previous bundle, one install away. Promotion is permission, not deployment.")
                StudioPicture(badge: "The path", title: "Package → gate → staging → the customer") {
                    HStack(alignment: .top, spacing: 6) {
                        PathStep(n: 1, kicker: "Package", title: "\(checks.filter(\.ok).count) of \(checks.count) checks", by: "One Roof", lines: checks.filter { !$0.ok }.map { "✕ \($0.check)" }.prefix(3).map { $0 })
                        PathArrow()
                        PathStep(n: 2, kicker: "Gate", title: gate.ok ? "May move" : "Blocked", by: "Evals · real mode only", lines: Array(gate.reasons.prefix(3)))
                        PathArrow()
                        PathStep(n: 3, kicker: "Staging", title: deploys.first { ($0["target"]?.string ?? "").contains("staging") }.map { _ in "Running" } ?? "—", by: "release path", lines: ["verify on staging first"])
                        PathArrow()
                        PathStep(n: 4, kicker: "Customer", title: "\(deploys.count) places", by: "hosted · VM", lines: deploys.prefix(3).map { "\($0["target"]?.string ?? "") · \($0["kind"]?.string ?? "")" })
                    }
                    Text("The way back: \(bundles.first.map { "the previous bundle, \($0.version), is on this Mac" } ?? "download this version's bundle so the previous one is always one install away").")
                        .ui(12.5).foregroundStyle(t.text.color)
                }
                StudioQuestions(title: "Three questions about this version", questions: [
                    StudioQuestion(question: "May this version move?",
                                   answer: gate.ok ? EvalsAAnswer(tone: .call, headline: "Yes", body: "Every exam with a bar passes and the package is clean.")
                                                   : EvalsAAnswer(tone: .gap, headline: "No: \(gate.reasons.count) reasons", body: gate.reasons.first ?? ""),
                                   openTab: "promote"),
                    StudioQuestion(question: "Is the package clean?",
                                   answer: EvalsAAnswer(tone: checks.allSatisfy(\.ok) ? .call : .gap, headline: "\(checks.filter(\.ok).count) of \(checks.count) checks",
                                                        body: checks.first { !$0.ok }.map { "\($0.check): \($0.detail)" } ?? "Pinned images, no secrets, settings by name, exams named, an install path."),
                                   openTab: "package"),
                    StudioQuestion(question: "How far is the way back?",
                                   answer: EvalsAAnswer(tone: bundles.isEmpty ? .cantTell : .call, headline: bundles.isEmpty ? "No bundle kept yet" : "One install: \(bundles.first!.version)",
                                                        body: "Rollback = install the previous bundle."),
                                   openTab: "deploys"),
                ]) { tab = $0 }
                StudioBottomRow(place: .ship, tab: $tab) { StudioShip().studioShow(["Deploys"]) }
            }
        }
    }
}

// MARK: Gates

extension FactoryCenter {
    /// Runs waiting for the owner: a plan to approve, or a gate to answer.
    var waitingGateCount: Int { runs.filter { $0.status == .review }.count + waitingGates.count }
}

/// § 9.4: a recipe's gates waiting on you, in the Inbox ("Waiting on you"), answered in place.
struct FactoryGatesInbox: View {
    @Environment(\.theme) private var t
    @ObservedObject var model: AppModel
    @ObservedObject var factory = FactoryCenter.shared

    var body: some View {
        let gates = factory.waitingGates
        if !gates.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("WAITING ON YOU · FACTORY GATES · \(gates.count)").ui(10.5, .bold).tracking(0.6).foregroundStyle(t.needsText.color)
                ForEach(gates, id: \.id) { g in row(g) }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(t.needsText.color.opacity(0.07)))
            .padding(.bottom, 6)
        }
    }

    private func row(_ g: GateWait) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(g.recipeName) · \(g.runLabel) · \(g.gate) · asks \(g.asks)").ui(12.5, .semibold).foregroundStyle(t.text.color)
            Text(g.shows.map { "\($0.0): \($0.1)" }.joined(separator: " · ")).ui(11.5).foregroundStyle(t.text2.color).lineLimit(3)
            HStack(spacing: 6) {
                ForEach(g.answers, id: \.self) { a in
                    RoofButton(a.capitalized, a == g.answers.first ? .primary : .secondary) { model.answerGate(runId: g.runId, gate: g.gate, answer: a) }.fixedSize()
                }
            }
        }
    }
}
